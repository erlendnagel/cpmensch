; ld816.asm — Phase 3 step 3: on-target o65 linker (single-bank 'simple' mode).
; Links two .o65 object modules (our dialect, see tools/host/mkldobj.py) into
; a .x65 executable (mode obj=0, simple, bsszero) written to fd 1.
; Cross-module references resolve at link time to within-bank 16-bit offsets
; (the PROC_NEW loader re-bases the whole region, so the output has no relocs).
;
; Usage: ld816 <mod1.o65> <mod2.o65>   (output on stdout; shell redirects)
; Entry ABI: DP+$10 = argc, DP+$12 = argv table offset ($E0), strings at DP $70.

        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT  = 4
IO_OPEN    = 60
IO_CLOSE   = 62
IO_READ    = 64
IO_WRITE   = 66

O_RDONLY   = $0001

PTR        = $02        ; DP scratch pointer cell (DP $40+ is the kernel fd table)
PATH_DP    = $14        ; (reserved) DP staging for kernel-facing paths

OBJ_CAP    = 2048
OUT_CAP    = 4096
MAX_SYM    = 16
NAME_CAP   = 12

RT_WORD_EXT = $80       ; reloc types (our dialect, tools/host/mkldobj.py)
RT_WORD_TXT = $82
RT_WORD_DAT = $83

SEG_TXT = 2
SEG_DAT = 3

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase
        lda $0010               ; DP+$10 = argc (loader-set; X/Y are 0 at entry)
        sta argc_save
        lda $0012               ; DP+$12 = argv table offset
        sta argv_dp

        lda argc_save
        cmp #3
        bcs have_args
        jmp fatal_usage
have_args:
        lda #1
        sta arg_idx
        jsr get_arg_dp
        sta path1
        lda #2
        sta arg_idx
        jsr get_arg_dp
        sta path2

        lda path1
        ldx #(obj1 & $ffff)
        jsr load_module
        bcc ldb_064
        jmp fatal_open
ldb_064:
        sta flen1
        lda path2
        ldx #(obj2 & $ffff)
        jsr load_module
        bcc ldb_069
        jmp fatal_open
ldb_069:
        sta flen2

        ; parse both headers, remember section offsets
        ldx #(obj1 & $ffff)
        jsr parse_header
        bcc ldb_075
        jmp fatal_fmt
ldb_075:
        sta m1_tlen
        lda dlen_cur
        sta m1_dlen
        lda p_undef
        sta m1_undef
        lda p_trel
        sta m1_trel
        lda p_drel
        sta m1_drel
        lda p_exp
        sta m1_exp

        ldx #(obj2 & $ffff)
        jsr parse_header
        bcc ldb_090
        jmp fatal_fmt
ldb_090:
        sta m2_tlen
        lda dlen_cur
        sta m2_dlen
        lda p_undef
        sta m2_undef
        lda p_trel
        sta m2_trel
        lda p_drel
        sta m2_drel
        lda p_exp
        sta m2_exp

        lda m1_tlen
        clc
        adc m2_tlen
        sta T                   ; data segment base (within-bank)
        lda m1_dlen
        clc
        adc m2_dlen
        sta D

        ; register exports (mod1 base 0/0, mod2 base tlen1/0-in-data)
        lda #0
        sta sym_count
        lda #0
        sta mb_t
        sta mb_d
        lda #(obj1 & $ffff)
        sta srcbuf
        lda m1_exp
        sta cur
        jsr reg_exports
        bcc ldb_123
        jmp fatal_dup
ldb_123:
        lda m1_tlen
        sta mb_t
        lda m1_dlen
        sta mb_d
        lda #(obj2 & $ffff)
        sta srcbuf
        lda m2_exp
        sta cur
        jsr reg_exports
        bcc ldb_133
        jmp fatal_dup
ldb_133:

        ; copy segments into outbuf
        lda #(obj1 & $ffff)
        sta srcbuf
        lda #27
        sta cur
        lda #0
        sta dst
        lda m1_tlen
        sta len
        jsr copy_seg
        lda #27
        clc
        adc m1_tlen
        sta cur
        lda T
        sta dst
        lda m1_dlen
        sta len
        jsr copy_seg
        lda #(obj2 & $ffff)
        sta srcbuf
        lda #27
        sta cur
        lda m1_tlen
        sta dst
        lda m2_tlen
        sta len
        jsr copy_seg
        lda #27
        clc
        adc m2_tlen
        sta cur
        lda T
        clc
        adc m1_dlen
        sta dst
        lda m2_dlen
        sta len
        jsr copy_seg

        ; apply relocations (text then data, per module)
        lda #(obj1 & $ffff)
        sta srcbuf
        lda #0
        sta mb_t
        sta mb_d
        sta m_undef_cur
        lda m1_undef
        sta m_undef_cur
        lda m1_trel
        sta cur
        lda #0
        sta rbase
        lda #0
        sta roff
        jsr apply_relocs
        bcc ldb_191
        jmp fatal_undef
ldb_191:
        lda m1_drel
        sta cur
        lda T
        sta rbase
        lda #0
        sta roff
        jsr apply_relocs
        bcc ldb_199
        jmp fatal_undef
ldb_199:

        lda #(obj2 & $ffff)
        sta srcbuf
        lda m1_tlen
        sta mb_t
        lda #0
        sta mb_d
        lda m2_undef
        sta m_undef_cur
        lda m2_trel
        sta cur
        lda m1_tlen
        sta rbase
        lda #0
        sta roff
        jsr apply_relocs
        bcc ldb_216
        jmp fatal_undef
ldb_216:
        lda m2_drel
        sta cur
        lda T
        clc
        adc m1_dlen
        sta rbase
        lda m1_dlen
        sta mb_d
        lda #0
        sta roff
        jsr apply_relocs
        bcc ldb_228
        jmp fatal_undef
ldb_228:

        jsr emit_x65
        bcc ldb_231
        jmp fatal_io
ldb_231:
        lda #0
        cop #PROC_EXIT

; ---- args / io ----------------------------------------------------
get_arg_dp:                     ; A = argv[arg_idx] as DP offset
        lda arg_idx
        asl a
        clc
        adc argv_dp
        tax
        lda $00,x               ; dp,X: argv table lives in the bank-0 DP page
        rts

open_dp_path:                   ; A = path DP offset -> A = fd, C=1 err
        clc
        adc dpbase
        tax
        lda #O_RDONLY
        cop #IO_OPEN
        rts

load_module:                    ; A = path DP off, X = dest buf; -> A = len, C=1 err
        sta lm_path
        stx lm_buf
        jsr open_dp_path
        bcs lm_err
        sta lm_fd
        lda #0
        sta lm_len
lm_l:   lda lm_fd
        pha
        lda #OBJ_CAP
        sec
        sbc lm_len
        tay
        lda lm_buf
        clc
        adc lm_len
        tax
        pla
        cop #IO_READ
        bcs lm_close_err
        cmp #0
        beq lm_done
        clc
        adc lm_len
        sta lm_len
        bra lm_l
lm_done:
        lda lm_fd
        cop #IO_CLOSE
        lda lm_len
        clc
        rts
lm_close_err:
        lda lm_fd
        cop #IO_CLOSE
lm_err: sec
        rts

; ---- object parsing ------------------------------------------------
; parse_header: X = obj buf. Validates magic + obj mode, reads tlen/dlen,
; walks undef/reloc sections. -> C=1 bad; A = tlen, dlen_cur, p_* set.
parse_header:
        stx ph_buf
        txa
        sta srcbuf
        sep #$20
        rep #$10
        lda a:$0000,x
        cmp #$01
        beq ldb_303
        jmp ph_bad
ldb_303:
        inx
        lda a:$0000,x
        beq ldb_306
        jmp ph_bad
ldb_306:
        inx
        lda a:$0000,x
        cmp #'o'
        beq ldb_310
        jmp ph_bad
ldb_310:
        inx
        lda a:$0000,x
        cmp #'6'
        beq ldb_314
        jmp ph_bad
ldb_314:
        inx
        lda a:$0000,x
        cmp #'5'
        beq ldb_318
        jmp ph_bad
ldb_318:
        rep #$30
        txa
        sec
        sbc ph_buf
        cmp #4
        beq ldb_324
        jmp ph_bad
ldb_324:
        ; mode word @ $06: require obj ($1000) + CPU65816 ($8000)
        lda ph_buf
        clc
        adc #6
        tax
        lda a:$0000,x
        and #$9000
        cmp #$9000
        bne ph_bad
        ; tlen @ $0A, dlen @ $0E
        lda ph_buf
        clc
        adc #$0A
        tax
        lda a:$0000,x
        sta ph_tlen
        lda ph_buf
        clc
        adc #$0E
        tax
        lda a:$0000,x
        sta dlen_cur
        ; cursor = 27 + tlen + dlen (26-byte header + 1 TLV terminator)
        lda #27
        clc
        adc ph_tlen
        clc
        adc dlen_cur
        sta cur
        ; undefs: count u16, then per name: len + chars
        lda cur
        sta p_undef
        jsr rd16
        sta ph_n
ph_u:   lda ph_n
        beq ph_ut
        dec ph_n
        jsr rd8
        sta ph_l
ph_un:  lda ph_l
        beq ph_u
        dec ph_l
        jsr rd8
        bra ph_un
ph_ut:  ; text reloc table: delta(0=end), type, symref u16
        lda cur
        sta p_trel
        jsr walk_relocs
        ; data reloc table
        lda cur
        sta p_drel
        jsr walk_relocs
        ; exports follow
        lda cur
        sta p_exp
        lda ph_tlen
        clc
        rts
ph_bad: sec
        rts

; walk_relocs: at cur, skip a reloc table (delta 0 terminates)
walk_relocs:
        jsr rd8
        bne wr_e
        rts
wr_e:   jsr rd8               ; type
        jsr rd16              ; symref
        bra walk_relocs

; rd8/rd16: read at cur from buffer in ph_buf/srcbuf; advance cur
rd8:    lda srcbuf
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
        sta ph_lo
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
        adc ph_lo
        rts

; reg_exports: srcbuf = module, cur = p_exp, mb_t/mb_d = module bases.
; appends each export to symtab with global value.
reg_exports:
        jsr rd16
        sta re_n
re_l:   lda re_n
        bne ldb_427
        jmp re_d
ldb_427:
        dec re_n
        jsr rd8
        sta re_len
        ldy #0
re_c:   cpy re_len
        bcs re_cd
        jsr rd8
        cpy #NAME_CAP
        bcs re_cn
        sta symname,y
re_cn:  iny
        bra re_c
re_cd:  jsr rd8               ; segid
        sta re_seg
        jsr rd16
        sta re_off
        ; value = (seg==TXT ? mb_t : T + mb_d) + off
        lda re_seg
        cmp #SEG_TXT
        beq re_vt
        lda T
        clc
        adc mb_d
        bra re_v
re_vt:  lda mb_t
re_v:   clc
        adc re_off
        sta re_val
        ; append to symtab
        lda sym_count
        cmp #MAX_SYM
        bcc re_room
        sec
        rts
re_room:
        asl a
        asl a
        asl a
        asl a                ; *16 per entry: [len][12 name][value u16]
        clc
        adc #(symtab & $ffff)
        tax
        lda re_len
        sep #$20
        sta a:$0000,x
        inx
        ldy #0
re_s:   cpy re_len
        bcs re_sd
        lda symname,y
        sta a:$0000,x
        inx
        iny
        bra re_s
re_sd:  rep #$30
        lda sym_count
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(symtab & $ffff)+14
        tax
        lda re_val
        sta a:$0000,x
        inc sym_count
        jmp re_l
re_d:   clc
        rts

; find_sym: symname/symname_len -> C=0 found, A = value; else C=1
find_sym:
        lda #0
        sta fs_i
fs_l:   lda fs_i
        cmp sym_count
        bcs fs_no
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(symtab & $ffff)
        tax
        sep #$20
        rep #$10
        lda a:$0000,x
        cmp symname_len
        bne fs_n
        inx
        ldy #0
fs_c:   cpy symname_len
        bcs fs_y
        lda a:$0000,x
        cmp symname,y
        bne fs_n
        inx
        iny
        bra fs_c
fs_y:   rep #$30
        lda fs_i
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(symtab & $ffff)+14
        tax
        lda a:$0000,x
        clc
        rts
fs_n:   rep #$30
        lda fs_i
        inc a
        sta fs_i
        bra fs_l
fs_no:  sec
        rts

; apply_relocs: srcbuf = module, cur = reloc table, rbase = target base in
; outbuf, mb_t/mb_d = module bases, m_undef_cur = module undef table.
; roff accumulates deltas.
apply_relocs:
ar_l:   jsr rd8
        bne ar_e
        clc
        rts
ar_e:   sta ar_delta
        jsr rd8
        sta ar_type
        jsr rd16
        sta ar_sym
        lda roff
        clc
        adc ar_delta
        sta roff
        ; resolve value
        lda ar_type
        cmp #RT_WORD_TXT
        beq ar_vt
        cmp #RT_WORD_DAT
        beq ar_vd
        cmp #RT_WORD_EXT
        beq ar_ve
        jmp fatal_fmt
ar_vt:  lda mb_t
        clc
        adc ar_sym
        bra ar_wr
ar_vd:  lda T
        clc
        adc mb_d
        clc
        adc ar_sym
        bra ar_wr
ar_ve:  ; undef index -> name -> symtab; preserve reloc-table cursor in cur
        lda ar_sym
        sta un_i
        lda cur
        sta ar_save
        lda m_undef_cur
        sta cur
        jsr rd16              ; undef count
        lda #0
        sta un_n
un_s:   lda un_n
        cmp un_i
        beq un_g
        inc un_n
        jsr rd8
        sta un_l
un_sc:  lda un_l
        beq un_s
        dec un_l
        jsr rd8
        bra un_sc
un_g:   jsr rd8
        sta symname_len
        ldy #0
un_cp:  cpy symname_len
        bcs un_cd
        jsr rd8
        sta symname,y
        iny
        bra un_cp
un_cd:  jsr find_sym
        bcc ldb_614
        jmp fatal_undef
ldb_614:
        pha
        lda ar_save
        sta cur
        pla
ar_wr:  sta ar_val
        ; write u16 at outbuf + rbase + roff
        lda rbase
        clc
        adc roff
        clc
        adc #(outbuf & $ffff)
        tax
        lda ar_val
        sep #$20
        sta a:$0000,x
        inx
        lda ar_val+1
        sta a:$0000,x
        rep #$30
        jmp ar_l

; copy_seg: srcbuf = src buf, cur = src off, dst = dst off, len
copy_seg:
        ldy #0
cs_l:   cpy len
        bcs cs_d
        lda srcbuf
        clc
        adc cur
        tax
        sep #$20
        rep #$10
        lda a:$0000,x
        pha
        rep #$30
        tya
        clc
        adc dst
        clc
        adc #(outbuf & $ffff)
        tax
        sep #$20
        pla
        sta a:$0000,x
        rep #$30
        inc cur
        iny
        bra cs_l
cs_d:   rts

; emit_x65: 26-byte header (mode $8A00 exec) + 7-byte TLV + outbuf[0..T+D)
emit_x65:
        ldx #0
eo_z:   stz o65_hdr & $ffff,x
        inx
        inx
        cpx #32
        bcc eo_z
        sep #$20
        lda #$01
        sta o65_hdr+0 & $ffff
        lda #$00
        sta o65_hdr+1 & $ffff
        lda #'o'
        sta o65_hdr+2 & $ffff
        lda #'6'
        sta o65_hdr+3 & $ffff
        lda #'5'
        sta o65_hdr+4 & $ffff
        lda #$8A                ; CPU65816 | simple | bsszero, obj=0
        sta o65_hdr+7 & $ffff
        rep #$30
        lda T
        clc
        adc D
        sta o65_hdr+$0A & $ffff ; tlen = total flat size
        sep #$20
        lda #$04
        sta o65_tlv+0 & $ffff
        lda #$01
        sta o65_tlv+1 & $ffff
        rep #$30
        lda #$0400
        sta o65_tlv+2 & $ffff
        lda #0
        sta o65_tlv+4 & $ffff
        sep #$20
        lda #$00
        sta o65_tlv+6 & $ffff
        rep #$30
        lda #1
        ldx #(o65_hdr & $ffff)
        ldy #26
        cop #IO_WRITE
        bcs eo_err
        lda #1
        ldx #(o65_tlv & $ffff)
        ldy #7
        cop #IO_WRITE
        bcs eo_err
        lda T
        clc
        adc D
        beq eo_ok
        tay
        lda #1
        ldx #(outbuf & $ffff)
        cop #IO_WRITE
        bcs eo_err
eo_ok:  clc
        rts
eo_err: sec
        rts

; ---- fatals --------------------------------------------------------
fatal_usage:
        lda #(msg_usage & $ffff)
        ldx #msg_usage_len
        jsr write_err
        lda #2
        cop #PROC_EXIT
fatal_open:
        lda #(msg_open & $ffff)
        ldx #msg_open_len
        jsr write_err
        lda #2
        cop #PROC_EXIT
fatal_fmt:
        lda #(msg_fmt & $ffff)
        ldx #msg_fmt_len
        jsr write_err
        lda #2
        cop #PROC_EXIT
fatal_dup:
        lda #(msg_dup & $ffff)
        ldx #msg_dup_len
        jsr write_err
        lda #2
        cop #PROC_EXIT
fatal_undef:
        lda #(msg_undef & $ffff)
        ldx #msg_undef_len
        jsr write_err
        lda #2
        cop #PROC_EXIT
fatal_io:
        lda #(msg_io & $ffff)
        ldx #msg_io_len
        jsr write_err
        lda #1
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
argc_save:   .res 2
argv_dp:     .res 2
arg_idx:     .res 2
path1:       .res 2
path2:       .res 2
flen1:       .res 2
flen2:       .res 2
m1_tlen:     .res 2
m1_dlen:     .res 2
m1_undef:    .res 2
m1_trel:     .res 2
m1_drel:     .res 2
m1_exp:      .res 2
m2_tlen:     .res 2
m2_dlen:     .res 2
m2_undef:    .res 2
m2_trel:     .res 2
m2_drel:     .res 2
m2_exp:      .res 2
T:           .res 2
D:           .res 2
cur:         .res 2
dst:         .res 2
len:         .res 2
rbase:       .res 2
roff:        .res 2
srcbuf:      .res 2
mb_t:        .res 2
mb_d:        .res 2
m_undef_cur: .res 2
dlen_cur:    .res 2
p_undef:     .res 2
p_trel:      .res 2
p_drel:      .res 2
p_exp:       .res 2
ph_buf:      .res 2
ph_tlen:     .res 2
ph_n:        .res 2
ph_l:        .res 2
ph_lo:       .res 2
lm_path:     .res 2
lm_buf:      .res 2
lm_fd:       .res 2
lm_len:      .res 2
re_n:        .res 2
re_len:      .res 2
re_seg:      .res 2
re_off:      .res 2
re_val:      .res 2
ar_delta:    .res 2
ar_type:     .res 2
ar_sym:      .res 2
ar_val:      .res 2
ar_save:     .res 2
un_i:        .res 2
un_n:        .res 2
un_l:        .res 2
fs_i:        .res 2
sym_count:   .res 2
symname_len: .res 2
t1:          .res 2
symname:     .res NAME_CAP
obj1:        .res OBJ_CAP
obj2:        .res OBJ_CAP
outbuf:      .res OUT_CAP
symtab:      .res 16*16
o65_hdr:     .res 32
o65_tlv:     .res 8

msg_usage:  .byte "ld816: usage: ld816 <mod1.o65> <mod2.o65>",13,10
msg_usage_len = *-msg_usage
msg_open:   .byte "ld816: cannot open module",13,10
msg_open_len = *-msg_open
msg_fmt:    .byte "ld816: bad object format",13,10
msg_fmt_len = *-msg_fmt
msg_dup:    .byte "ld816: symbol table full",13,10
msg_dup_len = *-msg_dup
msg_undef:  .byte "ld816: undefined symbol",13,10
msg_undef_len = *-msg_undef
msg_io:     .byte "ld816: i/o error",13,10
msg_io_len = *-msg_io
