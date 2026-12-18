; ld816.asm — Phase 3 step 3: on-target o65 linker (single-bank 'simple' mode).
; Links .o65 modules and indexed .a65 libraries (see tools/host/mkldobj.py)
; into a .x65 executable (mode obj=0, simple, bsszero) written to fd 1.
; Cross-module references resolve at link time to within-bank 16-bit offsets
; (the PROC_NEW loader re-bases the whole region, so the output has no relocs).
;
; Usage: ld816 <input.o65|library.a65> [...]  (output on stdout)
; Entry ABI: DP+$10 = argc, DP+$12 = argv table offset ($E0), strings at DP $70.

        .setcpu "65816"
        .p816
        .smart  on
        .macpack longbranch

PROC_EXIT  = 4
PROC_YIELD = 6
IO_OPEN    = 60
IO_CLOSE   = 62
IO_READ    = 64
IO_WRITE   = 66
IO_SEEK    = 68

O_RDONLY   = $0001
EAGAIN     = 11

PTR        = $02        ; DP scratch pointer cell (DP $40+ is the kernel fd table)
PATH_DP    = $14        ; (reserved) DP staging for kernel-facing paths

IO_CHUNK   = 512
MAX_MOD    = 8
MAX_SYM    = 64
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
        sep #$20
        lda $01
        ora #2
        sta $01
        rep #$30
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
        stz c_image & $ffff
        jsr discover_inputs
        jsr select_libraries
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

        jsr reload_cur_mod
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
        lda p_undef+2
        sta m_undef_hi,x
        lda p_trel
        sta m_trel,x
        lda p_trel+2
        sta m_trel_hi,x
        lda p_drel
        sta m_drel,x
        lda p_drel+2
        sta m_drel_hi,x
        lda p_exp
        sta m_exp,x
        lda p_exp+2
        sta m_exp_hi,x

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
        bra p1_next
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
        lda m_exp_hi,x
        sta cur+2
        jsr reg_exports
        bcc p2_exp_ok
        jmp fatal_dup
p2_exp_ok:
        inc arg_idx
        inc mod_idx
        jmp pass2_exp_loop

; ---- Pass 3: emit relocated text, then relocated data ----
pass2_copy_init:
        lda c_image & $ffff
        beq pass2_size_ok
        lda total_sz & $ffff
        cmp #$C000
        beq pass2_size_ok
        jcs fatal_c_size
pass2_size_ok:
        jsr emit_x65
        jcs fatal_io
        lda #0
        sta segment_kind
stream_pass:
        lda #0
        sta mod_idx
stream_modules:
        lda mod_idx
        cmp mod_count
        jcs stream_pass_done

        jsr reload_cur_mod
        jcs fatal_open
        jsr idx_x2
        tax
        lda m_tbase,x
        sta mb_t
        lda m_dbase,x
        sta mb_d
        lda m_undef,x
        sta m_undef_cur
        lda m_undef_hi,x
        sta m_undef_cur+2
        lda segment_kind
        bne stream_data
        lda #27
        sta source_cur
        lda #0
        sta source_cur+2
        sta roff
        sta segment_bias
        lda m_tlen,x
        sta segment_len
        lda m_trel,x
        sta reloc_cur
        lda m_trel_hi,x
        sta reloc_cur+2
        bra stream_segment_ready
stream_data:
        lda #27
        clc
        adc m_tlen,x
        sta source_cur
        lda #0
        adc #0
        sta source_cur+2
        lda m_dlen,x
        sta segment_len
        lda m_drel,x
        sta reloc_cur
        lda m_drel_hi,x
        sta reloc_cur+2
        lda m_tlen,x
        sta segment_bias
        lda #0
        sta roff
stream_segment_ready:
        jsr emit_segment
        inc mod_idx
        jmp stream_modules
stream_pass_done:
        lda segment_kind
        bne stream_done
        inc segment_kind
        jmp stream_pass
stream_done:
        lda #0
        cop #PROC_EXIT

; ---- helpers -------------------------------------------------------
; Build the initial module list from object arguments and remember libraries.
discover_inputs:
        lda #0
        sta mod_count
        sta lib_count
        sta lm_fd
        lda #1
        sta arg_idx
di_loop:
        lda arg_idx
        cmp argc_save
        jcs di_done
        jsr get_arg_dp
        jsr open_dp_path
        jcs fatal_open
        sta di_fd
        ldx #(objbuf & $ffff)
        ldy #4
        cop #IO_READ
        jcs fatal_open
        cmp #4
        jne fatal_fmt
        lda di_fd
        cop #IO_CLOSE
        jcs fatal_open
        lda objbuf
        cmp #$0001
        bne di_library
        lda objbuf+2
        cmp #$366F
        jne fatal_fmt
        lda mod_count
        asl a
        tax
        lda arg_idx
        sta m_arg,x
        lda #0
        sta m_off_lo,x
        sta m_off_hi,x
        lda #$FFFF
        sta m_size_lo,x
        sta m_size_hi,x
        inc mod_count
        bra di_next
di_library:
        cmp #$3661
        jne fatal_fmt
        lda objbuf+2
        cmp #$0235
        jne fatal_fmt
        lda lib_count
        asl a
        tax
        lda arg_idx
        sta lib_arg,x
        inc lib_count
di_next:
        inc arg_idx
        jmp di_loop
di_done:
        rts

; Rebuild the definition set and pull one indexed member at a time until
; no selected module has an unresolved name supplied by an archive.
select_libraries:
sl_restart:
        lda #0
        sta sym_count
        sta mod_idx
        sta T
        sta mb_t
        sta mb_d
sl_exports:
        lda mod_idx
        cmp mod_count
        bcs sl_undef_init
        jsr reload_cur_mod
        jcs fatal_open
        ldx #(objbuf & $ffff)
        jsr parse_header
        jcs fatal_fmt
        lda p_exp
        sta cur
        lda p_exp+2
        sta cur+2
        jsr reg_exports
        jcs fatal_dup
        inc mod_idx
        bra sl_exports
sl_undef_init:
        lda #0
        sta mod_idx
sl_modules:
        lda mod_idx
        cmp mod_count
        jcs sl_done
        jsr reload_cur_mod
        jcs fatal_open
        ldx #(objbuf & $ffff)
        jsr parse_header
        jcs fatal_fmt
        lda p_undef
        sta cur
        lda p_undef+2
        sta cur+2
        jsr rd16
        sta sl_n
sl_names:
        lda sl_n
        beq sl_next
        dec sl_n
        jsr rd8
        sta sl_len
        sta symname_len
        ldy #0
sl_name:
        cpy sl_len
        bcs sl_name_done
        jsr rd8
        cpy #NAME_CAP
        bcs sl_name_skip
        sep #$20
        sta symname,y
        rep #$30
sl_name_skip:
        iny
        bra sl_name
sl_name_done:
        lda symname_len
        cmp #(NAME_CAP+1)
        bcs sl_names
        jsr find_sym
        bcc sl_names
        lda cur
        sta sl_cur
        lda cur+2
        sta sl_cur+2
        jsr find_library_member
        jcc sl_restart
        jsr reload_cur_mod
        jcs fatal_open
        lda sl_cur
        sta cur
        lda sl_cur+2
        sta cur+2
        bra sl_names
sl_next:
        inc mod_idx
        jmp sl_modules
sl_done:
        rts

; Search each version-2 archive's on-disk index for symname. C=0 when a
; previously unselected member was appended, C=1 when none provides it.
find_library_member:
        lda lm_fd
        beq fl_start
        cop #IO_CLOSE
        lda #0
        sta lm_fd
fl_start:
        lda #0
        sta fl_lib
fl_library:
        lda fl_lib
        cmp lib_count
        jcs fl_not_found
        asl a
        tax
        lda lib_arg,x
        sta arg_idx
        sta fl_arg
        jsr get_arg_dp
        jsr open_dp_path
        jcs fatal_open
        sta fl_fd
        ldx #(fl_header & $ffff)
        ldy #10
        cop #IO_READ
        jcs fatal_open
        cmp #10
        jne fatal_fmt
        lda fl_header
        cmp #$3661
        jne fatal_fmt
        lda fl_header+2
        cmp #$0235
        jne fatal_fmt
        lda fl_header+8
        bne fl_header_ok
        lda fl_header+6
        cmp #10
        jcc fatal_fmt
fl_header_ok:
        lda fl_fd
        ldx fl_header+6
        ldy fl_header+8
        cop #IO_SEEK
        jcs fatal_fmt
fl_entry:
        jsr fl_rd8
        jeq fl_next_lib
        sta fl_len
        cmp symname_len
        beq fl_equal_len
        lda #0
        bra fl_set_equal
fl_equal_len:
        lda #1
fl_set_equal:
        sta fl_equal
        ldy #0
fl_name:
        jsr fl_rd8
        cpy #NAME_CAP
        bcs fl_name_different
        sep #$20
        cmp symname,y
        rep #$30
        beq fl_name_next
fl_name_different:
        lda #0
        sta fl_equal
fl_name_next:
        iny
        cpy fl_len
        bcc fl_name
        jsr fl_rd16
        sta fl_off
        jsr fl_rd16
        sta fl_off+2
        jsr fl_rd16
        sta fl_size
        jsr fl_rd16
        sta fl_size+2
        lda fl_equal
        beq fl_entry
        lda #0
        sta fl_i
fl_check:
        lda fl_i
        cmp mod_count
        bcs fl_add
        asl a
        tax
        lda m_arg,x
        cmp fl_arg
        bne fl_check_next
        lda m_off_lo,x
        cmp fl_off
        bne fl_check_next
        lda m_off_hi,x
        cmp fl_off+2
        beq fl_entry
fl_check_next:
        inc fl_i
        bra fl_check
fl_add:
        lda fl_off+2
        bne fl_off_ok
        lda fl_off
        cmp #10
        jcc fatal_fmt
fl_off_ok:
        lda fl_size+2
        bne fl_size_ok
        lda fl_size
        cmp #26
        jcc fatal_fmt
fl_size_ok:
        lda fl_off
        clc
        adc fl_size
        sta fl_end
        lda fl_off+2
        adc fl_size+2
        jcs fatal_fmt
        cmp fl_header+8
        bcc fl_end_ok
        jne fatal_fmt
        lda fl_end
        cmp fl_header+6
        bcc fl_end_ok
        beq fl_end_ok
        jmp fatal_fmt
fl_end_ok:
        lda mod_count
        cmp #MAX_MOD
        jcs fatal_fmt
        asl a
        tax
        lda fl_arg
        sta m_arg,x
        lda fl_off
        sta m_off_lo,x
        lda fl_off+2
        sta m_off_hi,x
        lda fl_size
        sta m_size_lo,x
        lda fl_size+2
        sta m_size_hi,x
        inc mod_count
        lda fl_fd
        cop #IO_CLOSE
        jcs fatal_open
        clc
        rts
fl_next_lib:
        lda fl_fd
        cop #IO_CLOSE
        jcs fatal_open
        inc fl_lib
        jmp fl_library
fl_not_found:
        sec
        rts

fl_rd8:
        sty fl_y
        lda fl_fd
        ldx #(fl_byte & $ffff)
        ldy #1
        cop #IO_READ
        jcs fatal_fmt
        cmp #1
        jne fatal_fmt
        ldy fl_y
        lda fl_byte
        and #$00FF
        rts
fl_rd16:
        jsr fl_rd8
        sta fl_lo
        jsr fl_rd8
        xba
        and #$FF00
        ora fl_lo
        rts

idx_x2:                         ; A = mod_idx -> A = mod_idx * 2
        lda mod_idx
        asl a
        rts

reload_cur_mod:
        jsr idx_x2
        tax
        lda m_arg,x
        sta arg_idx
        lda m_off_lo,x
        sta lm_off
        lda m_off_hi,x
        sta lm_off+2
        lda m_size_lo,x
        sta lm_size
        lda m_size_hi,x
        sta lm_size+2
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

load_module:                    ; A = path DP off, X = header buffer; C=1 err
        sta lm_path
        stx lm_buf
        lda lm_fd
        beq lm_open
        cop #IO_CLOSE
lm_open:
        lda #0
        sta lm_fd
        lda lm_path
        jsr open_dp_path
        bcs lm_err
        sta lm_fd
        lda #0
        sta rd_valid
        lda lm_fd
        ldx lm_off
        ldy lm_off+2
        cop #IO_SEEK
        bcs lm_close_err
        lda lm_size+2
        bne lm_size_ok
        lda lm_size
        cmp #26
        bcc lm_close_err
lm_size_ok:
        lda #0
        sta lm_read
lm_header_loop:
        lda lm_buf
        clc
        adc lm_read
        tax
        lda #26
        sec
        sbc lm_read
        tay
        lda lm_fd
        cop #IO_READ
        bcs lm_close_err
        cmp #0
        beq lm_close_err
        clc
        adc lm_read
        sta lm_read
        cmp #26
        bcc lm_header_loop
        clc
        rts
lm_close_err:
        lda lm_fd
        cop #IO_CLOSE
        lda #0
        sta lm_fd
lm_err: sec
        rts

; ---- object parsing ------------------------------------------------
; parse_header: X = obj buf. Validates magic + obj mode, reads tlen/dlen,
; walks undef/reloc sections. -> C=1 bad; A = tlen, dlen_cur, p_* set.
parse_header:
        stx ph_buf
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
        jne ph_bad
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
        lda #26
        sta cur
        lda #0
        sta cur+2
        jsr rd8
        jne ph_bad
        ; cursor = 27 + tlen + dlen (26-byte header + 1 TLV terminator)
        lda #27
        clc
        adc ph_tlen
        sta cur
        lda #0
        adc #0
        sta cur+2
        lda cur
        clc
        adc dlen_cur
        sta cur
        lda cur+2
        adc #0
        sta cur+2
        ; undefs: count u16, then per name: len + chars
        lda cur
        sta p_undef
        lda cur+2
        sta p_undef+2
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
        lda cur+2
        sta p_trel+2
        jsr walk_relocs
        ; data reloc table
        lda cur
        sta p_drel
        lda cur+2
        sta p_drel+2
        jsr walk_relocs
        ; exports follow
        lda cur
        sta p_exp
        lda cur+2
        sta p_exp+2
        lda ph_tlen
        clc
        rts
ph_bad: sec
        rep #$30
        rts

; walk_relocs: at cur, skip a reloc table (delta 0 terminates)
walk_relocs:
        jsr rd8
        bne wr_e
        rts
wr_e:   jsr rd8               ; type
        jsr rd16              ; symref
        bra walk_relocs

; rd8/rd16: read at cur from the current file through a 512-byte window.
rd8:    sty rd_save_y
        lda rd_valid
        beq rd_refill
        lda cur+2
        cmp rd_base+2
        bne rd_refill
        lda cur
        cmp rd_base
        bcc rd_refill
        sec
        sbc rd_base
        cmp rd_len
        bcc rd_cached
rd_refill:
        lda cur
        sta rd_base
        lda cur+2
        sta rd_base+2
        lda #1
        sta rd_valid
        lda cur+2
        cmp lm_size+2
        bcc rd_check_remaining
        bne rd_io_error
        lda cur
        cmp lm_size
        bcs rd_io_error
rd_check_remaining:
        lda lm_size
        sec
        sbc cur
        sta rd_remaining
        lda lm_size+2
        sbc cur+2
        bne rd_full_read
        lda rd_remaining
        cmp #IO_CHUNK
        bcc rd_read_size
rd_full_read:
        lda #IO_CHUNK
rd_read_size:
        sta rd_request
        lda lm_off
        clc
        adc cur
        tax
        lda lm_off+2
        adc cur+2
        bcs rd_io_error
        tay
        lda lm_fd
        cop #IO_SEEK
        bcs rd_io_error
        lda lm_fd
        ldx #(rd_buf & $ffff)
        ldy rd_request
        cop #IO_READ
        bcs rd_io_error
        sta rd_len
        beq rd_io_error
rd_cached:
        lda cur
        sec
        sbc rd_base
        clc
        adc #(rd_buf & $ffff)
        tax
        sep #$20
        rep #$10
        lda a:$0000,x
        rep #$30
        and #$00FF
        pha
        inc cur
        bne rd_advanced
        inc cur+2
        beq rd_io_error
rd_advanced:
        ldy rd_save_y
        pla
        rts
rd_io_error:
        jmp fatal_fmt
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

; reg_exports: cur = p_exp, mb_t/mb_d = module bases.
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
        lda re_len
        cmp #5
        bne re_main_done
        lda symname & $ffff
        cmp #$6D5F
        bne re_main_done
        lda symname+2 & $ffff
        cmp #$6961
        bne re_main_done
        sep #$20
        lda symname+4 & $ffff
        cmp #'n'
        rep #$30
        bne re_main_done
        lda #1
        sta c_image & $ffff
re_main_done:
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

; Stream one segment, applying its ordered relocation records before output.
emit_segment:
        lda #0
        sta segment_pos
        sta stream_used
es_reloc:
        lda reloc_cur
        sta cur
        lda reloc_cur+2
        sta cur+2
        jsr rd8
        jeq es_rest
        sta ar_delta
        jsr rd8
        sta ar_type
        jsr rd16
        sta ar_sym
        lda cur
        sta reloc_cur
        lda cur+2
        sta reloc_cur+2
        lda roff
        clc
        adc ar_delta
        jcs fatal_fmt
        sta roff
        lda ar_type
        beq es_reloc            ; delta-splitting gap
        lda roff
        sec
        sbc segment_bias
        jcc fatal_fmt
        sta patch_off
        cmp segment_pos
        jcc fatal_fmt
        inc a
        jeq fatal_fmt
        cmp segment_len
        jcs fatal_fmt
        lda patch_off
        sec
        sbc segment_pos
        sta es_count
        jsr es_copy
        jsr rd16                ; existing word is the relocation addend
        sta ar_addend
        lda cur
        sta source_cur
        lda cur+2
        sta source_cur+2
        inc segment_pos
        inc segment_pos
        jsr resolve_reloc
        clc
        adc ar_addend
        sta ar_val
        jsr stream_byte
        lda ar_val
        xba
        jsr stream_byte
        jmp es_reloc
es_rest:
        lda segment_len
        sec
        sbc segment_pos
        sta es_count
        jsr es_copy
        lda #1
        ldx #(stream_buf & $ffff)
        ldy stream_used
        jsr write_all
        jcs fatal_io
        rts

es_copy:
        lda source_cur
        sta cur
        lda source_cur+2
        sta cur+2
es_copy_loop:
        lda es_count
        beq es_copy_done
        jsr rd8
        jsr stream_byte
        inc segment_pos
        dec es_count
        bra es_copy_loop
es_copy_done:
        lda cur
        sta source_cur
        lda cur+2
        sta source_cur+2
        rts

stream_byte:
        ldx stream_used
        sep #$20
        sta stream_buf,x
        rep #$30
        inc stream_used
        lda stream_used
        cmp #IO_CHUNK
        bcc stream_byte_done
        lda #1
        ldx #(stream_buf & $ffff)
        ldy #IO_CHUNK
        jsr write_all
        jcs fatal_io
        lda #0
        sta stream_used
stream_byte_done:
        rts

; Resolve the relocation value; its existing word is added by emit_segment.
resolve_reloc:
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
        rts
ar_vd:  lda T
        clc
        adc mb_d
        clc
        adc ar_sym
        rts
ar_ve:
        lda m_undef_cur
        sta cur
        lda m_undef_cur+2
        sta cur+2
        jsr rd16
        cmp ar_sym
        jcc fatal_fmt
        jeq fatal_fmt
        lda #0
        sta un_n
un_s:   lda un_n
        cmp ar_sym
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
        cmp #(NAME_CAP+1)
        jcs fatal_undef
        ldy #0
un_cp:  cpy symname_len
        bcs un_cd
        jsr rd8
        sep #$20
        sta symname,y
        rep #$30
        iny
        bra un_cp
un_cd:  jsr find_sym
        jcs fatal_undef
        rts

; emit_x65: 26-byte header (mode $8A00 exec) and 7-byte TLV.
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
        jsr write_all
        bcs eo_err
        lda #1
        ldx #(o65_tlv & $ffff)
        ldy #7
        jsr write_all
        bcs eo_err
        clc
        rts
eo_err: sec
        rts

; Write in bounded chunks and handle partial writes.
write_all:
        sta wa_fd
        stx wa_buf
        sty wa_left
wa_next:
        lda wa_left
        beq wa_done
        cmp #IO_CHUNK
        bcc wa_len
        lda #IO_CHUNK
wa_len: tay
        lda wa_fd
        ldx wa_buf
        cop #IO_WRITE
        bcs wa_retry
        cmp #0
        beq wa_error
        sta wa_n
        clc
        adc wa_buf
        sta wa_buf
        lda wa_left
        sec
        sbc wa_n
        sta wa_left
        bra wa_next
wa_retry:
        sep #$20
        lda $00
        cmp #EAGAIN
        rep #$30
        bne wa_error
        ; The scheduler's yield path does not preserve DBR.
        phb
        cop #PROC_YIELD
        plb
        bra wa_next
wa_done:
        clc
        rts
wa_error:
        sec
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
fatal_c_size:
        lda #(msg_c_size & $ffff)
        ldx #msg_c_size_len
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
m_arg:       .res MAX_MOD * 2
m_off_lo:    .res MAX_MOD * 2
m_off_hi:    .res MAX_MOD * 2
m_size_lo:   .res MAX_MOD * 2
m_size_hi:   .res MAX_MOD * 2
lib_arg:     .res MAX_MOD * 2
lib_count:   .res 2
di_fd:       .res 2
sl_n:        .res 2
sl_len:      .res 2
sl_cur:      .res 4
fl_lib:      .res 2
fl_fd:       .res 2
fl_arg:      .res 2
fl_header:   .res 10
fl_len:      .res 2
fl_equal:    .res 2
fl_i:        .res 2
fl_off:      .res 4
fl_size:     .res 4
fl_end:      .res 2
fl_y:        .res 2
fl_byte:     .res 2
fl_lo:       .res 2
m_tlen:      .res MAX_MOD * 2
m_dlen:      .res MAX_MOD * 2
m_tbase:     .res MAX_MOD * 2
m_dbase:     .res MAX_MOD * 2
m_undef:     .res MAX_MOD * 2
m_undef_hi:  .res MAX_MOD * 2
m_trel:      .res MAX_MOD * 2
m_trel_hi:   .res MAX_MOD * 2
m_drel:      .res MAX_MOD * 2
m_drel_hi:   .res MAX_MOD * 2
m_exp:       .res MAX_MOD * 2
m_exp_hi:    .res MAX_MOD * 2
T:           .res 2
D:           .res 2
total_sz:    .res 2
c_image:     .res 2
cur:         .res 4
roff:        .res 2
segment_kind: .res 2
segment_len: .res 2
segment_pos: .res 2
segment_bias: .res 2
patch_off:   .res 2
source_cur:  .res 4
reloc_cur:   .res 4
es_count:    .res 2
stream_used: .res 2
mb_t:        .res 2
mb_d:        .res 2
m_undef_cur: .res 4
dlen_cur:    .res 2
p_undef:     .res 4
p_trel:      .res 4
p_drel:      .res 4
p_exp:       .res 4
ph_buf:      .res 2
ph_tlen:     .res 2
ph_n:        .res 2
ph_l:        .res 2
ph_lo:       .res 2
lm_path:     .res 2
lm_buf:      .res 2
lm_fd:       .res 2
lm_read:     .res 2
lm_off:      .res 4
lm_size:     .res 4
rd_base:     .res 4
rd_valid:    .res 2
rd_len:      .res 2
rd_save_y:   .res 2
rd_request:  .res 2
rd_remaining: .res 2
re_n:        .res 2
re_len:      .res 2
re_seg:      .res 2
re_off:      .res 2
re_val:      .res 2
ar_delta:    .res 2
ar_type:     .res 2
ar_sym:      .res 2
ar_val:      .res 2
ar_addend:   .res 2
un_n:        .res 2
un_l:        .res 2
fs_i:        .res 2
sym_count:   .res 2
symname_len: .res 2
t1:          .res 2
wa_fd:       .res 2
wa_buf:      .res 2
wa_left:     .res 2
wa_n:        .res 2
symname:     .res NAME_CAP
objbuf:      .res 26
rd_buf:      .res IO_CHUNK
stream_buf:  .res IO_CHUNK
symtab:      .res MAX_SYM*16
o65_hdr:     .res 32
o65_tlv:     .res 8

msg_usage:  .byte "ld816: usage: ld816 <input.o65|library.a65> [...]",13,10
msg_usage_len = *-msg_usage
msg_open:   .byte "ld816: cannot open module",13,10
msg_open_len = *-msg_open
msg_fmt:    .byte "ld816: bad object format",13,10
msg_fmt_len = *-msg_fmt
msg_dup:    .byte "ld816: duplicate symbol or table full",13,10
msg_dup_len = *-msg_dup
msg_c_size: .byte "ld816: C image exceeds $BFFF",13,10
msg_c_size_len = *-msg_c_size
msg_undef:  .byte "ld816: undefined symbol",13,10
msg_undef_len = *-msg_undef
msg_io:     .byte "ld816: i/o error",13,10
msg_io_len = *-msg_io
