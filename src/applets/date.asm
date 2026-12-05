; date.x65 - Phase 2 Step 9 system utility: date (read /dev/rtc, print the
; wall clock as Y-M-D H:M:S, canvas 24: u32 epoch seconds since
; 2000-01-01T00:00:00, kernel software clock). Error format per canvas 13a.
; Entry (canvas 19): A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con.
        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT = 4
IO_OPEN   = 60
IO_CLOSE  = 62
IO_READ   = 64
IO_WRITE  = 66
O_RDONLY  = $0001

PATHDP    = $20                 ; DP user area A: path copy for IO_OPEN (bank-0)

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase & $ffff
        stz fd & $ffff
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

        sep #$20
        ldx #0
dt_pc:  lda rtcpath & $ffff,x
        sta PATHDP,x
        beq dt_pd
        inx
        bra dt_pc
dt_pd:  rep #$30
        lda dpbase & $ffff
        clc
        adc #PATHDP
        tax                     ; X = bank-0 abs path
        lda #O_RDONLY
        cop #IO_OPEN
        bcc dt_opened
        jmp dt_open_err
dt_opened:
        sta fd & $ffff
        lda fd & $ffff
        ldx #(secs & $ffff)
        ldy #4
        cop #IO_READ
        bcc dt_rdok
        jmp dt_rd_err
dt_rdok:
        cmp #4
        bcc dt_rderr
        jmp dt_have
dt_rderr:
dt_rd_err:
        lda #(em_rd & $ffff)
        ldx #em_rd_len
        jsr errmsg
        lda #1
        jmp dt_ex

; ---- break secs (u32 LE at secs) into date/time cells ----
; setd: d32 <- secs cell pair helper via explicit copies at each site.
dt_have:
        ; days = secs / 86400, sod = secs % 86400
        lda secs & $ffff
        sta d32 & $ffff
        lda secs+2 & $ffff
        sta d32+2 & $ffff
        lda #$5180
        sta v32 & $ffff
        lda #$0001
        sta v32+2 & $ffff
        jsr divmod
        lda q32 & $ffff
        sta days & $ffff
        lda q32+2 & $ffff
        sta days+2 & $ffff
        lda r32 & $ffff
        sta sod & $ffff
        lda r32+2 & $ffff
        sta sod+2 & $ffff
        ; hh = sod / 3600, sod %= 3600
        lda sod & $ffff
        sta d32 & $ffff
        lda sod+2 & $ffff
        sta d32+2 & $ffff
        lda #<3600
        sta v32 & $ffff
        lda #>3600
        sta v32+2 & $ffff
        jsr divmod
        lda q32 & $ffff
        sta hh & $ffff
        lda r32 & $ffff
        sta sod & $ffff
        lda r32+2 & $ffff
        sta sod+2 & $ffff
        ; mm = sod / 60, ss = sod % 60
        lda sod & $ffff
        sta d32 & $ffff
        lda sod+2 & $ffff
        sta d32+2 & $ffff
        lda #60
        sta v32 & $ffff
        stz v32+2 & $ffff
        jsr divmod
        lda q32 & $ffff
        sta mm & $ffff
        lda r32 & $ffff
        sta ss & $ffff
        ; ---- civil from days: loop-based (year/month tables) ----
        ; yy = 2000; while days >= days_in_year(yy): days -= dy; yy++
        lda #2000
        sta yy & $ffff
        stz yy+2 & $ffff
civ_y:  ; d32 = days remaining, v32 = days in year yy
        lda days & $ffff
        sta d32 & $ffff
        lda days+2 & $ffff
        sta d32+2 & $ffff
        jsr days_in_year        ; v32 = days in year yy
        ; if d32 < v32: done
        lda d32+2 & $ffff
        cmp v32+2 & $ffff
        bcc civ_yd
        bne civ_yn
        lda d32 & $ffff
        cmp v32 & $ffff
        bcc civ_yd
civ_yn: ; days -= v32; yy++
        lda days & $ffff
        sec
        sbc v32 & $ffff
        sta days & $ffff
        lda days+2 & $ffff
        sbc v32+2 & $ffff
        sta days+2 & $ffff
        inc yy & $ffff
        bne civ_y
        inc yy+2 & $ffff
        bra civ_y
civ_yd: ; month: mp=1.. ; while days >= days_in_month(yy,mp): days-=dim; mp++
        lda #1
        sta mp & $ffff
civ_m:  lda days & $ffff
        sta d32 & $ffff
        lda days+2 & $ffff
        sta d32+2 & $ffff
        jsr days_in_month       ; v32 = days in month mp of year yy
        lda d32+2 & $ffff
        cmp v32+2 & $ffff
        bcc civ_md
        bne civ_mn
        lda d32 & $ffff
        cmp v32 & $ffff
        bcc civ_md
civ_mn: lda days & $ffff
        sec
        sbc v32 & $ffff
        sta days & $ffff
        lda days+2 & $ffff
        sbc v32+2 & $ffff
        sta days+2 & $ffff
        inc mp & $ffff
        lda mp & $ffff
        cmp #13
        bcc civ_m
civ_md: ; dd = days + 1
        lda days & $ffff
        clc
        adc #1
        sta dd & $ffff
        lda days+2 & $ffff
        adc #0
        sta dd+2 & $ffff
        ; mm2 = mp
        lda mp & $ffff
        sta mm2 & $ffff
dt_pr:  ; ---- print "date: YYYY-M-D H:M:S" CRLF ----
        rep #$30
        lda #(pfx & $ffff)
        ldx #pfx_len
        jsr wstr
        lda yy & $ffff
        ldy yy+2 & $ffff
        jsr pr_u32
        jsr wnum
        lda #(dash & $ffff)
        ldx #dash_len
        jsr wstr
        lda mm2 & $ffff
        ldy #0
        jsr pr_u32
        jsr wnum
        lda #(dash & $ffff)
        ldx #dash_len
        jsr wstr
        lda dd & $ffff
        ldy #0
        jsr pr_u32
        jsr wnum
        lda #(spc & $ffff)
        ldx #spc_len
        jsr wstr
        lda hh & $ffff
        ldy #0
        jsr pr_u32
        jsr wnum
        lda #(colon & $ffff)
        ldx #colon_len
        jsr wstr
        lda mm & $ffff
        ldy #0
        jsr pr_u32
        jsr wnum
        lda #(colon & $ffff)
        ldx #colon_len
        jsr wstr
        lda ss & $ffff
        ldy #0
        jsr pr_u32
        jsr wnum
        lda #(crlf & $ffff)
        ldx #crlf_len
        jsr wstr
        lda fd & $ffff
        cop #IO_CLOSE
        lda #0
        bra dt_ex
 dt_open_err:
        lda #(em_open & $ffff)
        ldx #em_open_len
        jsr errmsg
        lda #1
dt_ex:  cop #PROC_EXIT

; -------------------------------------------------------------------
; divmod: d32 / v32 -> q32, r32 (u32 shift-subtract)
; -------------------------------------------------------------------
divmod: stz r32 & $ffff
        stz r32+2 & $ffff
        stz q32 & $ffff
        stz q32+2 & $ffff
        lda #32
        sta cnt & $ffff
dm_l:   asl d32 & $ffff
        rol d32+2 & $ffff
        rol r32 & $ffff
        rol r32+2 & $ffff
        ; if r32 >= v32: r32 -= v32, quotient bit = 1
        lda r32+2 & $ffff
        cmp v32+2 & $ffff
        bcc dm_no
        bne dm_yes
        lda r32 & $ffff
        cmp v32 & $ffff
        bcc dm_no
dm_yes: lda r32 & $ffff
        sec
        sbc v32 & $ffff
        sta r32 & $ffff
        lda r32+2 & $ffff
        sbc v32+2 & $ffff
        sta r32+2 & $ffff
        lda #1
        bra dm_bit
dm_no:  lda #0
dm_bit: pha
        asl q32 & $ffff
        rol q32+2 & $ffff
        pla
        beq dm_n
        inc q32 & $ffff
dm_n:   dec cnt & $ffff
        bne dm_l
        rts

; mul_u16: d32 (u32) * v16 (u16) -> m32 (u32), shift-add
mul_u16: stz m32 & $ffff
        stz m32+2 & $ffff
        lda d32 & $ffff
        sta mulv & $ffff
        lda d32+2 & $ffff
        sta mulv+2 & $ffff
        lda #16
        sta cnt & $ffff
mu_l:   lsr v16 & $ffff
        bcc mu_n
        lda m32 & $ffff
        clc
        adc mulv & $ffff
        sta m32 & $ffff
        lda m32+2 & $ffff
        adc mulv+2 & $ffff
        sta m32+2 & $ffff
mu_n:   asl mulv & $ffff
        rol mulv+2 & $ffff
        dec cnt & $ffff
        bne mu_l
        rts

; days_in_year: yy -> v32 = 366 if (yy & 3) == 0 else 365 (valid to 2099)
days_in_year:
        lda yy & $ffff
        and #3
        bne diy_365
        lda #366
        bra diy_set
diy_365:lda #365
diy_set:sta v32 & $ffff
        stz v32+2 & $ffff
        rts

; days_in_month: mp (1-12) of year yy -> v32
days_in_month:
        lda mp & $ffff
        cmp #2
        bne dim_t
        lda yy & $ffff
        and #3
        bne dim_28
        lda #29
        bra dim_set
dim_28: lda #28
        bra dim_set
dim_t:  lda mp & $ffff
        sec
        sbc #1
        asl a
        tax
        lda mtab & $ffff,x
dim_set:sta v32 & $ffff
        stz v32+2 & $ffff
        rts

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

; pr_u32: A:Y = u32 -> decimal at decbuf, count at declen
pr_u32: sta tmpv & $ffff
        sty tmpv+2 & $ffff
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
        sta cnt & $ffff
pr32_r: cpx cnt & $ffff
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

; pr_u16: A = u16 -> decimal (errno path)
pr_u16: sta tmpv & $ffff
        stz tmpv+2 & $ffff
        bra pr32_l

; div10: tmpv(u32) /= 10 -> tmpv, rem
div10:  stz rem & $ffff
        stz q32 & $ffff
        stz q32+2 & $ffff
        lda #32
        sta cnt & $ffff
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
        asl q32 & $ffff
        rol q32+2 & $ffff
        pla
        beq d10_n
        inc q32 & $ffff
d10_n:  dec cnt & $ffff
        bne d10_l
        lda q32 & $ffff
        sta tmpv & $ffff
        lda q32+2 & $ffff
        sta tmpv+2 & $ffff
        rts

        .segment "DATA"
secs:   .res 4
days:   .res 4
sod:    .res 4
hh:     .word 0
mm:     .word 0
ss:     .word 0
zc:     .res 4
era:    .res 4
doe:    .res 4
yoe:    .res 4
yy:     .res 4
doy:    .res 4
mp:     .word 0
dd:     .word 0
mm2:    .word 0
t32:    .res 4
d32:    .res 4
v32:    .res 4
q32:    .res 4
r32:    .res 4
m32:    .res 4
mulv:   .res 4
v16:    .word 0
cnt:    .word 0
tmpv:   .word 0, 0
rem:    .word 0
decbuf: .res 12
dpbase: .word 0
fd:     .word 0
wptr:   .word 0
wlen:   .word 0
woff:   .word 0
wfd:    .word 0
mptr:   .word 0
mlen:   .word 0
dig:    .word 0
declen: .word 0

rtcpath: .byte "/dev/rtc",0
mtab:   .word 31,28,31,30,31,30,31,31,30,31,30,31
pfx:    .byte "date: "
pfx_len = * - pfx
dash:   .byte "-"
dash_len = * - dash
spc:    .byte " "
spc_len = * - spc
colon:  .byte ":"
colon_len = * - colon
crlf:   .byte 13,10
crlf_len = * - crlf
lparen: .byte " ("
lparen_len = * - lparen
rparen: .byte ")",13,10
rparen_len = * - rparen
em_open:  .byte "open /dev/rtc failed"
em_open_len = * - em_open
em_rd:    .byte "read failed"
em_rd_len = * - em_rd
