; pas618.asm — Modular Native 65816 Pascal Compiler
; Features: program, var : integer, recursive procedure/function
;           (stack-relative params, locals, and per-frame return slots),
;           begin/end., compound begin...end blocks,
;           :=, +, -, ( expr ), if <cond> then <stmt> [else <stmt>],
;           while <cond> do <stmt>, readln(<var>), writeln(<expr>).
; Target: CP/Mensch / Native 65816 (fd 0 = stdin, fd 1 = stdout)

        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT  = 4
IO_READ    = 64
IO_WRITE   = 66

MAX_SRC    = 2048
MAX_VARS   = 64
MAX_RTS    = 16
VAR_LEN    = 16
TOK_BUF_SZ = 32
tmp_addr  = $40        ; DP cell: 16-bit pointer for (tmp_addr) indirection
kw_ptr    = $42        ; DP cell: 16-bit pointer for (kw_ptr),y

; -------------------------------------------------------------------
; Token Identifiers
; -------------------------------------------------------------------
TOK_EOF         = 0
TOK_IDENT       = 1
TOK_INT         = 2
TOK_KW_PROGRAM  = 3
TOK_KW_VAR      = 4
TOK_KW_INTEGER  = 5
TOK_KW_BEGIN    = 6
TOK_KW_END      = 7
TOK_KW_WRITELN  = 8
TOK_KW_IF       = 9
TOK_KW_THEN     = 10
TOK_SEMI        = 11
TOK_COLON       = 12
TOK_COMMA       = 13
TOK_DOT         = 14
TOK_ASSIGN      = 15
TOK_LPAREN      = 16
TOK_RPAREN      = 17
TOK_PLUS        = 18
TOK_MINUS       = 19
TOK_EQ          = 20
TOK_LT          = 21
TOK_GT          = 22
TOK_KW_WHILE    = 23
TOK_KW_DO       = 24
TOK_KW_ELSE     = 25
TOK_KW_READLN   = 26
TOK_KW_PROC     = 27
TOK_KW_FUNC     = 28

; Variable storage classes:
;   0 = global (.word v_<name> in DATA)
;   1 = parameter (stack slot at _fp + 4 + 2*(P - 1 - slot_idx))
;   2 = local     (stack slot at _fp - ret_bytes - 2*(slot_idx + 1))
VAR_GLOBAL      = 0
VAR_PARAM       = 1
VAR_LOCAL       = 2

        .segment "CODE"
start:
        clc
        xce
        rep #$30
        tdc
        sta dpbase & $ffff

        stz src_len & $ffff
        stz src_pos & $ffff
        stz var_cnt & $ffff
        stz rt_cnt & $ffff
        stz cur_rt_idx & $ffff
        stz in_routine & $ffff
        stz has_writeln & $ffff
        stz has_readln & $ffff
        stz need_sep & $ffff
        stz lbl_seq & $ffff
        stz _fp_init & $ffff

        jsr read_all
        bcs fail_io

        lda #(hdr_prolog & $ffff)
        ldx #hdr_prolog_len
        jsr write_out
        bcs fail_io

        jsr lexer_next_token
        jsr parse_program
        bcs fail_syn

        lda #0
        cop #PROC_EXIT

fail_io:
        lda #(err_io & $ffff)
        ldx #err_io_len
        jsr write_err
        lda #1
        cop #PROC_EXIT

fail_syn:
        lda #(err_syn & $ffff)
        ldx #err_syn_len
        jsr write_err
        lda #1
        cop #PROC_EXIT

; ===================================================================
; RECURSIVE DESCENT PARSER
; ===================================================================

parse_program:
        lda cur_tok_type & $ffff
        cmp #TOK_KW_PROGRAM
        beq brf_122
        jmp pp_err
brf_122:
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_IDENT
        beq brf_127
        jmp pp_err
brf_127:
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_SEMI
        beq brf_132
        jmp pp_err
brf_132:
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_KW_VAR
        bne pp_routines
        stz in_routine & $ffff
        stz cur_var_kind & $ffff
        jsr parse_var_decl_block
        bcc brf_141
        jmp pp_err
brf_141:

pp_routines:
        lda cur_tok_type & $ffff
        cmp #TOK_KW_PROC
        beq pp_do_routine
        cmp #TOK_KW_FUNC
        beq pp_do_routine
        bra pp_body

pp_do_routine:
        jsr parse_routine_decl
        bcs pp_err
        bra pp_routines

pp_body:
        lda #(asm_main_lbl & $ffff)
        ldx #asm_main_lbl_len
        jsr write_out
        bcs pp_err

        stz in_routine & $ffff
        stz cur_rt_idx & $ffff
        jsr parse_compound_block
        bcs pp_err

        lda cur_tok_type & $ffff
        cmp #TOK_DOT
        bne pp_err

        lda #(asm_epilog & $ffff)
        ldx #asm_epilog_len
        jsr write_out
        bcs pp_err

        lda has_writeln & $ffff
        beq pp_check_readln_rt
        lda #(asm_print_rt & $ffff)
        ldx #asm_print_rt_len
        jsr write_out
        bcs pp_err

pp_check_readln_rt:
        lda has_readln & $ffff
        beq pp_emit_data
        lda #(asm_readln_rt & $ffff)
        ldx #asm_readln_rt_len
        jsr write_out
        bcs pp_err

pp_emit_data:
        lda #(asm_data_hdr & $ffff)
        ldx #asm_data_hdr_len
        jsr write_out
        bcs pp_err

        jsr emit_global_var_decls
        bcs pp_err

        lda has_writeln & $ffff
        beq pp_data_rl_chk
        lda #(asm_data_wr & $ffff)
        ldx #asm_data_wr_len
        jsr write_out
        bcs pp_err

pp_data_rl_chk:
        lda has_readln & $ffff
        beq pp_done
        lda #(asm_data_rl & $ffff)
        ldx #asm_data_rl_len
        jsr write_out
        bcs pp_err

pp_done:
        clc
        rts

pp_err:
        sec
        rts

; -------------------------------------------------------------------
; parse_routine_decl:
;   ('procedure' <id> [ '(' <params> : integer ')' ] ';'
;  | 'function'  <id> [ '(' <params> : integer ')' ] ':' integer ';')
;   [ 'var' <locals> : integer; ]* <compound_block> ';'
; -------------------------------------------------------------------
parse_routine_decl:
        lda cur_tok_type & $ffff
        cmp #TOK_KW_FUNC
        beq prd_is_func
        lda #0
        bra prd_got_kind
prd_is_func:
        lda #1
prd_got_kind:
        sta cur_rt_is_func & $ffff

        jsr lexer_next_token
        lda cur_tok_type & $ffff
        cmp #TOK_IDENT
        beq brf_243
        jmp prd_err
brf_243:

        jsr add_routine
        bcc brf_246
        jmp prd_err
brf_246:
        sta cur_rt_idx & $ffff
        jsr lexer_next_token

        lda #1
        sta in_routine & $ffff
        stz cur_rt_param_cnt & $ffff
        stz cur_rt_local_cnt & $ffff

        lda cur_tok_type & $ffff
        cmp #TOK_LPAREN
        bne prd_after_params

        jsr lexer_next_token
prd_param_loop:
        lda cur_tok_type & $ffff
        cmp #TOK_IDENT
        beq brf_263
        jmp prd_err
brf_263:

        lda #VAR_PARAM
        sta cur_var_kind & $ffff
        lda cur_rt_param_cnt & $ffff
        sta cur_var_slot & $ffff
        jsr add_var
        bcc brf_270
        jmp prd_err
brf_270:
        inc cur_rt_param_cnt & $ffff
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_COMMA
        bne prd_param_colon
        jsr lexer_next_token
        bra prd_param_loop

prd_param_colon:
        cmp #TOK_COLON
        beq brf_282
        jmp prd_err
brf_282:
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_KW_INTEGER
        bne prd_err
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_RPAREN
        bne prd_err
        jsr lexer_next_token

prd_after_params:
        ldx cur_rt_idx & $ffff
        lda cur_rt_param_cnt & $ffff
        sta rt_param_cnt & $ffff,x

        lda cur_rt_is_func & $ffff
        beq prd_expect_semi

        lda cur_tok_type & $ffff
        cmp #TOK_COLON
        bne prd_err
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_KW_INTEGER
        bne prd_err
        jsr lexer_next_token

prd_expect_semi:
        lda cur_tok_type & $ffff
        cmp #TOK_SEMI
        bne prd_err
        jsr lexer_next_token

prd_locals_loop:
        lda cur_tok_type & $ffff
        cmp #TOK_KW_VAR
        bne prd_emit_hdr
        lda #VAR_LOCAL
        sta cur_var_kind & $ffff
        jsr parse_var_decl_block
        bcs prd_err
        bra prd_locals_loop

prd_emit_hdr:
        ldx cur_rt_idx & $ffff
        lda cur_rt_local_cnt & $ffff
        sta rt_local_cnt & $ffff,x

        jsr emit_routine_prologue
        bcs prd_err

        jsr parse_compound_block
        bcs prd_err

        jsr emit_routine_epilogue
        bcs prd_err

        lda cur_tok_type & $ffff
        cmp #TOK_SEMI
        bne prd_err
        jsr lexer_next_token

        stz in_routine & $ffff
        stz cur_rt_idx & $ffff
        clc
        rts

prd_err:
        stz in_routine & $ffff
        sec
        rts

; -------------------------------------------------------------------
; parse_compound_block: 'begin' [ <stmt> ( ';' <stmt> )* [ ';' ] ] 'end'
; -------------------------------------------------------------------
parse_compound_block:
        lda cur_tok_type & $ffff
        cmp #TOK_KW_BEGIN
        bne pcb_err
        jsr lexer_next_token

        lda need_sep & $ffff
        pha
        stz need_sep & $ffff

pcb_loop:
        lda cur_tok_type & $ffff
        cmp #TOK_KW_END
        beq pcb_done
        cmp #TOK_EOF
        beq pcb_err_pop

        cmp #TOK_SEMI
        bne pcb_expect_stmt
        jsr lexer_next_token
        stz need_sep & $ffff
        bra pcb_loop

pcb_expect_stmt:
        lda need_sep & $ffff
        bne pcb_err_pop

        jsr parse_statement
        bcs pcb_err_pop

        lda #1
        sta need_sep & $ffff
        bra pcb_loop

pcb_done:
        pla
        sta need_sep & $ffff
        jsr lexer_next_token
        clc
        rts

pcb_err_pop:
        pla
        sta need_sep & $ffff
pcb_err:
        sec
        rts

parse_statement:
        lda cur_tok_type & $ffff
        cmp #TOK_KW_BEGIN
        beq ps_block
        cmp #TOK_KW_IF
        beq ps_if
        cmp #TOK_KW_WHILE
        beq ps_while
        cmp #TOK_KW_READLN
        beq ps_readln
        cmp #TOK_KW_WRITELN
        beq ps_writeln
        cmp #TOK_IDENT
        beq ps_ident_stmt
        sec
        rts

ps_block:
        jmp parse_compound_block
ps_if:
        jmp parse_if_stmt
ps_while:
        jmp parse_while_stmt
ps_readln:
        jmp parse_readln_stmt
ps_writeln:
        jmp parse_writeln_stmt
ps_ident_stmt:
        jsr find_routine
        bcs ps_do_assign
        sta call_rt_idx & $ffff
        jmp parse_proc_call_stmt
ps_do_assign:
        jmp parse_assign_stmt

; -------------------------------------------------------------------
; parse_var_decl_block: var <id>, ... : integer;
; -------------------------------------------------------------------
parse_var_decl_block:
        jsr lexer_next_token

pv_group:
pv_name:
        lda cur_tok_type & $ffff
        cmp #TOK_IDENT
        bne pv_err

        lda in_routine & $ffff
        beq pv_global_var
        lda #VAR_LOCAL
        sta cur_var_kind & $ffff
        lda cur_rt_local_cnt & $ffff
        sta cur_var_slot & $ffff
        jsr add_var
        bcs pv_err
        inc cur_rt_local_cnt & $ffff
        bra pv_after_add

pv_global_var:
        lda #VAR_GLOBAL
        sta cur_var_kind & $ffff
        stz cur_var_slot & $ffff
        jsr add_var
        bcs pv_err

pv_after_add:
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_COMMA
        bne pv_colon
        jsr lexer_next_token
        bra pv_name

pv_colon:
        cmp #TOK_COLON
        bne pv_err
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_KW_INTEGER
        bne pv_err
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_SEMI
        bne pv_err
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_IDENT
        beq pv_group
        clc
        rts

pv_err:
        sec
        rts

; -------------------------------------------------------------------
; parse_if_stmt:
;   if <expr> <relop> <expr> then <stmt> [ else <stmt> ]
; -------------------------------------------------------------------
parse_if_stmt:
        jsr lexer_next_token

        inc lbl_seq & $ffff
        lda lbl_seq & $ffff
        pha

        jsr parse_expr
        bcs pif_err_pop
        lda #(asm_push_lhs & $ffff)
        ldx #asm_push_lhs_len
        jsr write_out
        bcs pif_err_pop

        lda cur_tok_type & $ffff
        sta relop_tok & $ffff
        cmp #TOK_EQ
        beq pif_got_op
        cmp #TOK_LT
        beq pif_got_op
        cmp #TOK_GT
        beq pif_got_op
        bra pif_err_pop

pif_got_op:
        jsr lexer_next_token

        jsr parse_expr
        bcs pif_err_pop

        lda #(asm_cmp_setup & $ffff)
        ldx #asm_cmp_setup_len
        jsr write_out
        bcs pif_err_pop

        pla
        sta cur_lbl_id & $ffff
        pha
        jsr emit_if_cond_and_jmp_false
        bcs pif_err_pop

        lda cur_tok_type & $ffff
        cmp #TOK_KW_THEN
        bne pif_err_pop
        jsr lexer_next_token

        jsr parse_statement
        bcs pif_err_pop

        pla
        sta cur_lbl_id & $ffff
        pha
        jsr emit_jmp_if_end
        bcs pif_err_pop

        pla
        sta cur_lbl_id & $ffff
        pha
        jsr emit_if_else_label
        bcs pif_err_pop

        lda cur_tok_type & $ffff
        cmp #TOK_KW_ELSE
        bne pif_no_else
        jsr lexer_next_token
        jsr parse_statement
        bcs pif_err_pop

pif_no_else:
        pla
        jsr emit_if_end_label
        rts

pif_err_pop:
        pla
pif_err:
        sec
        rts

; -------------------------------------------------------------------
; parse_while_stmt: while <expr> ( '=' | '<' | '>' ) <expr> do <stmt>
; -------------------------------------------------------------------
parse_while_stmt:
        jsr lexer_next_token

        inc lbl_seq & $ffff
        lda lbl_seq & $ffff
        pha

        sta cur_lbl_id & $ffff
        jsr emit_while_top_label
        bcs pwh_err_pop

        jsr parse_expr
        bcs pwh_err_pop
        lda #(asm_push_lhs & $ffff)
        ldx #asm_push_lhs_len
        jsr write_out
        bcs pwh_err_pop

        lda cur_tok_type & $ffff
        sta relop_tok & $ffff
        cmp #TOK_EQ
        beq pwh_got_op
        cmp #TOK_LT
        beq pwh_got_op
        cmp #TOK_GT
        beq pwh_got_op
        bra pwh_err_pop

pwh_got_op:
        jsr lexer_next_token

        jsr parse_expr
        bcs pwh_err_pop

        lda #(asm_cmp_setup & $ffff)
        ldx #asm_cmp_setup_len
        jsr write_out
        bcs pwh_err_pop

        pla
        sta cur_lbl_id & $ffff
        pha
        jsr emit_while_cond_and_jmp
        bcs pwh_err_pop

        lda cur_tok_type & $ffff
        cmp #TOK_KW_DO
        bne pwh_err_pop
        jsr lexer_next_token

        jsr parse_statement
        bcs pwh_err_pop

        pla
        sta cur_lbl_id & $ffff
        jsr emit_while_loop_back
        bcs pwh_err
        lda cur_lbl_id & $ffff
        jsr emit_while_end_label
        rts

pwh_err_pop:
        pla
pwh_err:
        sec
        rts

emit_if_cond_and_jmp_false:
        lda relop_tok & $ffff
        cmp #TOK_EQ
        beq eicf_eq
        cmp #TOK_LT
        beq eicf_lt
        cmp #TOK_GT
        bne brf_686
        jmp eicf_gt
brf_686:
        sec
        rts

eicf_eq:
        lda #(asm_beq_ok_pre & $ffff)
        ldx #asm_beq_ok_pre_len
        jsr write_out
        bcc brf_676
        jmp eicf_err
brf_676:
        lda #(asm_if_ok_lbl_pre & $ffff)
        ldx #asm_if_ok_lbl_pre_len
        jsr write_out
        bcc brf_680
        jmp eicf_err
brf_680:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_683
        jmp eicf_err
brf_683:

        jsr emit_jmp_if_else
        bcc brf_686
        jmp eicf_err
brf_686b:

        lda #(asm_if_ok_lbl_pre & $ffff)
        ldx #asm_if_ok_lbl_pre_len
        jsr write_out
        bcc brf_691
        jmp eicf_err
brf_691:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts

eicf_lt:
        lda #(asm_bcc_ok_pre & $ffff)
        ldx #asm_bcc_ok_pre_len
        jsr write_out
        bcc brf_701
        jmp eicf_err
brf_701:
        lda #(asm_if_ok_lbl_pre & $ffff)
        ldx #asm_if_ok_lbl_pre_len
        jsr write_out
        bcc brf_705
        jmp eicf_err
brf_705:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_708
        jmp eicf_err
brf_708:

        jsr emit_jmp_if_else
        bcc brf_711
        jmp eicf_err
brf_711:

        lda #(asm_if_ok_lbl_pre & $ffff)
        ldx #asm_if_ok_lbl_pre_len
        jsr write_out
        bcc brf_716
        jmp eicf_err
brf_716:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts

eicf_gt:
        lda #(asm_bcc_skip_pre & $ffff)
        ldx #asm_bcc_skip_pre_len
        jsr write_out
        bcs eicf_err
        lda #(asm_if_skip_lbl_pre & $ffff)
        ldx #asm_if_skip_lbl_pre_len
        jsr write_out
        bcs eicf_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcs eicf_err

        lda #(asm_beq_skip_pre & $ffff)
        ldx #asm_beq_skip_pre_len
        jsr write_out
        bcs eicf_err
        lda #(asm_if_skip_lbl_pre & $ffff)
        ldx #asm_if_skip_lbl_pre_len
        jsr write_out
        bcs eicf_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcs eicf_err

        lda #(asm_bra_ok_pre & $ffff)
        ldx #asm_bra_ok_pre_len
        jsr write_out
        bcs eicf_err
        lda #(asm_if_ok_lbl_pre & $ffff)
        ldx #asm_if_ok_lbl_pre_len
        jsr write_out
        bcs eicf_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcs eicf_err

        lda #(asm_if_skip_lbl_pre & $ffff)
        ldx #asm_if_skip_lbl_pre_len
        jsr write_out
        bcs eicf_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        bcs eicf_err

        jsr emit_jmp_if_else
        bcs eicf_err

        lda #(asm_if_ok_lbl_pre & $ffff)
        ldx #asm_if_ok_lbl_pre_len
        jsr write_out
        bcs eicf_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts

eicf_err:
        sec
        rts

emit_jmp_if_else:
        lda #(asm_jmp_if_else_pre & $ffff)
        ldx #asm_jmp_if_else_pre_len
        jsr write_out
        bcs ejiel_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        clc
        rts
ejiel_err:
        sec
        rts

emit_jmp_if_end:
        lda #(asm_jmp_if_end_pre & $ffff)
        ldx #asm_jmp_if_end_pre_len
        jsr write_out
        bcs ejie_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        clc
        rts
ejie_err:
        sec
        rts

emit_if_else_label:
        lda #(asm_if_else_lbl_pre & $ffff)
        ldx #asm_if_else_lbl_pre_len
        jsr write_out
        bcs eifels_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts
eifels_err:
        sec
        rts

emit_if_end_label:
        sta tmp_lbl_id & $ffff
        lda #(asm_if_lbl_pre & $ffff)
        ldx #asm_if_lbl_pre_len
        jsr write_out
        bcs eiel_err
        lda tmp_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts
eiel_err:
        sec
        rts

emit_while_top_label:
        lda #(asm_wh_top_pre & $ffff)
        ldx #asm_wh_top_pre_len
        jsr write_out
        bcs ewtl_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts
ewtl_err:
        sec
        rts

emit_while_cond_and_jmp:
        lda relop_tok & $ffff
        cmp #TOK_EQ
        beq ewc_eq
        cmp #TOK_LT
        beq ewc_lt
        cmp #TOK_GT
        bne brf_894
        jmp ewc_gt
brf_894:
        sec
        rts

ewc_eq:
        lda #(asm_beq_ok_pre & $ffff)
        ldx #asm_beq_ok_pre_len
        jsr write_out
        bcc brf_864
        jmp ewc_err
brf_864:
        lda #(asm_wh_ok_lbl_pre & $ffff)
        ldx #asm_wh_ok_lbl_pre_len
        jsr write_out
        bcc brf_868
        jmp ewc_err
brf_868:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_871
        jmp ewc_err
brf_871:

        jsr emit_jmp_wh_end
        bcc brf_874
        jmp ewc_err
brf_874:

        lda #(asm_wh_ok_lbl_pre & $ffff)
        ldx #asm_wh_ok_lbl_pre_len
        jsr write_out
        bcc brf_879
        jmp ewc_err
brf_879:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts

ewc_lt:
        lda #(asm_bcc_ok_pre & $ffff)
        ldx #asm_bcc_ok_pre_len
        jsr write_out
        bcc brf_889
        jmp ewc_err
brf_889:
        lda #(asm_wh_ok_lbl_pre & $ffff)
        ldx #asm_wh_ok_lbl_pre_len
        jsr write_out
        bcc brf_893
        jmp ewc_err
brf_893:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_896
        jmp ewc_err
brf_896:

        jsr emit_jmp_wh_end
        bcc brf_899
        jmp ewc_err
brf_899:

        lda #(asm_wh_ok_lbl_pre & $ffff)
        ldx #asm_wh_ok_lbl_pre_len
        jsr write_out
        bcc brf_904
        jmp ewc_err
brf_904:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts

ewc_gt:
        lda #(asm_bcc_skip_pre & $ffff)
        ldx #asm_bcc_skip_pre_len
        jsr write_out
        bcs ewc_err
        lda #(asm_wh_skip_lbl_pre & $ffff)
        ldx #asm_wh_skip_lbl_pre_len
        jsr write_out
        bcs ewc_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcs ewc_err

        lda #(asm_beq_skip_pre & $ffff)
        ldx #asm_beq_skip_pre_len
        jsr write_out
        bcs ewc_err
        lda #(asm_wh_skip_lbl_pre & $ffff)
        ldx #asm_wh_skip_lbl_pre_len
        jsr write_out
        bcs ewc_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcs ewc_err

        lda #(asm_bra_ok_pre & $ffff)
        ldx #asm_bra_ok_pre_len
        jsr write_out
        bcs ewc_err
        lda #(asm_wh_ok_lbl_pre & $ffff)
        ldx #asm_wh_ok_lbl_pre_len
        jsr write_out
        bcs ewc_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcs ewc_err

        lda #(asm_wh_skip_lbl_pre & $ffff)
        ldx #asm_wh_skip_lbl_pre_len
        jsr write_out
        bcs ewc_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        bcs ewc_err

        jsr emit_jmp_wh_end
        bcs ewc_err

        lda #(asm_wh_ok_lbl_pre & $ffff)
        ldx #asm_wh_ok_lbl_pre_len
        jsr write_out
        bcs ewc_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts

ewc_err:
        sec
        rts

emit_jmp_wh_end:
        lda #(asm_jmp_wh_end_pre & $ffff)
        ldx #asm_jmp_wh_end_pre_len
        jsr write_out
        bcs ejwe_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        clc
        rts
ejwe_err:
        sec
        rts

emit_while_loop_back:
        lda #(asm_wh_jmp_top_pre & $ffff)
        ldx #asm_wh_jmp_top_pre_len
        jsr write_out
        bcs ewlb_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        clc
        rts
ewlb_err:
        sec
        rts

emit_while_end_label:
        lda #(asm_wh_end_pre & $ffff)
        ldx #asm_wh_end_pre_len
        jsr write_out
        bcs ewel_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts
ewel_err:
        sec
        rts

; -------------------------------------------------------------------
; parse_proc_call_stmt: <proc_ident> [ '(' <expr> ( ',' <expr> )* ')' ]
; -------------------------------------------------------------------
parse_proc_call_stmt:
        jsr lexer_next_token
        lda call_rt_idx & $ffff
        jsr parse_arg_list_and_call
        bcs ppcs_err
        lda call_arg_cnt & $ffff
        beq ppcs_done
        jsr emit_drop_args
ppcs_done:
        clc
        rts
ppcs_err:
        sec
        rts

; -------------------------------------------------------------------
; parse_readln_stmt: readln ( <var_ident> )
; -------------------------------------------------------------------
parse_readln_stmt:
        jsr lexer_next_token
        lda cur_tok_type & $ffff
        cmp #TOK_LPAREN
        bne prl_err
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_IDENT
        bne prl_err
        jsr find_var
        bcs prl_err
        sta cur_var_idx & $ffff
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_RPAREN
        bne prl_err
        jsr lexer_next_token

        lda #1
        sta has_readln & $ffff

        lda #(asm_readln_call & $ffff)
        ldx #asm_readln_call_len
        jsr write_out
        bcs prl_err

        jsr emit_sta_var
        rts

prl_err:
        sec
        rts

; -------------------------------------------------------------------
; parse_writeln_stmt: writeln ( <expr> )
; -------------------------------------------------------------------
parse_writeln_stmt:
        jsr lexer_next_token
        lda cur_tok_type & $ffff
        cmp #TOK_LPAREN
        bne pws_err
        jsr lexer_next_token

        jsr parse_expr
        bcs pws_err

        lda cur_tok_type & $ffff
        cmp #TOK_RPAREN
        bne pws_err
        jsr lexer_next_token

        lda #1
        sta has_writeln & $ffff
        lda #(asm_print_call & $ffff)
        ldx #asm_print_call_len
        jsr write_out
        rts

pws_err:
        sec
        rts

; -------------------------------------------------------------------
; parse_assign_stmt: <target_id> := <expr>
; If <target_id> matches the enclosing function name, stores into
; the current frame's return slot [_fp - 2]; otherwise stores into var.
; -------------------------------------------------------------------
parse_assign_stmt:
        lda in_routine & $ffff
        beq pas_check_var
        lda cur_rt_idx & $ffff
        sta chk_rt_idx & $ffff
        jsr is_cur_tok_routine
        bcc pas_func_ret

pas_check_var:
        jsr find_var
        bcs pas_err
        sta cur_var_idx & $ffff
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_ASSIGN
        bne pas_err
        jsr lexer_next_token

        jsr parse_expr
        bcs pas_err

        jsr emit_sta_var
        rts

pas_func_ret:
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_ASSIGN
        bne pas_err
        jsr lexer_next_token

        jsr parse_expr
        bcs pas_err

        jsr emit_sta_cur_fn_ret
        rts

pas_err:
        sec
        rts

; -------------------------------------------------------------------
; parse_arg_list_and_call:
;   Input: A = target routine index
;   Evaluates optional '(' <expr> ( ',' <expr> )* ')' pushing each
;   value onto the stack, then emits 'jsr _rt_<name>'.
;   Sets call_arg_cnt to number of pushed arguments.
; -------------------------------------------------------------------
parse_arg_list_and_call:
        sta call_rt_idx & $ffff
        stz call_arg_cnt & $ffff

        lda cur_tok_type & $ffff
        cmp #TOK_LPAREN
        bne palc_emit_jsr

        jsr lexer_next_token
        lda cur_tok_type & $ffff
        cmp #TOK_RPAREN
        beq palc_close_paren

palc_arg_loop:
        jsr parse_expr
        bcs palc_err

        lda #(asm_push_lhs & $ffff)
        ldx #asm_push_lhs_len
        jsr write_out
        bcs palc_err

        inc call_arg_cnt & $ffff

        lda cur_tok_type & $ffff
        cmp #TOK_COMMA
        bne palc_close_paren
        jsr lexer_next_token
        bra palc_arg_loop

palc_close_paren:
        lda cur_tok_type & $ffff
        cmp #TOK_RPAREN
        bne palc_err
        jsr lexer_next_token

palc_emit_jsr:
        lda call_rt_idx & $ffff
        jsr emit_jsr_routine
        rts

palc_err:
        sec
        rts

; -------------------------------------------------------------------
; parse_expr: <term> ( ( '+' | '-' ) <term> )*
; -------------------------------------------------------------------
parse_expr:
        jsr parse_term
        bcs pe_err

pe_loop:
        lda cur_tok_type & $ffff
        cmp #TOK_PLUS
        beq pe_add
        cmp #TOK_MINUS
        beq pe_sub
        clc
        rts

pe_add:
        jsr lexer_next_token
        lda #(asm_push_lhs & $ffff)
        ldx #asm_push_lhs_len
        jsr write_out
        bcs pe_err
        jsr parse_term
        bcs pe_err
        lda #(asm_add_rhs & $ffff)
        ldx #asm_add_rhs_len
        jsr write_out
        bcs pe_err
        bra pe_loop

pe_sub:
        jsr lexer_next_token
        lda #(asm_push_lhs & $ffff)
        ldx #asm_push_lhs_len
        jsr write_out
        bcs pe_err
        jsr parse_term
        bcs pe_err
        lda #(asm_sub_rhs & $ffff)
        ldx #asm_sub_rhs_len
        jsr write_out
        bcs pe_err
        bra pe_loop

pe_err:
        sec
        rts

; -------------------------------------------------------------------
; parse_term: <int_literal> | <func_call> | <var_ident> | '(' <expr> ')'
; -------------------------------------------------------------------
parse_term:
        lda cur_tok_type & $ffff
        cmp #TOK_INT
        beq pt_int
        cmp #TOK_IDENT
        beq pt_ident
        cmp #TOK_LPAREN
        beq pt_paren
        sec
        rts

pt_int:
        lda cur_tok_val & $ffff
        sta imm_val & $ffff
        jsr emit_lda_imm16
        bcs pt_err
        jsr lexer_next_token
        clc
        rts

pt_ident:
        ; If inside a function and identifier names the enclosing function
        ; (not followed by '('), read the current frame's return slot.
        lda in_routine & $ffff
        beq pt_check_rt
        ldx cur_rt_idx & $ffff
        lda rt_is_func & $ffff,x
        beq pt_check_rt
        lda cur_rt_idx & $ffff
        sta chk_rt_idx & $ffff
        jsr is_cur_tok_routine
        bcs pt_check_rt
        jsr emit_lda_cur_fn_ret
        bcs pt_err
        jsr lexer_next_token
        clc
        rts

pt_check_rt:
        jsr find_routine
        bcs pt_var
        sta call_rt_idx & $ffff
        jsr lexer_next_token
        lda call_rt_idx & $ffff
        jsr parse_arg_list_and_call
        bcs pt_err
        lda call_arg_cnt & $ffff
        beq pt_after_drop
        jsr emit_drop_args
        bcs pt_err
pt_after_drop:
        lda #(asm_lda_fn_tmp & $ffff)
        ldx #asm_lda_fn_tmp_len
        jsr write_out
        bcs pt_err
        clc
        rts

pt_var:
        jsr find_var
        bcs pt_err
        sta cur_var_idx & $ffff
        jsr emit_lda_var
        bcs pt_err
        jsr lexer_next_token
        clc
        rts

pt_paren:
        jsr lexer_next_token
        jsr parse_expr
        bcs pt_err
        lda cur_tok_type & $ffff
        cmp #TOK_RPAREN
        bne pt_err
        jsr lexer_next_token
        clc
        rts

pt_err:
        sec
        rts

; ===================================================================
; LEXICAL SCANNER
; ===================================================================

lexer_next_token:
lnt_skip_ws:
        jsr l_peek_ch
        bcs lnt_eof
        cmp #$0021
        bcs lnt_dispatch
        inc src_pos & $ffff
        bra lnt_skip_ws

lnt_eof:
        lda #TOK_EOF
        sta cur_tok_type & $ffff
        stz cur_tok_len & $ffff
        clc
        rts

lnt_dispatch:
        cmp #$003A              ; ':'
        bne lnt_single_punct
        inc src_pos & $ffff
        jsr l_peek_ch
        bcs lnt_is_colon
        cmp #$003D              ; '='
        bne lnt_is_colon
        inc src_pos & $ffff
        lda #TOK_ASSIGN
        sta cur_tok_type & $ffff
        clc
        rts

lnt_is_colon:
        lda #TOK_COLON
        sta cur_tok_type & $ffff
        clc
        rts

lnt_single_punct:
        cmp #$003B              ; ';'
        beq lnt_p_semi
        cmp #$002C              ; ','
        beq lnt_p_comma
        cmp #$002E              ; '.'
        beq lnt_p_dot
        cmp #$0028              ; '('
        beq lnt_p_lparen
        cmp #$0029              ; ')'
        beq lnt_p_rparen
        cmp #$002B              ; '+'
        beq lnt_p_plus
        cmp #$002D              ; '-'
        beq lnt_p_minus
        cmp #$003D              ; '='
        beq lnt_p_eq
        cmp #$003C              ; '<'
        beq lnt_p_lt
        cmp #$003E              ; '>'
        beq lnt_p_gt
        bra lnt_check_alpha_num

lnt_p_semi:   lda #TOK_SEMI   
         bra lnt_emit_single
lnt_p_comma:  lda #TOK_COMMA  
         bra lnt_emit_single
lnt_p_dot:    lda #TOK_DOT    
         bra lnt_emit_single
lnt_p_lparen: lda #TOK_LPAREN 
         bra lnt_emit_single
lnt_p_rparen: lda #TOK_RPAREN 
         bra lnt_emit_single
lnt_p_plus:   lda #TOK_PLUS   
         bra lnt_emit_single
lnt_p_minus:  lda #TOK_MINUS  
         bra lnt_emit_single
lnt_p_eq:     lda #TOK_EQ     
         bra lnt_emit_single
lnt_p_lt:     lda #TOK_LT     
         bra lnt_emit_single
lnt_p_gt:     lda #TOK_GT     
         bra lnt_emit_single

lnt_emit_single:
        sta cur_tok_type & $ffff
        inc src_pos & $ffff
        clc
        rts

lnt_check_alpha_num:
        cmp #$0030
        bcc lnt_check_ident
        cmp #$003A
        bcs lnt_check_ident
        jmp lnt_read_number

lnt_check_ident:
        jsr l_is_ident_char
        bcs lnt_read_ident
        sec
        rts

lnt_read_number:
        stz cur_tok_val & $ffff
        stz cur_tok_len & $ffff
lrn_loop:
        jsr l_peek_ch
        bcs lrn_done
        cmp #$0030
        bcc lrn_done
        cmp #$003A
        bcs lrn_done

        sec
        sbc #$0030
        pha
        lda cur_tok_val & $ffff
        asl a
        sta tmp_off & $ffff
        asl a
        asl a
        clc
        adc tmp_off & $ffff
        sta cur_tok_val & $ffff
        pla
        clc
        adc cur_tok_val & $ffff
        sta cur_tok_val & $ffff

        inc cur_tok_len & $ffff
        inc src_pos & $ffff
        bra lrn_loop

lrn_done:
        lda #TOK_INT
        sta cur_tok_type & $ffff
        clc
        rts

lnt_read_ident:
        stz cur_tok_len & $ffff
lri_loop:
        jsr l_peek_ch
        bcs lri_done
        jsr l_is_ident_char
        bcc lri_done

        ldx cur_tok_len & $ffff
        cpx #(TOK_BUF_SZ - 1)
        bcs lri_adv
        sep #$20
        sta cur_tok_str & $ffff,x
        rep #$30
        inc cur_tok_len & $ffff
lri_adv:
        inc src_pos & $ffff
        bra lri_loop

lri_done:
        ldx cur_tok_len & $ffff
        sep #$20
        lda #0
        sta cur_tok_str & $ffff,x
        rep #$30

        jsr l_match_keyword
        sta cur_tok_type & $ffff
        clc
        rts

l_match_keyword:
        stz kw_idx & $ffff
lmk_loop:
        lda kw_idx & $ffff
        asl a
        asl a
        tax
        lda kw_table & $ffff,x
        beq lmk_not_found

        sta kw_ptr
        lda kw_table+2 & $ffff,x
        sta kw_type & $ffff

        ldy #0
lmk_cmp:
        lda cur_tok_str & $ffff,y
        and #$00FF
        beq lmk_check_end

        sep #$20
        lda (kw_ptr),y
        rep #$30
        and #$00FF
        beq lmk_next

        ora #$0020
        sta tmp_ch & $ffff
        lda cur_tok_str & $ffff,y
        and #$00FF
        ora #$0020
        cmp tmp_ch & $ffff
        bne lmk_next
        iny
        bra lmk_cmp

lmk_check_end:
        sep #$20
        lda (kw_ptr),y
        rep #$30
        and #$00FF
        bne lmk_next

        lda kw_type & $ffff
        rts

lmk_next:
        inc kw_idx & $ffff
        bra lmk_loop

lmk_not_found:
        lda #TOK_IDENT
        rts

; ===================================================================
; FRAME, EMISSION, ROUTINE & SYMBOL TABLE ROUTINES
; ===================================================================

add_routine:
        rep #$30
        lda rt_cnt & $ffff
        cmp #MAX_RTS
        bcs ar_full

        asl a
         asl a
         asl a
         asl a
        clc
        adc #(rt_names & $ffff)
        sta slot_ptr & $ffff

        ldx #0
ar_copy:
        cpx cur_tok_len & $ffff
        bcs ar_zero

        lda cur_tok_str & $ffff,x
        and #$00FF
        sta tmp_ch & $ffff

        txa
        clc
        adc slot_ptr & $ffff
        sta tmp_addr

        sep #$20
        lda tmp_ch & $ffff
        sta (tmp_addr)
        rep #$30
        bra ar_next

ar_zero:
        txa
        clc
        adc slot_ptr & $ffff
        sta tmp_addr

        sep #$20
        lda #0
        sta (tmp_addr)
        rep #$30

ar_next:
        inx
        cpx #VAR_LEN
        bcc ar_copy

        ldx rt_cnt & $ffff
        lda cur_rt_is_func & $ffff
        sta rt_is_func & $ffff,x
        stz rt_param_cnt & $ffff,x
        stz rt_local_cnt & $ffff,x

        txa
        inc rt_cnt & $ffff
        clc
        rts

ar_full:
        sec
        rts

find_routine:
        rep #$30
        stz rt_idx & $ffff
fr_loop:
        lda rt_idx & $ffff
        cmp rt_cnt & $ffff
        bcs fr_miss

        asl a
         asl a
         asl a
         asl a
        clc
        adc #(rt_names & $ffff)
        sta slot_ptr & $ffff

        ldx #0
fr_cmp:
        cpx cur_tok_len & $ffff
        beq fr_end_chk

        lda cur_tok_str & $ffff,x
        and #$00FF
        sta tmp_ch & $ffff

        txa
        clc
        adc slot_ptr & $ffff
        sta tmp_addr

        sep #$20
        lda (tmp_addr)
        rep #$30
        and #$00FF
        cmp tmp_ch & $ffff
        bne fr_next

        inx
        bra fr_cmp

fr_end_chk:
        txa
        clc
        adc slot_ptr & $ffff
        sta tmp_addr

        sep #$20
        lda (tmp_addr)
        rep #$30
        and #$00FF
        bne fr_next

        lda rt_idx & $ffff
        clc
        rts

fr_next:
        inc rt_idx & $ffff
        bra fr_loop

fr_miss:
        sec
        rts

is_cur_tok_routine:
        rep #$30
        lda chk_rt_idx & $ffff
        cmp rt_cnt & $ffff
        bcs ictr_no

        asl a
         asl a
         asl a
         asl a
        clc
        adc #(rt_names & $ffff)
        sta slot_ptr & $ffff

        ldx #0
ictr_cmp:
        cpx cur_tok_len & $ffff
        beq ictr_end_chk

        lda cur_tok_str & $ffff,x
        and #$00FF
        sta tmp_ch & $ffff

        txa
        clc
        adc slot_ptr & $ffff
        sta tmp_addr

        sep #$20
        lda (tmp_addr)
        rep #$30
        and #$00FF
        cmp tmp_ch & $ffff
        bne ictr_no

        inx
        bra ictr_cmp

ictr_end_chk:
        txa
        clc
        adc slot_ptr & $ffff
        sta tmp_addr

        sep #$20
        lda (tmp_addr)
        rep #$30
        and #$00FF
        bne ictr_no

        clc
        rts

ictr_no:
        sec
        rts

; Computes frame_bytes = (is_func ? 2 : 0) + 2 * local_cnt into frame_bytes.
calc_cur_frame_bytes:
        ldx cur_rt_idx & $ffff
        lda rt_local_cnt & $ffff,x
        asl a
        sta frame_bytes & $ffff
        lda rt_is_func & $ffff,x
        beq ccfb_done
        lda frame_bytes & $ffff
        clc
        adc #2
        sta frame_bytes & $ffff
ccfb_done:
        rts

emit_routine_prologue:
        lda #(asm_rt_lbl_pre & $ffff)
        ldx #asm_rt_lbl_pre_len
        jsr write_out
        bcs erp_err
        lda cur_rt_idx & $ffff
        jsr write_rt_name
        bcs erp_err
        lda #(asm_colon_crlf & $ffff)
        ldx #asm_colon_crlf_len
        jsr write_out
        bcs erp_err

        ; Save caller _fp and set new _fp = S
        lda #(asm_enter_fp & $ffff)
        ldx #asm_enter_fp_len
        jsr write_out
        bcs erp_err

        jsr calc_cur_frame_bytes
        lda frame_bytes & $ffff
        beq erp_done

        lda #(asm_alloc_frame_pre & $ffff)
        ldx #asm_alloc_frame_pre_len
        jsr write_out
        bcs erp_err
        lda frame_bytes & $ffff
        jsr write_u16_dec_crlf
        bcs erp_err
        lda #(asm_alloc_frame_post & $ffff)
        ldx #asm_alloc_frame_post_len
        jsr write_out
        bcs erp_err

erp_done:
        clc
        rts
erp_err:
        sec
        rts

emit_routine_epilogue:
        ldx cur_rt_idx & $ffff
        lda rt_is_func & $ffff,x
        beq ere_no_ret

        ; Load [_fp - 2] into _fn_ret_tmp
        lda #(asm_load_fp & $ffff)
        ldx #asm_load_fp_len
        jsr write_out
        bcs ere_err

        lda #(asm_sub_imm_pre & $ffff)
        ldx #asm_sub_imm_pre_len
        jsr write_out
        bcs ere_err
        lda #2
        jsr write_u16_dec_crlf
        bcs ere_err

        lda #(asm_store_tmp_addr & $ffff)
        ldx #asm_store_tmp_addr_len
        jsr write_out
        bcs ere_err

        lda #(asm_ind_load_ret_tmp & $ffff)
        ldx #asm_ind_load_ret_tmp_len
        jsr write_out
        bcs ere_err

ere_no_ret:
        lda #(asm_leave_fp_rts & $ffff)
        ldx #asm_leave_fp_rts_len
        jsr write_out
        bcs ere_err
        clc
        rts
ere_err:
        sec
        rts

emit_drop_args:
        lda call_arg_cnt & $ffff
        beq eda_done
        asl a
        sta arg_bytes & $ffff

        lda #(asm_drop_args_pre & $ffff)
        ldx #asm_drop_args_pre_len
        jsr write_out
        bcs eda_err
        lda arg_bytes & $ffff
        jsr write_u16_dec_crlf
        bcs eda_err
        lda #(asm_drop_args_post & $ffff)
        ldx #asm_drop_args_post_len
        jsr write_out
        bcs eda_err
eda_done:
        clc
        rts
eda_err:
        sec
        rts

emit_jsr_routine:
        sta call_rt_idx & $ffff
        lda #(asm_jsr_rt_pre & $ffff)
        ldx #asm_jsr_rt_pre_len
        jsr write_out
        bcs ejr_err
        lda call_rt_idx & $ffff
        jsr write_rt_name
        bcs ejr_err
        lda #(asm_crlf & $ffff)
        ldx #asm_crlf_len
        jsr write_out
        clc
        rts
ejr_err:
        sec
        rts

; Computes effective address of cur_var_idx into tmp_addr (for stack vars).
; Sets carry if variable is global (handled directly by v_<name>).
compute_stack_var_addr:
        ldx cur_var_idx & $ffff
        lda var_kind & $ffff,x
        cmp #VAR_PARAM
        beq csva_param
        cmp #VAR_LOCAL
        beq csva_local
        sec
        rts

csva_param:
        ; Offset from _fp = 4 + 2 * (P - 1 - slot_idx)
        ldy cur_rt_idx & $ffff
        lda rt_param_cnt & $ffff,y
        sec
        sbc #1
        sec
        sbc var_slot & $ffff,x
        asl a
        clc
        adc #4
        sta frame_off & $ffff

        lda #(asm_load_fp & $ffff)
        ldx #asm_load_fp_len
        jsr write_out
        bcs csva_err

        lda #(asm_add_imm_pre & $ffff)
        ldx #asm_add_imm_pre_len
        jsr write_out
        bcs csva_err
        lda frame_off & $ffff
        jsr write_u16_dec_crlf
        bcs csva_err

        lda #(asm_store_tmp_addr & $ffff)
        ldx #asm_store_tmp_addr_len
        jsr write_out
        bcs csva_err
        clc
        rts

csva_local:
        ; ret_bytes = (is_func ? 2 : 0)
        ; Offset below _fp = ret_bytes + 2 * (slot_idx + 1)
        ldy cur_rt_idx & $ffff
        lda rt_is_func & $ffff,y
        beq csva_loc_noret
        lda #2
        bra csva_loc_got_ret
csva_loc_noret:
        lda #0
csva_loc_got_ret:
        sta ret_bytes & $ffff

        lda var_slot & $ffff,x
        clc
        adc #1
        asl a
        clc
        adc ret_bytes & $ffff
        sta frame_off & $ffff

        lda #(asm_load_fp & $ffff)
        ldx #asm_load_fp_len
        jsr write_out
        bcs csva_err

        lda #(asm_sub_imm_pre & $ffff)
        ldx #asm_sub_imm_pre_len
        jsr write_out
        bcs csva_err
        lda frame_off & $ffff
        jsr write_u16_dec_crlf
        bcs csva_err

        lda #(asm_store_tmp_addr & $ffff)
        ldx #asm_store_tmp_addr_len
        jsr write_out
        bcs csva_err
        clc
        rts

csva_err:
        sec
        rts

emit_sta_cur_fn_ret:
        lda #(asm_load_fp & $ffff)
        ldx #asm_load_fp_len
        jsr write_out
        bcs escfr_err

        lda #(asm_sub_imm_pre & $ffff)
        ldx #asm_sub_imm_pre_len
        jsr write_out
        bcs escfr_err
        lda #2
        jsr write_u16_dec_crlf
        bcs escfr_err

        lda #(asm_store_tmp_addr & $ffff)
        ldx #asm_store_tmp_addr_len
        jsr write_out
        bcs escfr_err

        lda #(asm_ind_store_a & $ffff)
        ldx #asm_ind_store_a_len
        jsr write_out
        bcs escfr_err
        clc
        rts
escfr_err:
        sec
        rts

emit_lda_cur_fn_ret:
        lda #(asm_load_fp & $ffff)
        ldx #asm_load_fp_len
        jsr write_out
        bcs elcfr_err

        lda #(asm_sub_imm_pre & $ffff)
        ldx #asm_sub_imm_pre_len
        jsr write_out
        bcs elcfr_err
        lda #2
        jsr write_u16_dec_crlf
        bcs elcfr_err

        lda #(asm_store_tmp_addr & $ffff)
        ldx #asm_store_tmp_addr_len
        jsr write_out
        bcs elcfr_err

        lda #(asm_ind_load_a & $ffff)
        ldx #asm_ind_load_a_len
        jsr write_out
        bcs elcfr_err
        clc
        rts
elcfr_err:
        sec
        rts

write_rt_name:
        asl a
         asl a
         asl a
         asl a
        sta tmp_off & $ffff

        ldx #0
wrn_loop:
        phx
        txa
        clc
        adc tmp_off & $ffff
        tax
        sep #$20
        lda rt_names & $ffff,x
        rep #$30
        and #$00FF
        beq wrn_pop_done
        sta tmp_ch & $ffff
        lda #(tmp_ch & $ffff)
        ldx #1
        jsr write_out
        plx
        bcs wrn_err
        inx
        cpx #VAR_LEN
        bcc wrn_loop
        clc
        rts

wrn_pop_done:
        plx
        clc
        rts
wrn_err:
        sec
        rts

emit_lda_imm16:
        lda #(asm_lda_prefix & $ffff)
        ldx #asm_lda_prefix_len
        jsr write_out
        bcs el_err
        lda imm_val & $ffff
        jsr write_hex4_crlf
        rts
el_err:
        sec
        rts

emit_lda_var:
        jsr compute_stack_var_addr
        bcs evl_global
        lda #(asm_ind_load_a & $ffff)
        ldx #asm_ind_load_a_len
        jsr write_out
        rts

evl_global:
        lda #(asm_lda_var_pre & $ffff)
        ldx #asm_lda_var_pre_len
        jsr write_out
        bcs evl_err
        jsr write_cur_varname
        bcs evl_err
        lda #(asm_var_suf & $ffff)
        ldx #asm_var_suf_len
        jsr write_out
        rts
evl_err:
        sec
        rts

emit_sta_var:
        jsr compute_stack_var_addr
        bcs evs_global
        lda #(asm_ind_store_a & $ffff)
        ldx #asm_ind_store_a_len
        jsr write_out
        rts

evs_global:
        lda #(asm_sta_var_pre & $ffff)
        ldx #asm_sta_var_pre_len
        jsr write_out
        bcs evs_err
        jsr write_cur_varname
        bcs evs_err
        lda #(asm_var_suf & $ffff)
        ldx #asm_var_suf_len
        jsr write_out
        rts
evs_err:
        sec
        rts

emit_global_var_decls:
        stz var_idx & $ffff
egvd_loop:
        lda var_idx & $ffff
        cmp var_cnt & $ffff
        bcs egvd_done

        ldx var_idx & $ffff
        lda var_kind & $ffff,x
        bne egvd_next

        lda #(asm_v_prefix & $ffff)
        ldx #asm_v_prefix_len
        jsr write_out
        bcs egvd_err

        lda var_idx & $ffff
        sta cur_var_idx & $ffff
        jsr write_cur_varname
        bcs egvd_err

        lda #(asm_v_suffix & $ffff)
        ldx #asm_v_suffix_len
        jsr write_out
        bcs egvd_err

egvd_next:
        inc var_idx & $ffff
        bra egvd_loop
egvd_done:
        clc
        rts
egvd_err:
        sec
        rts

write_cur_varname:
        lda cur_var_idx & $ffff
        asl a
         asl a
         asl a
         asl a
        sta tmp_off & $ffff

        ldx #0
wcn_loop:
        phx
        txa
        clc
        adc tmp_off & $ffff
        tax
        sep #$20
        lda var_names & $ffff,x
        rep #$30
        and #$00FF
        beq wcn_pop_done
        sta tmp_ch & $ffff
        lda #(tmp_ch & $ffff)
        ldx #1
        jsr write_out
        plx
        bcs wcn_err
        inx
        cpx #VAR_LEN
        bcc wcn_loop
        clc
        rts

wcn_pop_done:
        plx
        clc
        rts
wcn_err:
        sec
        rts

write_hex4_crlf:
        sta hex_tmp & $ffff
        sep #$20
        lda #'$'
        sta hex_buf+0 & $ffff
        rep #$30

        lda hex_tmp & $ffff
        lsr a
         lsr a
         lsr a
         lsr a
        lsr a
         lsr a
         lsr a
         lsr a
        lsr a
         lsr a
         lsr a
         lsr a
        jsr nibble_to_hex
        sep #$20 
         sta hex_buf+1 & $ffff 
         rep #$30

        lda hex_tmp & $ffff
        lsr a
         lsr a
         lsr a
         lsr a
        lsr a
         lsr a
         lsr a
         lsr a
        jsr nibble_to_hex
        sep #$20 
         sta hex_buf+2 & $ffff 
         rep #$30

        lda hex_tmp & $ffff
        lsr a
         lsr a
         lsr a
         lsr a
        jsr nibble_to_hex
        sep #$20 
         sta hex_buf+3 & $ffff 
         rep #$30

        lda hex_tmp & $ffff
        jsr nibble_to_hex
        sep #$20
        sta hex_buf+4 & $ffff
        lda #13 
         sta hex_buf+5 & $ffff
        lda #10 
         sta hex_buf+6 & $ffff
        rep #$30

        lda #1
        ldx #(hex_buf & $ffff)
        ldy #7
        cop #IO_WRITE
        rts

nibble_to_hex:
        and #$000F
        cmp #10
        bcc nth_dig
        clc
        adc #('A' - 10)
        rts
nth_dig:
        clc
        adc #'0'
        rts

write_u16_dec_crlf:
        jsr format_u16_dec
        sep #$20
        lda #13 
         sta dec_buf & $ffff,x 
         inx
        lda #10 
         sta dec_buf & $ffff,x 
         inx
        rep #$30
        bra write_dec_buf

write_u16_dec_colon_crlf:
        jsr format_u16_dec
        sep #$20
        lda #':' 
         sta dec_buf & $ffff,x 
         inx
        lda #13  
         sta dec_buf & $ffff,x 
         inx
        lda #10  
         sta dec_buf & $ffff,x 
         inx
        rep #$30

write_dec_buf:
        txy
        lda #1
        ldx #(dec_buf & $ffff)
        cop #IO_WRITE
        rts

format_u16_dec:
        sta num_val & $ffff
        stz num_cnt & $ffff
        ldx #0

        ldy #$0000
fud_1k:
        lda num_val & $ffff 
         cmp #1000 
         bcc fud_1k_d
        sec 
         sbc #1000 
         sta num_val & $ffff 
         iny 
         bra fud_1k
fud_1k_d:
        tya 
         jsr fud_digit

        ldy #$0000
fud_100:
        lda num_val & $ffff 
         cmp #100 
         bcc fud_100_d
        sec 
         sbc #100 
         sta num_val & $ffff 
         iny 
         bra fud_100
fud_100_d:
        tya 
         jsr fud_digit

        ldy #$0000
fud_10:
        lda num_val & $ffff 
         cmp #10 
         bcc fud_10_d
        sec 
         sbc #10 
         sta num_val & $ffff 
         iny 
         bra fud_10
fud_10_d:
        tya 
         jsr fud_digit

        lda num_val & $ffff
        clc 
         adc #$0030
        sep #$20 
         sta dec_buf & $ffff,x 
         rep #$30
        inx
        rts

fud_digit:
        cmp #0 
         bne fud_show
        ldy num_cnt & $ffff 
         bne fud_show
        rts
fud_show:
        inc num_cnt & $ffff
        clc 
         adc #$0030
        sep #$20 
         sta dec_buf & $ffff,x 
         rep #$30
        inx
        rts

add_var:
        rep #$30
        lda var_cnt & $ffff
        cmp #MAX_VARS
        bcs av_full

        asl a
         asl a
         asl a
         asl a
        clc
        adc #(var_names & $ffff)
        sta slot_ptr & $ffff

        ldx #0
av_copy:
        cpx cur_tok_len & $ffff
        bcs av_zero

        lda cur_tok_str & $ffff,x
        and #$00FF
        sta tmp_ch & $ffff

        txa
        clc
        adc slot_ptr & $ffff
        sta tmp_addr

        sep #$20
        lda tmp_ch & $ffff
        sta (tmp_addr)
        rep #$30
        bra av_next

av_zero:
        txa
        clc
        adc slot_ptr & $ffff
        sta tmp_addr

        sep #$20
        lda #0
        sta (tmp_addr)
        rep #$30

av_next:
        inx
        cpx #VAR_LEN
        bcc av_copy

        ldx var_cnt & $ffff
        lda cur_var_kind & $ffff
        sta var_kind & $ffff,x
        lda cur_var_slot & $ffff
        sta var_slot & $ffff,x
        lda cur_rt_idx & $ffff
        sta var_rt_idx & $ffff,x

        inc var_cnt & $ffff
        clc
        rts

av_full:
        sec
        rts

; Searches locals/params of current routine first (if in_routine),
; then falls back to globals.
find_var:
        rep #$30
        lda in_routine & $ffff
        beq fv_search_globals

        stz var_idx & $ffff
fv_loc_loop:
        lda var_idx & $ffff
        cmp var_cnt & $ffff
        bcs fv_search_globals

        ldx var_idx & $ffff
        lda var_kind & $ffff,x
        beq fv_loc_next
        lda var_rt_idx & $ffff,x
        cmp cur_rt_idx & $ffff
        bne fv_loc_next

        jsr cmp_cur_tok_to_var_idx
        bcc fv_found

fv_loc_next:
        inc var_idx & $ffff
        bra fv_loc_loop

fv_search_globals:
        stz var_idx & $ffff
fv_glb_loop:
        lda var_idx & $ffff
        cmp var_cnt & $ffff
        bcs fv_miss

        ldx var_idx & $ffff
        lda var_kind & $ffff,x
        bne fv_glb_next

        jsr cmp_cur_tok_to_var_idx
        bcc fv_found

fv_glb_next:
        inc var_idx & $ffff
        bra fv_glb_loop

fv_found:
        lda var_idx & $ffff
        clc
        rts

fv_miss:
        sec
        rts

; Compares cur_tok_str[0..cur_tok_len-1] against var_names[var_idx].
; Clears carry on match, sets carry on mismatch.
cmp_cur_tok_to_var_idx:
        lda var_idx & $ffff
        asl a
         asl a
         asl a
         asl a
        clc
        adc #(var_names & $ffff)
        sta slot_ptr & $ffff

        ldx #0
cct_cmp:
        cpx cur_tok_len & $ffff
        beq cct_end_chk

        lda cur_tok_str & $ffff,x
        and #$00FF
        sta tmp_ch & $ffff

        txa
        clc
        adc slot_ptr & $ffff
        sta tmp_addr

        sep #$20
        lda (tmp_addr)
        rep #$30
        and #$00FF
        cmp tmp_ch & $ffff
        bne cct_no

        inx
        bra cct_cmp

cct_end_chk:
        txa
        clc
        adc slot_ptr & $ffff
        sta tmp_addr

        sep #$20
        lda (tmp_addr)
        rep #$30
        and #$00FF
        bne cct_no

        clc
        rts

cct_no:
        sec
        rts

read_all:
ra_loop:
        lda src_len & $ffff
        cmp #MAX_SRC
        bcs ra_ok
        lda #MAX_SRC
        sec
        sbc src_len & $ffff
        tay
        lda src_len & $ffff
        clc
        adc #(src_buf & $ffff)
        tax
        lda #0
        cop #IO_READ
        bcs ra_err
        cmp #0
        beq ra_ok
        clc
        adc src_len & $ffff
        sta src_len & $ffff
        bra ra_loop
ra_ok:
        clc
        rts
ra_err:
        sec
        rts

l_peek_ch:
        lda src_pos & $ffff
        cmp src_len & $ffff
        bcs lpc_eof
        ldx src_pos & $ffff
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        clc
        rts
lpc_eof:
        sec
        rts

l_is_ident_char:
        cmp #$005F
        beq liic_yes
        cmp #$0030 
         bcc liic_no 
         cmp #$003A 
         bcc liic_yes
        cmp #$0041 
         bcc liic_no 
         cmp #$005B 
         bcc liic_yes
        cmp #$0061 
         bcc liic_no 
         cmp #$007B 
         bcc liic_yes
liic_no:
        clc
        rts
liic_yes:
        sec
        rts

write_out:
        phx
        tax
        ply
        lda #1
        cop #IO_WRITE
        rts

write_err:
        phx
        tax
        ply
        lda #2
        cop #IO_WRITE
        rts

; ===================================================================
; CONSTANTS & TABLES
; ===================================================================

kw_program:   .byte "program", 0
kw_var:       .byte "var", 0
kw_integer:   .byte "integer", 0
kw_begin:     .byte "begin", 0
kw_end:       .byte "end", 0
kw_writeln:   .byte "writeln", 0
kw_readln:    .byte "readln", 0
kw_if:        .byte "if", 0
kw_then:      .byte "then", 0
kw_else:      .byte "else", 0
kw_while:     .byte "while", 0
kw_do:        .byte "do", 0
kw_procedure: .byte "procedure", 0
kw_function:  .byte "function", 0

kw_table:
        .word kw_program & $ffff,   TOK_KW_PROGRAM
        .word kw_var & $ffff,       TOK_KW_VAR
        .word kw_integer & $ffff,   TOK_KW_INTEGER
        .word kw_begin & $ffff,     TOK_KW_BEGIN
        .word kw_end & $ffff,       TOK_KW_END
        .word kw_writeln & $ffff,   TOK_KW_WRITELN
        .word kw_readln & $ffff,    TOK_KW_READLN
        .word kw_if & $ffff,        TOK_KW_IF
        .word kw_then & $ffff,      TOK_KW_THEN
        .word kw_else & $ffff,      TOK_KW_ELSE
        .word kw_while & $ffff,     TOK_KW_WHILE
        .word kw_do & $ffff,        TOK_KW_DO
        .word kw_procedure & $ffff, TOK_KW_PROC
        .word kw_function & $ffff,  TOK_KW_FUNC
        .word 0, 0

hdr_prolog:
        .byte "        .setcpu ", 34, "65816", 34, 13, 10
        .byte "        .p816", 13, 10
        .byte "        .smart  on", 13, 10, 13, 10
        .byte "PROC_EXIT = 4", 13, 10
        .byte "IO_READ   = 64", 13, 10
        .byte "IO_WRITE  = 66", 13, 10, 13, 10
        .byte "        .segment ", 34, "CODE", 34, 13, 10
        .byte "start:", 13, 10
        .byte "        clc", 13, 10
        .byte "        xce", 13, 10
        .byte "        rep #$30", 13, 10
        .byte "        tdc", 13, 10
        .byte "        sta _dpbase & $ffff", 13, 10
        .byte "        stz _fp & $ffff", 13, 10
        .byte "        jmp _main_start", 13, 10, 13, 10
hdr_prolog_len = * - hdr_prolog

asm_main_lbl:       .byte 13, 10, "_main_start:", 13, 10
asm_main_lbl_len = * - asm_main_lbl
asm_rt_lbl_pre:     .byte 13, 10, "_rt_"
asm_rt_lbl_pre_len = * - asm_rt_lbl_pre
asm_colon_crlf:     .byte ":", 13, 10
asm_colon_crlf_len = * - asm_colon_crlf
asm_crlf:           .byte 13, 10
asm_crlf_len = * - asm_crlf
asm_jsr_rt_pre:     .byte "        jsr _rt_"
asm_jsr_rt_pre_len = * - asm_jsr_rt_pre

asm_enter_fp:
        .byte "        lda _fp & $ffff", 13, 10
        .byte "        pha", 13, 10
        .byte "        tsc", 13, 10
        .byte "        sta _fp & $ffff", 13, 10
asm_enter_fp_len = * - asm_enter_fp

asm_alloc_frame_pre:
        .byte "        sec", 13, 10
        .byte "        sbc #"
asm_alloc_frame_pre_len = * - asm_alloc_frame_pre
asm_alloc_frame_post:
        .byte "        tcs", 13, 10
asm_alloc_frame_post_len = * - asm_alloc_frame_post

asm_leave_fp_rts:
        .byte "        lda _fp & $ffff", 13, 10
        .byte "        tcs", 13, 10
        .byte "        pla", 13, 10
        .byte "        sta _fp & $ffff", 13, 10
        .byte "        rts", 13, 10
asm_leave_fp_rts_len = * - asm_leave_fp_rts

asm_drop_args_pre:
        .byte "        tsc", 13, 10
        .byte "        clc", 13, 10
        .byte "        adc #"
asm_drop_args_pre_len = * - asm_drop_args_pre
asm_drop_args_post:
        .byte "        tcs", 13, 10
asm_drop_args_post_len = * - asm_drop_args_post

asm_load_fp:
        .byte "        lda _fp & $ffff", 13, 10
asm_load_fp_len = * - asm_load_fp

asm_add_imm_pre:
        .byte "        clc", 13, 10
        .byte "        adc #"
asm_add_imm_pre_len = * - asm_add_imm_pre

asm_sub_imm_pre:
        .byte "        sec", 13, 10
        .byte "        sbc #"
asm_sub_imm_pre_len = * - asm_sub_imm_pre

asm_store_tmp_addr:
        .byte "        sta _tmp_addr", 13, 10
asm_store_tmp_addr_len = * - asm_store_tmp_addr

asm_ind_load_a:
        .byte "        phd", 13, 10
        .byte "        lda #(_tmp_addr)", 13, 10
        .byte "        tcd", 13, 10
        .byte "        lda ($00)", 13, 10
        .byte "        pld", 13, 10
asm_ind_load_a_len = * - asm_ind_load_a

asm_ind_store_a:
        .byte "        pha", 13, 10
        .byte "        phd", 13, 10
        .byte "        lda #(_tmp_addr)", 13, 10
        .byte "        tcd", 13, 10
        .byte "        pla", 13, 10
        .byte "        sta ($00)", 13, 10
        .byte "        pld", 13, 10
asm_ind_store_a_len = * - asm_ind_store_a

asm_ind_load_ret_tmp:
        .byte "        phd", 13, 10
        .byte "        lda #(_tmp_addr)", 13, 10
        .byte "        tcd", 13, 10
        .byte "        lda ($00)", 13, 10
        .byte "        pld", 13, 10
        .byte "        sta _fn_ret_tmp & $ffff", 13, 10
asm_ind_load_ret_tmp_len = * - asm_ind_load_ret_tmp

asm_lda_fn_tmp:
        .byte "        lda _fn_ret_tmp & $ffff", 13, 10
asm_lda_fn_tmp_len = * - asm_lda_fn_tmp

asm_lda_prefix:     .byte "        lda #"
asm_lda_prefix_len = * - asm_lda_prefix
asm_lda_var_pre:    .byte "        lda v_"
asm_lda_var_pre_len = * - asm_lda_var_pre
asm_sta_var_pre:    .byte "        sta v_"
asm_sta_var_pre_len = * - asm_sta_var_pre
asm_var_suf:        .byte " & $ffff", 13, 10
asm_var_suf_len = * - asm_var_suf
asm_push_lhs:       .byte "        pha", 13, 10
asm_push_lhs_len = * - asm_push_lhs

asm_add_rhs:
        .byte "        sta _tmp_rhs & $ffff", 13, 10
        .byte "        pla", 13, 10
        .byte "        clc", 13, 10
        .byte "        adc _tmp_rhs & $ffff", 13, 10
asm_add_rhs_len = * - asm_add_rhs

asm_sub_rhs:
        .byte "        sta _tmp_rhs & $ffff", 13, 10
        .byte "        pla", 13, 10
        .byte "        sec", 13, 10
        .byte "        sbc _tmp_rhs & $ffff", 13, 10
asm_sub_rhs_len = * - asm_sub_rhs

asm_cmp_setup:
        .byte "        sta _tmp_rhs & $ffff", 13, 10
        .byte "        pla", 13, 10
        .byte "        cmp _tmp_rhs & $ffff", 13, 10
asm_cmp_setup_len = * - asm_cmp_setup

asm_beq_ok_pre:      .byte "        beq "
asm_beq_ok_pre_len = * - asm_beq_ok_pre
asm_bcc_ok_pre:      .byte "        bcc "
asm_bcc_ok_pre_len = * - asm_bcc_ok_pre
asm_bcc_skip_pre:    .byte "        bcc "
asm_bcc_skip_pre_len = * - asm_bcc_skip_pre
asm_beq_skip_pre:    .byte "        beq "
asm_beq_skip_pre_len = * - asm_beq_skip_pre
asm_bra_ok_pre:      .byte "        bra "
asm_bra_ok_pre_len = * - asm_bra_ok_pre

asm_if_ok_lbl_pre:   .byte "_if_ok_"
asm_if_ok_lbl_pre_len = * - asm_if_ok_lbl_pre
asm_if_skip_lbl_pre: .byte "_if_skip_"
asm_if_skip_lbl_pre_len = * - asm_if_skip_lbl_pre
asm_jmp_if_else_pre: .byte "        jmp _if_else_"
asm_jmp_if_else_pre_len = * - asm_jmp_if_else_pre
asm_jmp_if_end_pre:  .byte "        jmp _if_end_"
asm_jmp_if_end_pre_len = * - asm_jmp_if_end_pre
asm_if_else_lbl_pre: .byte "_if_else_"
asm_if_else_lbl_pre_len = * - asm_if_else_lbl_pre
asm_if_lbl_pre:      .byte "_if_end_"
asm_if_lbl_pre_len = * - asm_if_lbl_pre

asm_wh_top_pre:      .byte "_wh_top_"
asm_wh_top_pre_len = * - asm_wh_top_pre
asm_wh_ok_lbl_pre:   .byte "_wh_ok_"
asm_wh_ok_lbl_pre_len = * - asm_wh_ok_lbl_pre
asm_wh_skip_lbl_pre: .byte "_wh_skip_"
asm_wh_skip_lbl_pre_len = * - asm_wh_skip_lbl_pre
asm_jmp_wh_end_pre:  .byte "        jmp _wh_end_"
asm_jmp_wh_end_pre_len = * - asm_jmp_wh_end_pre
asm_wh_jmp_top_pre:  .byte "        jmp _wh_top_"
asm_wh_jmp_top_pre_len = * - asm_wh_jmp_top_pre
asm_wh_end_pre:      .byte "_wh_end_"
asm_wh_end_pre_len = * - asm_wh_end_pre

asm_readln_call:
        .byte "        jsr _read_u16_line", 13, 10
asm_readln_call_len = * - asm_readln_call

asm_print_call:
        .byte "        jsr _print_u16_crlf", 13, 10
asm_print_call_len = * - asm_print_call

asm_epilog:
        .byte "        lda #$0000", 13, 10
        .byte "        cop #PROC_EXIT", 13, 10
asm_epilog_len = * - asm_epilog

asm_readln_rt:
        .byte 13, 10, "_read_u16_line:", 13, 10
        .byte "        stz _in_val & $ffff", 13, 10
        .byte "        lda #0", 13, 10
        .byte "        ldx #(_in_buf & $ffff)", 13, 10
        .byte "        ldy #16", 13, 10
        .byte "        cop #IO_READ", 13, 10
        .byte "        tay", 13, 10
        .byte "        ldx #0", 13, 10
        .byte "_rl_skip_ws:", 13, 10
        .byte "        cpx #0", 13, 10
        .byte "        beq _rl_check_eof", 13, 10
        .byte "_rl_ws_loop:", 13, 10
        .byte "        cpy #0", 13, 10
        .byte "        beq _rl_done", 13, 10
        .byte "        sep #$20", 13, 10
        .byte "        lda _in_buf & $ffff,x", 13, 10
        .byte "        rep #$30", 13, 10
        .byte "        and #$00FF", 13, 10
        .byte "        cmp #$0030", 13, 10
        .byte "        bcs _rl_dig_loop", 13, 10
        .byte "        inx", 13, 10
        .byte "        dey", 13, 10
        .byte "        bra _rl_ws_loop", 13, 10
        .byte "_rl_dig_loop:", 13, 10
        .byte "        cpy #0", 13, 10
        .byte "        beq _rl_done", 13, 10
        .byte "        sep #$20", 13, 10
        .byte "        lda _in_buf & $ffff,x", 13, 10
        .byte "        rep #$30", 13, 10
        .byte "        and #$00FF", 13, 10
        .byte "        cmp #$0030", 13, 10
        .byte "        bcc _rl_done", 13, 10
        .byte "        cmp #$003A", 13, 10
        .byte "        bcs _rl_done", 13, 10
        .byte "        sec", 13, 10
        .byte "        sbc #$0030", 13, 10
        .byte "        pha", 13, 10
        .byte "        lda _in_val & $ffff", 13, 10
        .byte "        asl a", 13, 10
        .byte "        sta _tmp_rhs & $ffff", 13, 10
        .byte "        asl a", 13, 10
        .byte "        asl a", 13, 10
        .byte "        clc", 13, 10
        .byte "        adc _tmp_rhs & $ffff", 13, 10
        .byte "        sta _in_val & $ffff", 13, 10
        .byte "        pla", 13, 10
        .byte "        clc", 13, 10
        .byte "        adc _in_val & $ffff", 13, 10
        .byte "        sta _in_val & $ffff", 13, 10
        .byte "        inx", 13, 10
        .byte "        dey", 13, 10
        .byte "        bra _rl_dig_loop", 13, 10
        .byte "_rl_check_eof:", 13, 10
        .byte "_rl_done:", 13, 10
        .byte "        lda _in_val & $ffff", 13, 10
        .byte "        rts", 13, 10
asm_readln_rt_len = * - asm_readln_rt

asm_print_rt:
        .byte 13, 10, "_print_u16_crlf:", 13, 10
        .byte "        sta _rem_val & $ffff", 13, 10
        .byte "        stz _dig_cnt & $ffff", 13, 10
        .byte "        ldx #0", 13, 10
        .byte "        ldy #$0000", 13, 10
        .byte "_p_10k:", 13, 10
        .byte "        lda _rem_val & $ffff", 13, 10
        .byte "        cmp #10000", 13, 10
        .byte "        bcc _p_10k_done", 13, 10
        .byte "        sec", 13, 10
        .byte "        sbc #10000", 13, 10
        .byte "        sta _rem_val & $ffff", 13, 10
        .byte "        iny", 13, 10
        .byte "        bra _p_10k", 13, 10
        .byte "_p_10k_done:", 13, 10
        .byte "        tya", 13, 10
        .byte "        jsr _edd", 13, 10
        .byte "        ldy #$0000", 13, 10
        .byte "_p_1k:", 13, 10
        .byte "        lda _rem_val & $ffff", 13, 10
        .byte "        cmp #1000", 13, 10
        .byte "        bcc _p_1k_done", 13, 10
        .byte "        sec", 13, 10
        .byte "        sbc #1000", 13, 10
        .byte "        sta _rem_val & $ffff", 13, 10
        .byte "        iny", 13, 10
        .byte "        bra _p_1k", 13, 10
        .byte "_p_1k_done:", 13, 10
        .byte "        tya", 13, 10
        .byte "        jsr _edd", 13, 10
        .byte "        ldy #$0000", 13, 10
        .byte "_p_100:", 13, 10
        .byte "        lda _rem_val & $ffff", 13, 10
        .byte "        cmp #100", 13, 10
        .byte "        bcc _p_100_done", 13, 10
        .byte "        sec", 13, 10
        .byte "        sbc #100", 13, 10
        .byte "        sta _rem_val & $ffff", 13, 10
        .byte "        iny", 13, 10
        .byte "        bra _p_100", 13, 10
        .byte "_p_100_done:", 13, 10
        .byte "        tya", 13, 10
        .byte "        jsr _edd", 13, 10
        .byte "        ldy #$0000", 13, 10
        .byte "_p_10:", 13, 10
        .byte "        lda _rem_val & $ffff", 13, 10
        .byte "        cmp #10", 13, 10
        .byte "        bcc _p_10_done", 13, 10
        .byte "        sec", 13, 10
        .byte "        sbc #10", 13, 10
        .byte "        sta _rem_val & $ffff", 13, 10
        .byte "        iny", 13, 10
        .byte "        bra _p_10", 13, 10
        .byte "_p_10_done:", 13, 10
        .byte "        tya", 13, 10
        .byte "        jsr _edd", 13, 10
        .byte "        lda _rem_val & $ffff", 13, 10
        .byte "        clc", 13, 10
        .byte "        adc #$0030", 13, 10
        .byte "        sep #$20", 13, 10
        .byte "        sta _num_buf & $ffff,x", 13, 10
        .byte "        inx", 13, 10
        .byte "        lda #13", 13, 10
        .byte "        sta _num_buf & $ffff,x", 13, 10
        .byte "        inx", 13, 10
        .byte "        lda #10", 13, 10
        .byte "        sta _num_buf & $ffff,x", 13, 10
        .byte "        inx", 13, 10
        .byte "        rep #$30", 13, 10
        .byte "        txy", 13, 10
        .byte "        lda #1", 13, 10
        .byte "        ldx #(_num_buf & $ffff)", 13, 10
        .byte "        cop #IO_WRITE", 13, 10
        .byte "        rts", 13, 10, 13, 10
        .byte "_edd:", 13, 10
        .byte "        cmp #$0000", 13, 10
        .byte "        bne _edd_show", 13, 10
        .byte "        ldy _dig_cnt & $ffff", 13, 10
        .byte "        bne _edd_show", 13, 10
        .byte "        rts", 13, 10
        .byte "_edd_show:", 13, 10
        .byte "        inc _dig_cnt & $ffff", 13, 10
        .byte "        clc", 13, 10
        .byte "        adc #$0030", 13, 10
        .byte "        sep #$20", 13, 10
        .byte "        sta _num_buf & $ffff,x", 13, 10
        .byte "        rep #$30", 13, 10
        .byte "        inx", 13, 10
        .byte "        rts", 13, 10
asm_print_rt_len = * - asm_print_rt

asm_data_hdr:
        .byte 13, 10, "        .segment ", 34, "DATA", 34, 13, 10
        .byte "_dpbase:     .word 0", 13, 10
        .byte "_fp:         .word 0", 13, 10
        .byte "_tmp_addr:   .word 0", 13, 10
        .byte "_tmp_rhs:    .word 0", 13, 10
        .byte "_fn_ret_tmp: .word 0", 13, 10
asm_data_hdr_len = * - asm_data_hdr

asm_v_prefix:       .byte "v_"
asm_v_prefix_len = * - asm_v_prefix
asm_v_suffix:       .byte ":    .word 0", 13, 10
asm_v_suffix_len = * - asm_v_suffix

asm_data_wr:
        .byte "_rem_val: .word 0", 13, 10
        .byte "_dig_cnt: .word 0", 13, 10
        .byte "_num_buf: .res 8", 13, 10
asm_data_wr_len = * - asm_data_wr

asm_data_rl:
        .byte "_in_val:  .word 0", 13, 10
        .byte "_in_buf:  .res 16", 13, 10
asm_data_rl_len = * - asm_data_rl

err_io:             .byte "pas618: i/o error", 13, 10
err_io_len = * - err_io
err_syn:            .byte "pas618: syntax or lexer error", 13, 10
err_syn_len = * - err_syn

        .segment "DATA"
dpbase:           .word 0
_fp_init:         .word 0
src_len:          .word 0
src_pos:          .word 0
var_cnt:          .word 0
var_idx:          .word 0
cur_var_idx:      .word 0
cur_var_kind:     .word 0
cur_var_slot:     .word 0
rt_cnt:           .word 0
rt_idx:           .word 0
cur_rt_idx:       .word 0
chk_rt_idx:       .word 0
call_rt_idx:      .word 0
call_arg_cnt:     .word 0
arg_bytes:        .word 0
frame_bytes:      .word 0
frame_off:        .word 0
ret_bytes:        .word 0
cur_rt_is_func:   .word 0
cur_rt_param_cnt: .word 0
cur_rt_local_cnt: .word 0
in_routine:       .word 0
has_writeln:      .word 0
has_readln:       .word 0
need_sep:         .word 0
lbl_seq:          .word 0
cur_lbl_id:       .word 0
tmp_lbl_id:       .word 0
relop_tok:        .word 0
imm_val:          .word 0
num_val:          .word 0
num_cnt:          .word 0
hex_tmp:          .word 0
tmp_off:          .word 0
tmp_ch:           .word 0
slot_ptr:         .word 0

cur_tok_type:     .word 0
cur_tok_val:      .word 0
cur_tok_len:      .word 0
kw_idx:           .word 0
kw_type:          .word 0

var_kind:         .res MAX_VARS * 2
var_slot:         .res MAX_VARS * 2
var_rt_idx:       .res MAX_VARS * 2
rt_is_func:       .res MAX_RTS * 2
rt_param_cnt:     .res MAX_RTS * 2
rt_local_cnt:     .res MAX_RTS * 2
cur_tok_str:      .res TOK_BUF_SZ
rt_names:         .res MAX_RTS * VAR_LEN
var_names:        .res MAX_VARS * VAR_LEN
src_buf:          .res MAX_SRC
hex_buf:          .res 8
dec_buf:          .res 16