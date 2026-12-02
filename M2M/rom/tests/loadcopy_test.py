#!/usr/bin/env python3
"""
Headless test of LI_COPY (../loadcopy.asm), the copy loop of LOAD_IMAGE.

The SD card of the QNICE emulator holds a FAT32 image that this script builds
with QNICE's test_programs/fat32_chain.py (4 KB clusters, files of the sizes
around the sector and window borders, a D64, a fragmented file), so every
file can be copied through two devices: the SD card (sector-wise path) and a
generic device (byte-wise path). loadcopy_test.asm runs the real LI_COPY into a mount
buffer in RAM and prints every finished 4K window as checksums; this script
compares them with the source files, checks the progress count, the error
code and the device selection, and prints the instructions per byte.

Run it from anywhere:   python3 loadcopy_test.py [--keep] [--mutants]

--mutants also runs copies of loadcopy.asm with one deliberate bug each;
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

# (path in the image, size, fragmented): sizes around the sector (512) and
# window (4096) borders, a 35-track D64 and a fragmented file
FILES = [("/EMPTY.BIN", 0, False), ("/ONE.BIN", 1, False), ("/S511.BIN", 511, False),
         ("/S512.BIN", 512, False), ("/S513.BIN", 513, False), ("/W4095.BIN", 4095, False),
         ("/W4096.BIN", 4096, False), ("/W4097.BIN", 4097, False), ("/W8192.BIN", 8192, False),
         ("/PLAIN/GAME.D64", 174848, False), ("/PLAIN/FRAG.PRG", 30001, True),
         ("/PLAIN/BIG.D81", 819200, False)]


def build_image(work):
    """the FAT32 image and the files: ([(path, local copy)], image, total bytes)"""
    img = f32.Image(8)
    sub = img.add_dir(img.root, "PLAIN", "PLAIN", 1)
    files, total = [], 0
    for i, (path, size, frag) in enumerate(FILES):
        data = bytes((x * 7 + (x >> 8) * 13 + i * 31) & 0xFF for x in range(size))
        name = path.rsplit("/", 1)[1]
        sname, sext = name.split(".")
        parent = sub if path.startswith("/PLAIN/") else img.root
        img.add_file(path, parent, name, sname, sext, data, fragmented=frag)
        local = os.path.join(work, "f%02d.bin" % i)
        open(local, "wb").write(data)
        files.append((path, local))
        total += size
    path = os.path.join(work, "sd.img")
    img.write(path)
    return files, path, total

TESTBED = "loadcopy_test"
ERRORS = []
QUIET = False

# name, text in ../loadcopy.asm, its replacement
MUTANTS = [
    ("access_not_advanced", "                ADD     R4, @R8++\n                ADDC    0, @R8\n", ""),
    ("past_end_of_file", "                RBRA    _LIC_DEV, N             ; of the sector? (R9 > R4: no)\n                MOVE    R9, R4\n",
     "                RBRA    _LIC_DEV, 1\n"),
    ("sd_position_stuck", "_LIC_SD_LOOP    MOVE    R9, @R7\n                MOVE    @R10, @R2++\n                ADD     1, R9\n",
     "_LIC_SD_LOOP    MOVE    R9, @R7\n                MOVE    @R10, @R2++\n"),
]


def check(ok, what):
    if not QUIET:
        print(("  ok    " if ok else "  FAIL  ") + what)
    if not ok:
        ERRORS.append(what)


def windows(data):
    """the W lines of a file: one per full 4K window, then the (partial, maybe empty) last one"""
    out = []
    for k in range(0, len(data) // 4096 * 4096 + 1, 4096):
        chunk = data[k:k + 4096]
        if len(chunk) == 4096 and k + 4096 == len(data):
            out.append(chunk)
            out.append(b"")                                  # the window after a full last one
            break
        out.append(chunk)
    res = []
    for c in out:
        x = 0
        for b in c:
            x ^= b
        res.append(f"W {sum(c) & 0xFFFF:04X} {x:04X}")
    return res


def loadcopy_copy(mutant=None):
    s = open(os.path.join(HERE, "..", "loadcopy.asm")).read()
    if mutant:
        if s.count(mutant[1]) != 1:
            sys.exit(f"mutant {mutant[0]}: pattern found {s.count(mutant[1])} times")
        s = s.replace(mutant[1], mutant[2])
    for old, new in [("M2M$RAMROM_DEV", "TB_RAMROM_DEV"), ("M2M$RAMROM_4KWIN", "TB_4KWIN"),
                     ("M2M$RAMROM_DATA", "TB_MB"), ("LI_NEXTWIN      ADD", "LI_NEXTWIN_HW   ADD")]:
        if old not in s:
            sys.exit(f"loadcopy.asm: {old!r} not found")
        s = s.replace(old, new)
    return s


def main():
    global ERRORS, QUIET
    keep = "--keep" in sys.argv
    work = tempfile.mkdtemp(prefix="loadcopy_test.")
    missed = []
    try:
        files, img, total = build_image(work)
        run(files, img, total)
        if "--mutants" in sys.argv and not ERRORS:
            QUIET = True
            print("mutants (each must make the test fail):")
            for m in MUTANTS:
                ERRORS = []
                run(files, img, total, m)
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
                if f.startswith((TESTBED + ".", "loadcopy_test_gen.", "loadcopy_tb.")) and \
                        not f.endswith((".asm", ".py")) or f in ("loadcopy_test_gen.asm", "loadcopy_tb.asm"):
                    os.remove(os.path.join(HERE, f))
    print("RESULT: PASS" if not ERRORS else f"RESULT: FAIL ({len(ERRORS)})")
    return 0 if not ERRORS else 1


def run(files, img, total, mutant=None):
    if True:
        gen = [f"TB_LAST_LO      .EQU    0x{(total - 1) & 0xFFFF:04X}",
               f"TB_LAST_HI      .EQU    0x{(total - 1) >> 16:04X}"]
        refs = [f"TBF{i}" for i in range(len(files))] + ["0"]
        for k in range(0, len(refs), 8):
            gen.append(("TB_FILES" if k == 0 else "").ljust(16) + ".DW     " + ", ".join(refs[k:k + 8]))
        for i, (fat, _) in enumerate(files):
            words = [f"0x{ord(c):04X}" for c in fat] + ["0x0000"]
            for k in range(0, len(words), 8):
                gen.append((f"TBF{i}" if k == 0 else "").ljust(16) + ".DW     " + ", ".join(words[k:k + 8]))
        open(os.path.join(HERE, "loadcopy_test_gen.asm"), "w").write("\n".join(gen) + "\n")
        open(os.path.join(HERE, "loadcopy_tb.asm"), "w").write(loadcopy_copy(mutant))
        r = subprocess.run([ASM, TESTBED + ".asm"], cwd=HERE, capture_output=True, text=True)
        if r.returncode or not os.path.exists(os.path.join(HERE, TESTBED + ".out")):
            print(r.stdout[-2000:], r.stderr[-2000:])
            sys.exit("assembly failed")
        try:
            r = subprocess.run([EMU, "-a", img, "-b", "0x8000", MONITOR, os.path.join(HERE, TESTBED + ".out")],
                               capture_output=True, text=True, timeout=600 if mutant else 1800, stdin=subprocess.DEVNULL)
        except subprocess.TimeoutExpired:
            if mutant:
                ERRORS.append("the testbed did not finish (timeout)")
                return
            raise
        lines = [l.strip().upper() for l in r.stdout.replace("\r", "").splitlines() if l.strip()]
        if "END" not in lines:
            if mutant:
                ERRORS.append("the testbed did not finish")
                return
            print("\n".join(lines[-15:]))
            sys.exit("the testbed did not finish")

        # split into runs: F <dev> <idx> ... D ...
        runs, cur = [], None
        for l in lines:
            if l.startswith("F "):
                cur = {"dev": l.split()[1], "idx": int(l.split()[2], 16), "w": [], "d": None}
                runs.append(cur)
            elif l.startswith("W ") and cur:
                cur["w"].append(l)
            elif l.startswith("D ") and cur:
                cur["d"] = [int(x, 16) for x in l.split()[1:]]
        if not QUIET:
            print(f"image: {len(files)} files, {len(runs)} copies")
        for dev, name in (("S", "SD card (sector-wise)"), ("G", "generic device (byte-wise)")):
            rs = [x for x in runs if x["dev"] == dev]
            bad_w = bad_d = 0
            for x in rs:
                data = open(files[x["idx"]][1], "rb").read()
                if x["w"] != windows(data):
                    bad_w += 1
                    if bad_w <= 2 and not QUIET:
                        print(f"        {files[x['idx']][0]}: windows differ")
                d = x["d"]
                if not d or d[0] != 0 or d[1] != 1 or (d[2] << 16 | d[3]) != len(data):
                    bad_d += 1
            check(len(rs) == len(files), f"{name}: all {len(files)} files copied")
            check(bad_w == 0, f"{name}: every window has the bytes of the file ({bad_w} files differ)")
            check(bad_d == 0, f"{name}: no error, the buffer selected at the end, progress = file size ({bad_d} wrong)")
            d64 = next((x for x in rs if files[x["idx"]][0] == "/PLAIN/GAME.D64"), None)
            if d64 and d64["d"] and not QUIET:
                n = d64["d"][4] << 16 | d64["d"][5]
                print(f"        GAME.D64 ({os.path.getsize(files[d64['idx']][1])} bytes): {n:,} instructions, "
                      f"{n / os.path.getsize(files[d64['idx']][1]):.1f} per byte")

if __name__ == "__main__":
    sys.exit(main())
