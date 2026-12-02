; ****************************************************************************
; Atari Lynx for MEGA65 QNICE ROM
;
; Keyboard shortcuts F9 .. F14: the core specific part. The machinery (key
; detection, invisible menu sessions, messages, deferred saving) is in
; M2M/rom/shortcuts.asm.
;
; The Lynx has no keyboard shortcuts yet: every function key does nothing
; (keyboard.vhd does not map them to the Lynx either).
;
; done in 2026 and licensed under GPL v3
; ****************************************************************************

; SC_KEY callback function (see M2M/rom/shortcuts.asm):
;
; Called from the main loop while the OSM is closed, when the user presses
; F9, F11 or F13 with or without Shift.
;
; Input:  R8: function key: 0 = F9, 1 = F10 (Shift+F9), 2 = F11, 3 = F12,
;             4 = F13, 5 = F14
; Output: Carry = 1: the action shall repeat while the key is held down
;         R8..R12 stay unchanged
SC_KEY          AND     0xFFFB, SR              ; Carry = 0: no repeat
                RET
