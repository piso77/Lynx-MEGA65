; stubboot.s: a stub boot ROM for the xsim test bench of Lynx for MEGA65 (simulation only).
;
; It is NOT the Atari Lynx boot ROM: that one is copyrighted, it is never part of this
; repository and never downloaded; on the hardware the user supplies /lynx/lynxboot.img.
; This stub (512 bytes at $FE00-$FFFF) does what the real boot ROM does for a cartridge that
; cc65 built for its lynx target: it selects cartridge block 0, skips the encrypted
; first-stage loader (the block count byte $FF and 51 encrypted bytes) and runs the plaintext
; of that loader, as cc65 documents it in libsrc/lynx/bootldr.s, from $0200. That loader reads
; the second-stage loader from the cartridge into $FB68 and jumps there. The stub cannot
; decrypt: it only starts cartridges whose first 8 bytes are those of cc65's encrypted loader
; and stops in a loop for anything else (the real ROM shows "insert game" then).
;
; Build: CORE/sim/lynxtest/build.sh (cc65 ca65 + ld65, stubboot.cfg).

        .setcpu "65SC02"

IODIR   = $FD8A
IODAT   = $FD8B
SYSCTL1 = $FD87
RCART0  = $FCB2
MAPCTL  = $FFF9
GCOLMAP = $FDA0
SERCTL  = $FD8C
EXE     = $FB68

        .segment "ROM"
reset:  sei
        cld
        ldx     #$FF
        txs
        lda     #$1A            ; cartridge address data and strobe lines are outputs
        sta     IODIR
        lda     #0
        jsr     selblock        ; cartridge block 0, byte 0
        ldx     #0
@sig:   lda     RCART0          ; the first 8 bytes must be those of cc65
        cmp     sig,x
        bne     fail
        inx
        cpx     #8
        bne     @sig
@skip:  lda     RCART0          ; skip the rest of the 52 bytes
        inx
        cpx     #52
        bne     @skip
        ldx     #plain_end - plain - 1
@copy:  lda     plain_rom,x     ; the plaintext first-stage loader to $0200
        sta     $0200,x
        dex
        bpl     @copy
        jmp     $0200
fail:   bra     fail

; select cartridge block A: shift its 8 bits into the block address latch, MSB first (as
; lynxblock of cc65 libsrc/lynx/lynx-cart.s, with its __iodat value $1B)
selblock:
        ldy     #$18            ; IODAT with address data 0
        ldx     #$1A            ; IODAT with address data 1, SYSCTL1 with power on
        sec                     ; end marker: A is 0 after 8 shifts
        bra     @2
@0:     bcc     @1
        stx     IODAT
        clc
@1:     inx                     ; strobe high
        stx     SYSCTL1
        dex                     ; strobe low
@2:     stx     SYSCTL1
        rol
        sty     IODAT
        bne     @0
        lda     #$1B
        sta     IODAT
        rts

sig:    .byte   $ff, $b6, $bb, $82, $d5, $9f, $48, $cf

; the plaintext of cc65's first-stage loader (libsrc/lynx/bootldr.s), runs at $0200
plain_rom:
        .org    $0200
plain:  stz     MAPCTL          ; 1. Mikey and Suzy in memory
        ldy     #31             ; 2. clear the palette
        lda     #0
@nextc: sta     GCOLMAP,y
        dey
        bpl     @nextc
        lda     #4              ; 3. ComLynx open collector
        sta     SERCTL
        lda     #$1a            ; 4. AUDIN and the cartridge lines as outputs
        sta     IODIR
        lda     #$0B            ; 5. AUDIN low
        sta     $1a
        sta     IODAT
        ldx     #0              ; 6. the second-stage loader (151 bytes) to EXE
        ldy     #$97
@rloop: lda     RCART0
        sta     EXE,x
        inx
        dey
        bne     @rloop
        jmp     EXE             ; 7. run it
plain_end:
        .reloc

nmi_irq:
        rti

; The core does not fetch the reset vector: after a reset its CPU starts at $FF80 (cpu.vhd,
; PC <= x"FF80"), where the reset vector of the real boot ROM points.
        .segment "ENTRY"
        jmp     reset

        .segment "VECTORS"
        .word   nmi_irq, reset, nmi_irq
