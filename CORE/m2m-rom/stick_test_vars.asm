; ****************************************************************************
; padkit: the variables of the stick test screen (stick_test.asm); the core
; includes this file among its variables (RAM)
;
; Paolo Pisati, 2026, GPL v3
; ****************************************************************************

PT_DEVSEL       .BLOCK  2                       ; device and window before the screen
PT_CSRSAVE      .BLOCK  1                       ; the keyboard and joystick bits of the CSR before
PT_TYPES        .BLOCK  2                       ; the stick type of port 1 and 2
PT_LAST         .BLOCK  5                       ; drawn: state 1, counts 1, state 2, counts 2, keys
PT_KROW         .BLOCK  1                       ; the first row of the KEYS block, 0: none
PT_NAMES        .BLOCK  55                      ; Fire, B2, B3, Select, Start: 11 words each
