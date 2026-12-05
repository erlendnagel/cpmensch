; pas618.asm — Modular Native 65816 Pascal Compiler
; Features: program, var : integer / array[...] of integer,
;           recursive procedure/function (stack-relative params, locals,
;           and per-frame return slots), begin/end., compound begin...end,
;           :=, +, -, *, div, mod, unary -/+, ( expr ),
;           =, <>, <, <=, >, >=,
;           if <cond> then <stmt> [else <stmt>],
;           while <cond> do <stmt>, for <var> := <start> to <end> do <stmt>,
;           readln(<var>), writeln(<expr>).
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
tmp_addr   = $40        ; DP cell: 16-bit pointer for (tmp_addr) indirection
kw_ptr     = $42        ; DP cell: 16-bit pointer for (kw_ptr),y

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
TOK_NE          = 29
TOK_LE          = 30
TOK_GE          = 31
TOK_KW_FOR      = 32
TOK_KW_TO       = 33
TOK_STAR        = 34
TOK_KW_DIV      = 35
TOK_KW_MOD      = 36
TOK_LBRACK      = 37
TOK_RBRACK      = 38
TOK_DOTDOT      = 39
TOK_KW_ARRAY    = 40
TOK_KW_OF       = 41

; Variable storage classes:
;   0 = global scalar (.word v_<name> in DATA)
;   1 = parameter     (stack slot at _fp + 4 + 2*(P - 1 - slot_idx))
;   2 = local scalar  (stack slot at _fp - ret_bytes - 2*(slot_idx + 1))
;   3 = global array  (2*arr_len bytes at arr_<name> in DATA)
;   4 = local array   (2*arr_len bytes starting at _fp - ret_bytes - 2*(slot_idx + arr_len))
VAR_GLOBAL      = 0
VAR_PARAM       = 1
VAR_LOCAL       = 2
VAR_ARR_GLOBAL  = 3
VAR_ARR_LOCAL   = 4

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
        stz has_mul & $ffff
        stz has_div & $ffff
        stz has_mod & $ffff
        stz need_sep & $ffff
        stz lbl_seq & $ffff
        stz _fp_init & $ffff

        jsr read_all
        bcc brf_080
        jmp fail_io
brf_080:

        lda #(hdr_prolog & $ffff)
        ldx #hdr_prolog_len
        jsr write_out
        bcc brf_087
        jmp fail_io
brf_087:

        jsr lexer_next_token
        jsr parse_program
        bcc brf_093
        jmp fail_syn
brf_093:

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
        beq brf_127
        jmp pp_err
brf_127:
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_IDENT
        beq brf_134
        jmp pp_err
brf_134:
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_SEMI
        beq brf_141
        jmp pp_err
brf_141:
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_KW_VAR
        bne pp_routines
        stz in_routine & $ffff
        stz cur_var_kind & $ffff
        jsr parse_var_decl_block
        bcc brf_152
        jmp pp_err
brf_152:

pp_routines:
        lda cur_tok_type & $ffff
        cmp #TOK_KW_PROC
        beq pp_do_routine
        cmp #TOK_KW_FUNC
        beq pp_do_routine
        bra pp_body

pp_do_routine:
        jsr parse_routine_decl
        bcc brf_165
        jmp pp_err
brf_165:
        bra pp_routines

pp_body:
        lda #(asm_main_lbl & $ffff)
        ldx #asm_main_lbl_len
        jsr write_out
        bcc brf_174
        jmp pp_err
brf_174:

        stz in_routine & $ffff
        stz cur_rt_idx & $ffff
        jsr parse_compound_block
        bcc brf_181
        jmp pp_err
brf_181:

        lda cur_tok_type & $ffff
        cmp #TOK_DOT
        beq brf_187
        jmp pp_err
brf_187:

        lda #(asm_epilog & $ffff)
        ldx #asm_epilog_len
        jsr write_out
        bcc brf_194
        jmp pp_err
brf_194:

        lda has_writeln & $ffff
        beq pp_check_readln_rt
        lda #(asm_print_rt & $ffff)
        ldx #asm_print_rt_len
        jsr write_out
        bcc brf_203
        jmp pp_err
brf_203:

pp_check_readln_rt:
        lda has_readln & $ffff
        beq pp_check_mul_rt
        lda #(asm_readln_rt & $ffff)
        ldx #asm_readln_rt_len
        jsr write_out
        bcc brf_213
        jmp pp_err
brf_213:

pp_check_mul_rt:
        lda has_mul & $ffff
        beq pp_check_div_rt
        lda #(asm_mul_rt & $ffff)
        ldx #asm_mul_rt_len
        jsr write_out
        bcc brf_223
        jmp pp_err
brf_223:

pp_check_div_rt:
        lda has_div & $ffff
        beq pp_check_mod_rt
        lda #(asm_div_rt & $ffff)
        ldx #asm_div_rt_len
        jsr write_out
        bcc brf_233
        jmp pp_err
brf_233:

pp_check_mod_rt:
        lda has_mod & $ffff
        beq pp_emit_data
        lda #(asm_mod_rt & $ffff)
        ldx #asm_mod_rt_len
        jsr write_out
        bcc brf_243
        jmp pp_err
brf_243:

pp_emit_data:
        lda #(asm_data_hdr & $ffff)
        ldx #asm_data_hdr_len
        jsr write_out
        bcc brf_251
        jmp pp_err
brf_251:

        jsr emit_global_var_decls
        bcc brf_256
        jmp pp_err
brf_256:

        jsr emit_for_limit_decls
        bcc brf_261
        jmp pp_err
brf_261:

        lda has_writeln & $ffff
        beq pp_data_rl_chk
        lda #(asm_data_wr & $ffff)
        ldx #asm_data_wr_len
        jsr write_out
        bcc brf_270
        jmp pp_err
brf_270:

pp_data_rl_chk:
        lda has_readln & $ffff
        beq pp_data_math_chk
        lda #(asm_data_rl & $ffff)
        ldx #asm_data_rl_len
        jsr write_out
        bcc brf_280
        jmp pp_err
brf_280:

pp_data_math_chk:
        lda has_mul & $ffff
        bne pp_emit_math_data
        lda has_div & $ffff
        bne pp_emit_math_data
        lda has_mod & $ffff
        beq pp_done
pp_emit_math_data:
        lda #(asm_data_math & $ffff)
        ldx #asm_data_math_len
        jsr write_out
        bcc brf_295
        jmp pp_err
brf_295:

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
;   [ 'var' <locals> : <type>; ]* <compound_block> ';'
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
        beq brf_323
        jmp prd_err
brf_323:

        jsr add_routine
        bcc brf_328
        jmp prd_err
brf_328:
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
        beq brf_349
        jmp prd_err
brf_349:

        lda #VAR_PARAM
        sta cur_var_kind & $ffff
        lda cur_rt_param_cnt & $ffff
        sta cur_var_slot & $ffff
        stz cur_var_arr_len & $ffff
        stz cur_var_arr_low & $ffff
        jsr add_var
        bcc brf_360
        jmp prd_err
brf_360:
        inc cur_rt_param_cnt & $ffff
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_COMMA
        bne prd_param_colon
        jsr lexer_next_token
        bra prd_param_loop

prd_param_colon:
        cmp #TOK_COLON
        beq brf_374
        jmp prd_err
brf_374:
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_KW_INTEGER
        beq brf_381
        jmp prd_err
brf_381:
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_RPAREN
        beq brf_388
        jmp prd_err
brf_388:
        jsr lexer_next_token

prd_after_params:
        ldx cur_rt_idx & $ffff
        lda cur_rt_param_cnt & $ffff
        sta rt_param_cnt & $ffff,x

        lda cur_rt_is_func & $ffff
        beq prd_expect_semi

        lda cur_tok_type & $ffff
        cmp #TOK_COLON
        beq brf_404
        jmp prd_err
brf_404:
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_KW_INTEGER
        beq brf_411
        jmp prd_err
brf_411:
        jsr lexer_next_token

prd_expect_semi:
        lda cur_tok_type & $ffff
        cmp #TOK_SEMI
        beq brf_419
        jmp prd_err
brf_419:
        jsr lexer_next_token

prd_locals_loop:
        lda cur_tok_type & $ffff
        cmp #TOK_KW_VAR
        bne prd_emit_hdr
        lda #VAR_LOCAL
        sta cur_var_kind & $ffff
        jsr parse_var_decl_block
        bcc brf_431
        jmp prd_err
brf_431:
        bra prd_locals_loop

prd_emit_hdr:
        ldx cur_rt_idx & $ffff
        lda cur_rt_local_cnt & $ffff
        sta rt_local_cnt & $ffff,x

        jsr emit_routine_prologue
        bcc brf_442
        jmp prd_err
brf_442:

        jsr parse_compound_block
        bcc brf_447
        jmp prd_err
brf_447:

        jsr emit_routine_epilogue
        bcc brf_452
        jmp prd_err
brf_452:

        lda cur_tok_type & $ffff
        cmp #TOK_SEMI
        beq brf_458
        jmp prd_err
brf_458:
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
        beq brf_480
        jmp pcb_err
brf_480:
        jsr lexer_next_token

        lda need_sep & $ffff
        pha
        stz need_sep & $ffff

pcb_loop:
        lda cur_tok_type & $ffff
        cmp #TOK_KW_END
        beq pcb_done
        cmp #TOK_EOF
        bne brf_493
        jmp pcb_err_pop
brf_493:

        cmp #TOK_SEMI
        bne pcb_expect_stmt
        jsr lexer_next_token
        stz need_sep & $ffff
        bra pcb_loop

pcb_expect_stmt:
        lda need_sep & $ffff
        beq brf_505
        jmp pcb_err_pop
brf_505:

        jsr parse_statement
        bcc brf_510
        jmp pcb_err_pop
brf_510:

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
        cmp #TOK_KW_FOR
        beq ps_for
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
ps_for:
        jmp parse_for_stmt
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
; parse_var_decl_block:
;   <id>, ... : integer ;
; | <id>, ... : array [ <const_expr> [ '..' <const_expr> ] ] of integer ;
; -------------------------------------------------------------------
parse_var_decl_block:
        jsr lexer_next_token

pv_group:
        stz pv_group_start & $ffff
        lda var_cnt & $ffff
        sta pv_group_start & $ffff

pv_name:
        lda cur_tok_type & $ffff
        cmp #TOK_IDENT
        beq brf_581
        jmp pv_err
brf_581:

        stz cur_var_kind & $ffff
        stz cur_var_slot & $ffff
        stz cur_var_arr_len & $ffff
        stz cur_var_arr_low & $ffff
        jsr add_var
        bcc brf_590
        jmp pv_err
brf_590:

        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_COMMA
        bne pv_colon
        jsr lexer_next_token
        bra pv_name

pv_colon:
        cmp #TOK_COLON
        beq brf_604
        jmp pv_err
brf_604:
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_KW_INTEGER
        beq pv_scalar_type
        cmp #TOK_KW_ARRAY
        beq pv_array_type
        jmp pv_err

pv_scalar_type:
        jsr lexer_next_token
        jsr finalize_var_group_scalar
        bcc brf_619
        jmp pv_err
brf_619:
        bra pv_semi

pv_array_type:
        jsr lexer_next_token
        lda cur_tok_type & $ffff
        cmp #TOK_LBRACK
        beq brf_627
        jmp pv_err
brf_627:
        jsr lexer_next_token
        jsr parse_const_int
        bcc brf_632
        jmp pv_err
brf_632:
        sta pv_bound1 & $ffff

        lda cur_tok_type & $ffff
        cmp #TOK_DOTDOT
        beq pv_range_bounds

        ; Single count bound: array[N] of integer -> low=0, len=N
        stz pv_arr_low & $ffff
        lda pv_bound1 & $ffff
        sta pv_arr_len & $ffff
        bra pv_after_bounds

pv_range_bounds:
        jsr lexer_next_token
        jsr parse_const_int
        bcc brf_650
        jmp pv_err
brf_650:
        sta pv_bound2 & $ffff
        lda pv_bound1 & $ffff
        sta pv_arr_low & $ffff
        lda pv_bound2 & $ffff
        sec
        sbc pv_bound1 & $ffff
        bcc brf_660
        inc a
        sta pv_arr_len & $ffff
        bra pv_after_bounds
brf_660:
        jmp pv_err

pv_after_bounds:
        lda pv_arr_len & $ffff
        bne brf_667
        jmp pv_err
brf_667:
        lda cur_tok_type & $ffff
        cmp #TOK_RBRACK
        beq brf_672
        jmp pv_err
brf_672:
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_KW_OF
        beq brf_679
        jmp pv_err
brf_679:
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_KW_INTEGER
        beq brf_686
        jmp pv_err
brf_686:
        jsr lexer_next_token

        jsr finalize_var_group_array
        bcc brf_692
        jmp pv_err
brf_692:

pv_semi:
        lda cur_tok_type & $ffff
        cmp #TOK_SEMI
        beq brf_698
        jmp pv_err
brf_698:
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_IDENT
        beq pv_group
        clc
        rts

pv_err:
        sec
        rts

parse_const_int:
        lda #0
        sta pci_neg & $ffff
        lda cur_tok_type & $ffff
        cmp #TOK_MINUS
        bne pci_check_plus
        lda #1
        sta pci_neg & $ffff
        jsr lexer_next_token
        bra pci_need_int
pci_check_plus:
        cmp #TOK_PLUS
        bne pci_need_int
        jsr lexer_next_token
pci_need_int:
        lda cur_tok_type & $ffff
        cmp #TOK_INT
        beq brf_729
        sec
        rts
brf_729:
        lda cur_tok_val & $ffff
        ldx pci_neg & $ffff
        beq pci_pos
        eor #$FFFF
        inc a
pci_pos:
        sta pci_val & $ffff
        jsr lexer_next_token
        lda pci_val & $ffff
        clc
        rts

finalize_var_group_scalar:
        lda pv_group_start & $ffff
        sta pv_i & $ffff
fvgs_loop:
        lda pv_i & $ffff
        cmp var_cnt & $ffff
        bcs fvgs_done

        ldx pv_i & $ffff
        stz var_arr_len & $ffff,x
        stz var_arr_low & $ffff,x

        lda in_routine & $ffff
        beq fvgs_global
        lda #VAR_LOCAL
        sta var_kind & $ffff,x
        lda cur_rt_local_cnt & $ffff
        sta var_slot & $ffff,x
        lda cur_rt_idx & $ffff
        sta var_rt_idx & $ffff,x
        inc cur_rt_local_cnt & $ffff
        bra fvgs_next
fvgs_global:
        lda #VAR_GLOBAL
        sta var_kind & $ffff,x
        stz var_slot & $ffff,x
        stz var_rt_idx & $ffff,x
fvgs_next:
        inc pv_i & $ffff
        bra fvgs_loop
fvgs_done:
        clc
        rts

finalize_var_group_array:
        lda pv_group_start & $ffff
        sta pv_i & $ffff
fvga_loop:
        lda pv_i & $ffff
        cmp var_cnt & $ffff
        bcs fvga_done

        ldx pv_i & $ffff
        lda pv_arr_len & $ffff
        sta var_arr_len & $ffff,x
        lda pv_arr_low & $ffff
        sta var_arr_low & $ffff,x

        lda in_routine & $ffff
        beq fvga_global
        lda #VAR_ARR_LOCAL
        sta var_kind & $ffff,x
        lda cur_rt_local_cnt & $ffff
        sta var_slot & $ffff,x
        lda cur_rt_idx & $ffff
        sta var_rt_idx & $ffff,x
        lda cur_rt_local_cnt & $ffff
        clc
        adc pv_arr_len & $ffff
        sta cur_rt_local_cnt & $ffff
        bra fvga_next
fvga_global:
        lda #VAR_ARR_GLOBAL
        sta var_kind & $ffff,x
        stz var_slot & $ffff,x
        stz var_rt_idx & $ffff,x
fvga_next:
        inc pv_i & $ffff
        bra fvga_loop
fvga_done:
        clc
        rts

is_relop_tok:
        cmp #TOK_EQ
        beq irt_yes
        cmp #TOK_NE
        beq irt_yes
        cmp #TOK_LT
        beq irt_yes
        cmp #TOK_LE
        beq irt_yes
        cmp #TOK_GT
        beq irt_yes
        cmp #TOK_GE
        beq irt_yes
        sec
        rts
irt_yes:
        clc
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
        bcc brf_850
        jmp pif_err_pop
brf_850:
        lda #(asm_push_lhs & $ffff)
        ldx #asm_push_lhs_len
        jsr write_out
        bcc brf_856
        jmp pif_err_pop
brf_856:

        lda cur_tok_type & $ffff
        jsr is_relop_tok
        bcc brf_862
        jmp pif_err_pop
brf_862:
        lda cur_tok_type & $ffff
        sta relop_tok & $ffff

        jsr lexer_next_token

        jsr parse_expr
        bcc brf_871
        jmp pif_err_pop
brf_871:

        lda #(asm_cmp_setup & $ffff)
        ldx #asm_cmp_setup_len
        jsr write_out
        bcc brf_878
        jmp pif_err_pop
brf_878:

        pla
        sta cur_lbl_id & $ffff
        pha
        jsr emit_if_cond_and_jmp_false
        bcc brf_885
        jmp pif_err_pop
brf_885:

        lda cur_tok_type & $ffff
        cmp #TOK_KW_THEN
        beq brf_891
        jmp pif_err_pop
brf_891:
        jsr lexer_next_token

        jsr parse_statement
        bcc brf_897
        jmp pif_err_pop
brf_897:

        pla
        sta cur_lbl_id & $ffff
        pha
        jsr emit_jmp_if_end
        bcc brf_904
        jmp pif_err_pop
brf_904:

        pla
        sta cur_lbl_id & $ffff
        pha
        jsr emit_if_else_label
        bcc brf_911
        jmp pif_err_pop
brf_911:

        lda cur_tok_type & $ffff
        cmp #TOK_KW_ELSE
        bne pif_no_else
        jsr lexer_next_token
        jsr parse_statement
        bcc brf_919
        jmp pif_err_pop
brf_919:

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
; parse_while_stmt: while <expr> <relop> <expr> do <stmt>
; -------------------------------------------------------------------
parse_while_stmt:
        jsr lexer_next_token

        inc lbl_seq & $ffff
        lda lbl_seq & $ffff
        pha

        sta cur_lbl_id & $ffff
        jsr emit_while_top_label
        bcc brf_944
        jmp pwh_err_pop
brf_944:

        jsr parse_expr
        bcc brf_949
        jmp pwh_err_pop
brf_949:
        lda #(asm_push_lhs & $ffff)
        ldx #asm_push_lhs_len
        jsr write_out
        bcc brf_955
        jmp pwh_err_pop
brf_955:

        lda cur_tok_type & $ffff
        jsr is_relop_tok
        bcc brf_961
        jmp pwh_err_pop
brf_961:
        lda cur_tok_type & $ffff
        sta relop_tok & $ffff

        jsr lexer_next_token

        jsr parse_expr
        bcc brf_970
        jmp pwh_err_pop
brf_970:

        lda #(asm_cmp_setup & $ffff)
        ldx #asm_cmp_setup_len
        jsr write_out
        bcc brf_977
        jmp pwh_err_pop
brf_977:

        pla
        sta cur_lbl_id & $ffff
        pha
        jsr emit_while_cond_and_jmp
        bcc brf_984
        jmp pwh_err_pop
brf_984:

        lda cur_tok_type & $ffff
        cmp #TOK_KW_DO
        beq brf_990
        jmp pwh_err_pop
brf_990:
        jsr lexer_next_token

        jsr parse_statement
        bcc brf_996
        jmp pwh_err_pop
brf_996:

        pla
        sta cur_lbl_id & $ffff
        jsr emit_while_loop_back
        bcc brf_1002
        jmp pwh_err
brf_1002:
        lda cur_lbl_id & $ffff
        jsr emit_while_end_label
        rts

pwh_err_pop:
        pla
pwh_err:
        sec
        rts

; -------------------------------------------------------------------
; parse_for_stmt:
;   for <ident> ':=' <start_expr> 'to' <end_expr> 'do' <stmt>
; -------------------------------------------------------------------
parse_for_stmt:
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_IDENT
        beq brf_1025
        jmp pfor_err
brf_1025:

        jsr find_var
        bcc brf_1030
        jmp pfor_err
brf_1030:
        sta cur_var_idx & $ffff
        pha

        inc lbl_seq & $ffff
        lda lbl_seq & $ffff
        pha

        jsr lexer_next_token
        lda cur_tok_type & $ffff
        cmp #TOK_ASSIGN
        beq brf_1042
        jmp pfor_err_pop2
brf_1042:
        jsr lexer_next_token

        jsr parse_expr
        bcc brf_1048
        jmp pfor_err_pop2
brf_1048:

        pla
        sta cur_lbl_id & $ffff
        pla
        sta cur_var_idx & $ffff
        pha
        lda cur_lbl_id & $ffff
        pha

        jsr emit_sta_var
        bcc brf_1060
        jmp pfor_err_pop2
brf_1060:

        lda cur_tok_type & $ffff
        cmp #TOK_KW_TO
        beq brf_1066
        jmp pfor_err_pop2
brf_1066:
        jsr lexer_next_token

        jsr parse_expr
        bcc brf_1072
        jmp pfor_err_pop2
brf_1072:

        pla
        sta cur_lbl_id & $ffff
        pha
        jsr emit_sta_for_lim
        bcc brf_1079
        jmp pfor_err_pop2
brf_1079:

        pla
        sta cur_lbl_id & $ffff
        pha
        jsr emit_for_top_label
        bcc brf_1086
        jmp pfor_err_pop2
brf_1086:

        pla
        sta cur_lbl_id & $ffff
        pla
        sta cur_var_idx & $ffff
        pha
        lda cur_lbl_id & $ffff
        pha

        jsr emit_lda_var
        bcc brf_1098
        jmp pfor_err_pop2
brf_1098:
        lda #(asm_push_lhs & $ffff)
        ldx #asm_push_lhs_len
        jsr write_out
        bcc brf_1104
        jmp pfor_err_pop2
brf_1104:

        pla
        sta cur_lbl_id & $ffff
        pha
        jsr emit_lda_for_lim
        bcc brf_1111
        jmp pfor_err_pop2
brf_1111:

        lda #(asm_cmp_setup & $ffff)
        ldx #asm_cmp_setup_len
        jsr write_out
        bcc brf_1118
        jmp pfor_err_pop2
brf_1118:

        pla
        sta cur_lbl_id & $ffff
        pha
        jsr emit_for_cond_and_jmp
        bcc brf_1125
        jmp pfor_err_pop2
brf_1125:

        lda cur_tok_type & $ffff
        cmp #TOK_KW_DO
        beq brf_1131
        jmp pfor_err_pop2
brf_1131:
        jsr lexer_next_token

        jsr parse_statement
        bcc brf_1137
        jmp pfor_err_pop2
brf_1137:

        pla
        sta cur_lbl_id & $ffff
        pla
        sta cur_var_idx & $ffff
        pha
        lda cur_lbl_id & $ffff
        pha

        jsr emit_inc_var
        bcc brf_1149
        jmp pfor_err_pop2
brf_1149:

        pla
        sta cur_lbl_id & $ffff
        pha
        jsr emit_for_loop_back
        bcc brf_1156
        jmp pfor_err_pop2
brf_1156:

        pla
        sta cur_lbl_id & $ffff
        pla
        lda cur_lbl_id & $ffff
        jsr emit_for_end_label
        rts

pfor_err_pop2:
        pla
        pla
pfor_err:
        sec
        rts

emit_if_cond_and_jmp_false:
        lda relop_tok & $ffff
        cmp #TOK_EQ
        beq eicf_eq
        cmp #TOK_NE
        beq eicf_ne
        cmp #TOK_LT
        beq eicf_lt
        cmp #TOK_LE
        beq eicf_le
        cmp #TOK_GT
        beq eicf_gt
        cmp #TOK_GE
        beq eicf_ge
        sec
        rts

eicf_eq:
        lda #(asm_beq_ok_pre & $ffff)
        ldx #asm_beq_ok_pre_len
        jsr write_out
        bcc brf_1191
        jmp eicf_err
brf_1191:
        lda #(asm_if_ok_lbl_pre & $ffff)
        ldx #asm_if_ok_lbl_pre_len
        jsr write_out
        bcc brf_1197
        jmp eicf_err
brf_1197:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1202
        jmp eicf_err
brf_1202:
        jsr emit_jmp_if_else
        bcc brf_1206
        jmp eicf_err
brf_1206:
        lda #(asm_if_ok_lbl_pre & $ffff)
        ldx #asm_if_ok_lbl_pre_len
        jsr write_out
        bcc brf_1212
        jmp eicf_err
brf_1212:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts

eicf_ne:
        lda #(asm_bne_ok_pre & $ffff)
        ldx #asm_bne_ok_pre_len
        jsr write_out
        bcc brf_1223
        jmp eicf_err
brf_1223:
        lda #(asm_if_ok_lbl_pre & $ffff)
        ldx #asm_if_ok_lbl_pre_len
        jsr write_out
        bcc brf_1229
        jmp eicf_err
brf_1229:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1234
        jmp eicf_err
brf_1234:
        jsr emit_jmp_if_else
        bcc brf_1238
        jmp eicf_err
brf_1238:
        lda #(asm_if_ok_lbl_pre & $ffff)
        ldx #asm_if_ok_lbl_pre_len
        jsr write_out
        bcc brf_1244
        jmp eicf_err
brf_1244:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts

eicf_lt:
        lda #(asm_bcc_ok_pre & $ffff)
        ldx #asm_bcc_ok_pre_len
        jsr write_out
        bcc brf_1255
        jmp eicf_err
brf_1255:
        lda #(asm_if_ok_lbl_pre & $ffff)
        ldx #asm_if_ok_lbl_pre_len
        jsr write_out
        bcc brf_1261
        jmp eicf_err
brf_1261:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1266
        jmp eicf_err
brf_1266:
        jsr emit_jmp_if_else
        bcc brf_1270
        jmp eicf_err
brf_1270:
        lda #(asm_if_ok_lbl_pre & $ffff)
        ldx #asm_if_ok_lbl_pre_len
        jsr write_out
        bcc brf_1276
        jmp eicf_err
brf_1276:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts

eicf_le:
        lda #(asm_bcc_ok_pre & $ffff)
        ldx #asm_bcc_ok_pre_len
        jsr write_out
        bcc brf_1287
        jmp eicf_err
brf_1287:
        lda #(asm_if_ok_lbl_pre & $ffff)
        ldx #asm_if_ok_lbl_pre_len
        jsr write_out
        bcc brf_1293
        jmp eicf_err
brf_1293:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1298
        jmp eicf_err
brf_1298:

        lda #(asm_beq_ok_pre & $ffff)
        ldx #asm_beq_ok_pre_len
        jsr write_out
        bcc brf_1305
        jmp eicf_err
brf_1305:
        lda #(asm_if_ok_lbl_pre & $ffff)
        ldx #asm_if_ok_lbl_pre_len
        jsr write_out
        bcc brf_1311
        jmp eicf_err
brf_1311:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1316
        jmp eicf_err
brf_1316:

        jsr emit_jmp_if_else
        bcc brf_1321
        jmp eicf_err
brf_1321:

        lda #(asm_if_ok_lbl_pre & $ffff)
        ldx #asm_if_ok_lbl_pre_len
        jsr write_out
        bcc brf_1328
        jmp eicf_err
brf_1328:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts

eicf_gt:
        lda #(asm_bcc_skip_pre & $ffff)
        ldx #asm_bcc_skip_pre_len
        jsr write_out
        bcc brf_1339
        jmp eicf_err
brf_1339:
        lda #(asm_if_skip_lbl_pre & $ffff)
        ldx #asm_if_skip_lbl_pre_len
        jsr write_out
        bcc brf_1345
        jmp eicf_err
brf_1345:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1350
        jmp eicf_err
brf_1350:

        lda #(asm_beq_skip_pre & $ffff)
        ldx #asm_beq_skip_pre_len
        jsr write_out
        bcc brf_1357
        jmp eicf_err
brf_1357:
        lda #(asm_if_skip_lbl_pre & $ffff)
        ldx #asm_if_skip_lbl_pre_len
        jsr write_out
        bcc brf_1363
        jmp eicf_err
brf_1363:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1368
        jmp eicf_err
brf_1368:

        lda #(asm_bra_ok_pre & $ffff)
        ldx #asm_bra_ok_pre_len
        jsr write_out
        bcc brf_1375
        jmp eicf_err
brf_1375:
        lda #(asm_if_ok_lbl_pre & $ffff)
        ldx #asm_if_ok_lbl_pre_len
        jsr write_out
        bcc brf_1381
        jmp eicf_err
brf_1381:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1386
        jmp eicf_err
brf_1386:

        lda #(asm_if_skip_lbl_pre & $ffff)
        ldx #asm_if_skip_lbl_pre_len
        jsr write_out
        bcc brf_1393
        jmp eicf_err
brf_1393:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        bcc brf_1398
        jmp eicf_err
brf_1398:

        jsr emit_jmp_if_else
        bcc brf_1403
        jmp eicf_err
brf_1403:

        lda #(asm_if_ok_lbl_pre & $ffff)
        ldx #asm_if_ok_lbl_pre_len
        jsr write_out
        bcc brf_1410
        jmp eicf_err
brf_1410:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts

eicf_ge:
        lda #(asm_bcs_ok_pre & $ffff)
        ldx #asm_bcs_ok_pre_len
        jsr write_out
        bcc brf_1421
        jmp eicf_err
brf_1421:
        lda #(asm_if_ok_lbl_pre & $ffff)
        ldx #asm_if_ok_lbl_pre_len
        jsr write_out
        bcc brf_1427
        jmp eicf_err
brf_1427:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1432
        jmp eicf_err
brf_1432:
        jsr emit_jmp_if_else
        bcc brf_1436
        jmp eicf_err
brf_1436:
        lda #(asm_if_ok_lbl_pre & $ffff)
        ldx #asm_if_ok_lbl_pre_len
        jsr write_out
        bcc brf_1442
        jmp eicf_err
brf_1442:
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
        cmp #TOK_NE
        beq ewc_ne
        cmp #TOK_LT
        beq ewc_lt
        cmp #TOK_LE
        beq ewc_le
        cmp #TOK_GT
        beq ewc_gt
        cmp #TOK_GE
        beq ewc_ge
        sec
        rts

ewc_eq:
        lda #(asm_beq_ok_pre & $ffff)
        ldx #asm_beq_ok_pre_len
        jsr write_out
        bcc brf_1534
        jmp ewc_err
brf_1534:
        lda #(asm_wh_ok_lbl_pre & $ffff)
        ldx #asm_wh_ok_lbl_pre_len
        jsr write_out
        bcc brf_1540
        jmp ewc_err
brf_1540:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1545
        jmp ewc_err
brf_1545:
        jsr emit_jmp_wh_end
        bcc brf_1549
        jmp ewc_err
brf_1549:
        lda #(asm_wh_ok_lbl_pre & $ffff)
        ldx #asm_wh_ok_lbl_pre_len
        jsr write_out
        bcc brf_1555
        jmp ewc_err
brf_1555:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts

ewc_ne:
        lda #(asm_bne_ok_pre & $ffff)
        ldx #asm_bne_ok_pre_len
        jsr write_out
        bcc brf_1566
        jmp ewc_err
brf_1566:
        lda #(asm_wh_ok_lbl_pre & $ffff)
        ldx #asm_wh_ok_lbl_pre_len
        jsr write_out
        bcc brf_1572
        jmp ewc_err
brf_1572:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1577
        jmp ewc_err
brf_1577:
        jsr emit_jmp_wh_end
        bcc brf_1581
        jmp ewc_err
brf_1581:
        lda #(asm_wh_ok_lbl_pre & $ffff)
        ldx #asm_wh_ok_lbl_pre_len
        jsr write_out
        bcc brf_1587
        jmp ewc_err
brf_1587:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts

ewc_lt:
        lda #(asm_bcc_ok_pre & $ffff)
        ldx #asm_bcc_ok_pre_len
        jsr write_out
        bcc brf_1598
        jmp ewc_err
brf_1598:
        lda #(asm_wh_ok_lbl_pre & $ffff)
        ldx #asm_wh_ok_lbl_pre_len
        jsr write_out
        bcc brf_1604
        jmp ewc_err
brf_1604:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1609
        jmp ewc_err
brf_1609:
        jsr emit_jmp_wh_end
        bcc brf_1613
        jmp ewc_err
brf_1613:
        lda #(asm_wh_ok_lbl_pre & $ffff)
        ldx #asm_wh_ok_lbl_pre_len
        jsr write_out
        bcc brf_1619
        jmp ewc_err
brf_1619:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts

ewc_le:
        lda #(asm_bcc_ok_pre & $ffff)
        ldx #asm_bcc_ok_pre_len
        jsr write_out
        bcc brf_1630
        jmp ewc_err
brf_1630:
        lda #(asm_wh_ok_lbl_pre & $ffff)
        ldx #asm_wh_ok_lbl_pre_len
        jsr write_out
        bcc brf_1636
        jmp ewc_err
brf_1636:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1641
        jmp ewc_err
brf_1641:

        lda #(asm_beq_ok_pre & $ffff)
        ldx #asm_beq_ok_pre_len
        jsr write_out
        bcc brf_1648
        jmp ewc_err
brf_1648:
        lda #(asm_wh_ok_lbl_pre & $ffff)
        ldx #asm_wh_ok_lbl_pre_len
        jsr write_out
        bcc brf_1654
        jmp ewc_err
brf_1654:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1659
        jmp ewc_err
brf_1659:

        jsr emit_jmp_wh_end
        bcc brf_1664
        jmp ewc_err
brf_1664:

        lda #(asm_wh_ok_lbl_pre & $ffff)
        ldx #asm_wh_ok_lbl_pre_len
        jsr write_out
        bcc brf_1671
        jmp ewc_err
brf_1671:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts

ewc_gt:
        lda #(asm_bcc_skip_pre & $ffff)
        ldx #asm_bcc_skip_pre_len
        jsr write_out
        bcc brf_1682
        jmp ewc_err
brf_1682:
        lda #(asm_wh_skip_lbl_pre & $ffff)
        ldx #asm_wh_skip_lbl_pre_len
        jsr write_out
        bcc brf_1688
        jmp ewc_err
brf_1688:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1693
        jmp ewc_err
brf_1693:

        lda #(asm_beq_skip_pre & $ffff)
        ldx #asm_beq_skip_pre_len
        jsr write_out
        bcc brf_1700
        jmp ewc_err
brf_1700:
        lda #(asm_wh_skip_lbl_pre & $ffff)
        ldx #asm_wh_skip_lbl_pre_len
        jsr write_out
        bcc brf_1706
        jmp ewc_err
brf_1706:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1711
        jmp ewc_err
brf_1711:

        lda #(asm_bra_ok_pre & $ffff)
        ldx #asm_bra_ok_pre_len
        jsr write_out
        bcc brf_1718
        jmp ewc_err
brf_1718:
        lda #(asm_wh_ok_lbl_pre & $ffff)
        ldx #asm_wh_ok_lbl_pre_len
        jsr write_out
        bcc brf_1724
        jmp ewc_err
brf_1724:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1729
        jmp ewc_err
brf_1729:

        lda #(asm_wh_skip_lbl_pre & $ffff)
        ldx #asm_wh_skip_lbl_pre_len
        jsr write_out
        bcc brf_1736
        jmp ewc_err
brf_1736:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        bcc brf_1741
        jmp ewc_err
brf_1741:

        jsr emit_jmp_wh_end
        bcc brf_1746
        jmp ewc_err
brf_1746:

        lda #(asm_wh_ok_lbl_pre & $ffff)
        ldx #asm_wh_ok_lbl_pre_len
        jsr write_out
        bcc brf_1753
        jmp ewc_err
brf_1753:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts

ewc_ge:
        lda #(asm_bcs_ok_pre & $ffff)
        ldx #asm_bcs_ok_pre_len
        jsr write_out
        bcc brf_1764
        jmp ewc_err
brf_1764:
        lda #(asm_wh_ok_lbl_pre & $ffff)
        ldx #asm_wh_ok_lbl_pre_len
        jsr write_out
        bcc brf_1770
        jmp ewc_err
brf_1770:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1775
        jmp ewc_err
brf_1775:
        jsr emit_jmp_wh_end
        bcc brf_1779
        jmp ewc_err
brf_1779:
        lda #(asm_wh_ok_lbl_pre & $ffff)
        ldx #asm_wh_ok_lbl_pre_len
        jsr write_out
        bcc brf_1785
        jmp ewc_err
brf_1785:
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

emit_sta_for_lim:
        lda #(asm_sta_flim_pre & $ffff)
        ldx #asm_sta_flim_pre_len
        jsr write_out
        bcs esfl_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        clc
        rts
esfl_err:
        sec
        rts

emit_lda_for_lim:
        lda #(asm_lda_flim_pre & $ffff)
        ldx #asm_lda_flim_pre_len
        jsr write_out
        bcs elal_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        clc
        rts
elal_err:
        sec
        rts

emit_for_top_label:
        lda #(asm_for_top_pre & $ffff)
        ldx #asm_for_top_pre_len
        jsr write_out
        bcs eftl_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts
eftl_err:
        sec
        rts

emit_for_cond_and_jmp:
        lda #(asm_bcc_ok_pre & $ffff)
        ldx #asm_bcc_ok_pre_len
        jsr write_out
        bcc brf_1868
        jmp efcj_err
brf_1868:
        lda #(asm_for_ok_lbl_pre & $ffff)
        ldx #asm_for_ok_lbl_pre_len
        jsr write_out
        bcc brf_1874
        jmp efcj_err
brf_1874:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1879
        jmp efcj_err
brf_1879:

        lda #(asm_beq_ok_pre & $ffff)
        ldx #asm_beq_ok_pre_len
        jsr write_out
        bcc brf_1886
        jmp efcj_err
brf_1886:
        lda #(asm_for_ok_lbl_pre & $ffff)
        ldx #asm_for_ok_lbl_pre_len
        jsr write_out
        bcc brf_1892
        jmp efcj_err
brf_1892:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1897
        jmp efcj_err
brf_1897:

        lda #(asm_jmp_for_end_pre & $ffff)
        ldx #asm_jmp_for_end_pre_len
        jsr write_out
        bcc brf_1904
        jmp efcj_err
brf_1904:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcc brf_1909
        jmp efcj_err
brf_1909:

        lda #(asm_for_ok_lbl_pre & $ffff)
        ldx #asm_for_ok_lbl_pre_len
        jsr write_out
        bcc brf_1916
        jmp efcj_err
brf_1916:
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts
efcj_err:
        sec
        rts

emit_inc_var:
        jsr emit_lda_var
        bcs eiv_err
        lda #(asm_inc_a & $ffff)
        ldx #asm_inc_a_len
        jsr write_out
        bcs eiv_err
        jsr emit_sta_var
        rts
eiv_err:
        sec
        rts

emit_for_loop_back:
        lda #(asm_for_jmp_top_pre & $ffff)
        ldx #asm_for_jmp_top_pre_len
        jsr write_out
        bcs eflb_err
        lda cur_lbl_id & $ffff
        jsr write_u16_dec_crlf
        clc
        rts
eflb_err:
        sec
        rts

emit_for_end_label:
        sta tmp_lbl_id & $ffff
        lda #(asm_for_end_pre & $ffff)
        ldx #asm_for_end_pre_len
        jsr write_out
        bcs efel_err
        lda tmp_lbl_id & $ffff
        jsr write_u16_dec_colon_crlf
        clc
        rts
efel_err:
        sec
        rts

emit_for_limit_decls:
        lda lbl_seq & $ffff
        beq efld_done
        lda #1
        sta tmp_lbl_id & $ffff
efld_loop:
        lda tmp_lbl_id & $ffff
        cmp lbl_seq & $ffff
        beq efld_emit_one
        bcs efld_done
efld_emit_one:
        lda #(asm_flim_decl_pre & $ffff)
        ldx #asm_flim_decl_pre_len
        jsr write_out
        bcs efld_err
        lda tmp_lbl_id & $ffff
        jsr write_u16_dec_crlf
        bcs efld_err
        lda #(asm_flim_decl_suf & $ffff)
        ldx #asm_flim_decl_suf_len
        jsr write_out
        bcs efld_err
        inc tmp_lbl_id & $ffff
        bra efld_loop
efld_done:
        clc
        rts
efld_err:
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
; parse_readln_stmt: readln ( <var_ident> [ '[' <expr> ']' ] )
; -------------------------------------------------------------------
parse_readln_stmt:
        jsr lexer_next_token
        lda cur_tok_type & $ffff
        cmp #TOK_LPAREN
        beq brf_2004
        jmp prl_err
brf_2004:
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_IDENT
        beq brf_2011
        jmp prl_err
brf_2011:
        jsr find_var
        bcc brf_2016
        jmp prl_err
brf_2016:
        sta cur_var_idx & $ffff
        jsr lexer_next_token

        stz rl_is_arr & $ffff
        lda cur_tok_type & $ffff
        cmp #TOK_LBRACK
        bne prl_check_rparen

        lda #1
        sta rl_is_arr & $ffff
        lda cur_var_idx & $ffff
        pha
        jsr lexer_next_token
        jsr parse_expr
        bcc brf_2034
        jmp prl_err_pop
brf_2034:
        lda cur_tok_type & $ffff
        cmp #TOK_RBRACK
        beq brf_2040
        jmp prl_err_pop
brf_2040:
        jsr lexer_next_token
        pla
        sta cur_var_idx & $ffff
        jsr emit_calc_arr_elem_addr
        bcc brf_2048
        jmp prl_err
brf_2048:

prl_check_rparen:
        lda cur_tok_type & $ffff
        cmp #TOK_RPAREN
        beq brf_2054
        jmp prl_err
brf_2054:
        jsr lexer_next_token

        lda #1
        sta has_readln & $ffff

        lda #(asm_readln_call & $ffff)
        ldx #asm_readln_call_len
        jsr write_out
        bcc brf_2065
        jmp prl_err
brf_2065:

        lda rl_is_arr & $ffff
        beq prl_scalar_store
        jsr emit_sta_arr_elem_addr
        rts
prl_scalar_store:
        jsr emit_sta_var
        rts

prl_err_pop:
        pla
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
        beq brf_2091
        jmp pws_err
brf_2091:
        jsr lexer_next_token

        jsr parse_expr
        bcc brf_2097
        jmp pws_err
brf_2097:

        lda cur_tok_type & $ffff
        cmp #TOK_RPAREN
        beq brf_2103
        jmp pws_err
brf_2103:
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
; parse_assign_stmt: <target_id> [ '[' <expr> ']' ] := <expr>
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
        bcc brf_2134
        jmp pas_err
brf_2134:
        sta cur_var_idx & $ffff
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_LBRACK
        beq pas_array_assign

        lda cur_tok_type & $ffff
        cmp #TOK_ASSIGN
        beq brf_2147
        jmp pas_err
brf_2147:
        jsr lexer_next_token

        jsr parse_expr
        bcc brf_2153
        jmp pas_err
brf_2153:

        jsr emit_sta_var
        rts

pas_array_assign:
        lda cur_var_idx & $ffff
        pha
        jsr lexer_next_token
        jsr parse_expr
        bcc brf_2164
        jmp pas_err_pop
brf_2164:
        lda cur_tok_type & $ffff
        cmp #TOK_RBRACK
        beq brf_2170
        jmp pas_err_pop
brf_2170:
        jsr lexer_next_token
        pla
        sta cur_var_idx & $ffff

        jsr emit_calc_arr_elem_addr
        bcc brf_2178
        jmp pas_err
brf_2178:
        lda #(asm_push_elem_addr & $ffff)
        ldx #asm_push_elem_addr_len
        jsr write_out
        bcc brf_2184
        jmp pas_err
brf_2184:

        lda cur_tok_type & $ffff
        cmp #TOK_ASSIGN
        beq brf_2190
        jmp pas_err
brf_2190:
        jsr lexer_next_token

        jsr parse_expr
        bcc brf_2196
        jmp pas_err
brf_2196:

        jsr emit_sta_arr_elem_pushed
        rts

pas_func_ret:
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_ASSIGN
        beq brf_2208
        jmp pas_err
brf_2208:
        jsr lexer_next_token

        jsr parse_expr
        bcc brf_2214
        jmp pas_err
brf_2214:

        jsr emit_sta_cur_fn_ret
        rts

pas_err_pop:
        pla
pas_err:
        sec
        rts

; -------------------------------------------------------------------
; parse_arg_list_and_call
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
        bcc brf_2245
        jmp palc_err
brf_2245:

        lda #(asm_push_lhs & $ffff)
        ldx #asm_push_lhs_len
        jsr write_out
        bcc brf_2253
        jmp palc_err
brf_2253:

        inc call_arg_cnt & $ffff

        lda cur_tok_type & $ffff
        cmp #TOK_COMMA
        bne palc_close_paren
        jsr lexer_next_token
        bra palc_arg_loop

palc_close_paren:
        lda cur_tok_type & $ffff
        cmp #TOK_RPAREN
        beq brf_2269
        jmp palc_err
brf_2269:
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
        bcc brf_2290
        jmp pe_err
brf_2290:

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
        bcc brf_2310
        jmp pe_err
brf_2310:
        jsr parse_term
        bcc brf_2314
        jmp pe_err
brf_2314:
        lda #(asm_add_rhs & $ffff)
        ldx #asm_add_rhs_len
        jsr write_out
        bcc brf_2321
        jmp pe_err
brf_2321:
        bra pe_loop

pe_sub:
        jsr lexer_next_token
        lda #(asm_push_lhs & $ffff)
        ldx #asm_push_lhs_len
        jsr write_out
        bcc brf_2331
        jmp pe_err
brf_2331:
        jsr parse_term
        bcc brf_2335
        jmp pe_err
brf_2335:
        lda #(asm_sub_rhs & $ffff)
        ldx #asm_sub_rhs_len
        jsr write_out
        bcc brf_2342
        jmp pe_err
brf_2342:
        bra pe_loop

pe_err:
        sec
        rts

; -------------------------------------------------------------------
; parse_term: <factor> ( ( '*' | 'div' | 'mod' ) <factor> )*
; -------------------------------------------------------------------
parse_term:
        jsr parse_factor
        bcc brf_2356
        jmp ptm_err
brf_2356:

ptm_loop:
        lda cur_tok_type & $ffff
        cmp #TOK_STAR
        beq ptm_mul
        cmp #TOK_KW_DIV
        beq ptm_div
        cmp #TOK_KW_MOD
        beq ptm_mod
        clc
        rts

ptm_mul:
        lda #1
        sta has_mul & $ffff
        jsr lexer_next_token
        lda #(asm_push_lhs & $ffff)
        ldx #asm_push_lhs_len
        jsr write_out
        bcc brf_2379
        jmp ptm_err
brf_2379:
        jsr parse_factor
        bcc brf_2383
        jmp ptm_err
brf_2383:
        lda #(asm_mul_call & $ffff)
        ldx #asm_mul_call_len
        jsr write_out
        bcc brf_2390
        jmp ptm_err
brf_2390:
        bra ptm_loop

ptm_div:
        lda #1
        sta has_div & $ffff
        jsr lexer_next_token
        lda #(asm_push_lhs & $ffff)
        ldx #asm_push_lhs_len
        jsr write_out
        bcc brf_2402
        jmp ptm_err
brf_2402:
        jsr parse_factor
        bcc brf_2406
        jmp ptm_err
brf_2406:
        lda #(asm_div_call & $ffff)
        ldx #asm_div_call_len
        jsr write_out
        bcc brf_2413
        jmp ptm_err
brf_2413:
        bra ptm_loop

ptm_mod:
        lda #1
        sta has_mod & $ffff
        jsr lexer_next_token
        lda #(asm_push_lhs & $ffff)
        ldx #asm_push_lhs_len
        jsr write_out
        bcc brf_2425
        jmp ptm_err
brf_2425:
        jsr parse_factor
        bcc brf_2429
        jmp ptm_err
brf_2429:
        lda #(asm_mod_call & $ffff)
        ldx #asm_mod_call_len
        jsr write_out
        bcc brf_2436
        jmp ptm_err
brf_2436:
        bra ptm_loop

ptm_err:
        sec
        rts

; -------------------------------------------------------------------
; parse_factor:
;   '-' <factor> | '+' <factor> | <int_literal>
; | <func_call> | <array_elem> | <var_ident> | '(' <expr> ')'
; -------------------------------------------------------------------
parse_factor:
        lda cur_tok_type & $ffff
        cmp #TOK_MINUS
        beq pf_unary_minus
        cmp #TOK_PLUS
        beq pf_unary_plus
        cmp #TOK_INT
        beq pt_int
        cmp #TOK_IDENT
        beq pt_ident
        cmp #TOK_LPAREN
        beq pt_paren
        sec
        rts

pf_unary_minus:
        jsr lexer_next_token
        jsr parse_factor
        bcc brf_2466
        jmp pt_err
brf_2466:
        lda #(asm_neg_a & $ffff)
        ldx #asm_neg_a_len
        jsr write_out
        bcc brf_2473
        jmp pt_err
brf_2473:
        clc
        rts

pf_unary_plus:
        jsr lexer_next_token
        jsr parse_factor
        rts

pt_int:
        lda cur_tok_val & $ffff
        sta imm_val & $ffff
        jsr emit_lda_imm16
        bcc brf_2488
        jmp pt_err
brf_2488:
        jsr lexer_next_token
        clc
        rts

pt_ident:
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
        bcc brf_2508
        jmp pt_err
brf_2508:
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
        bcc brf_2522
        jmp pt_err
brf_2522:
        lda call_arg_cnt & $ffff
        beq pt_after_drop
        jsr emit_drop_args
        bcc brf_2528
        jmp pt_err
brf_2528:
pt_after_drop:
        lda #(asm_lda_fn_tmp & $ffff)
        ldx #asm_lda_fn_tmp_len
        jsr write_out
        bcc brf_2535
        jmp pt_err
brf_2535:
        clc
        rts

pt_var:
        jsr find_var
        bcc brf_2542
        jmp pt_err
brf_2542:
        sta cur_var_idx & $ffff
        jsr lexer_next_token

        lda cur_tok_type & $ffff
        cmp #TOK_LBRACK
        beq pt_array_elem

        jsr emit_lda_var
        bcc brf_2554
        jmp pt_err
brf_2554:
        clc
        rts

pt_array_elem:
        lda cur_var_idx & $ffff
        pha
        jsr lexer_next_token
        jsr parse_expr
        bcc brf_2564
        jmp pt_err_pop
brf_2564:
        lda cur_tok_type & $ffff
        cmp #TOK_RBRACK
        beq brf_2570
        jmp pt_err_pop
brf_2570:
        jsr lexer_next_token
        pla
        sta cur_var_idx & $ffff

        jsr emit_calc_arr_elem_addr
        bcc brf_2578
        jmp pt_err
brf_2578:
        jsr emit_lda_arr_elem_addr
        bcc brf_2583
        jmp pt_err
brf_2583:
        clc
        rts

pt_paren:
        jsr lexer_next_token
        jsr parse_expr
        bcc brf_2591
        jmp pt_err
brf_2591:
        lda cur_tok_type & $ffff
        cmp #TOK_RPAREN
        beq brf_2596
        jmp pt_err
brf_2596:
        jsr lexer_next_token
        clc
        rts

pt_err_pop:
        pla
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
        bne lnt_check_lt
        inc src_pos & $ffff
        jsr l_peek_ch
        bcs lnt_is_colon
        cmp #$003D              ; ':='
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

lnt_check_lt:
        cmp #$003C              ; '<'
        bne lnt_check_gt
        inc src_pos & $ffff
        jsr l_peek_ch
        bcs lnt_is_lt
        cmp #$003E              ; '<>'
        beq lnt_is_ne
        cmp #$003D              ; '<='
        beq lnt_is_le
        bra lnt_is_lt

lnt_is_lt:
        lda #TOK_LT
        sta cur_tok_type & $ffff
        clc
        rts

lnt_is_ne:
        inc src_pos & $ffff
        lda #TOK_NE
        sta cur_tok_type & $ffff
        clc
        rts

lnt_is_le:
        inc src_pos & $ffff
        lda #TOK_LE
        sta cur_tok_type & $ffff
        clc
        rts

lnt_check_gt:
        cmp #$003E              ; '>'
        bne lnt_check_dot
        inc src_pos & $ffff
        jsr l_peek_ch
        bcs lnt_is_gt
        cmp #$003D              ; '>='
        beq lnt_is_ge
        bra lnt_is_gt

lnt_is_gt:
        lda #TOK_GT
        sta cur_tok_type & $ffff
        clc
        rts

lnt_is_ge:
        inc src_pos & $ffff
        lda #TOK_GE
        sta cur_tok_type & $ffff
        clc
        rts

lnt_check_dot:
        cmp #$002E              ; '.'
        bne lnt_single_punct
        inc src_pos & $ffff
        jsr l_peek_ch
        bcs lnt_is_dot
        cmp #$002E              ; '..'
        bne lnt_is_dot
        inc src_pos & $ffff
        lda #TOK_DOTDOT
        sta cur_tok_type & $ffff
        clc
        rts

lnt_is_dot:
        lda #TOK_DOT
        sta cur_tok_type & $ffff
        clc
        rts

lnt_single_punct:
        cmp #$003B              ; ';'
        beq lnt_p_semi
        cmp #$002C              ; ','
        beq lnt_p_comma
        cmp #$0028              ; '('
        beq lnt_p_lparen
        cmp #$0029              ; ')'
        beq lnt_p_rparen
        cmp #$005B              ; '['
        beq lnt_p_lbrack
        cmp #$005D              ; ']'
        beq lnt_p_rbrack
        cmp #$002B              ; '+'
        beq lnt_p_plus
        cmp #$002D              ; '-'
        beq lnt_p_minus
        cmp #$002A              ; '*'
        beq lnt_p_star
        cmp #$003D              ; '='
        beq lnt_p_eq
        bra lnt_check_alpha_num

lnt_p_semi:
        lda #TOK_SEMI
        bra lnt_emit_single
lnt_p_comma:
        lda #TOK_COMMA
        bra lnt_emit_single
lnt_p_lparen:
        lda #TOK_LPAREN
        bra lnt_emit_single
lnt_p_rparen:
        lda #TOK_RPAREN
        bra lnt_emit_single
lnt_p_lbrack:
        lda #TOK_LBRACK
        bra lnt_emit_single
lnt_p_rbrack:
        lda #TOK_RBRACK
        bra lnt_emit_single
lnt_p_plus:
        lda #TOK_PLUS
        bra lnt_emit_single
lnt_p_minus:
        lda #TOK_MINUS
        bra lnt_emit_single
lnt_p_star:
        lda #TOK_STAR
        bra lnt_emit_single
lnt_p_eq:
        lda #TOK_EQ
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
; FRAME, ARRAY, EMISSION, ROUTINE & SYMBOL TABLE ROUTINES
; ===================================================================

add_routine:
        rep #$30
        lda rt_cnt & $ffff
        cmp #MAX_RTS
        bcc brf_2884
        jmp ar_full
brf_2884:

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
        bcc brf_3071
        jmp erp_err
brf_3071:
        lda cur_rt_idx & $ffff
        jsr write_rt_name
        bcc brf_3076
        jmp erp_err
brf_3076:
        lda #(asm_colon_crlf & $ffff)
        ldx #asm_colon_crlf_len
        jsr write_out
        bcc brf_3082
        jmp erp_err
brf_3082:

        lda #(asm_enter_fp & $ffff)
        ldx #asm_enter_fp_len
        jsr write_out
        bcc brf_3089
        jmp erp_err
brf_3089:

        jsr calc_cur_frame_bytes
        lda frame_bytes & $ffff
        beq erp_done

        lda #(asm_alloc_frame_pre & $ffff)
        ldx #asm_alloc_frame_pre_len
        jsr write_out
        bcc brf_3100
        jmp erp_err
brf_3100:
        lda frame_bytes & $ffff
        jsr write_u16_dec_crlf
        bcc brf_3105
        jmp erp_err
brf_3105:
        lda #(asm_alloc_frame_post & $ffff)
        ldx #asm_alloc_frame_post_len
        jsr write_out
        bcc brf_3111
        jmp erp_err
brf_3111:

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

        lda #(asm_load_fp & $ffff)
        ldx #asm_load_fp_len
        jsr write_out
        bcc brf_3132
        jmp ere_err
brf_3132:

        lda #(asm_sub_imm_pre & $ffff)
        ldx #asm_sub_imm_pre_len
        jsr write_out
        bcc brf_3139
        jmp ere_err
brf_3139:
        lda #2
        jsr write_u16_dec_crlf
        bcc brf_3144
        jmp ere_err
brf_3144:

        lda #(asm_store_tmp_addr & $ffff)
        ldx #asm_store_tmp_addr_len
        jsr write_out
        bcc brf_3151
        jmp ere_err
brf_3151:

        lda #(asm_ind_load_ret_tmp & $ffff)
        ldx #asm_ind_load_ret_tmp_len
        jsr write_out
        bcc brf_3158
        jmp ere_err
brf_3158:

ere_no_ret:
        lda #(asm_leave_fp_rts & $ffff)
        ldx #asm_leave_fp_rts_len
        jsr write_out
        bcc brf_3165
        jmp ere_err
brf_3165:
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
        bcc brf_3184
        jmp eda_err
brf_3184:
        lda arg_bytes & $ffff
        jsr write_u16_dec_crlf
        bcc brf_3189
        jmp eda_err
brf_3189:
        lda #(asm_drop_args_post & $ffff)
        ldx #asm_drop_args_post_len
        jsr write_out
        bcc brf_3195
        jmp eda_err
brf_3195:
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

; Computes effective address of array element cur_var_idx with index in A
; into _tmp_elem_addr.
emit_calc_arr_elem_addr:
        ; Adjust index by -var_arr_low[x]
        sta _tmp_rhs & $ffff
        ldx cur_var_idx & $ffff
        lda _tmp_rhs & $ffff
        sec
        sbc var_arr_low & $ffff,x
        asl a
        sta _tmp_rhs & $ffff

        ldx cur_var_idx & $ffff
        lda var_kind & $ffff,x
        cmp #VAR_ARR_LOCAL
        beq ecaea_local

        ; Global array: arr_<name> + 2*(idx - low)
        lda #(asm_lda_arr_pre & $ffff)
        ldx #asm_lda_arr_pre_len
        jsr write_out
        bcc brf_3242
        jmp ecaea_err
brf_3242:
        jsr write_cur_varname
        bcc brf_3246
        jmp ecaea_err
brf_3246:
        lda #(asm_arr_off_post & $ffff)
        ldx #asm_arr_off_post_len
        jsr write_out
        bcc brf_3252
        jmp ecaea_err
brf_3252:
        clc
        rts

ecaea_local:
        ; Base element 0 address = _fp - ret_bytes - 2*(slot + arr_len)
        ldy cur_rt_idx & $ffff
        lda rt_is_func & $ffff,y
        beq ecaea_loc_noret
        lda #2
        bra ecaea_loc_got_ret
ecaea_loc_noret:
        lda #0
ecaea_loc_got_ret:
        sta ret_bytes & $ffff

        lda var_slot & $ffff,x
        clc
        adc var_arr_len & $ffff,x
        asl a
        clc
        adc ret_bytes & $ffff
        sta frame_off & $ffff

        lda #(asm_load_fp & $ffff)
        ldx #asm_load_fp_len
        jsr write_out
        bcc brf_3284
        jmp ecaea_err
brf_3284:
        lda #(asm_sub_imm_pre & $ffff)
        ldx #asm_sub_imm_pre_len
        jsr write_out
        bcc brf_3290
        jmp ecaea_err
brf_3290:
        lda frame_off & $ffff
        jsr write_u16_dec_crlf
        bcc brf_3295
        jmp ecaea_err
brf_3295:
        lda #(asm_arr_loc_post & $ffff)
        ldx #asm_arr_loc_post_len
        jsr write_out
        bcc brf_3301
        jmp ecaea_err
brf_3301:
        clc
        rts

ecaea_err:
        sec
        rts

emit_lda_arr_elem_addr:
        lda #(asm_lda_elem_ind & $ffff)
        ldx #asm_lda_elem_ind_len
        jsr write_out
        rts

emit_sta_arr_elem_pushed:
        lda #(asm_sta_elem_ind & $ffff)
        ldx #asm_sta_elem_ind_len
        jsr write_out
        rts

emit_sta_arr_elem_addr:
        lda #(asm_sta_elem_direct & $ffff)
        ldx #asm_sta_elem_direct_len
        jsr write_out
        rts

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
        bcc brf_3354
        jmp csva_err
brf_3354:

        lda #(asm_add_imm_pre & $ffff)
        ldx #asm_add_imm_pre_len
        jsr write_out
        bcc brf_3361
        jmp csva_err
brf_3361:
        lda frame_off & $ffff
        jsr write_u16_dec_crlf
        bcc brf_3366
        jmp csva_err
brf_3366:

        lda #(asm_store_tmp_addr & $ffff)
        ldx #asm_store_tmp_addr_len
        jsr write_out
        bcc brf_3373
        jmp csva_err
brf_3373:
        clc
        rts

csva_local:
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
        bcc brf_3403
        jmp csva_err
brf_3403:

        lda #(asm_sub_imm_pre & $ffff)
        ldx #asm_sub_imm_pre_len
        jsr write_out
        bcc brf_3410
        jmp csva_err
brf_3410:
        lda frame_off & $ffff
        jsr write_u16_dec_crlf
        bcc brf_3415
        jmp csva_err
brf_3415:

        lda #(asm_store_tmp_addr & $ffff)
        ldx #asm_store_tmp_addr_len
        jsr write_out
        bcc brf_3422
        jmp csva_err
brf_3422:
        clc
        rts

csva_err:
        sec
        rts

emit_sta_cur_fn_ret:
        lda #(asm_load_fp & $ffff)
        ldx #asm_load_fp_len
        jsr write_out
        bcc brf_3437
        jmp escfr_err
brf_3437:

        lda #(asm_sub_imm_pre & $ffff)
        ldx #asm_sub_imm_pre_len
        jsr write_out
        bcc brf_3444
        jmp escfr_err
brf_3444:
        lda #2
        jsr write_u16_dec_crlf
        bcc brf_3449
        jmp escfr_err
brf_3449:

        lda #(asm_store_tmp_addr & $ffff)
        ldx #asm_store_tmp_addr_len
        jsr write_out
        bcc brf_3456
        jmp escfr_err
brf_3456:

        lda #(asm_ind_store_a & $ffff)
        ldx #asm_ind_store_a_len
        jsr write_out
        bcc brf_3463
        jmp escfr_err
brf_3463:
        clc
        rts
escfr_err:
        sec
        rts

emit_lda_cur_fn_ret:
        lda #(asm_load_fp & $ffff)
        ldx #asm_load_fp_len
        jsr write_out
        bcc brf_3475
        jmp elcfr_err
brf_3475:

        lda #(asm_sub_imm_pre & $ffff)
        ldx #asm_sub_imm_pre_len
        jsr write_out
        bcc brf_3482
        jmp elcfr_err
brf_3482:
        lda #2
        jsr write_u16_dec_crlf
        bcc brf_3487
        jmp elcfr_err
brf_3487:

        lda #(asm_store_tmp_addr & $ffff)
        ldx #asm_store_tmp_addr_len
        jsr write_out
        bcc brf_3494
        jmp elcfr_err
brf_3494:

        lda #(asm_ind_load_a & $ffff)
        ldx #asm_ind_load_a_len
        jsr write_out
        bcc brf_3501
        jmp elcfr_err
brf_3501:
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
        bcc brf_3570
        jmp evl_err
brf_3570:
        jsr write_cur_varname
        bcc brf_3574
        jmp evl_err
brf_3574:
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
        bcc brf_3598
        jmp evs_err
brf_3598:
        jsr write_cur_varname
        bcc brf_3602
        jmp evs_err
brf_3602:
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
        beq egvd_scalar
        cmp #VAR_ARR_GLOBAL
        beq egvd_array
        bra egvd_next

egvd_scalar:
        lda #(asm_v_prefix & $ffff)
        ldx #asm_v_prefix_len
        jsr write_out
        bcc brf_3631
        jmp egvd_err
brf_3631:

        lda var_idx & $ffff
        sta cur_var_idx & $ffff
        jsr write_cur_varname
        bcc brf_3638
        jmp egvd_err
brf_3638:

        lda #(asm_v_suffix & $ffff)
        ldx #asm_v_suffix_len
        jsr write_out
        bcc brf_3645
        jmp egvd_err
brf_3645:
        bra egvd_next

egvd_array:
        lda #(asm_arr_prefix & $ffff)
        ldx #asm_arr_prefix_len
        jsr write_out
        bcc brf_3654
        jmp egvd_err
brf_3654:

        lda var_idx & $ffff
        sta cur_var_idx & $ffff
        jsr write_cur_varname
        bcc brf_3661
        jmp egvd_err
brf_3661:

        lda #(asm_arr_res_mid & $ffff)
        ldx #asm_arr_res_mid_len
        jsr write_out
        bcc brf_3668
        jmp egvd_err
brf_3668:

        ldx var_idx & $ffff
        lda var_arr_len & $ffff,x
        asl a
        jsr write_u16_dec_crlf
        bcc brf_3676
        jmp egvd_err
brf_3676:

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
        bcc brf_3886
        jmp av_full
brf_3886:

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
        lda cur_var_arr_len & $ffff
        sta var_arr_len & $ffff,x
        lda cur_var_arr_low & $ffff
        sta var_arr_low & $ffff,x

        inc var_cnt & $ffff
        clc
        rts

av_full:
        sec
        rts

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
        cmp #VAR_ARR_GLOBAL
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
        beq fv_glb_chk
        cmp #VAR_ARR_GLOBAL
        beq fv_glb_chk
        bra fv_glb_next

fv_glb_chk:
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
kw_for:       .byte "for", 0
kw_to:        .byte "to", 0
kw_div:       .byte "div", 0
kw_mod:       .byte "mod", 0
kw_array:     .byte "array", 0
kw_of:        .byte "of", 0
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
        .word kw_for & $ffff,       TOK_KW_FOR
        .word kw_to & $ffff,        TOK_KW_TO
        .word kw_div & $ffff,       TOK_KW_DIV
        .word kw_mod & $ffff,       TOK_KW_MOD
        .word kw_array & $ffff,     TOK_KW_ARRAY
        .word kw_of & $ffff,        TOK_KW_OF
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
        .byte "        sta _tmp_addr & $ffff", 13, 10
asm_store_tmp_addr_len = * - asm_store_tmp_addr

asm_ind_load_a:
        .byte "        phd", 13, 10
        .byte "        lda #(_tmp_addr & $ffff)", 13, 10
        .byte "        tcd", 13, 10
        .byte "        lda ($00)", 13, 10
        .byte "        pld", 13, 10
asm_ind_load_a_len = * - asm_ind_load_a

asm_ind_store_a:
        .byte "        pha", 13, 10
        .byte "        phd", 13, 10
        .byte "        lda #(_tmp_addr & $ffff)", 13, 10
        .byte "        tcd", 13, 10
        .byte "        pla", 13, 10
        .byte "        sta ($00)", 13, 10
        .byte "        pld", 13, 10
asm_ind_store_a_len = * - asm_ind_store_a

asm_ind_load_ret_tmp:
        .byte "        phd", 13, 10
        .byte "        lda #(_tmp_addr & $ffff)", 13, 10
        .byte "        tcd", 13, 10
        .byte "        lda ($00)", 13, 10
        .byte "        pld", 13, 10
        .byte "        sta _fn_ret_tmp & $ffff", 13, 10
asm_ind_load_ret_tmp_len = * - asm_ind_load_ret_tmp

asm_lda_fn_tmp:
        .byte "        lda _fn_ret_tmp & $ffff", 13, 10
asm_lda_fn_tmp_len = * - asm_lda_fn_tmp

asm_lda_arr_pre:
        .byte "        lda #(arr_"
asm_lda_arr_pre_len = * - asm_lda_arr_pre

asm_arr_off_post:
        .byte " & $ffff)", 13, 10
        .byte "        clc", 13, 10
        .byte "        adc _tmp_rhs & $ffff", 13, 10
        .byte "        sta _tmp_elem_addr & $ffff", 13, 10
asm_arr_off_post_len = * - asm_arr_off_post

asm_arr_loc_post:
        .byte "        clc", 13, 10
        .byte "        adc _tmp_rhs & $ffff", 13, 10
        .byte "        sta _tmp_elem_addr & $ffff", 13, 10
asm_arr_loc_post_len = * - asm_arr_loc_post

asm_push_elem_addr:
        .byte "        lda _tmp_elem_addr & $ffff", 13, 10
        .byte "        pha", 13, 10
asm_push_elem_addr_len = * - asm_push_elem_addr

asm_lda_elem_ind:
        .byte "        phd", 13, 10
        .byte "        lda #(_tmp_elem_addr & $ffff)", 13, 10
        .byte "        tcd", 13, 10
        .byte "        lda ($00)", 13, 10
        .byte "        pld", 13, 10
asm_lda_elem_ind_len = * - asm_lda_elem_ind

asm_sta_elem_ind:
        .byte "        sta _tmp_rhs & $ffff", 13, 10
        .byte "        pla", 13, 10
        .byte "        sta _tmp_elem_addr & $ffff", 13, 10
        .byte "        phd", 13, 10
        .byte "        lda #(_tmp_elem_addr & $ffff)", 13, 10
        .byte "        tcd", 13, 10
        .byte "        lda _tmp_rhs & $ffff", 13, 10
        .byte "        sta ($00)", 13, 10
        .byte "        pld", 13, 10
asm_sta_elem_ind_len = * - asm_sta_elem_ind

asm_sta_elem_direct:
        .byte "        sta _tmp_rhs & $ffff", 13, 10
        .byte "        phd", 13, 10
        .byte "        lda #(_tmp_elem_addr & $ffff)", 13, 10
        .byte "        tcd", 13, 10
        .byte "        lda _tmp_rhs & $ffff", 13, 10
        .byte "        sta ($00)", 13, 10
        .byte "        pld", 13, 10
asm_sta_elem_direct_len = * - asm_sta_elem_direct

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

asm_neg_a:
        .byte "        eor #$FFFF", 13, 10
        .byte "        inc a", 13, 10
asm_neg_a_len = * - asm_neg_a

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

asm_mul_call:
        .byte "        jsr _mul_u16", 13, 10
asm_mul_call_len = * - asm_mul_call

asm_div_call:
        .byte "        jsr _div_u16", 13, 10
asm_div_call_len = * - asm_div_call

asm_mod_call:
        .byte "        jsr _mod_u16", 13, 10
asm_mod_call_len = * - asm_mod_call

asm_cmp_setup:
        .byte "        sta _tmp_rhs & $ffff", 13, 10
        .byte "        pla", 13, 10
        .byte "        cmp _tmp_rhs & $ffff", 13, 10
asm_cmp_setup_len = * - asm_cmp_setup

asm_beq_ok_pre:      .byte "        beq "
asm_beq_ok_pre_len = * - asm_beq_ok_pre
asm_bne_ok_pre:      .byte "        bne "
asm_bne_ok_pre_len = * - asm_bne_ok_pre
asm_bcc_ok_pre:      .byte "        bcc "
asm_bcc_ok_pre_len = * - asm_bcc_ok_pre
asm_bcs_ok_pre:      .byte "        bcs "
asm_bcs_ok_pre_len = * - asm_bcs_ok_pre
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

asm_sta_flim_pre:    .byte "        sta _for_lim_"
asm_sta_flim_pre_len = * - asm_sta_flim_pre
asm_lda_flim_pre:    .byte "        lda _for_lim_"
asm_lda_flim_pre_len = * - asm_lda_flim_pre
asm_for_top_pre:     .byte "_for_top_"
asm_for_top_pre_len = * - asm_for_top_pre
asm_for_ok_lbl_pre:  .byte "_for_ok_"
asm_for_ok_lbl_pre_len = * - asm_for_ok_lbl_pre
asm_jmp_for_end_pre: .byte "        jmp _for_end_"
asm_jmp_for_end_pre_len = * - asm_jmp_for_end_pre
asm_for_jmp_top_pre: .byte "        jmp _for_top_"
asm_for_jmp_top_pre_len = * - asm_for_jmp_top_pre
asm_for_end_pre:     .byte "_for_end_"
asm_for_end_pre_len = * - asm_for_end_pre
asm_flim_decl_pre:   .byte "_for_lim_"
asm_flim_decl_pre_len = * - asm_flim_decl_pre
asm_flim_decl_suf:   .byte ": .word 0", 13, 10
asm_flim_decl_suf_len = * - asm_flim_decl_suf
asm_inc_a:           .byte "        inc a", 13, 10
asm_inc_a_len = * - asm_inc_a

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

asm_mul_rt:
        .byte 13, 10, "_mul_u16:", 13, 10
        .byte "        sta _m_b & $ffff", 13, 10
        .byte "        pla", 13, 10
        .byte "        sta _m_a & $ffff", 13, 10
        .byte "        stz _m_acc & $ffff", 13, 10
        .byte "_m_loop:", 13, 10
        .byte "        lda _m_b & $ffff", 13, 10
        .byte "        beq _m_done", 13, 10
        .byte "        lsr a", 13, 10
        .byte "        sta _m_b & $ffff", 13, 10
        .byte "        bcc _m_no_add", 13, 10
        .byte "        lda _m_acc & $ffff", 13, 10
        .byte "        clc", 13, 10
        .byte "        adc _m_a & $ffff", 13, 10
        .byte "        sta _m_acc & $ffff", 13, 10
        .byte "_m_no_add:", 13, 10
        .byte "        asl _m_a & $ffff", 13, 10
        .byte "        bra _m_loop", 13, 10
        .byte "_m_done:", 13, 10
        .byte "        lda _m_acc & $ffff", 13, 10
        .byte "        rts", 13, 10
asm_mul_rt_len = * - asm_mul_rt

asm_div_rt:
        .byte 13, 10, "_div_u16:", 13, 10
        .byte "        jsr _udivmod_u16", 13, 10
        .byte "        lda _d_q & $ffff", 13, 10
        .byte "        rts", 13, 10
asm_div_rt_len = * - asm_div_rt

asm_mod_rt:
        .byte 13, 10, "_mod_u16:", 13, 10
        .byte "        jsr _udivmod_u16", 13, 10
        .byte "        lda _d_r & $ffff", 13, 10
        .byte "        rts", 13, 10, 13, 10
        .byte "_udivmod_u16:", 13, 10
        .byte "        sta _d_d & $ffff", 13, 10
        .byte "        pla", 13, 10
        .byte "        sta _d_ret & $ffff", 13, 10
        .byte "        pla", 13, 10
        .byte "        sta _d_n & $ffff", 13, 10
        .byte "        lda _d_ret & $ffff", 13, 10
        .byte "        pha", 13, 10
        .byte "        stz _d_q & $ffff", 13, 10
        .byte "        stz _d_r & $ffff", 13, 10
        .byte "        lda _d_d & $ffff", 13, 10
        .byte "        beq _d_done", 13, 10
        .byte "        ldx #16", 13, 10
        .byte "_d_loop:", 13, 10
        .byte "        asl _d_n & $ffff", 13, 10
        .byte "        rol _d_r & $ffff", 13, 10
        .byte "        lda _d_r & $ffff", 13, 10
        .byte "        cmp _d_d & $ffff", 13, 10
        .byte "        bcc _d_next", 13, 10
        .byte "        sec", 13, 10
        .byte "        sbc _d_d & $ffff", 13, 10
        .byte "        sta _d_r & $ffff", 13, 10
        .byte "        inc _d_q & $ffff", 13, 10
        .byte "_d_next:", 13, 10
        .byte "        dex", 13, 10
        .byte "        bne _d_loop", 13, 10
        .byte "_d_done:", 13, 10
        .byte "        rts", 13, 10
asm_mod_rt_len = * - asm_mod_rt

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
        .byte "_dpbase:        .word 0", 13, 10
        .byte "_fp:            .word 0", 13, 10
        .byte "_tmp_addr:      .word 0", 13, 10
        .byte "_tmp_elem_addr: .word 0", 13, 10
        .byte "_tmp_rhs:       .word 0", 13, 10
        .byte "_fn_ret_tmp:    .word 0", 13, 10
asm_data_hdr_len = * - asm_data_hdr

asm_v_prefix:       .byte "v_"
asm_v_prefix_len = * - asm_v_prefix
asm_v_suffix:       .byte ":    .word 0", 13, 10
asm_v_suffix_len = * - asm_v_suffix
asm_arr_prefix:     .byte "arr_"
asm_arr_prefix_len = * - asm_arr_prefix
asm_arr_res_mid:    .byte ":  .res "
asm_arr_res_mid_len = * - asm_arr_res_mid

asm_data_wr:
        .byte "_rem_val: .word 0", 13, 10
        .byte "_dig_cnt: .word 0", 13, 10
        .byte "_num_buf: .res 8", 13, 10
asm_data_wr_len = * - asm_data_wr

asm_data_rl:
        .byte "_in_val:  .word 0", 13, 10
        .byte "_in_buf:  .res 16", 13, 10
asm_data_rl_len = * - asm_data_rl

asm_data_math:
        .byte "_m_a:   .word 0", 13, 10
        .byte "_m_b:   .word 0", 13, 10
        .byte "_m_acc: .word 0", 13, 10
        .byte "_d_n:   .word 0", 13, 10
        .byte "_d_d:   .word 0", 13, 10
        .byte "_d_q:   .word 0", 13, 10
        .byte "_d_r:   .word 0", 13, 10
        .byte "_d_ret: .word 0", 13, 10
asm_data_math_len = * - asm_data_math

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
cur_var_arr_len:  .word 0
cur_var_arr_low:  .word 0
pv_group_start:   .word 0
pv_i:             .word 0
pv_bound1:        .word 0
pv_bound2:        .word 0
pv_arr_len:       .word 0
pv_arr_low:       .word 0
pci_neg:          .word 0
pci_val:          .word 0
rl_is_arr:        .word 0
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
has_mul:          .word 0
has_div:          .word 0
has_mod:          .word 0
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
var_arr_len:      .res MAX_VARS * 2
var_arr_low:      .res MAX_VARS * 2
rt_is_func:       .res MAX_RTS * 2
rt_param_cnt:     .res MAX_RTS * 2
rt_local_cnt:     .res MAX_RTS * 2
cur_tok_str:      .res TOK_BUF_SZ
rt_names:         .res MAX_RTS * VAR_LEN
var_names:        .res MAX_VARS * VAR_LEN
src_buf:          .res MAX_SRC
hex_buf:          .res 8
dec_buf:          .res 16