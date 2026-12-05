; ps.x65 - Phase 2 Step 9 system utility: ps (list live tasks, canvas 13/10d).
; Live-task truth is MEM_INFO 44 (slot counts; the kernel exposes no per-task
; enumeration in v1) plus PROC_GETPID 12 for the caller's own identity.
; Error format per canvas 13a: "ps: msg (errno)".
; Entry (canvas 19): A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con.
        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT  = 4
PROC_GETPID = 12
IO_WRITE   = 66
MEM_INFO   = 44

MIBUF      = $60                 ; DP user area A, bank-0 landing for MEM_INFO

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

        lda dpbase & $ffff
        clc
        adc #MIBUF
        tax
        cop #MEM_INFO
        bcs ps_err
        cop #PROC_GETPID         ; A = pid, Y = ppid -- save before any other COP
        sta mypid & $ffff
        tya
        sta myppid & $ffff

        ; line 1: "ps: " used " tasks live, " free " slots free" CRLF
        lda #1
        sta wfd & $ffff
        lda #(pfx & $ffff)
        ldx #pfx_len
        jsr wstr
        ldx #MIBUF
        lda $00,x               ; slots used = live tasks
        jsr pr_u16
        jsr wnum
        lda #(l1a & $ffff)
        ldx #l1a_len
        jsr wstr
        ldx #MIBUF+2
        lda $00,x               ; slots free
        jsr pr_u16
        jsr wnum
        lda #(l1b & $ffff)
        ldx #l1b_len
        jsr wstr
        ; line 2: "ps: pid " pid " ppid " ppid CRLF
        lda #(pfx & $ffff)
        ldx #pfx_len
        jsr wstr
        lda #(l2a & $ffff)
        ldx #l2a_len
        jsr wstr
        lda mypid & $ffff
        jsr pr_u16
        jsr wnum
        lda #(l2b & $ffff)
        ldx #l2b_len
        jsr wstr
        lda myppid & $ffff
        jsr pr_u16
        jsr wnum
        lda #(crlf & $ffff)
        ldx #crlf_len
        jsr wstr
        lda #0
        bra ps_ex
ps_err:
        lda #(em_mi & $ffff)
        ldx #em_mi_len
        jsr errmsg
        lda #1
ps_ex:  cop #PROC_EXIT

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
        cmp #11
        rep #$30
        beq wr_l
        sec
        rts
wr_ok:  clc
        rts

wstr:   sta wptr & $ffff
        stx wlen & $ffff
        jmp wrbuf

wnum:   lda #(decbuf & $ffff)
        ldx declen & $ffff
        jmp wstr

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
mypid:  .word 0
myppid: .word 0

pfx:    .byte "ps: "
pfx_len = * - pfx
l1a:    .byte " tasks live, "
l1a_len = * - l1a
l1b:    .byte " slots free",13,10
l1b_len = * - l1b
l2a:    .byte "pid "
l2a_len = * - l2a
l2b:    .byte " ppid "
l2b_len = * - l2b
crlf:   .byte 13,10
crlf_len = * - crlf
lparen: .byte " ("
lparen_len = * - lparen
rparen: .byte ")",13,10
rparen_len = * - rparen
em_mi:  .byte "mem_info failed"
em_mi_len = * - em_mi
