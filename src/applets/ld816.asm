; ld816.asm — Phase 3 step 3: on-target o65 linker (single-bank 'simple' mode).
; Links one or more .o65 object modules (our dialect, see tools/host/mkldobj.py)
; into a .x65 executable (mode obj=0, simple, bsszero) written to fd 1.
; Cross-module references resolve at link time to within-bank 16-bit offsets
; (the PROC_NEW loader re-bases the whole region, so the output has no relocs).
;
; Usage: ld816 <mod1.o65> [mod2.o65 ...]   (output on stdout; shell redirects)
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
MAX_MOD    = 8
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
        cmp #2
        bcs check_max_mods
        jmp fatal_usage
check_max_mods:
        sec
        sbc #1                  ; num_mods = argc - 1
        cmp #(MAX_MOD + 1)
        bcc have_args
        jmp fatal_fmt
have_args:
        sta mod_count
        lda #0
        sta T
        sta D
        sta total_sz
        sta sym_count
        lda #1
        sta arg_idx
        lda #0
        sta mod_idx

; ---- Pass 1: load each module, parse header, compute T and D ----
pass1_loop:
        lda mod_idx
        cmp mod_count
        bcc rng1_74
        jmp pass1_done
rng1_74:

        jsr get_arg_dp
        ldx #(objbuf & $ffff)
        jsr load_module
        bcc p1_loaded
        jmp fatal_open
p1_loaded:
        ldx #(objbuf & $ffff)
        jsr parse_header
        bcc p1_parsed
        jmp fatal_fmt
p1_parsed:
        ; store tlen, dlen, and section offsets for mod_idx
        pha                     ; save ph_tlen
        jsr idx_x2
        tax
        pla
        sta m_tlen,x
        lda dlen_cur
        sta m_dlen,x
        lda p_undef
        sta m_undef,x
        lda p_trel
        sta m_trel,x
        lda p_drel
        sta m_drel,x
        lda p_exp
        sta m_exp,x

        ; record running text/data bases for this module
        lda T
        sta m_tbase,x
        lda D
        sta m_dbase,x

        ; accumulate T (total text size) and D (total data size)
        lda T
        clc
        adc m_tlen,x
        bcs p1_ovf
        sta T

        lda D
        clc
        adc m_dlen,x
        bcs p1_ovf
        sta D

        lda T
        clc
        adc D
        bcs p1_ovf
        sta total_sz
        cmp #(OUT_CAP + 1)
        bcc p1_next
p1_ovf:
        jmp fatal_fmt

p1_next:
        inc arg_idx
        inc mod_idx
        jmp pass1_loop

pass1_done:
; ---- Pass 2: register exports across all modules ----
        lda #0
        sta mod_idx
        lda #1
        sta arg_idx
pass2_exp_loop:
        lda mod_idx
        cmp mod_count
        bcs pass2_copy_init

        jsr reload_cur_mod
        bcc p2_exp_loaded
        jmp fatal_open
p2_exp_loaded:
        jsr idx_x2
        tax
        lda m_tbase,x
        sta mb_t
        lda m_dbase,x
        sta mb_d
        lda m_exp,x
        sta cur
        lda #(objbuf & $ffff)
        sta srcbuf
        jsr reg_exports
        bcc p2_exp_ok
        jmp fatal_dup
p2_exp_ok:
        inc arg_idx
        inc mod_idx
        jmp pass2_exp_loop

; ---- Pass 2b: copy text and data segments into outbuf ----
pass2_copy_init:
        lda #0
        sta mod_idx
        lda #1
        sta arg_idx
pass2_copy_loop:
        lda mod_idx
        cmp mod_count
        bcs pass3_init

        jsr reload_cur_mod
        bcc p2_cpy_loaded
        jmp fatal_open
p2_cpy_loaded:
        lda #(objbuf & $ffff)
        sta srcbuf
        jsr idx_x2
        tax

        ; copy text segment: src=27, dst=m_tbase[i], len=m_tlen[i]
        lda #27
        sta cur
        lda m_tbase,x
        sta dst
        lda m_tlen,x
        sta len
        jsr copy_seg

        ; copy data segment: src=27+m_tlen[i], dst=T+m_dbase[i], len=m_dlen[i]
        ; (X was clobbered by copy_seg -> re-derive index)
        jsr idx_x2
        tax
        lda #27
        clc
        adc m_tlen,x
        sta cur
        lda T
        clc
        adc m_dbase,x
        sta dst
        lda m_dlen,x
        sta len
        jsr copy_seg

        inc arg_idx
        inc mod_idx
        jmp pass2_copy_loop

; ---- Pass 3: apply text and data relocations per module ----
pass3_init:
        lda #0
        sta mod_idx
        lda #1
        sta arg_idx
pass3_loop:
        lda mod_idx
        cmp mod_count
        bcs emit_ready

        jsr reload_cur_mod
        bcc p3_loaded
        jmp fatal_open
p3_loaded:
        lda #(objbuf & $ffff)
        sta srcbuf
        jsr idx_x2
        tax

        lda m_tbase,x
        sta mb_t
        lda m_dbase,x
        sta mb_d
        lda m_undef,x
        sta m_undef_cur

        ; text relocs
        lda m_trel,x
        sta cur
        lda m_tbase,x
        sta rbase
        lda #0
        sta roff
        jsr apply_relocs
        bcc p3_trel_ok
        jmp fatal_undef
p3_trel_ok:
        ; data relocs (X was clobbered by apply_relocs -> re-derive index)
        jsr idx_x2
        tax
        lda m_drel,x
        sta cur
        lda T
        clc
        adc m_dbase,x
        sta rbase
        ; asm816 encodes data-reloc deltas module-flat (tlen+dataoff), so
        ; start roff at -tlen: accumulated deltas then land data-relative (D139)
        lda m_tlen,x
        eor #$FFFF
        inc a
        sta roff
        jsr apply_relocs
        bcc p3_drel_ok
        jmp fatal_undef
p3_drel_ok:
        inc arg_idx
        inc mod_idx
        jmp pass3_loop

emit_ready:
        jsr emit_x65
        bcc ldb_231
        jmp fatal_io
ldb_231:
        lda #0
        cop #PROC_EXIT

; ---- helpers -------------------------------------------------------
idx_x2:                         ; A = mod_idx -> A = mod_idx * 2
        lda mod_idx
        asl a
        rts

reload_cur_mod:                 ; loads argv[arg_idx] into objbuf; C=1 on error
        jsr get_arg_dp
        ldx #(objbuf & $ffff)
        jsr load_module
        rts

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
lm_l:   lda #OBJ_CAP
        sec
        sbc lm_len
        beq lm_close_err        ; object exceeds OBJ_CAP
        bcc lm_close_err        ; lm_len > OBJ_CAP (borrow): would write past objbuf
        tay
        lda lm_buf
        clc
        adc lm_len
        tax
        lda lm_fd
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
        bcs ph_bad
        clc
        adc dlen_cur
        bcs ph_bad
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
; appends each export to symtab with global value (rejects duplicates).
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
        ; reject duplicate symbol definitions
        lda re_len
        cmp #NAME_CAP
        bcc re_len_ok
        lda #NAME_CAP
re_len_ok:
        sta re_len
        sta symname_len
        jsr find_sym
        bcs re_unique
        sec
        rts
re_unique:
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
        ; no bcs here: the data-reloc path starts roff at -tlen (D139), so the
        ; first flat delta (tlen+dataoff) wraps to dataoff by design; the real
        ; bound is checked on the final rbase+roff target below
        sta roff
        ; Gap entries can precede offset zero in module-flat data tables.
        lda ar_type
        bne ar_tchk
        jmp ar_l
ar_tchk:
        ; ensure 16-bit write at rbase + roff fits within linked image
        lda roff
        clc
        adc rbase
        bcs ar_bad_off
        inc a
        beq ar_bad_off
        cmp total_sz
        bcc ar_off_ok
        beq ar_off_ok
ar_bad_off:
        jmp fatal_fmt
ar_off_ok:
        ; resolve value
        lda ar_type
        cmp #RT_WORD_TXT
        beq ar_vt
        cmp #RT_WORD_DAT
        beq ar_vd
        cmp #RT_WORD_EXT
        beq ar_ve
        jmp fatal_fmt
; Reloc value = base + symref + addend, where the addend is the word the
; producer already emitted at the site (asm816 pass 2 stores op_val minus the
; symbol value there; bare symbols => addend 0 — D141).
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
        cpy #NAME_CAP           ; symname is NAME_CAP bytes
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
        ; write u16 (base + site addend) at outbuf + rbase + roff
        lda rbase
        clc
        adc roff
        clc
        adc #(outbuf & $ffff)
        tax
        lda a:$0000,x           ; 16-bit: existing word = addend (M=1)
        clc
        adc ar_val
        sep #$20
        sta a:$0000,x           ; lo
        xba
        inx
        sta a:$0000,x           ; hi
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
        lda #2                  ; stderr
        cop #IO_WRITE
        rts

        .segment "DATA"
dpbase:      .res 2
argc_save:   .res 2
argv_dp:     .res 2
arg_idx:     .res 2
mod_count:   .res 2
mod_idx:     .res 2
m_tlen:      .res MAX_MOD * 2
m_dlen:      .res MAX_MOD * 2
m_tbase:     .res MAX_MOD * 2
m_dbase:     .res MAX_MOD * 2
m_undef:     .res MAX_MOD * 2
m_trel:      .res MAX_MOD * 2
m_drel:      .res MAX_MOD * 2
m_exp:       .res MAX_MOD * 2
T:           .res 2
D:           .res 2
total_sz:    .res 2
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
objbuf:      .res OBJ_CAP
outbuf:      .res OUT_CAP
symtab:      .res 16*16
o65_hdr:     .res 32
o65_tlv:     .res 8

msg_usage:  .byte "ld816: usage: ld816 <mod1.o65> [mod2.o65 ...]",13,10
msg_usage_len = *-msg_usage
msg_open:   .byte "ld816: cannot open module",13,10
msg_open_len = *-msg_open
msg_fmt:    .byte "ld816: bad object format",13,10
msg_fmt_len = *-msg_fmt
msg_dup:    .byte "ld816: duplicate symbol or table full",13,10
msg_dup_len = *-msg_dup
msg_undef:  .byte "ld816: undefined symbol",13,10
msg_undef_len = *-msg_undef
msg_io:     .byte "ld816: i/o error",13,10
msg_io_len = *-msg_io
