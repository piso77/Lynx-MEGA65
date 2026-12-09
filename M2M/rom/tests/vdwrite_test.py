#!/usr/bin/env python3
"""
Headless test of the write path of a virtual drive in the Shell: the real
HANDLE_DRV_WR and FLUSH_CACHE (cut out of ../shell.asm on every run) with the
real sector write-back (../vdsector.asm), the FAT32 library of the Monitor
and the SD card of the QNICE emulator (vdwrite_test.asm).

The registers of vdrives.vhd are a model in the stubs of VD_DRV_READ,
VD_DRV_WRITE and VD_CAD_WRITE: dirty, flushing, flush start and the latch of
sd_wr_i follow the rules of vdrives.vhd (a write that arrives while the
cache is dirty restarts the delay and stops the flushing at once; an
acknowledge with a latched write makes the cache dirty; dirty = 0 stops the
flushing). The mount buffer has three windows of 4K (TB_PAGE).

The script: four writes of the core, among them one above 64 KB and the
last sector of a 720 KB image; FLUSH_CACHE before the two seconds are over
(nothing happens), the start of the flushing, two sectors, a write of the
core in the middle of the flushing (the flushing stops and goes on two
seconds later), a sector written twice, and the race: a write that arrives
while the last call of FLUSH_CACHE declares the cache clean. The Shell
serves that write afterwards, and it must reach the SD card all the same
(the dirty flag that HANDLE_DRV_WR sets).

Checked: the state of the model after every step, the number of calls of
FLUSH_CACHE until the cache is clean, the order of the sectors written to
the SD card (each one once per flushing), the image file (every sector
holds the last data the core wrote to it, all others the old contents), no
access to the mount buffer with another device selected, no access to an
unknown register.

Run it from anywhere:   python3 vdwrite_test.py [--keep] [--mutants]
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import vdsector_test as vt                                   # noqa: E402

f32 = vt.f32
TESTBED = "vdwrite_test"
ERRORS = []
QUIET = False
SECTOR = 512
FILE = ("/D/T.DSK", 737280)
REGS = ["VD_BYTES_L", "VD_BYTES_H", "VD_SIZEB", "VD_4K_WIN", "VD_4K_OFFS", "VD_B_ADDR",
        "VD_B_DIN", "VD_ACK", "VD_CACHE_DIRTY", "VD_CACHE_FLUSHING", "VD_CACHE_FLUSH_ST"]


def W(lba, seed, code=1):
    b = lba * SECTOR
    return [code, b & 0xFFFF, b >> 16, b >> 12, b & 0xFFF, seed]


# the script: (event words, expected output line or None)
SCRIPT = [
    (W(0, 0x11), None), (W(1, 0x22), None), (W(136, 0x33), None), (W(1439, 0x44), None),
    ([7], "S 0001 0000 0000 0000 0004 0000"),
    ([5, 3], None),                                     # the delay is not over
    ([7], "S 0001 0000 0000 0000 0004 0000"),
    ([4], None),
    ([7], "S 0001 0000 0001 0000 0004 0000"),
    ([5, 1], None),                                     # start
    ([7], "S 0001 0001 0000 0000 0004 0000"),
    ([5, 2], None),                                     # sectors 0 and 1
    (W(5, 0x55), None),                                 # a write stops it
    ([7], "S 0001 0000 0000 0000 0005 0000"),
    ([5, 2], None),
    (W(1, 0x66), None),                                 # sector 1 again
    ([4], None),
    ([6], "U 0006"),                                    # start, 1 5 136 1439, clean
    ([7], "S 0000 0000 0000 0000 0006 0000"),
    (W(2, 0x77), None),
    (W(3, 0x88, 2), None),                              # the race
    ([4], None),
    ([6], "U 0003"),                                    # start, 2, clean
    ([7], "S 0000 0000 0000 0000 0007 0002"),
    ([3], None),                                        # served afterwards
    ([7], "S 0001 0000 0000 0000 0008 0000"),
    ([4], None),
    ([6], "U 0003"),                                    # start, 3, clean
    ([7], "S 0000 0000 0000 0000 0008 0000"),
    ([4], None), ([5, 2], None),                        # clean: nothing
    ([7], "S 0000 0000 0000 0000 0008 0000"),
]
WRITES = [0, 1, 1, 5, 136, 1439, 2, 3]                  # sectors, in this order
LAST = {0: 0x11, 1: 0x66, 2: 0x77, 3: 0x88, 5: 0x55, 136: 0x33, 1439: 0x44}

# name, file ("shell" or "vdsector"), text, replacement
MUTANTS = [
    ("no_dirty_in_handle_drv_wr", "shell",
     "                MOVE    VD_CACHE_DIRTY, R9      ; R8: still the drive\n"
     "                MOVE    1, R10\n                RSUB    VD_DRV_WRITE, 1\n", ""),
    ("mark_position_words_swapped", "shell",
     "                MOVE    R2, R9                  ; position: low word\n"
     "                MOVE    R1, R10                 ; position: high word\n",
     "                MOVE    R1, R9\n                MOVE    R2, R10\n"),
    ("no_mark", "shell", "                RSUB    VDS_MARK, 1\n", ""),
    ("clean_after_every_sector", "shell",
     "                CMP     1, R8\n                RBRA    _FC_RET, !Z\n                MOVE    R0, R8\n"
     "                MOVE    VD_CACHE_DIRTY, R9\n",
     "                MOVE    R0, R8\n                MOVE    VD_CACHE_DIRTY, R9\n"),
    ("flushing_never_set", "shell",
     "_FC_START       MOVE    R0, R8\n                MOVE    VD_CACHE_FLUSHING, R9\n"
     "                MOVE    1, R10\n                RSUB    VD_DRV_WRITE, 1\n",
     "_FC_START       MOVE    R0, R8\n"),
    ("no_device_select", "vdsector",
     "                MOVE    M2M$RAMROM_DEV, R9\n                MOVE    @R8, @R9\n", ""),
]


def check(ok, what):
    if not QUIET:
        print(("  ok    " if ok else "  FAIL  ") + what)
    if not ok:
        ERRORS.append(what)


def cut(src, start, end):
    a = src.find(start)
    b = src.find(end, a)
    if a < 0 or b < 0 or src.find(start, a + 1) >= 0:
        sys.exit(f"cannot cut {start.split()[0]} out of shell.asm")
    return src[a:b + len(end)]


def code_under_test(mutant=None):
    shell = open(os.path.join(HERE, "..", "shell.asm")).read()
    hdw = cut(shell, "HANDLE_DRV_WR   SYSCALL(enter, 1)\n", "_HDW_RET        SYSCALL(leave, 1)\n                RET\n")
    fc = cut(shell, "FLUSH_CACHE     SYSCALL(enter, 1)\n", "_FC_RET         SYSCALL(leave, 1)\n                RET\n")
    code = hdw + "\n" + fc
    if mutant and mutant[1] == "shell":
        if code.count(mutant[2]) != 1:
            sys.exit(f"mutant {mutant[0]}: pattern found {code.count(mutant[2])} times")
        code = code.replace(mutant[2], mutant[3])
    win = "                MOVE    M2M$RAMROM_4KWIN, R8\n                MOVE    R4, @R8\n"
    if code.count(win) != 1:
        sys.exit("HANDLE_DRV_WR: the selection of the window was not found")
    code = code.replace(win, "                MOVE    R4, R8\n                RSUB    TB_PAGE, 1\n")
    for old, new in [("M2M$RAMROM_DEV", "TB_RAMROM_DEV"), ("M2M$RAMROM_DATA", "TB_MB")]:
        code = code.replace(old, new)
    if "M2M$" in code:
        sys.exit("HANDLE_DRV_WR / FLUSH_CACHE: another M2M$ register is used, the testbed does not know it")
    vds = vt.vdsector_copy((mutant[0], mutant[2], mutant[3])
                           if mutant and mutant[1] == "vdsector" else None)
    vds = vds.replace("RBRA    TB_SELWIN, 1", "RBRA    TB_PAGE, 1")
    return code + "\n" + vds


def gen():
    sysdef = open(os.path.join(HERE, "..", "sysdef.asm")).read()
    out = []
    for r in REGS:
        m = re.search(r"^" + re.escape(r) + r"\s+\.EQU\s+(0x[0-9A-Fa-f]+)", sysdef, re.M)
        if not m:
            sys.exit(f"{r} not found in sysdef.asm")
        out.append(f"{r:<20}.EQU    {m.group(1)}")
    out.append(f'TB_PATH         .ASCII_W "{FILE[0]}"')
    words = [w for ev, _ in SCRIPT for w in ev] + [0]
    for i in range(0, len(words), 8):
        out.append(("TB_SCRIPT       " if i == 0 else " " * 16) + ".DW     "
                   + ", ".join(f"0x{w:04X}" for w in words[i:i + 8]))
    return "\n".join(out) + "\n"


def run(work, mutant=None):
    img = f32.Image(8)
    d = img.add_dir(img.root, "D", "D", 1)
    img.add_file(FILE[0], d, "T.DSK", "T", "DSK", vt.file_data(FILE[1], 0), fragmented=True)
    path = os.path.join(work, "sd.img")
    img.write(path)
    img.write(os.path.join(work, "before.img"))
    open(os.path.join(HERE, "vdwrite_tb.asm"), "w").write(code_under_test(mutant))
    open(os.path.join(HERE, "vdwrite_test_gen.asm"), "w").write(gen())
    r = subprocess.run([vt.ASM, TESTBED + ".asm"], cwd=HERE, capture_output=True, text=True)
    if r.returncode or not os.path.exists(os.path.join(HERE, TESTBED + ".out")):
        print(r.stdout[-2000:], r.stderr[-2000:])
        sys.exit("assembly failed")
    lis = open(os.path.join(HERE, TESTBED + ".lis")).read()
    m = re.search(r"TB_LASTWORD\s*:\s*0x([0-9A-F]+)", lis)
    if not m or int(m.group(1), 16) >= 0x9000:
        sys.exit("the testbed reaches the first slot of the mount buffer at 0x9000")
    log = os.path.join(work, "sd.log")
    if os.path.exists(log):
        os.remove(log)
    try:
        r = subprocess.run([vt.EMU, "-a", path, "-b", "0x8000", vt.MONITOR, os.path.join(HERE, TESTBED + ".out")],
                           capture_output=True, text=True, timeout=600, stdin=subprocess.DEVNULL,
                           env=dict(os.environ, QNICE_SD_LOG=log))
    except subprocess.TimeoutExpired:
        ERRORS.append("the testbed did not finish (timeout)")
        return
    lines = [l.strip().upper() for l in r.stdout.replace("\r", "").splitlines() if l.strip()]
    lines = [l for l in lines if l[:2] in ("S ", "U ", "E ", "B ") or l.startswith("FATAL") or l == "END"]
    fatal = [l for l in lines if l.startswith("FATAL") or l.startswith("E ")]
    check(not fatal, f"no FATAL, no error of the testbed ({fatal[:2]})")
    check("END" in lines, "the testbed finished")
    got = [l for l in lines if l[:2] in ("S ", "U ")]
    exp = [e for _, e in SCRIPT if e]
    for k, e in enumerate(exp):
        g = got[k] if k < len(got) else "(nothing)"
        ok = g == e
        if not ok or not QUIET:
            check(ok, f"step {k + 1}: {e}" + ("" if ok else f" (got {g})"))
        if not ok:
            break
    b = [l for l in lines if l.startswith("B ")]
    check(b == ["B 0000 0000"], f"the mount buffer was always read with its device selected, "
          f"no unknown register ({b})")
    sdlog = [l.split() for l in open(log).read().splitlines()] if os.path.exists(log) else []
    chain = img.files[FILE[0]]["chain"]
    lba = lambda s: img.clus_lba(chain[s // img.spc]) + s % img.spc
    writes = [int(x[1], 16) for x in sdlog if x[0] == "W"]
    check(writes == [lba(s) for s in WRITES], f"the SD card: the sectors {WRITES} were written, "
          f"in this order ({len(writes)} writes)")
    data = img.read_file(path, FILE[0], FILE[1])
    expd = bytearray(vt.file_data(FILE[1], 0))
    for s, seed in LAST.items():
        expd[s * SECTOR:(s + 1) * SECTOR] = bytes((seed + 3 * i) & 0xFF for i in range(SECTOR))
    bad = sorted({p // SECTOR for p in range(FILE[1]) if data[p] != expd[p]}) if data != bytes(expd) else []
    check(not bad, "the image file: every sector holds the last data the core wrote to it, "
          f"all others their old contents" + (f" (sectors that differ: {bad[:8]})" if bad else ""))
    changed = vt.changed_sectors(os.path.join(work, "before.img"), path)
    check(set(changed) == {lba(s) for s in LAST}, f"no other sector of the SD card changed "
          f"({len(changed)} changed)")


def main():
    global ERRORS, QUIET
    keep = "--keep" in sys.argv
    work = tempfile.mkdtemp(prefix="vdwrite_test.")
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
            if f.startswith((TESTBED + ".", "vdwrite_tb.")) and not f.endswith((".asm", ".py")) \
                    or f in ("vdwrite_tb.asm", "vdwrite_test_gen.asm"):
                os.remove(os.path.join(HERE, f))
    print("RESULT: PASS" if not ERRORS else f"RESULT: FAIL ({len(ERRORS)})")
    return 0 if not ERRORS else 1


if __name__ == "__main__":
    sys.exit(main())
