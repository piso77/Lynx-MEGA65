#!/usr/bin/env python3
"""
Headless test of the sector write-back of the virtual drives (../vdsector.asm):
VDS_MOUNT, VDS_MARK and VDS_STEP with the FAT32 library of the Monitor on the
SD card of the QNICE emulator.

The script builds a FAT32 image (QNICE's test_programs/fat32_chain.py, 4 KB
clusters) with one image file per scenario: DSK sizes (720 and 360 KB),
contiguous and fragmented, an image of 1,000,000 bytes (two sectors per
group, a short last group), one of 3,000,000 bytes (eight sectors per group)
and one of 6,000,000 bytes (16 sectors per group: a group crosses a 4K window
of the mount buffer). Every file holds the pattern P of the script; the mount
buffer of the
testbed holds P XOR 0xFF, so every byte that is written where it should not
be, or not written where it should be, shows up.

Per scenario the testbed marks byte ranges (VDS_MARK), then calls VDS_STEP
until it reports the drive as clean. The script checks against its own model:
  * the bitmap and the size of the groups after the marks
  * the image file: exactly the marked groups hold the mount buffer
  * the SD card: exactly the sectors of the marked groups were written, each
    of them once and nothing else (no FAT, no directory), and the sector
    buffer of the file is clean at the end
  * one more call of VDS_STEP returns "clean" without writing
  * the instructions per written sector (fast path of the SD card, byte path
    of another device)

Run it from anywhere:   python3 vdsector_test.py [--keep] [--mutants]

--mutants also runs copies of vdsector.asm with one deliberate bug each;
every one of them must make the test fail.
"""

import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
QNICE = os.path.join(REPO, "M2M", "QNICE")
ASM = os.path.join(QNICE, "assembler", "asm")
EMU = os.path.join(QNICE, "emulator", "qnice")
MONITOR = os.path.join(QNICE, "monitor", "monitor.out")
sys.path.insert(0, os.path.join(QNICE, "test_programs"))
import fat32_chain as f32                                    # noqa: E402

TESTBED = "vdsector_test"
ERRORS = []
QUIET = False
SECTOR = 512
BITS = 1440

# (name, device, path, size, fragmented, marks: [(position, bytes)])
SCENARIOS = [
    ("A", "S", "/D/A.DSK", 737280, False,
     [(0, 512), (512, 512), (2048, 1536), (15 * 512, 1024), (1439 * 512, 512),
      (100 * 512, 16384), (200 * 512 + 256, 256), (737280, 512),
      (737280 - 256, 512), (300 * 512, 0), (0x10000 - 256, 512)]),
    ("F", "S", "/D/F.DSK", 737280, True,
     [(1300 * 512, 512), (3 * 512, 512), (700 * 512, 4096), (1439 * 512, 1)]),
    ("B", "S", "/D/B.IMG", 1000000, False,
     [(1000000 - 100, 100), (500000, 1), (0, 1), (2 * 512, 512)]),
    ("H", "S", "/D/H.IMG", 3000000, False,
     [(2999999, 1), (0, 1), (3 * 65536 + 100, 10)]),
    ("W", "S", "/D/W.IMG", 6000000, False,
     [(5 * 8192 + 10, 1), (6000000 - 1, 1)]),
    ("C", "S", "/D/C.DSK", 368640, False,
     [(k, 16384) for k in range(0, 368640, 16384)]),
    ("G", "G", "/D/G.DSK", 737280, True,
     [(0, 512), (5 * 512, 1024), (1439 * 512, 512)]),
]
OLD = ("/D/O.DSK", 737280)          # the old write-back: the whole file

# name, text in ../vdsector.asm, its replacement
MUTANTS = [
    ("mark_end_not_inclusive",
     "                SUB     1, R8\n                SUBC    0, R9\n                RSUB    VDS_SHR32, 1\n                MOVE    R8, R6\n",
     "                RSUB    VDS_SHR32, 1\n                MOVE    R8, R6\n"),
    ("mark_beyond_image",
     "                RBRA    _VDSK_RET, !N           ; (groups > group: no)\n", ""),
    ("shr32_no_carry_bridge",
     "                RBRA    _VDSR_ONE, X\n", ""),
    ("groups_never_doubled",
     "                RBRA    _VDSM_DONE, !N          ; no\n", "                RBRA    _VDSM_DONE, 1\n"),
    ("bit_not_cleared",
     "                AND     R7, @R3                 ; group is in progress now\n", "                MOVE    R7, R7\n"),
    ("never_seek",
     "                CMP     @R10++, R4\n                RBRA    _VDST_SEEK, !Z\n                CMP     @R10, R5\n                RBRA    _VDST_WRITE, Z\n",
     "                RBRA    _VDST_WRITE, 1\n"),
    ("no_clip_at_end",
     "                CMP     R9, R7                  ; end beyond the image?\n                RBRA    _VDST_CLIP, N\n",
     "                RBRA    _VDST_LEN, 1\n"),
    ("index_not_advanced",
     "                MOVE    @R8, R9                 ; R9: position in the sector\n                ADD     R6, @R8\n",
     "                MOVE    @R8, R9                 ; R9: position in the sector\n"),
    ("access_not_advanced",
     "                ADD     R6, @R8++\n                ADDC    0, @R8\n", ""),
    ("no_fflush",
     "                SYSCALL(f32_fflush, 1)\n                CMP     0, R9\n                RBRA    _VDSS_SAVE, Z\n",
     "                RBRA    _VDSS_SAVE, 1\n"),
    ("window_not_advanced",
     "                ADD     1, R2\n                MOVE    M2M$RAMROM_DATA, R3\n                RBRA    _VDS_WIN, 1\n",
     "                MOVE    M2M$RAMROM_DATA, R3\n                RBRA    _VDS_WIN, 1\n"),
    ("byte_path_for_the_sd_card",
     "                CMP     @R9, R8\n                RBRA    _VDSS_BYTES, !Z\n", "                RBRA    _VDSS_BYTES, 1\n"),
    ("not_clean_after_flush",
     "                MOVE    1, R8                   ; nothing marked: done\n", "                MOVE    0, R8\n"),
]


def check(ok, what):
    if not QUIET:
        print(("  ok    " if ok else "  FAIL  ") + what)
    if not ok:
        ERRORS.append(what)


def pattern(x, f):
    """the byte of file f at position x (the mount buffer holds it XOR 0xFF)"""
    return (7 * x + 13 * (x >> 8) + 29 * (x >> 16) + 31 * f) & 0xFF


_ROWS = [bytes((7 * j + c) & 0xFF for j in range(256)) for c in range(256)]
_DATA = {}


def file_data(size, f):
    """pattern() for the whole file: per block of 256 bytes a row of 7j + c"""
    if (size, f) not in _DATA:
        _DATA[(size, f)] = b"".join(_ROWS[(13 * b + 29 * (b >> 8) + 31 * f) & 0xFF]
                                    for b in range((size + 255) // 256))[:size]
    return _DATA[(size, f)]


def groups_of(size):
    """(9 + s, number of groups) as VDS_MOUNT computes it"""
    sectors = (size + 511) // 512
    k, n = 9, sectors
    while n > BITS:
        n = (n + 1) // 2
        k += 1
    return k, n


def marked(size, marks):
    k, n = groups_of(size)
    out = set()
    for pos, cnt in marks:
        if cnt == 0:
            continue
        first, last = pos >> k, min((pos + cnt - 1) >> k, 0xFFFF)
        if first > 0xFFFF:
            continue
        out.update(g for g in range(first, last + 1) if g < n)
    return out


def build_image(work):
    img = f32.Image(8)
    d = img.add_dir(img.root, "D", "D", 1)
    for i, (name, dev, path, size, frag, _) in enumerate(SCENARIOS):
        fname = path.rsplit("/", 1)[1]
        sname, sext = fname.split(".")
        img.add_file(path, d, fname, sname, sext, file_data(size, i), fragmented=frag)
    img.add_file(OLD[0], d, "O.DSK", "O", "DSK", file_data(OLD[1], len(SCENARIOS)))
    path = os.path.join(work, "sd.img")
    img.write(path)
    img.write(os.path.join(work, "before.img"))         # the same, kept
    return img, path


def changed_sectors(a, b):
    """the sectors in which the images a and b differ"""
    out, off, chunk = [], 0, 1 << 20
    with open(a, "rb") as fa, open(b, "rb") as fb:
        while True:
            ca, cb = fa.read(chunk), fb.read(chunk)
            if not ca and not cb:
                return out
            if ca != cb:
                out += [(off + p) // SECTOR for p in range(0, max(len(ca), len(cb)), SECTOR)
                        if ca[p:p + SECTOR] != cb[p:p + SECTOR]]
            off += chunk


def vdsector_copy(mutant=None):
    s = open(os.path.join(HERE, "..", "vdsector.asm")).read()
    if mutant:
        if s.count(mutant[1]) != 1:
            sys.exit(f"mutant {mutant[0]}: pattern found {s.count(mutant[1])} times")
        s = s.replace(mutant[1], mutant[2])
    win = "_VDS_WIN        MOVE    M2M$RAMROM_4KWIN, R8\n                MOVE    R2, @R8\n                RET\n"
    if s.count(win) != 1:
        sys.exit("vdsector.asm: _VDS_WIN not found")
    s = s.replace(win, "_VDS_WIN        MOVE    R2, R8\n                RBRA    TB_SELWIN, 1\n")
    for old, new in [("M2M$RAMROM_DEV", "TB_RAMROM_DEV"), ("M2M$RAMROM_DATA", "TB_MB")]:
        if old not in s and not mutant:                 # (a mutant may remove it)
            sys.exit(f"vdsector.asm: {old!r} not found")
        s = s.replace(old, new)
    if "M2M$" in s:
        sys.exit("vdsector.asm: another M2M$ register is used, the testbed does not know it")
    return s


def gen_scenarios(old):
    out = [f"TB_OLDF         .DW     {1 if old else 0}", f'TB_OLDP         .ASCII_W "{OLD[0]}"',"TB_SCEN         .DW     " + ", ".join(f"TBS{i}" for i in range(len(SCENARIOS))) + ", 0"]
    for i, (name, dev, path, size, frag, marks) in enumerate(SCENARIOS):
        out.append(f"TBS{i}".ljust(16) + f".DW     {i}, {0 if dev == 'S' else 1}, {i}, 1, TBP{i}, {len(marks)}")
        for pos, cnt in marks:
            out.append(" " * 16 + f".DW     0x{pos & 0xFFFF:04X}, 0x{pos >> 16:04X}, 0x{cnt:04X}")
        out.append(f"TBP{i}".ljust(16) + f'.ASCII_W "{path}"')
    return "\n".join(out) + "\n"


def run(work, mutant=None):
    img, path = build_image(work)
    open(os.path.join(HERE, "vdsector_test_gen.asm"), "w").write(gen_scenarios(mutant is None))
    open(os.path.join(HERE, "vdsector_tb.asm"), "w").write(vdsector_copy(mutant))
    r = subprocess.run([ASM, TESTBED + ".asm"], cwd=HERE, capture_output=True, text=True)
    if r.returncode or not os.path.exists(os.path.join(HERE, TESTBED + ".out")):
        print(r.stdout[-2000:], r.stderr[-2000:])
        sys.exit("assembly failed")
    log = os.path.join(work, "sd.log")
    if os.path.exists(log):
        os.remove(log)
    env = dict(os.environ, QNICE_SD_LOG=log)
    try:
        r = subprocess.run([EMU, "-a", path, "-b", "0x8000", MONITOR, os.path.join(HERE, TESTBED + ".out")],
                           capture_output=True, text=True, timeout=300 if mutant else 1200,
                           stdin=subprocess.DEVNULL, env=env)
    except subprocess.TimeoutExpired:
        ERRORS.append("the testbed did not finish (timeout)")
        return
    lines = [l.strip().upper() for l in r.stdout.replace("\r", "").splitlines() if l.strip()]
    fatal = [l for l in lines if l.startswith("FATAL")]
    if fatal:
        ERRORS.append(f"FATAL was called: {fatal[0]}")
        if not mutant:
            print("\n".join(lines[-12:]))
        return
    if "END" not in lines:
        ERRORS.append("the testbed did not finish")
        if not mutant:
            print("\n".join(lines[-12:]))
        return
    sdlog = [l.split() for l in open(log).read().splitlines()] if os.path.exists(log) else []
    writes = [int(x[1], 16) for x in sdlog if x[0] == "W"]
    errs = [x for x in sdlog if x[0] not in ("R", "W", "RESET")]
    fill = int([l for l in lines if l.startswith("C ")][0].split()[1], 16)

    # split into scenarios: F <n>, K, B..., D or X
    res, cur = [], None
    for l in lines:
        if l.startswith("F "):
            cur = {"n": int(l.split()[1], 16), "k": None, "b": [], "d": None, "x": False}
            res.append(cur)
        elif cur is not None and l.startswith("K "):
            cur["k"] = [int(v, 16) for v in l.split()[1:]]
        elif cur is not None and l.startswith("B "):
            cur["b"] += [int(v, 16) for v in l.split()[1:]]
        elif cur is not None and l.startswith("D "):
            cur["d"] = [int(v, 16) for v in l.split()[1:]]
        elif cur is not None and l == "X":
            cur["x"] = True
    check(len(res) == len(SCENARIOS), f"all {len(SCENARIOS)} scenarios ran")
    check(not errs, f"no failed SD card command ({errs[:3]})")

    expected_writes, owner = [], {}
    for i, (name, dev, fpath, size, frag, marks) in enumerate(SCENARIOS):
        x = res[i] if i < len(res) else None
        k, n = groups_of(size)
        g = marked(size, marks)
        bits = [0] * 90
        for v in g:
            bits[v // 16] |= 1 << (v % 16)
        if x is None:
            continue
        check(x["k"] == [k, n, 0], f"{name}: 9 + s = {k}, {n} groups, nothing behind the bitmap ({x['k']})")
        check(x["b"] == bits, f"{name}: the bitmap holds exactly the {len(g)} marked groups")
        if x["x"] or not x["d"]:
            check(False, f"{name}: VDS_STEP reports the drive as clean in the end")
            continue
        steps = x["d"][0] << 16 | x["d"][1]
        instr = x["d"][2] << 16 | x["d"][3]
        again, dirty, badsel, nfill = x["d"][4:8]
        check(again == 1 and dirty == 0 and badsel == 0,
              f"{name}: clean in the end, one more call is clean, the buffer of the file is clean, "
              f"the mount buffer was selected (again {again}, dirty {dirty}, badsel {badsel})")
        # the file and the sectors
        data = img.read_file(path, fpath, size)
        exp = bytearray(file_data(size, i))
        secs = []
        for v in sorted(g):
            lo, hi = v << k, min((v + 1) << k, size)
            exp[lo:hi] = bytes(b ^ 0xFF for b in exp[lo:hi])
            secs.extend(range(lo // SECTOR, (hi + SECTOR - 1) // SECTOR))
        bad = [] if data == bytes(exp) else [p for p in range(size) if data[p] != exp[p]]
        check(not bad, f"{name}: the image file holds the mount buffer exactly in the marked groups"
              + (f" ({len(bad)} bytes differ, first at {bad[0]})" if bad else ""))
        chain = img.files[fpath]["chain"]
        lbas = [img.clus_lba(chain[s // img.spc]) + s % img.spc for s in secs]
        expected_writes += lbas
        owner.update((l, name) for l in lbas)
        sectors = len(secs)
        net = instr - nfill * fill
        if sectors and not QUIET:
            print(f"        {name}: {sectors} sectors in {steps} calls, {net:,} instructions "
                  f"({net / sectors:,.0f} per sector, the fillings of the testbed subtracted)")
        if name == "C":
            check(net / sectors < 8000, f"{name}: fast path, less than 8000 instructions per sector "
                  f"({net / sectors:,.0f})")
            check(steps == sectors + 1, f"{name}: one call per sector plus the one that reports clean ({steps})")
        if name == "G":
            check(net / sectors > 40000, f"{name}: byte path of another device ({net / sectors:,.0f} per sector)")
    if mutant is None:
        o = [l for l in lines if l.startswith("O ")]
        check(len(o) == 1, "the old write-back ran")
        if o:
            old = int(o[0].split()[1], 16) << 16 | int(o[0].split()[2], 16)
            print(f"        old write-back (before P3), any write: the whole image, "
                  f"{OLD[1] // SECTOR} sectors, {old:,} instructions ({old / OLD[1]:,.1f} per byte), "
                  f"at least")
        expected_writes += sorted(img.file_lbas(OLD[0]))
    if not QUIET:                   # SD reads up to the last write of a scenario
        reads, pending = {}, 0
        for x in sdlog:
            if x[0] == "R":
                pending += 1
            elif x[0] == "W" and int(x[1], 16) in owner:
                n = owner[int(x[1], 16)]
                reads[n] = reads.get(n, 0) + pending
                pending = 0
        print("        SD card reads (each counted with the next write; opening the file included): "
              + ", ".join(f"{n} {reads.get(n, 0)}" for n, *_ in SCENARIOS))
    check(writes == expected_writes,
          f"the SD card: exactly the {len(expected_writes)} sectors of the marked groups were written, "
          f"in this order, each once ({len(writes)} writes)")
    changed = changed_sectors(os.path.join(work, "before.img"), path)
    files = img.file_lbas(OLD[0]) if mutant is None else set()
    for (name, dev, fpath, size, frag, marks) in SCENARIOS:
        files |= img.file_lbas(fpath)
    outside = [s for s in changed if s not in files]
    check(not outside and set(changed) <= set(expected_writes),
          f"no sector outside of the written ones changed ({len(changed)} changed, "
          f"{len(outside)} outside of the image files)")


def main():
    global ERRORS, QUIET
    keep = "--keep" in sys.argv
    work = tempfile.mkdtemp(prefix="vdsector_test.")
    missed = []
    try:
        run(work)
        if "--mutants" in sys.argv and not ERRORS:
            QUIET = True
            print("mutants (each must make the test fail):")
            for m in MUTANTS:
                ERRORS = []
                run(work, m)
                print(f"  {'ok  ' if ERRORS else 'FAIL'}  {m[0]}: " + (f"caught by: {ERRORS[0]}" if ERRORS else "not caught"))
                if not ERRORS:
                    missed.append(m[0])
            ERRORS = [f"mutant {n} not caught" for n in missed]
    finally:
        if keep:
            print("work folder kept:", work)
        else:
            shutil.rmtree(work, ignore_errors=True)
        for f in os.listdir(HERE):
            if f.startswith((TESTBED + ".", "vdsector_tb.")) and not f.endswith((".asm", ".py")) \
                    or f in ("vdsector_tb.asm", "vdsector_test_gen.asm"):
                os.remove(os.path.join(HERE, f))
    print("RESULT: PASS" if not ERRORS else f"RESULT: FAIL ({len(ERRORS)})")
    return 0 if not ERRORS else 1


if __name__ == "__main__":
    sys.exit(main())
