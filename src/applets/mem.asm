; mem.x65 - Phase 2 Step 9 system utility: mem (print the MEM_INFO 44 summary,
; canvas 10d/10e). Error format per canvas 13a: "mem: msg (errno)".
; Entry (canvas 19): A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con.
; MEM_INFO lands 7 u16 at a bank-0 buffer: +0 slots used, +2 slots free,
; +4 free 1 KB region blocks, +6 next pid, +8 ticks, +10 own rbase, +12 rlen.
; The landing cell lives in DP user area A ($20) so all DATA cells stay
; above the READDIR dirent window.
        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT = 4
IO_WRITE  = 66
MEM_INFO  = 44

MIBUF     = $60                 ; DP user area A, bank-0 landing for MEM_INFO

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
        lda $01                 ; DP flags: bit 0/1 = stdin/stdout nonblocking
        ora #3
        sta $01
        rep #$30

        lda dpbase & $ffff
        clc
        adc #MIBUF
        tax                     ; X = bank-0 abs of the landing cell
        cop #MEM_INFO
        bcc mem_ok
        jmp mem_err
mem_ok:

        ; line 1: "mem: " freeKB " of 1024 KB free" CRLF
        lda #1
        sta wfd & $ffff
        lda #(pfx & $ffff)
        ldx #pfx_len
        jsr wstr
        ldx #MIBUF+4
        lda $00,x               ; free 1 KB blocks
        jsr pr_u16a
        jsr wnum
        lda #(l1 & $ffff)
        ldx #l1_len
        jsr wstr
        ; line 2: "mem: slots " used " used, " free " free CRLF
        lda #(pfx & $ffff)
        ldx #pfx_len
        jsr wstr
        lda #(l2a & $ffff)
        ldx #l2a_len
        jsr wstr
        ldx #MIBUF
        lda $00,x               ; slots used
        jsr pr_u16a
        jsr wnum
        lda #(l2b & $ffff)
        ldx #l2b_len
        jsr wstr
        ldx #MIBUF+2
        lda $00,x               ; slots free
        jsr pr_u16a
        jsr wnum
        lda #(crlf & $ffff)
        ldx #crlf_len
        jsr wstr
        ; line 3: "mem: region base " rbase " len " rlen " KB" CRLF
        lda #(pfx & $ffff)
        ldx #pfx_len
        jsr wstr
        lda #(l3a & $ffff)
        ldx #l3a_len
        jsr wstr
        ldx #MIBUF+10
        lda $00,x               ; own rbase (1 KB blocks)
        jsr pr_u16a
        jsr wnum
        lda #(l3b & $ffff)
        ldx #l3b_len
        jsr wstr
        ldx #MIBUF+12
        lda $00,x               ; own rlen
        jsr pr_u16a
        jsr wnum
        lda #(l3c & $ffff)
        ldx #l3c_len
        jsr wstr
        lda #0
        bra mem_ex
mem_err:
        lda #(em_mi & $ffff)
        ldx #em_mi_len
        jsr errmsg
        lda #1
mem_ex:  cop #PROC_EXIT

; -------------------------------------------------------------------
; wrbuf: write wlen bytes from DP offset wptr to fd wfd; safe against
; partial writes and EAGAIN. C=1 on real error (errno in DP $00).
; -------------------------------------------------------------------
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

; wstr: A = DP offset, X = byte count -> wrbuf
wstr:   sta wptr & $ffff
        stx wlen & $ffff
        jmp wrbuf

; errmsg: A = msg DP off, X = msg len -> "mem: " msg " (" errno ")" CRLF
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

; pr_u16a: A = u16 -> decimal at decbuf, count at declen (calls pr_u16)
pr_u16a: jmp pr_u16

; wnum: emit decbuf[0..declen) to fd 1
wnum:   lda #(decbuf & $ffff)
        ldx declen & $ffff
        jmp wstr

; pr_u16: A = u16 value -> decimal ASCII at decbuf, count at declen
pr_u16: sta tmpv & $ffff
        stz tmpv+2 & $ffff
        stz declen & $ffff
pr32_l: jsr div10
        lda rem & $ffff
        and #$00FF
        clc
        adc #$30
        ldx declen & $ffff
        sep #$20
        sta decbuf & $ffff,x
        rep #$30
        inc declen & $ffff
        lda tmpv & $ffff
        ora tmpv+2 & $ffff
        bne pr32_l
        ldx #0
        ldy declen & $ffff
        dey
        lda declen & $ffff
        lsr a
        sta dig & $ffff
pr32_r: cpx dig & $ffff
        bcs pr32_d
        sep #$20
        lda decbuf & $ffff,x
        pha
        lda decbuf & $ffff,y
        sta decbuf & $ffff,x
        pla
        sta decbuf & $ffff,y
        rep #$30
        inx
        dey
        bra pr32_r
pr32_d: rts

; div10: tmpv(u32) /= 10 -> tmpv = quotient, rem = remainder (shift-subtract)
div10:  stz rem & $ffff
        stz q & $ffff
        stz q+2 & $ffff
        lda #32
        sta dig2 & $ffff
d10_l:  asl tmpv & $ffff
        rol tmpv+2 & $ffff
        rol rem & $ffff
        lda rem & $ffff
        sec
        sbc #10
        bcc d10_z
        sta rem & $ffff
        lda #1
        bra d10_s
d10_z:  lda #0
d10_s:  pha
        asl q & $ffff
        rol q+2 & $ffff
        pla
        beq d10_n
        inc q & $ffff
d10_n:  dec dig2 & $ffff
        bne d10_l
        lda q & $ffff
        sta tmpv & $ffff
        lda q+2 & $ffff
        sta tmpv+2 & $ffff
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
tmpv:   .word 0, 0
rem:    .word 0
q:      .word 0, 0
dig:    .word 0
dig2:   .word 0
declen: .word 0

pfx:    .byte "mem: "
pfx_len = * - pfx
l1:     .byte " of 1024 KB free",13,10
l1_len = * - l1
l2a:    .byte "slots "
l2a_len = * - l2a
l2b:    .byte " used, "
l2b_len = * - l2b
l3a:    .byte "region base "
l3a_len = * - l3a
l3b:    .byte " len "
l3b_len = * - l3b
l3c:    .byte " KB",13,10
l3c_len = * - l3c
crlf:   .byte 13,10
crlf_len = * - crlf
lparen: .byte " ("
lparen_len = * - lparen
rparen: .byte ")",13,10
rparen_len = * - rparen
em_mi:  .byte "mem_info failed"
em_mi_len = * - em_mi
