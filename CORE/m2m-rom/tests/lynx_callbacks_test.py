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
P3: the savestates: OSM_SEL_POST (Save state, Load state), SC_KEY (F9 save, F11
next slot, F13 load), the one-line messages and LYNX_SS_RUN, with the device as
plain words of the testbed (a command reads back as "not busy" with result =
the operation) and stubs for the menu settings and the messages. Each case
also prints its instruction count (the emulator's cycle counter counts
instructions; the stubs are counted too).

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
    s = s.replace('#include "shortcuts_lynx.asm"', open(os.path.join(ROMDIR, "shortcuts_lynx.asm")).read())
    s = s.replace('#include "osm_const.asm"', f'#include "{ROMDIR}/osm_const.asm"')
    # Return: the first wait (pressed, low active) and the second (released)
    k = s.index("_LMS_DOWN       MOVE    M2M$KEYBOARD, R8")
    s = s[:k] + s[k:].replace("M2M$KEYBOARD", "TB_KEY_DOWN", 1)
    k = s.index("_LMS_UP         MOVE    M2M$KEYBOARD, R8")
    s = s[:k] + s[k:].replace("M2M$KEYBOARD", "TB_KEY_UP", 1)
    # P3: the savestate device as plain words of the testbed
    a = s.index("LYNX_SS_RUN     SYSCALL(enter, 1)")
    b = s.index("LYNX_SS_SLOT    INCRB")
    blk = s[a:b].replace("M2M$RAMROM_DEV", "TB_DEV").replace("M2M$RAMROM_4KWIN", "TB_WIN")
    s = s[:a] + blk.replace("M2M$RAMROM_DATA", "TB_SS") + s[b:]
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
                MOVE    SR, R4                  ; the instruction count (P3)
                MOVE    IO$CYC_LO, R5
                MOVE    @R5, R5
                MOVE    TB_COUNT, R6
                MOVE    R5, @R6
                MOVE    R4, SR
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
_TB_END         MOVE    TB_S_M, R8              ; P3: the message, the device, the count
                SYSCALL(puts, 1)
                MOVE    TB_MSG, R8
                SYSCALL(puts, 1)
                MOVE    TB_S_M2, R8
                SYSCALL(puts, 1)
                MOVE    TB_S_D, R8
                SYSCALL(puts, 1)
                MOVE    TB_DEV, R0
                MOVE    4, R1
_TB_DEVS        MOVE    @R0++, R8
                SYSCALL(puthex, 1)
                MOVE    TB_S_SP, R8
                SYSCALL(puts, 1)
                SUB     1, R1
                RBRA    _TB_DEVS, !Z
                SYSCALL(crlf, 1)
                MOVE    TB_S_C, R8
                SYSCALL(puts, 1)
                MOVE    TB_COUNT, R8
                MOVE    @R8, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                MOVE    TB_S_END, R8
                SYSCALL(puts, 1)
                HALT

; P3 stubs: menu settings, messages, deferred saving
M2M$FORCE_MENU  INCRB                           ; "Z": a menu line set: R8 line, R9 value
                MOVE    R8, R1
                MOVE    R9, R2
                SHL     8, R8
                OR      R8, R9
                MOVE    0x005A, R8
                RSUB    TB_LOG1, 1
                MOVE    R1, R8
                MOVE    R2, R9
                DECRB
                RET
M2M$SET_SETTING INCRB                           ; "S": a setting changed: R8 line, R9 value
                MOVE    TB_SETTINGS, R0
                ADD     R8, R0
                MOVE    R9, @R0
                MOVE    R8, R1
                MOVE    R9, R2
                SHL     8, R8
                OR      R8, R9
                MOVE    0x0053, R8
                RSUB    TB_LOG1, 1
                MOVE    R1, R8
                MOVE    R2, R9
                DECRB
                RET
M2M$GET_SETTING INCRB
                MOVE    TB_SETTINGS, R0
                ADD     R8, R0
                MOVE    @R0, R9
                DECRB
                RET
SC$SAVE_LATER   INCRB                           ; "D": the settings are saved later
                MOVE    R8, R1
                MOVE    R9, R2
                MOVE    0x0044, R8
                XOR     R9, R9
                RSUB    TB_LOG1, 1
                MOVE    R1, R8
                MOVE    R2, R9
                DECRB
                RET
SC$MSG_SHOW     INCRB                           ; "M": the message is shown
                MOVE    R8, R1
                MOVE    R9, R2
                MOVE    0x004D, R8
                XOR     R9, R9
                RSUB    TB_LOG1, 1
                MOVE    R1, R8
                MOVE    R2, R9
                DECRB
                RET
SC$MSG_START    INCRB                           ; a new message: the string at R8
                MOVE    TB_MSGPTR, R0
                MOVE    TB_MSG, @R0
                DECRB
SC$MSG_ADD      INCRB                           ; append the string at R8
                MOVE    TB_MSGPTR, R0
                MOVE    @R0, R1
                MOVE    R8, R2
_TB_MADD        MOVE    @R2++, R3
                MOVE    R3, @R1
                RBRA    _TB_MADD_E, Z
                ADD     1, R1
                RBRA    _TB_MADD, 1
_TB_MADD_E      MOVE    R1, @R0
                DECRB
                RET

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
TB_S_M          .ASCII_W "M["
TB_S_M2         .ASCII_W "]\\n"
TB_S_D          .ASCII_W "D "
TB_S_C          .ASCII_W "C "
TB_COUNT        .DW     0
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
        msg = next(l for l in lines if l.startswith("M["))
        LAST["msg"] = msg[2:msg.rindex("]")]
        LAST["dev"] = [int(x, 16) for x in next(l for l in lines if l.startswith("D ")).split()[1:]]
        LAST["count"] = int(next(l for l in lines if l.startswith("C ")).split()[1], 16)
        addr = dict(zip(ADDR_NAMES, (int(l.split()[1], 16) for l in lines if l.startswith("A "))))
        names = {v: k for k, v in addr.items()}
        trace = []
        for t, v in log:
            trace.append({0x46: ("F",), 0x48: ("H",), 0x50: ("P", names.get(v, f"{v:04X}")),
                          0x55: ("U", v)}.get(t, (chr(t), v)))
        return r8, r9, c != 0, trace, addr


DATA = '''CRTROM_AUT_LDF  .DW     {ldf}
TB_DEV          .DW     0x1234                  ; P3: the device id register, the window,
TB_WIN          .DW     0x5678                  ; and the savestate device: command / status,
TB_SS           .DW     0x0000, {us}                  ; time
TB_MSGPTR       .DW     TB_MSG
TB_MSG          .BLOCK  80
TB_SETTINGS     .BLOCK  200
'''
LAST = {}

# ------------------------------------------------------------------ the cases and the model
def prep_start(boot_loaded):
    return "                RSUB    PREP_START, 1", DATA.format(ldf=1 if boot_loaded else 0, us=0)


def size_case(size, ctx="CTX_LOAD_ROM"):
    data = f'''TB_FDH          .BLOCK  5
                .DW     0x{size & 0xFFFF:04X}, 0x{size >> 16:04X}
                .BLOCK  10
''' + DATA.format(ldf=1, us=0)
    code = f'''                MOVE    TB_FDH, R8
                MOVE    {ctx}, R9
                MOVE    LYNX_OPTM_G_CART, R10
                RSUB    PREP_LOAD_IMAGE, 1'''
    return code, data


def filter_case(name, is_dir=0, ctx="CTX_LOAD_ROM"):
    words = ", ".join(f"0x{ord(c):04X}" for c in name) + ", 0"
    data = f"TB_NAME         .DW     {words}\n" + DATA.format(ldf=1, us=0)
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
    return code, DATA.format(ldf=1, us=0)


def sel_post_case(group):
    code = f'''                MOVE    {group}, R8
                MOVE    1, R9
                RSUB    OSM_SEL_POST, 1'''
    return code, DATA.format(ldf=1, us=0)


# P3: savestates. regs: the inputs (R8 ..), slot: the selected slot line (0..3, None: none),
# us: the time that the device gives
def ss_case(target, regs, slot=None, us=0):
    pre = ""
    if slot is not None:
        pre = f'''                MOVE    TB_SETTINGS, R0
                ADD     LYNX_OSM_SS_SLOT1, R0
                ADD     {slot}, R0
                MOVE    1, @R0
'''
    code = pre + regs + f'''
                MOVE    IO$CYC_STATE, R1        ; the instruction count starts here
                MOVE    1, @R1
                RSUB    {target}, 1'''
    return code, DATA.format(ldf=1, us=us)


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
    # P3: savestates
    ("ss_f9_loads", "_SCK_SAVE       MOVE    LYNX_SS_SAVE, R0", "_SCK_SAVE       MOVE    LYNX_SS_LOAD, R0"),
    ("ss_slot_not_shifted", "                SHL     4, R3\n", "                SHL     3, R3\n"),
    ("ss_device_not_restored", "                MOVE    R6, @R0                 ; restore device and window\n", ""),
    ("ss_menu_line_left_on", "_OSM_SEL_SS     XOR     R9, R9", "_OSM_SEL_SS     MOVE    1, R9"),
    ("ss_load_clears_save_line", "_OSM_SEL_LOAD   MOVE    LYNX_OSM_SS_LOAD, R8", "_OSM_SEL_LOAD   MOVE    LYNX_OSM_SS_SAVE, R8"),
    ("ss_next_no_wrap", "                ADD     1, R0                   ; the next slot\n                AND     3, R0\n",
     "                ADD     1, R0                   ; the next slot\n"),
    ("ss_next_not_saved", "                RSUB    SC$SAVE_LATER, 1\n", ""),
    ("ss_time_wrong_digit", "                SUB     3, R0\n                MOVE    @R0, R1                 ; R1: that digit",
     "                SUB     2, R0\n                MOVE    @R0, R1                 ; R1: that digit"),
    ("ss_tenths_always_zero", "                RBRA    _LST_TENTH0, !Z", "                RBRA    _LST_TENTH0, 1"),
    ("ss_empty_as_saved", "                RBRA    _LST_EMPTY, Z", "                RBRA    _LST_SAVED, Z"),
    ("ss_key_repeats", "                AND     0xFFFB, SR              ; Carry = 0: no repeat", "                OR      0x0004, SR"),
    ("ss_f11_f13_swapped_back", "                CMP     4, R8\n                RBRA    _SCK_LOAD, Z\n                CMP     2, R8\n",
     "                CMP     2, R8\n                RBRA    _SCK_LOAD, Z\n                CMP     4, R8\n"),
]


def osm_consts():
    k = {}
    for l in open(os.path.join(ROMDIR, "osm_const.asm")):
        f = l.split()
        if len(f) == 3 and f[1] == ".EQU":
            k[f[0]] = int(f[2], 0)
    return k


SS_TOASTS = [(1, 999, 0, "SAVED TO SLOT 1 (0.9 MS)"), (1, 50, 1, "SAVED TO SLOT 2 (0.0 MS)"),
             (1, 100, 2, "SAVED TO SLOT 3 (0.1 MS)"), (2, 1000, 3, "LOADED SLOT 4 (1.0 MS)"),
             (2, 9999, 0, "LOADED SLOT 1 (9.9 MS)"), (2, 12345, 0, "LOADED SLOT 1 (12.3 MS)"),
             (2, 65535, 1, "LOADED SLOT 2 (65.5 MS)"), (1, 0, 0, "SAVED TO SLOT 1 (0.0 MS)"),
             (3, 777, 2, "SLOT 3 IS EMPTY"), (0, 777, 1, "SAVESTATE: NO ANSWER FROM THE CORE")]
COUNTS = {}


def run_ss(mutant=None):
    k = osm_consts()
    slot1 = k["LYNX_OSM_SS_SLOT1"]
    def got(r):
        return "" if r is None else f"\n        got R8={r[0]:#x} R9={r[1]:#x} C={r[2]} trace {r[3]} device {[hex(x) for x in LAST['dev']]} '{LAST['msg']}'"
    # OSM_SEL_POST: Save state, Load state (the menu line is cleared, the command goes out)
    for grp, line, op, slot in (("LYNX_OPTM_G_SS_SAVE", "LYNX_OSM_SS_SAVE", 1, 1),
                                ("LYNX_OPTM_G_SS_LOAD", "LYNX_OSM_SS_LOAD", 2, 3)):
        regs = f"                MOVE    {grp}, R8\n                MOVE    1, R9\n                MOVE    0x000D, R10\n"
        r = run_case(*ss_case("OSM_SEL_POST", regs, slot), mutant)
        ok = (r is not None and r[0] == 0 and r[1] == 0 and r[3] == [("Z", k[line] << 8)] and
              LAST["dev"][:3] == [0x1234, 0x5678, (slot << 4) | op] and LAST["msg"] == "")
        check(ok, f"OSM_SEL_POST {grp}, slot {slot + 1}: {line} cleared, command {(slot << 4) | op:#06x}, device and window restored" + ("" if ok else got(r)))
        if r is not None: COUNTS[f"OSM_SEL_POST {grp}"] = LAST["count"]
    # SC_KEY: F9 save, F13 load (a message with the time), F11 the next slot, the others nothing
    for key, slot, us, cmd, msg in ((0, 2, 2950, 0x21, "SAVED TO SLOT 3 (2.9 MS)"), (4, 0, 4400, 0x02, "LOADED SLOT 1 (4.4 MS)")):
        regs = f"                MOVE    {key}, R8\n                MOVE    0x4242, R9\n"
        r = run_case(*ss_case("SC_KEY", regs, slot, us), mutant)
        ok = (r is not None and r[0] == key and r[1] == 0x4242 and not r[2] and r[3] == [("M", 0)] and
              LAST["dev"][:3] == [0x1234, 0x5678, cmd] and LAST["msg"] == msg)
        check(ok, f"SC_KEY {key} (F{9 + key}), slot {slot + 1}: command {cmd:#06x}, '{msg}', no repeat" + ("" if ok else got(r)))
        if r is not None: COUNTS[f"SC_KEY F{9 + key}"] = LAST["count"]
    for slot, nxt in ((3, 0), (1, 2)):
        r = run_case(*ss_case("SC_KEY", "                MOVE    2, R8\n", slot), mutant)
        exp = [("S", (slot1 + slot) << 8), ("S", ((slot1 + nxt) << 8) | 1), ("D", 0), ("M", 0)]
        ok = (r is not None and r[0] == 2 and not r[2] and r[3] == exp and LAST["dev"][2] == 0 and
              LAST["msg"] == f"SAVESTATE SLOT {nxt + 1}")
        check(ok, f"SC_KEY 2 (F11), slot {slot + 1}: slot {nxt + 1} selected, saved later, 'Savestate slot {nxt + 1}'" + ("" if ok else got(r)))
        if r is not None: COUNTS["SC_KEY F11"] = LAST["count"]
    for key in (1, 3, 5):
        r = run_case(*ss_case("SC_KEY", f"                MOVE    {key}, R8\n", 0), mutant)
        ok = r is not None and r[0] == key and not r[2] and r[3] == [] and LAST["dev"][2] == 0 and LAST["msg"] == ""
        check(ok, f"SC_KEY {key}: nothing" + ("" if ok else got(r)))
    # the messages
    for res, us, slot, msg in SS_TOASTS:
        regs = f"                MOVE    {res}, R8\n                MOVE    {us}, R9\n                MOVE    {slot}, R10\n"
        r = run_case(*ss_case("LYNX_SS_TOAST", regs), mutant)
        ok = r is not None and r[0] == res and r[1] == us and r[3] == [("M", 0)] and LAST["msg"] == msg
        check(ok, f"LYNX_SS_TOAST {res}, {us} us, slot {slot + 1}: '{msg}'" + ("" if ok else got(r)))
        if r is not None and res == 2 and us == 12345: COUNTS["LYNX_SS_TOAST 12345 us"] = LAST["count"]
    # the slot of the menu; none selected: slot 1
    for slot in (None, 0, 2, 3):
        r = run_case(*ss_case("LYNX_SS_SLOT", "                MOVE    0x4242, R9\n", slot), mutant)
        ok = r is not None and r[0] == (slot or 0) and r[1] == 0x4242
        check(ok, f"LYNX_SS_SLOT {slot}: {slot or 0}" + ("" if ok else got(r)))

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
    run_ss(mutant)


def main():
    global QUIET
    print("Lynx callbacks of m2m-rom.asm:")
    run_all()
    print("\ninstructions (the emulator's count, with the stubs; the device answers at once):")
    for n, c in COUNTS.items():
        print(f"  {n}: {c}")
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
