; wc.x65 - Phase 2 Step 4 utility: wc (lines/words/bytes from stdin,
; chunked 512 B reads, u32 counters, decimal print to stdout)
; Entry (canvas 19): A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con.
        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT = 4
PROC_YIELD= 6
IO_READ   = 64
IO_WRITE  = 66
EAGAIN    = 11

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase & $ffff
        sep #$20
        lda $01                 ; DP flags: bit 0 = stdin nonblocking (poll EAGAIN)
        ora #1
        sta $01
        rep #$30
        lda #0                  ; nl/nw/nb = 0 (u32), iwn = 0
        sta nl & $ffff
        sta nl+2 & $ffff
        sta nw & $ffff
        sta nw+2 & $ffff
        sta nb & $ffff
        sta nb+2 & $ffff
        sta iwn & $ffff
wc_l:   lda #0                  ; fd 0 = stdin
        ldx #(buf & $ffff)
        ldy #512
        cop #IO_READ
        bcc wc_rd
        sep #$20
        lda $00                 ; errno (error returns carry A=garbage; errno in DP $00)
        cmp #EAGAIN
        rep #$30
        beq wc_l                ; busy-retry: tick preempts, peer drains/closes pipe
        jmp wc_err
wc_rd:  cmp #0
        beq wc_done
        sta rlen & $ffff
        lda nb & $ffff          ; nb += rlen (u32)
        clc
        adc rlen & $ffff
        sta nb & $ffff
        lda nb+2 & $ffff
        adc #0
        sta nb+2 & $ffff
        lda #(buf & $ffff)      ; ptr ($18/$19) = 16-bit bank offset of buf
        sta $18
        ldy #0                  ; scan buf[0..rlen)
wc_s:   cpy rlen & $ffff
        bcs wc_n
        sep #$20
        lda ($18),y             ; buf[y]: (dp),y is DBR-relative, y 16-bit
        cmp #10
        beq wc_nl
        cmp #13
        beq wc_ws
        cmp #' '
        beq wc_ws
        cmp #9
        beq wc_ws
        lda iwn & $ffff         ; non-ws byte: word start?
        bne wc_c
        rep #$30
        inc nw & $ffff          ; nw++ (u32)
        bne wc_wd
        inc nw+2 & $ffff
wc_wd:  sep #$20
        lda #1
        sta iwn & $ffff
        bra wc_c
wc_ws:  sep #$20
        lda #0                  ; whitespace ends a word
        sta iwn & $ffff
        bra wc_c
wc_nl:  rep #$30
        inc nl & $ffff          ; nl++ (u32)
        bne wc_nd
        inc nl+2 & $ffff
wc_nd:  sep #$20
        lda #0
        sta iwn & $ffff
wc_c:   rep #$30
        iny
        bra wc_s
wc_n:   jmp wc_l
wc_done:
        ; print "<nl> <nw> <nb>\r\n" to fd 1
        lda #0
        sta ocur & $ffff        ; output cursor
        lda #(nl & $ffff)
        jsr pr_u32
        lda #' '
        jsr putc_o
        lda #(nw & $ffff)
        jsr pr_u32
        lda #' '
        jsr putc_o
        lda #(nb & $ffff)
        jsr pr_u32
        lda #13
        jsr putc_o
        lda #10
        jsr putc_o
        lda #1
        ldx #(out & $ffff)
        ldy ocur & $ffff
        cop #IO_WRITE
        lda #0
        bra wc_ex
wc_err: lda #1
wc_ex:  cop #PROC_EXIT

; pr_u32: A = 16-bit offset (in DBR bank) of a u32 cell; append decimal to out
pr_u32: sta $18                 ; ptr = A (16-bit offset; (dp),y is DBR-relative)
        ldy #0
        lda ($18),y
        sta val & $ffff
        ldy #2
        lda ($18),y
        sta val+2 & $ffff
        lda #0
        sta ndig & $ffff
pr_l:   jsr div10               ; val = val/10, rem = val%10
        lda rem & $ffff
        clc
        adc #'0'
        ldx ndig & $ffff
        sep #$20
        sta dig & $ffff,x
        rep #$30
        inc ndig & $ffff
        lda val & $ffff
        ora val+2 & $ffff
        bne pr_l
        lda ndig & $ffff
        beq pr_z
pr_p:   dec ndig & $ffff
        ldx ndig & $ffff
        sep #$20
        lda dig & $ffff,x
        rep #$30
        jsr putc_o
        lda ndig & $ffff
        bne pr_p
        rts
pr_z:   lda #'0'
        jsr putc_o
        rts

; div10: u32 at val -> quotient in val, remainder in rem (16-bit mode)
div10:  lda #0
        sta rem & $ffff
        sta q & $ffff
        sta q+2 & $ffff
        ldx #32
d10_l:  asl val & $ffff
        rol val+2 & $ffff
        rol rem & $ffff
        asl q & $ffff
        rol q+2 & $ffff
        lda rem & $ffff
        cmp #10
        bcc d10_s
        sec
        sbc #10
        sta rem & $ffff
        inc q & $ffff
d10_s:  dex
        bne d10_l
        lda q & $ffff
        sta val & $ffff
        lda q+2 & $ffff
        sta val+2 & $ffff
        rts

; putc_o: A = byte, append to out buffer (callers in 16-bit mode)
putc_o: pha                     ; 16-bit push
        ldx ocur & $ffff
        pla                     ; 16-bit pull (balanced); A = byte
        sep #$20
        sta out & $ffff,x       ; 8-bit store, DBR-relative absolute indexed
        rep #$30
        inc ocur & $ffff
        rts

        .segment "DATA"
dpbase: .word 0
nl:     .res 4
nw:     .res 4
nb:     .res 4
iwn:    .word 0
rlen:   .word 0
valp:   .word 0
val:    .res 4
rem:    .word 0
q:      .res 4
ndig:   .word 0
ocur:   .word 0
dig:    .res 12
out:    .res 40
buf:    .res 512
