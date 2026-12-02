; ****************************************************************************
; MiSTer2MEGA65 (M2M) QNICE ROM
;
; Testbed for the FAT32 sequence of "mount, save, unmount, mount again" of a
; virtual drive, with the real LI_COPY (../loadcopy.asm).
;
; Driven by remount_test.py, which builds the FAT32 image of loadcopy_test.py.
; The calls follow the Shell:
;   1. mount: DIRBROWSE_READ (f32_cd, f32_od, f32_ld on the scratch handle),
;      LOAD_IMAGE (f32_fopen of the scratch handle for PREP_LOAD_IMAGE, then
;      f32_fopen of the drive handle and LI_COPY)
;   2. save: FLUSH_CACHE (f32_fseek to 0, f32_fwrite of every byte of the
;      image, f32_fflush), with new contents (see TB_NEWBYTE)
;   3. unmount with Space: no FAT32 call at all
;   4. mount again: the same as 1, and the copy is printed
;
;   M <phase>                                    phase marker
;   W <sum> <xor>                                a window of the copy
;   D <error>                                    end of a copy
;   E <step> <error>                             a FAT32 call failed
;
; done in 2026 and licensed under GPL v3
; ****************************************************************************

#include "../../QNICE/dist_kit/sysdef.asm"
#include "../../QNICE/dist_kit/monitor.def"

TB_MB           .EQU    0xB000                  ; the 4K window of the buffer
TB_MBDEV        .EQU    0x0102                  ; device of the mount buffer
TB_MBWIN        .EQU    0x0005                  ; its first window

                .ORG    0x8000

                MOVE    HANDLE_DEV, R8
                MOVE    1, R9
                SYSCALL(f32_mnt_sd, 1)

                MOVE    TB_PRINT, R8            ; 1. mount (windows not printed)
                MOVE    0, @R8
                MOVE    1, R8
                RSUB    MARK, 1
                RSUB    MOUNT, 1

                MOVE    2, R8                   ; 2. save
                RSUB    MARK, 1
                RSUB    SAVE, 1

                MOVE    4, R8                   ; 4. mount again
                RSUB    MARK, 1
                MOVE    TB_PRINT, R8
                MOVE    1, @R8
                RSUB    MOUNT, 1

                MOVE    STR_END, R8
                SYSCALL(puts, 1)
                HALT

; MOUNT: browse the folder, check the file with the scratch handle, open it
; with the drive handle and copy it
MOUNT           INCRB
                MOVE    HANDLE_DEV, R8          ; DIRBROWSE_READ
                MOVE    TB_DIR, R9
                XOR     R10, R10
                SYSCALL(f32_cd, 1)
                MOVE    0x0031, R0
                CMP     0, R9
                RBRA    _MO_ERR, !Z
                MOVE    _DIRBR_FH, R9
                SYSCALL(f32_od, 1)
                MOVE    0x0032, R0
                CMP     0, R9
                RBRA    _MO_ERR, !Z
                MOVE    R8, R7                  ; R7: directory handle
_MO_LIST        MOVE    R7, R8
                MOVE    _DIRBR_ENTRY, R9
                MOVE    FAT32$FA_DEFAULT, R10
                SYSCALL(f32_ld, 1)
                MOVE    0x0033, R0
                MOVE    R11, R9
                CMP     0, R11
                RBRA    _MO_ERR, !Z
                CMP     1, R10
                RBRA    _MO_LIST, Z

                MOVE    HANDLE_DEV, R8          ; LOAD_IMAGE: scratch handle
                MOVE    _DIRBR_FH, R9
                MOVE    TB_NAME, R10
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                MOVE    0x0034, R0
                MOVE    R10, R9
                CMP     0, R10
                RBRA    _MO_ERR, !Z

                MOVE    HANDLE_DEV, R8          ; the drive handle
                MOVE    FH, R9
                MOVE    TB_NAME, R10
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                MOVE    0x0035, R0
                MOVE    R10, R9
                CMP     0, R10
                RBRA    _MO_ERR, !Z

                RSUB    CLEAR_MB, 1
                MOVE    FH, R8
                MOVE    TB_MBDEV, R9
                MOVE    TB_MBWIN, R10
                RSUB    LI_COPY, 1
                MOVE    R8, R4
                MOVE    TB_PRINT, R8
                CMP     0, @R8
                RBRA    _MO_D, Z
                RSUB    PRINT_WIN, 1            ; the last window
_MO_D           MOVE    STR_D, R8
                SYSCALL(puts, 1)
                MOVE    R4, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                DECRB
                RET
_MO_ERR         MOVE    R0, R8
                RSUB    ERR, 1
                DECRB
                RET

; SAVE: FLUSH_CACHE in one go: seek to 0, every byte, flush
SAVE            INCRB
                MOVE    FH, R8
                XOR     R9, R9
                XOR     R10, R10
                SYSCALL(f32_fseek, 1)
                MOVE    0x0041, R0
                CMP     0, R9
                RBRA    _SA_ERR, !Z
                MOVE    FH, R8
                ADD     FAT32$FDH_SIZE_LO, R8
                MOVE    @R8++, R4               ; R5:R4: bytes to write
                MOVE    @R8, R5
                XOR     R6, R6                  ; R7:R6: position
                XOR     R7, R7
_SA_LOOP        RSUB    TB_NEWBYTE, 1           ; R9: the new byte
                MOVE    FH, R8
                SYSCALL(f32_fwrite, 1)
                MOVE    0x0042, R0
                CMP     0, R9
                RBRA    _SA_ERR, !Z
                ADD     1, R6
                ADDC    0, R7
                SUB     1, R4
                SUBC    0, R5
                RBRA    _SA_LOOP, !Z            ; Z of SUBC: R5 = 0 ...
                CMP     0, R4                   ; ... and R4 = 0?
                RBRA    _SA_LOOP, !Z
                MOVE    FH, R8
                SYSCALL(f32_fflush, 1)
                MOVE    0x0043, R0
                CMP     0, R9
                RBRA    _SA_ERR, !Z
                DECRB
                RET
_SA_ERR         MOVE    R0, R8
                RSUB    ERR, 1
                DECRB
                RET

; TB_NEWBYTE: the new contents at position R7:R6 (remount_test.py: new_byte)
TB_NEWBYTE      MOVE    R6, R9
                SWAP    R9, R9
                XOR     R6, R9
                MOVE    R7, R8
                SHL     4, R8
                XOR     R8, R9
                XOR     0x00A5, R9
                AND     0x00FF, R9
                RET

; ERR: print "E <step> <error in R9>"
ERR             INCRB
                MOVE    R9, R0
                MOVE    R8, R1
                MOVE    STR_E, R8
                SYSCALL(puts, 1)
                MOVE    R1, R8
                SYSCALL(puthex, 1)
                MOVE    STR_SP, R8
                SYSCALL(puts, 1)
                MOVE    R0, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                DECRB
                RET

MARK            INCRB
                MOVE    R8, R0
                MOVE    STR_M, R8
                SYSCALL(puts, 1)
                MOVE    R0, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                DECRB
                RET

; LI_NEXTWIN as seen by LI_COPY: print (if wanted) and clear the window
LI_NEXTWIN      MOVE    R8, @--SP
                MOVE    TB_PRINT, R8
                CMP     0, @R8
                RBRA    _NW_CLR, Z
                RSUB    PRINT_WIN, 1
_NW_CLR         RSUB    CLEAR_MB, 1
                MOVE    @SP++, R8
                RBRA    LI_NEXTWIN_HW, 1

LI_PROG         RET

PRINT_WIN       INCRB
                MOVE    R8, R7
                MOVE    R9, R6
                MOVE    TB_MB, R0
                MOVE    0x1000, R1
                XOR     R2, R2
                XOR     R3, R3
_PW_LOOP        ADD     @R0, R2
                XOR     @R0++, R3
                SUB     1, R1
                RBRA    _PW_LOOP, !Z
                MOVE    STR_W, R8
                SYSCALL(puts, 1)
                MOVE    R2, R8
                SYSCALL(puthex, 1)
                MOVE    STR_SP, R8
                SYSCALL(puts, 1)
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

TB_DIR          .ASCII_W "/PLAIN"
TB_NAME         .ASCII_W "GAME.D64"
STR_M           .ASCII_W "M "
STR_W           .ASCII_W "W "
STR_D           .ASCII_W "D "
STR_E           .ASCII_W "E "
STR_END         .ASCII_W "END\n"
STR_SP          .ASCII_W " "

#include "remount_tb.asm"

TB_RAMROM_DEV   .BLOCK  1
TB_4KWIN        .BLOCK  1
TB_PRINT        .BLOCK  1
HANDLE_DEV      .BLOCK  FAT32$DEV_STRUCT_SIZE
FH              .BLOCK  FAT32$FDH_STRUCT_SIZE
_DIRBR_FH       .BLOCK  FAT32$FDH_STRUCT_SIZE
_DIRBR_ENTRY    .BLOCK  FAT32$DE_STRUCT_SIZE
