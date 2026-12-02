; ****************************************************************************
; MiSTer2MEGA65 (M2M) QNICE ROM
;
; LI_COPY: the copy loop of LOAD_IMAGE (shell.asm): an open file into a mount
; buffer (a QNICE device that is addressed through 4K windows).
;
; FAT32$FILE_RB of the Monitor costs about 108 instructions per byte (the EOF
; check, the cluster chain bookkeeping and the call of the byte read function
; of the device for every single byte); it was 95% of the time a disk image
; needs to mount.
; LI_COPY therefore reads one byte per sector with f32_fread, which keeps all
; of the logic of the FAT32 library (it loads the sector, follows the cluster
; chain, checks EOF and errors), and copies the rest of the sector, up to the
; end of the file, straight from the buffer of the device:
;   * SD card (the byte read function of HANDLE_DEV): through the data
;     register of the SD controller, about 6 instructions per byte
;   * any other device: byte by byte with f32_fread, as before
; and then advances the index and the access counter of the file handle by
; the number of bytes it copied, which is what FAT32$FILE_RB would have done.
;
; The progress bar is driven by LI_PROG (shell.asm), once per block.
;
; done in 2026 and licensed under GPL v3
; ****************************************************************************

; ----------------------------------------------------------------------------
; LI_COPY
; Input:  R8: file handle (open, at position 0)
;         R9: device of the mount buffer
;         R10: its first 4K window
; Output: R8: 0 = OK (end of file reached), otherwise the error code of the
;             FAT32 library
;         R9 .. R12: unchanged
; At the end, the device of the mount buffer and its last window are selected.
; ----------------------------------------------------------------------------

LI_COPY         INCRB
                MOVE    R9, @--SP               ; R9..R11 of the caller
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                MOVE    R8, R5                  ; R5: file handle
                MOVE    R9, R0                  ; R0: device of the buffer
                MOVE    R10, R1                 ; R1: window
                MOVE    M2M$RAMROM_DATA, R2     ; R2: write pointer
                MOVE    M2M$RAMROM_DATA, R3
                ADD     0x1000, R3              ; R3: end of the window
                MOVE    M2M$RAMROM_DEV, R8
                MOVE    R0, @R8
                MOVE    M2M$RAMROM_4KWIN, R8
                MOVE    R1, @R8

                ; one byte with f32_fread: it loads the sector if needed
_LIC_NEXT       MOVE    R5, R8
                SYSCALL(f32_fread, 1)           ; R9: byte, R10: status
                CMP     FAT32$EOF, R10
                RBRA    _LIC_EOF, Z
                CMP     0, R10
                RBRA    _LIC_ERR, !Z
                MOVE    R9, @R2++
                CMP     R3, R2
                RBRA    _LIC_REST, !Z
                RSUB    LI_NEXTWIN, 1

                ; R4: the rest of the sector, but not beyond the end of file
_LIC_REST       MOVE    R5, R8
                ADD     FAT32$FDH_INDEX, R8
                MOVE    512, R4
                SUB     @R8, R4                 ; R4: rest of the sector
                RBRA    _LIC_PROG, Z
                MOVE    R5, R8
                ADD     FAT32$FDH_SIZE_LO, R8
                MOVE    @R8++, R9               ; R10:R9: file size ..
                MOVE    @R8, R10
                MOVE    R5, R8
                ADD     FAT32$FDH_ACCESS_LO, R8
                SUB     @R8++, R9               ; .. minus the bytes read
                SUBC    @R8, R10
                CMP     0, R10
                RBRA    _LIC_DEV, !Z            ; 64K or more left
                CMP     R9, R4                  ; fewer left than the rest
                RBRA    _LIC_DEV, N             ; of the sector? (R9 > R4: no)
                MOVE    R9, R4
                CMP     0, R4
                RBRA    _LIC_PROG, Z

                ; which device holds the sector?
_LIC_DEV        MOVE    R5, R8
                ADD     FAT32$FDH_DEVICE, R8
                MOVE    @R8, R8
                ADD     FAT32$DEV_BYTE_READ, R8
                MOVE    @R8, R8                 ; R8: its byte read function
                MOVE    HANDLE_DEV, R9          ; the SD card: the function..
                ADD     FAT32$DEV_BYTE_READ, R9 ; ..of the SD card handle
                CMP     @R9, R8
                RBRA    _LIC_SD, Z
                XOR     R4, R4                  ; another device: byte-wise
                RBRA    _LIC_PROG, 1

                ; SD card: the data register of the controller
_LIC_SD         MOVE    R5, R8
                ADD     FAT32$FDH_INDEX, R8
                MOVE    @R8, R9                 ; R9: position in the sector
                MOVE    R4, R6                  ; R6: bytes to copy
                MOVE    IO$SD_DATA_POS, R7
                MOVE    IO$SD_DATA, R10
_LIC_SD_LOOP    MOVE    R9, @R7
                MOVE    @R10, @R2++
                ADD     1, R9
                CMP     R3, R2
                RBRA    _LIC_SD_W, !Z
                RSUB    LI_NEXTWIN, 1
_LIC_SD_W       SUB     1, R6
                RBRA    _LIC_SD_LOOP, !Z
                RBRA    _LIC_ADV, 1

                ; the file handle: R4 more bytes read
_LIC_ADV        MOVE    R5, R8
                ADD     FAT32$FDH_INDEX, R8
                ADD     R4, @R8
                MOVE    R5, R8
                ADD     FAT32$FDH_ACCESS_LO, R8
                ADD     R4, @R8++
                ADDC    0, @R8

                ; progress: the byte of f32_fread plus the R4 copied ones
_LIC_PROG       MOVE    R4, R8
                ADD     1, R8
                RSUB    LI_PROG, 1
                RBRA    _LIC_NEXT, 1

_LIC_EOF        XOR     R8, R8
                RBRA    _LIC_RET, 1
_LIC_ERR        MOVE    R10, R8
_LIC_RET        MOVE    @SP++, R11
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                DECRB
                RET

; LI_NEXTWIN: the window R1 is full: select the next one and start at its
; beginning (R1 and R2 of the caller; R8 is kept)
LI_NEXTWIN      ADD     1, R1
                MOVE    M2M$RAMROM_DATA, R2
                MOVE    R8, @--SP
                MOVE    M2M$RAMROM_4KWIN, R8
                MOVE    R1, @R8
                MOVE    @SP++, R8
                RET
