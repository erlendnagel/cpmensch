; cc816 directory and descriptor-control calls.
        .setcpu "65816"
        .p816
        .smart on
        .segment "CODE"
        .include "syscalls.inc"
        .include "farcalls.inc"
        FFAR
        .global __sctl, __sreaddir, __sstat, __sgetwd

__sctl:
        lda SA3,s
        tay
        lda SA5,s
        cop #IO_CTL
        bcs ctl_error
        FRET
ctl_error:
        jmp dir_error

; A directory entry is 32 bytes; EOF leaves the destination unchanged.
__sreaddir:
        lda SA5,s
        ldy #3
        cop #IO_CTL
        bcs sreaddir_error
        cmp #0
        beq dir_done
        sta $02
        lda SA3,s
        tay
        tdc
        clc
        adc #8
        tax
        lda #32
        sta $04
dir_copy:
        sep #$20
        lda a:$0000,x
        sta $0000,y
        rep #$30
        inx
        iny
        dec $04
        bne dir_copy
        lda $02
dir_done:
        FRET
sreaddir_error:
        jmp dir_error

__sstat:
        lda SA5,s
        ldy #10
        cop #IO_CTL
        bcs sstat_error
        sta $02
        lda SA3,s
        tay
        tdc
        clc
        adc #8
        tax
        lda #12
        sta $04
stat_copy:
        sep #$20
        lda a:$0000,x
        sta $0000,y
        rep #$30
        inx
        iny
        dec $04
        bne stat_copy
        lda $02
        FRET
sstat_error:
        jmp dir_error

; IO_GETWD writes to bank zero; copy its result back into the image bank.
__sgetwd:
        tsc
        sec
        sbc #128
        tcs
        clc
        adc #128
        tax
        sep #$20
        lda #0
        sta a:$0000,x
        rep #$30
        tsc
        inc a
        tax
        cop #IO_GETWD
        bcs cwd_error
        sta $02
        lda SA131,s
        tay
        tsc
        inc a
        tax
cwd_copy:
        sep #$20
        lda a:$0000,x
        sta $0000,y
        cmp #0
        rep #$30
        beq cwd_done
        inx
        iny
        bra cwd_copy
cwd_done:
        lda $02
        bra cwd_return
cwd_error:
        lda #$ffff
cwd_return:
        tax
        tsc
        clc
        adc #128
        tcs
        txa
        FRET
dir_error:
        lda #$ffff
        FRET
