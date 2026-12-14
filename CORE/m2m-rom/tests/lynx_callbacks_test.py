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
P4: the states file /lynx/states.sav: PREP_START mounts it in an invisible
session (LYNX_SS_AUTO, with stubs for the SD card, HANDLE_MOUNTING and the
drive registers), PREP_LOAD_IMAGE (exactly 512 KB), FILTER_FILES (*.sav),
LYNX_SS_RUN marks the sectors of a saved slot with the real VDS_MARK of
M2M/rom/vdsector.asm (the bitmap is checked) and sets the dirty flag of the
drive, the result "another game" and its message.

Usage:  python3 lynx_callbacks_test.py     (ends with "RESULT: PASS")
Needs:  the QNICE assembler, emulator and monitor.out (M2M/rom/tests/README.md)

Modelled on msx_callbacks_test.py of MSX-MEGA65.
done by Paolo Pisati in 2026 and licensed under GPL v3
"""

import os
import re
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


PT_STUBS = '''PT_RUN          INCRB                           ; "T": the stick test screen ran
                MOVE    R8, R1
                MOVE    R9, R2
                MOVE    0x0054, R8
                XOR     R9, R9
                RSUB    TB_LOG1, 1
                MOVE    R1, R8
                MOVE    R2, R9
                DECRB
                RET
PT_CORE_IO      RET'''


def osm_const(name):
    for l in open(os.path.join(ROMDIR, "osm_const.asm")):
        f = l.split()
        if len(f) >= 3 and f[0] == name and f[1].upper() == ".EQU":
            return int(f[2], 0)
    sys.exit(f"{name} not in osm_const.asm")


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
    # P4 step 2: the stick test screen has its own test (stick_test_test.py); here a stub that
    # logs "T" and a PT_CORE_IO that does nothing
    s = s.replace('#include "stick_test.asm"', PT_STUBS)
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
    # P4: the SD card calls of LYNX_SS_AUTO go to stubs of the testbed
    a = s.index("LYNX_SS_AUTO    INCRB")
    b = s.index("_LSA_RET        MOVE    R6, R8")
    blk = s[a:b]
    for call, stub in (("f32_mnt_sd", "TB_F32_MNT"), ("f32_cd", "TB_F32_CD"), ("f32_fopen", "TB_F32_FOPEN")):
        blk = blk.replace(f"SYSCALL({call}, 1)", f"RSUB    {stub}, 1")
    s = s[:a] + blk + s[b:]
    # P4C: LYNX_DEFAULTS: the device words of the testbed, the window through TB_WINDOW
    a = s.index("LYNX_DEFAULTS   SYSCALL(enter, 1)")
    b = s.index("_LYNX_DEF_NEXT  SUB     1, R1")
    blk = s[a:b].replace("M2M$RAMROM_DEV", "TB_DEV").replace("M2M$RAMROM_4KWIN", "TB_WIN")
    blk = blk.replace("MOVE    M2M$RAMROM_DATA, R4", "RSUB    TB_WINDOW, 1   ")
    s = s[:a] + blk + s[b:]
    if mutant:
        if s.count(mutant[1]) != 1:
            sys.exit(f"mutant {mutant[0]}: pattern found {s.count(mutant[1])} times")
        s = s.replace(mutant[1], mutant[2])
    return s


def devsel():
    # P4C: SAVE_DEVSEL and RESTORE_DEVSEL of M2M/rom/tools.asm, on TB_DEV and TB_WIN
    t = open(os.path.join(REPO, "M2M", "rom", "tools.asm")).read()
    a = t.index("SAVE_DEVSEL     INCRB")
    b = t.index("\n; ---", a)
    return t[a:b].replace("M2M$RAMROM_DEV", "TB_DEV").replace("M2M$RAMROM_4KWIN", "TB_WIN")


def chk_ext():
    t = open(os.path.join(REPO, "M2M", "rom", "tools.asm")).read()
    a = t.index("M2M$CHK_EXT     INCRB")
    b = t.index("\n; ---", a)
    return t[a:b]


def vds_mark():
    t = open(os.path.join(REPO, "M2M", "rom", "vdsector.asm")).read()
    out = []
    for name in ("VDS_WORDS       .EQU", "VDS_BITS        .EQU"):
        a = t.index(name)
        out.append(t[a:t.index("\n", a)])
    for name, end in (("VDS_MARK        INCRB", "\n; ---"), ("VDS_BASE        INCRB", "\n; VDS_SHR32"),
                      ("VDS_SHR32       INCRB", "\n; VDS_SHL32")):
        a = t.index(name)
        out.append(t[a:t.index(end, a)])
    return "\n".join(out)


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
                MOVE    {len(ADDR_NAMES)}, R1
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
                MOVE    TB_S_Q, R8              ; P4: SD_CHANGED, HANDLE_DEV, VD_SDGEN,
                SYSCALL(puts, 1)                ; HM_PRESELECT, TB_MOUNTED
                MOVE    SD_CHANGED, R0
                MOVE    5, R1
_TB_QS          MOVE    @R0++, R8
                SYSCALL(puthex, 1)
                MOVE    TB_S_SP, R8
                SYSCALL(puts, 1)
                SUB     1, R1
                RBRA    _TB_QS, !Z
                SYSCALL(crlf, 1)
                MOVE    TB_S_B, R8              ; P4: the bitmap of drive 0
                SYSCALL(puts, 1)
                MOVE    VDS_BITMAP, R0
                MOVE    VDS_WORDS, R1
_TB_BS          MOVE    @R0++, R8
                SYSCALL(puthex, 1)
                MOVE    TB_S_SP, R8
                SYSCALL(puts, 1)
                SUB     1, R1
                RBRA    _TB_BS, !Z
                SYSCALL(crlf, 1)
                MOVE    TB_S_END, R8
                SYSCALL(puts, 1)
                HALT

; P3 stubs: menu settings, messages, deferred saving
M2M$FORCE_MENU  INCRB                           ; "Z": a menu line set: R8 line, R9 value
                MOVE    R8, R1                  ; (logged as line << 1 | value: P4C has
                MOVE    R9, R2                  ; lines of 256 and more)
                SHL     1, R8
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
OPTM_SHOW       INCRB                           ; "W": the menu is drawn again (P4C)
                MOVE    R8, R1
                MOVE    R9, R2
                MOVE    0x0057, R8
                XOR     R9, R9
                RSUB    TB_LOG1, 1
                MOVE    R1, R8
                MOVE    R2, R9
                DECRB
                RET
; P4C: the data window of LYNX_DEFAULTS: R4 = TB_STDSEL (the default flags of config.vhd)
; if the device and the window are M2M$CONFIG and M2M$CFG_OPTM_STDSEL, else TB_ZEROS
TB_WINDOW       MOVE    R5, @--SP
                MOVE    TB_ZEROS, R4
                MOVE    TB_DEV, R5
                CMP     M2M$CONFIG, @R5
                RBRA    _TB_WIN_R, !Z
                MOVE    TB_WIN, R5
                CMP     M2M$CFG_OPTM_STDSEL, @R5
                RBRA    _TB_WIN_R, !Z
                MOVE    TB_STDSEL, R4
_TB_WIN_R       MOVE    @SP++, R5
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

; P4 stubs: the session, the SD card, the mount, the drive registers
SC$SESSION      MOVE    R8, @--SP               ; "E": an invisible session of the routine R8
                MOVE    R9, @--SP
                MOVE    R8, R9
                MOVE    0x0045, R8
                RSUB    TB_LOG1, 1
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                RET
FB_RE_INIT      MOVE    R8, @--SP               ; "R": the file browser starts anew
                MOVE    R9, @--SP
                MOVE    0x0052, R8
                XOR     R9, R9
                RSUB    TB_LOG1, 1
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                RET
WAIT_FOR_SD     MOVE    R8, @--SP               ; "Y": wait for the SD card
                MOVE    R9, @--SP
                MOVE    0x0059, R8
                XOR     R9, R9
                RSUB    TB_LOG1, 1
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                RET
TB_F32_MNT      MOVE    R8, @--SP               ; "1": f32_mnt_sd: R8 the device, R9 the
                MOVE    0x0031, R8              ; partition; R9: TB_MNT_ERR, the device
                RSUB    TB_LOG1, 1              ; is filled in any case
                MOVE    @SP++, R8
                MOVE    1, @R8
                MOVE    TB_MNT_ERR, R9
                MOVE    @R9, R9
                RET
TB_F32_CD       MOVE    R8, @--SP               ; "2": f32_cd: R9 the path; R9: TB_CD_ERR
                MOVE    0x0032, R8
                RSUB    TB_LOG1, 1
                MOVE    @SP++, R8
                MOVE    TB_CD_ERR, R9
                MOVE    @R9, R9
                RET
TB_F32_FOPEN    MOVE    R8, @--SP               ; "3": f32_fopen: R9 the handle, R10 the
                MOVE    R9, @--SP               ; name; the size TB_FSIZE in the handle,
                MOVE    0x0033, R8              ; R10: TB_FO_ERR
                MOVE    R10, R9
                RSUB    TB_LOG1, 1
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                MOVE    TB_FSIZE, R10
                MOVE    R9, R11
                ADD     FAT32$FDH_SIZE_LO, R11
                MOVE    @R10++, @R11
                MOVE    R9, R11
                ADD     FAT32$FDH_SIZE_HI, R11
                MOVE    @R10, @R11
                MOVE    TB_FO_ERR, R10
                MOVE    @R10, R10
                RET
HANDLE_MOUNTING INCRB                           ; "N": the preselected name, "n": R8, R9,
                MOVE    R8, R0                  ; R10 as nibbles; the drive is mounted
                MOVE    R9, R1                  ; if TB_MNT_OK is 1
                MOVE    R10, R2
                MOVE    0x004E, R8
                MOVE    HM_PRESELECT, R9
                MOVE    @R9, R9
                RSUB    TB_LOG1, 1
                MOVE    R0, R9
                SHL     8, R9
                MOVE    R1, R3
                SHL     4, R3
                OR      R3, R9
                OR      R2, R9
                MOVE    0x006E, R8
                RSUB    TB_LOG1, 1
                MOVE    TB_MNT_OK, R3
                MOVE    TB_MOUNTED, R4
                MOVE    @R3, @R4
                MOVE    R0, R8
                MOVE    R1, R9
                MOVE    R2, R10
                DECRB
                RET
VD_MOUNTED      INCRB                           ; Carry = 1 if TB_MOUNTED is 1, R8 unchanged
                MOVE    TB_MOUNTED, R0
                CMP     0, @R0
                RBRA    _TB_VDM0, Z
                DECRB
                OR      0x0004, SR
                RET
_TB_VDM0        DECRB
                AND     0xFFFB, SR
                RET
VD_MENGRP       MOVE    R8, R9                  ; "G": the drive R8; Carry = 1, R8: the
                MOVE    0x0047, R8              ; group, R9: the menu index 14
                RSUB    TB_LOG1, 1
                MOVE    LYNX_OPTM_G_SS_FILE, R8
                MOVE    14, R9
                OR      0x0004, SR
                RET
VD_DRV_WRITE    INCRB                           ; "V": the register R9, "v": the drive R8
                MOVE    R8, R0                  ; (bits 15:12) and the value R10
                MOVE    R9, R1
                MOVE    0x0056, R8
                RSUB    TB_LOG1, 1
                MOVE    R0, R9
                SHL     12, R9
                OR      R10, R9
                MOVE    0x0076, R8
                RSUB    TB_LOG1, 1
                MOVE    R0, R8
                MOVE    R1, R9
                DECRB
                RET

{vds_mark()}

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

{devsel()}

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
TB_S_Q          .ASCII_W "Q "
TB_S_B          .ASCII_W "B "
TB_COUNT        .DW     0
TB_KEY_DOWN     .DW     0x0000                  ; Return pressed (low active)
TB_KEY_UP       .DW     0xFFFF                  ; and released
TB_LOGPTR       .DW     TB_LOGBUF
TB_ADDRS        .DW     0                       ; (qasm: the first symbol of this line came out wrong)
                .DW     LYNX_S_NO_BOOT, LYNX_S_PRESS, LYNX_S_TOO_BIG, LYNX_S_EMPTY, LYNX_L_NO_BOOT
                .DW     LYNX_S_SS_SIZE, LYNX_SS_AUTO, LYNX_SS_DIR, LYNX_SS_FILE
TB_LOGBUF       .DW     0
'''


ADDR_NAMES = ["LYNX_S_NO_BOOT", "LYNX_S_PRESS", "LYNX_S_TOO_BIG", "LYNX_S_EMPTY", "LYNX_L_NO_BOOT",
              "LYNX_S_SS_SIZE", "LYNX_SS_AUTO", "LYNX_SS_DIR", "LYNX_SS_FILE"]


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
        LAST["q"] = [int(x, 16) for x in next(l for l in lines if l.startswith("Q ")).split()[1:]]
        words = [int(x, 16) for x in next(l for l in lines if l.startswith("B ")).split()[1:]]
        LAST["bits"] = {16 * i + b for i, w in enumerate(words) for b in range(16) if w >> b & 1}
        addr = dict(zip(ADDR_NAMES, (int(l.split()[1], 16) for l in lines if l.startswith("A "))))
        names = {v: k for k, v in addr.items()}
        trace = []
        for t, v in log:
            trace.append({0x46: ("F",), 0x48: ("H",), 0x50: ("P", names.get(v, f"{v:04X}")),
                          0x55: ("U", v), 0x45: ("E", names.get(v, f"{v:04X}")), 0x52: ("R",), 0x59: ("Y",),
                          0x32: ("2", names.get(v, f"{v:04X}")), 0x33: ("3", names.get(v, f"{v:04X}")),
                          0x4E: ("N", names.get(v, f"{v:04X}")),
                          0x5A: ("Z", v >> 1, v & 1), 0x57: ("W",)}.get(t, (chr(t), v)))
        return r8, r9, c != 0, trace, addr


DATA = '''CRTROM_AUT_LDF  .DW     {ldf}
TB_DEV          .DW     0x1234                  ; P3: the device id register, the window,
TB_WIN          .DW     0x5678                  ; and the savestate device: command / status,
TB_SS           .DW     0x0000, {us}                  ; time
TB_MSGPTR       .DW     TB_MSG
TB_MSG          .BLOCK  80
TB_SETTINGS     .BLOCK  400                     ; P4C: one word per menu line (333)
SD_CHANGED      .DW     {sdch}                  ; P4: printed as "Q": SD_CHANGED .. TB_MOUNTED
HANDLE_DEV      .DW     {hdev}
VD_SDGEN        .DW     0
HM_PRESELECT    .DW     0
TB_MOUNTED      .DW     {mounted}               ; the drive is mounted (VD_MOUNTED)
TB_MNT_OK       .DW     {mnt_ok}                ; HANDLE_MOUNTING mounts the drive
TB_MNT_ERR      .DW     {mnt_err}               ; the error codes of f32_mnt_sd, f32_cd and
TB_CD_ERR       .DW     {cd_err}                ; f32_fopen
TB_FO_ERR       .DW     {fo_err}
TB_FSIZE        .DW     {size_lo}
                .DW     {size_hi}
_DIRBR_FH       .BLOCK  FAT32$FDH_STRUCT_SIZE
VDS_K           .DW     9                       ; drive 0: 512 KB, one sector per group
VDS_NGRP        .DW     {ngrp}
VDS_BITMAP      .BLOCK  VDS_WORDS
TB_ZEROS        .BLOCK  400                     ; P4C: a window of another device
{stdsel}
'''
LAST = {}


def data(ldf=1, us=0, sdch=0, hdev=1, mounted=0, mnt_ok=1, mnt_err=0, cd_err=0, fo_err=0, size=0x80000,
         ngrp=1024):
    return DATA.format(ldf=ldf, us=us, sdch=sdch, hdev=hdev, mounted=mounted, mnt_ok=mnt_ok, mnt_err=mnt_err,
                       cd_err=cd_err, fo_err=fo_err, size_lo=size & 0xFFFF, size_hi=size >> 16, ngrp=ngrp,
                       stdsel=stdsel_asm())


# P4C: the menu of ../../vhdl/config.vhd (one item and one group per source line)
CONFIG = {}


def config_menu():
    if not CONFIG:
        t = open(os.path.join(REPO, "CORE", "vhdl", "config.vhd")).read().split("\n")
        a = next(i for i, l in enumerate(t) if l.startswith("constant OPTM_ITEMS"))
        labels = []
        for l in t[a + 1:]:
            m = re.match(r'^\s+"(.*)\\n"\s*([&;])', l)
            if m:
                labels.append(m.group(1))
                if m.group(2) == ";":
                    break
        a = next(i for i, l in enumerate(t) if l.startswith("constant OPTM_GROUPS : OPTM_GTYPE := ("))
        b = next(i for i, l in enumerate(t) if l.startswith("); -- OPTM_GROUPS"))
        groups = [l.split("--")[0].strip().rstrip(",").strip() for l in t[a + 1:b]]
        size = next(int(l.split(":=")[1].split(";")[0]) for l in t if l.startswith("constant OPTM_SIZE "))
        if not (len(labels) == len(groups) == size):
            sys.exit(f"config.vhd: {len(labels)} items, {len(groups)} groups, OPTM_SIZE {size}")
        CONFIG.update(labels=labels, groups=groups, stdsel=[int("OPTM_G_STDSEL" in g) for g in groups])
    return CONFIG


def stdsel_asm():
    # the window M2M$CFG_OPTM_STDSEL of the config device: 1 on a line with OPTM_G_STDSEL
    w = config_menu()["stdsel"]
    rows = [", ".join(str(x) for x in w[i:i + 16]) for i in range(0, len(w), 16)]
    return "TB_STDSEL       .DW     " + "\n                .DW     ".join(rows)

# ------------------------------------------------------------------ the cases and the model
def prep_start(boot_loaded):
    return "                RSUB    PREP_START, 1", data(ldf=1 if boot_loaded else 0)


def size_case(size, ctx="CTX_LOAD_ROM"):
    d = f'''TB_FDH          .BLOCK  5
                .DW     0x{size & 0xFFFF:04X}, 0x{size >> 16:04X}
                .BLOCK  10
''' + data()
    code = f'''                MOVE    TB_FDH, R8
                MOVE    {ctx}, R9
                MOVE    LYNX_OPTM_G_CART, R10
                RSUB    PREP_LOAD_IMAGE, 1'''
    return code, d


def filter_case(name, is_dir=0, ctx="CTX_LOAD_ROM"):
    words = ", ".join(f"0x{ord(c):04X}" for c in name) + ", 0"
    d = f"TB_NAME         .DW     {words}\n" + data()
    code = f'''                MOVE    TB_NAME, R8
                MOVE    {is_dir}, R9
                MOVE    {ctx}, R10
                MOVE    LYNX_OPTM_G_CART, R11
                RSUB    FILTER_FILES, 1'''
    return code, d


def unload_case(crt_id):
    code = f'''                MOVE    {crt_id}, R8
                MOVE    0x1234, R9
                RSUB    UNLOAD_CRTROM, 1'''
    return code, data()


def sel_post_case(group):
    code = f'''                MOVE    {group}, R8
                MOVE    1, R9
                RSUB    OSM_SEL_POST, 1'''
    return code, data()


# P3: savestates. regs: the inputs (R8 ..), slot: the selected slot line (0..3, None: none),
# us: the time that the device gives
def ss_case(target, regs, slot=None, us=0, mounted=0):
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
    return code, data(us=us, mounted=mounted)


SIZES = [(LIMIT, True), (LIMIT + 1, False), (LIMIT - 1, True), (0x80000, True), (0x7FFFF, True),
         (0, False), (1, True), (0x10040, True), (0x8FFFF, False), (0x90000, False),
         (0x100040, False), (0x6FFFF, True), (0x10000, True)]
FILTERS = [("GAME.LNX", 0, "CTX_LOAD_ROM", 0), ("GAME.LYX", 0, "CTX_LOAD_ROM", 0),
           ("HOMEBREW.O", 0, "CTX_LOAD_ROM", 0), ("GAME.TXT", 0, "CTX_LOAD_ROM", 1),
           ("GAME.ROM", 0, "CTX_LOAD_ROM", 1), ("GAMELNX", 0, "CTX_LOAD_ROM", 1),
           ("LYNXBOOT.IMG", 0, "CTX_LOAD_ROM", 1), ("GAMES", 1, "CTX_LOAD_ROM", 0),
           # P4: the states file: only *.sav (and folders)
           ("STATES.SAV", 0, "CTX_MOUNT_DISKIMG", 0), ("COPY2.SAV", 0, "CTX_MOUNT_DISKIMG", 0),
           ("GAME.TXT", 0, "CTX_MOUNT_DISKIMG", 1), ("GAME.LNX", 0, "CTX_MOUNT_DISKIMG", 1),
           ("STATESSAV", 0, "CTX_MOUNT_DISKIMG", 1), ("SAVES", 1, "CTX_MOUNT_DISKIMG", 0),
           ("STATES.SAV", 0, "CTX_LOAD_ROM", 1), ("GAME.TXT", 0, "0x0300", 0)]
# P4: the size of the states file: exactly 512 KB
SS_SIZES = [(0x80000, True), (0x7FFFF, False), (0x80001, False), (0, False), (0x100000, False),
            (0x90000, False), (0x70000, False), (0x10000, False), (LIMIT, False), (0x180000, False)]

MUTANTS = [
    # P4C: Default sticks, Default keys
    ("def_line_kept", "_OSM_SEL_DEF    XOR     R9, R9\n                RSUB    M2M$FORCE_MENU, 1\n",
     "_OSM_SEL_DEF    XOR     R9, R9\n"),
    ("def_no_redraw", "                RSUB    LYNX_DEFAULTS, 1\n                RSUB    OPTM_SHOW, 1\n",
     "                RSUB    LYNX_DEFAULTS, 1\n"),
    ("def_keys_from_stick_lists", "                MOVE    PT_KEYLISTS, R0", "                MOVE    PT_LISTS, R0   "),
    ("def_sticks_without_types", "                MOVE    LYNX_DEF_TYPES, R0", "                MOVE    PT_LISTS, R0      "),
    ("def_one_list_less", "                MOVE    7, R1                           ; and the five lists",
     "                MOVE    6, R1                           ; and the five lists"),
    ("def_keys_group_swapped", "CMP     LYNX_OPTM_G_DEF_KEYS, R8", "CMP     LYNX_OPTM_G_DEF_STICKS, R8"),
    ("def_wrong_window", "MOVE    M2M$CFG_OPTM_STDSEL, @R4", "MOVE    M2M$CFG_OPTM_GROUPS, @R4"),
    ("def_wrong_device", "                MOVE    M2M$CONFIG, @R4", "                MOVE    0x0001, @R4    "),
    ("def_set_again", "                CMP     0, R9\n                RBRA    _LYNX_DEF_NEXT, !Z\n", ""),
    ("def_set_off", "                MOVE    1, R9\n                RSUB    M2M$FORCE_MENU, 1\n\n_LYNX_DEF_NEXT",
     "                XOR     R9, R9\n                RSUB    M2M$FORCE_MENU, 1\n\n_LYNX_DEF_NEXT"),
    ("def_first_list_only", "_LYNX_DEF_NEXT  SUB     1, R1\n                RBRA    _LYNX_DEF_LIST, !Z\n",
     "_LYNX_DEF_NEXT  SUB     1, R1\n"),
    ("def_list_end_ignored", "                SUB     1, R3\n                RBRA    _LYNX_DEF_LINE, !Z\n",
     "                RBRA    _LYNX_DEF_LINE, 1\n"),
    ("def_device_not_restored", "                MOVE    SP, R8\n                RSUB    RESTORE_DEVSEL, 1\n", ""),
    # P4 step 2: Test the sticks
    ("pad_test_line_kept", "                RSUB    M2M$FORCE_MENU, 1\n                RSUB    PT_RUN, 1",
     "                RSUB    PT_RUN, 1"),
    ("pad_test_not_run", "                RSUB    PT_RUN, 1\n", ""),
    ("pad_test_wrong_group", "CMP     LYNX_OPTM_G_PAD_TEST, R8", "CMP     LYNX_OPTM_G_PAD_TYPE1, R8"),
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
    ("no_hdmi_filter_at_start", "                RSUB    LOAD_HDMI_FILTER, 1\n\n                MOVE    LYNX_SS_AUTO, R8",
     "\n                MOVE    LYNX_SS_AUTO, R8"),
    ("hdmi_filter_on_any_group", "                RBRA    _OSM_SEL_PST_R, !Z              ; new coefficients, no\n", ""),
    ("no_press_string", "LYNX_L_NO_BOOT  .DW     LYNX_S_NO_BOOT, LYNX_S_PRESS, 0", "LYNX_L_NO_BOOT  .DW     LYNX_S_NO_BOOT, 0, 0"),
    # P3: savestates
    ("ss_f9_loads", "_SCK_SAVE       MOVE    LYNX_SS_SAVE, R0", "_SCK_SAVE       MOVE    LYNX_SS_LOAD, R0"),
    ("ss_slot_not_shifted", "                SHL     4, R3\n", "                SHL     3, R3\n"),
    ("ss_device_not_restored", "_LSR_RESTORE    MOVE    R6, @R0                 ; restore device and window\n", "_LSR_RESTORE    NOP\n"),
    ("ss_menu_line_left_on", "_OSM_SEL_SS     XOR     R9, R9", "_OSM_SEL_SS     MOVE    1, R9"),
    ("ss_load_clears_save_line", "_OSM_SEL_LOAD   MOVE    LYNX_OSM_SS_LOAD, R8", "_OSM_SEL_LOAD   MOVE    LYNX_OSM_SS_SAVE, R8"),
    ("ss_next_no_wrap", "                ADD     1, R0                   ; the next slot\n                AND     3, R0\n",
     "                ADD     1, R0                   ; the next slot\n"),
    ("ss_next_not_saved", "                RSUB    SC$SAVE_LATER, 1\n", ""),
    ("ss_time_wrong_digit", "                SUB     3, R0\n                MOVE    @R0, R1                 ; R1: that digit",
     "                SUB     2, R0\n                MOVE    @R0, R1                 ; R1: that digit"),
    ("ss_tenths_always_zero", "                RBRA    _LST_TENTH0, !Z", "                RBRA    _LST_TENTH0, 1"),
    ("ss_empty_as_saved", "                CMP     3, R1\n                RBRA    _LST_SLOT, Z", "                CMP     3, R1\n                RBRA    _LST_SAVED, Z"),
    ("ss_key_repeats", "                AND     0xFFFB, SR              ; Carry = 0: no repeat", "                OR      0x0004, SR"),
    ("ss_f11_f13_swapped_back", "                CMP     4, R8\n                RBRA    _SCK_LOAD, Z\n                CMP     2, R8\n",
     "                CMP     2, R8\n                RBRA    _SCK_LOAD, Z\n                CMP     4, R8\n"),
    # P4: the states file
    ("p4_result_2bit", "                MOVE    @R2, R8                 ; R8: result\n                AND     7, R8",
     "                MOVE    @R2, R8                 ; R8: result\n                AND     3, R8"),
    ("p4_no_mark", "                MOVE    LYNX_SS_HALF, R11\n                RSUB    VDS_MARK, 1\n", "                MOVE    LYNX_SS_HALF, R11\n"),
    ("p4_one_half", "                ADD     R11, R9                 ; the second half\n                RSUB    VDS_MARK, 1\n", ""),
    ("p4_no_dirty", "                MOVE    VD_CACHE_DIRTY, R9\n                MOVE    1, R10\n                RSUB    VD_DRV_WRITE, 1\n", ""),
    ("p4_mark_unmounted", "                RBRA    _LSR_KEEP, !C\n", ""),
    ("p4_mark_on_any_result", "                CMP     1, R8                   ; saved?\n                RBRA    _LSR_RESTORE, !Z\n", ""),
    ("p4_slot_offset_64k", "                MOVE    R5, R10\n                ADD     R10, R10\n", "                MOVE    R5, R10\n"),
    ("p4_record_sector_unmarked", "LYNX_SS_HALF    .EQU    33536", "LYNX_SS_HALF    .EQU    33280"),
    ("p4_result_lost", "_LSR_KEEP       MOVE    R2, R8\n                MOVE    R3, R9\n", "_LSR_KEEP       NOP\n"),
    ("p4_toast_other_as_empty", "                MOVE    LYNX_S_SS_OTHER, R6", "                MOVE    LYNX_S_SS_EMPTY, R6"),
    ("p4_toast_other_as_fail", "                CMP     4, R1\n                RBRA    _LST_SLOT, Z\n", ""),
    ("p4_no_auto_mount", "                MOVE    LYNX_SS_AUTO, R8        ; P4: the states file, in an\n"
     "                XOR     R9, R9                  ; invisible menu session\n                RSUB    SC$SESSION, 1\n", ""),
    ("p4_auto_size_unchecked", "                MOVE    LYNX_OPTM_G_SS_FILE, R10\n                RSUB    PREP_LOAD_IMAGE, 1\n"
     "                CMP     0, R8\n                RBRA    _LSA_RET, !Z\n", ""),
    ("p4_auto_preselect_kept", "                RSUB    HANDLE_MOUNTING, 1\n                MOVE    0, @R0                  ; the preselection is used up",
     "                RSUB    HANDLE_MOUNTING, 1"),
    ("p4_auto_no_menu_bit", "                RSUB    M2M$FORCE_MENU, 1\n                XOR     R6, R6                  ; R6: result: mounted",
     "                XOR     R6, R6                  ; R6: result: mounted"),
    ("p4_auto_unmounted_ok", "                RSUB    VD_MOUNTED, 1           ; Carry = 1: the drive is mounted\n                RBRA    _LSA_RET, !C\n",
     "                RSUB    VD_MOUNTED, 1           ; Carry = 1: the drive is mounted\n"),
    ("p4_auto_sdgen_kept", "                MOVE    VD_SDGEN, R0            ; a new mount of the card\n                ADD     1, @R0\n", ""),
    ("p4_auto_changed_card_ignored", "                MOVE    SD_CHANGED, R0\n                CMP     0, @R0\n                RBRA    _LSA_MNT, Z\n",
     "                RBRA    _LSA_MNT, 1\n"),
    ("p4_auto_failed_card_kept", "                MOVE    HANDLE_DEV, R0          ; failed: not mounted\n                MOVE    0, @R0\n", ""),
    ("p4_auto_wrong_partition", "                MOVE    1, R9                   ; partition 1\n", "                MOVE    2, R9                   ; partition 1\n"),
    ("p4_auto_cd_error_ignored", "                CMP     0, R9\n                RBRA    _LSA_RET, !Z\n                MOVE    HANDLE_DEV, R8\n",
     "                MOVE    HANDLE_DEV, R8\n"),
    ("p4_auto_fopen_error_ignored", "                CMP     0, R10\n                RBRA    _LSA_RET, !Z\n                MOVE    R9, R8                  ; R8: file handle",
     "                MOVE    R9, R8                  ; R8: file handle"),
    ("p4_auto_drive_1", "                XOR     R8, R8                  ; R8: drive 0\n                XOR     R9, R9                  ; R9: no Space",
     "                MOVE    1, R8                   ; R8: drive 0\n                XOR     R9, R9                  ; R9: no Space"),
    ("p4_pli_low_word_ignored", "_PLI_SS         CMP     0, R0                   ; 0x0008:0000 bytes?\n                RBRA    _PLI_SSBAD, !Z\n",
     "_PLI_SS         NOP\n"),
    ("p4_pli_any_size", "                CMP     CTX_MOUNT_DISKIMG, R9   ; the states file?\n                RBRA    _PLI_SS, Z\n", ""),
    ("p4_filter_no_sav", 'LYNX_EXT_SAV    .ASCII_W ".SAV"', 'LYNX_EXT_SAV    .ASCII_W ".SAX"'),
    ("p4_filter_mount_unfiltered", "                CMP     CTX_MOUNT_DISKIMG, R10  ; the states file?\n                RBRA    _FF_LAST, Z\n", ""),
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
             (3, 777, 2, "SLOT 3 IS EMPTY"), (0, 777, 1, "SAVESTATE: NO ANSWER FROM THE CORE"),
             (4, 0, 3, "SLOT 4 IS FROM ANOTHER GAME"), (4, 2950, 0, "SLOT 1 IS FROM ANOTHER GAME")]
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
        ok = (r is not None and r[0] == 0 and r[1] == 0 and r[3] == [("Z", k[line], 0)] and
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
    # P4: LYNX_SS_RUN: a save marks the 131 sectors of its slot (the bitmap of the real VDS_MARK)
    # and sets the dirty flag of drive 0 (VD_CACHE_DIRTY = 0x700C), only with a mounted file;
    # op 4 stands for the result 4 (the testbed's device answers with the command)
    for op, slot, mounted in ((1, 0, 1), (1, 3, 1), (1, 1, 1), (1, 2, 0), (2, 1, 1), (4, 2, 1)):
        regs = f"                MOVE    {op}, R8\n                MOVE    {slot}, R9\n"
        r = run_case(*ss_case("LYNX_SS_RUN", regs, None, 1234, mounted), mutant)
        marks = op == 1 and mounted == 1
        exp = [("V", 0x700C), ("v", 1)] if marks else []
        bits = set(range(slot * 256, slot * 256 + 131)) if marks else set()
        ok = (r is not None and r[0] == op and r[1] == 1234 and r[3] == exp and LAST["bits"] == bits and
              LAST["dev"][:3] == [0x1234, 0x5678, (slot << 4) | op])
        what = "sectors " + (f"{slot * 256}..{slot * 256 + 130} marked, dirty" if marks else "nothing marked")
        check(ok, f"LYNX_SS_RUN op {op}, slot {slot + 1}, file mounted={mounted}: result {op}, {what}" +
              ("" if ok else got(r) + f" bits {sorted(LAST.get('bits', []))[:3]}..{len(LAST.get('bits', []))}"))
        if r is not None and op == 1 and mounted: COUNTS[f"LYNX_SS_RUN save, slot {slot + 1}, file mounted"] = LAST["count"]
    # P4: F9 with a mounted file: the marks, the dirty flag, then the message
    regs = "                MOVE    0, R8\n                MOVE    0x4242, R9\n"
    r = run_case(*ss_case("SC_KEY", regs, 1, 2950, 1), mutant)
    ok = (r is not None and r[0] == 0 and not r[2] and r[3] == [("V", 0x700C), ("v", 1), ("M", 0)] and
          LAST["bits"] == set(range(256, 387)) and LAST["msg"] == "SAVED TO SLOT 2 (2.9 MS)")
    check(ok, "SC_KEY 0 (F9), slot 2, file mounted: sectors 256..386 marked, dirty, 'Saved to slot 2 (2.9 ms)'" +
          ("" if ok else got(r)))
    if r is not None: COUNTS["SC_KEY F9, file mounted"] = LAST["count"]
    # the slot of the menu; none selected: slot 1
    for slot in (None, 0, 2, 3):
        r = run_case(*ss_case("LYNX_SS_SLOT", "                MOVE    0x4242, R9\n", slot), mutant)
        ok = r is not None and r[0] == (slot or 0) and r[1] == 0x4242
        check(ok, f"LYNX_SS_SLOT {slot}: {slot or 0}" + ("" if ok else got(r)))

# P4: LYNX_SS_AUTO, the mount of /lynx/states.sav at the start
T_CD = [("2", "LYNX_SS_DIR")]
T_OPEN = [("3", "LYNX_SS_FILE")]
T_MOUNT = [("N", "LYNX_SS_FILE"), ("n", 0)]
T_MENU = [("G", 0), ("Z", 14, 1)]
T_CARD = [("Y",), ("1", 1)]
# (what, data, result, trace, [SD_CHANGED, HANDLE_DEV, VD_SDGEN, HM_PRESELECT, TB_MOUNTED] at the end)
AUTO_CASES = [
    ("card mounted, file of 512 KB", {}, 0, T_CD + T_OPEN + T_MOUNT + T_MENU, [0, 1, 0, 0, 1]),
    ("card not mounted yet", dict(hdev=0), 0, T_CARD + T_CD + T_OPEN + T_MOUNT + T_MENU, [0, 1, 1, 0, 1]),
    ("card changed", dict(sdch=1), 0, [("R",)] + T_CARD + T_CD + T_OPEN + T_MOUNT + T_MENU, [0, 1, 1, 0, 1]),
    ("no card", dict(hdev=0, mnt_err=0x0E), 1, T_CARD, [0, 0, 1, 0, 0]),
    ("no folder /lynx", dict(cd_err=0x0F), 1, T_CD, [0, 1, 0, 0, 0]),
    ("no file states.sav", dict(fo_err=0x10), 1, T_CD + T_OPEN, [0, 1, 0, 0, 0]),
    ("file of 0x7FFFF bytes", dict(size=0x7FFFF), 1, T_CD + T_OPEN, [0, 1, 0, 0, 0]),
    ("file of 0x80001 bytes", dict(size=0x80001), 1, T_CD + T_OPEN, [0, 1, 0, 0, 0]),
    ("empty file", dict(size=0), 1, T_CD + T_OPEN, [0, 1, 0, 0, 0]),
    ("file of 1 MB", dict(size=0x100000), 1, T_CD + T_OPEN, [0, 1, 0, 0, 0]),
    ("HANDLE_MOUNTING does not mount", dict(mnt_ok=0), 1, T_CD + T_OPEN + T_MOUNT, [0, 1, 0, 0, 0]),
]


def run_auto(mutant=None):
    code = '''                MOVE    0x4242, R8
                MOVE    IO$CYC_STATE, R1        ; the instruction count starts here
                MOVE    1, @R1
                RSUB    LYNX_SS_AUTO, 1'''
    for what, kw, res, trace, q in AUTO_CASES:
        r = run_case(code, data(**kw), mutant)
        ok = r is not None and r[0] == res and r[3] == trace and LAST["q"] == q
        check(ok, f"LYNX_SS_AUTO, {what}: result {res}, {len(trace)} steps, the variables {q}" +
              ("" if ok else ("" if r is None else f"\n        got R8={r[0]:#x} trace {r[3]} variables {LAST['q']}")))
        if r is not None and res == 0 and not kw: COUNTS["LYNX_SS_AUTO, card mounted (stubs)"] = LAST["count"]


# P4C: Default sticks and Default keys (Paolo, 2026-12-14): the lists and the default of each
DEFAULTS = [
    ("LYNX_OPTM_G_DEF_STICKS", "LYNX_OSM_DEF_STICKS",
     [("LYNX_OSM_PAD1_1BTN", 6, "2 btn C64"), ("LYNX_OSM_PAD2_1BTN", 6, "2 btn C64"),
      ("LYNX_OSM_MAP_FIRE_A", 6, "A"), ("LYNX_OSM_MAP_B2_A", 6, "B"), ("LYNX_OSM_MAP_B3_A", 6, "Option 1"),
      ("LYNX_OSM_MAP_SELECT_A", 6, "Option 2"), ("LYNX_OSM_MAP_START_A", 6, "Pause")]),
    ("LYNX_OPTM_G_DEF_KEYS", "LYNX_OSM_DEF_KEYS",
     [("LYNX_OSM_KEY_A_Z", 13, "X"), ("LYNX_OSM_KEY_B_Z", 13, "Z"), ("LYNX_OSM_KEY_OPT1_Z", 13, "1"),
      ("LYNX_OSM_KEY_OPT2_Z", 13, "2"), ("LYNX_OSM_KEY_PAUSE_Z", 13, "Return")])]


def defaults_case(group, on):
    # on: the lines that are selected before (one of each list)
    pre = "".join(f'''                MOVE    TB_SETTINGS, R0
                ADD     {line}, R0
                MOVE    1, @R0
''' for line in on)
    code = pre + f'''                MOVE    IO$CYC_STATE, R1        ; the instruction count starts here
                MOVE    1, @R1
                MOVE    {group}, R8
                MOVE    1, R9
                RSUB    OSM_SEL_POST, 1'''
    return code, data()


def keybtns_names():
    """the strings of PT_KEYBTNS in m2m-rom.asm (the Lynx buttons of the KEYS block)"""
    src = open(os.path.join(ROMDIR, "m2m-rom.asm")).read()
    m = re.search(r"^PT_KEYBTNS\s+\.DW\s+([^;\n]+)", src, re.M)
    names = [x.strip() for x in m.group(1).split(",")] if m else []
    strs = dict(re.findall(r'^(\w+)\s+\.ASCII_W\s+"([^"]*)"', src, re.M))
    return [strs.get(n) for n in names]


def run_defaults(mutant=None):
    k = osm_consts()
    cfg = config_menu()
    if mutant is None:
        # P4C, the KEYS block of the stick test screen: the button names of PT_KEYBTNS are the
        # names of the Keys lists of PT_KEYLISTS in the menu (" A: %s" three lines above the
        # list's first key: the line, its headline, an empty line)
        want = [cfg["labels"][k[first] - 3].strip().replace(": %s", "")
                for first, n, w in next(lists for grp, line, lists in DEFAULTS if grp == "LYNX_OPTM_G_DEF_KEYS")]
        got = keybtns_names()
        check(got == want, f"PT_KEYBTNS names the Lynx buttons as the Keys submenu does ({got}, {want})")
    for grp, line, lists in DEFAULTS:
        defs = []
        for first, n, want in lists:
            f = k[first]
            d = [i for i in range(f, f + n) if cfg["stdsel"][i]]
            ok = len(d) == 1 and cfg["labels"][d[0]].strip() == want
            if mutant is None:
                check(ok, f"{grp}: the default of the list {first} in config.vhd is \"{want}\""
                      + ("" if ok else f"  (got {[cfg['labels'][i] for i in d]})"))
            defs.append((f, n, d[0] if d else f))
        for what, at_default in (("every list at its default", lambda i: True),
                                 ("no list at its default", lambda i: False),
                                 ("every other list at its default", lambda i: i % 2 == 0)):
            on, exp = [], [("Z", k[line], 0)]
            for i, (f, n, d) in enumerate(defs):
                if at_default(i):
                    on.append(d)
                else:
                    on.append(f + (d - f + 1) % n)
                    exp.append(("Z", d, 1))
            exp.append(("W",))
            r = run_case(*defaults_case(grp, on), mutant)
            ok = (r is not None and r[0] == 0 and r[1] == 0 and r[3] == exp and LAST["dev"][:2] == [0x1234, 0x5678])
            check(ok, f"OSM_SEL_POST {grp}, {what}: {line} cleared, {len(exp) - 2} lists set to their default, "
                  "the menu drawn again, device and window restored"
                  + ("" if ok or r is None else f"\n        got R8={r[0]:#x} R9={r[1]:#x} trace {r[3]} device "
                     f"{[hex(x) for x in LAST['dev'][:2]]}\n        expected {exp}"))
            if r is not None and mutant is None:
                COUNTS[f"OSM_SEL_POST {grp}, {what}"] = LAST["count"]
    # LYNX_DEFAULTS alone: a list without a default line (lines 2-5 of the Port 1 list) stays as it is,
    # the next list is still set; R9 unchanged
    f1, f2 = k["LYNX_OSM_PAD1_1BTN"], k["LYNX_OSM_PAD2_1BTN"]
    d2 = next(i for i in range(f2, f2 + 6) if cfg["stdsel"][i])
    code, dat = defaults_case("0", [f1 + 3, f2 + (d2 - f2 + 1) % 6])
    code = code[:code.index("                MOVE    0, R8")] + f'''                RBRA    _TB_T_END, 1
TB_TABLE        .DW     {f1 + 2}, 4, {f2}, 6
_TB_T_END       MOVE    TB_TABLE, R8
                MOVE    2, R9
                RSUB    LYNX_DEFAULTS, 1'''
    r = run_case(code, dat, mutant)
    exp = [("Z", d2, 1)]
    ok = r is not None and r[1] == 2 and r[3] == exp and LAST["dev"][:2] == [0x1234, 0x5678]
    check(ok, "LYNX_DEFAULTS: a list without a default line stays as it is, the next list is set, R9 kept"
          + ("" if ok or r is None else f"\n        got R9={r[1]:#x} trace {r[3]}, expected {exp}"))


def run_all(mutant=None):
    # PREP_START
    for loaded in (True, False):
        r = run_case(*prep_start(loaded), mutant)
        if r is None:
            check(False, f"PREP_START boot ROM {loaded}: the testbed did not finish")
            continue
        r8, r9, c, trace, addr = r
        exp = [("H",), ("E", "LYNX_SS_AUTO")] + ([] if loaded else [("F",), ("P", "LYNX_S_NO_BOOT"), ("P", "LYNX_S_PRESS")])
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
        r = run_case(*size_case(size, "0x0300"), mutant)
        check(r is not None and r[0] == 0 and r[1] == 0, f"PREP_LOAD_IMAGE {size:#x} in another context (0x0300): OK")
    # P4: the states file (CTX_MOUNT_DISKIMG): exactly 512 KB
    for size, ok in SS_SIZES:
        r = run_case(*size_case(size, "CTX_MOUNT_DISKIMG"), mutant)
        if r is None:
            check(False, f"PREP_LOAD_IMAGE states file {size:#x}: the testbed did not finish")
            continue
        want_r9 = 0 if ok else r[4]["LYNX_S_SS_SIZE"]
        check(r[0] == (0 if ok else 1) and r[1] == want_r9 and r[3] == [],
              f"PREP_LOAD_IMAGE states file {size:#x}: {'OK' if ok else 'rejected, the size message'}")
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
    for group, loads in (("LYNX_OPTM_G_HDMI_FILTER", True), ("LYNX_OPTM_G_ORIENT", False),
                         ("LYNX_OPTM_G_PAD_TYPE1", False), ("LYNX_OPTM_G_MAP_FIRE", False)):
        r = run_case(*sel_post_case(group), mutant)
        check(r is not None and r[3] == ([("H",)] if loads else []) and r[0] == 0 and r[1] == 0,
              f"OSM_SEL_POST {group}: {'new HDMI filter' if loads else 'nothing'}")
    # P4 step 2: Test the sticks: the line cleared at once (FORCE_MENU line 0), then the screen
    r = run_case(*sel_post_case("LYNX_OPTM_G_PAD_TEST"), mutant)
    if r is None:
        check(False, "OSM_SEL_POST LYNX_OPTM_G_PAD_TEST: the testbed did not finish")
    else:
        line = osm_const("LYNX_OSM_PAD_TEST")
        exp = [("Z", line, 0), ("T", 0)]
        check(r[3] == exp and r[0] == 0 and r[1] == 0,
              f"OSM_SEL_POST LYNX_OPTM_G_PAD_TEST: line {line} cleared, then the stick test screen"
              + ("" if r[3] == exp else f"\n        got {r[3]}"))
    run_ss(mutant)
    run_auto(mutant)
    run_defaults(mutant)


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
