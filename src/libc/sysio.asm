; cc816 file descriptor calls. Arguments are pushed left-to-right.
        .setcpu "65816"
        .p816
        .smart on
        .segment "CODE"
        .include "syscalls.inc"
        .global __sclose, __sread, __swrite, __sseek, __sdup, __spipe, __serrno, __snonblock

__serrno:
        sep #$20
        lda $00
        rep #$30
        and #$00ff
        rts

__snonblock:
        lda 3,s
        and #3
        sta $02
        sep #$20
        lda $01
        and #3
        sta $04
        lda $01
        and #$fc
        ora $02
        sta $01
        lda $04
        rep #$30
        and #$00ff
        rts

__sclose:
        lda 3,s
        cop #IO_CLOSE
        bcc sclose_ok
        jmp io_error
sclose_ok:
        lda #0
        rts

__sread:
        lda 5,s
        cmp #$c000
        bcc sread_image
        and #$7fff
        tax
        lda 3,s
        tay
        phb
        sep #$20
        lda #0
        pha
        plb
        rep #$30
        lda 8,s
        cop #IO_READ
        tax
        plb
        txa
        bcs io_error
        rts
sread_image:
        lda 3,s
        tay
        lda 5,s
        tax
        lda 7,s
        cop #IO_READ
        bcs io_error
        rts

__swrite:
        lda 5,s
        cmp #$c000
        bcc swrite_image
        and #$7fff
        tax
        lda 3,s
        tay
        phb
        sep #$20
        lda #0
        pha
        plb
        rep #$30
        lda 8,s
        cop #IO_WRITE
        tax
        plb
        txa
        bcs io_error
        rts
swrite_image:
        lda 3,s
        tay
        lda 5,s
        tax
        lda 7,s
        cop #IO_WRITE
        bcs io_error
        rts

; Absolute u32 position is supplied as separate low and high words.
__sseek:
        lda 3,s
        tay
        lda 5,s
        tax
        lda 7,s
        cop #IO_SEEK
        bcs io_error
        lda #0
        rts

__sdup:
        lda 3,s
        tax
        lda 5,s
        cop #IO_DUP
        bcs io_error
        rts

__spipe:
        cop #IO_PIPE
        bcs io_error
        sta $02
        lda 3,s
        tax
        lda $02
        sta d:$0000,x
        inx
        inx
        tya
        sta d:$0000,x
        lda #0
        rts

io_error:
        lda #$ffff
        rts
