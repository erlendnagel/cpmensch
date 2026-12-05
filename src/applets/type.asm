; type.x65 - Phase 2 Step 9 system utility: type WORD (command resolution per
; canvas 28: builtin -> /bin/WORD.RC script -> /bin/WORD.X65 image; a word
; containing '/' resolves at that path directly, same .rc-then-.x65 order).
; Prints "WORD: builtin", "WORD: PATH (script)", "WORD: PATH (image)", or
; "WORD: not found" (exit 1). Error format per canvas 13a: "type: msg (errno)".
; Entry (canvas 19): A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con.
        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT = 4
IO_OPEN   = 60
IO_CLOSE  = 62
IO_WRITE  = 66
O_RDONLY  = $0001

PATHDP    = $20                 ; DP user area A: path copy for IO_OPEN (bank-0)
PTR       = $3E                 ; image-bank pointer cell for (PTR),y

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase & $ffff
        stz woff & $ffff
        stz wptr & $ffff
        stz wlen & $ffff
        stz woff2 & $ffff
        stz wfd & $ffff
        stz mptr & $ffff
        stz mlen & $ffff
        stz tmpv & $ffff
        stz dig & $ffff
        stz declen & $ffff
        stz has_slash & $ffff
        stz wlen2 & $ffff
        sep #$20
        lda $01
        ora #3
        sta $01
        rep #$30

        cpy #2                  ; need argv[1]
        bcs ty_have
        lda #(em_use & $ffff)
        ldx #em_use_len
        jsr errmsg
        lda #1
        jmp ty_ex
ty_have:
        txa
        clc
        adc #2
        tax
        lda $00,x               ; argv[1] DP-relative offset
        sta woff & $ffff
        ; copy word into wbuf (image bank), detect '/', count length
        tax                     ; X = word DP offset
        ldy #0
ty_cp:  sep #$20
        lda $00,x               ; dp,X: word byte, X advances
        rep #$30
        and #$00FF
        beq ty_cpd
        cmp #'/'
        bne ty_ns
        lda #1
        sta has_slash & $ffff
        lda #'/'               ; restore A: has_slash store clobbered it
ty_ns:  sep #$20
        sta wbuf & $ffff,y
        rep #$30
        iny
        inx
        bra ty_cp
ty_cpd: sep #$20
        lda #0
        sta wbuf & $ffff,y
        rep #$30
        sty wlen2 & $ffff

        ; builtin? compare wbuf against the shell builtin names
        stz isb & $ffff
        lda #(b_echo & $ffff)
        ldx #b_echo_len
        jsr streqb
        bcc ty_nb1
        lda #1
        sta isb & $ffff
ty_nb1: lda #(b_cd & $ffff)
        ldx #b_cd_len
        jsr streqb
        bcc ty_nb2
        lda #1
        sta isb & $ffff
ty_nb2: lda #(b_pwd & $ffff)
        ldx #b_pwd_len
        jsr streqb
        bcc ty_nb3
        lda #1
        sta isb & $ffff
ty_nb3: lda #(b_exit & $ffff)
        ldx #b_exit_len
        jsr streqb
        bcc ty_nb4
        lda #1
        sta isb & $ffff
ty_nb4: lda isb & $ffff
        beq ty_path
        jmp ty_builtin
ty_path:

        ; build path in pbuf: ("/bin/" unless '/') + word + suffix; try .rc, .x65
        lda #0
        sta pidx & $ffff
        lda has_slash & $ffff
        bne ty_nopfx
        ldx #0
ty_pfx: sep #$20
        lda binpfx & $ffff,x
        rep #$30
        and #$00FF
        beq ty_pfxd
        sep #$20
        sta pbuf & $ffff,x
        rep #$30
        inx
        bra ty_pfx
ty_pfxd: stx pidx & $ffff
        bra ty_wcopy
ty_nopfx:
        stz pidx & $ffff
ty_wcopy:
        ldx #0
        lda pidx & $ffff
        tay                     ; Y = current path length
ty_wc:  cpx wlen2 & $ffff
        bcs ty_wdone
        sep #$20
        lda wbuf & $ffff,x
        sta pbuf & $ffff,y
        rep #$30
        inx
        iny
        bra ty_wc
ty_wdone:
        sty pidx & $ffff
        ; suffix .rc first
        ldx #0
ty_s1:  sep #$20
        lda rc_suf & $ffff,x
        rep #$30
        and #$00FF
        beq ty_s1d
        sep #$20
        ldy pidx & $ffff
        sta pbuf & $ffff,y
        rep #$30
        iny
        inx
        tya
        sta pidx & $ffff
        bra ty_s1
ty_s1d: ldy pidx & $ffff
        lda #0
        sta pbuf & $ffff,y
        jsr try_open            ; C=0 if opened (fd in fd)
        bcc ty_script
        ; suffix .x65
        lda pidx & $ffff
        sec
        sbc #3                  ; strip ".rc"
        sta pidx & $ffff
        ldx #0
ty_s2:  sep #$20
        lda x65_suf & $ffff,x
        rep #$30
        and #$00FF
        beq ty_s2d
        sep #$20
        ldy pidx & $ffff
        sta pbuf & $ffff,y
        rep #$30
        iny
        inx
        tya
        sta pidx & $ffff
        bra ty_s2
ty_s2d: ldy pidx & $ffff
        lda #0
        sta pbuf & $ffff,y
        jsr try_open
        bcc ty_image
        ; not found
        lda #1
        sta wfd & $ffff
        lda #(wbuf & $ffff)
        ldx wlen2 & $ffff
        jsr wstr
        lda #(nf & $ffff)
        ldx #nf_len
        jsr wstr
        lda #1
        bra ty_ex
ty_script:
        lda fd & $ffff
        cop #IO_CLOSE
        jsr pr_result
        lda #(s_script & $ffff)
        ldx #s_script_len
        jsr wstr
        lda #0
        bra ty_ex
ty_image:
        lda fd & $ffff
        cop #IO_CLOSE
        jsr pr_result
        lda #(s_image & $ffff)
        ldx #s_image_len
        jsr wstr
        lda #0
        bra ty_ex
ty_builtin:
        lda #1
        sta wfd & $ffff
        lda #(wbuf & $ffff)
        ldx wlen2 & $ffff
        jsr wstr
        lda #(colon & $ffff)
        ldx #colon_len
        jsr wstr
        lda #(s_builtin & $ffff)
        ldx #s_builtin_len
        jsr wstr
        lda #0
ty_ex:  cop #PROC_EXIT

; try_open: copy pbuf -> DP PATHDP, IO_OPEN(O_RDONLY); C=0 fd in fd cell
try_open:
        ldx #0
        sep #$20
to_c:   lda pbuf & $ffff,x
        sta PATHDP,x
        beq to_d
        inx
        bra to_c
to_d:   rep #$30
        lda dpbase & $ffff
        clc
        adc #PATHDP
        tax
        lda #O_RDONLY
        cop #IO_OPEN
        bcs to_fail
        sta fd & $ffff
        clc
        rts
to_fail:
        sec
        rts

; pr_result: "WORD: PATH" -> fd 1 (word from wbuf, path from pbuf, ": " between)
pr_result:
        lda #1
        sta wfd & $ffff
        lda #(wbuf & $ffff)
        ldx wlen2 & $ffff
        jsr wstr
        lda #(colon & $ffff)
        ldx #colon_len
        jsr wstr
        lda #(pbuf & $ffff)
        ldx pidx & $ffff
        jsr wstr
        rts

; streqb: wbuf == string(A=image-bank off, X=len)? C=1 if equal.
; PTR cell $3E holds the image-bank pointer for (PTR),y (DBR = image bank).
streqb: sta PTR & $ffff
        stx mlen & $ffff
        ldy #0
sq_l:   cpy mlen & $ffff
        bcs sq_y
        sep #$20
        lda wbuf & $ffff,y
        sta ch & $ffff
        lda (PTR & $ffff),y
        cmp ch & $ffff
        rep #$30
        bne sq_n
        iny
        bra sq_l
sq_y:  sep #$20
        lda wbuf & $ffff,y
        rep #$30
        bne sq_n
        sec
        rts
sq_n:  clc
        rts

; -------------------------------------------------------------------
wrbuf:  stz woff2 & $ffff
wr_l:   lda wlen & $ffff
        sec
        sbc woff2 & $ffff
        beq wr_ok
        tay
        ldx wptr & $ffff
        txa
        clc
        adc woff2 & $ffff
        tax
        lda wfd & $ffff
        cop #IO_WRITE
        bcs wr_err
        cmp #0
        beq wr_ok
        clc
        adc woff2 & $ffff
        sta woff2 & $ffff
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
wbuf:   .res 64
pbuf:   .res 64
decbuf: .res 8
dpbase: .word 0
woff:   .word 0
wptr:   .word 0
wlen:   .word 0
woff2:  .word 0
wfd:    .word 0
mptr:   .word 0
mlen:   .word 0
tmpv:   .word 0
dig:    .word 0
declen: .word 0
has_slash: .word 0
isb:    .word 0
ch:     .word 0
wlen2:  .word 0
pidx:   .word 0
fd:     .word 0

pfx:    .byte "type: "
pfx_len = * - pfx
colon:  .byte ": "
colon_len = * - colon
nf:     .byte ": not found",13,10
nf_len = * - nf
lparen: .byte " ("
lparen_len = * - lparen
rparen: .byte ")",13,10
rparen_len = * - rparen
em_use: .byte "usage: type WORD"
em_use_len = * - em_use
s_builtin: .byte "builtin",13,10
s_builtin_len = * - s_builtin
s_script:  .byte " (script)",13,10
s_script_len = * - s_script
s_image:   .byte " (image)",13,10
s_image_len = * - s_image
binpfx: .byte "/bin/",0
rc_suf: .byte ".rc",0
x65_suf: .byte ".x65",0
b_echo: .byte "echo",0
b_echo_len = * - b_echo
b_cd:   .byte "cd",0
b_cd_len = * - b_cd
b_pwd:  .byte "pwd",0
b_pwd_len = * - b_pwd
b_exit: .byte "exit",0
b_exit_len = * - b_exit
