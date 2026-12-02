; ****************************************************************************
; MiSTer2MEGA65 (M2M) QNICE ROM
;
; Testbed for LI_COPY (../loadcopy.asm), the copy loop of LOAD_IMAGE.
;
; Driven by loadcopy_test.py: the SD card of the emulator holds a FAT32 image
; that the script builds, so the same files can be read through two devices:
;   S  the SD card (f32_mnt_sd): the sector-wise path of the SD card
;   G  a generic device (f32_mnt with wrappers of the SD functions): the
;      byte-wise path that every other device takes
; Every file of the list is copied by the real LI_COPY into a mount buffer
; (device 0x0102, from window 5). The window registers are RAM, the 4K window
; is RAM at 0xB000. LI_NEXTWIN is wrapped: before the real one runs, the
; finished window is printed as checksums and cleared; LI_PROG is a stub that
; adds up the bytes it is told about.
;
;   F <device> <file index>                      start of a file
;   W <sum> <xor>                                a window (16-bit sum of the
;                                                words, XOR of the words)
;   D <error> <selection ok> <progress hi> <progress lo> <instr hi> <instr lo>
;
; done in 2026 and licensed under GPL v3
; ****************************************************************************

#include "../../QNICE/dist_kit/sysdef.asm"
#include "../../QNICE/dist_kit/monitor.def"

TB_MB           .EQU    0xB000                  ; the 4K window of the buffer
TB_MAGIC        .EQU    0xA816
TB_MBDEV        .EQU    0x0102                  ; device of the mount buffer
TB_MBWIN        .EQU    0x0005                  ; its first window

                .ORG    0x8000

                MOVE    TB_MAGIC, R0
                MOVE    0x4E53, @R0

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

                MOVE    HANDLE_DEV, R8
                MOVE    0x0053, R9              ; "S"
                RSUB    ALL_FILES, 1
                MOVE    HANDLE_GEN, R8
                MOVE    0x0047, R9              ; "G"
                RSUB    ALL_FILES, 1
                MOVE    STR_END, R8
                SYSCALL(puts, 1)
                HALT

; every file of TB_FILES through the device R8 (R9: its letter)
ALL_FILES       INCRB
                MOVE    R8, R0                  ; R0: device handle
                MOVE    R9, R1                  ; R1: letter
                MOVE    TB_FILES, R2
                XOR     R3, R3                  ; R3: file index
_AF_LOOP        MOVE    @R2++, R10
                RBRA    _AF_RET, Z
                MOVE    STR_F, R8
                SYSCALL(puts, 1)
                MOVE    R1, R8
                SYSCALL(putc, 1)
                MOVE    STR_SP, R8
                SYSCALL(puts, 1)
                MOVE    R3, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                ADD     1, R3
                MOVE    R0, R8
                MOVE    FH, R9
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                CMP     0, R10
                RBRA    _AF_OPEN, Z
                MOVE    STR_EOPEN, R8
                SYSCALL(puts, 1)
                RBRA    _AF_LOOP, 1
_AF_OPEN        RSUB    CLEAR_MB, 1
                MOVE    TB_PROG, R8             ; progress counter: 0
                MOVE    0, @R8++
                MOVE    0, @R8
                MOVE    TB_RAMROM_DEV, R8       ; something else selected
                MOVE    0x1234, @R8
                MOVE    TB_4KWIN, R8
                MOVE    0x0077, @R8
                MOVE    IO$CYC_STATE, R8        ; count instructions
                MOVE    3, @R8
                MOVE    FH, R8
                MOVE    TB_MBDEV, R9
                MOVE    TB_MBWIN, R10
                RSUB    LI_COPY, 1
                MOVE    IO$CYC_MID, R9
                MOVE    @R9, R6                 ; R6: instructions hi (bits 31..16)
                MOVE    IO$CYC_LO, R9
                MOVE    @R9, R7                 ; R7: instructions lo
                MOVE    R8, R4                  ; R4: error
                RSUB    PRINT_WIN, 1            ; the last window
                MOVE    STR_D, R8
                SYSCALL(puts, 1)
                MOVE    R4, R8
                RSUB    PHEX_SP, 1
                XOR     R8, R8                  ; selection: the buffer and
                MOVE    TB_RAMROM_DEV, R9       ; ..a window of it
                CMP     TB_MBDEV, @R9
                RBRA    _AF_SEL, !Z
                MOVE    TB_4KWIN, R9
                CMP     TB_MBWIN, @R9           ; window >= first window
                RBRA    _AF_SEL, N
                MOVE    1, R8
_AF_SEL         RSUB    PHEX_SP, 1
                MOVE    TB_PROG, R9
                MOVE    @R9++, R5
                MOVE    @R9, R8
                RSUB    PHEX_SP, 1
                MOVE    R5, R8
                RSUB    PHEX_SP, 1
                MOVE    R6, R8
                RSUB    PHEX_SP, 1
                MOVE    R7, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                RBRA    _AF_LOOP, 1
_AF_RET         DECRB
                RET

; LI_NEXTWIN as seen by LI_COPY: print and clear the finished window, check
; the selection (the buffer, window R1 of LI_COPY), then the real one
LI_NEXTWIN      MOVE    R8, @--SP
                MOVE    TB_RAMROM_DEV, R8
                CMP     TB_MBDEV, @R8
                RBRA    _NW_BAD, !Z
                MOVE    TB_4KWIN, R8
                CMP     R1, @R8
                RBRA    _NW_OK, Z
_NW_BAD         MOVE    TB_BADSEL, R8
                ADD     1, @R8
_NW_OK          RSUB    PRINT_WIN, 1
                RSUB    CLEAR_MB, 1
                MOVE    @SP++, R8
                RBRA    LI_NEXTWIN_HW, 1

; LI_PROG stub: add R8 to TB_PROG
LI_PROG         INCRB
                MOVE    TB_PROG, R0
                ADD     R8, @R0++
                ADDC    0, @R0
                DECRB
                RET

PRINT_WIN       INCRB
                MOVE    R8, R7
                MOVE    R9, R6
                MOVE    TB_MB, R0
                MOVE    0x1000, R1
                XOR     R2, R2                  ; R2: sum
                XOR     R3, R3                  ; R3: xor
_PW_LOOP        ADD     @R0, R2
                XOR     @R0++, R3
                SUB     1, R1
                RBRA    _PW_LOOP, !Z
                MOVE    STR_W, R8
                SYSCALL(puts, 1)
                MOVE    R2, R8
                RSUB    PHEX_SP, 1
                MOVE    R3, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                MOVE    R7, R8
                MOVE    R6, R9
                DECRB
                RET

CLEAR_MB        INCRB
                MOVE    TB_MB, R0
                MOVE    0x1000, R1
_CM_LOOP        MOVE    0, @R0++
                SUB     1, R1
                RBRA    _CM_LOOP, !Z
                DECRB
                RET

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

STR_F           .ASCII_W "F "
STR_W           .ASCII_W "W "
STR_D           .ASCII_W "D "
STR_EOPEN       .ASCII_W "E open\n"
STR_END         .ASCII_W "END\n"
STR_SP          .ASCII_W " "

#include "loadcopy_test_gen.asm"
#include "loadcopy_tb.asm"

TB_RAMROM_DEV   .BLOCK  1
TB_4KWIN        .BLOCK  1
TB_BADSEL       .DW     0
TB_PROG         .BLOCK  2
HANDLE_DEV      .BLOCK  FAT32$DEV_STRUCT_SIZE
HANDLE_GEN      .BLOCK  FAT32$DEV_STRUCT_SIZE
FH              .BLOCK  FAT32$FDH_STRUCT_SIZE
