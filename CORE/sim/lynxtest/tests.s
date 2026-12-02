; tests.s: the assembly parts of the Lynx for MEGA65 test cartridge (see lynxtest.c)
;
;   unsigned char cpu_test(void)             0 = pass, else the number of the failed step
;   unsigned char cart_sig(void)             0 = pass, else 1: the first 4 bytes of blocks 16..255
;   unsigned char __fastcall__ cart_full(unsigned char block)
;                                            0 = pass, else 1: all 2048 bytes of the block
;
; Cartridge data (make_cart.py): from block 16 on, byte i (0..2047) of block b is
; (i + b + (i >> 8) * $3B) & $FF.

        .setcpu "65SC02"
        .export _cpu_test, _cart_sig, _cart_full
        .importzp __iodat, tmp1, tmp2, tmp3, ptr1

IODAT   = $FD8B
SYSCTL1 = $FD87
RCART0  = $FCB2

        .code

; ---------------------------------------------------------------------------------------- CPU
_cpu_test:
        ; 1: binary ADC, overflow and negative
        lda     #1
        sta     tmp2            ; tmp2: the step, the result on a failure
        cld
        clc
        lda     #$7F
        adc     #$01
        bvc     @fail
        bpl     @fail
        bcs     @fail
        cmp     #$80
        bne     @fail
        ; 2: binary ADC carry out, zero
        inc     tmp2
        clc
        lda     #$FF
        adc     #$01
        bcc     @fail
        bne     @fail
        ; 3: SBC with borrow
        inc     tmp2
        sec
        lda     #$10
        sbc     #$11
        bcs     @fail
        cmp     #$FF
        bne     @fail
        ; 4: decimal ADC
        inc     tmp2
        sed
        clc
        lda     #$19
        adc     #$28
        cld
        cmp     #$47
        bne     @fail
        ; 5: decimal ADC with carry out
        inc     tmp2
        sed
        clc
        lda     #$99
        adc     #$01
        cld
        bcc     @fail
        cmp     #$00
        bne     @fail
        bra     @step6
@fail:  lda     tmp2
        ldx     #0
        rts
@step6: ; 6: STZ, TSB, TRB
        inc     tmp2
        lda     #$FF
        sta     tmp1
        stz     tmp1
        lda     tmp1
        bne     @fail
        lda     #$0C
        sta     tmp1
        lda     #$03
        tsb     tmp1            ; Z: ($03 & $0C) = 0
        bne     @fail
        lda     tmp1
        cmp     #$0F
        bne     @fail
        lda     #$05
        trb     tmp1            ; tmp1 = $0A, Z: ($05 & $0F) != 0
        beq     @fail
        lda     tmp1
        cmp     #$0A
        bne     @fail
        ; 7: PHX/PLY, INC A, BIT #imm, BRA
        inc     tmp2
        ldx     #$5A
        phx
        ply
        cpy     #$5A
        bne     @fail
        lda     #$FE
        ina
        ina
        bne     @fail
        lda     #$80
        bit     #$7F            ; Z = 1
        bne     @fail
        bra     @ok7
        bra     @fail
@ok7:   ; 8: (zp) indirect and JMP (abs,X)
        inc     tmp2
        lda     #<cpu_data
        sta     ptr1
        lda     #>cpu_data
        sta     ptr1+1
        lda     (ptr1)
        cmp     #$A5
        bne     @fail
        ldx     #2
        jmp     (cpu_jt,x)
cpu_jt8:
        lda     #8
        ldx     #0
        rts
cpu_jt0:
        lda     #0
        ldx     #0
        rts

        .rodata
cpu_data:
        .byte   $A5
cpu_jt: .word   cpu_jt8, cpu_jt0

        .code

; ---------------------------------------------------------------------------------- cartridge
; select cartridge block A (cc65 lynxblock, libsrc/lynx/lynx-cart.s); the byte counter starts
; at 0
selblock:
        pha
        lda     __iodat
        and     #$fc
        tay
        ora     #2
        tax
        pla
        sec
        bra     @2
@0:     bcc     @1
        stx     IODAT
        clc
@1:     inx
        stx     SYSCTL1
        dex
@2:     stx     SYSCTL1
        rol
        sty     IODAT
        bne     @0
        lda     __iodat
        sta     IODAT
        rts

_cart_sig:
        lda     #16
        sta     tmp2            ; tmp2: block
@blk:   lda     tmp2
        jsr     selblock
        lda     tmp2
        sta     tmp1            ; tmp1: expected byte, (i + b) for i = 0..3
        ldx     #4
@byte:  lda     RCART0
        cmp     tmp1
        bne     @bad
        inc     tmp1
        dex
        bne     @byte
        inc     tmp2
        bne     @blk            ; up to block 255
        lda     #0
        ldx     #0
        rts
@bad:   lda     #1
        ldx     #0
        rts

_cart_full:
        sta     tmp1            ; tmp1: expected byte, starts at b
        jsr     selblock
        lda     #8
        sta     tmp3            ; tmp3: 8 pages of 256 bytes
        ldx     #0
@loop:  lda     RCART0
        cmp     tmp1
        bne     @bad
        inc     tmp1
        inx
        bne     @loop
        lda     tmp1            ; the next page: + $3B
        clc
        adc     #$3B
        sta     tmp1
        dec     tmp3
        bne     @loop
        lda     #0
        ldx     #0
        rts
@bad:   lda     #1
        ldx     #0
        rts
