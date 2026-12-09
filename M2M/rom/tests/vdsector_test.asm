; ****************************************************************************
; MiSTer2MEGA65 (M2M) QNICE ROM
;
; Testbed for the sector write-back of the virtual drives (../vdsector.asm).
;
; Driven by vdsector_test.py: the SD card of the emulator holds a FAT32 image
; with the image files of the scenarios (vdsector_test_gen.asm). For every
; scenario the real VDS_MOUNT, VDS_MARK and VDS_STEP run on drive 0 with the
; file open through the SD card (device S: the fast path of VDS_SECTOR) or
; through a generic device (device G: byte by byte with f32_fwrite).
;
; The mount buffer: the window registers are RAM and the 4K window is RAM at
; 0xB000. _VDS_WIN of the copy under test calls TB_SELWIN, which (if TB_FILL
; is not zero) fills the window with the bytes of the mount buffer: the
; pattern of the script XOR 0xFF, so that every byte differs from the file.
;
;   F <scenario>                          start of a scenario
;   K <9 + s> <groups> <guard>            after VDS_MOUNT and VDS_MARK
;                                         (guard: the word behind the bitmap)
;   B <word> ...                          the bitmap, 15 words per line
;   C <instructions>                      one filling of the window
;   D <steps hi> <steps lo> <instr hi> <instr lo> <again> <dirty> <badsel>
;     <fills>                             VDS_STEP until it returned 1;
;                                         again: what one more call returns;
;                                         dirty: the dirty flag of the file
;                                         handle; badsel: window selections
;                                         with another device selected;
;                                         fills: fillings of the window
;   X                                     VDS_STEP did not finish
;   FATAL <r8> <r9>                       FATAL was called (the end)
;
; done in 2026 and licensed under GPL v3
; ****************************************************************************

#include "../../QNICE/dist_kit/sysdef.asm"
#include "../../QNICE/dist_kit/monitor.def"

TB_MB           .EQU    0xB000                  ; the 4K window of the buffer
TB_MBDEV        .EQU    0x0102                  ; device of the mount buffer
VDRIVES_MAX     .EQU    1

; the fatal errors of the Shell (strings there, numbers here)
ERR_FATAL_SEEK  .EQU    0x0E01
ERR_FATAL_WRITE .EQU    0x0E02
ERR_FATAL_FLUSH .EQU    0x0E03

                .ORG    0x8000

                MOVE    HANDLE_DEV, R8          ; S: the SD card
                MOVE    1, R9
                SYSCALL(f32_mnt_sd, 1)
                MOVE    HANDLE_GEN, R8          ; G: generic
                MOVE    TB_GRESET, @R8++
                MOVE    TB_GRBLOCK, @R8++
                MOVE    TB_GWBLOCK, @R8++
                MOVE    TB_GRBYTE, @R8++
                MOVE    TB_GWBYTE, @R8++
                MOVE    1, @R8
                MOVE    HANDLE_GEN, R8
                SYSCALL(f32_mnt, 1)

                MOVE    VDRIVES_BUFS, R8
                MOVE    TB_MBDEV, @R8
                RSUB    VDS_INIT, 1

                ; C: the instructions of one filling of the window by
                ; TB_SELWIN, which the script subtracts
                MOVE    TB_RAMROM_DEV, R8
                MOVE    TB_MBDEV, @R8
                MOVE    TB_FILL, R8
                MOVE    1, @R8
                MOVE    TB_FIDX, R8
                MOVE    0, @R8
                MOVE    IO$CYC_STATE, R8
                MOVE    3, @R8
                XOR     R8, R8
                RSUB    TB_SELWIN, 1
                MOVE    IO$CYC_LO, R8
                MOVE    @R8, R1
                MOVE    STR_C, R8
                SYSCALL(puts, 1)
                MOVE    R1, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)

                MOVE    TB_SCEN, R0             ; R0: the next scenario
_TB_NEXT        MOVE    @R0++, R8               ; R8: the record
                RBRA    _TB_END, Z
                RSUB    SCENARIO, 1
                RBRA    _TB_NEXT, 1

_TB_END         MOVE    TB_OLDF, R8             ; the old write-back?
                CMP     0, @R8
                RBRA    _TB_FIN, Z
                RSUB    OLD_FLUSH, 1
_TB_FIN         MOVE    STR_END, R8
                SYSCALL(puts, 1)
                HALT

; one scenario; R8: its record:
;   number, device (0: S, 1: G), file index of the pattern, fill, path,
;   number of marks, then per mark: position low, high, bytes
SCENARIO        INCRB
                MOVE    R8, R0                  ; R0: the record
                MOVE    STR_F, R8
                SYSCALL(puts, 1)
                MOVE    @R0++, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                MOVE    HANDLE_DEV, R8          ; the device
                CMP     0, @R0++
                RBRA    _SC_DEV, Z
                MOVE    HANDLE_GEN, R8
_SC_DEV         MOVE    TB_FIDX, R9
                MOVE    @R0++, @R9
                MOVE    TB_FILL, R9
                MOVE    @R0++, @R9
                MOVE    @R0++, R10              ; the path
                MOVE    FH, R9
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                CMP     0, R10
                RBRA    _SC_OPEN, Z
                MOVE    STR_EOPEN, R8
                SYSCALL(puts, 1)
                RBRA    _SC_RET, 1

                ; VDS_MOUNT with the size of the file, then the marks
_SC_OPEN        XOR     R8, R8
                MOVE    FH, R9
                ADD     FAT32$FDH_SIZE_LO, R9
                MOVE    @R9++, R10
                MOVE    @R9, R9
                MOVE    R10, R11                ; size: R10 (hi) | R9 (lo)
                MOVE    R9, R10
                MOVE    R11, R9
                RSUB    VDS_MOUNT, 1
                MOVE    @R0++, R1               ; R1: number of marks
                RBRA    _SC_MARKED, Z
_SC_MARK        XOR     R8, R8
                MOVE    @R0++, R9
                MOVE    @R0++, R10
                MOVE    @R0++, R11
                RSUB    VDS_MARK, 1
                SUB     1, R1
                RBRA    _SC_MARK, !Z

                ; K and the bitmap
_SC_MARKED      MOVE    STR_K, R8
                SYSCALL(puts, 1)
                MOVE    VDS_K, R8
                MOVE    @R8, R8
                RSUB    PHEX_SP, 1
                MOVE    VDS_NGRP, R8
                MOVE    @R8, R8
                RSUB    PHEX_SP, 1
                MOVE    VDS_GUARD, R8
                MOVE    @R8, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                MOVE    VDS_BITMAP, R2
                MOVE    6, R3                   ; 6 lines of 15 words
_SC_BLINE       MOVE    STR_B, R8
                SYSCALL(puts, 1)
                MOVE    15, R4
_SC_BWORD       MOVE    @R2++, R8
                RSUB    PHEX_SP, 1
                SUB     1, R4
                RBRA    _SC_BWORD, !Z
                SYSCALL(crlf, 1)
                SUB     1, R3
                RBRA    _SC_BLINE, !Z

                ; VDS_STEP until it returns 1
                XOR     R2, R2                  ; R3|R2: steps
                XOR     R3, R3
                MOVE    TB_BADSEL, R8
                MOVE    0, @R8
                MOVE    TB_NFILL, R8
                MOVE    0, @R8
                MOVE    IO$CYC_STATE, R8        ; count instructions
                MOVE    3, @R8
_SC_STEP        XOR     R8, R8
                MOVE    FH, R9
                RSUB    VDS_STEP, 1
                MOVE    R8, R4                  ; R4: the result
                ADD     1, R2
                ADDC    0, R3
                CMP     1, R4
                RBRA    _SC_DONE, Z
                CMP     0x1000, R2              ; 4096 steps: it does not end
                RBRA    _SC_STEP, !Z
                MOVE    STR_X, R8
                SYSCALL(puts, 1)
                RBRA    _SC_RET, 1
_SC_DONE        MOVE    IO$CYC_MID, R9          ; the counter runs on: read
                MOVE    @R9, R6                 ; R6: instructions hi
                MOVE    IO$CYC_LO, R10          ; the middle word again
                MOVE    @R10, R7                ; R7: instructions lo
                CMP     @R9, R6
                RBRA    _SC_DONE, !Z
                XOR     R8, R8                  ; one more call
                MOVE    FH, R9
                RSUB    VDS_STEP, 1
                MOVE    R8, R5                  ; R5: what it returns

                MOVE    STR_D, R8
                SYSCALL(puts, 1)
                MOVE    R3, R8
                RSUB    PHEX_SP, 1
                MOVE    R2, R8
                RSUB    PHEX_SP, 1
                MOVE    R6, R8
                RSUB    PHEX_SP, 1
                MOVE    R7, R8
                RSUB    PHEX_SP, 1
                MOVE    R5, R8
                RSUB    PHEX_SP, 1
                MOVE    FH, R8
                ADD     FAT32$FDH_FLAGS, R8
                MOVE    @R8, R8
                AND     FAT32$FDHF_DIRTY, R8
                RSUB    PHEX_SP, 1
                MOVE    TB_BADSEL, R8
                MOVE    @R8, R8
                RSUB    PHEX_SP, 1
                MOVE    TB_NFILL, R8
                MOVE    @R8, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)

_SC_RET         DECRB
                RET

;   O <instr hi> <instr lo>               the old write-back (before P3) of
;                                         a whole image file
;
; OLD_FLUSH: the loop _FC_FL of FLUSH_CACHE before P3 (shell.asm of the
; catch-up commit a6cea26), which wrote the whole image file byte by byte
; with f32_fwrite after every write of the core: here in one go for the file
; TB_OLDP, without the returns to HANDLE_IO after every VDRIVES_ITERSIZ (100)
; bytes, so its instructions are a lower bound of the old cost
OLD_FLUSH       INCRB
                MOVE    HANDLE_DEV, R8
                MOVE    FH, R9
                MOVE    TB_OLDP, R10
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                CMP     0, R10
                RBRA    _OF_OPEN, Z
                MOVE    STR_EOPEN, R8
                SYSCALL(puts, 1)
                RBRA    _OF_RET, 1
_OF_OPEN        MOVE    IO$CYC_STATE, R8
                MOVE    3, @R8
                MOVE    FH, R1                  ; R1: file handle
                MOVE    R1, R8
                XOR     R9, R9
                XOR     R10, R10
                SYSCALL(f32_fseek, 1)
                MOVE    R1, R8
                ADD     FAT32$FDH_SIZE_LO, R8
                MOVE    @R8++, R6               ; R7|R6: bytes to go
                MOVE    @R8, R7
                XOR     R0, R0                  ; R0: drive 0
                XOR     R3, R3                  ; R3: bytes of the iteration
                XOR     R4, R4                  ; R4: window
                XOR     R5, R5                  ; R5: offset in the window
_OF_FL          MOVE    TB_RAMROM_DEV, R8
                MOVE    VDRIVES_BUFS, R9
                ADD     R0, R9
                MOVE    @R9, @R8
                MOVE    TB_4KWIN, R8
                MOVE    R4, @R8
                MOVE    TB_MB, R8
                ADD     R5, R8
                MOVE    @R8, R9
                MOVE    R1, R8
                SYSCALL(f32_fwrite, 1)
                CMP     0, R9
                RBRA    _OF_1, Z
                MOVE    ERR_FATAL_WRITE, R8
                RBRA    FATAL, 1
_OF_1           ADD     1, R3
                ADD     1, R5
                SUB     1, R6
                SUBC    0, R7
                CMP     0, R6
                RBRA    _OF_2, !Z
                CMP     0, R7
                RBRA    _OF_2, !Z
                MOVE    R1, R8
                SYSCALL(f32_fflush, 1)
                RBRA    _OF_DONE, 1
_OF_2           CMP     0x1000, R5
                RBRA    _OF_3, !Z
                XOR     R5, R5
                ADD     1, R4
_OF_3           CMP     100, R3                 ; VDRIVES_ITERSIZ: the Shell
                RBRA    _OF_FL, !Z              ; returned to HANDLE_IO here
                XOR     R3, R3
                RBRA    _OF_FL, 1
_OF_DONE        MOVE    IO$CYC_MID, R9
                MOVE    @R9, R6
                MOVE    IO$CYC_LO, R10
                MOVE    @R10, R7
                CMP     @R9, R6
                RBRA    _OF_DONE, !Z
                MOVE    STR_O, R8
                SYSCALL(puts, 1)
                MOVE    R6, R8
                RSUB    PHEX_SP, 1
                MOVE    R7, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
_OF_RET         DECRB
                RET

; _VDS_WIN of the copy under test: R8 is the window (R2 of VDS_SECTOR)
TB_SELWIN       INCRB
                MOVE    TB_4KWIN, R0
                MOVE    R8, @R0
                MOVE    TB_RAMROM_DEV, R0
                CMP     TB_MBDEV, @R0
                RBRA    _TBW_DEV, Z
                MOVE    TB_BADSEL, R0
                ADD     1, @R0
_TBW_DEV        MOVE    TB_FILL, R0
                CMP     0, @R0
                RBRA    _TBW_RET, Z

                MOVE    TB_NFILL, R0
                ADD     1, @R0

                ; the window W = R8: byte i = P(W * 4096 + i) XOR 0xFF with
                ; P(x) = 7x + 13(x >> 8) + 29(x >> 16) + 31f (8 bits), f the
                ; file index; per block of 256: x >> 8 = 16W + i >> 8
                MOVE    R8, R1                  ; R1: W
                MOVE    TB_FIDX, R0
                MOVE    @R0, R0
                MOVE    R0, R2
                AND     0xFFFD, SR
                SHL     5, R2
                SUB     R0, R2                  ; R2: 31f
                MOVE    R1, R0
                AND     0xFFFB, SR
                SHR     4, R0                   ; R0: x >> 16
                MOVE    R0, R3                  ; 29 = 16 + 8 + 4 + 1
                AND     0xFFFD, SR
                SHL     4, R3
                ADD     R3, R2
                MOVE    R0, R3
                AND     0xFFFD, SR
                SHL     3, R3
                ADD     R3, R2
                MOVE    R0, R3
                AND     0xFFFD, SR
                SHL     2, R3
                ADD     R3, R2
                ADD     R0, R2                  ; R2: 29(x >> 16) + 31f
                MOVE    R1, R4
                AND     0xFFFD, SR
                SHL     4, R4                   ; R4: x >> 8 of the block
                MOVE    TB_MB, R5               ; R5: the byte
                MOVE    16, R6                  ; R6: blocks to go
_TBW_BLOCK      MOVE    R4, R0                  ; R3: 13(x >> 8) + R2
                AND     0x00FF, R0
                MOVE    R0, R3                  ; 13 = 8 + 4 + 1
                AND     0xFFFD, SR
                SHL     3, R3
                MOVE    R0, R7
                AND     0xFFFD, SR
                SHL     2, R7
                ADD     R7, R3
                ADD     R0, R3
                ADD     R2, R3
                MOVE    256, R7                 ; R7: bytes of the block
_TBW_BYTE       MOVE    R3, R0
                AND     0x00FF, R0
                XOR     0x00FF, R0
                MOVE    R0, @R5++
                ADD     7, R3
                SUB     1, R7
                RBRA    _TBW_BYTE, !Z
                ADD     1, R4
                SUB     1, R6
                RBRA    _TBW_BLOCK, !Z
_TBW_RET        DECRB
                RET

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

; the generic device: the SD functions through wrappers (other addresses)
TB_GRESET       SYSCALL(sd_reset, 1)
                RET
TB_GRBLOCK      SYSCALL(sd_r_block, 1)
                RET
TB_GWBLOCK      SYSCALL(sd_w_block, 1)
                RET
TB_GRBYTE       SYSCALL(sd_r_byte, 1)
                RET
TB_GWBYTE       SYSCALL(sd_w_byte, 1)
                RET

; the code under test (a copy of ../vdsector.asm, see vdsector_test.py)
#include "vdsector_tb.asm"

; the scenarios (vdsector_test.py)
#include "vdsector_test_gen.asm"

STR_F           .ASCII_W "F "
STR_C           .ASCII_W "C "
STR_O           .ASCII_W "O "
STR_K           .ASCII_W "K "
STR_B           .ASCII_W "B "
STR_D           .ASCII_W "D "
STR_X           .ASCII_W "X\n"
STR_SP          .ASCII_W " "
STR_END         .ASCII_W "END\n"
STR_EOPEN       .ASCII_W "E OPEN\n"
STR_FATAL       .ASCII_W "FATAL "

; variables of the Shell that vdsector.asm uses
VDRIVES_BUFS    .BLOCK  1
VDRIVES_FLUSH_H .BLOCK  1
VDRIVES_FLUSH_L .BLOCK  1
VDRIVES_FL_4K   .BLOCK  1
VDRIVES_FL_OFS  .BLOCK  1
VDS_K           .BLOCK  1
VDS_NGRP        .BLOCK  1
VDS_BITMAP      .BLOCK  VDS_WORDS
VDS_GUARD       .BLOCK  1                       ; behind the bitmap
HANDLE_DEV      .BLOCK  FAT32$DEV_STRUCT_SIZE
HANDLE_GEN      .BLOCK  FAT32$DEV_STRUCT_SIZE
FH              .BLOCK  FAT32$FDH_STRUCT_SIZE

; the testbed
TB_RAMROM_DEV   .BLOCK  1
TB_4KWIN        .BLOCK  1
TB_FILL         .BLOCK  1
TB_FIDX         .BLOCK  1
TB_BADSEL       .BLOCK  1
TB_NFILL        .BLOCK  1
