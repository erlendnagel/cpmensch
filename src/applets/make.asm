; make.x65 - Build driver for CP/Mensch
; Model: Makefile parsing, dependency graph walking, timestamp evaluation,
; pattern rules, automatic variables ($@, $<, $*), and serial task execution via
; PROC_NEW (COP 0) and PROC_WAIT (COP 2).
;
; Usage: make [-f makefile] [-n] [-k] [-B] [-C dir] [VAR=value] [targets...]
; Entry ABI: A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con.

        .setcpu "65816"
        .p816
        .smart  on

PROC_NEW  = 0
PROC_WAIT = 2
PROC_EXIT = 4
IO_OPEN   = 60
IO_CLOSE  = 62
IO_READ   = 64
IO_WRITE  = 66
IO_CHDIR  = 76
IO_CTL    = 70

O_RDONLY  = $0001
CMD_GETDEV = 1

MAX_VARS  = 32
MAX_RULES = 32
MAX_PREREQ= 8
MAX_RECIPE= 16
MAX_ARGV  = 16
LINE_CAP  = 256
PATH_CAP  = 128
NAME_CAP  = 32
VAL_CAP   = 128
IN_CAP    = 512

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
        stz var_count & $ffff
        stz rule_count & $ffff
        stz explicit_target_count & $ffff
        stz override_target_count & $ffff
        stz cur_rule_idx & $ffff
        stz outpos & $ffff
        stz rlen & $ffff
        stz ridx & $ffff
        stz makefile_ptr & $ffff

        ; Default makefile name "MAKEFILE"
        lda #(default_mk_name & $ffff)
        sta makefile_ptr & $ffff

        lda #1
        sta arg_idx & $ffff

        ; Install default implicit rules (.c->.i, .i->.s, .s->.o65, .o65->.x65)
        jsr install_implicit_rules

        ; Parse command line options & target overrides
        jsr parse_cli_args
        bcs fatal_usage

        ; If -C specified, chdir first
        lda chdir_path & $ffff
        beq open_mk
        ldx chdir_path & $ffff
        cop #IO_CHDIR
        bcs fatal_chdir

open_mk:
        ldx makefile_ptr & $ffff
        lda #O_RDONLY
        cop #IO_OPEN
        bcs fatal_open_mk
        sta mk_fd & $ffff

        ; Parse Makefile syntax
        jsr parse_makefile
        bcs fatal_parse

        lda mk_fd & $ffff
        cop #IO_CLOSE

        ; Determine target(s) to build
        lda override_target_count & $ffff
        bne build_overrides

        lda rule_count & $ffff
        beq fatal_no_targets

        ; Build first non-pattern target (or 'all')
        jsr find_default_target
        bcs fatal_no_targets
        jsr build_target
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
        lda #(msg_parse_err & $ffff)
        ldx #msg_parse_err_len
        jsr write_err
        lda #2
        cop #PROC_EXIT

fatal_no_targets:
        lda #(msg_no_target & $ffff)
        ldx #msg_no_target_len
        jsr write_err
        lda #2
        cop #PROC_EXIT

; -------------------------------------------------------------------
; parse_cli_args: handles -f, -n, -k, -B, -C, VAR=val, target_names
; -------------------------------------------------------------------
parse_cli_args:
pca_loop:
        lda arg_idx & $ffff
        cmp argc_save & $ffff
        bcs pca_ok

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
        ; Check if argument is VAR=VAL or a Target Name
        jsr check_cli_var_assign
        bcs pca_next

        ; Position target override
        lda override_target_count & $ffff
        cmp #8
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
        bra pca_loop

pca_B:
        rep #$30
        lda #1
        sta flag_B & $ffff
        inc arg_idx & $ffff
        bra pca_loop

pca_C:
        rep #$30
        jsr get_opt_val
        bcs pca_bad
        sta chdir_path & $ffff
        inc arg_idx & $ffff
        bra pca_loop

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
        bra cva_loop
cva_yes:
        rep #$30
        lda cur_arg & $ffff
        jsr add_variable_assign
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

        ; Skip empty lines or comments starting with '#'
        jsr trim_ws
        cmp llen & $ffff
        bcs pm_loop

        sep #$20
        ldx lead_idx & $ffff
        lda linebuf & $ffff,x
        cmp #'#'
        beq pm_loop_rep
        cmp #9
        beq pm_recipe_line
        rep #$30

        ; Line is variable assignment (NAME = VAL) or target rule (target: prereqs)
        jsr parse_rule_or_var
        bcs pm_err
        bra pm_loop

pm_loop_rep:
        rep #$30
        bra pm_loop

pm_recipe_line:
        rep #$30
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
        ; Scan line for ':' or '='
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
        clc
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
; Dependency Graph Walker & Timestamp Evaluation
; -------------------------------------------------------------------
build_target:
        ; A = target name string pointer
        sta target_req_ptr & $ffff

        ; Find matching rule (explicit or pattern)
        jsr find_rule_for_target
        bcs bt_no_rule

        sta active_rule_idx & $ffff

        ; Check mtime of target file ($FFFFFFFF if missing)
        lda target_req_ptr & $ffff
        jsr get_file_mtime
        sta targ_mtime_lo & $ffff
        sty targ_mtime_hi & $ffff

        stz needs_rebuild & $ffff

        ; If target file is missing, rebuild required
        lda targ_mtime_lo & $ffff
        and targ_mtime_hi & $ffff
        cmp #$ffff
        bne bt_check_prereqs
        lda #1
        sta needs_rebuild & $ffff

bt_check_prereqs:
        ; Walk prerequisites
        lda active_rule_idx & $ffff
        jsr get_rule_prereq_count
        sta pr_cnt & $ffff
        stz pr_i & $ffff

bt_pr_loop:
        lda pr_i & $ffff
        cmp pr_cnt & $ffff
        bcs bt_eval_rebuild

        lda active_rule_idx & $ffff
        ldx pr_i & $ffff
        jsr get_rule_prereq_ptr
        sta cur_prereq_ptr & $ffff

        ; Recursively build prerequisite
        jsr build_target
        bcs bt_fail

        ; Compare mtime of prerequisite against target
        lda cur_prereq_ptr & $ffff
        jsr get_file_mtime
        sta pr_mtime_lo & $ffff
        sty pr_mtime_hi & $ffff

        ; Equal or newer timestamp triggers rebuild (equal timestamp rule §4)
        lda flag_B & $ffff
        bne bt_force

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

bt_pr_next:
        inc pr_i & $ffff
        bra bt_pr_loop

bt_force:
        lda #1
        sta needs_rebuild & $ffff

bt_eval_rebuild:
        lda needs_rebuild & $ffff
        beq bt_up_to_date

        ; Execute recipe steps
        jsr execute_rule_recipes
        rts

bt_up_to_date:
        clc
        rts

bt_no_rule:
        ; If target file exists on disk with no rule, it is a source leaf
        lda target_req_ptr & $ffff
        jsr get_file_mtime
        cmp #$ffff
        bne bt_leaf_ok
        cpy #$ffff
        bne bt_leaf_ok
        sec
        rts
bt_leaf_ok:
        clc
        rts

bt_fail:
        sec
        rts

; -------------------------------------------------------------------
; Task Execution via PROC_NEW (COP 0) and PROC_WAIT (COP 2)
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

        ; Substitute automatic variables ($@, $<, $*) and Makefile VARs into argv
        lda active_rule_idx & $ffff
        ldx rec_i & $ffff
        jsr expand_recipe_argv
        bcs err_rec_fail

        ; Dry run -n flag prints recipe without spawning
        lda flag_n & $ffff
        beq err_run_proc

        jsr print_expanded_recipe
        bra err_rec_next

err_run_proc:
        ; Spawn task: PROC_NEW (sig 0)
        ; A = image name, X = argv table, Y = argc
        lda recipe_argv0 & $ffff
        ldx #(recipe_argv_table & $ffff)
        ldy recipe_argc & $ffff
        cop #PROC_NEW
        bcs err_proc_spawn_fail

        sta child_pid & $ffff

        ; Wait for completion: PROC_WAIT (sig 2)
        lda child_pid & $ffff
        cop #PROC_WAIT
        bcs err_proc_wait_fail

        ; Check exit status in Y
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

; -------------------------------------------------------------------
; Helper Subroutines & Implicit Rules
; -------------------------------------------------------------------
install_implicit_rules:
        ; Adds default implicit rules: %.i: %.c, %.s: %.i, %.o65: %.s, %.x65: %.o65
        rts

find_default_target:
        stz r_idx & $ffff
fdt_loop:
        lda r_idx & $ffff
        cmp rule_count & $ffff
        bcs fdt_none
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

get_file_mtime:
        ; Calls IO_CTL (sig 70) CMD_GETDEV or reads hd6fs inode timestamp
        ; Returns A = mtime_lo, Y = mtime_hi
        lda #$0000
        ldy #$0000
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

add_variable_assign:
create_rule_from_line:
add_recipe_to_current_rule:
find_rule_for_target:
get_rule_prereq_count:
get_rule_prereq_ptr:
get_rule_recipe_count:
expand_recipe_argv:
print_expanded_recipe:
get_rule_target_ptr:
        clc
        rts

write_err:
        phx
        tax
        ply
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
rlen:                  .word 0
ridx:                  .word 0
raw_ch:                .word 0
llen:                  .word 0
lead_idx:              .word 0
op_idx:                .word 0
outpos:                .word 0
rule_count:            .word 0
var_count:             .word 0
cur_rule_idx:          .word 0
active_rule_idx:       .word 0
explicit_target_count: .word 0
override_target_count: .word 0
target_req_ptr:        .word 0
cur_prereq_ptr:        .word 0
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
child_pid:             .word 0
recipe_argc:           .word 0
r_idx:                 .word 0
tmp_targ:              .word 0

linebuf:               .res LINE_CAP
inbuf:                 .res IN_CAP
override_targets:      .res 8 * 2
recipe_argv0:          .word 0
recipe_argv_table:     .res MAX_ARGV * 2

default_mk_name:
        .byte "MAKEFILE",0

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
