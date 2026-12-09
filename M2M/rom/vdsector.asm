; ****************************************************************************
; MiSTer2MEGA65 (M2M) QNICE ROM
;
; Sector write-back of the virtual drives: only what the core wrote goes
; back to the image file on the SD card.
;
; The write-back of the framework (FLUSH_CACHE in shell.asm) used to rewrite
; the whole image file after every write of the core, byte by byte through
; the FAT32 library (FAT32$FILE_RWB, about 100 instructions per byte). Now:
;   * HANDLE_DRV_WR marks the groups that a write of the core touched
;     (VDS_MARK), one bit per group in the bitmap of the drive
;   * VD_STROBE_IM starts every new image (or none) with nothing marked
;     (VDS_MOUNT)
;   * FLUSH_CACHE writes one sector of the marked groups per call (VDS_STEP,
;     lowest group first) and declares the cache clean when nothing is
;     marked and nothing is in progress any more
;
; A group is 2^s sectors of 512 bytes. s is per drive the smallest value with
; which the image has at most VDS_BITS groups: one bit per sector up to
; 720 KB (all DSK images of the MSX core), two sectors per bit up to 1440 KB
; and so on. The last group ends with the image.
;
; A sector is written as LI_COPY (loadcopy.asm) reads one: the first byte
; with f32_fwrite, which keeps all of the logic of the FAT32 library (it
; loads the sector, follows the cluster chain, checks the end of the file,
; marks the sector buffer dirty and takes it over), the rest of the sector
; straight into the buffer of the SD controller, then f32_fflush. So every
; call leaves the SD card up to date and the sector buffer clean. Devices
; other than the SD card get every byte through f32_fwrite.
;
; done in 2026 and licensed under GPL v3
; ****************************************************************************

VDS_WORDS       .EQU    90                      ; bitmap words per drive
VDS_BITS        .EQU    1440                    ; = 16 * VDS_WORDS groups

; ----------------------------------------------------------------------------
; VDS_INIT: no image in any drive (VD_INIT)
; Input:  none
; Output: none, all registers unchanged
; ----------------------------------------------------------------------------

VDS_INIT        INCRB
                MOVE    R8, R0
                MOVE    R9, R1
                MOVE    R10, R2
                XOR     R3, R3                  ; R3: drive
                XOR     R9, R9                  ; size 0: no image
                XOR     R10, R10
_VDSI_LOOP      MOVE    R3, R8
                RSUB    VDS_MOUNT, 1
                ADD     1, R3
                CMP     VDRIVES_MAX, R3
                RBRA    _VDSI_LOOP, !Z
                MOVE    R0, R8
                MOVE    R1, R9
                MOVE    R2, R10
                DECRB
                RET

; ----------------------------------------------------------------------------
; VDS_MOUNT: a drive gets a new image or none (VD_STROBE_IM): nothing marked,
; nothing in progress, the size of the groups for the size of the image
; Input:  R8: drive, R9: size of the image, low word, R10: high word
; Output: none, all registers unchanged
; ----------------------------------------------------------------------------

VDS_MOUNT       INCRB
                MOVE    R8, R0                  ; R0: drive
                MOVE    R9, R1                  ; R2|R1: size of the image
                MOVE    R10, R2

                MOVE    VDRIVES_FLUSH_L, R3     ; nothing in progress
                ADD     R0, R3
                MOVE    0, @R3
                MOVE    VDRIVES_FLUSH_H, R3
                ADD     R0, R3
                MOVE    0, @R3

                RSUB    VDS_BASE, 1             ; R8: the bitmap of the drive
                MOVE    VDS_WORDS, R3           ; nothing marked
_VDSM_CLR       MOVE    0, @R8++
                SUB     1, R3
                RBRA    _VDSM_CLR, !Z

                ; R9|R8: sectors = (size + 511) / 512, the groups for s = 0
                MOVE    R1, R8
                MOVE    R2, R9
                ADD     511, R8
                ADDC    0, R9
                MOVE    9, R10
                RSUB    VDS_SHR32, 1
                MOVE    9, R4                   ; R4: 9 + s
                MOVE    VDS_BITS, R5
                MOVE    1, R10

                ; more than VDS_BITS groups: groups of twice the size
_VDSM_FIT       CMP     0, R9
                RBRA    _VDSM_HALF, !Z
                CMP     R8, R5                  ; groups > VDS_BITS?
                RBRA    _VDSM_DONE, !N          ; no
_VDSM_HALF      ADD     1, R8                   ; groups = (groups + 1) / 2
                ADDC    0, R9
                RSUB    VDS_SHR32, 1
                ADD     1, R4
                RBRA    _VDSM_FIT, 1

_VDSM_DONE      MOVE    VDS_K, R3
                ADD     R0, R3
                MOVE    R4, @R3
                MOVE    VDS_NGRP, R3
                ADD     R0, R3
                MOVE    R8, @R3

                MOVE    R0, R8
                MOVE    R1, R9
                MOVE    R2, R10
                DECRB
                RET

; ----------------------------------------------------------------------------
; VDS_MARK: the core wrote to the mount buffer of a drive (HANDLE_DRV_WR):
; mark every group that the bytes touch. Bytes beyond the image are ignored:
; they never go to the image file.
; Input:  R8: drive, R9: position in bytes, low word, R10: high word,
;         R11: number of bytes
; Output: none, all registers unchanged
; ----------------------------------------------------------------------------

VDS_MARK        INCRB
                MOVE    R8, R0                  ; R0: drive
                MOVE    R9, R1                  ; R2|R1: position
                MOVE    R10, R2
                MOVE    R11, R3                 ; R3: bytes
                RBRA    _VDSK_RET, Z            ; nothing written
                MOVE    VDS_NGRP, R4
                ADD     R0, R4
                MOVE    @R4, R4                 ; R4: groups of the image
                RBRA    _VDSK_RET, Z            ; no image
                MOVE    VDS_K, R5
                ADD     R0, R5
                MOVE    @R5, R10                ; R10: 9 + s

                ; R6: the last group: (position + bytes - 1) >> (9 + s), not
                ; more than 0xFFFF
                MOVE    R1, R8
                MOVE    R2, R9
                ADD     R3, R8
                ADDC    0, R9
                SUB     1, R8
                SUBC    0, R9
                RSUB    VDS_SHR32, 1
                MOVE    R8, R6
                CMP     0, R9
                RBRA    _VDSK_FIRST, Z
                MOVE    0xFFFF, R6

                ; R7: the first group: position >> (9 + s); beyond 0xFFFF
                ; there is nothing of the image
_VDSK_FIRST     MOVE    R1, R8
                MOVE    R2, R9
                RSUB    VDS_SHR32, 1
                CMP     0, R9
                RBRA    _VDSK_RET, !Z
                MOVE    R8, R7

                MOVE    R0, R8
                RSUB    VDS_BASE, 1             ; R8: the bitmap of the drive
_VDSK_LOOP      CMP     R4, R7                  ; beyond the image?
                RBRA    _VDSK_RET, !N           ; (groups > group: no)
                CMP     R7, R6                  ; beyond the last group?
                RBRA    _VDSK_RET, N
                MOVE    R7, R9
                AND     0xFFFB, SR              ; C = 0
                SHR     4, R9
                ADD     R8, R9                  ; R9: the word of the group
                MOVE    R7, R10
                AND     0x000F, R10             ; R10: its bit
                MOVE    1, R11
                AND     0xFFFD, SR              ; X = 0
                SHL     R10, R11
                OR      R11, @R9                ; marked
                ADD     1, R7
                RBRA    _VDSK_LOOP, 1

_VDSK_RET       MOVE    R0, R8
                MOVE    R1, R9
                MOVE    R2, R10
                MOVE    R3, R11
                DECRB
                RET

; ----------------------------------------------------------------------------
; VDS_STEP: one sector of the marked groups of a drive from its mount buffer
; to its image file (FLUSH_CACHE, once per HANDLE_IO iteration)
; Input:  R8: drive, R9: its image file (open)
; Output: R8: 1 = nothing marked and nothing in progress: the image file has
;             everything the core wrote; 0 = not yet
;         R9 .. R12 unchanged
; An error of the SD card is fatal (FATAL does not return).
; ----------------------------------------------------------------------------

VDS_STEP        INCRB
                MOVE    R8, R0                  ; R0: drive
                MOVE    R9, R1                  ; R1: image file
                MOVE    R10, @--SP
                MOVE    R11, @--SP

                ; a group in progress?
                MOVE    VDRIVES_FLUSH_L, R8
                ADD     R0, R8
                MOVE    @R8, R2
                MOVE    VDRIVES_FLUSH_H, R8
                ADD     R0, R8
                OR      @R8, R2
                RBRA    _VDST_WRITE, !Z         ; yes: its next sector

                ; no: the lowest marked group
                MOVE    R0, R8
                RSUB    VDS_BASE, 1
                MOVE    R8, R2                  ; R2: the bitmap
                MOVE    R8, R3                  ; R3: the current word
                MOVE    VDS_WORDS, R4           ; R4: words to go
_VDST_SCAN      MOVE    @R3, R5                 ; R5: the word
                RBRA    _VDST_FOUND, !Z
                ADD     1, R3
                SUB     1, R4
                RBRA    _VDST_SCAN, !Z
                MOVE    1, R8                   ; nothing marked: done
                RBRA    _VDST_RET, 1

_VDST_FOUND     XOR     R6, R6                  ; R6: number of the bit
                MOVE    1, R7                   ; R7: the bit
_VDST_BIT       MOVE    R5, R8
                AND     R7, R8
                RBRA    _VDST_GOT, !Z
                ADD     1, R6
                ADD     R7, R7
                RBRA    _VDST_BIT, 1
_VDST_GOT       NOT     R7, R7                  ; not marked any more: the
                AND     R7, @R3                 ; group is in progress now
                SUB     R2, R3                  ; R3: number of the word
                AND     0xFFFD, SR              ; X = 0
                SHL     4, R3
                ADD     R6, R3                  ; R3: the group
                MOVE    VDS_K, R10
                ADD     R0, R10
                MOVE    @R10, R10               ; R10: 9 + s

                ; R5|R4: the position of the group in the image
                MOVE    R3, R8
                XOR     R9, R9
                RSUB    VDS_SHL32, 1
                MOVE    R8, R4
                MOVE    R9, R5

                ; R9|R8: its end, but not beyond the end of the image
                MOVE    R3, R8
                ADD     1, R8
                XOR     R9, R9
                RSUB    VDS_SHL32, 1
                MOVE    R1, R10
                ADD     FAT32$FDH_SIZE_LO, R10
                MOVE    @R10++, R6              ; R7|R6: size of the image
                MOVE    @R10, R7
                CMP     R9, R7                  ; end beyond the image?
                RBRA    _VDST_CLIP, N
                RBRA    _VDST_LEN, !Z
                CMP     R8, R6
                RBRA    _VDST_LEN, !N
_VDST_CLIP      MOVE    R6, R8
                MOVE    R7, R9

                ; the bytes of the group to go
_VDST_LEN       SUB     R4, R8
                SUBC    R5, R9
                MOVE    VDRIVES_FLUSH_L, R10
                ADD     R0, R10
                MOVE    R8, @R10
                MOVE    VDRIVES_FLUSH_H, R10
                ADD     R0, R10
                MOVE    R9, @R10
                OR      R8, R9
                RBRA    _VDST_NOTYET, Z         ; empty: never with a sane size

                ; its window and offset in the mount buffer
                MOVE    R4, R8
                AND     0x0FFF, R8
                MOVE    VDRIVES_FL_OFS, R10
                ADD     R0, R10
                MOVE    R8, @R10
                MOVE    R4, R8
                AND     0xFFFB, SR              ; C = 0
                SHR     12, R8
                MOVE    R5, R9
                AND     0xFFFD, SR              ; X = 0
                SHL     4, R9
                OR      R9, R8
                MOVE    VDRIVES_FL_4K, R10
                ADD     R0, R10
                MOVE    R8, @R10

                ; seek, unless the image file is there already: the group
                ; follows the one that was written before
                MOVE    R1, R10
                ADD     FAT32$FDH_ACCESS_LO, R10
                CMP     @R10++, R4
                RBRA    _VDST_SEEK, !Z
                CMP     @R10, R5
                RBRA    _VDST_WRITE, Z
_VDST_SEEK      MOVE    R1, R8
                MOVE    R4, R9
                MOVE    R5, R10
                SYSCALL(f32_fseek, 1)
                CMP     0, R9
                RBRA    _VDST_WRITE, Z
                MOVE    ERR_FATAL_SEEK, R8      ; R9: the error code
                RBRA    FATAL, 1

_VDST_WRITE     MOVE    R0, R8
                MOVE    R1, R9
                RSUB    VDS_SECTOR, 1
_VDST_NOTYET    XOR     R8, R8                  ; not done yet
_VDST_RET       MOVE    R1, R9
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                DECRB
                RET

; ----------------------------------------------------------------------------
; VDS_SECTOR: from the group in progress (VDRIVES_FLUSH_*, VDRIVES_FL_*) the
; bytes up to the end of the current sector of the image file, then
; f32_fflush
; Input:  R8: drive, R9: its image file, at the position of the next byte
; Output: none, all registers unchanged
; ----------------------------------------------------------------------------

VDS_SECTOR      INCRB
                MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                MOVE    R8, R0                  ; R0: drive
                MOVE    R9, R1                  ; R1: image file
                MOVE    VDRIVES_FL_4K, R8
                ADD     R0, R8
                MOVE    @R8, R2                 ; R2: window
                MOVE    VDRIVES_FL_OFS, R8
                ADD     R0, R8
                MOVE    @R8, R3
                ADD     M2M$RAMROM_DATA, R3     ; R3: the next byte
                MOVE    VDRIVES_FLUSH_L, R8
                ADD     R0, R8
                MOVE    @R8, R4                 ; R5|R4: bytes to go
                MOVE    VDRIVES_FLUSH_H, R8
                ADD     R0, R8
                MOVE    @R8, R5
                MOVE    VDRIVES_BUFS, R8        ; the mount buffer
                ADD     R0, R8
                MOVE    M2M$RAMROM_DEV, R9
                MOVE    @R8, @R9
                RSUB    _VDS_WIN, 1

                ; the first byte through the FAT32 library
                MOVE    @R3++, R9
                MOVE    R1, R8
                SYSCALL(f32_fwrite, 1)
                CMP     0, R9
                RBRA    _VDSS_WERR, !Z
                SUB     1, R4
                SUBC    0, R5
                RSUB    _VDS_WEND, 1

                ; R6: the rest of the sector, but not more than the group
                MOVE    R1, R8
                ADD     FAT32$FDH_INDEX, R8
                MOVE    512, R6
                SUB     @R8, R6
                RBRA    _VDSS_FLUSH, Z
                CMP     0, R5
                RBRA    _VDSS_DEV, !Z           ; 64K or more to go
                CMP     R6, R4                  ; fewer to go than the rest
                RBRA    _VDSS_DEV, !N           ; of the sector? (no)
                MOVE    R4, R6
                RBRA    _VDSS_FLUSH, Z          ; the group is written

                ; which device holds the sector?
_VDSS_DEV       MOVE    R1, R8
                ADD     FAT32$FDH_DEVICE, R8
                MOVE    @R8, R8
                ADD     FAT32$DEV_BYTE_WRITE, R8
                MOVE    @R8, R8                 ; R8: its byte write function
                MOVE    HANDLE_DEV, R9          ; the SD card: the function..
                ADD     FAT32$DEV_BYTE_WRITE, R9 ; ..of the SD card handle
                CMP     @R9, R8
                RBRA    _VDSS_BYTES, !Z

                ; SD card: straight into the buffer of the controller; the
                ; file handle: R6 more bytes written (f32_fwrite marked the
                ; buffer dirty already). The rest of the sector is never
                ; split by the end of a window: the position in the mount
                ; buffer is the position in the image file, and a 4K window
                ; holds 8 whole sectors.
                MOVE    R1, R8
                ADD     FAT32$FDH_INDEX, R8
                MOVE    @R8, R9                 ; R9: position in the sector
                ADD     R6, @R8
                MOVE    R1, R8
                ADD     FAT32$FDH_ACCESS_LO, R8
                ADD     R6, @R8++
                ADDC    0, @R8
                SUB     R6, R4
                SUBC    0, R5
                MOVE    IO$SD_DATA_POS, R7
                MOVE    IO$SD_DATA, R10
_VDSS_COPY      MOVE    R9, @R7
                MOVE    @R3++, @R10
                ADD     1, R9
                SUB     1, R6
                RBRA    _VDSS_COPY, !Z
                RSUB    _VDS_WEND, 1
                RBRA    _VDSS_FLUSH, 1

                ; another device: byte by byte
_VDSS_BYTES     MOVE    @R3++, R9
                MOVE    R1, R8
                SYSCALL(f32_fwrite, 1)
                CMP     0, R9
                RBRA    _VDSS_WERR, !Z
                SUB     1, R4
                SUBC    0, R5
                RSUB    _VDS_WEND, 1
                SUB     1, R6
                RBRA    _VDSS_BYTES, !Z

_VDSS_FLUSH     MOVE    R1, R8
                SYSCALL(f32_fflush, 1)
                CMP     0, R9
                RBRA    _VDSS_SAVE, Z
                MOVE    ERR_FATAL_FLUSH, R8     ; R9: the error code
                RBRA    FATAL, 1
_VDSS_WERR      MOVE    ERR_FATAL_WRITE, R8     ; R9: the error code
                RBRA    FATAL, 1

_VDSS_SAVE      MOVE    VDRIVES_FL_4K, R8
                ADD     R0, R8
                MOVE    R2, @R8
                SUB     M2M$RAMROM_DATA, R3
                MOVE    VDRIVES_FL_OFS, R8
                ADD     R0, R8
                MOVE    R3, @R8
                MOVE    VDRIVES_FLUSH_L, R8
                ADD     R0, R8
                MOVE    R4, @R8
                MOVE    VDRIVES_FLUSH_H, R8
                ADD     R0, R8
                MOVE    R5, @R8
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                DECRB
                RET

; the window R2 of the mount buffer (R2, R3 of VDS_SECTOR; R8 is changed)
_VDS_WIN        MOVE    M2M$RAMROM_4KWIN, R8
                MOVE    R2, @R8
                RET

; R3 at the end of the window: the next window, R3 at its start
_VDS_WEND       MOVE    M2M$RAMROM_DATA, R8
                ADD     0x1000, R8
                CMP     R8, R3
                RBRA    _VDS_WIN_RET, !Z
                ADD     1, R2
                MOVE    M2M$RAMROM_DATA, R3
                RBRA    _VDS_WIN, 1
_VDS_WIN_RET    RET

; ----------------------------------------------------------------------------
; Helpers
; ----------------------------------------------------------------------------

; VDS_BASE: R8 = the bitmap of drive R8
VDS_BASE        INCRB
                MOVE    R8, R0                  ; R0: drives to skip
                MOVE    VDS_BITMAP, R8
_VDSB_LOOP      CMP     0, R0
                RBRA    _VDSB_RET, Z
                ADD     VDS_WORDS, R8
                SUB     1, R0
                RBRA    _VDSB_LOOP, 1
_VDSB_RET       DECRB
                RET

; VDS_SHR32: R9|R8 = R9|R8 >> R10 (logical); R10 unchanged
VDS_SHR32       INCRB
                MOVE    R10, R0
                RBRA    _VDSR_RET, Z
_VDSR_LOOP      AND     0xFFFB, SR              ; C = 0: into the MSB of R9
                SHR     1, R9                   ; X: the LSB of R9 ..
                RBRA    _VDSR_ONE, X
                AND     0xFFFB, SR              ; .. as C into the MSB of R8
                RBRA    _VDSR_LO, 1
_VDSR_ONE       OR      0x0004, SR
_VDSR_LO        SHR     1, R8
                SUB     1, R0
                RBRA    _VDSR_LOOP, !Z
_VDSR_RET       DECRB
                RET

; VDS_SHL32: R9|R8 = R9|R8 << R10; R10 unchanged
VDS_SHL32       INCRB
                MOVE    R10, R0
                RBRA    _VDSL_RET, Z
_VDSL_LOOP      ADD     R8, R8
                ADDC    R9, R9
                SUB     1, R0
                RBRA    _VDSL_LOOP, !Z
_VDSL_RET       DECRB
                RET
