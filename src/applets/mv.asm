; mv.x65 - Phase 2 Step 8 base utility: mv <src> <dst> (copy via
; IO_OPEN/IO_READ/IO_WRITE/IO_CLOSE, then IO_CTL UNLINK on the source;
; canvas 13a error format "mv: msg (errno)" on fd 1). Entry (canvas 19).
        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT = 4
IO_OPEN   = 60
IO_CLOSE  = 62
IO_READ   = 64
IO_WRITE  = 66
IO_CTL    = 70
CTL_UNLINK = 4
O_RDONLY  = $0001
O_WRONLY  = $0002
O_CREAT   = $0100
O_TRUNC   = $0200
EAGAIN    = 11

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase & $ffff
        stz fd1 & $ffff
        stz fd2 & $ffff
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
        cpy #3                  ; need argv[1] and argv[2]
        bcs cp_args
        lda #(em_us & $ffff)
        ldx #em_us_len
        jsr errmsg
        lda #1
        jmp cp_ex
cp_args: txa
        clc
        adc #2
        tax
        lda $00,x               ; argv[1] DP off
        clc
        adc dpbase & $ffff
        sta srcabs & $ffff
        sta $02                 ; bank-0 path ptr for IO_CTL UNLINK
        lda dpbase+1 & $ffff
        adc #0
        sta $03
        txa
        clc
        adc #2
        tax
        lda $00,x               ; argv[2] DP off
        clc
        adc dpbase & $ffff
        sta dstabs & $ffff
        lda #O_RDONLY
        ldx srcabs & $ffff
        cop #IO_OPEN
        bcs cp_err1
        sta fd1 & $ffff
        lda #O_WRONLY|O_CREAT|O_TRUNC
        ldx dstabs & $ffff
        cop #IO_OPEN
        bcs cp_err2
        sta fd2 & $ffff
cp_loop: lda fd1 & $ffff
        ldx #(buf & $ffff)
        ldy #512
        cop #IO_READ
        bcs cp_err3
        cmp #0
        beq cp_done
        sta wlen & $ffff
        lda #(buf & $ffff)
        sta wptr & $ffff
        lda fd2 & $ffff
        sta wfd & $ffff
        jsr wrbuf
        bcs cp_err3
        bra cp_loop
cp_done: lda fd1 & $ffff
        cop #IO_CLOSE
        lda fd2 & $ffff
        cop #IO_CLOSE
        lda #1                  ; any valid fd
        ldy #CTL_UNLINK
        cop #IO_CTL             ; remove the source
        bcs cp_err3
        lda #0
        jmp cp_ex
cp_err1: lda #(em_src & $ffff)
        ldx #em_src_len
        jsr errmsg
        lda #1
        jmp cp_ex
cp_err2: lda #(em_dst & $ffff)
        ldx #em_dst_len
        jsr errmsg
        lda #1
        jmp cp_ex
cp_err3: lda #(em_io & $ffff)
        ldx #em_io_len
        jsr errmsg
        lda #1
cp_ex:  cop #PROC_EXIT

; wrbuf: write wlen bytes from DP offset wptr to fd wfd (partial/EAGAIN-safe)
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
        cmp #EAGAIN
        rep #$30
        beq wr_l
        sec
        rts
wr_ok:  clc
        rts

wstr:   sta wptr & $ffff
        stx wlen & $ffff
        jmp wrbuf

; errmsg: A = msg DP off, X = len -> "cp: " msg " (" errno ")" CRLF on fd 1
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
buf:    .res 512
decbuf: .res 8
dpbase: .word 0
srcabs: .word 0
dstabs: .word 0
fd1:    .word 0
fd2:    .word 0
wptr:   .word 0
wlen:   .word 0
woff:   .word 0
wfd:    .word 0
mptr:   .word 0
mlen:   .word 0
tmpv:   .word 0
dig:    .word 0
declen: .word 0

pfx:    .byte "mv: "
pfx_len = * - pfx
lparen: .byte " ("
lparen_len = * - lparen
rparen: .byte ")",13,10
rparen_len = * - rparen
em_us:  .byte "usage: mv <src> <dst>"
em_us_len = * - em_us
em_src: .byte "cannot open source"
em_src_len = * - em_src
em_dst: .byte "cannot create dest"
em_dst_len = * - em_dst
em_io:  .byte "i/o error"
em_io_len = * - em_io
