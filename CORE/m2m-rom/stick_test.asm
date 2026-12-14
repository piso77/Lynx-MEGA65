; ****************************************************************************
; padkit: the "Stick test" screen of the Shell (QNICE)
;
; Shows what the two stick decoders of the core see (vhdl/pad_decoder.vhd,
; through the register vhdl/pad_register.vhd), on the main OSM, and the keys
; of the core when the OSM has the rows for them (30 or more: the Lynx):
;
;    Stick test
;
;    PORT 1  3 buttons C64 style
;       U     [Fire  ] A
;     L   R   [B2    ] B                (a pressed direction, button or key
;       D     [B3    ] ignored           is shown in reverse)
;
;
;    pin 9   2 pulled up
;    pin 5   0 pulled up
;
;    PORT 2  1 button
;    ...
;    KEYS                               (only with 30 rows or more)
;       U     [X     ] A
;     L   R   [Z     ] B
;       D     [1     ] Option 1
;             [2     ] Option 2
;             [Return] Pause
;
;    Run/Stop: back to the menu
;
; Only the buttons of the stick type of the port are shown. The name after a
; button is the entry of its list in the menu of the core (Fire: A, ...); "ignored"
; while the pin of B2 or B3 was never seen at rest. pin 9 and pin 5: the count
; (open = 255) and the class of the decoder. KEYS: the cursor keys on the
; d-pad, then a box per button of the machine with its key (the entry of the
; button's list in the Keys menu of the core, at most 6 characters) and the
; button. Without the KEYS block the screen fits the smallest OSM of the cores
; (32 x 24 characters: SMS). Only Run/Stop and Help go back to the menu; the
; other keys the Shell sees (cursor keys, Return, Space, F1, F3, F9, F11, F13)
; are ignored, so that they can be tried on the KEYS block.
;
; While the screen is open, the joystick ports are on in the CSR (every core
; has JOY_x_AT_OSD = false), so that the framework passes their lines to the
; core, with the KEYS block also the keyboard (KEYBOARD_AT_OSD = false), and
; register 0 says "test on", so that the core holds both pads and all its keys
; back from the machine (the keys go to register 8). Everything is as before
; afterwards. The order never lets a stick or a key reach the machine: the
; test on, then the CSR bits on; at the end the CSR as before, then a wait of
; 2.6 ms or more (_PT_SETTLE: the framework releases a held key for the core
; only when its scan, once per ms, comes to that key), then the test off.
;
; The core defines, before it includes this file (after shell.asm):
;   PT_DEVICE   .EQU  the device id of pad_register.vhd
;   PT_LISTS    .DW   five pairs "first, count": the lists of Fire, B2, B3,
;                     Select and Start in its menu (flat OPTM_GROUPS indices,
;                     the C_MENU_* constants); count 0: the core has none
;   PT_KEYLISTS .DW   five pairs "first, count": the lists of the keys of the
;                     buttons of the machine in its menu, in the order of
;                     register 8 (bits 4 to 8); count 0: no key for that
;                     button, all five 0: no KEYS block (a core without keys)
;   PT_KEYBTNS  .DW   five strings: the names of those buttons
; and includes stick_test_vars.asm with its variables.
;
; Routines:
;   PT_RUN      the screen, until Run/Stop or Help; then the menu is drawn
;               again (as after a help page: OPTM_SHOW, SCR$OSM_O_ON)
;   PT_CORE_IO  for HANDLE_CORE_IO: the CSR to register 7 of the device,
;               which keeps the joystick bits (the core gates B2 and B3 of a
;               port with them, as the framework gates its lines); all
;               registers are kept
;   _PT_KSTATIC and _PT_KDRAW draw the KEYS block from the row given in R8
;   (PT_RUN: PT_ROW_KEYS), so that another layout can put it elsewhere.
;
; Paolo Pisati, 2026, GPL v3
; ****************************************************************************

; the registers of pad_register.vhd
PT_R_CTL        .EQU    0x0000                  ; bit 0: the test screen is open
PT_R_STAT1      .EQU    0x0001                  ; port 1: the state word
PT_R_TYPE1      .EQU    0x0003                  ; port 1: the stick type
PT_R_TYPE2      .EQU    0x0006                  ; port 2: the stick type
PT_R_CSR        .EQU    0x0007                  ; the CSR: bits 4, 5 are kept
PT_R_KEYS       .EQU    0x0008                  ; the keys of the core (the pad's bits)

; the windows of the register and of the two planes of the VRAM (three names,
; so that a test can give each its own memory). All three are M2M$RAMROM_DATA,
; written as the number: qasm assembles an .EQU whose value is a symbol as
; 0xFFFF, without a warning (P4B on hardware, 2026-12-14: the screen read the
; Shell ROM, and the sticks never reached the Lynx). stick_test_test.py checks
; the number against the framework's sysdef.asm.
PT_REGS         .EQU    0x7000                  ; = M2M$RAMROM_DATA
PT_VRAM_C       .EQU    0x7000                  ; = M2M$RAMROM_DATA (M2M$VRAM_DATA: characters)
PT_VRAM_A       .EQU    0x7000                  ; = M2M$RAMROM_DATA (M2M$VRAM_ATTR: attributes)

; the bits of the CSR (numbers, see above; the test checks them against sysdef.asm)
PT_CSR_JOY      .EQU    0x0030                  ; M2M$CSR_JOY1 and M2M$CSR_JOY2
PT_CSR_ALL      .EQU    0x0038                  ; and M2M$CSR_KBD: M2M$CSR_KBD_JOY
PT_CSR_UNALL    .EQU    0xFFC7                  ; M2M$CSR_UN_KBD_JOY

; the layout: columns and rows inside the frame of the main OSM
PT_ROW_P1       .EQU    3                       ; the block of port 1
PT_ROW_P2       .EQU    12                      ; the block of port 2
PT_ROW_FOOT     .EQU    21                      ; the footer without the KEYS block
PT_ROW_KEYS     .EQU    21                      ; the KEYS block, rows 21 to 26
PT_ROW_KFOOT    .EQU    28                      ; the footer under it
PT_KEYS_DY      .EQU    30                      ; the rows of the OSM it needs
PT_X_TYPE       .EQU    10                      ; the stick type after "PORT n"
PT_X_BOX        .EQU    11                      ; the boxes of the buttons
PT_W_BOX        .EQU    8
PT_W_KEY        .EQU    6                       ; at most 6 characters of a key
PT_X_NAME       .EQU    20                      ; the name of the menu
PT_W_NAME       .EQU    10
PT_X_VALUE      .EQU    8                       ; the count of a pin
PT_X_CLASS      .EQU    12                      ; its class
PT_W_CLASS      .EQU    9
PT_NAME_SIZE    .EQU    11                      ; words of a name in PT_NAMES

; ----------------------------------------------------------------------------
; PT_RUN: the stick test screen
; Input/Output: none, all registers are kept
; ----------------------------------------------------------------------------

PT_RUN          SYSCALL(enter, 1)

                MOVE    PT_DEVSEL, R8           ; the device and window now
                RSUB    SAVE_DEVSEL, 1

                ; the test on (before the joysticks), the stick types
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    PT_DEVICE, @R0
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    0, @R0
                MOVE    PT_REGS, R0             ; PT_R_CTL
                MOVE    1, @R0
                MOVE    PT_TYPES, R2
                MOVE    PT_REGS, R0
                ADD     PT_R_TYPE1, R0
                MOVE    @R0, R1
                AND     0x0007, R1
                MOVE    R1, @R2++
                MOVE    PT_REGS, R0
                ADD     PT_R_TYPE2, R0
                MOVE    @R0, R1
                AND     0x0007, R1
                MOVE    R1, @R2

                ; the KEYS block (PT_KROW: its first row, 0: none) when the
                ; OSM has the rows and the core has keys; then the keyboard
                ; goes on with the joysticks
                MOVE    PT_KROW, R3
                MOVE    0, @R3
                MOVE    PT_CSR_JOY, R4          ; R4: the bits of the CSR to set
                MOVE    SCR$OSM_M_DY, R1
                CMP     PT_KEYS_DY, @R1         ; N: fewer rows
                RBRA    _PT_RU_1, N
                RSUB    _PT_KBTNS, 1
                CMP     0, R8
                RBRA    _PT_RU_1, Z             ; no keys
                MOVE    PT_ROW_KEYS, @R3
                MOVE    PT_CSR_ALL, R4

                ; the joystick ports (and the keyboard) on: the framework
                ; passes their lines to the core
_PT_RU_1        MOVE    M2M$CSR, R0
                MOVE    @R0, R1
                AND     PT_CSR_ALL, R1
                MOVE    PT_CSRSAVE, R2
                MOVE    R1, @R2
                OR      R4, @R0
                RSUB    PT_CORE_IO, 1

                MOVE    PT_LAST, R0             ; nothing drawn yet
                MOVE    0xFFFF, @R0++
                MOVE    0xFFFF, @R0++
                MOVE    0xFFFF, @R0++
                MOVE    0xFFFF, @R0++
                MOVE    0xFFFF, @R0             ; (the keys)

                RSUB    _PT_NAMES, 1            ; the names of the menu

                RSUB    SCR$OSM_M_ON, 1         ; the screen
                RSUB    FRAME_FULLSCR, 1
                MOVE    PT_S_TITLE, R8
                MOVE    2, R9
                MOVE    1, R10
                RSUB    _PT_TEXT, 1
                MOVE    PT_S_FOOT, R8
                MOVE    PT_ROW_FOOT, R10
                MOVE    PT_KROW, R0
                CMP     0, @R0
                RBRA    _PT_RU_2, Z
                MOVE    PT_ROW_KFOOT, R10
_PT_RU_2        RSUB    _PT_TEXT, 1
                XOR     R8, R8
                RSUB    _PT_STATIC, 1
                MOVE    1, R8
                RSUB    _PT_STATIC, 1
                MOVE    PT_KROW, R0
                MOVE    @R0, R8
                RBRA    _PT_LOOP, Z
                RSUB    _PT_KSTATIC, 1

_PT_LOOP        RSUB    _PT_POLL, 1             ; until Run/Stop or Help
                RSUB    HANDLE_IO, 1
                RSUB    KEYB$SCAN, 1
                RSUB    KEYB$GETKEY, 1
                CMP     M2M$KEY_RUNSTOP, R8
                RBRA    _PT_RU_3, Z
                CMP     M2M$KEY_HELP, R8
                RBRA    _PT_LOOP, !Z            ; any other key: ignored

                ; the CSR as before, then the test off when the framework has
                ; released every key for the core (_PT_SETTLE)
_PT_RU_3        MOVE    M2M$CSR, R0
                AND     PT_CSR_UNALL, @R0
                MOVE    PT_CSRSAVE, R1
                OR      @R1, @R0
                RSUB    PT_CORE_IO, 1
                RSUB    _PT_SETTLE, 1
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    PT_DEVICE, @R0
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    0, @R0
                MOVE    PT_REGS, R0             ; PT_R_CTL
                MOVE    0, @R0
                MOVE    PT_DEVSEL, R8
                RSUB    RESTORE_DEVSEL, 1

                RSUB    SCR$OSM_OFF, 1          ; the menu again (as whs.asm)
                RSUB    OPTM_SHOW, 1
                RSUB    SCR$OSM_O_ON, 1

                SYSCALL(leave, 1)
                RET

; ----------------------------------------------------------------------------
; PT_CORE_IO: the CSR to register 7 of the device; all registers are kept
; ----------------------------------------------------------------------------

PT_CORE_IO      INCRB
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    @R0, R1                 ; R1: the device now
                MOVE    M2M$RAMROM_4KWIN, R2
                MOVE    @R2, R3                 ; R3: the window now
                MOVE    PT_DEVICE, @R0
                MOVE    0, @R2
                MOVE    M2M$CSR, R4
                MOVE    PT_REGS, R5
                ADD     PT_R_CSR, R5
                MOVE    @R4, @R5
                MOVE    R1, @R0
                MOVE    R3, @R2
                DECRB
                RET

; ----------------------------------------------------------------------------
; _PT_SETTLE: waits until IO$CYC_MID (65536 cycles of the QNICE clock, 1.3 ms
; at 50 MHz) changed three times: 2.6 ms or more, while the framework's key
; scan (1 kHz) releases every key for the core. At most 65535 turns, so that
; a cycle counter that does not run cannot hang it. All registers are kept.
; ----------------------------------------------------------------------------

_PT_SETTLE      INCRB
                MOVE    IO$CYC_MID, R0
                MOVE    @R0, R1                 ; R1: the value seen last
                MOVE    3, R2                   ; R2: changes to wait for
                MOVE    0xFFFF, R3              ; R3: turns left
_PT_SE_1        CMP     @R0, R1
                RBRA    _PT_SE_2, Z
                MOVE    @R0, R1
                SUB     1, R2
                RBRA    _PT_SE_3, Z
_PT_SE_2        SUB     1, R3
                RBRA    _PT_SE_1, !Z
_PT_SE_3        DECRB
                RET

; ----------------------------------------------------------------------------
; _PT_NAMES: the names of the buttons from the lists of the menu (PT_LISTS):
; the selected entry (none selected: the first) of each list, to PT_NAMES
; ----------------------------------------------------------------------------

_PT_NAMES       SYSCALL(enter, 1)
                MOVE    PT_LISTS, R0            ; R0: first, count of button k
                MOVE    PT_NAMES, R1            ; R1: the name of button k
                MOVE    5, R2
_PT_NA_1        MOVE    0, @R1                  ; no list: no name
                MOVE    @R0++, R8               ; the list
                MOVE    @R0++, R9
                RBRA    _PT_NA_5, Z
                RSUB    _PT_SELECTED, 1         ; R8: the selected entry
                MOVE    R1, R9
                RSUB    _PT_LABEL, 1
_PT_NA_5        ADD     PT_NAME_SIZE, R1
                SUB     1, R2
                RBRA    _PT_NA_1, !Z
                SYSCALL(leave, 1)
                RET

; _PT_SELECTED: R8 = the selected line of the list of R9 lines from line R8
; on (none selected: the first); R9 changes
_PT_SELECTED    INCRB
                MOVE    R8, R0                  ; R0: a line of the list
                MOVE    R9, R1                  ; R1: lines left
                MOVE    R8, R2                  ; R2: the first
_PT_SL_1        MOVE    R0, R8
                RSUB    M2M$GET_SETTING, 1
                CMP     1, R9
                RBRA    _PT_SL_2, Z
                ADD     1, R0
                SUB     1, R1
                RBRA    _PT_SL_1, !Z
                MOVE    R2, R0                  ; none selected
_PT_SL_2        MOVE    R0, R8
                DECRB
                RET

; _PT_LABEL: the text of menu line R8 (without the space at its start, at most
; PT_NAME_SIZE - 1 characters) to R9, from the live copy of OPTM_ITEMS (the
; record of the menu library, as OPTM_SHOW finds it)
_PT_LABEL       INCRB
                MOVE    R9, R3                  ; R3: the name
                MOVE    OPTM_DATA, R0           ; the record of the menu
                MOVE    @R0, R0
                ADD     OPTM_IR_ITEMS, R0
                MOVE    @R0, R0                 ; R0: the lines, "\n" after each
                MOVE    R8, R1                  ; R1: lines to skip
                RBRA    _PT_LB_3, Z
_PT_LB_1        MOVE    @R0++, R2
                RBRA    _PT_LB_7, Z             ; the end of the menu: no name
                CMP     0x005C, R2              ; the backslash of "\n"
                RBRA    _PT_LB_1, !Z
                ADD     1, R0                   ; and the n
                SUB     1, R1
                RBRA    _PT_LB_1, !Z
_PT_LB_3        CMP     0x0020, @R0             ; the space at the start
                RBRA    _PT_LB_4, !Z
                ADD     1, R0
_PT_LB_4        MOVE    PT_NAME_SIZE, R4
                SUB     1, R4                   ; R4: characters left
_PT_LB_5        MOVE    @R0++, R2
                RBRA    _PT_LB_7, Z
                CMP     0x005C, R2
                RBRA    _PT_LB_7, Z
                MOVE    R2, @R3++
                SUB     1, R4
                RBRA    _PT_LB_5, !Z
_PT_LB_7        MOVE    0, @R3
                DECRB
                RET

; _PT_KBTNS: R8 = the buttons with a key list (bit k: the count of pair k of
; PT_KEYLISTS is not 0); 0: the core has no keys
_PT_KBTNS       INCRB
                MOVE    PT_KEYLISTS, R0
                XOR     R8, R8
                MOVE    1, R1                   ; R1: the bit of button k
_PT_KB_1        ADD     1, R0                   ; the count of its list
                MOVE    @R0++, R2
                RBRA    _PT_KB_2, Z
                OR      R1, R8
_PT_KB_2        AND     0xFFFD, SR              ; shift in a 0
                SHL     1, R1
                CMP     0x0020, R1
                RBRA    _PT_KB_1, !Z
                DECRB
                RET

; ----------------------------------------------------------------------------
; _PT_STATIC: what does not change in the block of port R8 (0 or 1)
; ----------------------------------------------------------------------------

_PT_STATIC      SYSCALL(enter, 1)
                MOVE    R8, R0                  ; R0: the port
                MOVE    PT_ROW_P1, R7           ; R7: the first row of the block
                MOVE    PT_S_PORT1, R8
                CMP     0, R0
                RBRA    _PT_ST_1, Z
                MOVE    PT_ROW_P2, R7
                MOVE    PT_S_PORT2, R8
_PT_ST_1        MOVE    PT_TYPES, R1
                ADD     R0, R1
                MOVE    @R1, R1                 ; R1: the stick type
                MOVE    2, R9
                MOVE    R7, R10
                RSUB    _PT_TEXT, 1             ; PORT n
                MOVE    PT_T_NAMES, R8
                ADD     R1, R8
                MOVE    @R8, R8
                MOVE    PT_X_TYPE, R9
                RSUB    _PT_TEXT, 1             ; the stick type
                RSUB    _PT_DPAD, 1

                MOVE    PT_T_BTNS, R2           ; the buttons of the type:
                ADD     R1, R2                  ; the box and the name
                MOVE    @R2, R2                 ; R2: bit k = button k
                MOVE    1, R5                   ; R5: the bit of button k
                MOVE    PT_BOXES, R6            ; R6: its box
                MOVE    PT_NAMES, R3            ; R3: its name
                MOVE    R7, R10
_PT_ST_2        ADD     1, R10
                MOVE    R2, R4
                AND     R5, R4
                RBRA    _PT_ST_3, Z
                MOVE    @R6, R8
                MOVE    PT_X_BOX, R9
                RSUB    _PT_TEXT, 1
                MOVE    R3, R8
                MOVE    PT_X_NAME, R9
                RSUB    _PT_TEXT, 1
_PT_ST_3        ADD     1, R6
                ADD     PT_NAME_SIZE, R3
                AND     0xFFFD, SR              ; shift in a 0
                SHL     1, R5
                CMP     0x0020, R5
                RBRA    _PT_ST_2, !Z

                MOVE    PT_S_PIN9, R8           ; the pins
                MOVE    2, R9
                MOVE    R7, R10
                ADD     6, R10
                RSUB    _PT_TEXT, 1
                MOVE    PT_S_PIN5, R8
                ADD     1, R10
                RSUB    _PT_TEXT, 1
                SYSCALL(leave, 1)
                RET

; ----------------------------------------------------------------------------
; _PT_KSTATIC: what does not change in the KEYS block from row R8 on: "KEYS",
; the d-pad, and for each button of the machine with a key list (PT_KEYLISTS)
; the box with the selected key and the name of the button (PT_KEYBTNS)
; ----------------------------------------------------------------------------

_PT_KSTATIC     SYSCALL(enter, 1)
                SUB     PT_NAME_SIZE, SP        ; R6: the name of a key
                MOVE    SP, R6
                MOVE    R8, R10                 ; R10: the row
                MOVE    PT_S_KEYS, R8
                MOVE    2, R9
                RSUB    _PT_TEXT, 1
                RSUB    _PT_DPAD, 1
                MOVE    PT_KEYLISTS, R0         ; R0: first, count of key k
                MOVE    PT_KEYBTNS, R1          ; R1: the name of button k
                MOVE    5, R2
_PT_KS_1        ADD     1, R10
                MOVE    @R0++, R8               ; the list
                MOVE    @R0++, R9
                RBRA    _PT_KS_2, Z             ; none: no box
                RSUB    _PT_SELECTED, 1         ; R8: the selected entry
                MOVE    R6, R9
                RSUB    _PT_LABEL, 1
                MOVE    R6, R3                  ; at most PT_W_KEY characters
                ADD     PT_W_KEY, R3
                MOVE    0, @R3
                MOVE    PT_S_KBOX, R8           ; the box, then the key in it
                MOVE    PT_X_BOX, R9
                RSUB    _PT_TEXT, 1
                MOVE    R6, R8
                ADD     1, R9
                RSUB    _PT_TEXT, 1
                MOVE    @R1, R8                 ; the button of the machine
                MOVE    PT_X_NAME, R9
                RSUB    _PT_TEXT, 1
_PT_KS_2        ADD     1, R1
                SUB     1, R2
                RBRA    _PT_KS_1, !Z
                ADD     PT_NAME_SIZE, SP
                SYSCALL(leave, 1)
                RET

; _PT_DPAD: U, L, R and D of a d-pad in the three rows under row R10; keeps
; R8 - R10
_PT_DPAD        INCRB
                MOVE    R8, R0
                MOVE    R9, R1
                MOVE    R10, R2
                MOVE    PT_S_U, R8
                MOVE    5, R9
                ADD     1, R10
                RSUB    _PT_TEXT, 1
                MOVE    PT_S_L, R8
                MOVE    3, R9
                ADD     1, R10
                RSUB    _PT_TEXT, 1
                MOVE    PT_S_R, R8
                MOVE    7, R9
                RSUB    _PT_TEXT, 1
                MOVE    PT_S_D, R8
                MOVE    5, R9
                ADD     1, R10
                RSUB    _PT_TEXT, 1
                MOVE    R0, R8
                MOVE    R1, R9
                MOVE    R2, R10
                DECRB
                RET

; _PT_TEXT: string R8 at column R9, row R10 of the main OSM; keeps R8-R10
_PT_TEXT        INCRB
                MOVE    R9, R0
                MOVE    R10, R1
                MOVE    SCR$OSM_M_X, R2
                ADD     @R2, R9
                MOVE    SCR$OSM_M_Y, R2
                ADD     @R2, R10
                RSUB    SCR$PRINTSTRXY, 1
                MOVE    R0, R9
                MOVE    R1, R10
                DECRB
                RET

; ----------------------------------------------------------------------------
; _PT_POLL: the words of both ports and the keys from the register; a port
; whose words changed is drawn again, and the keys when they changed and the
; KEYS block is shown
; ----------------------------------------------------------------------------

_PT_POLL        SYSCALL(enter, 1)
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    PT_DEVICE, @R0
                MOVE    M2M$RAMROM_4KWIN, R6
                MOVE    0, @R6
                MOVE    PT_REGS, R1             ; R1: the words of port 1
                ADD     PT_R_STAT1, R1
                MOVE    PT_LAST, R2             ; R2: as drawn
                XOR     R3, R3                  ; R3: the port
_PT_PO_1        XOR     R4, R4                  ; R4: changed
                MOVE    @R1++, R5               ; the state word
                CMP     R5, @R2
                RBRA    _PT_PO_2, Z
                MOVE    R5, @R2
                MOVE    1, R4
_PT_PO_2        ADD     1, R2
                MOVE    @R1++, R5               ; the counts
                CMP     R5, @R2
                RBRA    _PT_PO_3, Z
                MOVE    R5, @R2
                MOVE    1, R4
_PT_PO_3        ADD     1, R2
                ADD     1, R1                   ; (the type: read at the start)
                CMP     0, R4
                RBRA    _PT_PO_4, Z
                MOVE    R3, R8
                RSUB    _PT_DRAW, 1
                MOVE    PT_DEVICE, @R0          ; the register again
                MOVE    0, @R6
_PT_PO_4        ADD     1, R3
                CMP     2, R3
                RBRA    _PT_PO_1, !Z

                MOVE    PT_KROW, R8             ; the keys (R2: PT_LAST + 4)
                MOVE    @R8, R8                 ; R8: the row of the KEYS block
                RBRA    _PT_PO_5, Z
                MOVE    PT_REGS, R1
                ADD     PT_R_KEYS, R1
                MOVE    @R1, R5
                CMP     R5, @R2
                RBRA    _PT_PO_5, Z
                MOVE    R5, @R2
                RSUB    _PT_KDRAW, 1
                MOVE    PT_DEVICE, @R0          ; the register again
                MOVE    0, @R6
_PT_PO_5        SYSCALL(leave, 1)
                RET

; ----------------------------------------------------------------------------
; _PT_DRAW: what changes in the block of port R8 (0 or 1), from PT_LAST:
; the d-pad and the boxes in reverse when pressed, "ignored" or the name of
; B2 and B3, the counts and the classes of the pins. Leaves the VRAM selected.
; ----------------------------------------------------------------------------

_PT_DRAW        SYSCALL(enter, 1)
                MOVE    R8, R0                  ; R0: the port
                MOVE    PT_LAST, R4
                ADD     R0, R4
                ADD     R0, R4
                MOVE    @R4++, R1               ; R1: the state word
                MOVE    @R4, R2                 ; R2: the counts
                MOVE    PT_TYPES, R4
                ADD     R0, R4
                MOVE    PT_T_BTNS, R3
                ADD     @R4, R3
                MOVE    @R3, R3                 ; R3: the buttons of the type

                MOVE    PT_ROW_P1, R8           ; R4: the block in the VRAM,
                CMP     0, R0                   ; R5: the width of the screen
                RBRA    _PT_DR_1, Z
                MOVE    PT_ROW_P2, R8
_PT_DR_1        RSUB    _PT_ROWADDR, 1
                MOVE    R8, R4
                MOVE    R9, R5

                ; the attributes: the d-pad and the boxes
                MOVE    M2M$RAMROM_DEV, R6
                MOVE    M2M$VRAM_ATTR, @R6
                MOVE    M2M$RAMROM_4KWIN, R6
                MOVE    0, @R6
                MOVE    R1, R8
                MOVE    R3, R9
                MOVE    R4, R10
                ADD     PT_VRAM_A, R10
                MOVE    R5, R11
                RSUB    _PT_ATTRS, 1

                ; the characters
                MOVE    M2M$RAMROM_DEV, R6
                MOVE    M2M$VRAM_DATA, @R6
                MOVE    R4, R6
                ADD     PT_VRAM_C, R6
                ADD     R5, R6
                ADD     R5, R6                  ; R6: row 2 (B2)
                MOVE    R3, R8
                AND     0x0002, R8
                RBRA    _PT_DR_5, Z
                MOVE    PT_NAMES, R8
                ADD     PT_NAME_SIZE, R8
                MOVE    R1, R9
                AND     0x2000, R9              ; pin 9 ignored
                RBRA    _PT_DR_4, Z
                MOVE    PT_S_IGNORED, R8
_PT_DR_4        MOVE    R6, R9
                ADD     PT_X_NAME, R9
                MOVE    PT_W_NAME, R10
                RSUB    _PT_PUT, 1
_PT_DR_5        ADD     R5, R6                  ; row 3 (B3)
                MOVE    R3, R8
                AND     0x0004, R8
                RBRA    _PT_DR_7, Z
                MOVE    PT_NAMES, R8
                ADD     PT_NAME_SIZE, R8
                ADD     PT_NAME_SIZE, R8
                MOVE    R1, R9
                AND     0x4000, R9              ; pin 5 ignored
                RBRA    _PT_DR_6, Z
                MOVE    PT_S_IGNORED, R8
_PT_DR_6        MOVE    R6, R9
                ADD     PT_X_NAME, R9
                MOVE    PT_W_NAME, R10
                RSUB    _PT_PUT, 1
_PT_DR_7        ADD     R5, R6                  ; row 6: pin 9
                ADD     R5, R6
                ADD     R5, R6
                MOVE    R2, R8
                AND     0x00FF, R8
                MOVE    R6, R9
                ADD     PT_X_VALUE, R9
                RSUB    _PT_NUM3, 1
                MOVE    R1, R8
                AND     0xFFFB, SR
                SHR     9, R8
                AND     0x0003, R8
                MOVE    R6, R9
                ADD     PT_X_CLASS, R9
                RSUB    _PT_CLASS, 1
                ADD     R5, R6                  ; row 7: pin 5
                MOVE    R2, R8
                AND     0xFFFB, SR
                SHR     8, R8
                MOVE    R6, R9
                ADD     PT_X_VALUE, R9
                RSUB    _PT_NUM3, 1
                MOVE    R1, R8
                AND     0xFFFB, SR
                SHR     11, R8
                AND     0x0003, R8
                MOVE    R6, R9
                ADD     PT_X_CLASS, R9
                RSUB    _PT_CLASS, 1
                SYSCALL(leave, 1)
                RET

; ----------------------------------------------------------------------------
; _PT_KDRAW: what changes in the KEYS block from row R8 on, from PT_LAST + 4
; (register 8): the d-pad and the boxes in reverse while their keys are
; pressed. Leaves the VRAM selected.
; ----------------------------------------------------------------------------

_PT_KDRAW       SYSCALL(enter, 1)
                RSUB    _PT_ROWADDR, 1          ; R8: the row in the VRAM
                MOVE    R8, R10
                ADD     PT_VRAM_A, R10
                MOVE    R9, R11
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    M2M$VRAM_ATTR, @R0
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    0, @R0
                RSUB    _PT_KBTNS, 1            ; the buttons with a box
                MOVE    R8, R9
                MOVE    PT_LAST, R8             ; the keys
                ADD     4, R8
                MOVE    @R8, R8
                RSUB    _PT_ATTRS, 1
                SYSCALL(leave, 1)
                RET

; _PT_ROWADDR: R8 = the place in the VRAM of column 0 of row R8 of the main
; OSM, R9 = the width of the screen; R10 and R11 change
_PT_ROWADDR     INCRB
                MOVE    SCR$OSM_M_Y, R0
                ADD     @R0, R8
                MOVE    SCR$SYS_DX, R0
                MOVE    @R0, R9
                MOVE    R9, R1                  ; R1: the width
                SYSCALL(mulu, 1)
                MOVE    SCR$OSM_M_X, R8
                MOVE    @R8, R8
                ADD     R10, R8
                MOVE    R1, R9
                DECRB
                RET

; _PT_ATTRS: the d-pad and the boxes of a block, in reverse while pressed:
; R8 the state (bits 8:0 as the virtual pad), R9 the buttons with a box (bit
; k: button k, its box in row k + 1), R10 column 0 of the first row of the
; block in the plane of the attributes (selected), R11 the width of the screen
_PT_ATTRS       SYSCALL(enter, 1)
                MOVE    R8, R1                  ; R1: the state
                MOVE    R9, R3                  ; R3: the buttons
                MOVE    R10, R4                 ; R4: row 0 of the block
                MOVE    R11, R5                 ; R5: the width of the screen
                MOVE    R4, R6
                MOVE    3, R10
                ADD     R5, R6                  ; row 1: up
                MOVE    R6, R8
                ADD     4, R8
                MOVE    R1, R9
                AND     0x0001, R9
                RSUB    _PT_ATTR, 1
                ADD     R5, R6                  ; row 2: left and right
                MOVE    R6, R8
                ADD     2, R8
                MOVE    R1, R9
                AND     0x0004, R9
                RSUB    _PT_ATTR, 1
                MOVE    R6, R8
                ADD     6, R8
                MOVE    R1, R9
                AND     0x0008, R9
                RSUB    _PT_ATTR, 1
                ADD     R5, R6                  ; row 3: down
                MOVE    R6, R8
                ADD     4, R8
                MOVE    R1, R9
                AND     0x0002, R9
                RSUB    _PT_ATTR, 1

                MOVE    R4, R6                  ; the boxes, rows 1 to 5
                MOVE    0x0010, R7              ; R7: the state bit of button k
                MOVE    PT_W_BOX, R10
_PT_AS_2        ADD     R5, R6
                MOVE    R7, R8                  ; a button with a box?
                AND     0xFFFB, SR              ; shift in a 0
                SHR     4, R8
                AND     R3, R8
                RBRA    _PT_AS_3, Z
                MOVE    R6, R8
                ADD     PT_X_BOX, R8
                MOVE    R1, R9
                AND     R7, R9
                RSUB    _PT_ATTR, 1
_PT_AS_3        AND     0xFFFD, SR              ; shift in a 0
                SHL     1, R7
                CMP     0x0200, R7
                RBRA    _PT_AS_2, !Z
                SYSCALL(leave, 1)
                RET

; _PT_ATTR: R10 attributes from R8 on: reversed if R9 is not 0
_PT_ATTR        INCRB
                MOVE    M2M$SA_COL_STD, R0
                CMP     0, R9
                RBRA    _PT_AT_1, Z
                MOVE    M2M$SA_COL_STD_INV, R0
_PT_AT_1        MOVE    R8, R1
                MOVE    R10, R2
_PT_AT_2        MOVE    R0, @R1++
                SUB     1, R2
                RBRA    _PT_AT_2, !Z
                DECRB
                RET

; _PT_PUT: string R8 to R9 on, filled up with spaces to R10 characters
_PT_PUT         INCRB
                MOVE    R8, R0
                MOVE    R9, R1
                MOVE    R10, R2
_PT_PU_1        MOVE    @R0++, R3
                RBRA    _PT_PU_2, Z
                MOVE    R3, @R1++
                SUB     1, R2
                RBRA    _PT_PU_1, !Z
                RBRA    _PT_PU_3, 1
_PT_PU_2        MOVE    0x0020, @R1++
                SUB     1, R2
                RBRA    _PT_PU_2, !Z
_PT_PU_3        DECRB
                RET

; _PT_NUM3: R8 (0 - 255) in three characters to R9 on, spaces before it
_PT_NUM3        INCRB
                MOVE    R8, R0
                XOR     R1, R1                  ; R1: hundreds
_PT_NU_1        CMP     100, R0
                RBRA    _PT_NU_2, N
                SUB     100, R0
                ADD     1, R1
                RBRA    _PT_NU_1, 1
_PT_NU_2        XOR     R2, R2                  ; R2: tens
_PT_NU_3        CMP     10, R0
                RBRA    _PT_NU_4, N
                SUB     10, R0
                ADD     1, R2
                RBRA    _PT_NU_3, 1
_PT_NU_4        MOVE    R9, R3
                CMP     0, R1
                RBRA    _PT_NU_5, Z
                ADD     0x0030, R1
                MOVE    R1, @R3++
                ADD     0x0030, R2
                MOVE    R2, @R3++
                RBRA    _PT_NU_7, 1
_PT_NU_5        MOVE    0x0020, @R3++
                CMP     0, R2
                RBRA    _PT_NU_6, Z
                ADD     0x0030, R2
                MOVE    R2, @R3++
                RBRA    _PT_NU_7, 1
_PT_NU_6        MOVE    0x0020, @R3++
_PT_NU_7        ADD     0x0030, R0
                MOVE    R0, @R3
                DECRB
                RET

; _PT_CLASS: the class R8 of a pin (1 pulled up, 2 open, else none) to R9 on
_PT_CLASS       INCRB
                MOVE    R8, R0
                MOVE    PT_S_NONE, R8
                CMP     1, R0
                RBRA    _PT_CL_1, !Z
                MOVE    PT_S_PULLED, R8
_PT_CL_1        CMP     2, R0
                RBRA    _PT_CL_2, !Z
                MOVE    PT_S_OPEN, R8
_PT_CL_2        MOVE    PT_W_CLASS, R10
                RSUB    _PT_PUT, 1
                MOVE    R0, R8
                DECRB
                RET

; ----------------------------------------------------------------------------
; Strings and tables
; ----------------------------------------------------------------------------

PT_S_TITLE      .ASCII_W "Stick test"
PT_S_FOOT       .ASCII_W "Run/Stop: back to the menu"
PT_S_PORT1      .ASCII_W "PORT 1"
PT_S_PORT2      .ASCII_W "PORT 2"
PT_S_KEYS       .ASCII_W "KEYS"
PT_S_U          .ASCII_W "U"
PT_S_L          .ASCII_W "L"
PT_S_R          .ASCII_W "R"
PT_S_D          .ASCII_W "D"
PT_S_PIN9       .ASCII_W "pin 9"
PT_S_PIN5       .ASCII_W "pin 5"
PT_S_IGNORED    .ASCII_W "ignored"
PT_S_PULLED     .ASCII_W "pulled up"
PT_S_OPEN       .ASCII_W "open"
PT_S_NONE       .ASCII_W "-"
PT_S_FIRE       .ASCII_W "[Fire  ]"
PT_S_B2         .ASCII_W "[B2    ]"
PT_S_B3         .ASCII_W "[B3    ]"
PT_S_SELECT     .ASCII_W "[Select]"
PT_S_START      .ASCII_W "[Start ]"
PT_S_KBOX       .ASCII_W "[      ]"
PT_BOXES        .DW     PT_S_FIRE, PT_S_B2, PT_S_B3, PT_S_SELECT, PT_S_START

; the stick types (STICK_* of pad_pkg.vhd): the name, the buttons (bit k:
; Fire, B2, B3, Select, Start); types 6 and 7 are 1 button
PT_S_T0         .ASCII_W "1 button"
PT_S_T1         .ASCII_W "2 buttons C64 style"
PT_S_T2         .ASCII_W "3 buttons C64 style"
PT_S_T3         .ASCII_W "5 buttons C64 style"
PT_S_T4         .ASCII_W "2 buttons Amiga style"
PT_S_T5         .ASCII_W "3 buttons Amiga style"
PT_T_NAMES      .DW     PT_S_T0, PT_S_T1, PT_S_T2, PT_S_T3, PT_S_T4, PT_S_T5, PT_S_T0, PT_S_T0
PT_T_BTNS       .DW     0x0001, 0x0003, 0x0007, 0x001F, 0x0003, 0x0007, 0x0001, 0x0001
