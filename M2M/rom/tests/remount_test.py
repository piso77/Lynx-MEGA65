#!/usr/bin/env python3
"""
Headless test of "mount, save, unmount, mount again" of a virtual drive: the
FAT32 calls of DIRBROWSE_READ, LOAD_IMAGE (with the real LI_COPY) and
FLUSH_CACHE in the order of the Shell (remount_test.asm).

After the save, the second mount must copy the NEW contents, and the file in
the SD card image must hold them too; every other byte of the image must be
unchanged.

Run it from anywhere:   python3 remount_test.py [--keep]
"""

import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import loadcopy_test as lc                                   # noqa: E402

TESTBED = "remount_test"
ERRORS = []


def check(ok, what):
    print(("  ok    " if ok else "  FAIL  ") + what)
    if not ok:
        ERRORS.append(what)


def new_byte(i):
    lo, hi = i & 0xFFFF, i >> 16
    return ((lo & 0xFF) ^ (lo >> 8) ^ ((hi << 4) & 0xFF) ^ 0xA5) & 0xFF


def main():
    keep = "--keep" in sys.argv
    work = tempfile.mkdtemp(prefix="remount_test.")
    try:
        files, img, _ = lc.build_image(work)
        before = open(img, "rb").read()
        old = open(dict(files)["/PLAIN/GAME.D64"], "rb").read()
        new = bytes(new_byte(i) for i in range(len(old)))
        offset = before.find(old)
        if offset < 0:                  # the first match: BIG.D81 (written
            sys.exit("GAME.D64 not found in the image")  # later) repeats it

        open(os.path.join(HERE, "remount_tb.asm"), "w").write(lc.loadcopy_copy())
        r = subprocess.run([lc.ASM, TESTBED + ".asm"], cwd=HERE, capture_output=True, text=True)
        if r.returncode or not os.path.exists(os.path.join(HERE, TESTBED + ".out")):
            print(r.stdout[-2000:], r.stderr[-2000:])
            sys.exit("assembly failed")
        r = subprocess.run([lc.EMU, "-a", img, "-b", "0x8000", lc.MONITOR, os.path.join(HERE, TESTBED + ".out")],
                           capture_output=True, text=True, timeout=1800, stdin=subprocess.DEVNULL)
        lines = [l.strip().upper() for l in r.stdout.replace("\r", "").splitlines() if l.strip()]
        if "END" not in lines:
            print("\n".join(lines[-15:]))
            sys.exit("the testbed did not finish")
        errs = [l for l in lines if l.startswith("E ")]
        check(not errs, "no FAT32 call failed" + (f" ({errs})" if errs else ""))
        d = [l for l in lines if l.startswith("D ")]
        check(d == ["D 0000", "D 0000"], f"both copies end without error ({d})")
        after = open(img, "rb").read()
        check(after[offset:offset + len(new)] == new, "the file on the SD card holds the saved contents")
        diff = sum(1 for a, b in zip(before[:offset] + before[offset + len(old):],
                                     after[:offset] + after[offset + len(old):]) if a != b)
        check(diff == 0, f"no other byte of the SD card changed ({diff} differ)")
        m4 = lines.index("M 0004")
        w = [l for l in lines[m4:] if l.startswith("W ")]
        check(w == lc.windows(new), "the second mount copies the saved contents")
        if w != lc.windows(new) and w == lc.windows(old):
            print("        (it copied the OLD contents)")
        elif w != lc.windows(new):
            bad = [k for k, (a, b) in enumerate(zip(w, lc.windows(new))) if a != b]
            print(f"        {len(bad)} of {len(w)} windows differ, first: {bad[:8]}")
    finally:
        if keep:
            print("work folder kept:", work)
        else:
            shutil.rmtree(work, ignore_errors=True)
        for f in os.listdir(HERE):
            if f.startswith((TESTBED + ".", "remount_tb.")) and not f.endswith((".asm", ".py")) \
                    or f == "remount_tb.asm":
                os.remove(os.path.join(HERE, f))
    print("RESULT: PASS" if not ERRORS else f"RESULT: FAIL ({len(ERRORS)})")
    return 0 if not ERRORS else 1


if __name__ == "__main__":
    sys.exit(main())
