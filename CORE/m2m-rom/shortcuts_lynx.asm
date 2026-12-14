; ****************************************************************************
; Atari Lynx for MEGA65 QNICE ROM
;
; Keyboard shortcuts F9 .. F14: the core specific part. The machinery (key
; detection, invisible menu sessions, messages, deferred saving) is in
; M2M/rom/shortcuts.asm.
;
; P3: the savestate keys, the common savestate keys of the console cores
; (port-studies/CONSOLE-KEYS.md, approved by Paolo on 2026-12-06): F9 saves
; the state into the slot of the menu (Savestates), F11 selects the next
; slot, F13 loads the state; each shows a one-line message for a second.
; F9, F11 and F13 are neighbours (F9 F11 F13 HELP): the slot key sits
; between save and load, so a slip only changes the slot. The Shift layer
; (F10, F12, F14) does nothing. keyboard.vhd does not map the function keys
; to the Lynx.
;
; done by Paolo Pisati <p.pisati@gmail.com> in 2026 and licensed under GPL v3
; ****************************************************************************

; SC_KEY callback function (see M2M/rom/shortcuts.asm):
;
; Called from the main loop while the OSM is closed, when the user presses
; F9, F11 or F13 with or without Shift.
;
; Input:  R8: function key: 0 = F9, 1 = F10 (Shift+F9), 2 = F11, 3 = F12,
;             4 = F13, 5 = F14
; Output: Carry = 0: no key repeat; R8 .. R12 unchanged
SC_KEY          SYSCALL(enter, 1)
                CMP     0, R8
                RBRA    _SCK_SAVE, Z
                CMP     4, R8
                RBRA    _SCK_LOAD, Z
                CMP     2, R8
                RBRA    _SCK_RET, !Z
                RSUB    LYNX_SS_NEXT, 1         ; F11: the next slot
                RBRA    _SCK_RET, 1

_SCK_SAVE       MOVE    LYNX_SS_SAVE, R0        ; F9: save
                RBRA    _SCK_RUN, 1
_SCK_LOAD       MOVE    LYNX_SS_LOAD, R0        ; F13: load
_SCK_RUN        RSUB    LYNX_SS_SLOT, 1         ; R8: slot
                MOVE    R8, R10                 ; R10: slot for the message
                MOVE    R8, R9
                MOVE    R0, R8
                RSUB    LYNX_SS_RUN, 1          ; R8: result, R9: time
                RSUB    LYNX_SS_TOAST, 1

_SCK_RET        SYSCALL(leave, 1)
                AND     0xFFFB, SR              ; Carry = 0: no repeat
                RET
