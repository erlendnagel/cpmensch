; make.x65 - Build driver for CP/Mensch
; Model: Makefile parsing, dependency graph walking, timestamp evaluation,
; pattern rules, automatic variables ($@, $<, $*), variable expansion, and
; serial task execution via PROC_NEW (COP 0) and PROC_WAIT (COP 2).
;
; Usage: make [-f makefile] [-n] [-k] [-B] [-C dir] [VAR=value] [targets...]
; Entry ABI: A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con.

        .setcpu "65816"
        .p816
        .smart  on

PROC_NEW   = 0
PROC_WAIT  = 2
PROC_EXIT  = 4
IO_OPEN    = 60
IO_CLOSE   = 62
IO_READ    = 64
IO_WRITE   = 66
IO_CTL     = 70
IO_CHDIR   = 76

O_RDONLY   = $0001
CMD_GETDEV = 1

MAX_VARS   = 32
MAX_RULES  = 32
MAX_PREREQ = 8
MAX_RECIPE = 8
MAX_ARGV   = 16
MAX_DEPTH  = 16
LINE_CAP   = 256
PATH_CAP   = 128
NAME_CAP   = 32
VAL_CAP    = 128
RECIPE_CAP = 64
IN_CAP     = 512
EXP_CAP    = 256
CMD_CAP    = 256

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase & $ffff

        stx argv_dp & $ffff
        sty argc_save & $ffff

        ; Initialize state
        stz flag_n & $ffff
        stz flag_k & $ffff
        stz flag_B & $ffff
        stz chdir_path & $ffff
        stz mk_fd & $ffff
        stz mk_open_flag & $ffff
        stz var_count & $ffff
        stz rule_count & $ffff
        stz cur_rule_idx & $ffff
        stz override_target_count & $ffff
        stz build_depth & $ffff
        stz rlen & $ffff
        stz ridx & $ffff

        ; Default makefile name "MAKEFILE"
        lda #(default_mk_name & $ffff)
        sta makefile_ptr & $ffff

        lda #1
        sta arg_idx & $ffff

        ; Install default implicit rules (%.i: %.c, %.s: %.i, %.o65: %.s, %.x65: %.o65)
        jsr install_implicit_rules

        ; Parse command line options, VAR=val overrides, and target names
        jsr parse_cli_args
        bcs fatal_usage

        ; If -C specified, chdir first (kernel reads paths bank-0 absolute)
        lda chdir_path & $ffff
        beq open_mk
        clc
        adc dpbase & $ffff
        tax
        cop #IO_CHDIR
        bcs fatal_chdir

open_mk:
        lda makefile_ptr & $ffff
        clc
        adc dpbase & $ffff
        tax
        lda #O_RDONLY
        cop #IO_OPEN
        bcs fatal_open_mk
        sta mk_fd & $ffff
        lda #1
        sta mk_open_flag & $ffff

        ; Parse Makefile syntax
        jsr parse_makefile
        bcs fatal_parse

        lda mk_fd & $ffff
        cop #IO_CLOSE
        stz mk_open_flag & $ffff

        ; Determine target(s) to build
        lda override_target_count & $ffff
        bne build_overrides

        lda rule_count & $ffff
        beq fatal_no_targets

        ; Build first non-pattern target
        jsr find_default_target
        bcs fatal_no_targets
        jsr build_target
        bcs finish_fail
        bra finish_make

build_overrides:
        stz targ_idx & $ffff
bo_loop:
        lda targ_idx & $ffff
        cmp override_target_count & $ffff
        bcs finish_make
        asl a
        tax
        lda override_targets & $ffff,x
        jsr build_target
        bcs bo_err_chk
        inc targ_idx & $ffff
        bra bo_loop
bo_err_chk:
        lda flag_k & $ffff
        beq finish_fail
        inc targ_idx & $ffff
        bra bo_loop

finish_make:
        lda #0
        cop #PROC_EXIT

finish_fail:
        lda #1
        cop #PROC_EXIT

fatal_usage:
        lda #(msg_usage & $ffff)
        ldx #msg_usage_len
        jsr write_err
        lda #2
        cop #PROC_EXIT

fatal_chdir:
        lda #(msg_chdir_err & $ffff)
        ldx #msg_chdir_err_len
        jsr write_err
        lda #2
        cop #PROC_EXIT

fatal_open_mk:
        lda #(msg_open_mk_err & $ffff)
        ldx #msg_open_mk_err_len
        jsr write_err
        lda #2
        cop #PROC_EXIT

fatal_parse:
        jsr close_mk_if_open
        lda #(msg_parse_err & $ffff)
        ldx #msg_parse_err_len
        jsr write_err
        lda #2
        cop #PROC_EXIT

fatal_no_targets:
        jsr close_mk_if_open
        lda #(msg_no_target & $ffff)
        ldx #msg_no_target_len
        jsr write_err
        lda #2
        cop #PROC_EXIT

close_mk_if_open:
        lda mk_open_flag & $ffff
        beq cmio_done
        lda mk_fd & $ffff
        cop #IO_CLOSE
        stz mk_open_flag & $ffff
cmio_done:
        rts

; -------------------------------------------------------------------
; CLI Option, Override Variable, and Target Parsing
; -------------------------------------------------------------------
parse_cli_args:
pca_loop:
        lda arg_idx & $ffff
        cmp argc_save & $ffff
        bcc tr197
        jmp pca_ok
tr197:

        jsr get_argv_ptr
        sta cur_arg & $ffff

        sep #$20
        ldx cur_arg & $ffff
        lda $0000,x
        cmp #'-'
        bne pca_pos_8
        inx
        lda $0000,x
        beq pca_pos_8
        cmp #'f'
        beq pca_f
        cmp #'n'
        beq pca_n
        cmp #'k'
        beq pca_k
        cmp #'B'
        beq pca_B
        cmp #'C'
        beq pca_C
        rep #$30
        sec
        rts

pca_pos_8:
        rep #$30
        jsr check_cli_var_assign
        bcs pca_next

        lda override_target_count & $ffff
        cmp #MAX_ARGV
        bcs pca_bad
        asl a
        tax
        lda cur_arg & $ffff
        sta override_targets & $ffff,x
        inc override_target_count & $ffff

pca_next:
        inc arg_idx & $ffff
        bra pca_loop

pca_f:
        rep #$30
        jsr get_opt_val
        bcs pca_bad
        sta makefile_ptr & $ffff
        inc arg_idx & $ffff
        bra pca_loop

pca_n:
        rep #$30
        lda #1
        sta flag_n & $ffff
        inc arg_idx & $ffff
        bra pca_loop

pca_k:
        rep #$30
        lda #1
        sta flag_k & $ffff
        inc arg_idx & $ffff
        jmp pca_loop

pca_B:
        rep #$30
        lda #1
        sta flag_B & $ffff
        inc arg_idx & $ffff
        jmp pca_loop

pca_C:
        rep #$30
        jsr get_opt_val
        bcs pca_bad
        sta chdir_path & $ffff
        inc arg_idx & $ffff
        jmp pca_loop

pca_bad:
        rep #$30
        sec
        rts

pca_ok:
        rep #$30
        clc
        rts

get_opt_val:
        lda cur_arg & $ffff
        inc a
        inc a
        sta tmp_opt_ptr & $ffff
        sep #$20
        ldx tmp_opt_ptr & $ffff
        lda $0000,x
        bne gov_attached
        rep #$30
        inc arg_idx & $ffff
        lda arg_idx & $ffff
        cmp argc_save & $ffff
        bcs gov_err
        jsr get_argv_ptr
        clc
        rts
gov_attached:
        rep #$30
        lda tmp_opt_ptr & $ffff
        clc
        rts
gov_err:
        rep #$30
        sec
        rts

check_cli_var_assign:
        lda cur_arg & $ffff
        sta scan_p & $ffff
        stz eq_pos & $ffff
cva_loop:
        sep #$20
        ldx scan_p & $ffff
        lda $0000,x
        beq cva_no
        cmp #'='
        beq cva_yes
        rep #$30
        inc scan_p & $ffff
        inc eq_pos & $ffff
        bra cva_loop
cva_yes:
        rep #$30
        lda eq_pos & $ffff
        beq cva_no
        lda cur_arg & $ffff
        jsr set_var_from_cstr
        sec
        rts
cva_no:
        rep #$30
        clc
        rts

; -------------------------------------------------------------------
; Makefile Grammar Parser
; -------------------------------------------------------------------
parse_makefile:
pm_loop:
        jsr read_next_line
        bcs pm_done

        ; a recipe line is one whose FIRST raw char is a tab (trim_ws would
        ; eat it, so test before trimming)
        sep #$20
        lda linebuf & $ffff
        cmp #9
        rep #$30
        beq pm_recipe_line

        jsr trim_ws
        cmp llen & $ffff
        bcs pm_loop

        sep #$20
        ldx lead_idx & $ffff
        lda linebuf & $ffff,x
        cmp #'#'
        beq pm_loop_rep
        rep #$30

        jsr parse_rule_or_var
        bcs pm_err
        bra pm_loop

pm_loop_rep:
        rep #$30
        bra pm_loop

pm_recipe_line:
        rep #$30
        stz lead_idx & $ffff
        jsr add_recipe_to_current_rule
        bcs pm_err
        bra pm_loop

pm_done:
        clc
        rts
pm_err:
        sec
        rts

parse_rule_or_var:
        ldx lead_idx & $ffff
prv_scan:
        cpx llen & $ffff
        bcs prv_err
        sep #$20
        lda linebuf & $ffff,x
        cmp #'='
        beq prv_var
        cmp #':'
        beq prv_rule
        rep #$30
        inx
        bra prv_scan

prv_var:
        rep #$30
        stx op_idx & $ffff
        jsr set_var_from_line
        rts

prv_rule:
        rep #$30
        stx op_idx & $ffff
        jsr create_rule_from_line
        rts

prv_err:
        rep #$30
        sec
        rts

; -------------------------------------------------------------------
; Variable Table & Expansion ($VAR and $(VAR))
; -------------------------------------------------------------------
set_var_from_cstr:
        ; A = pointer to NUL-terminated "NAME=VAL" string
        sta str_src & $ffff
        ldx #0
svcs_name:
        sep #$20
        ldy str_src & $ffff
        lda $0000,y
        beq svcs_err_8
        cmp #'='
        beq svcs_name_end
        rep #$30
        cpx #NAME_CAP-1
        bcs svcs_next_n
        sep #$20
        sta tmp_name & $ffff,x
        inx
svcs_next_n:
        rep #$30
        inc str_src & $ffff
        bra svcs_name

svcs_name_end:
        rep #$30
        sep #$20
        lda #0
        sta tmp_name & $ffff,x
        rep #$30
        inc str_src & $ffff

        ldx #0
svcs_val:
        sep #$20
        ldy str_src & $ffff
        lda $0000,y
        beq svcs_val_end
        rep #$30
        cpx #VAL_CAP-1
        bcs svcs_next_v
        sep #$20
        sta tmp_val & $ffff,x
        inx
svcs_next_v:
        rep #$30
        inc str_src & $ffff
        bra svcs_val

svcs_val_end:
        rep #$30
        sep #$20
        lda #0
        sta tmp_val & $ffff,x
        rep #$30
        jsr upsert_var_tmp
        clc
        rts

svcs_err_8:
        rep #$30
        sec
        rts

set_var_from_line:
        ; Name is linebuf[lead_idx .. op_idx-1]; value is linebuf[op_idx+1 .. llen-1]
        lda lead_idx & $ffff
        sta p_scan & $ffff
        ldx #0
svfl_n_trim_l:
        cpx #0
        bne svfl_n_copy
        lda p_scan & $ffff
        cmp op_idx & $ffff
        bcs svfl_n_done
        sep #$20
        tay
        lda linebuf & $ffff,y
        cmp #' '
        beq svfl_n_skip_l
        cmp #9
        beq svfl_n_skip_l
        rep #$30
        bra svfl_n_copy
svfl_n_skip_l:
        rep #$30
        inc p_scan & $ffff
        bra svfl_n_trim_l

svfl_n_copy:
        lda p_scan & $ffff
        cmp op_idx & $ffff
        bcs svfl_n_done
        sep #$20
        tay
        lda linebuf & $ffff,y
        rep #$30
        cpx #NAME_CAP-1
        bcs svfl_n_adv
        sep #$20
        sta tmp_name & $ffff,x
        inx
svfl_n_adv:
        rep #$30
        inc p_scan & $ffff
        bra svfl_n_copy

svfl_n_done:
        ; Trim trailing spaces/tabs in tmp_name[0..X-1]
        cpx #0
        beq svfl_err
svfl_n_trim_r:
        cpx #0
        beq svfl_n_term
        dex
        sep #$20
        lda tmp_name & $ffff,x
        cmp #' '
        beq svfl_n_trim_r
        cmp #9
        beq svfl_n_trim_r
        inx
svfl_n_term:
        lda #0
        sta tmp_name & $ffff,x
        rep #$30

        ; Advance past '=' and trim leading spaces/tabs on value
        lda op_idx & $ffff
        inc a
        sta p_scan & $ffff
svfl_v_trim_l:
        lda p_scan & $ffff
        cmp llen & $ffff
        bcs svfl_v_empty
        sep #$20
        ldx p_scan & $ffff
        lda linebuf & $ffff,x
        cmp #' '
        beq svfl_v_skip_l
        cmp #9
        beq svfl_v_skip_l
        rep #$30
        bra svfl_v_copy
svfl_v_skip_l:
        rep #$30
        inc p_scan & $ffff
        bra svfl_v_trim_l

svfl_v_copy:
        ldx #0
svfl_vc_loop:
        lda p_scan & $ffff
        cmp llen & $ffff
        bcs svfl_v_done
        sep #$20
        ldy p_scan & $ffff
        lda linebuf & $ffff,y
        rep #$30
        cpx #VAL_CAP-1
        bcs svfl_vc_adv
        sep #$20
        sta tmp_val & $ffff,x
        inx
svfl_vc_adv:
        rep #$30
        inc p_scan & $ffff
        bra svfl_vc_loop

svfl_v_empty:
        ldx #0
svfl_v_done:
        sep #$20
        lda #0
        sta tmp_val & $ffff,x
        rep #$30
        jsr upsert_var_tmp
        clc
        rts

svfl_err:
        sec
        rts

upsert_var_tmp:
        stz v_idx & $ffff
uvt_find:
        lda v_idx & $ffff
        cmp var_count & $ffff
        bcs uvt_add
        jsr cmp_tmp_name_to_var_idx
        bcc uvt_write
        inc v_idx & $ffff
        bra uvt_find

uvt_add:
        lda var_count & $ffff
        cmp #MAX_VARS
        bcs uvt_full
        sta v_idx & $ffff
        inc var_count & $ffff

uvt_write:
        lda v_idx & $ffff
        jsr get_var_name_ptr
        sta dst_p & $ffff
        lda #(tmp_name & $ffff)
        sta src_p & $ffff
        ldx #NAME_CAP
        jsr copy_cstr_n

        lda v_idx & $ffff
        jsr get_var_val_ptr
        sta dst_p & $ffff
        lda #(tmp_val & $ffff)
        sta src_p & $ffff
        ldx #VAL_CAP
        jsr copy_cstr_n
        clc
        rts

uvt_full:
        sec
        rts

lookup_var_val:
        ; Input: A = pointer to NUL-terminated variable name
        ; Output: C=0 and A = pointer to value string if found; C=1 if not found
        sta lkp_name_p & $ffff
        stz v_idx & $ffff
lvv_loop:
        lda v_idx & $ffff
        cmp var_count & $ffff
        bcs lvv_miss
        lda v_idx & $ffff
        jsr get_var_name_ptr
        sta p_a & $ffff
        lda lkp_name_p & $ffff
        sta p_b & $ffff
        jsr cstr_eq
        bcc lvv_hit
        inc v_idx & $ffff
        bra lvv_loop
lvv_hit:
        lda v_idx & $ffff
        jsr get_var_val_ptr
        clc
        rts
lvv_miss:
        sec
        rts

expand_str_vars:
        ; Input: A = source C-string pointer, X = dest buffer pointer, Y = max dest bytes
        sta exp_src & $ffff
        stx exp_dst & $ffff
        sty exp_cap & $ffff
        stz exp_out & $ffff

esv_loop:
        sep #$20
        ldy exp_src & $ffff
        lda $0000,y
        bne tr682
        jmp esv_done_8
tr682:
        cmp #'$'
        beq esv_dollar_8
        rep #$30
        jsr exp_emit_char
        bcc tr687
        jmp esv_err
tr687:
        inc exp_src & $ffff
        bra esv_loop

esv_dollar_8:
        rep #$30
        inc exp_src & $ffff
        sep #$20
        ldy exp_src & $ffff
        lda $0000,y
        bne tr697
        jmp esv_done_8
tr697:
        cmp #'$'
        beq esv_lit_dollar_8
        cmp #'('
        beq esv_paren_8
        rep #$30
        ; Single-char variable name ($X)
        sep #$20
        sta vname_buf & $ffff
        lda #0
        sta vname_buf+1 & $ffff
        rep #$30
        inc exp_src & $ffff
        bra esv_lookup_emit

esv_lit_dollar_8:
        rep #$30
        lda #'$'
        jsr exp_emit_char
        bcc tr716
        jmp esv_err
tr716:
        inc exp_src & $ffff
        bra esv_loop

esv_paren_8:
        rep #$30
        inc exp_src & $ffff
        ldx #0
esv_pname_loop:
        sep #$20
        ldy exp_src & $ffff
        lda $0000,y
        beq esv_err_8
        cmp #')'
        beq esv_pname_end_8
        rep #$30
        inc exp_src & $ffff
        cpx #NAME_CAP-1
        bcs esv_pname_loop
        sep #$20
        sta vname_buf & $ffff,x
        inx
        rep #$30
        bra esv_pname_loop

esv_pname_end_8:
        rep #$30
        inc exp_src & $ffff
        sep #$20
        lda #0
        sta vname_buf & $ffff,x
        rep #$30

esv_lookup_emit:
        lda #(vname_buf & $ffff)
        jsr lookup_var_val
        bcc tr752
        jmp esv_loop
tr752:
        sta exp_vcur & $ffff
esv_vcopy:
        sep #$20
        ldy exp_vcur & $ffff
        lda $0000,y
        beq esv_vdone_8
        rep #$30
        jsr exp_emit_char
        bcs esv_err
        inc exp_vcur & $ffff
        bra esv_vcopy
esv_vdone_8:
        rep #$30
        jmp esv_loop

esv_done_8:
        rep #$30
        lda exp_out & $ffff
        cmp exp_cap & $ffff
        bcc esv_term_ok
        ldx exp_cap & $ffff
        dex
        sep #$20
        ldy exp_dst & $ffff
        lda #0
        sta $0000,y
        rep #$30
        sec
        rts
esv_term_ok:
        sep #$20
        ldx exp_out & $ffff
        ldy exp_dst & $ffff
        lda #0
        sta $0000,y
        rep #$30
        clc
        rts

esv_err_8:
        rep #$30
esv_err:
        sec
        rts

exp_emit_char:
        and #$00ff
        sta tmp_ch & $ffff
        lda exp_out & $ffff
        clc
        adc #1
        cmp exp_cap & $ffff
        bcs eec_full
        sep #$20
        ldy exp_dst & $ffff
        lda tmp_ch & $ffff
        sta $0000,y
        rep #$30
        inc exp_dst & $ffff
        inc exp_out & $ffff
        clc
        rts
eec_full:
        sec
        rts

; -------------------------------------------------------------------
; Rules, Prerequisites, Pattern Matching, & Recipes
; -------------------------------------------------------------------
install_implicit_rules:
        ; %.i : %.c
        lda #(pat_i & $ffff)
        sta cur_targ_s & $ffff
        lda #(pat_c & $ffff)
        sta cur_pre_s & $ffff
        lda #(cmd_cpp & $ffff)
        sta cur_rec_s & $ffff
        jsr add_pattern_rule

        ; %.s : %.i
        lda #(pat_s & $ffff)
        sta cur_targ_s & $ffff
        lda #(pat_i & $ffff)
        sta cur_pre_s & $ffff
        lda #(cmd_cc1 & $ffff)
        sta cur_rec_s & $ffff
        jsr add_pattern_rule

        ; %.o65 : %.s
        lda #(pat_o65 & $ffff)
        sta cur_targ_s & $ffff
        lda #(pat_s & $ffff)
        sta cur_pre_s & $ffff
        lda #(cmd_asm & $ffff)
        sta cur_rec_s & $ffff
        jsr add_pattern_rule

        ; %.x65 : %.o65
        lda #(pat_x65 & $ffff)
        sta cur_targ_s & $ffff
        lda #(pat_o65 & $ffff)
        sta cur_pre_s & $ffff
        lda #(cmd_ld & $ffff)
        sta cur_rec_s & $ffff
        jsr add_pattern_rule
        rts

add_pattern_rule:
        lda rule_count & $ffff
        cmp #MAX_RULES
        bcs apr_full
        sta r_idx & $ffff
        inc rule_count & $ffff

        jsr init_rule_slot
        lda r_idx & $ffff
        jsr get_rule_target_ptr
        sta dst_p & $ffff
        lda cur_targ_s & $ffff
        sta src_p & $ffff
        ldx #NAME_CAP
        jsr copy_cstr_n

        lda r_idx & $ffff
        ldx #0
        jsr get_prereq_slot_ptr
        sta dst_p & $ffff
        lda cur_pre_s & $ffff
        sta src_p & $ffff
        ldx #NAME_CAP
        jsr copy_cstr_n

        lda r_idx & $ffff
        jsr set_rule_prereq_1

        lda r_idx & $ffff
        ldx #0
        jsr get_recipe_slot_ptr
        sta dst_p & $ffff
        lda cur_rec_s & $ffff
        sta src_p & $ffff
        ldx #RECIPE_CAP
        jsr copy_cstr_n

        lda r_idx & $ffff
        jsr set_rule_recipe_1
        clc
        rts
apr_full:
        sec
        rts

create_rule_from_line:
        ; Target is linebuf[lead_idx .. op_idx-1]; prereqs follow ':' up to llen
        lda rule_count & $ffff
        cmp #MAX_RULES
        bcc tr909
        jmp crfl_full
tr909:
        sta r_idx & $ffff
        jsr init_rule_slot

        lda lead_idx & $ffff
        sta p_scan & $ffff
        ldx #0
crfl_t_copy:
        lda p_scan & $ffff
        cmp op_idx & $ffff
        bcs crfl_t_trim
        sep #$20
        tay
        lda linebuf & $ffff,y
        rep #$30
        cpx #NAME_CAP-1
        bcs crfl_t_adv
        sep #$20
        sta tmp_name & $ffff,x
        inx
crfl_t_adv:
        rep #$30
        inc p_scan & $ffff
        bra crfl_t_copy

crfl_t_trim:
        cpx #0
        bne tr936
        jmp crfl_err
tr936:
crfl_t_tr_loop:
        cpx #0
        beq crfl_t_term
        dex
        sep #$20
        lda tmp_name & $ffff,x
        cmp #' '
        beq crfl_t_tr_loop
        cmp #9
        beq crfl_t_tr_loop
        inx
crfl_t_term:
        lda #0
        sta tmp_name & $ffff,x
        rep #$30

        lda r_idx & $ffff
        jsr get_rule_target_ptr
        sta dst_p & $ffff
        lda #(tmp_name & $ffff)
        sta src_p & $ffff
        ldx #NAME_CAP
        jsr copy_cstr_n

        ; Parse space/tab-separated prerequisites after ':'
        lda op_idx & $ffff
        inc a
        sta p_scan & $ffff
        stz pr_tmp_cnt & $ffff

crfl_pr_outer:
        lda p_scan & $ffff
        cmp llen & $ffff
        bcs crfl_commit
        sep #$20
        ldx p_scan & $ffff
        lda linebuf & $ffff,x
        cmp #' '
        beq crfl_pr_skip_ws
        cmp #9
        beq crfl_pr_skip_ws
        rep #$30

        lda pr_tmp_cnt & $ffff
        cmp #MAX_PREREQ
        bcs crfl_err

        ldx #0
crfl_pr_word:
        lda p_scan & $ffff
        cmp llen & $ffff
        bcs crfl_pr_word_end
        sep #$20
        tay
        lda linebuf & $ffff,y
        cmp #' '
        beq crfl_pr_word_end_8
        cmp #9
        beq crfl_pr_word_end_8
        rep #$30
        cpx #NAME_CAP-1
        bcs crfl_pr_w_adv
        sep #$20
        sta tmp_name & $ffff,x
        inx
crfl_pr_w_adv:
        rep #$30
        inc p_scan & $ffff
        bra crfl_pr_word

crfl_pr_word_end_8:
        rep #$30
crfl_pr_word_end:
        sep #$20
        lda #0
        sta tmp_name & $ffff,x
        rep #$30

        lda r_idx & $ffff
        ldx pr_tmp_cnt & $ffff
        jsr get_prereq_slot_ptr
        sta dst_p & $ffff
        lda #(tmp_name & $ffff)
        sta src_p & $ffff
        ldx #NAME_CAP
        jsr copy_cstr_n
        inc pr_tmp_cnt & $ffff
        bra crfl_pr_outer

crfl_pr_skip_ws:
        rep #$30
        inc p_scan & $ffff
        bra crfl_pr_outer

crfl_commit:
        lda r_idx & $ffff
        asl a
        tax
        lda pr_tmp_cnt & $ffff
        sta rule_prereq_cnt & $ffff,x
        lda r_idx & $ffff
        sta cur_rule_idx & $ffff
        inc rule_count & $ffff
        clc
        rts

crfl_err:
crfl_full:
        sec
        rts

add_recipe_to_current_rule:
        ; Line starts with tab at lead_idx; skip leading tabs/spaces
        lda lead_idx & $ffff
        sta p_scan & $ffff
artcr_skip:
        lda p_scan & $ffff
        cmp llen & $ffff
        bcs artcr_ignore_blank
        sep #$20
        ldx p_scan & $ffff
        lda linebuf & $ffff,x
        cmp #' '
        beq artcr_adv_ws
        cmp #9
        beq artcr_adv_ws
        rep #$30
        bra artcr_copy

artcr_adv_ws:
        rep #$30
        inc p_scan & $ffff
        bra artcr_skip

artcr_ignore_blank:
        rep #$30
        clc
        rts

artcr_copy:
        lda cur_rule_idx & $ffff
        asl a
        tax
        lda rule_recipe_cnt & $ffff,x
        cmp #MAX_RECIPE
        bcs artcr_full
        sta rec_slot_idx & $ffff

        ldx #0
artcr_cloop:
        lda p_scan & $ffff
        cmp llen & $ffff
        bcs artcr_cterm
        sep #$20
        tay
        lda linebuf & $ffff,y
        rep #$30
        cpx #RECIPE_CAP-1
        bcs artcr_cadv
        sep #$20
        sta tmp_val & $ffff,x
        inx
artcr_cadv:
        rep #$30
        inc p_scan & $ffff
        bra artcr_cloop

artcr_cterm:
        sep #$20
        lda #0
        sta tmp_val & $ffff,x
        rep #$30

        lda cur_rule_idx & $ffff
        ldx rec_slot_idx & $ffff
        jsr get_recipe_slot_ptr
        sta dst_p & $ffff
        lda #(tmp_val & $ffff)
        sta src_p & $ffff
        ldx #RECIPE_CAP
        jsr copy_cstr_n

        lda cur_rule_idx & $ffff
        asl a
        tax
        inc rule_recipe_cnt & $ffff,x
        clc
        rts

artcr_full:
        sec
        rts

find_default_target:
        stz r_idx & $ffff
fdt_loop:
        lda r_idx & $ffff
        cmp rule_count & $ffff
        bcs fdt_none
        lda r_idx & $ffff
        jsr get_rule_target_ptr
        sta tmp_targ & $ffff
        sep #$20
        ldx tmp_targ & $ffff
        lda $0000,x
        cmp #'%'
        beq fdt_next
        rep #$30
        lda tmp_targ & $ffff
        clc
        rts
fdt_next:
        rep #$30
        inc r_idx & $ffff
        bra fdt_loop
fdt_none:
        sec
        rts

find_rule_for_target:
        ; Input: A = target name string pointer
        ; Output: C=0 and A = rule index, cur_stem_ptr = 0 (explicit) or stem (pattern)
        sta frt_req & $ffff
        stz cur_stem_ptr & $ffff

        ; Pass 1: exact explicit target match
        stz r_idx & $ffff
frt_exp_loop:
        lda r_idx & $ffff
        cmp rule_count & $ffff
        bcs frt_pat_pass
        lda r_idx & $ffff
        jsr get_rule_target_ptr
        sta p_a & $ffff
        lda frt_req & $ffff
        sta p_b & $ffff
        jsr cstr_eq
        bcc frt_found_exp
        inc r_idx & $ffff
        bra frt_exp_loop

frt_found_exp:
        stz cur_stem_ptr & $ffff
        lda r_idx & $ffff
        clc
        rts

        ; Pass 2: pattern rule match ("prefix%suffix")
frt_pat_pass:
        stz r_idx & $ffff
frt_pat_loop:
        lda r_idx & $ffff
        cmp rule_count & $ffff
        bcs frt_miss
        lda r_idx & $ffff
        jsr get_rule_target_ptr
        sta pat_str & $ffff
        lda frt_req & $ffff
        sta cand_str & $ffff
        jsr match_pattern_extract_stem
        bcc frt_found_pat
        inc r_idx & $ffff
        bra frt_pat_loop

frt_found_pat:
        lda #(stem_buf & $ffff)
        sta cur_stem_ptr & $ffff
        lda r_idx & $ffff
        clc
        rts

frt_miss:
        sec
        rts

match_pattern_extract_stem:
        ; pat_str = "pre%suf", cand_str = candidate; writes stem to stem_buf if matched
        lda pat_str & $ffff
        sta p_scan & $ffff
        stz pre_len & $ffff
        stz has_pct & $ffff
mpes_find_pct:
        sep #$20
        ldx p_scan & $ffff
        lda $0000,x
        beq mpes_done_scan_8
        cmp #'%'
        beq mpes_got_pct_8
        rep #$30
        inc pre_len & $ffff
        inc p_scan & $ffff
        bra mpes_find_pct
mpes_got_pct_8:
        rep #$30
        lda #1
        sta has_pct & $ffff
        inc p_scan & $ffff
        bra mpes_got_suf
mpes_done_scan_8:
        rep #$30
mpes_got_suf:
        lda has_pct & $ffff
        beq mpes_no
        lda p_scan & $ffff
        sta suf_str & $ffff

        ; Verify prefix matches cand_str[0 .. pre_len-1]
        ldx #0
mpes_pre_cmp:
        cpx pre_len & $ffff
        bcs mpes_pre_ok
        sep #$20
        ldy pat_str & $ffff
        lda $0000,y
        sta ch_a & $ffff
        ldy cand_str & $ffff
        lda $0000,y
        cmp ch_a & $ffff
        bne mpes_no_8
        rep #$30
        inc pat_str & $ffff
        inc cand_str & $ffff
        inx
        bra mpes_pre_cmp

mpes_pre_ok:
        ; Extract stem until suffix matches remainder of cand_str
        stz stem_len & $ffff
mpes_stem_try:
        ; Check if suf_str matches cand_str + stem_len
        lda cand_str & $ffff
        clc
        adc stem_len & $ffff
        sta p_a & $ffff
        lda suf_str & $ffff
        sta p_b & $ffff
        jsr cstr_eq
        bcc mpes_matched

        ; Otherwise append cand_str[stem_len] to stem_buf and advance
        sep #$20
        ldx stem_len & $ffff
        ldy cand_str & $ffff
        lda $0000,y
        beq mpes_no_8
        cpx #NAME_CAP-1
        bcs mpes_no_8
        sta stem_buf & $ffff,x
        inx
        stx stem_len & $ffff
        rep #$30
        inc cand_str & $ffff
        bra mpes_stem_try

mpes_matched:
        sep #$20
        ldx stem_len & $ffff
        lda #0
        sta stem_buf & $ffff,x
        rep #$30
        clc
        rts

mpes_no_8:
        rep #$30
mpes_no:
        sec
        rts

; -------------------------------------------------------------------
; Dependency Graph Walker & Timestamp Evaluation
; -------------------------------------------------------------------
build_target:
        ; A = target name string pointer
        sta target_req_ptr & $ffff

        lda build_depth & $ffff
        cmp #MAX_DEPTH
        bcc tr1315
        jmp bt_fail
tr1315:
        inc build_depth & $ffff

        lda target_req_ptr & $ffff
        jsr find_rule_for_target
        bcc tr1320
        jmp bt_no_rule
tr1320:

        sta active_rule_idx & $ffff
        stz needs_rebuild & $ffff

        ; Check mtime of concrete target file ($FFFFFFFF = missing)
        lda target_req_ptr & $ffff
        jsr get_file_mtime
        sta targ_mtime_lo & $ffff
        sty targ_mtime_hi & $ffff

        lda targ_mtime_lo & $ffff
        cmp #$ffff
        bne bt_check_prereqs
        lda targ_mtime_hi & $ffff
        cmp #$ffff
        bne bt_check_prereqs
        lda #1
        sta needs_rebuild & $ffff

bt_check_prereqs:
        lda active_rule_idx & $ffff
        jsr get_rule_prereq_count
        sta pr_cnt & $ffff
        stz pr_i & $ffff
        stz first_prereq_ptr & $ffff

bt_pr_loop:
        lda pr_i & $ffff
        cmp pr_cnt & $ffff
        bcs bt_eval_rebuild

        lda active_rule_idx & $ffff
        ldx pr_i & $ffff
        jsr materialize_prereq_name
        sta cur_prereq_ptr & $ffff

        lda pr_i & $ffff
        bne bt_have_first
        lda cur_prereq_ptr & $ffff
        sta first_prereq_ptr & $ffff

bt_have_first:
        ; Recursively build prerequisite
        lda cur_prereq_ptr & $ffff
        jsr build_target
        bcs bt_fail

        lda flag_B & $ffff
        bne bt_force

        lda cur_prereq_ptr & $ffff
        jsr get_file_mtime
        sta pr_mtime_lo & $ffff
        sty pr_mtime_hi & $ffff

        ; If prerequisite is missing ($FFFFFFFF), rebuild target
        lda pr_mtime_lo & $ffff
        cmp #$ffff
        bne bt_cmp_ts
        lda pr_mtime_hi & $ffff
        cmp #$ffff
        bne bt_cmp_ts
        lda #1
        sta needs_rebuild & $ffff
        bra bt_pr_next

bt_cmp_ts:
        ; Equal or newer prerequisite timestamp triggers rebuild
        lda pr_mtime_hi & $ffff
        cmp targ_mtime_hi & $ffff
        bcc bt_pr_next
        bne bt_trigger
        lda pr_mtime_lo & $ffff
        cmp targ_mtime_lo & $ffff
        bcc bt_pr_next

bt_trigger:
        lda #1
        sta needs_rebuild & $ffff
        bra bt_pr_next

bt_force:
        lda #1
        sta needs_rebuild & $ffff

bt_pr_next:
        inc pr_i & $ffff
        bra bt_pr_loop

bt_eval_rebuild:
        lda needs_rebuild & $ffff
        beq bt_up_to_date

        jsr execute_rule_recipes
        bcs bt_fail

bt_up_to_date:
        dec build_depth & $ffff
        clc
        rts

bt_no_rule:
        ; Source leaf check: must exist on disk (mtime != $FFFFFFFF)
        lda target_req_ptr & $ffff
        jsr get_file_mtime
        cmp #$ffff
        bne bt_leaf_ok
        cpy #$ffff
        bne bt_leaf_ok
        dec build_depth & $ffff
        sec
        rts
bt_leaf_ok:
        dec build_depth & $ffff
        clc
        rts

bt_fail:
        dec build_depth & $ffff
        sec
        rts

get_file_mtime:
        ; Input: A = path string pointer
        ; Output: A = mtime_lo, Y = mtime_hi ($FFFF/$FFFF if missing or unreadable)
        sta gfm_path & $ffff
        lda gfm_path & $ffff
        clc
        adc dpbase & $ffff
        tax
        lda #O_RDONLY
        cop #IO_OPEN
        bcs gfm_missing
        sta gfm_fd & $ffff

        stz gfm_lo & $ffff
        stz gfm_hi & $ffff
        lda gfm_fd & $ffff
        ldx #CMD_GETDEV
        ldy #(gfm_lo & $ffff)
        cop #IO_CTL

        lda gfm_fd & $ffff
        cop #IO_CLOSE

        lda gfm_lo & $ffff
        ldy gfm_hi & $ffff
        rts

gfm_missing:
        lda #$ffff
        ldy #$ffff
        rts

; -------------------------------------------------------------------
; Recipe Expansion ($@, $<, $*, $(VAR)) & PROC_NEW / PROC_WAIT
; -------------------------------------------------------------------
execute_rule_recipes:
        lda active_rule_idx & $ffff
        jsr get_rule_recipe_count
        sta rec_cnt & $ffff
        stz rec_i & $ffff

err_rec_loop:
        lda rec_i & $ffff
        cmp rec_cnt & $ffff
        bcs err_rec_done

        lda active_rule_idx & $ffff
        ldx rec_i & $ffff
        jsr expand_recipe_line
        bcs err_rec_fail

        jsr build_recipe_argv
        bcs err_rec_fail

        lda flag_n & $ffff
        beq err_run_proc

        jsr print_expanded_recipe
        bra err_rec_next

err_run_proc:
        lda recipe_argc & $ffff
        beq err_rec_next

        lda recipe_argv0 & $ffff
        ldx #(recipe_argv_table & $ffff)
        ldy recipe_argc & $ffff
        cop #PROC_NEW
        bcs err_proc_spawn_fail
        sta child_pid & $ffff

        lda child_pid & $ffff
        cop #PROC_WAIT
        bcs err_proc_wait_fail

        cpy #0
        bne err_proc_bad_exit

err_rec_next:
        inc rec_i & $ffff
        bra err_rec_loop

err_rec_done:
        clc
        rts

err_proc_bad_exit:
        lda flag_k & $ffff
        bne err_rec_next
        sec
        rts

err_proc_spawn_fail:
err_proc_wait_fail:
err_rec_fail:
        sec
        rts

expand_recipe_line:
        ; Input: A = rule index, X = recipe index; expands $@, $<, $*, and variables into exp_cmd_buf
        jsr get_recipe_slot_ptr
        sta erl_raw & $ffff
        stz erl_spos & $ffff
        stz erl_dpos & $ffff

erl_loop:
        sep #$20
        ldx erl_spos & $ffff
        ldy erl_raw & $ffff
        lda $0000,y
        bne tr1550
        jmp erl_done_8
tr1550:
        cmp #'$'
        beq erl_dollar_8
        rep #$30
        jsr erl_emit_char
        bcc tr1555
        jmp erl_err
tr1555:
        inc erl_spos & $ffff
        bra erl_loop

erl_dollar_8:
        rep #$30
        inc erl_spos & $ffff
        sep #$20
        ldx erl_spos & $ffff
        ldy erl_raw & $ffff
        lda $0000,y
        bne tr1566
        jmp erl_done_8
tr1566:
        cmp #'@'
        beq erl_at_8
        cmp #'<'
        beq erl_lt_8
        cmp #'*'
        beq erl_star_8
        cmp #'$'
        beq erl_d2_8
        cmp #'('
        beq erl_paren_8
        rep #$30
        inc erl_spos & $ffff
        bra erl_loop

erl_at_8:
        rep #$30
        inc erl_spos & $ffff
        lda target_req_ptr & $ffff
        jsr erl_emit_cstr
        bcc tr1586
        jmp erl_err
tr1586:
        bra erl_loop

erl_lt_8:
        rep #$30
        inc erl_spos & $ffff
        lda first_prereq_ptr & $ffff
        beq erl_loop
        jsr erl_emit_cstr
        bcc tr1595
        jmp erl_err
tr1595:
        bra erl_loop

erl_star_8:
        rep #$30
        inc erl_spos & $ffff
        lda cur_stem_ptr & $ffff
        bne tr1632
        jmp erl_loop
tr1632:
        jsr erl_emit_cstr
        bcs erl_err
        jmp erl_loop

erl_d2_8:
        rep #$30
        inc erl_spos & $ffff
        lda #'$'
        jsr erl_emit_char
        bcs erl_err
        jmp erl_loop

erl_paren_8:
        rep #$30
        inc erl_spos & $ffff
        ldx #0
erl_p_loop:
        sep #$20
        ldx erl_spos & $ffff
        ldy erl_raw & $ffff
        lda $0000,y
        beq erl_err_8
        cmp #')'
        beq erl_p_end_8
        rep #$30
        inc erl_spos & $ffff
        ldx erl_vlen & $ffff
        cpx #NAME_CAP-1
        bcs erl_p_loop
        sep #$20
        sta vname_buf & $ffff,x
        inx
        stx erl_vlen & $ffff
        rep #$30
        bra erl_p_loop

erl_p_end_8:
        rep #$30
        inc erl_spos & $ffff
        ldx erl_vlen & $ffff
        sep #$20
        lda #0
        sta vname_buf & $ffff,x
        rep #$30
        stz erl_vlen & $ffff
        lda #(vname_buf & $ffff)
        jsr lookup_var_val
        bcc tr1650
        jmp erl_loop
tr1650:
        jsr erl_emit_cstr
        bcs erl_err
        jmp erl_loop

erl_done_8:
        rep #$30
        ldx erl_dpos & $ffff
        sep #$20
        lda #0
        sta exp_cmd_buf & $ffff,x
        rep #$30
        clc
        rts

erl_err_8:
        rep #$30
erl_err:
        sec
        rts

erl_emit_char:
        and #$00ff
        sta tmp_ch & $ffff
        ldx erl_dpos & $ffff
        cpx #CMD_CAP-1
        bcs eec2_full
        sep #$20
        lda tmp_ch & $ffff
        sta exp_cmd_buf & $ffff,x
        rep #$30
        inc erl_dpos & $ffff
        clc
        rts
eec2_full:
        sec
        rts

erl_emit_cstr:
        sta erl_sub_p & $ffff
        beq eecs_ok
eecs_loop:
        sep #$20
        ldy erl_sub_p & $ffff
        lda $0000,y
        beq eecs_done_8
        rep #$30
        jsr erl_emit_char
        bcs eecs_err
        inc erl_sub_p & $ffff
        bra eecs_loop
eecs_done_8:
        rep #$30
eecs_ok:
        clc
        rts
eecs_err:
        sec
        rts

build_recipe_argv:
        ; Splits exp_cmd_buf in place into NUL-terminated tokens -> recipe_argv_table[0..argc-1]
        stz recipe_argc & $ffff
        stz recipe_argv0 & $ffff
        stz bra_idx & $ffff

bra_skip_ws:
        sep #$20
        ldx bra_idx & $ffff
        lda exp_cmd_buf & $ffff,x
        beq bra_done_8
        cmp #' '
        beq bra_adv_ws_8
        cmp #9
        beq bra_adv_ws_8
        rep #$30
        bra bra_tok_start

bra_adv_ws_8:
        rep #$30
        inc bra_idx & $ffff
        bra bra_skip_ws

bra_tok_start:
        lda recipe_argc & $ffff
        cmp #MAX_ARGV
        bcs bra_err
        lda #(exp_cmd_buf & $ffff)
        clc
        adc bra_idx & $ffff
        sta bra_tok_ptr & $ffff

        lda recipe_argc & $ffff
        asl a
        tax
        lda bra_tok_ptr & $ffff
        sta recipe_argv_table & $ffff,x
        lda recipe_argc & $ffff
        bne bra_tok_scan
        lda bra_tok_ptr & $ffff
        sta recipe_argv0 & $ffff

bra_tok_scan:
        sep #$20
        ldx bra_idx & $ffff
        lda exp_cmd_buf & $ffff,x
        beq bra_tok_end_8
        cmp #' '
        beq bra_tok_sep_8
        cmp #9
        beq bra_tok_sep_8
        rep #$30
        inc bra_idx & $ffff
        bra bra_tok_scan

bra_tok_sep_8:
        lda #0
        sta exp_cmd_buf & $ffff,x
        rep #$30
        inc bra_idx & $ffff
        inc recipe_argc & $ffff
        bra bra_skip_ws

bra_tok_end_8:
        rep #$30
        inc recipe_argc & $ffff
bra_done:
        clc
        rts

bra_done_8:
        rep #$30
        clc
        rts

bra_err:
        sec
        rts

print_expanded_recipe:
        ; Measure exp_cmd_buf length and write to fd 1 with CRLF
        ldx #0
per_len:
        sep #$20
        lda exp_cmd_buf & $ffff,x
        beq per_len_done_8
        rep #$30
        inx
        bra per_len
per_len_done_8:
        rep #$30
        stx per_clen & $ffff
        cpx #0
        beq per_crlf_only
        lda #(exp_cmd_buf & $ffff)
        ldx per_clen & $ffff
        jsr write_out
per_crlf_only:
        lda #(crlf_str & $ffff)
        ldx #2
        jsr write_out
        rts

; -------------------------------------------------------------------
; Table Helpers, String Helpers, & I/O Primitives
; -------------------------------------------------------------------
init_rule_slot:
        lda r_idx & $ffff
        asl a
        tax
        stz rule_prereq_cnt & $ffff,x
        stz rule_recipe_cnt & $ffff,x
        rts

get_rule_target_ptr:
        ; Input: A = rule index -> Output: A = pointer to target name buffer
        asl a
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(rule_targets & $ffff)
        rts

get_rule_prereq_count:
        asl a
        tax
        lda rule_prereq_cnt & $ffff,x
        rts

set_rule_prereq_1:
        asl a
        tax
        lda #1
        sta rule_prereq_cnt & $ffff,x
        rts

get_prereq_slot_ptr:
        ; Input: A = rule index, X = prereq index (0..MAX_PREREQ-1)
        phx
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(rule_prereqs & $ffff)
        sta grp_base & $ffff
        pla
        asl a
        asl a
        asl a
        asl a
        asl a
        clc
        adc grp_base & $ffff
        rts

materialize_prereq_name:
        ; Input: A = rule index, X = prereq index -> Output: A = concrete prereq pointer
        jsr get_prereq_slot_ptr
        sta mpn_raw & $ffff
        lda cur_stem_ptr & $ffff
        beq mpn_literal

        ; Expand '%' inside prereq pattern using cur_stem_ptr into pr_exp_buf
        ldy #0
        stz mpn_spos & $ffff
mpn_loop:
        rep #$30
        tya
        clc
        adc mpn_raw & $ffff
        tax
        sep #$20
        lda $0000,x
        ldx mpn_spos & $ffff
        beq mpn_done_8
        cmp #'%'
        beq mpn_pct_8
        rep #$30
        cpx #NAME_CAP-1
        bcs mpn_next
        sep #$20
        sta pr_exp_buf & $ffff,x
        inx
        stx mpn_spos & $ffff
        rep #$30
mpn_next:
        iny
        bra mpn_loop

mpn_pct_8:
        rep #$30
        lda cur_stem_ptr & $ffff
        sta mpn_stem_p & $ffff
mpn_stem_loop:
        sep #$20
        ldy mpn_stem_p & $ffff
        lda $0000,y
        beq mpn_stem_end_8
        rep #$30
        ldx mpn_spos & $ffff
        cpx #NAME_CAP-1
        bcs mpn_stem_adv
        sep #$20
        sta pr_exp_buf & $ffff,x
        inx
        stx mpn_spos & $ffff
        rep #$30
mpn_stem_adv:
        inc mpn_stem_p & $ffff
        bra mpn_stem_loop
mpn_stem_end_8:
        rep #$30
        bra mpn_next

mpn_done_8:
        rep #$30
        ldx mpn_spos & $ffff
        sep #$20
        lda #0
        sta pr_exp_buf & $ffff,x
        rep #$30
        lda #(pr_exp_buf & $ffff)
        clc
        rts

mpn_literal:
        lda mpn_raw & $ffff
        clc
        rts

get_rule_recipe_count:
        asl a
        tax
        lda rule_recipe_cnt & $ffff,x
        rts

set_rule_recipe_1:
        asl a
        tax
        lda #1
        sta rule_recipe_cnt & $ffff,x
        rts

get_recipe_slot_ptr:
        ; Input: A = rule index, X = recipe index (0..MAX_RECIPE-1)
        ; rule stride = MAX_RECIPE*RECIPE_CAP = 512, slot = RECIPE_CAP = 64
        phx
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(rule_recipes & $ffff)
        sta grs_base & $ffff
        pla
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        clc
        adc grs_base & $ffff
        rts

get_var_name_ptr:
        asl a
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(var_names & $ffff)
        rts

get_var_val_ptr:
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(var_vals & $ffff)
        rts

cmp_tmp_name_to_var_idx:
        lda v_idx & $ffff
        jsr get_var_name_ptr
        sta p_a & $ffff
        lda #(tmp_name & $ffff)
        sta p_b & $ffff
        jsr cstr_eq
        rts

cstr_eq:
        ; Compares NUL-terminated strings at p_a and p_b; C=0 if equal, C=1 if different
        stz ceq_i & $ffff
ceq_loop:
        sep #$20
        ldx ceq_i & $ffff
        ldy p_a & $ffff
        lda $0000,y
        sta ch_a & $ffff
        ldy p_b & $ffff
        lda $0000,y
        cmp ch_a & $ffff
        bne ceq_diff_8
        cmp #0
        beq ceq_same_8
        rep #$30
        inc p_a & $ffff
        inc p_b & $ffff
        bra ceq_loop
ceq_same_8:
        rep #$30
        clc
        rts
ceq_diff_8:
        rep #$30
        sec
        rts

copy_cstr_n:
        ; Copies up to X-1 chars from src_p to dst_p and NUL-terminates
        stx ccn_max & $ffff
        dec ccn_max & $ffff
        stz ccn_i & $ffff
ccn_loop:
        lda ccn_i & $ffff
        cmp ccn_max & $ffff
        bcs ccn_term
        sep #$20
        ldy src_p & $ffff
        lda $0000,y
        beq ccn_term_8
        ldy dst_p & $ffff
        sta $0000,y
        rep #$30
        inc src_p & $ffff
        inc dst_p & $ffff
        inc ccn_i & $ffff
        bra ccn_loop
ccn_term_8:
        rep #$30
ccn_term:
        sep #$20
        ldy dst_p & $ffff
        lda #0
        sta $0000,y
        rep #$30
        rts

get_argv_ptr:
        lda arg_idx & $ffff
        asl a
        clc
        adc argv_dp & $ffff
        tax
        lda $00,x
        clc
        adc dpbase & $ffff
        rts

read_next_line:
        stz llen & $ffff
rnl_loop:
        jsr next_raw_byte
        bcs rnl_eof
        cmp #$ffff
        beq rnl_eof
        cmp #10
        beq rnl_ready
        cmp #13
        beq rnl_loop
        ldx llen & $ffff
        cpx #LINE_CAP-1
        bcs rnl_loop
        sep #$20
        sta linebuf & $ffff,x
        rep #$30
        inc llen & $ffff
        bra rnl_loop
rnl_ready:
        clc
        rts
rnl_eof:
        lda llen & $ffff
        beq rnl_true_eof
        clc
        rts
rnl_true_eof:
        sec
        rts

next_raw_byte:
        lda ridx & $ffff
        cmp rlen & $ffff
        bcc nrb_have
        lda mk_fd & $ffff
        ldx #(inbuf & $ffff)
        ldy #IN_CAP
        cop #IO_READ
        bcs nrb_eof
        cmp #0
        beq nrb_eof
        sta rlen & $ffff
        stz ridx & $ffff
nrb_have:
        ldx ridx & $ffff
        sep #$20
        lda inbuf & $ffff,x
        sta raw_ch & $ffff
        rep #$30
        inc ridx & $ffff
        lda raw_ch & $ffff
        and #$00ff
        clc
        rts
nrb_eof:
        lda #$ffff
        clc
        rts

trim_ws:
        ldx #0
tw_loop:
        cpx llen & $ffff
        bcs tw_done
        sep #$20
        lda linebuf & $ffff,x
        cmp #' '
        beq tw_adv
        cmp #9
        beq tw_adv
        rep #$30
        stx lead_idx & $ffff
        txa
        rts
tw_adv:
        rep #$30
        inx
        bra tw_loop
tw_done:
        stx lead_idx & $ffff
        txa
        rts

write_out:
        ; entry: A = msg ptr, X = msg len; IO_WRITE wants A=fd, X=buf, Y=len
        pha
        txa
        tay
        pla
        tax
        lda #1
        cop #IO_WRITE
        rts

write_err:
        ; entry: A = msg ptr, X = msg len; IO_WRITE wants A=fd, X=buf, Y=len
        pha
        txa
        tay
        pla
        tax
        lda #2
        cop #IO_WRITE
        rts

        .segment "DATA"
dpbase:                .word 0
argv_dp:               .word 0
argc_save:             .word 0
arg_idx:               .word 0
cur_arg:               .word 0
tmp_opt_ptr:           .word 0
scan_p:                .word 0
eq_pos:                .word 0
makefile_ptr:          .word 0
chdir_path:            .word 0
flag_n:                .word 0
flag_k:                .word 0
flag_B:                .word 0
mk_fd:                 .word 0
mk_open_flag:          .word 0
rlen:                  .word 0
ridx:                  .word 0
raw_ch:                .word 0
llen:                  .word 0
lead_idx:              .word 0
op_idx:                .word 0
var_count:             .word 0
rule_count:            .word 0
cur_rule_idx:          .word 0
active_rule_idx:       .word 0
override_target_count: .word 0
build_depth:           .word 0
target_req_ptr:        .word 0
cur_prereq_ptr:        .word 0
first_prereq_ptr:      .word 0
cur_stem_ptr:          .word 0
targ_mtime_lo:         .word 0
targ_mtime_hi:         .word 0
pr_mtime_lo:           .word 0
pr_mtime_hi:           .word 0
needs_rebuild:         .word 0
targ_idx:              .word 0
pr_cnt:                .word 0
pr_i:                  .word 0
rec_cnt:               .word 0
rec_i:                 .word 0
rec_slot_idx:          .word 0
pr_tmp_cnt:            .word 0
child_pid:             .word 0
recipe_argc:           .word 0
r_idx:                 .word 0
v_idx:                 .word 0
tmp_targ:              .word 0
p_scan:                .word 0
str_src:               .word 0
src_p:                 .word 0
dst_p:                 .word 0
p_a:                   .word 0
p_b:                   .word 0
lkp_name_p:            .word 0
exp_src:               .word 0
exp_dst:               .word 0
exp_cap:               .word 0
exp_out:               .word 0
exp_vcur:              .word 0
tmp_ch:                .word 0
ch_a:                  .word 0
ceq_i:                 .word 0
ccn_i:                 .word 0
ccn_max:               .word 0
cur_targ_s:            .word 0
cur_pre_s:             .word 0
cur_rec_s:             .word 0
frt_req:               .word 0
pat_str:               .word 0
cand_str:              .word 0
suf_str:               .word 0
pre_len:               .word 0
has_pct:               .word 0
stem_len:              .word 0
gfm_path:              .word 0
gfm_fd:                .word 0
gfm_lo:                .word 0
gfm_hi:                .word 0
erl_raw:               .word 0
erl_spos:              .word 0
erl_dpos:              .word 0
erl_vlen:              .word 0
erl_sub_p:             .word 0
bra_idx:               .word 0
bra_tok_ptr:           .word 0
per_clen:              .word 0
grp_base:              .word 0
grs_base:              .word 0
mpn_raw:               .word 0
mpn_spos:              .word 0
mpn_stem_p:            .word 0

linebuf:               .res LINE_CAP
inbuf:                 .res IN_CAP
exp_cmd_buf:           .res CMD_CAP
tmp_name:              .res NAME_CAP
tmp_val:               .res VAL_CAP
vname_buf:             .res NAME_CAP
stem_buf:              .res NAME_CAP
pr_exp_buf:            .res NAME_CAP
override_targets:      .res MAX_ARGV * 2

rule_prereq_cnt:       .res MAX_RULES * 2
rule_recipe_cnt:       .res MAX_RULES * 2
rule_targets:          .res MAX_RULES * NAME_CAP
rule_prereqs:          .res MAX_RULES * MAX_PREREQ * NAME_CAP
rule_recipes:          .res MAX_RULES * MAX_RECIPE * RECIPE_CAP

var_names:             .res MAX_VARS * NAME_CAP
var_vals:              .res MAX_VARS * VAL_CAP
recipe_argv0:          .word 0
recipe_argv_table:     .res MAX_ARGV * 2

default_mk_name:       .byte "MAKEFILE",0
crlf_str:              .byte 13,10
pat_i:                 .byte "%.i",0
pat_c:                 .byte "%.c",0
pat_s:                 .byte "%.s",0
pat_o65:               .byte "%.o65",0
pat_x65:               .byte "%.x65",0
cmd_cpp:               .byte "cpp $< $@",0
cmd_cc1:               .byte "cc1 $< $@",0
cmd_asm:               .byte "asm816 $< $@",0
cmd_ld:                .byte "ld816 $< $@",0

msg_usage:
        .byte "make: usage: make [-f makefile] [-n] [-k] [-B] [-C dir] [VAR=val] [targets...]",13,10
msg_usage_len = * - msg_usage

msg_chdir_err:
        .byte "make: cannot chdir",13,10
msg_chdir_err_len = * - msg_chdir_err

msg_open_mk_err:
        .byte "make: cannot open makefile",13,10
msg_open_mk_err_len = * - msg_open_mk_err

msg_parse_err:
        .byte "make: syntax error in makefile",13,10
msg_parse_err_len = * - msg_parse_err

msg_no_target:
        .byte "make: no targets",13,10
msg_no_target_len = * - msg_no_target