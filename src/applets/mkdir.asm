; mkdir.x65 - Phase 2 Step 8 base utility: rm <path> (unlink; canvas 13a error
; format "rm: msg (errno)" on fd 1). Entry (canvas 19): A=0, X=argv DP off,
; Y=argc. IO_CTL MKDIR (5) takes the path as a bank-0 pointer in DP $02.
        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT = 4
IO_WRITE  = 66
IO_CTL    = 70
CTL_MKDIR = 5

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase & $ffff
        stz wptr & $ffff
        stz wlen & $ffff
        stz woff & $ffff
        stz wfd & $ffff
        stz mptr & $ffff
        stz mlen & $ffff
        stz tmpv & $ffff
        stz dig & $ffff
        stz declen & $ffff
        sep #$20
        lda $01
        ora #3
        sta $01
        rep #$30
        cpy #2
        bcc rm_usage
        txa
        clc
        adc #2
        tax
        lda $00,x               ; argv[1] DP offset
        clc
        adc dpbase & $ffff
        sta $02                 ; bank-0 path pointer for IO_CTL
        lda dpbase+1 & $ffff
        adc #0
        sta $03
        lda #1                  ; any valid fd (console)
        ldy #CTL_MKDIR
        cop #IO_CTL
        bcc rm_ok
        sep #$20
        lda $00                 ; errno
        rep #$30
        cmp #2                  ; ENOENT -> "no such file"
        bne rm_e1
        lda #(em_ns & $ffff)
        ldx #em_ns_len
        jsr errmsg
        bra rm_x1
rm_e1:  lda #(em_mk & $ffff)
        ldx #em_mk_len
        jsr errmsg
rm_x1:  lda #1
        bra rm_ex
rm_usage:
        lda #(em_us & $ffff)
        ldx #em_us_len
        jsr errmsg
        lda #1
        bra rm_ex
rm_ok:  lda #0
rm_ex:  cop #PROC_EXIT

wrbuf:  stz woff & $ffff
wr_l:   lda wlen & $ffff
        sec
        sbc woff & $ffff
        beq wr_ok
        tay
        ldx wptr & $ffff
        txa
        clc
        adc woff & $ffff
        tax
        lda wfd & $ffff
        cop #IO_WRITE
        bcs wr_err
        cmp #0
        beq wr_ok
        clc
        adc woff & $ffff
        sta woff & $ffff
        bra wr_l
wr_err: sep #$20
        lda $00
        cmp #11                 ; EAGAIN
        rep #$30
        beq wr_l
        sec
        rts
wr_ok:  clc
        rts

wstr:   sta wptr & $ffff
        stx wlen & $ffff
        jmp wrbuf

errmsg: sta mptr & $ffff
        stx mlen & $ffff
        sep #$20
        lda $00
        rep #$30
        and #$00ff
        jsr pr_u16
        lda #1
        sta wfd & $ffff
        lda #(pfx & $ffff)
        ldx #pfx_len
        jsr wstr
        lda mptr & $ffff
        ldx mlen & $ffff
        jsr wstr
        lda #(lparen & $ffff)
        ldx #lparen_len
        jsr wstr
        lda #(decbuf & $ffff)
        ldx declen & $ffff
        jsr wstr
        lda #(rparen & $ffff)
        ldx #rparen_len
        jsr wstr
        rts

pr_u16: sta tmpv & $ffff
        stz declen & $ffff
        stz dig & $ffff
pr_l:   lda tmpv & $ffff
        cmp #10
        bcc pr_last
        sec
        sbc #10
        sta tmpv & $ffff
        inc dig & $ffff
        bra pr_l
pr_last:lda dig & $ffff
        beq pr_z
        clc
        adc #$30
        ldx declen & $ffff
        sta decbuf & $ffff,x
        inc declen & $ffff
pr_z:   lda tmpv & $ffff
        clc
        adc #$30
        ldx declen & $ffff
        sta decbuf & $ffff,x
        inc declen & $ffff
        rts

        .segment "DATA"
decbuf: .res 8
dpbase: .word 0
wptr:   .word 0
wlen:   .word 0
woff:   .word 0
wfd:    .word 0
mptr:   .word 0
mlen:   .word 0
tmpv:   .word 0
dig:    .word 0
declen: .word 0

pfx:    .byte "mkdir: "
pfx_len = * - pfx
lparen: .byte " ("
lparen_len = * - lparen
rparen: .byte ")",13,10
rparen_len = * - rparen
em_ns:  .byte "no such file"
em_ns_len = * - em_ns
em_mk:  .byte "mkdir failed"
em_mk_len = * - em_mk
em_us:  .byte "usage: mkdir <path>"
em_us_len = * - em_us
