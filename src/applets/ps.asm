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
PROC_STAT  = 48

MIBUF      = $60                 ; DP user area A, bank-0 landing for MEM_INFO
STATBUF    = $70                 ; DP user area A, 16 B record from PROC_STAT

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
        bcc ps_mi_ok
        jmp ps_err
ps_mi_ok:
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
        ; per-slot lines: "  pid <pid> ppid <ppid> st <ST> <name>" CRLF
        lda #0
        sta slot & $ffff
ps_l:   lda slot & $ffff
        cmp #32
        bcc ps_l2
        jmp ps_done
ps_l2:
        lda dpbase & $ffff
        clc
        adc #STATBUF
        tax
        lda slot & $ffff
        cop #PROC_STAT
        bcc ps_have
        jmp ps_next
ps_have:
        ldx #STATBUF
        lda $00,x               ; state
        and #$00FF
        bne ps_live
        jmp ps_next             ; S_NEW: free slot
ps_live:
        lda #1
        sta wfd & $ffff
        lda #(l3a & $ffff)
        ldx #l3a_len
        jsr wstr
        ldx #STATBUF+2
        lda $00,x               ; pid
        jsr pr_u16
        jsr wnum
        lda #(l3b & $ffff)
        ldx #l3b_len
        jsr wstr
        ldx #STATBUF+4
        lda $00,x               ; ppid
        jsr pr_u16
        jsr wnum
        lda #(l3c & $ffff)
        ldx #l3c_len
        jsr wstr
        ldx #STATBUF
        lda $00,x
        and #$00FF
        cmp #5
        bcc ps_stok
        lda #0
ps_stok: asl a
        tax
        lda sttab & $ffff,x
        ldx #3
        jsr wstr
        lda #(l3d & $ffff)
        ldx #l3d_len
        jsr wstr
        ; name: copy from STATBUF+6 (dp,X) into decbuf up to NUL/8, print it
        ldx #STATBUF+6
        ldy #0
ps_nc:  cpy #8
        bcs ps_ncd
        lda $00,x
        sep #$20
        sta decbuf & $ffff,y
        rep #$30
        and #$00FF
        beq ps_ncd
        inx
        iny
        bra ps_nc
ps_ncd: cpy #0
        bne ps_npr
        lda #(dash & $ffff)
        ldx #dash_len
        jsr wstr
        bra ps_ncr
ps_npr: tya
        tax
        lda #(decbuf & $ffff)
        jsr wstr
ps_ncr:  lda #(crlf & $ffff)
        ldx #crlf_len
        jsr wstr
ps_next: inc slot & $ffff
        jmp ps_l
ps_done:
        lda #0
        jmp ps_ex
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
slot:   .word 0

sttab:  .word st_s0 & $ffff, st_s1 & $ffff, st_s2 & $ffff, st_s3 & $ffff, st_s4 & $ffff
st_s0:  .byte "NEW"
st_s1:  .byte "RDY"
st_s2:  .byte "RUN"
st_s3:  .byte "WAI"
st_s4:  .byte "DEA"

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
l3a:    .byte "  pid "
l3a_len = * - l3a
l3b:    .byte " ppid "
l3b_len = * - l3b
l3c:    .byte " st "
l3c_len = * - l3c
l3d:    .byte " "
l3d_len = * - l3d
dash:   .byte "-"
dash_len = * - dash
