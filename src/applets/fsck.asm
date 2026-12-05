; fsck.x65 - Phase 2 Step 9 system utility: fsck (read-only hd6fs v3 check via
; /dev/sd0, canvas 10g/26c). Verifies the superblock magic, the clear dirty
; flag, and the superblock copy in the last block. Prints
; "fsck: clean (N blocks)" or "fsck: <reason>" (exit 1).
; /dev/sd0 reads are sequential 512 B blocks from position 0 (IO_SEEK is
; ESPIPE on devices, canvas 10d), so block 1 is the second read and the last
; block is read after walking the image.
; Error format per canvas 13a: "fsck: msg (errno)".
; Entry (canvas 19): A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con.
        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT = 4
IO_OPEN   = 60
IO_CLOSE  = 62
IO_READ   = 64
IO_WRITE  = 66
IO_CTL    = 70
O_RDONLY  = $0001
CTL_REWIND = 2

PATHDP    = $20                 ; DP user area A: path copy for IO_OPEN (bank-0)

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase & $ffff
        stz fd & $ffff
        stz blk & $ffff
        stz nblk & $ffff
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
fs_pc:  lda sdpath & $ffff,x
        sta PATHDP,x
        beq fs_pd
        inx
        bra fs_pc
fs_pd:  rep #$30
        lda dpbase & $ffff
        clc
        adc #PATHDP
        tax                     ; X = bank-0 abs path
        lda #O_RDONLY
        cop #IO_OPEN
        bcc fs_opened
        jmp fs_open_err
fs_opened:
        sta fd & $ffff

        ; block 0: boot block, discard
        jsr rd_blk
        bcc fs_b0
        jmp fs_rd_err
fs_b0:  ; block 1: superblock
        jsr rd_blk
        bcc fs_b1
        jmp fs_rd_err
fs_b1:  ; magic: buf[0..3] = $48 $36 $44 $46 ("HD6F" u32 LE, canvas 10g)
        jsr chk_magic
        bcc fs_magok
        jmp fs_badmagic
fs_magok:
        ; dirty flag at sb+32 must be clear
        sep #$20
        lda buf+32 & $ffff
        beq fs_nd
        jmp fs_dirty
fs_nd:  rep #$30
        ; total blocks: u32 LE at buf+8
        lda buf+8 & $ffff
        sta nblk & $ffff
        lda buf+10 & $ffff
        sta nblk+2 & $ffff
        ; buf holds block 1; walk forward until buf holds the last block
        lda #1
        sta blk & $ffff
        stz blk+2 & $ffff
fs_walk:
        lda blk & $ffff
        clc
        adc #1
        sta tmpv & $ffff
        lda blk+2 & $ffff
        adc #0
        sta tmpv+2 & $ffff
        lda tmpv+2 & $ffff
        cmp nblk+2 & $ffff
        bcc fs_next
        bne fs_last
        lda tmpv & $ffff
        cmp nblk & $ffff
        bcs fs_last
fs_next: jsr rd_blk
        bcc fs_inc
        jmp fs_rd_err
fs_inc: inc blk & $ffff
        bne fs_walk
        inc blk+2 & $ffff
        bra fs_walk
fs_last: ; buf now holds the last block: check its magic copy
        jsr chk_magic
        bcs fs_badcopy
        rep #$30
        ; "fsck: clean (" nblk " blocks)" CRLF
        lda #1
        sta wfd & $ffff
        lda #(pfx & $ffff)
        ldx #pfx_len
        jsr wstr
        lda #(ok & $ffff)
        ldx #ok_len
        jsr wstr
        lda nblk & $ffff
        ldy nblk+2 & $ffff
        jsr pr_u32
        jsr wnum
        lda #(ok2 & $ffff)
        ldx #ok2_len
        jsr wstr
        lda fd & $ffff
        cop #IO_CLOSE
        lda #0
        bra fs_ex
fs_badmagic:
        rep #$30
        lda #(e_magic & $ffff)
        ldx #e_magic_len
        bra fs_failmsg
fs_badcopy:
        rep #$30
        lda #(e_copy & $ffff)
        ldx #e_copy_len
        bra fs_failmsg
fs_dirty:
        rep #$30
        lda #(e_dirty & $ffff)
        ldx #e_dirty_len
fs_failmsg:
        pha
        phx
        lda #1
        sta wfd & $ffff
        lda #(pfx & $ffff)
        ldx #pfx_len
        jsr wstr
        plx
        pla
        jsr wstr
        lda fd & $ffff
        cop #IO_CLOSE
        lda #1
        bra fs_ex
fs_open_err:
        lda #(em_open & $ffff)
        ldx #em_open_len
        jsr errmsg
        lda #1
        bra fs_ex
fs_rd_err:
        lda #(em_rd & $ffff)
        ldx #em_rd_len
        jsr errmsg
        lda #1
fs_ex:  cop #PROC_EXIT

; rd_blk: read one 512 B block from fd into buf (image bank)
rd_blk: lda fd & $ffff
        ldx #(buf & $ffff)
        ldy #512
        cop #IO_READ
        bcs rd_err
        cmp #512
        beq rd_ok
rd_err: sec
        rts
rd_ok:  clc
        rts

; chk_magic: buf[0..3] == $48 $36 $44 $46? C=1 if not. 8-bit in/out.
chk_magic:
        sep #$20
        lda buf & $ffff
        cmp #$48
        bne cm_no
        lda buf+1 & $ffff
        cmp #$36
        bne cm_no
        lda buf+2 & $ffff
        cmp #$44
        bne cm_no
        lda buf+3 & $ffff
        cmp #$46
        bne cm_no
        rep #$30
        clc
        rts
cm_no:  rep #$30
        sec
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

; pr_u32: A:Y? -- uses u32 in tmpv/tmpv+2; A = low word on entry
; pr_u16: A = u16 -> decimal at decbuf (kept for errno print)
pr_u16: sta tmpv & $ffff
        stz tmpv+2 & $ffff
        bra pr32
pr_u32: sta tmpv & $ffff
        sty tmpv+2 & $ffff
pr32:   stz declen & $ffff
        stz dig & $ffff
        ; divide tmpv(u32) by 10 repeatedly -> digits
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
        ; digits were produced least-significant first: reverse in place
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
        sta bits & $ffff
d10_l:  asl tmpv & $ffff        ; rem:tmpv <<= 1 (dividend bits MSB first into rem)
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
d10_s:  pha                     ; quotient bit
        asl q & $ffff           ; asl guarantees lsb = 0, so inc below never carries
        rol q+2 & $ffff
        pla
        beq d10_next
        inc q & $ffff
d10_next:
        dec bits & $ffff
        bne d10_l
        lda q & $ffff
        sta tmpv & $ffff
        lda q+2 & $ffff
        sta tmpv+2 & $ffff
        rts

        .segment "DATA"
buf:    .res 512
decbuf: .res 12
dpbase: .word 0
fd:     .word 0
blk:    .word 0, 0
nblk:   .word 0, 0
tmpv:   .word 0, 0
rem:    .word 0
q:      .word 0, 0
bits:   .word 0
wptr:   .word 0
wlen:   .word 0
woff:   .word 0
wfd:    .word 0
mptr:   .word 0
mlen:   .word 0
dig:    .word 0
declen: .word 0

sdpath: .byte "/dev/sd0",0
pfx:    .byte "fsck: "
pfx_len = * - pfx
ok:     .byte "clean ("
ok_len = * - ok
ok2:    .byte " blocks)",13,10
ok2_len = * - ok2
lparen: .byte " ("
lparen_len = * - lparen
rparen: .byte ")",13,10
rparen_len = * - rparen
e_magic:  .byte "bad superblock magic",13,10
e_magic_len = * - e_magic
e_copy:   .byte "bad superblock copy",13,10
e_copy_len = * - e_copy
e_dirty:  .byte "image dirty (power loss)",13,10
e_dirty_len = * - e_dirty
em_open:  .byte "open /dev/sd0 failed"
em_open_len = * - em_open
em_rd:    .byte "read failed"
em_rd_len = * - em_rd
