; cpp.x65 - Preprocessor for CP/Mensch (c, asm, gen dialects)
; Supports:
;   -x c|asm|gen, -o <file|->, -D name[=val], -U name, -I dir,
;   -i (case-insensitive macros), -m (gen markers)
;   %include / #include (up to 16 levels), %define / #define, %undef / #undef
;   %ifdef / %ifndef / %else / %endif (up to 16 levels), %error, %pragma
; Entry ABI: A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con.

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

DIAL_C     = 0
DIAL_ASM   = 1
DIAL_GEN   = 2

MAX_INC      = 16
MAX_COND     = 16
MAX_MAC      = 64
MAX_INC_DIRS = 8
NAME_CAP     = 32
VAL_CAP      = 128
LINE_CAP     = 256
PATH_CAP     = 128
IN_CAP       = 512
OUT_CAP      = 512

; Include stack frame stride (bytes per entry)
; +0: fd (word), +2: line_lo (word), +4: line_hi (word), +6: rlen (word), +8: ridx (word)
INC_STRIDE = 10

; Conditional stack entry bytes
; +0: active (1=emit, 0=skip), +1: any_taken (1=branch already taken)
COND_STRIDE = 2

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase & $ffff

        stx argv_dp & $ffff
        sty argc_save & $ffff

        ; Defaults
        lda #DIAL_GEN
        sta dialect & $ffff
        stz dial_explicit & $ffff
        stz out_is_stdout & $ffff
        stz out_path_ptr & $ffff
        stz in_path_ptr & $ffff
        stz case_insens & $ffff
        stz gen_markers & $ffff
        stz mac_count & $ffff
        stz inc_dir_count & $ffff
        stz inc_sp & $ffff
        stz cond_sp & $ffff
        stz outpos & $ffff
        stz line_lo & $ffff
        stz line_hi & $ffff
        stz rlen & $ffff
        stz ridx & $ffff

        lda #1
        sta arg_idx & $ffff
        sta line_lo & $ffff

        ; Parse command-line arguments (including -D, -U, -I)
        jsr parse_args
        bcs fatal_usage

        lda in_path_ptr & $ffff
        beq fatal_usage

        ; Infer dialect from extension if not set via -x
        lda dial_explicit & $ffff
        bne have_dialect
        jsr infer_dialect_from_ext
have_dialect:

        ; Self-clobber guard if writing to a named file
        lda out_is_stdout & $ffff
        bne open_io
        lda out_path_ptr & $ffff
        beq default_out_name
        jsr paths_equal
        bcc open_io
        jmp fatal_self_clobber

default_out_name:
        jsr build_default_out_name
        bcs fatal_io
        lda #(def_out_buf & $ffff)
        sta out_path_ptr & $ffff

open_io:
        ; Open root input file
        ldx in_path_ptr & $ffff
        lda #O_RDONLY
        cop #IO_OPEN
        bcs fatal_open_in
        sta cur_fd & $ffff

        ; Open output file (unless stdout '-')
        lda out_is_stdout & $ffff
        bne open_done
        ldx out_path_ptr & $ffff
        lda #(O_WRONLY | O_CREAT | O_TRUNC)
        cop #IO_OPEN
        bcs fatal_open_out
        sta out_fd & $ffff

open_done:
        ; Emit initial line marker for root file
        lda #1
        sta marker_flag & $ffff
        lda in_path_ptr & $ffff
        sta marker_file & $ffff
        jsr emit_line_marker
        bcs fatal_io

main_file_loop:
        jsr read_next_line
        bcs handle_eof_or_pop

        jsr inc_line_num
        jsr is_emitting
        sta emit_active & $ffff

        ; Check if line starts with dialect directive character
        jsr trim_leading_ws
        stx line_lead_idx & $ffff
        cmp llen & $ffff
        bcs pass_through_line

        sep #$20
        ldx line_lead_idx & $ffff
        lda linebuf & $ffff,x
        sta first_ch & $ffff
        rep #$30

        jsr is_directive_char
        bcc pass_through_line

        ; Advance past directive char and whitespace
        inc line_lead_idx & $ffff
        jsr skip_ws_from_lead
        jsr handle_directive
        bcs fatal_diag
        bra main_file_loop

pass_through_line:
        lda emit_active & $ffff
        beq main_file_loop
        jsr expand_and_emit_line
        bcs fatal_io
        bra main_file_loop

handle_eof_or_pop:
        jsr flush_outbuf
        bcs fatal_io

        lda inc_sp & $ffff
        beq all_done

        lda cur_fd & $ffff
        cop #IO_CLOSE

        jsr pop_include_frame
        lda #2
        sta marker_flag & $ffff
        lda in_path_ptr & $ffff
        sta marker_file & $ffff
        jsr emit_line_marker
        bcs fatal_io
        bra main_file_loop

all_done:
        lda out_is_stdout & $ffff
        bne exit_ok
        lda out_fd & $ffff
        cop #IO_CLOSE

exit_ok:
        lda #0
        cop #PROC_EXIT

fatal_usage:
        lda #(msg_usage & $ffff)
        ldx #msg_usage_len
        jsr write_err
        lda #2
        cop #PROC_EXIT

fatal_self_clobber:
        lda #(msg_clobber & $ffff)
        ldx #msg_clobber_len
        jsr write_err
        lda #2
        cop #PROC_EXIT

fatal_open_in:
        lda #(msg_open_in & $ffff)
        ldx #msg_open_in_len
        jsr write_err
        lda #2
        cop #PROC_EXIT

fatal_open_out:
        lda #(msg_open_out & $ffff)
        ldx #msg_open_out_len
        jsr write_err
        lda #2
        cop #PROC_EXIT

fatal_diag:
        jsr flush_outbuf
        lda #(msg_dir_err & $ffff)
        ldx #msg_dir_err_len
        jsr write_err
        lda #1
        cop #PROC_EXIT

fatal_io:
        lda #(msg_io_err & $ffff)
        ldx #msg_io_err_len
        jsr write_err
        lda #2
        cop #PROC_EXIT

; -------------------------------------------------------------------
; parse_args: parses -x, -o, -D, -U, -I, -i, -m, -k, and <input>.
; Supports both "-DNAME=VAL" and "-D" "NAME=VAL" forms.
; Returns C=0 on ok, C=1 on invalid flag/arg.
; -------------------------------------------------------------------
parse_args:
pa_loop:
        lda arg_idx & $ffff
        cmp argc_save & $ffff
        bcs pa_ok

        jsr get_argv_ptr
        sta cur_arg & $ffff

        sep #$20
        ldx cur_arg & $ffff
        lda $0000,x
        cmp #'-'
        bne pa_pos_8
        inx
        lda $0000,x
        beq pa_pos_8
        cmp #'x'
        beq pa_flag_x
        cmp #'o'
        beq pa_flag_o
        cmp #'D'
        beq pa_flag_d
        cmp #'U'
        beq pa_flag_u
        cmp #'I'
        beq pa_flag_incdir
        cmp #'i'
        beq pa_flag_i
        cmp #'m'
        beq pa_flag_m
        cmp #'k'
        beq pa_flag_k
        rep #$30
        sec
        rts

pa_pos_8:
        rep #$30
        lda cur_arg & $ffff
        sta in_path_ptr & $ffff
        inc arg_idx & $ffff
        bra pa_loop

pa_flag_x:
        rep #$30
        jsr get_attached_or_next_arg
        bcs pa_bad
        sta tmp_ptr & $ffff
        sep #$20
        ldx tmp_ptr & $ffff
        lda $0000,x
        cmp #'c'
        beq pa_set_c
        cmp #'a'
        beq pa_set_asm
        cmp #'g'
        beq pa_set_gen
        rep #$30
pa_bad:
        sec
        rts

pa_set_c:
        rep #$30
        lda #DIAL_C
        bra pa_store_dial
pa_set_asm:
        rep #$30
        lda #DIAL_ASM
        bra pa_store_dial
pa_set_gen:
        rep #$30
        lda #DIAL_GEN
pa_store_dial:
        sta dialect & $ffff
        lda #1
        sta dial_explicit & $ffff
        inc arg_idx & $ffff
        bra pa_loop

pa_flag_o:
        rep #$30
        jsr get_attached_or_next_arg
        bcs pa_bad
        sta tmp_ptr & $ffff
        sep #$20
        ldx tmp_ptr & $ffff
        lda $0000,x
        cmp #'-'
        bne pa_o_file
        inx
        lda $0000,x
        bne pa_o_file
        rep #$30
        lda #1
        sta out_is_stdout & $ffff
        inc arg_idx & $ffff
        bra pa_loop

pa_o_file:
        rep #$30
        lda tmp_ptr & $ffff
        sta out_path_ptr & $ffff
        stz out_is_stdout & $ffff
        inc arg_idx & $ffff
        bra pa_loop

pa_flag_d:
        rep #$30
        jsr get_attached_or_next_arg
        bcs pa_bad
        jsr apply_define_arg
        bcs pa_bad
        inc arg_idx & $ffff
        bra pa_loop

pa_flag_u:
        rep #$30
        jsr get_attached_or_next_arg
        bcs pa_bad
        jsr apply_undef_arg
        inc arg_idx & $ffff
        bra pa_loop

pa_flag_incdir:
        rep #$30
        jsr get_attached_or_next_arg
        bcs pa_bad
        jsr add_include_dir
        bcs pa_bad
        inc arg_idx & $ffff
        bra pa_loop

pa_flag_i:
        rep #$30
        lda #1
        sta case_insens & $ffff
        inc arg_idx & $ffff
        bra pa_loop

pa_flag_m:
        rep #$30
        lda #1
        sta gen_markers & $ffff
        inc arg_idx & $ffff
        bra pa_loop

pa_flag_k:
        rep #$30
        inc arg_idx & $ffff
        bra pa_loop

pa_ok:
        rep #$30
        clc
        rts

; -------------------------------------------------------------------
; get_attached_or_next_arg: given cur_arg pointing to "-X...", returns
; pointer in A to "..." if non-empty, else advances arg_idx and returns
; argv[arg_idx]. Returns C=1 if missing next arg.
; -------------------------------------------------------------------
get_attached_or_next_arg:
        lda cur_arg & $ffff
        inc a
        inc a                   ; skip '-' and flag letter
        sta opt_p & $ffff
        sep #$20
        ldx opt_p & $ffff
        lda $0000,x
        bne gaona_attached
        rep #$30
        inc arg_idx & $ffff
        lda arg_idx & $ffff
        cmp argc_save & $ffff
        bcs gaona_err
        jsr get_argv_ptr
        clc
        rts

gaona_attached:
        rep #$30
        lda opt_p & $ffff
        clc
        rts

gaona_err:
        sec
        rts

; -------------------------------------------------------------------
; apply_define_arg: A = NUL-terminated "NAME" or "NAME=VALUE".
; Inserts into macro table (default value "1" if no '=').
; -------------------------------------------------------------------
apply_define_arg:
        sta def_arg_p & $ffff
        lda mac_count & $ffff
        cmp #MAX_MAC
        bcs ada_err

        ; Copy NAME up to '=' or NUL into tok_name
        lda def_arg_p & $ffff
        sta scan_ptr & $ffff
        ldy #0
        stz has_eq & $ffff

ada_name_loop:
        sep #$20
        ldx scan_ptr & $ffff
        lda $0000,x
        beq ada_name_done_8
        cmp #'='
        beq ada_eq_8
        cpy #NAME_CAP-1
        bcs ada_name_adv_8
        sta tok_name & $ffff,y
        iny
ada_name_adv_8:
        rep #$30
        inc scan_ptr & $ffff
        bra ada_name_loop

ada_eq_8:
        rep #$30
        lda #1
        sta has_eq & $ffff
        inc scan_ptr & $ffff
        bra ada_name_stored

ada_name_done_8:
        rep #$30
ada_name_stored:
        cpy #0
        beq ada_err
        sep #$20
        lda #0
        sta tok_name & $ffff,y
        rep #$30

        ; Store name in mac_names[mac_count]
        lda mac_count & $ffff
        jsr mac_name_addr
        sta dst_ptr & $ffff
        ldy #0
ada_cp_n:
        sep #$20
        lda tok_name & $ffff,y
        ldx dst_ptr & $ffff
        sta $0000,x
        beq ada_cp_n_done_8
        rep #$30
        inc dst_ptr & $ffff
        iny
        bra ada_cp_n

ada_cp_n_done_8:
        rep #$30

        ; Store value in mac_bodies[mac_count]
        lda mac_count & $ffff
        jsr mac_body_addr
        sta dst_ptr & $ffff

        lda has_eq & $ffff
        beq ada_default_one

        ldy #0
ada_val_loop:
        sep #$20
        ldx scan_ptr & $ffff
        lda $0000,x
        beq ada_val_end_8
        cpy #VAL_CAP-1
        bcs ada_val_end_8
        ldx dst_ptr & $ffff
        sta $0000,x
        rep #$30
        inc dst_ptr & $ffff
        inc scan_ptr & $ffff
        iny
        bra ada_val_loop

ada_val_end_8:
        sep #$20
        lda #0
        ldx dst_ptr & $ffff
        sta $0000,x
        rep #$30
        bra ada_inc

ada_default_one:
        sep #$20
        lda #'1'
        ldx dst_ptr & $ffff
        sta $0000,x
        inx
        lda #0
        sta $0000,x
        rep #$30

ada_inc:
        inc mac_count & $ffff
        clc
        rts

ada_err:
        sec
        rts

; -------------------------------------------------------------------
; apply_undef_arg: A = NUL-terminated macro name.
; -------------------------------------------------------------------
apply_undef_arg:
        sta scan_ptr & $ffff
        ldy #0
aua_cp:
        sep #$20
        ldx scan_ptr & $ffff
        lda $0000,x
        beq aua_done_8
        cpy #NAME_CAP-1
        bcs aua_done_8
        sta tok_name & $ffff,y
        rep #$30
        inc scan_ptr & $ffff
        iny
        bra aua_cp
aua_done_8:
        lda #0
        sta tok_name & $ffff,y
        rep #$30
        jsr find_macro_index
        bcc aua_ok
        jsr mac_name_addr
        tax
        sep #$20
        lda #0
        sta $0000,x
        rep #$30
aua_ok:
        clc
        rts

; -------------------------------------------------------------------
; add_include_dir: A = NUL-terminated directory path.
; Stores into inc_dirs[inc_dir_count * PATH_CAP].
; -------------------------------------------------------------------
add_include_dir:
        sta scan_ptr & $ffff
        lda inc_dir_count & $ffff
        cmp #MAX_INC_DIRS
        bcs aid_err

        jsr inc_dir_addr
        sta dst_ptr & $ffff
        ldy #0
aid_loop:
        sep #$20
        ldx scan_ptr & $ffff
        lda $0000,x
        beq aid_end_8
        cpy #PATH_CAP-2
        bcs aid_end_8
        ldx dst_ptr & $ffff
        sta $0000,x
        rep #$30
        inc dst_ptr & $ffff
        inc scan_ptr & $ffff
        iny
        bra aid_loop

aid_end_8:
        lda #0
        ldx dst_ptr & $ffff
        sta $0000,x
        rep #$30
        inc inc_dir_count & $ffff
        clc
        rts

aid_err:
        sec
        rts

inc_dir_addr:
        ; A = index -> A = (inc_dirs & $ffff) + index * PATH_CAP
        cmp #0
        beq ida_zero
        tay
        lda #0
ida_mul:
        clc
        adc #PATH_CAP
        dey
        bne ida_mul
        clc
        adc #(inc_dirs & $ffff)
        rts
ida_zero:
        lda #(inc_dirs & $ffff)
        rts

; -------------------------------------------------------------------
; get_argv_ptr / infer_dialect_from_ext / paths_equal / build_default_out_name
; -------------------------------------------------------------------
get_argv_ptr:
        lda arg_idx & $ffff
        asl a
