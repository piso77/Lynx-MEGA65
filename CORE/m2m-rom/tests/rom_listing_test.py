#!/usr/bin/env python3
"""
Lynx P4 step 2: the listing of the real Shell ROM.

qasm assembles an .EQU whose value is a symbol ("X .EQU Y") as 0xFFFF, without a warning or an
error. In main-f5b2bee3 the three windows of stick_test.asm were ".EQU M2M$RAMROM_DATA": on
hardware the stick test screen read the Shell ROM, and the sticks never reached the Lynx.

This test runs make_rom.sh (which ends with check_rom.sh) and reads m2m-rom.lis:
  - PT_REGS, PT_VRAM_C and PT_VRAM_A are M2M$RAMROM_DATA (0x7000), PT_DEVICE is C_DEV_LYNX_PAD
    of globals.vhd;
  - check_rom.sh itself: it fails on an .EQU with a symbol and on an unexpected 0xFFFF in the
    EQU-list, and passes on a comment, a number and the allowed 0xFFFF names (made-up input).

Usage:  python3 rom_listing_test.py        (ends with "RESULT: PASS")

done by Paolo Pisati <p.pisati@gmail.com> in 2026 and licensed under GPL v3
"""

import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROM = os.path.dirname(HERE)                                    # CORE/m2m-rom
CORE = os.path.dirname(ROM)
ERRORS = []


def check(ok, what):
    print(("  ok    " if ok else "  FAIL  ") + what)
    if not ok:
        ERRORS.append(what)


def equs(lis):
    a = lis.find("EQU-list:")
    b = lis.find("Label-list:", a)
    part = lis[a:b] if a >= 0 else ""
    return {n: int(v, 16) for n, v in re.findall(r"([A-Za-z_$][A-Za-z0-9_$.]*)\s+:\s+0x([0-9A-Fa-f]{4})", part)}


def check_rom(files):
    """check_rom.sh on a folder with the given files; returns its exit code"""
    with tempfile.TemporaryDirectory() as d:
        for name, text in files.items():
            open(os.path.join(d, name), "w").write(text)
        r = subprocess.run([os.path.join(ROM, "check_rom.sh"), d], capture_output=True, text=True)
        return r.returncode


def listing(equ_lines):
    return ("000001  0000  0000    MOVE R0, R1\n\nEQU-list:\n" + "-" * 40 + "\n" + equ_lines
            + "\n\nLabel-list:\n" + "-" * 40 + "\nSOME_LABEL              : 0xFFFF    \n")


def main():
    env = dict(os.environ)
    env.pop("DISPLAY", None)                                   # make_rom.sh: no xclip
    r = subprocess.run(["./make_rom.sh"], cwd=ROM, capture_output=True, text=True, env=env,
                       stdin=subprocess.DEVNULL, timeout=600)
    check(r.returncode == 0, "make_rom.sh (with check_rom.sh) passes"
          + ("" if r.returncode == 0 else ": " + (r.stdout + r.stderr).strip().splitlines()[-1]))
    print("  " + next((l for l in r.stdout.splitlines() if l.startswith("Shell ROM:")), "Shell ROM: ?"))
    e = equs(open(os.path.join(ROM, "m2m-rom.lis")).read())
    window = e.get("M2M$RAMROM_DATA")
    check(window == 0x7000, f"M2M$RAMROM_DATA is 0x7000 ({window})")
    for n in ("PT_REGS", "PT_VRAM_C", "PT_VRAM_A"):
        check(e.get(n) == window, f"{n} is M2M$RAMROM_DATA in the listing ({e.get(n)})")
    g = open(os.path.join(CORE, "vhdl", "globals.vhd")).read()
    m = re.search(r'constant C_DEV_LYNX_PAD\s*:\s*std_logic_vector\(15 downto 0\)\s*:=\s*x"([0-9A-Fa-f]{4})"', g)
    dev = int(m.group(1), 16) if m else None
    check(dev is not None and e.get("PT_DEVICE") == dev,
          f"PT_DEVICE is C_DEV_LYNX_PAD of globals.vhd ({e.get('PT_DEVICE')}, {dev})")

    good = listing("CRTROM_CSR_4KWIN        : 0xFFFF    LYNX_FLT_SAME           : 0xFFFF    X : 0x7000")
    check(check_rom({"a.asm": "X               .EQU    0x7000  ; = Y\n; Z .EQU W\n", "m2m-rom.lis": good}) == 0,
          "check_rom.sh passes a number, a comment and the allowed 0xFFFF names")
    check(check_rom({"a.asm": "PT_REGS         .EQU    M2M$RAMROM_DATA\n", "m2m-rom.lis": good}) != 0,
          "check_rom.sh fails on an .EQU whose value is a symbol")
    check(check_rom({"a.asm": "  x .equ _Y\n", "m2m-rom.lis": good}) != 0,
          "check_rom.sh fails on it in lower case and with a leading blank")
    check(check_rom({"a.asm": "X .EQU 1\n", "m2m-rom.lis": listing("PT_REGS                 : 0xFFFF")}) != 0,
          "check_rom.sh fails on an unexpected 0xFFFF in the EQU-list")
    check(check_rom({"a.asm": "X .EQU 1\n", "m2m-rom.lis": "no lists\n"}) != 0,
          "check_rom.sh fails on a listing without an EQU-list")
    print("RESULT: " + ("PASS" if not ERRORS else f"FAIL ({len(ERRORS)})"))
    return 1 if ERRORS else 0


if __name__ == "__main__":
    sys.exit(main())
