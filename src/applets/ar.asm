; ar.asm — Phase 3 step 4: on-target .a65 archive tool.
; Archive dialect: "a65", ver u8=1, count u16 @4, then per member:
;   u8 namelen, name (basename), u32 size, data (file bytes verbatim).
;   ar c <arch> <f1> [f2...]   create/truncate archive from files
;   ar t <arch>                list member names to stdout (CRLF each)
;   ar x <arch> [dir]          extract all members into dir (default /)
; Entry ABI: DP+$10 = argc, DP+$12 = argv table offset, strings at DP $70+.
; DP-page strings are read with X = DP-page offset via lda $00,x (bank 0).

        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT  = 4
IO_OPEN    = 60
IO_CLOSE   = 62
IO_READ    = 64
IO_WRITE   = 66

O_RDONLY   = $0001
O_WRONLY   = $0002
O_CREAT    = $0100
O_TRUNC    = $0200

FILE_CAP   = 2048
ARCH_CAP   = 8192
NAME_CAP   = 40
PATH_DP    = $48               ; DP-page offset for composed paths (bank 0)
PATH_CAP   = $70-PATH_DP        ; room before the argv string area

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase
        lda $0010               ; argc
        sta argc
        cmp #3
        bcs arb_037
        jmp au_usage
arb_037:
        lda $0012
        sta argv_dp
        lda #1
        sta arg_idx
        jsr get_arg_dp
        sta cmd                 ; argv[1]
        lda #2
        sta arg_idx
        jsr get_arg_dp
        sta arch                ; argv[2]
        lda cmd
        tax
        sep #$20
        rep #$10
        lda $00,x
        cmp #'c'
        bne arb_062
        jmp go_c
arb_062:
        cmp #'t'
        bne arb_066
        jmp go_t
arb_066:
        cmp #'x'
        bne arb_070
        jmp go_x
arb_070:
        rep #$30
        jmp au_usage
go_c:   rep #$30
        jsr ar_create
        bcc arb_gc
        jmp au_io
arb_gc:
        jmp au_ok
go_t:   rep #$30
        jsr ar_list
        bcc arb_gt
        jmp au_io
arb_gt:
        jmp au_ok
go_x:   rep #$30
        jsr ar_extract
        bcc arb_gx
        jmp au_io
arb_gx:
au_ok:  lda #0
        cop #PROC_EXIT

; ---- args / io ----------------------------------------------------
get_arg_dp:                     ; A = argv[arg_idx] as DP-page offset
        lda arg_idx
        asl a
        clc
        adc argv_dp
        tax
        lda $00,x
        rts

open_dp_path:                   ; A = path DP off, Y = flags -> A = fd, C=1 err
        sta op_path
        tya
        sta op_flags
        lda op_path
        clc
        adc dpbase
        tax                     ; X = bank-0 absolute path
        lda op_flags
        cop #IO_OPEN
        rts

read_file:                      ; A = path DP off -> filebuf, A = len; C=1 err
        ldy #O_RDONLY
        jsr open_dp_path
        bcs rf_err
        sta rf_fd
        lda #0
        sta rf_len
rf_l:   lda rf_fd
        pha
        lda #FILE_CAP
        sec
        sbc rf_len
        tay
        lda #(filebuf & $ffff)
        clc
        adc rf_len
        tax
        pla
        cop #IO_READ
        bcs rf_ce
        cmp #0
        beq rf_d
        clc
        adc rf_len
        sta rf_len
        bra rf_l
rf_d:   lda rf_fd
        cop #IO_CLOSE
        lda rf_len
        clc
        rts
rf_ce:  lda rf_fd
        cop #IO_CLOSE
rf_err: sec
        rts

write_all:                      ; A = fd, X = buf, Y = len; C=1 err
        sta wa_fd
        stx wa_buf
        sty wa_len
wa_l:   lda wa_len
        beq wa_d
        lda wa_fd
        ldx wa_buf
        ldy wa_len
        cop #IO_WRITE
        bcs wa_err
        cmp #0
        beq wa_err
        sta wa_n
        clc
        adc wa_buf
        sta wa_buf
        lda wa_len
        sec
        sbc wa_n
        sta wa_len
        bra wa_l
wa_d:   clc
        rts
wa_err: sec
        rts

basename:                       ; A = path DP off -> A = basename DP off
        sta bn_p
        tax
        ldy #0
        stz bn_b
bn_l:   lda $00,x
        and #$00FF
        beq bn_d
        cmp #'/'
        bne bn_n
        tya
        clc
        adc #1
        sta bn_b
bn_n:   inx
        iny
        bra bn_l
bn_d:   lda bn_b
        clc
        adc bn_p
        rts

; ---- ar c ----------------------------------------------------------
ar_create:
        lda arch
        ldy #O_WRONLY|O_CREAT|O_TRUNC
        jsr open_dp_path
        bcc arb_191
        jmp ac_err
arb_191:
        sta ac_fd
        lda argc
        sec
        sbc #3
        sta ac_n                ; member count = argc-3
        lda #'a'
        sta archbuf+0
        lda #'6'
        sta archbuf+1
        lda #'5'
        sta archbuf+2
        lda #1
        sta archbuf+3
        lda ac_n
        sta archbuf+4
        stz archbuf+5
        lda ac_fd
        ldx #(archbuf & $ffff)
        ldy #6
        jsr write_all
        bcc arb_212
        jmp ac_ce
arb_212:
        lda #3
        sta arg_idx
ac_l:   lda arg_idx
        cmp argc
        bcc arb_ac4
        jmp ac_d
arb_ac4:
        jsr get_arg_dp
        sta ac_f
        lda ac_f
        jsr read_file
        bcs ac_ce
        sta ac_sz
        lda ac_f
        jsr basename
        sta ac_nm
        ; member header into mbuf: len, name
        ldy #0
        tax                     ; X = name DP off
ac_nl:  lda $00,x
        and #$00FF
        beq ac_nd
        sta mbuf+1,y
        inx
        iny
        bra ac_nl
ac_nd:  tya
        sta al_nl
        sep #$20
        sta mbuf               ; 8-bit: 16-bit store would zero mbuf+1 (first char)
        rep #$30
        lda al_nl
        clc
        adc #1
        tay
        lda ac_fd
        ldx #(mbuf & $ffff)
        jsr write_all
        bcc arb_ac1
        jmp ac_ce
arb_ac1:
        lda ac_sz
        sta mbuf
        stz mbuf+1
        stz mbuf+2
        stz mbuf+3
        lda ac_fd
        ldx #(mbuf & $ffff)
        ldy #4
        jsr write_all
        bcs ac_ce
        lda ac_fd
        ldx #(filebuf & $ffff)
        ldy ac_sz
        jsr write_all
        bcc arb_ac2
        jmp ac_ce
arb_ac2:
        lda arg_idx
        inc a
        sta arg_idx
        jmp ac_l
ac_d:   lda ac_fd
        cop #IO_CLOSE
        clc
        rts
ac_ce:  lda ac_fd
        cop #IO_CLOSE
ac_err: sec
        rts

; ---- archive parse (archbuf) ---------------------------------------
load_arch:
        lda arch
        ldy #O_RDONLY
        jsr open_dp_path
        bcs la_err
        sta la_fd
        lda #0
        sta la_len
la_l:   lda la_fd
        pha
        lda #ARCH_CAP
        sec
        sbc la_len
        tay
        lda #(archbuf & $ffff)
        clc
        adc la_len
        tax
        pla
        cop #IO_READ
        bcs la_ce
        cmp #0
        beq la_d
        clc
        adc la_len
        sta la_len
        bra la_l
la_d:   lda la_fd
        cop #IO_CLOSE
        lda la_len
        clc
        rts
la_ce:  lda la_fd
        cop #IO_CLOSE
la_err: sec
        rts

rd8:    lda #(archbuf & $ffff)
        clc
        adc cur
        tax
        sep #$20
        rep #$10
        lda a:$0000,x
        rep #$30
        and #$00FF
        pha
        inc cur
        pla
        rts
rd16:   jsr rd8
        sta r16_lo
        jsr rd8
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        clc
        adc r16_lo
        rts
rd32:   jsr rd16
        sta r32_lo
        jsr rd16
        xba
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        xba
        clc
        adc r32_lo
        rts

arch_ok:                        ; C=0 if archbuf holds "a65" (byte reads)
        sep #$20
        rep #$10
        lda archbuf+0
        cmp #'a'
        bne aok_no
        lda archbuf+1
        cmp #'6'
        bne aok_no
        lda archbuf+2
        cmp #'5'
        bne aok_no
        rep #$30
        clc
        rts
aok_no: rep #$30
        sec
        rts

; ---- ar t ----------------------------------------------------------
ar_list:
        jsr load_arch
        bcs al_done
        jsr arch_ok
        bcs al_done
        lda #4
        sta cur
        jsr rd16
        sta al_n
al_l:   lda al_n
        beq al_ok
        dec al_n
        jsr rd8
        sta al_nl
        ldy #0
al_c:   cpy al_nl
        bcs al_cd
        jsr rd8
        sta namebuf,y
        iny
        bra al_c
al_cd:  lda #13
        sta namebuf,y
        iny
        lda #10
        sta namebuf,y
        iny
        lda #1
        ldx #(namebuf & $ffff)
        jsr write_all           ; Y still = name len + 2
        bcs al_done
        jsr rd32
        sta al_sz
al_sk:  lda al_sz
        beq al_l
        jsr rd8
        dec al_sz
        bra al_sk
al_ok:  clc
al_done: rts

; ---- ar x ----------------------------------------------------------
ar_extract:
        jsr load_arch
        bcc arb_417
        jmp ax_done
arb_417:
        jsr arch_ok
        bcc arb_419
        jmp ax_done
arb_419:
        lda #4
        sta cur
        jsr rd16
        sta ax_n
        lda #0
        sta ax_dir
        lda argc
        cmp #4
        bcc ax_nod
        lda #3
        sta arg_idx
        jsr get_arg_dp
        sta ax_dir
ax_nod:
ax_l:   lda ax_n
        bne arb_435
        jmp ax_ok
arb_435:
        dec ax_n
        jsr rd8
        sta al_nl
        ldy #0
ax_c:   cpy al_nl
        bcs ax_cd
        jsr rd8
        sta namebuf,y
        iny
        bra ax_c
ax_cd:  tya
        sta ax_nl
        jsr rd32
        sta ax_sz
        ; output path = [dir + "/"] + name -> DP page $48 (bank 0; the
        ; kernel reads OPEN paths as bank-0 absolute, while DATA buffers
        ; live in the applet bank). PATH_CAP = $70-$48, before argv strings.
        ldy #0
        lda ax_dir
        beq ax_pn
        tax                     ; X = dir DP off
ax_dl:  lda $00,x
        and #$00FF
        beq ax_dd
        sta PATH_DP,y
        inx
        iny
        cpy #PATH_CAP
        bcs ax_tool
        bra ax_dl
ax_dd:  lda #'/'
        sta PATH_DP,y
        iny
ax_pn:  ldx #0
ax_pl:  cpx ax_nl
        bcs ax_pd
        lda namebuf,x
        sta PATH_DP,y
        inx
        iny
        cpy #PATH_CAP
        bcs ax_tool
        bra ax_pl
ax_pd:  lda #0
        sta PATH_DP,y
        lda #PATH_DP
        ldy #O_WRONLY|O_CREAT|O_TRUNC
        jsr open_dp_path
        bcs ax_done
        sta ax_fd
        lda ax_fd
        ldx #(archbuf & $ffff)
        clc
        adc cur
        tax
        ldy ax_sz
        jsr write_all
        pha
        lda ax_fd
        cop #IO_CLOSE
        pla
        bcs ax_done
        lda cur
        clc
        adc ax_sz
        sta cur
        jmp ax_l
ax_ok:  clc
ax_done: rts
ax_tool: sec
        rts

; ---- fatals --------------------------------------------------------
au_usage:
        lda #(msg_usage & $ffff)
        ldx #msg_usage_len
        jsr write_err
        lda #2
        cop #PROC_EXIT
au_io:  lda #(msg_io & $ffff)
        ldx #msg_io_len
        jsr write_err
        lda #2
        cop #PROC_EXIT

write_err:
        stx t1
        pha
        ldy t1
        plx
        lda #1
        cop #IO_WRITE
        rts

        .segment "DATA"
dpbase:      .res 2
argc:        .res 2
argv_dp:     .res 2
arg_idx:     .res 2
cmd:         .res 2
arch:        .res 2
op_path:     .res 2
op_flags:    .res 2
rf_fd:       .res 2
rf_len:      .res 2
wa_fd:       .res 2
wa_buf:      .res 2
wa_len:      .res 2
wa_n:        .res 2
bn_b:        .res 2
bn_p:        .res 2
ac_fd:       .res 2
ac_n:        .res 2
ac_f:        .res 2
ac_sz:       .res 2
ac_nm:       .res 2
la_fd:       .res 2
la_len:      .res 2
cur:         .res 2
r16_lo:      .res 2
r32_lo:      .res 2
al_n:        .res 2
al_nl:       .res 2
ax_nl:       .res 2
al_sz:       .res 2
ax_n:        .res 2
ax_dir:      .res 2
ax_fd:       .res 2
ax_sz:       .res 2
t1:          .res 2
filebuf:     .res FILE_CAP
archbuf:     .res ARCH_CAP
mbuf:        .res 64
namebuf:     .res NAME_CAP+4

msg_usage:  .byte "ar: usage: ar c|t|x ...",13,10
msg_usage_len = *-msg_usage
msg_io:     .byte "ar: i/o error",13,10
msg_io_len = *-msg_io
