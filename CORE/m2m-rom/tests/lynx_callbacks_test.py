#!/usr/bin/env python3
"""
Headless test of the Lynx callbacks of the Shell (../m2m-rom.asm): PREP_START
(the HDMI filter, the "no boot ROM" screen), PREP_LOAD_IMAGE (size limits),
FILTER_FILES (.lnx, .lyx, .o), UNLOAD_CRTROM (eject of the cartridge) and
OSM_SEL_POST (a new HDMI filter).

The script cuts the callbacks out of m2m-rom.asm (START_FIRMWARE up to
END_OF_ROM, without the HDMI filter code of C16-MEGA65 V2.1, which has its
own tests there), links them against stubs and runs one testbed per case in
the QNICE emulator. The stubs log what the callbacks do (screen, strings,
HDMI filter, eject); Return is pressed at once. The trace, R8, R9 and the
carry are compared with a model. Then mutants of the extracted code must make
the comparison fail.

Usage:  python3 lynx_callbacks_test.py     (ends with "RESULT: PASS")
Needs:  the QNICE assembler, emulator and monitor.out (M2M/rom/tests/README.md)

Modelled on msx_callbacks_test.py of MSX-MEGA65.
done by Paolo Pisati in 2026 and licensed under GPL v3
"""

import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROMDIR = os.path.abspath(os.path.join(HERE, ".."))
REPO = os.path.abspath(os.path.join(ROMDIR, "..", ".."))
QNICE = os.path.join(REPO, "M2M", "QNICE")
ASM = os.path.join(QNICE, "assembler", "asm")
EMU = os.path.join(QNICE, "emulator", "qnice")
MONITOR = os.path.join(QNICE, "monitor", "monitor.out")

ERRORS = []
QUIET = False
LIMIT = 0x80040                                 # 512 KB + the 64-byte .lnx header


def check(ok, what):
    if not QUIET:
        print(("  ok    " if ok else "  FAIL  ") + what)
    if not ok:
        ERRORS.append(what)


def extract(mutant=None):
    src = open(os.path.join(ROMDIR, "m2m-rom.asm")).read()
    a = src.index("START_FIRMWARE  RBRA")
    b = src.index("END_OF_ROM      .DW 0")
    s = src[a:b]
    f1 = s.index("; HDMI Filter (from C64MEGA65)")
    f1 = s.rindex("; ----", 0, f1)
    f2 = s.index("VFILTERS_DEV        .EQU")
    f2 = s.index("\n", f2) + 1
    s = s[:f1] + s[f2:]
    s = s.replace('#include "shortcuts_lynx.asm"', f'#include "{ROMDIR}/shortcuts_lynx.asm"')
    s = s.replace('#include "osm_const.asm"', f'#include "{ROMDIR}/osm_const.asm"')
    # Return: the first wait (pressed, low active) and the second (released)
    k = s.index("_LMS_DOWN       MOVE    M2M$KEYBOARD, R8")
    s = s[:k] + s[k:].replace("M2M$KEYBOARD", "TB_KEY_DOWN", 1)
    k = s.index("_LMS_UP         MOVE    M2M$KEYBOARD, R8")
    s = s[:k] + s[k:].replace("M2M$KEYBOARD", "TB_KEY_UP", 1)
    if mutant:
        if s.count(mutant[1]) != 1:
            sys.exit(f"mutant {mutant[0]}: pattern found {s.count(mutant[1])} times")
        s = s.replace(mutant[1], mutant[2])
    return s


def chk_ext():
    t = open(os.path.join(REPO, "M2M", "rom", "tools.asm")).read()
    a = t.index("M2M$CHK_EXT     INCRB")
    b = t.index("\n; ---", a)
    return t[a:b]


def testbed(code, data, mutant=None):
    return f'''#include "{QNICE}/dist_kit/sysdef.asm"
#include "{QNICE}/dist_kit/monitor.def"
#include "{REPO}/M2M/rom/sysdef.asm"

                .ORG    0x8000
                MOVE    0xFEE0, SP
{code}
                MOVE    R8, R0
                MOVE    R9, R1
                MOVE    SR, R2
                MOVE    TB_S_R, R8
                SYSCALL(puts, 1)
                MOVE    R0, R8
                SYSCALL(puthex, 1)
                MOVE    TB_S_SP, R8
                SYSCALL(puts, 1)
                MOVE    R1, R8
                SYSCALL(puthex, 1)
                MOVE    TB_S_SP, R8
                SYSCALL(puts, 1)
                MOVE    R2, R8
                AND     0x0004, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                MOVE    TB_ADDRS, R0            ; the addresses of the strings
                ADD     1, R0
                MOVE    5, R1
_TB_ADDR        MOVE    TB_S_A, R8
                SYSCALL(puts, 1)
                MOVE    @R0++, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                SUB     1, R1
                RBRA    _TB_ADDR, !Z
                MOVE    TB_LOGBUF, R0
_TB_DUMP        CMP     @R0, 0
                RBRA    _TB_END, Z
                MOVE    TB_S_L, R8
                SYSCALL(puts, 1)
                MOVE    @R0++, R8
                SYSCALL(puthex, 1)
                MOVE    TB_S_SP, R8
                SYSCALL(puts, 1)
                MOVE    @R0++, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                RBRA    _TB_DUMP, 1
_TB_END         MOVE    TB_S_END, R8
                SYSCALL(puts, 1)
                HALT

; log: tag (R8) and a value (R9)
TB_LOG1         INCRB
                MOVE    TB_LOGPTR, R0
                MOVE    @R0, R1
                MOVE    R8, @R1++
                MOVE    R9, @R1++
                MOVE    0, @R1
                MOVE    R1, @R0
                DECRB
                RET

; stubs of the Shell
START_SHELL     HALT
SCR$OSM_OFF     RET
SCR$OSM_M_ON    RET
SCR$GOTOXY      RET
FRAME_FULLSCR   MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    0x0046, R8              ; "F": a full screen window
                XOR     R9, R9
                RSUB    TB_LOG1, 1
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                RET
SCR$PRINTSTR    MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R8, R9
                MOVE    0x0050, R8              ; "P": printed string
                RSUB    TB_LOG1, 1
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                RET
WAIT333MS       RET
LOAD_HDMI_FILTER MOVE   R8, @--SP
                MOVE    R9, @--SP
                MOVE    0x0048, R8              ; "H": the HDMI filter is applied
                XOR     R9, R9
                RSUB    TB_LOG1, 1
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                RET
CRTROM_M_UNLD   MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R8, R9
                MOVE    0x0055, R8              ; "U": unload
                RSUB    TB_LOG1, 1
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                RET

{chk_ext()}

{extract(mutant)}

{data}
TB_S_R          .ASCII_W "R "
TB_S_A          .ASCII_W "A "
TB_S_L          .ASCII_W "L "
TB_S_SP         .ASCII_W " "
TB_S_END        .ASCII_W "END\\n"
TB_KEY_DOWN     .DW     0x0000                  ; Return pressed (low active)
TB_KEY_UP       .DW     0xFFFF                  ; and released
TB_LOGPTR       .DW     TB_LOGBUF
TB_ADDRS        .DW     0                       ; (qasm: the first symbol of this line came out wrong)
                .DW     LYNX_S_NO_BOOT, LYNX_S_PRESS, LYNX_S_TOO_BIG, LYNX_S_EMPTY, LYNX_L_NO_BOOT
TB_LOGBUF       .DW     0
'''


ADDR_NAMES = ["LYNX_S_NO_BOOT", "LYNX_S_PRESS", "LYNX_S_TOO_BIG", "LYNX_S_EMPTY", "LYNX_L_NO_BOOT"]


def run_case(code, data, mutant=None):
    with tempfile.TemporaryDirectory() as d:
        open(os.path.join(d, "tb.asm"), "w").write(testbed(code, data, mutant))
        r = subprocess.run([ASM, "tb.asm"], cwd=d, capture_output=True, text=True)
        out = os.path.join(d, "tb.out")
        if r.returncode or not os.path.exists(out):
            if mutant:
                return None
            print(r.stdout[-3000:], r.stderr[-2000:])
            sys.exit("assembly failed")
        try:
            r = subprocess.run([EMU, "-b", "0x8000", MONITOR, out], capture_output=True, text=True,
                               timeout=120, stdin=subprocess.DEVNULL)
        except subprocess.TimeoutExpired:
            return None
        lines = [l.strip().upper() for l in r.stdout.replace("\r", "").splitlines() if l.strip()]
        if "END" not in lines:
            return None
        res = next(l for l in lines if l.startswith("R "))
        log = [tuple(int(x, 16) for x in l.split()[1:]) for l in lines if l.startswith("L ")]
        r8, r9, c = (int(x, 16) for x in res.split()[1:])
        addr = dict(zip(ADDR_NAMES, (int(l.split()[1], 16) for l in lines if l.startswith("A "))))
        names = {v: k for k, v in addr.items()}
        trace = []
        for t, v in log:
            trace.append({0x46: ("F",), 0x48: ("H",), 0x50: ("P", names.get(v, f"{v:04X}")),
                          0x55: ("U", v)}.get(t, (chr(t), v)))
        return r8, r9, c != 0, trace, addr


DATA = '''CRTROM_AUT_LDF  .DW     {ldf}
'''

# ------------------------------------------------------------------ the cases and the model
def prep_start(boot_loaded):
    return "                RSUB    PREP_START, 1", DATA.format(ldf=1 if boot_loaded else 0)


def size_case(size, ctx="CTX_LOAD_ROM"):
    data = f'''TB_FDH          .BLOCK  5
                .DW     0x{size & 0xFFFF:04X}, 0x{size >> 16:04X}
                .BLOCK  10
''' + DATA.format(ldf=1)
    code = f'''                MOVE    TB_FDH, R8
                MOVE    {ctx}, R9
                MOVE    LYNX_OPTM_G_CART, R10
                RSUB    PREP_LOAD_IMAGE, 1'''
    return code, data


def filter_case(name, is_dir=0, ctx="CTX_LOAD_ROM"):
    words = ", ".join(f"0x{ord(c):04X}" for c in name) + ", 0"
    data = f"TB_NAME         .DW     {words}\n" + DATA.format(ldf=1)
    code = f'''                MOVE    TB_NAME, R8
                MOVE    {is_dir}, R9
                MOVE    {ctx}, R10
                MOVE    LYNX_OPTM_G_CART, R11
                RSUB    FILTER_FILES, 1'''
    return code, data


def unload_case(crt_id):
    code = f'''                MOVE    {crt_id}, R8
                MOVE    0x1234, R9
                RSUB    UNLOAD_CRTROM, 1'''
    return code, DATA.format(ldf=1)


def sel_post_case(group):
    code = f'''                MOVE    {group}, R8
                MOVE    1, R9
                RSUB    OSM_SEL_POST, 1'''
    return code, DATA.format(ldf=1)


SIZES = [(LIMIT, True), (LIMIT + 1, False), (LIMIT - 1, True), (0x80000, True), (0x7FFFF, True),
         (0, False), (1, True), (0x10040, True), (0x8FFFF, False), (0x90000, False),
         (0x100040, False), (0x6FFFF, True), (0x10000, True)]
FILTERS = [("GAME.LNX", 0, "CTX_LOAD_ROM", 0), ("GAME.LYX", 0, "CTX_LOAD_ROM", 0),
           ("HOMEBREW.O", 0, "CTX_LOAD_ROM", 0), ("GAME.TXT", 0, "CTX_LOAD_ROM", 1),
           ("GAME.ROM", 0, "CTX_LOAD_ROM", 1), ("GAMELNX", 0, "CTX_LOAD_ROM", 1),
           ("LYNXBOOT.IMG", 0, "CTX_LOAD_ROM", 1), ("GAMES", 1, "CTX_LOAD_ROM", 0),
           ("GAME.TXT", 0, "CTX_MOUNT_DISKIMG", 0)]

MUTANTS = [
    ("limit_low_word", "LYNX_MAX_LO     .EQU    0x0040", "LYNX_MAX_LO     .EQU    0x003F"),
    ("limit_high_word", "LYNX_MAX_HI     .EQU    0x0008", "LYNX_MAX_HI     .EQU    0x0009"),
    ("limit_itself_rejected", "                RBRA    _PLI_OK, Z\n\n_PLI_BIG", "                NOP\n\n_PLI_BIG"),
    ("empty_accepted", "                RBRA    _PLI_EMPTY, Z\n", "                NOP\n"),
    ("empty_high_word_ignored", "                CMP     0, R1                   ; empty file?\n                RBRA    _PLI_LIMIT, !Z\n", ""),
    ("other_context_checked", "                CMP     CTX_LOAD_ROM, R9\n                RBRA    _PLI_OK, !Z\n", ""),
    ("no_lyx", "                MOVE    LYNX_EXT_LYX, R9\n", "                MOVE    LYNX_EXT_LNX, R9\n"),
    ("no_o", "                MOVE    LYNX_EXT_O, R9\n", "                MOVE    LYNX_EXT_LNX, R9\n"),
    ("directories_filtered", "                CMP     1, R9                   ; do not filter directories\n                RBRA    _FF_SHOW, Z\n", ""),
    ("eject_wrong_id", "UNLOAD_CRTROM   CMP     LYNX_CR_CART, R8", "UNLOAD_CRTROM   CMP     1, R8"),
    ("eject_without_carry", "_UNL_EJECT      RSUB    CRTROM_M_UNLD, 1\n                OR      0x0004, SR              ; Carry = 1\n",
     "_UNL_EJECT      RSUB    CRTROM_M_UNLD, 1\n                AND     0xFFFB, SR\n"),
    ("no_boot_screen_never", "                RBRA    _MPS_RET, !Z\n", "                RBRA    _MPS_RET, 1\n"),
    ("no_boot_screen_always", "                RBRA    _MPS_RET, !Z\n", "                NOP\n"),
    ("no_hdmi_filter_at_start", "                RSUB    LOAD_HDMI_FILTER, 1\n\n                MOVE    CRTROM_AUT_LDF, R0",
     "\n                MOVE    CRTROM_AUT_LDF, R0"),
    ("hdmi_filter_on_any_group", "                RBRA    _OSM_SEL_PST_R, !Z              ; new coefficients, no\n", ""),
    ("no_press_string", "LYNX_L_NO_BOOT  .DW     LYNX_S_NO_BOOT, LYNX_S_PRESS, 0", "LYNX_L_NO_BOOT  .DW     LYNX_S_NO_BOOT, 0, 0"),
]

def run_all(mutant=None):
    # PREP_START
    for loaded in (True, False):
        r = run_case(*prep_start(loaded), mutant)
        if r is None:
            check(False, f"PREP_START boot ROM {loaded}: the testbed did not finish")
            continue
        r8, r9, c, trace, addr = r
        exp = [("H",)] + ([] if loaded else [("F",), ("P", "LYNX_S_NO_BOOT"), ("P", "LYNX_S_PRESS")])
        check(trace == exp and r8 == 0 and r9 == 0, f"PREP_START boot ROM loaded={loaded}: {exp}"
              + ("" if trace == exp else f"\n        got {trace}"))
    # PREP_LOAD_IMAGE
    for size, ok in SIZES:
        r = run_case(*size_case(size), mutant)
        if r is None:
            check(False, f"PREP_LOAD_IMAGE {size:#x}: the testbed did not finish")
            continue
        r8, r9, c, trace, addr = r
        want_r9 = 0 if ok else addr["LYNX_S_TOO_BIG" if size else "LYNX_S_EMPTY"]
        check(r8 == (0 if ok else 1) and r9 == want_r9 and trace == [],
              f"PREP_LOAD_IMAGE {size:#x}: {'OK' if ok else 'rejected'}")
    for size in (0, LIMIT + 1):
        r = run_case(*size_case(size, "CTX_MOUNT_DISKIMG"), mutant)
        check(r is not None and r[0] == 0 and r[1] == 0, f"PREP_LOAD_IMAGE {size:#x} in another context: OK")
    # FILTER_FILES
    for name, is_dir, ctx, filtered in FILTERS:
        r = run_case(*filter_case(name, is_dir, ctx), mutant)
        check(r is not None and r[0] == filtered and r[1] == is_dir,
              f"FILTER_FILES {name} dir={is_dir} {ctx}: {'filtered' if filtered else 'shown'}, R9 kept")
    # UNLOAD_CRTROM
    for crt_id, ejects in ((0, True), (1, False)):
        r = run_case(*unload_case(crt_id), mutant)
        check(r is not None and r[2] == ejects and r[3] == ([("U", 0)] if ejects else []),
              f"UNLOAD_CRTROM {crt_id}: {'eject, carry 1' if ejects else 'nothing, carry 0'}")
    # OSM_SEL_POST
    for group, loads in (("LYNX_OPTM_G_HDMI_FILTER", True), ("LYNX_OPTM_G_ORIENT", False)):
        r = run_case(*sel_post_case(group), mutant)
        check(r is not None and r[3] == ([("H",)] if loads else []) and r[0] == 0 and r[1] == 0,
              f"OSM_SEL_POST {group}: {'new HDMI filter' if loads else 'nothing'}")


def main():
    global QUIET
    print("Lynx callbacks of m2m-rom.asm:")
    run_all()
    if ERRORS:
        print(f"\nRESULT: FAIL ({len(ERRORS)} checks)")
        return 1
    print("\nmutants (each must fail at least one check):")
    QUIET = True
    survived = 0
    for m in MUTANTS:
        ERRORS.clear()
        run_all(m)
        killed = bool(ERRORS)
        print(f"  {'KILLED  ' if killed else 'SURVIVED'} {m[0]}" + ("" if killed else "   <-- TEST GAP"))
        survived += not killed
    QUIET = False
    ERRORS.clear()
    if survived:
        print(f"\nRESULT: FAIL ({survived} mutants survived)")
        return 1
    print(f"\nRESULT: PASS ({len(MUTANTS)} mutants killed)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
