#!/usr/bin/env python3
"""
padkit: headless test of the stick test screen (stick_test.asm) in the QNICE
emulator.

The testbed takes stick_test.asm as it is, with five names pointed at its own
memory: the register (PT_REGS), the two planes of the VRAM (PT_VRAM_C,
PT_VRAM_A), the device and window selectors and the CSR. Stubs stand in for
the Shell: FRAME_FULLSCR clears the planes, SCR$PRINTSTRXY writes into them,
M2M$GET_SETTING reads the settings of the case, HANDLE_IO counts the turns of
the loop (it can change the words of the register at a given turn and calls
PT_CORE_IO, as a core's HANDLE_CORE_IO does), KEYB$GETKEY gives Return at a
given turn. The screen that the code leaves in the planes (characters and
reversed cells) is compared with a model of the layout, cell by cell, on a
screen of 32 x 24 (the SMS, the smallest) and of 40 x 30 (the Lynx); rows
below the screen must stay untouched. Also checked: the register (test on
during the screen, off after), the joystick bits of the CSR (on during the
screen, as before after), register 7 (PT_CORE_IO), the device selection
(restored), the names from the lists of the menu. Then each mutant of the
code must make a check fail.

First the source itself: no .EQU whose value is a symbol in the files of the
screen (qasm assembles it as 0xFFFF, without a warning: the P4B screen read the
Shell ROM on hardware), M2M$RAMROM_DATA of the framework is the 0x7000 that
stick_test.asm writes, and the real source (without the memory of the testbed)
assembles PT_REGS, PT_VRAM_C and PT_VRAM_A as 0x7000.

Instruction counts (the emulator's cycle counter counts instructions):
one redraw of a port (_PT_DRAW), one poll without and with changes
(_PT_POLL), and the opening of the screen (PT_RUN up to the first key).

Usage:  python3 stick_test_test.py [--mutants] [-q]
        (ends with "RESULT: PASS")
Files:  stick_test.asm and stick_test_vars.asm next to this file or one
        folder up (a core: CORE/m2m-rom/tests/ and CORE/m2m-rom/); the QNICE
        tools and M2M/rom of the core (CORE/../M2M), or of the folder given
        in PADKIT_M2M (in padkit: ../Lynx-MEGA65/M2M by default).

Paolo Pisati, 2026, GPL v3
"""

import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))


def first(paths):
    for p in paths:
        if os.path.exists(p):
            return os.path.abspath(p)
    sys.exit("not found: " + " or ".join(paths))


SRC = first([os.path.join(HERE, "stick_test.asm"), os.path.join(HERE, "..", "stick_test.asm")])
VARS = os.path.join(os.path.dirname(SRC), "stick_test_vars.asm")
M2M = os.environ.get("PADKIT_M2M") or first([os.path.join(HERE, "..", "..", "..", "M2M", "rom", "sysdef.asm"),
                                              os.path.join(HERE, "..", "..", "Lynx-MEGA65", "M2M", "rom",
                                                           "sysdef.asm")])
if M2M.endswith("sysdef.asm"):
    M2M = os.path.dirname(os.path.dirname(M2M))
QNICE = os.path.join(M2M, "QNICE")
ASM = os.path.join(QNICE, "assembler", "asm")
EMU = os.path.join(QNICE, "emulator", "qnice")
MONITOR = os.path.join(QNICE, "monitor", "monitor.out")

ERRORS = []
QUIET = False
COUNTS = {}

TB_REGS, TB_CHARS, TB_ATTR = 0xD000, 0xD100, 0xD800      # fixed memory of the testbed
STD, INV = 0x0B, 0x8B                                     # M2M$SA_COL_STD(_INV)

TYPE_NAMES = ["1 button", "2 buttons C64 style", "3 buttons C64 style", "5 buttons C64 style",
              "2 buttons Amiga style", "3 buttons Amiga style", "1 button", "1 button"]
TYPE_BTNS = [0x01, 0x03, 0x07, 0x1F, 0x03, 0x07, 0x01, 0x01]
BOXES = ["[Fire  ]", "[B2    ]", "[B3    ]", "[Select]", "[Start ]"]
CLASSES = {0: "-", 1: "pulled up", 2: "open", 3: "-"}
ENTRIES = ["A", "B", "Option 1", "Option 2", "Pause", "Nothing"]


def check(ok, what):
    if not QUIET:
        print(("  ok    " if ok else "  FAIL  ") + what)
    if not ok:
        ERRORS.append(what)


def stat(pad=0, c9=0, c5=0, i9=0, i5=0):
    return pad | c9 << 9 | c5 << 11 | i9 << 13 | i5 << 14


def bits(*names):
    pos = dict(up=0, down=1, left=2, right=3, fire=4, b2=5, b3=6, select=7, start=8)
    return sum(1 << pos[n] for n in names)


# the menu of the testbed: a headline, then the lists of Fire, B2, B3, Select
# and Start, six entries each (lines 1-6, 7-12, ...), then a last line
def menu_lines():
    return ["Controls"] + ENTRIES * 5 + ["Back"]


def lists(counts=(6, 6, 6, 6, 6)):
    return [(1 + 6 * k, counts[k]) for k in range(5)]


def words(text):
    out = []
    for line in text:
        out += [ord(c) for c in " " + line] + [0x5C, 0x6E]
    return out + [0]


# the three windows of stick_test.asm, all M2M$RAMROM_DATA (0x7000), as the testbed gives each
# its own memory
def WINDOWS(regs, chars, attr):
    return [("PT_REGS         .EQU    0x7000", f"PT_REGS         .EQU    0x{regs:04X}"),
            ("PT_VRAM_C       .EQU    0x7000", f"PT_VRAM_C       .EQU    0x{chars:04X}"),
            ("PT_VRAM_A       .EQU    0x7000", f"PT_VRAM_A       .EQU    0x{attr:04X}")]


def source(mutant=None, real=False):
    s = open(SRC).read()
    repl = [] if real else WINDOWS(TB_REGS, TB_CHARS, TB_ATTR)
    for a, b in repl:
        if s.count(a) != 1:
            sys.exit("stick_test.asm: not found once: " + a)
        s = s.replace(a, b)
    s = s.replace("M2M$RAMROM_DEV", "TB_DEV").replace("M2M$RAMROM_4KWIN", "TB_WIN")
    s = s.replace("M2M$CSR,", "TB_CSR,")
    if mutant:
        if s.count(mutant[1]) != 1:
            sys.exit(f"mutant {mutant[0]}: the text is found {s.count(mutant[1])} times")
        s = s.replace(mutant[1], mutant[2])
    return s


STUBS = '''
; the Shell, as stubs
SCR$OSM_M_ON    MOVE    R8, @--SP               ; "M"
                MOVE    0x004D, R8
                RBRA    _TB_LOGR, 1
SCR$OSM_OFF     MOVE    R8, @--SP               ; "O"
                MOVE    0x004F, R8
                RBRA    _TB_LOGR, 1
OPTM_SHOW       MOVE    R8, @--SP               ; "S": the menu is drawn again
                MOVE    0x0053, R8
                RBRA    _TB_LOGR, 1
SCR$OSM_O_ON    MOVE    R8, @--SP               ; "P"
                MOVE    0x0050, R8
                RBRA    _TB_LOGR, 1
_TB_LOGR        MOVE    R9, @--SP
                XOR     R9, R9
                RSUB    TB_LOG1, 1
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                RET

FRAME_FULLSCR   INCRB                           ; "F": both planes cleared
                MOVE    TB_CHARS, R0
                MOVE    TB_ATTR, R1
                MOVE    TB_CELLS, R2
                MOVE    @R2, R2
_TB_FF          MOVE    0, @R0++
                MOVE    M2M$SA_COL_STD, @R1++
                SUB     1, R2
                RBRA    _TB_FF, !Z
                DECRB
                MOVE    R8, @--SP
                MOVE    0x0046, R8
                RBRA    _TB_LOGR, 1

SCR$PRINTSTRXY  MOVE    R8, @--SP               ; string R8 at x R9, y R10
                MOVE    R9, @--SP
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                INCRB
                MOVE    R8, R0
                MOVE    R9, R1
                MOVE    R10, R8
                MOVE    SCR$SYS_DX, R9
                MOVE    @R9, R9
                SYSCALL(mulu, 1)
                ADD     R1, R10
                ADD     TB_CHARS, R10
_TB_PS1         MOVE    @R0++, R2
                RBRA    _TB_PS2, Z
                MOVE    R2, @R10++
                RBRA    _TB_PS1, 1
_TB_PS2         DECRB
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                RET

SAVE_DEVSEL     INCRB
                MOVE    R8, R1
                MOVE    TB_DEV, R0
                MOVE    @R0, @R1++
                MOVE    TB_WIN, R0
                MOVE    @R0, @R1
                DECRB
                RET
RESTORE_DEVSEL  INCRB
                MOVE    R8, R1
                MOVE    TB_DEV, R0
                MOVE    @R1++, @R0
                MOVE    TB_WIN, R0
                MOVE    @R1, @R0
                DECRB
                RET

M2M$GET_SETTING INCRB
                MOVE    TB_SETTINGS, R0
                ADD     R8, R0
                MOVE    @R0, R9
                DECRB
                RET

; a turn of the loop: the first logs register 0, register 7 and the CSR ("T",
; "J", "K"); at turn TB_CHG_AT the words of TB_NEW go to the register; then
; PT_CORE_IO, as HANDLE_CORE_IO of a core
HANDLE_IO       MOVE    R8, @--SP
                MOVE    R9, @--SP
                INCRB
                MOVE    TB_ITER, R0
                ADD     1, @R0
                MOVE    @R0, R1
                CMP     1, R1
                RBRA    _TB_HI1, !Z
                MOVE    0x0054, R8
                MOVE    TB_REGS, R9
                MOVE    @R9, R9
                RSUB    TB_LOG1, 1
                MOVE    0x004A, R8
                MOVE    TB_REGS, R9
                ADD     7, R9
                MOVE    @R9, R9
                RSUB    TB_LOG1, 1
                MOVE    0x004B, R8
                MOVE    TB_CSR, R9
                MOVE    @R9, R9
                RSUB    TB_LOG1, 1
_TB_HI1         MOVE    TB_CHG_AT, R2
                CMP     @R2, R1
                RBRA    _TB_HI3, !Z
                MOVE    TB_NEW, R2
                MOVE    TB_REGS, R3
                ADD     1, R3
                MOVE    6, R4
_TB_HI2         MOVE    @R2++, @R3++
                SUB     1, R4
                RBRA    _TB_HI2, !Z
_TB_HI3         MOVE    TB_DEV, R2              ; PT_CORE_IO must keep the device
                MOVE    0x0042, @R2             ; and the window ("X" if not)
                MOVE    TB_WIN, R3
                MOVE    0x0043, @R3
                RSUB    PT_CORE_IO, 1
                CMP     0x0042, @R2
                RBRA    _TB_HI4, !Z
                CMP     0x0043, @R3
                RBRA    _TB_HI5, Z
_TB_HI4         MOVE    0x0058, R8
                XOR     R9, R9
                RSUB    TB_LOG1, 1
_TB_HI5         DECRB
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                RET

KEYB$SCAN       RET
KEYB$GETKEY     INCRB                           ; Return from turn TB_KEY_AT on
                XOR     R8, R8
                MOVE    TB_ITER, R0
                MOVE    TB_KEY_AT, R1
                CMP     @R1, @R0
                RBRA    _TB_GK, N
                MOVE    M2M$KEY_RETURN, R8
_TB_GK          DECRB
                RET

TB_LOG1         INCRB
                MOVE    TB_LOGPTR, R0
                MOVE    @R0, R1
                MOVE    R8, @R1++
                MOVE    R9, @R1++
                MOVE    0, @R1
                MOVE    R1, @R0
                DECRB
                RET

TB_HEX          INCRB                           ; R0 words from R8 on, in hex
                MOVE    R8, R1
                MOVE    R9, R2
_TB_HX          MOVE    @R1++, R8
                SYSCALL(puthex, 1)
                SUB     1, R2
                RBRA    _TB_HX, !Z
                SYSCALL(crlf, 1)
                DECRB
                RET
'''


def testbed(case, mutant=None, real=False):
    dx, dy = case["screen"]
    sentinel_cells = dx * (dy + 2)
    regs = [0] + [case["regs"][0][0], case["regs"][0][1], case["types"][0],
                  case["regs"][1][0], case["regs"][1][1], case["types"][1], 0]
    new = case.get("new", case["regs"])
    new6 = [new[0][0], new[0][1], case["types"][0], new[1][0], new[1][1], case["types"][1]]
    settings = [0] * 64
    for k, sel in enumerate(case["sel"]):
        if sel is not None:
            settings[1 + 6 * k + sel] = 1
    lst = ", ".join(f"{a}, {n}" for a, n in lists(case.get("counts", (6, 6, 6, 6, 6))))
    if case["kind"] == "run":
        body = '''                MOVE    IO$CYC_STATE, R1        ; the count starts here
                MOVE    1, @R1
                RSUB    PT_RUN, 1
                MOVE    IO$CYC_LO, R1
                MOVE    TB_COUNT, R2
                MOVE    @R1++, @R2++
                MOVE    @R1, @R2
'''
    else:                                       # the counts of the parts
        body = '''                MOVE    PT_TYPES, R0            ; as PT_RUN does
                MOVE    TB_REGS, R1
                MOVE    @R1, R2                 ; (no use)
                MOVE    {t0}, @R0++
                MOVE    {t1}, @R0
                RSUB    _PT_NAMES, 1
                RSUB    FRAME_FULLSCR, 1
                MOVE    PT_LAST, R0             ; port 1 as in the register
                MOVE    TB_REGS, R1
                ADD     1, R1
                MOVE    @R1++, @R0++
                MOVE    @R1++, @R0++
                ADD     1, R1
                MOVE    @R1++, @R0++
                MOVE    @R1, @R0
                MOVE    IO$CYC_STATE, R1        ; 1: _PT_DRAW of port 1
                MOVE    1, @R1
                XOR     R8, R8
                RSUB    _PT_DRAW, 1
                MOVE    IO$CYC_LO, R1
                MOVE    TB_COUNT, R2
                MOVE    @R1, @R2
                MOVE    IO$CYC_STATE, R1        ; 2: _PT_POLL, nothing changed
                MOVE    1, @R1
                RSUB    _PT_POLL, 1
                MOVE    IO$CYC_LO, R1
                MOVE    TB_COUNT, R2
                ADD     1, R2
                MOVE    @R1, @R2
                MOVE    PT_LAST, R0             ; 3: _PT_POLL, both ports changed
                MOVE    0xFFFF, @R0++
                MOVE    0xFFFF, @R0++
                MOVE    0xFFFF, @R0++
                MOVE    0xFFFF, @R0
                MOVE    IO$CYC_STATE, R1
                MOVE    1, @R1
                RSUB    _PT_POLL, 1
                MOVE    IO$CYC_LO, R1
                MOVE    TB_COUNT, R2
                ADD     2, R2
                MOVE    @R1, @R2
'''.format(t0=case["types"][0], t1=case["types"][1])
    return f'''#include "{QNICE}/dist_kit/sysdef.asm"
#include "{QNICE}/dist_kit/monitor.def"
#include "{M2M}/rom/sysdef.asm"

                .ORG    0x8000
                MOVE    0xFEE0, SP
                MOVE    TB_CHARS, R0            ; both planes: the sentinel
                MOVE    TB_ATTR, R1
                MOVE    {sentinel_cells}, R2
_TB_SENT        MOVE    0xEEEE, @R0++
                MOVE    0xEEEE, @R1++
                SUB     1, R2
                RBRA    _TB_SENT, !Z
                MOVE    TB_REGS, R0             ; the register
                MOVE    TB_REGS0, R1
                MOVE    8, R2
_TB_REGS        MOVE    @R1++, @R0++
                SUB     1, R2
                RBRA    _TB_REGS, !Z
{body}
                MOVE    TB_S_R, R8
                SYSCALL(puts, 1)
                MOVE    TB_REGS, R8
                MOVE    8, R9
                RSUB    TB_HEX, 1
                MOVE    TB_S_K, R8
                SYSCALL(puts, 1)
                MOVE    TB_CSR, R8
                MOVE    3, R9                   ; the CSR, the device, the window
                RSUB    TB_HEX, 1
                MOVE    TB_S_W, R8              ; the words of stick_test.asm
                SYSCALL(puts, 1)
                MOVE    TB_PT_END, R8
                SUB     TB_PT_START, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                MOVE    TB_S_N, R8
                SYSCALL(puts, 1)
                MOVE    TB_COUNT, R8
                MOVE    3, R9
                RSUB    TB_HEX, 1
                MOVE    TB_CHARS, R0
                MOVE    {dy + 2}, R1
_TB_DC          MOVE    TB_S_C, R8
                SYSCALL(puts, 1)
                MOVE    R0, R8
                MOVE    {dx}, R9
                RSUB    TB_HEX, 1
                ADD     {dx}, R0
                SUB     1, R1
                RBRA    _TB_DC, !Z
                MOVE    TB_ATTR, R0
                MOVE    {dy + 2}, R1
_TB_DA          MOVE    TB_S_A, R8
                SYSCALL(puts, 1)
                MOVE    R0, R8
                MOVE    {dx}, R9
                RSUB    TB_HEX, 1
                ADD     {dx}, R0
                SUB     1, R1
                RBRA    _TB_DA, !Z
                MOVE    TB_LOGBUF, R0
_TB_DL          CMP     0, @R0
                RBRA    _TB_DE, Z
                MOVE    TB_S_L, R8
                SYSCALL(puts, 1)
                MOVE    R0, R8
                MOVE    2, R9
                RSUB    TB_HEX, 1
                ADD     2, R0
                RBRA    _TB_DL, 1
_TB_DE          MOVE    TB_S_END, R8
                SYSCALL(puts, 1)
                HALT

; ---------------------------------------------------------------------------
TB_PT_START
{source(mutant, real)}
TB_PT_END
{STUBS}
; the part of the core
PT_DEVICE       .EQU    0x0105
PT_LISTS        .DW     {lst}
OPTM_IR_ITEMS   .EQU    {optm_ir_items()}

TB_REGS         .EQU    0x{TB_REGS:04X}
TB_CHARS        .EQU    0x{TB_CHARS:04X}
TB_ATTR         .EQU    0x{TB_ATTR:04X}
TB_S_R          .ASCII_W "R "
TB_S_K          .ASCII_W "K "
TB_S_N          .ASCII_W "N "
TB_S_W          .ASCII_W "W "
TB_S_C          .ASCII_W "C "
TB_S_A          .ASCII_W "A "
TB_S_L          .ASCII_W "L "
TB_S_END        .ASCII_W "END\\n"
TB_CSR          .DW     0x{case["csr"]:04X}
TB_DEV          .DW     0x1234
TB_WIN          .DW     0x5678
TB_REGS0        .DW     {", ".join(f"0x{w:04X}" for w in regs)}
TB_NEW          .DW     {", ".join(f"0x{w:04X}" for w in new6)}
TB_CHG_AT       .DW     {case.get("chg_at", 0)}
TB_KEY_AT       .DW     {case.get("key_at", 2)}
TB_ITER         .DW     0
TB_COUNT        .DW     0, 0, 0
TB_CELLS        .DW     {dx * dy}
SCR$SYS_DX      .DW     {dx}
SCR$OSM_M_X     .DW     {case.get("origin", (0, 0))[0]}
SCR$OSM_M_Y     .DW     {case.get("origin", (0, 0))[1]}
{dw("TB_SETTINGS", settings)}
{dw("TB_ITEMS", words(menu_lines()))}
OPTM_DATA       .DW     TB_RECORD
TB_RECORD       .BLOCK  {optm_ir_items()}
                .DW     TB_ITEMS
TB_LOGPTR       .DW     TB_LOGBUF
TB_LOGBUF       .BLOCK  64
#include "{VARS}"
'''


def dw(label, values, per_line=8):
    """.DW lines of at most per_line words (cpp and the assembler cut long lines)"""
    out = []
    for i in range(0, len(values), per_line):
        part = ", ".join(f"0x{v:04X}" for v in values[i:i + per_line])
        out.append(f"{(label if i == 0 else ''):16s}.DW     {part}")
    return "\n".join(out)


def optm_ir_items():
    t = open(os.path.join(M2M, "rom", "menu.asm")).read()
    a = t.index("OPTM_IR_ITEMS   .EQU")
    return int(t[a:t.index("\n", a)].split()[2])


def run_case(case, mutant=None):
    with tempfile.TemporaryDirectory() as d:
        open(os.path.join(d, "tb.asm"), "w").write(testbed(case, mutant))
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

    def hexes(l):
        t = l[2:].replace(" ", "")
        return [int(t[i:i + 4], 16) for i in range(0, len(t), 4)]
    res = {"regs": hexes(next(l for l in lines if l.startswith("R "))),
           "csr": hexes(next(l for l in lines if l.startswith("K "))),
           "count": hexes(next(l for l in lines if l.startswith("N "))),
           "words": hexes(next(l for l in lines if l.startswith("W ")))[0],
           "chars": [hexes(l) for l in lines if l.startswith("C ")],
           "attrs": [hexes(l) for l in lines if l.startswith("A ")],
           "log": [tuple(hexes(l)) for l in lines if l.startswith("L ")]}
    return res


def model(case, regs=None):
    """The screen as stick_test.asm should leave it: {(x, y): char}, {reversed (x, y)}"""
    ox, oy = case.get("origin", (0, 0))
    names = []
    counts = case.get("counts", (6, 6, 6, 6, 6))
    for k, sel in enumerate(case["sel"]):
        names.append("" if counts[k] == 0 else ENTRIES[sel if sel is not None else 0])
    chars, inv = {}, set()

    def put(x, y, s):
        for i, c in enumerate(s):
            chars[(ox + x + i, oy + y)] = c
    put(2, 1, "Stick test")
    put(2, 21, "Return: back to the menu")
    for p in (0, 1):
        r = 3 if p == 0 else 12
        t = case["types"][p]
        st, raw = (regs or case.get("new", case["regs"]))[p]
        put(2, r, f"PORT {p + 1}")
        put(10, r, TYPE_NAMES[t])
        put(5, r + 1, "U")
        put(3, r + 2, "L")
        put(7, r + 2, "R")
        put(5, r + 3, "D")
        b = TYPE_BTNS[t]
        for k in range(5):
            if b >> k & 1:
                put(11, r + 1 + k, BOXES[k])
                put(20, r + 1 + k, names[k])
                if st >> (4 + k) & 1:
                    inv |= {(ox + 11 + i, oy + r + 1 + k) for i in range(8)}
        for bit, (x, y) in ((0, (4, 1)), (2, (2, 2)), (3, (6, 2)), (1, (4, 3))):
            if st >> bit & 1:
                inv |= {(ox + x + i, oy + r + y) for i in range(3)}
        if b & 2:
            put(20, r + 2, ("ignored" if st >> 13 & 1 else names[1]).ljust(10))
        if b & 4:
            put(20, r + 3, ("ignored" if st >> 14 & 1 else names[2]).ljust(10))
        put(2, r + 6, "pin 9")
        put(2, r + 7, "pin 5")
        put(8, r + 6, f"{raw & 255:3d}")
        put(12, r + 6, CLASSES[st >> 9 & 3].ljust(9))
        put(8, r + 7, f"{raw >> 8:3d}")
        put(12, r + 7, CLASSES[st >> 11 & 3].ljust(9))
    return chars, inv


def render(res, dx, dy):
    out = []
    for y in range(dy):
        row = "".join(" " if c in (0, 0x20) else (chr(c) if 32 < c < 127 else "?") for c in res["chars"][y])
        out.append(row.rstrip())
    return out


def compare(case, res, tag):
    dx, dy = case["screen"]
    chars, inv = model(case)
    bad = []
    for y in range(dy + 2):
        for x in range(dx):
            c = res["chars"][y][x]
            a = res["attrs"][y][x]
            if y >= dy:
                if c != 0xEEEE or a != 0xEEEE:
                    bad.append(f"({x},{y}) written below the screen")
                continue
            want = chars.get((x, y), " ")
            got = " " if c in (0, 0x20) else chr(c) if c < 0x110000 else "?"
            if got != want:
                bad.append(f"({x},{y}) '{got}' not '{want}'")
            wa = INV if (x, y) in inv else STD
            if a != wa:
                bad.append(f"({x},{y}) attribute {a:02X} not {wa:02X}")
            if (x in (0, dx - 1) or y in (0, dy - 1)) and (c != 0 or a != STD):
                bad.append(f"({x},{y}) on the frame")
    check(not bad, f"{tag}: the screen ({dx} x {dy})" + ("" if not bad else ": " + "; ".join(bad[:4])))
    return bad


# qasm assembles an .EQU whose value is a symbol as 0xFFFF, without a warning or an error (P4B on
# hardware, 2026-12-14: PT_REGS, PT_VRAM_C and PT_VRAM_A were ".EQU M2M$RAMROM_DATA", the screen
# read the Shell ROM and drew into it, and the sticks never reached the Lynx; the testbed had
# replaced those lines with its own numbers, so nothing here saw it)
EQU_SYMBOL = re.compile(r"^[ \t]*[A-Za-z_$][A-Za-z0-9_$.]*[ \t]+\.EQU[ \t]+[A-Za-z_$].*$", re.I | re.M)


def equ_symbols(text):
    """The .EQU lines whose value is a symbol"""
    return [m.group(0).strip() for m in EQU_SYMBOL.finditer(text)]


def listing_equs(text):
    """{name: value} of the EQU-list of a qasm listing"""
    a = text.find("EQU-list:")
    b = text.find("Label-list:", a)
    part = text[a:b] if a >= 0 else ""
    return {n: int(v, 16) for n, v in re.findall(r"([A-Za-z_$][A-Za-z0-9_$.]*)\s+:\s+0x([0-9A-Fa-f]{4})", part)}


def check_source():
    for f in (SRC, VARS):
        bad = equ_symbols(open(f).read())
        check(not bad, f"{os.path.basename(f)}: no .EQU whose value is a symbol"
              + ("" if not bad else ": " + "; ".join(bad)))
    check(equ_symbols("X               .EQU    M2M$RAMROM_DATA ; c\nY .EQU 0x7000\n; Z .EQU W\n")
          == ["X               .EQU    M2M$RAMROM_DATA ; c"], "the .EQU check finds an .EQU with a symbol")
    m = re.search(r"^M2M\$RAMROM_DATA\s+\.EQU\s+0x([0-9A-Fa-f]+)", open(os.path.join(M2M, "rom", "sysdef.asm")).read(),
                  re.M)
    window = int(m.group(1), 16) if m else None
    check(window == 0x7000, f"M2M$RAMROM_DATA of the framework is 0x7000, the number in stick_test.asm ({window})")
    # the real source, without the windows of the testbed: assembled with a listing
    case = next(c for n, c in cases())
    with tempfile.TemporaryDirectory() as d:
        open(os.path.join(d, "tb.asm"), "w").write(testbed(case, real=True))
        pre = subprocess.run(["gcc", "-xc", "-E", "tb.asm"], cwd=d, capture_output=True, text=True)
        open(os.path.join(d, "pre.asm"), "w").write("\n".join(l for l in pre.stdout.splitlines()
                                                              if not l.startswith("#")) + "\n")
        subprocess.run([os.path.join(QNICE, "assembler", "qasm"), "pre.asm", "pre.out", "pre.lis"], cwd=d,
                       capture_output=True, text=True)
        lis = open(os.path.join(d, "pre.lis")).read() if os.path.exists(os.path.join(d, "pre.lis")) else ""
    equs = listing_equs(lis)
    for n in ("PT_REGS", "PT_VRAM_C", "PT_VRAM_A"):
        check(equs.get(n) == 0x7000, f"the real source assembles {n} as 0x7000 ({equs.get(n)})")
    ffff = sorted(n for n, v in equs.items() if v == 0xFFFF and n.startswith("PT_"))
    check(not ffff, "no PT_ name is 0xFFFF in the listing" + ("" if not ffff else ": " + ", ".join(ffff)))


# ---------------------------------------------------------------------------

def cases():
    p1 = stat(bits("left", "b2"), c9=1, c5=1, i5=1)             # the mockup: L, B2, B3 ignored
    p2 = stat(0, c9=2, c5=2)
    yield "mockup_sms", dict(kind="run", screen=(32, 24), types=(2, 0), sel=(0, 1, 2, 3, 4),
                             regs=((p1, 0 << 8 | 2), (p2, 0xFFFF)), csr=0x0004)
    yield "mockup_lynx", dict(kind="run", screen=(40, 30), types=(2, 0), sel=(0, 1, 2, 3, 4),
                              regs=((p1, 0 << 8 | 2), (p2, 0xFFFF)), csr=0x0004)
    q1 = stat(bits("select", "start", "fire", "b3"), c9=2, c5=1)
    q2 = stat(bits("up", "right"), c9=1, c5=1, i9=1)
    yield "five_and_amiga", dict(kind="run", screen=(32, 24), types=(3, 4), sel=(4, 3, 5, 3, 4),
                                 regs=((q1, 37 << 8 | 255), (q2, 0 << 8 | 49)), csr=0x0014)
    yield "three_amiga_105", dict(kind="run", screen=(32, 24), types=(5, 1), sel=(1, 0, 2, 3, 4),
                                  regs=((stat(bits("down", "b2"), c9=2, c5=0), 105 << 8 | 199),
                                        (stat(bits("b2"), c9=1, c5=2), 255 << 8 | 10)), csr=0x0034)
    yield "change", dict(kind="run", screen=(32, 24), types=(1, 2), sel=(0, 1, 2, 3, 4),
                         regs=((stat(0, c9=2, c5=2, i9=1), 0xFFFF), (stat(0, c9=2, c5=1, i5=1), 31 << 8 | 255)),
                         new=((stat(bits("b2", "fire"), c9=1, c5=2), 255 << 8 | 50),
                              (stat(bits("left"), c9=2, c5=1, i5=1), 32 << 8 | 255)),
                         chg_at=3, key_at=6, csr=0x0004)
    yield "names_and_origin", dict(kind="run", screen=(40, 30), types=(3, 6), sel=(4, None, 1, 0, 5),
                                   counts=(6, 6, 6, 0, 6), origin=(2, 1),
                                   regs=((stat(bits("start"), c9=2, c5=2), 0xFFFF), (0, 0)), csr=0x0000)


def run_all(mutant=None):
    got = {}
    for name, case in cases():
        res = run_case(case, mutant)
        if res is None:
            if mutant:
                return False
            check(False, f"{name}: the testbed did not end")
            continue
        got[name] = res
        dx, dy = case["screen"]
        n0 = len(ERRORS)
        compare(case, res, name)
        regs, (csr, dev, win) = res["regs"], res["csr"]
        check(regs[0] == 0, f"{name}: register 0 (test on) is 0 after the screen")
        check(csr == case["csr"], f"{name}: the CSR as before ({csr:04X})")
        check(regs[7] == case["csr"], f"{name}: register 7 has the CSR after the screen ({regs[7]:04X})")
        check((dev, win) == (0x1234, 0x5678), f"{name}: the device and window as before")
        log = res["log"]
        first = {t: v for t, v in reversed(log)}
        check(first.get(0x54) == 1, f"{name}: register 0 (test on) is 1 during the screen")
        check(first.get(0x4B) == case["csr"] | 0x0030, f"{name}: both joystick ports on during the screen")
        check(first.get(0x4A) == case["csr"] | 0x0030, f"{name}: register 7 has them during the screen")
        tags = [chr(t) for t, v in log]
        check("X" not in tags, f"{name}: PT_CORE_IO keeps the device and the window")
        check("".join(t for t in tags if t in "MFOSP") == "MFOSP",
              f"{name}: main OSM, frame, then off, the menu again, its OSM ({''.join(tags)})")
        if mutant is None and len(ERRORS) > n0:
            print("\n".join(render(res, dx, dy)))
    if mutant is None and "change" in got:
        c = got["change"]["count"]
        COUNTS["run"] = c[0] | c[1] << 16
        print(f"  instructions: PT_RUN of the case change (6 turns of the loop, one change) {COUNTS['run']}")
    if mutant is None and "mockup_sms" in got:
        print("  the screen of mockup_sms (32 x 24):")
        for line in render(got["mockup_sms"], 32, 24):
            print("   |" + line)
    return True


def counts():
    p = stat(bits("left", "select", "b2"), c9=1, c5=2)
    case = dict(kind="parts", screen=(32, 24), types=(3, 3), sel=(0, 1, 2, 3, 4),
                regs=((p, 255 << 8 | 105), (p, 255 << 8 | 105)), csr=0)
    res = run_case(case)
    if res is None:
        check(False, "counts: the testbed did not end")
        return
    draw, idle, both = res["count"]
    print(f"  instructions: one redraw of a port (_PT_DRAW, 5 buttons) {draw}, "
          f"a poll without change (_PT_POLL) {idle}, a poll with both ports drawn {both}")
    COUNTS.update(draw=draw, idle=idle, both=both, words=res["words"])
    print(f"  ROM: stick_test.asm takes {res['words']} words (code, strings, tables); "
          f"stick_test_vars.asm 64 words of RAM")


MUTANTS = [
    ("ignored_bits_swapped", "AND     0x2000, R9              ; pin 9 ignored", "AND     0x4000, R9"),
    ("csr_not_restored", "                OR      @R1, @R0\n                RSUB    PT_CORE_IO, 1",
     "                RSUB    PT_CORE_IO, 1"),
    ("test_not_off", "                MOVE    0, @R0\n                MOVE    PT_DEVSEL, R8",
     "                MOVE    1, @R0\n                MOVE    PT_DEVSEL, R8"),
    ("test_not_on", "                MOVE    PT_REGS, R0             ; PT_R_CTL\n                MOVE    1, @R0",
     "                MOVE    PT_REGS, R0\n                MOVE    0, @R0"),
    ("joysticks_not_on", "                OR      PT_CSR_JOY, @R0\n", ""),
    ("no_core_io", "                MOVE    @R4, @R5\n", ""),
    ("label_next_line", "                MOVE    R8, R1                  ; R1: lines to skip",
     "                MOVE    R8, R1\n                ADD     1, R1"),
    ("label_keeps_space", "_PT_LB_3        CMP     0x0020, @R0", "_PT_LB_3        CMP     0x0021, @R0"),
    ("names_next_entry", "                MOVE    R3, R5\n                RBRA    _PT_NA_4, 1",
     "                MOVE    R3, R5\n                ADD     1, R5\n                RBRA    _PT_NA_4, 1"),
    ("num_tens_for_hundreds", "                CMP     0, R1\n                RBRA    _PT_NU_5, Z",
     "                CMP     0, R2\n                RBRA    _PT_NU_5, Z"),
    ("class_swapped", "                MOVE    PT_S_PULLED, R8", "                MOVE    PT_S_OPEN, R8"),
    ("left_right_swapped", "                AND     0x0004, R9", "                AND     0x0008, R9"),
    ("no_redraw_on_state", "                MOVE    R5, @R2\n                MOVE    1, R4\n_PT_PO_2",
     "                MOVE    R5, @R2\n                MOVE    0, R4\n_PT_PO_2"),
    ("type2_from_type1", "ADD     PT_R_TYPE2, R0", "ADD     PT_R_TYPE1, R0"),
    ("box_too_narrow", "PT_W_BOX        .EQU    8", "PT_W_BOX        .EQU    7"),
    ("device_not_restored", "                RSUB    RESTORE_DEVSEL, 1\n", ""),
    ("core_io_keeps_device", "                MOVE    R1, @R0\n                MOVE    R3, @R2\n                DECRB",
     "                DECRB"),
    ("five_without_start", "0x0001, 0x0003, 0x0007, 0x001F,", "0x0001, 0x0003, 0x0007, 0x000F,"),
    ("pin5_class_from_pin9", "                SHR     11, R8", "                SHR     9, R8"),
    ("menu_not_drawn_again", "                RSUB    OPTM_SHOW, 1\n", ""),
    ("origin_x_ignored", "                MOVE    SCR$OSM_M_X, R4\n                MOVE    @R4, R4\n",
     "                XOR     R4, R4\n"),
]


def main():
    global QUIET
    args = sys.argv[1:]
    QUIET = "-q" in args
    print(f"stick_test.asm: {SRC}\nM2M: {M2M}")
    check_source()
    run_all()
    counts()
    if "--mutants" in args:
        QUIET = True
        survived = []
        for name, old, new in MUTANTS:
            before = len(ERRORS)
            ok = run_all((name, old, new))
            killed = (not ok) or len(ERRORS) > before
            del ERRORS[before:]
            print(f"  mutant {name:26s} {'killed' if killed else 'SURVIVED'}")
            if not killed:
                survived.append(name)
        QUIET = "-q" in args
        check(not survived, f"{len(MUTANTS)} mutants, all killed" if not survived
              else "mutants survived: " + ", ".join(survived))
    print("RESULT: " + ("PASS" if not ERRORS else f"FAIL ({len(ERRORS)})"))
    return 1 if ERRORS else 0


if __name__ == "__main__":
    sys.exit(main())
