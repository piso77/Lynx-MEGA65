; ****************************************************************************
; MiSTer2MEGA65 (M2M) QNICE ROM
;
; Testbed for the write path of a virtual drive: the real HANDLE_DRV_WR and
; FLUSH_CACHE (cut out of ../shell.asm by vdwrite_test.py) with the real
; sector write-back (../vdsector.asm), the FAT32 library of the Monitor and
; the SD card of the emulator.
;
; Driven by vdwrite_test.py. The registers of vdrives.vhd are a model in the
; stubs VD_DRV_READ, VD_DRV_WRITE and VD_CAD_WRITE (drive 0): the dirty flag,
; the flushing flag, the flush start flag and the latch of sd_wr_i follow the
; rules of vdrives.vhd; the script says when a write request of the core
; arrives and when the two seconds without writes are over. The buffer of
; the core is TB_CORE.
;
; The mount buffer: M2M$RAMROM_DATA is the RAM at TB_MB, and TB_PAGE swaps
; the windows: the window that is not selected any more goes to a slot of
; 4K words, the new one comes from its slot (or a new slot full of 0x00EE).
; The program must end below the first slot (0x9000, vdwrite_test.py checks
; TB_LASTWORD).
;
; The events of the script (vdwrite_test_gen.asm), one record each:
;   1 bl bh win offs seed   a write of the core arrives (sd_wr_i) and the
;                           Shell serves it with HANDLE_DRV_WR; bl, bh: the
;                           position in bytes, win, offs: the same as window
;                           and offset; the 512 bytes: (seed + 3i) & 0xFF
;   2 bl bh win offs seed   the same request, but it arrives during the next
;                           FLUSH_CACHE: right before it writes dirty = 0
;   3                       the Shell serves the request of event 2
;   4                       two seconds without writes are over
;   5 n                     n calls of FLUSH_CACHE
;   6                       FLUSH_CACHE until the cache is clean
;   7                       the state of the model
;
;   S <dirty> <flushing> <flush_st> <latch> <acks> <pend>   event 7
;   U <calls>                                               event 6
;   E <text>                                                an error
;   FATAL <r8> <r9>                                         FATAL (the end)
;   B <bad selections> <bad registers>                      at the end
;
; done in 2026 and licensed under GPL v3
; ****************************************************************************

#include "../../QNICE/dist_kit/sysdef.asm"
#include "../../QNICE/dist_kit/monitor.def"

TB_MB           .EQU    0xB000                  ; the 4K window of the buffer
TB_NSLOTS       .EQU    5                       ; slots of 4K words, see
                                                ; TB_SLOTADR
TB_MBDEV        .EQU    0x0102                  ; device of the mount buffer
TB_VDDEV        .EQU    0x0106                  ; device of vdrives.vhd
VDRIVES_MAX     .EQU    1

; the fatal errors of the Shell (strings there, numbers here)
ERR_FATAL_FZERO .EQU    0x0E00
ERR_FATAL_SEEK  .EQU    0x0E01
ERR_FATAL_WRITE .EQU    0x0E02
ERR_FATAL_FLUSH .EQU    0x0E03

                .ORG    0x8000

                MOVE    HANDLE_DEV, R8
                MOVE    1, R9
                SYSCALL(f32_mnt_sd, 1)
                MOVE    HANDLE_DEV, R8          ; the image file
                MOVE    FH, R9
                MOVE    TB_PATH, R10
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                CMP     0, R10
                RBRA    _TB_OPEN, Z
                MOVE    STR_EOPEN, R8
                SYSCALL(puts, 1)
                HALT
_TB_OPEN        MOVE    HNDL_VD_FILES, R8
                MOVE    FH, @R8
                MOVE    VDRIVES_BUFS, R8
                MOVE    TB_MBDEV, @R8
                MOVE    TB_CURWIN, R8           ; no window selected
                MOVE    0xFFFF, @R8
                MOVE    TB_SLOTW, R8            ; every slot is free
                MOVE    TB_NSLOTS, R9
_TB_FREE        MOVE    0xFFFF, @R8++
                SUB     1, R9
                RBRA    _TB_FREE, !Z
                RSUB    VDS_INIT, 1
                XOR     R8, R8                  ; mount: the size of the file
                MOVE    FH, R9
                ADD     FAT32$FDH_SIZE_LO, R9
                MOVE    @R9++, R10
                MOVE    @R9, R11
                MOVE    R10, R9
                MOVE    R11, R10
                RSUB    VDS_MOUNT, 1

                MOVE    TB_SCRIPT, R0           ; R0: the next event
_TB_EVENT       MOVE    @R0++, R1               ; R1: its code
                RBRA    _TB_END, Z
                CMP     1, R1
                RBRA    _TB_E1, Z
                CMP     2, R1
                RBRA    _TB_E2, Z
                CMP     3, R1
                RBRA    _TB_E3, Z
                CMP     4, R1
                RBRA    _TB_E4, Z
                CMP     5, R1
                RBRA    _TB_E5, Z
                CMP     6, R1
                RBRA    _TB_E6, Z
                CMP     7, R1
                RBRA    _TB_E7, Z
                MOVE    STR_EEVENT, R8
                SYSCALL(puts, 1)
                HALT

_TB_E1          RSUB    TB_REQUEST, 1           ; R0: after the record
                RSUB    TB_ARRIVE, 1
                XOR     R8, R8
                RSUB    HANDLE_DRV_WR, 1
                RBRA    _TB_EVENT, 1

_TB_E2          RSUB    TB_REQUEST, 1
                MOVE    TB_PEND, R8
                MOVE    1, @R8
                RBRA    _TB_EVENT, 1

_TB_E3          MOVE    TB_PEND, R8
                CMP     2, @R8
                RBRA    _TB_E3_OK, Z
                MOVE    STR_EPEND, R8
                SYSCALL(puts, 1)
_TB_E3_OK       MOVE    TB_PEND, R8
                MOVE    0, @R8
                XOR     R8, R8
                RSUB    HANDLE_DRV_WR, 1
                RBRA    _TB_EVENT, 1

_TB_E4          MOVE    TB_REGS, R8             ; the counter ran out: only
                CMP     0, @R8                  ; while dirty and nothing is
                RBRA    _TB_EVENT, Z            ; latched (TB_REGS: dirty)
                MOVE    TB_LATCH, R8
                CMP     0, @R8
                RBRA    _TB_EVENT, !Z
                MOVE    TB_REGS, R8
                ADD     2, R8                   ; flush_st
                MOVE    1, @R8
                RBRA    _TB_EVENT, 1

_TB_E5          MOVE    @R0++, R1               ; R1: calls to go
                RBRA    _TB_EVENT, Z
_TB_E5_LOOP     XOR     R8, R8
                RSUB    FLUSH_CACHE, 1
                SUB     1, R1
                RBRA    _TB_E5_LOOP, !Z
                RBRA    _TB_EVENT, 1

_TB_E6          XOR     R1, R1                  ; R1: calls
_TB_E6_LOOP     MOVE    TB_REGS, R8
                CMP     0, @R8                  ; clean?
                RBRA    _TB_E6_DONE, Z
                CMP     0x1000, R1              ; 4096 calls: it never ends
                RBRA    _TB_E6_DONE, Z
                XOR     R8, R8
                RSUB    FLUSH_CACHE, 1
                ADD     1, R1
                RBRA    _TB_E6_LOOP, 1
_TB_E6_DONE     MOVE    STR_U, R8
                SYSCALL(puts, 1)
                MOVE    R1, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                RBRA    _TB_EVENT, 1

_TB_E7          MOVE    STR_S, R8
                SYSCALL(puts, 1)
                MOVE    TB_REGS, R1
                MOVE    @R1++, R8               ; dirty
                RSUB    PHEX_SP, 1
                MOVE    @R1++, R8               ; flushing
                RSUB    PHEX_SP, 1
                MOVE    @R1++, R8               ; flush_st
                RSUB    PHEX_SP, 1
                MOVE    TB_LATCH, R1
                MOVE    @R1, R8
                RSUB    PHEX_SP, 1
                MOVE    TB_ACKS, R1
                MOVE    @R1, R8
                RSUB    PHEX_SP, 1
                MOVE    TB_PEND, R1
                MOVE    @R1, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                RBRA    _TB_EVENT, 1

_TB_END         MOVE    STR_B, R8
                SYSCALL(puts, 1)
                MOVE    TB_BADSEL, R8
                MOVE    @R8, R8
                RSUB    PHEX_SP, 1
                MOVE    TB_BADREG, R8
                MOVE    @R8, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                MOVE    STR_END, R8
                SYSCALL(puts, 1)
                HALT

; TB_REQUEST: the request of the record at R0 (bl bh win offs seed): the
; registers of the drive and the 512 bytes in the buffer of the core;
; R0 points behind the record afterwards
TB_REQUEST      MOVE    TB_RBL, R8
                MOVE    @R0++, @R8
                MOVE    TB_RBH, R8
                MOVE    @R0++, @R8
                MOVE    TB_RWIN, R8
                MOVE    @R0++, @R8
                MOVE    TB_ROFFS, R8
                MOVE    @R0++, @R8
                MOVE    @R0++, R9               ; R9: seed
                MOVE    TB_CORE, R8
                MOVE    512, R10
_TBR_FILL       MOVE    R9, R11
                AND     0x00FF, R11
                MOVE    R11, @R8++
                ADD     3, R9
                SUB     1, R10
                RBRA    _TBR_FILL, !Z
                RET

; TB_ARRIVE: sd_wr_i of drive 0 goes high: the latch, then the rules
TB_ARRIVE       INCRB
                MOVE    TB_LATCH, R0
                MOVE    1, @R0
                DECRB
                RBRA    TB_SETTLE, 1

; TB_SETTLE: dirty and a latched write: the write restarts the delay and
; stops the flushing (vdrives.vhd, every clock cycle)
TB_SETTLE       INCRB
                MOVE    TB_REGS, R0
                CMP     0, @R0                  ; dirty?
                RBRA    _TBS_RET, Z
                MOVE    TB_LATCH, R1
                CMP     0, @R1                  ; latched?
                RBRA    _TBS_RET, Z
                MOVE    0, @R1
                ADD     1, R0
                MOVE    0, @R0++                ; flushing
                MOVE    0, @R0                  ; flush_st
_TBS_RET        DECRB
                RET

; ----------------------------------------------------------------------------
; The stubs of the routines of vdrives.asm: the model of vdrives.vhd
; ----------------------------------------------------------------------------

; VD_DRV_READ: R8 drive, R9 register; R8: the value. The vdrives device and
; the window of the drive are selected afterwards, as by the real routine.
VD_DRV_READ     INCRB
                MOVE    TB_RAMROM_DEV, R0
                MOVE    TB_VDDEV, @R0
                CMP     0, R8
                RBRA    _VDR_BAD, !Z
                XOR     R8, R8
                CMP     VD_BYTES_L, R9
                RBRA    _VDR_BL, Z
                CMP     VD_BYTES_H, R9
                RBRA    _VDR_BH, Z
                CMP     VD_SIZEB, R9
                RBRA    _VDR_SIZEB, Z
                CMP     VD_4K_WIN, R9
                RBRA    _VDR_WIN, Z
                CMP     VD_4K_OFFS, R9
                RBRA    _VDR_OFFS, Z
                CMP     VD_B_DIN, R9
                RBRA    _VDR_DIN, Z
                CMP     VD_CACHE_DIRTY, R9
                RBRA    _VDR_DIRTY, Z
                CMP     VD_CACHE_FLUSHING, R9
                RBRA    _VDR_FLSH, Z
                CMP     VD_CACHE_FLUSH_ST, R9
                RBRA    _VDR_ST, Z
_VDR_BAD        MOVE    TB_BADREG, R0
                ADD     1, @R0
                XOR     R8, R8
                RBRA    _VDR_RET, 1
_VDR_BL         MOVE    TB_RBL, R0
                RBRA    _VDR_VAL, 1
_VDR_BH         MOVE    TB_RBH, R0
                RBRA    _VDR_VAL, 1
_VDR_SIZEB      MOVE    512, R8
                RBRA    _VDR_RET, 1
_VDR_WIN        MOVE    TB_RWIN, R0
                RBRA    _VDR_VAL, 1
_VDR_OFFS       MOVE    TB_ROFFS, R0
                RBRA    _VDR_VAL, 1
_VDR_DIN        MOVE    TB_BADDR, R0
                MOVE    @R0, R0
                ADD     TB_CORE, R0
                RBRA    _VDR_VAL, 1
_VDR_DIRTY      MOVE    TB_REGS, R0
                RBRA    _VDR_VAL, 1
_VDR_FLSH       MOVE    TB_REGS, R0
                ADD     1, R0
                RBRA    _VDR_VAL, 1
_VDR_ST         MOVE    TB_REGS, R0
                ADD     2, R0
_VDR_VAL        MOVE    @R0, R8
_VDR_RET        DECRB
                RET

; VD_DRV_WRITE: R8 drive, R9 register, R10 value; R8 .. R10 unchanged
VD_DRV_WRITE    INCRB
                MOVE    TB_RAMROM_DEV, R0
                MOVE    TB_VDDEV, @R0
                MOVE    TB_REGS, R1             ; R1: dirty, flushing, st
                CMP     0, R8
                RBRA    _VDW_BAD, !Z
                CMP     VD_ACK, R9
                RBRA    _VDW_ACK, Z
                CMP     VD_CACHE_DIRTY, R9
                RBRA    _VDW_DIRTY, Z
                CMP     VD_CACHE_FLUSHING, R9
                RBRA    _VDW_FLSH, Z
_VDW_BAD        MOVE    TB_BADREG, R0
                ADD     1, @R0
                RBRA    _VDW_RET, 1

                ; acknowledge: a latched write makes the cache dirty
_VDW_ACK        CMP     1, R10
                RBRA    _VDW_ACK1, !Z
                MOVE    TB_ACKS, R0
                ADD     1, @R0
_VDW_ACK1       MOVE    TB_LATCH, R0
                CMP     0, @R0
                RBRA    _VDW_RET, Z
                MOVE    0, @R0
                MOVE    1, @R1++                ; dirty
                MOVE    0, @R1++                ; flushing
                MOVE    0, @R1                  ; flush_st
                RBRA    _VDW_RET, 1

                ; dirty: the request of event 2 arrives right before a 0
_VDW_DIRTY      CMP     0, R10
                RBRA    _VDW_D1, !Z
                MOVE    TB_PEND, R0
                CMP     1, @R0
                RBRA    _VDW_D0, !Z
                MOVE    2, @R0
                RSUB    TB_ARRIVE, 1
_VDW_D0         MOVE    0, @R1++                ; clean: no flushing
                MOVE    0, @R1++
                MOVE    0, @R1
                RBRA    _VDW_SETTLE, 1
_VDW_D1         MOVE    R10, @R1
                RBRA    _VDW_SETTLE, 1

_VDW_FLSH       ADD     1, R1
                MOVE    R10, @R1++              ; flushing
                CMP     1, R10
                RBRA    _VDW_SETTLE, !Z
                MOVE    0, @R1                  ; started: flush_st = 0
_VDW_SETTLE     RSUB    TB_SETTLE, 1
_VDW_RET        DECRB
                RET

; VD_CAD_WRITE: R8 register, R9 value (the window of the common registers)
VD_CAD_WRITE    INCRB
                MOVE    TB_RAMROM_DEV, R0
                MOVE    TB_VDDEV, @R0
                CMP     VD_B_ADDR, R8
                RBRA    _VDC_ADDR, Z
                MOVE    TB_BADREG, R0
                ADD     1, @R0
                RBRA    _VDC_RET, 1
_VDC_ADDR       MOVE    TB_BADDR, R0
                MOVE    R9, @R0
_VDC_RET        DECRB
                RET

; TB_PAGE: M2M$RAMROM_4KWIN = R8 (R9 .. R12 unchanged, R8 is changed)
TB_PAGE         INCRB
                MOVE    R8, R0                  ; R0: the new window
                MOVE    TB_RAMROM_DEV, R1
                CMP     TB_MBDEV, @R1
                RBRA    _TBP_DEV, Z
                MOVE    TB_BADSEL, R1
                ADD     1, @R1
_TBP_DEV        MOVE    TB_CURWIN, R1
                CMP     @R1, R0
                RBRA    _TBP_RET, Z             ; selected already
                CMP     0xFFFF, @R1             ; none selected so far?
                RBRA    _TBP_LOAD, Z
                MOVE    @R1, R8                 ; the old window to its slot
                RSUB    TB_SLOTOF, 1
                MOVE    TB_MB, R2
                MOVE    0x1000, R3
_TBP_SAVE       MOVE    @R2++, @R8++
                SUB     1, R3
                RBRA    _TBP_SAVE, !Z
_TBP_LOAD       MOVE    R0, R8                  ; the new one from its slot
                RSUB    TB_SLOTOF, 1
                MOVE    TB_MB, R2
                MOVE    0x1000, R3
_TBP_COPY       MOVE    @R8++, @R2++
                SUB     1, R3
                RBRA    _TBP_COPY, !Z
                MOVE    R0, @R1
_TBP_RET        DECRB
                RET

; TB_SLOTOF: R8 = the slot of the window R8 (a new one: full of 0x00EE)
TB_SLOTOF       INCRB
                MOVE    TB_SLOTW, R0
                MOVE    TB_SLOTADR, R1
                MOVE    TB_NSLOTS, R2
_TBSO_FIND      CMP     @R0, R8
                RBRA    _TBSO_RET, Z
                ADD     1, R0
                ADD     1, R1
                SUB     1, R2
                RBRA    _TBSO_FIND, !Z
                MOVE    TB_SLOTW, R0            ; not found: a free one
                MOVE    TB_SLOTADR, R1
                MOVE    TB_NSLOTS, R2
_TBSO_FREE      CMP     0xFFFF, @R0
                RBRA    _TBSO_NEW, Z
                ADD     1, R0
                ADD     1, R1
                SUB     1, R2
                RBRA    _TBSO_FREE, !Z
                MOVE    STR_ESLOTS, R8
                SYSCALL(puts, 1)
                HALT
_TBSO_NEW       MOVE    R8, @R0
                MOVE    @R1, R2
                MOVE    0x1000, R3
_TBSO_FILL      MOVE    0x00EE, @R2++
                SUB     1, R3
                RBRA    _TBSO_FILL, !Z
_TBSO_RET       MOVE    @R1, R8
                DECRB
                RET

TB_SLOTADR      .DW     0x9000, 0xA000, 0xC000, 0xD000, 0xE000

; FATAL of the Shell: print and stop (no END)
FATAL           MOVE    R9, R1
                MOVE    R8, R0
                MOVE    STR_FATAL, R8
                SYSCALL(puts, 1)
                MOVE    R0, R8
                RSUB    PHEX_SP, 1
                MOVE    R1, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                HALT

PHEX_SP         INCRB
                SYSCALL(puthex, 1)
                MOVE    STR_SP, R8
                SYSCALL(puts, 1)
                DECRB
                RET

; the code under test (cut out of ../shell.asm and ../vdsector.asm)
#include "vdwrite_tb.asm"

; the script and the registers of vdrives.vhd (vdwrite_test.py)
#include "vdwrite_test_gen.asm"

STR_S           .ASCII_W "S "
STR_U           .ASCII_W "U "
STR_B           .ASCII_W "B "
STR_SP          .ASCII_W " "
STR_END         .ASCII_W "END\n"
STR_EOPEN       .ASCII_W "E OPEN\n"
STR_EEVENT      .ASCII_W "E EVENT\n"
STR_EPEND       .ASCII_W "E PEND\n"
STR_ESLOTS      .ASCII_W "E SLOTS\n"
STR_FATAL       .ASCII_W "FATAL "

; variables of the Shell
HNDL_VD_FILES   .BLOCK  1
VDRIVES_BUFS    .BLOCK  1
VDRIVES_FLUSH_H .BLOCK  1
VDRIVES_FLUSH_L .BLOCK  1
VDRIVES_FL_4K   .BLOCK  1
VDRIVES_FL_OFS  .BLOCK  1
VDS_K           .BLOCK  1
VDS_NGRP        .BLOCK  1
VDS_BITMAP      .BLOCK  VDS_WORDS
HANDLE_DEV      .BLOCK  FAT32$DEV_STRUCT_SIZE
FH              .BLOCK  FAT32$FDH_STRUCT_SIZE

; the model and the testbed
TB_REGS         .BLOCK  3                       ; dirty, flushing, flush_st
TB_LATCH        .BLOCK  1
TB_ACKS         .BLOCK  1
TB_PEND         .BLOCK  1                       ; 1: event 2, 2: arrived
TB_RBL          .BLOCK  1
TB_RBH          .BLOCK  1
TB_RWIN         .BLOCK  1
TB_ROFFS        .BLOCK  1
TB_BADDR        .BLOCK  1
TB_BADSEL       .BLOCK  1
TB_BADREG       .BLOCK  1
TB_RAMROM_DEV   .BLOCK  1
TB_CURWIN       .BLOCK  1
TB_SLOTW        .BLOCK  TB_NSLOTS
TB_CORE         .BLOCK  512
TB_LASTWORD     .BLOCK  1
