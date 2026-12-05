; ls.x65 - Phase 2 Step 8 base utility: ls [path] (list directory, one name
; per line; no path = cwd). Error format per canvas 13a: "ls: msg (errno)".
; Entry (canvas 19): A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con.
; NOTE: kernel READDIR copies the 32 B dirent to caller DP $08-$27, so all
; applet cells live above $27 in the DATA segment.
        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT = 4
IO_OPEN   = 60
IO_WRITE  = 66
IO_CTL    = 70
IO_GETWD  = 78
O_RDONLY  = $0001
EAGAIN    = 11
ENOTDIR   = 20
CTL_REWIND  = 2
CTL_READDIR = 3

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase & $ffff
        stz fd & $ffff
        stz nlen & $ffff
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

        cpy #2                  ; argc >= 2 -> path = argv[1]
        bcc ls_cwd
        txa
        clc
        adc #2                  ; argv[1] cell at X+2
        tax
        lda $00,x               ; dp,X: argv[1] DP offset
        sta arg1 & $ffff        ; saved for the ENOTDIR file fallback
        clc
        adc dpbase & $ffff      ; bank-0 absolute path
        tax
        bra ls_open
ls_cwd: lda #(pathbuf & $ffff)
        clc
        adc dpbase & $ffff
        tax
        cop #IO_GETWD           ; X = bank-0 buf <- cwd path
ls_open: lda #O_RDONLY
        cop #IO_OPEN
        bcs ls_open_err
        sta fd & $ffff
        lda fd & $ffff
        ldy #CTL_REWIND
        cop #IO_CTL
        bcs ls_ctl_err
ls_loop:
        lda fd & $ffff
        ldy #CTL_READDIR        ; dirent -> DP $08, A = ino (0 = end)
        cop #IO_CTL
        bcs ls_ctl_err
        cmp #0
        beq ls_done
        ; line = name (DP $0C, len DP $08) + CRLF, staged at buf
        sep #$20
        lda $08
        sta nlen & $ffff        ; 8-bit store; high byte stz'd at entry
        ldx #0
ls_cp:  cpx nlen & $ffff
        bcs ls_cpd
        lda $0c,x               ; dp,X only (ca65 turns lda dp,Y into abs,Y)
        sta buf & $ffff,x
        inx
        bra ls_cp
ls_cpd: lda #13
        sta buf & $ffff,x
        inx
        lda #10
        sta buf & $ffff,x
        inx
        rep #$30
        txa
        sta wlen & $ffff
        lda #(buf & $ffff)
        sta wptr & $ffff
        lda #1
        sta wfd & $ffff
        jsr wrbuf
        bcs ls_wr_err
        bra ls_loop
ls_done:
        lda #0
        bra ls_ex
ls_open_err:
        lda #(em_open & $ffff)
        ldx #em_open_len
        jsr errmsg
        lda #1
        bra ls_ex
ls_ctl_err:
        sep #$20
        lda $00                 ; errno
        cmp #ENOTDIR
        rep #$30
        bne ls_ctle
        lda arg1 & $ffff
        beq ls_ctle             ; no path arg (cwd): real readdir error
        ; path is a regular file: list it by printing the argument (as real
        ; ls does for e.g. an expanded glob match)
        sep #$20
        ldx arg1 & $ffff        ; DP offset of the path string
        ldy #0
ls_pf:  lda $00,x               ; dp,X: path byte (no dp,Y on 65816)
        sta buf & $ffff,y       ; abs,Y: image-bank buffer
        beq ls_pfd
        inx
        iny
        bra ls_pf
ls_pfd: lda #13
        sta buf & $ffff,y
        iny
        lda #10
        sta buf & $ffff,y
        iny
        rep #$30
        tya
        sta wlen & $ffff
        lda #(buf & $ffff)
        sta wptr & $ffff
        lda #1
        sta wfd & $ffff
        jsr wrbuf
        lda #0
        bra ls_ex
ls_ctle: lda #(em_ctl & $ffff)
        ldx #em_ctl_len
        jsr errmsg
        lda #1
        bra ls_ex
ls_wr_err:
        lda #(em_wr & $ffff)
        ldx #em_wr_len
        jsr errmsg
        lda #1
ls_ex:  cop #PROC_EXIT

; -------------------------------------------------------------------
; wrbuf: write wlen bytes from DP offset wptr to fd wfd; safe against
; partial writes and EAGAIN. C=1 on real error (errno in DP $00).
; -------------------------------------------------------------------
wrbuf:  stz woff & $ffff
wr_l:   lda wlen & $ffff
        sec
        sbc woff & $ffff
        beq wr_ok
        tay                     ; Y = remaining
        ldx wptr & $ffff
        txa
        clc
        adc woff & $ffff
        tax                     ; X = wptr + woff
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
        lda $00                 ; errno
        cmp #EAGAIN
        rep #$30
        beq wr_l                ; busy-retry on EAGAIN
        sec
        rts
wr_ok:  clc
        rts

; -------------------------------------------------------------------
; wstr: A = DP offset, X = byte count -> wrbuf
; -------------------------------------------------------------------
wstr:   sta wptr & $ffff
        stx wlen & $ffff
        jmp wrbuf

; -------------------------------------------------------------------
; errmsg: A = msg DP off, X = msg len. Prints "ls: " msg " (" errno ")"
; CRLF to fd 1 (canvas 13a; fd 2 is closed for spawned tasks, ledger D41).
; -------------------------------------------------------------------
errmsg: sta mptr & $ffff
        stx mlen & $ffff
        sep #$20
        lda $00                 ; errno
        rep #$30
        and #$00ff
        jsr pr_u16              ; decimal at decbuf, count at declen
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

; -------------------------------------------------------------------
; pr_u16: A = u16 value -> decimal ASCII at decbuf, count at declen
; -------------------------------------------------------------------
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
buf:    .res 64
pathbuf:.res 128
decbuf: .res 8
dpbase: .word 0
arg1:   .word 0
fd:     .word 0
nlen:   .word 0
wptr:   .word 0
wlen:   .word 0
woff:   .word 0
wfd:    .word 0
mptr:   .word 0
mlen:   .word 0
tmpv:   .word 0
dig:    .word 0
declen: .word 0

pfx:    .byte "ls: "
pfx_len = * - pfx
lparen: .byte " ("
lparen_len = * - lparen
rparen: .byte ")",13,10
rparen_len = * - rparen
em_open:  .byte "open failed"
em_open_len = * - em_open
em_ctl:   .byte "readdir failed"
em_ctl_len = * - em_ctl
em_wr:    .byte "write failed"
em_wr_len = * - em_wr
