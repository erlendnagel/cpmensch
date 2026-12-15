; cc816.asm - Phase 3 step 6b: native C compiler, stage 1b (canvas 20,
; C-compiler design brief 2/4/5). C89 subset: one function
;   int <name>(void) { <int decls> <statements> }
; with locals, assignment, prefix ++/--, the full C89 expression operator set,
; if/else, while, for, blocks, return. Emits naive stack-machine 65816
; assembly (value in A; binary ops via pha/plx; frame per brief 5 / pas816's
; proven _fp scheme). Reads C source from fd 0, writes .s to fd 1;
; diagnostics to fd 2, exit 1 on error (brief 8/15).

        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT  = 4
IO_READ    = 64
IO_WRITE   = 66

MAX_SRC    = 4096
MAX_VARS   = 32
VAR_LEN    = 16

; DP scratch cells (below $40: kernel owns task DP $40+)
tmp_a      = $02
tmp_b      = $04
tmp_r      = $06
tmp_q      = $08
tmp_d      = $0A
tmp_n      = $0C
tmp_ov     = $0E
tmp_neg    = $20
tmp_lneg   = $22
tmp_m      = $24


; Token ids
TOK_EOF     = 0
TOK_IDENT   = 1
TOK_INT     = 2
TOK_KW_INT  = 3
TOK_KW_VOID = 4
TOK_KW_RET  = 5
TOK_KW_IF   = 6
TOK_KW_ELSE = 7
TOK_KW_WHILE= 8
TOK_KW_FOR  = 9
TOK_LBRACE  = 10
TOK_RBRACE  = 11
TOK_LPAREN  = 12
TOK_RPAREN  = 13
TOK_SEMI    = 14
TOK_COMMA   = 15
TOK_ASSIGN  = 16
TOK_EQ      = 17
TOK_NE      = 18
TOK_LE      = 19
TOK_GE      = 20
TOK_LT      = 21
TOK_GT      = 22
TOK_LAND    = 23
TOK_LOR     = 24
TOK_AND     = 25
TOK_OR      = 26
TOK_XOR     = 27
TOK_SHL     = 28
TOK_SHR     = 29
TOK_PLUS    = 30
TOK_MINUS   = 31
TOK_STAR    = 32
TOK_SLASH   = 33
TOK_PCT     = 34
TOK_TILDE   = 35
TOK_BANG    = 36
TOK_INC     = 37
TOK_DEC     = 38

        .segment "CODE"
start:
        clc
        xce
        rep #$30
        tdc
        sta dpbase & $ffff

        stz src_len & $ffff
        stz src_pos & $ffff
        stz cur_tok & $ffff
        stz num_val & $ffff
        stz var_cnt & $ffff
        stz nlocals & $ffff
        stz lbl_seq & $ffff
        stz pb_valid & $ffff
        stz call_depth & $ffff

        jsr read_all
        bcc cc_go
        jmp fail_io
cc_go:
        jsr lexer_next_token
        jsr parse_program
        bcc pp_ok
        jmp fail_syntax
pp_ok:
        jsr emit_helpers
        bcc eh_ok
        jmp fail_io
eh_ok:
        lda #0
        cop #PROC_EXIT

; -------------------------------------------------------------------
; program := (funcdef)*   (stage 1c: multiple functions, params, calls)
; funcdef := ('int'|'void') IDENT '(' params ')' block
; -------------------------------------------------------------------
parse_program:
        jsr emit_file_header
        bcc ppf_h
        jmp fail_io
ppf_h:
ppf_l:  lda cur_tok & $ffff
        cmp #TOK_EOF
        bne ppf_ne
        jmp ppf_done
ppf_ne: cmp #TOK_KW_INT
        beq ppf_1
        cmp #TOK_KW_VOID
        beq ppf_1
        sec
        rts
ppf_1:  jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_IDENT
        beq ppf_2
        sec
        rts
ppf_2:  ; save function name
        ldy #0
ppf_cp: lda cur_tok_str & $ffff,y
        and #$00FF
        sta fn_name & $ffff,y
        beq ppf_cpd
        iny
        cpy #31
        bcc ppf_cp
        sep #$20
        stz fn_name+31 & $ffff
        rep #$30
ppf_cpd: stz var_cnt & $ffff
        stz nlocals & $ffff
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_LPAREN
        beq ppf_3
        sec
        rts
ppf_3:  jsr parse_params
        bcs ppf_err
        lda src_pos & $ffff
        sta block_start & $ffff
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_LBRACE
        beq ppf_6
        sec
        rts
ppf_6:  ; phase 1: count top-block declarations to size the frame
        jsr lexer_next_token
        stz nlocals & $ffff
ppf_cnt: lda cur_tok & $ffff
        cmp #TOK_KW_INT
        bne ppf_cnt_done
        jsr skip_decl
        bcc ppf_cnt
        sec
        rts
ppf_cnt_done:
        lda block_start & $ffff
        sta src_pos & $ffff
        stz pb_valid & $ffff
        jsr lexer_next_token
        ; phase 2: emit function header + prologue, then parse the block
        jsr emit_fn_header
        bcc ppf_ph
        jmp fail_io
ppf_ph: jsr emit_prologue
        bcc ppf_blk
        jmp fail_io
ppf_blk: jsr parse_block
        bcc ppf_end
        sec
        rts
ppf_end:
        jsr emit_leave
        ldx #(as_lda0 & $ffff)
        ldy #as_lda0_len
        jsr write_out
        ldx #(as_rts & $ffff)
        ldy #as_rts_len
        jsr write_out
        jmp ppf_l
ppf_done:
        clc
        rts
ppf_err:
        sec
        rts

; parse_params: cur = '(' ; adds params to the var table as slots 0..n-1,
; then fixes their fp offsets (param k at fp + 4 + 2*(n-1-k), args pushed
; left-to-right so arg1 lands highest); leaves cur past ')'
parse_params:
        jsr lexer_next_token
        stz param_cnt & $ffff
        lda cur_tok & $ffff
        cmp #TOK_KW_VOID
        beq ppv_void
ppv_l:  lda cur_tok & $ffff
        cmp #TOK_KW_INT
        bne ppv_err
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_IDENT
        bne ppv_err
        stz var_off_in & $ffff
        jsr add_var
        bcs ppv_err
        inc param_cnt & $ffff
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_COMMA
        beq ppv_c
        cmp #TOK_RPAREN
        beq ppv_done
ppv_err:
        sec
        rts
ppv_c:  jsr lexer_next_token
        bra ppv_l
ppv_void:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_RPAREN
        bne ppv_err
ppv_done:                       ; leave cur = ')'
        stz var_idx & $ffff
ppv_fx: lda var_idx & $ffff
        cmp param_cnt & $ffff
        bcs ppv_fxd
        lda param_cnt & $ffff
        sec
        sbc var_idx & $ffff
        dec a
        asl a
        clc
        adc #5              ; args pushed left-to-right: param k at
        jsr set_var_off     ; fp + 5 + 2*(n-1-k)  (emulator push16 layout)
        inc var_idx & $ffff
        bra ppv_fx
ppv_fxd:
        clc
        rts

; set_var_off: A = fp offset, var_idx = slot -> var_offs[slot] = A
set_var_off:
        sta tmp_a & $ffff
        lda var_idx & $ffff
        asl a
        clc
        adc #(var_offs & $ffff)
        sta tmp_b & $ffff
        ldy #0
        lda tmp_a & $ffff
        sta (tmp_b & $ffff),y
        rts

; skip_decl: 'int' IDENT ('=' expr)? (',' ...)* ';' -- count only
skip_decl:
        jsr lexer_next_token          ; past 'int'
sd_l:   lda cur_tok & $ffff
        cmp #TOK_IDENT
        bne sd_err
        inc nlocals & $ffff
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_ASSIGN
        bne sd_nx
        jsr lexer_next_token
        jsr skip_expr
        bcs sd_err
sd_nx:  lda cur_tok & $ffff
        cmp #TOK_COMMA
        beq sd_c
        cmp #TOK_SEMI
        beq sd_ok
        bne sd_err
sd_c:   jsr lexer_next_token
        bra sd_l
sd_ok:  jsr lexer_next_token
        clc
        rts
sd_err: sec
        rts

; skip_expr: skip tokens until ',' or ';' at paren depth 0
skip_expr:
        stz tmp_a & $ffff                 ; depth
se_l:   lda cur_tok & $ffff
        cmp #TOK_EOF
        beq se_err
        cmp #TOK_LPAREN
        beq se_p
        cmp #TOK_RPAREN
        beq se_rp
        lda tmp_a & $ffff
        bne se_n
        lda cur_tok & $ffff
        cmp #TOK_COMMA
        beq se_done
        cmp #TOK_SEMI
        beq se_done
se_n:   jsr lexer_next_token
        bra se_l
se_p:   lda tmp_a & $ffff
        inc a
        sta tmp_a & $ffff
        jsr lexer_next_token
        bra se_l
se_rp:  lda tmp_a & $ffff
        beq se_err
        dec a
        sta tmp_a & $ffff
        jsr lexer_next_token
        bra se_l
se_done: clc
        rts
se_err: sec
        rts

; -------------------------------------------------------------------
; block := '{' (decl | stmt)* '}'   (decls only in the top block)
; -------------------------------------------------------------------
parse_block:
        lda cur_tok & $ffff
        cmp #TOK_LBRACE
        beq pb_1
        sec
        rts
pb_1:   jsr lexer_next_token
pb_l:   lda cur_tok & $ffff
        cmp #TOK_RBRACE
        beq pb_end
        cmp #TOK_KW_INT
        beq pb_decl
        jsr parse_stmt
        bcc pb_l
        sec
        rts
pb_decl:
        jsr parse_decl
        bcc pb_l
        sec
        rts
pb_end: jsr lexer_next_token
        clc
        rts

; decl := 'int' IDENT ('=' expr)? (',' IDENT ('=' expr)?)* ';'
parse_decl:
        jsr lexer_next_token          ; past 'int'
pd_l:   lda cur_tok & $ffff
        cmp #TOK_IDENT
        beq pd_1
        sec
        rts
pd_1:   ; local offset from fp: -2 * (local_index+1), locals follow params
        lda var_cnt & $ffff
        sec
        sbc param_cnt & $ffff
        inc a
        asl a
        eor #$FFFF
        inc a
        sta var_off_in & $ffff
        jsr add_var                 ; cur_tok_str -> slot var_cnt-1
        bcc pd_2
        jmp fail_syntax
pd_2:   lda var_cnt & $ffff
        dec a
        sta cur_slot & $ffff
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_ASSIGN
        bne pd_nx
        jsr lexer_next_token
        jsr parse_expr              ; A = init value
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        lda cur_slot & $ffff
        jsr emit_store_local
        bcc pd_nx
        jmp fail_io
pd_nx:  lda cur_tok & $ffff
        cmp #TOK_COMMA
        beq pd_c
        cmp #TOK_SEMI
        beq pd_ok
        sec
        rts
pd_c:   jsr lexer_next_token
        bra pd_l
pd_ok:  jsr lexer_next_token
        clc
        rts

; -------------------------------------------------------------------
; statements
; -------------------------------------------------------------------
parse_stmt:
        lda cur_tok & $ffff
        cmp #TOK_LBRACE
        beq ps_blk
        cmp #TOK_KW_IF
        bne s332
        jmp ps_if
s332:   cmp #TOK_KW_WHILE
        bne s333
        jmp ps_while
s333:
        cmp #TOK_KW_FOR
        bne s335
        jmp ps_for
s335:
        cmp #TOK_KW_RET
        beq ps_ret
        cmp #TOK_SEMI
        beq ps_empty
        jmp ps_expr
ps_blk: jsr parse_block
        rts
ps_empty:
        jsr lexer_next_token
        clc
        rts
ps_expr:
        jsr parse_expr
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        beq ps_exok
        sec
        rts
ps_exok:
        jsr lexer_next_token
        clc
        rts
ps_ret: jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        beq ps_rtv
        jsr parse_expr              ; A = value
        ldx #(as_tax & $ffff)
        ldy #as_tax_len
        jsr write_out
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        beq ps_rtok
        sec
        rts
ps_rtok:
        jsr lexer_next_token
        jsr emit_leave          ; leave frame (emitted code clobbers A)
        ldx #(as_txa & $ffff)
        ldy #as_txa_len
        jsr write_out
        ldx #(as_rts & $ffff)
        ldy #as_rts_len
        jsr write_out
        clc
        rts
ps_rtv:                         ; return;  (void)
        jsr lexer_next_token
        jsr emit_leave
        ldx #(as_rts & $ffff)
        ldy #as_rts_len
        jsr write_out
        clc
        rts

ps_if:  jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_LPAREN
        beq psif_1
        sec
        rts
psif_1: jsr lexer_next_token
        jsr parse_expr              ; A = cond
        lda cur_tok & $ffff
        cmp #TOK_RPAREN
        beq psif_2
        sec
        rts
psif_2: jsr lexer_next_token
        ; if (!cond) goto Lelse
        jsr emit_new_label          ; A = label id (else)
        sta lbl_else & $ffff
        sta cond_lbl & $ffff        ; emit_cond_false_jmp reads cond_lbl
        jsr emit_cond_false_jmp    ; cmp #0 / beq Lc<else>
        jsr parse_stmt
        bcs psif_err
        lda cur_tok & $ffff
        cmp #TOK_KW_ELSE
        bne psif_noelse
        jsr emit_new_label
        sta lbl_end & $ffff
        lda lbl_end & $ffff
        jsr emit_jmp
        lda lbl_else & $ffff
        jsr emit_label_here
        jsr lexer_next_token       ; past 'else'
        jsr parse_stmt
        bcs psif_err
        lda lbl_end & $ffff
        jsr emit_label_here
        clc
        rts
psif_noelse:
        lda lbl_else & $ffff
        jsr emit_label_here
        clc
        rts
psif_err:
        sec
        rts

ps_while:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_LPAREN
        beq psw_1
        sec
        rts
psw_1:  jsr emit_new_label
        sta lbl_top & $ffff
        jsr emit_label_here
        jsr lexer_next_token
        jsr parse_expr              ; A = cond
        lda cur_tok & $ffff
        cmp #TOK_RPAREN
        beq psw_2
        sec
        rts
psw_2:  jsr emit_new_label
        sta lbl_end & $ffff
        sta cond_lbl & $ffff        ; emit_cond_false_jmp reads cond_lbl
        jsr emit_cond_false_jmp
        jsr lexer_next_token
        jsr parse_stmt
        bcs psw_err
        lda lbl_top & $ffff
        jsr emit_jmp
        lda lbl_end & $ffff
        jsr emit_label_here
        clc
        rts
psw_err:
        sec
        rts

ps_for: jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_LPAREN
        beq psf_1
        sec
        rts
psf_1: jsr lexer_next_token
        ; init
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        beq psf_init_done
        jsr parse_expr
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        beq psf_init_done
        sec
        rts
psf_init_done:
        jsr lexer_next_token       ; past first ';'
        jsr emit_new_label
        sta lbl_top & $ffff
        jsr emit_label_here
        ; cond (empty cond = always true)
        jsr emit_new_label
        sta lbl_end & $ffff
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        beq psf_cond_done
        jsr parse_expr
        lda lbl_end & $ffff
        sta cond_lbl & $ffff
        jsr emit_cond_false_jmp
psf_cond_done:
        ; incr: save token position (cur = second ';', src_pos = incr start)
        lda src_pos & $ffff
        sta incr_pos & $ffff
        jsr lexer_next_token       ; past second ';'
        jsr skip_expr_to_rparen
        lda cur_tok & $ffff
        cmp #TOK_RPAREN
        bne psf_err
        jsr lexer_next_token
        jsr parse_stmt
        bcs psf_err
        ; save post-body lexer state so the incr re-parse doesn't
        ; leave cur_tok sitting on the body again (double emission)
        lda src_pos & $ffff
        sta save_pos & $ffff
        lda cur_tok & $ffff
        sta save_tok & $ffff
        ldy #0
psf_scp: lda cur_tok_str & $ffff,y
        sta save_str & $ffff,y
        beq psf_sdn
        iny
        bra psf_scp
psf_sdn:
        lda incr_pos & $ffff
        sta src_pos & $ffff
        stz pb_valid & $ffff
        jsr lexer_next_token
        jsr parse_expr
        lda cur_tok & $ffff
        cmp #TOK_RPAREN
        bne psf_err
        lda save_pos & $ffff
        sta src_pos & $ffff
        lda save_tok & $ffff
        sta cur_tok & $ffff
        ldy #0
psf_rcp: lda save_str & $ffff,y
        sta cur_tok_str & $ffff,y
        beq psf_rdn
        iny
        bra psf_rcp
psf_rdn:
        lda lbl_top & $ffff
        jsr emit_jmp
        lda lbl_end & $ffff
        jsr emit_label_here
        clc
        rts
psf_err:
        sec
        rts

; skip_expr_to_rparen: advance tokens until ')' at depth 0 (leaves cur=')')
skip_expr_to_rparen:
        stz tmp_a & $ffff
ser_l:  lda cur_tok & $ffff
        cmp #TOK_EOF
        beq ser_err
        cmp #TOK_LPAREN
        beq ser_p
        cmp #TOK_RPAREN
        beq ser_done
        jsr lexer_next_token
        bra ser_l
ser_p:  lda tmp_a & $ffff
        inc a
        sta tmp_a & $ffff
        jsr lexer_next_token
        bra ser_l
ser_done:
        clc
        rts
ser_err:
        sec
        rts

; relex_at_incr: reset lexer position to incr_pos and fetch the token there
relex_at_incr:
        lda incr_pos & $ffff
        sta src_pos & $ffff
        jmp lexer_next_token

; -------------------------------------------------------------------
; expressions: runtime value left in A. parse_expr := parse_assign
; -------------------------------------------------------------------
parse_expr:
parse_assign:
        lda cur_tok & $ffff
        cmp #TOK_IDENT
        bne pa_or
        ; save LHS name to var_name_sv (pushback pb_str may be clobbered
        ; by nested lexer_save calls while parsing the rhs)
        ldy #0
pa_sv:  lda cur_tok_str & $ffff,y
        and #$00FF
        sta var_name_sv & $ffff,y
        beq pa_svd
        iny
        cpy #31
        bcc pa_sv
        stz var_name_sv+31 & $ffff
pa_svd:
        jsr lexer_save
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_ASSIGN
        bne pa_or2
        ; protect var_name_sv across the rhs parse (expr stack is balanced
        ; when parse_assign returns, so the 32 bytes sit on top)
        ldy #31
pa_psh: lda var_name_sv & $ffff,y
        and #$00FF
        pha
        dey
        bpl pa_psh
        jsr lexer_next_token          ; past '='
        jsr parse_assign              ; A = value
        ldy #0
pa_pop: pla
        sta var_name_sv & $ffff,y
        iny
        cpy #32
        bne pa_pop
        jsr emit_store_var_pb
        bcc pa_ok
        jmp fail_io
pa_or2: jsr lexer_restore
pa_or:  jmp parse_lor
pa_ok:  clc
        rts

parse_lor:
        jsr parse_land
pl_l:   lda cur_tok & $ffff
        cmp #TOK_LOR
        bne pl_done
        jsr lexer_next_token
        jsr emit_new_label
        sta x_end & $ffff
        jsr emit_new_label
        sta x_else & $ffff
        ldx #(as_cmp0 & $ffff)
        ldy #as_cmp0_len
        jsr write_out
        lda x_else & $ffff
        jsr emit_bne_id
        jsr parse_land
        ldx #(as_cmp0 & $ffff)
        ldy #as_cmp0_len
        jsr write_out
        lda x_else & $ffff
        jsr emit_bne_id
        ldx #(as_lda0 & $ffff)
        ldy #as_lda0_len
        jsr write_out
        lda x_end & $ffff
        jsr emit_jmp
        lda x_else & $ffff
        jsr emit_label_here
        ldx #(as_lda1 & $ffff)
        ldy #as_lda1_len
        jsr write_out
        lda x_end & $ffff
        jsr emit_label_here
        jmp pl_l
pl_done:
        rts

parse_land:
        jsr parse_bitor
pla_l:  lda cur_tok & $ffff
        cmp #TOK_LAND
        bne pla_done
        jsr lexer_next_token
        jsr emit_new_label
        sta x_end & $ffff
        jsr emit_new_label
        sta x_else & $ffff
        ldx #(as_cmp0 & $ffff)
        ldy #as_cmp0_len
        jsr write_out
        lda x_else & $ffff
        jsr emit_beq_id
        jsr parse_bitor
        ldx #(as_cmp0 & $ffff)
        ldy #as_cmp0_len
        jsr write_out
        lda x_else & $ffff
        jsr emit_beq_id
        ldx #(as_lda1 & $ffff)
        ldy #as_lda1_len
        jsr write_out
        lda x_end & $ffff
        jsr emit_jmp
        lda x_else & $ffff
        jsr emit_label_here
        ldx #(as_lda0 & $ffff)
        ldy #as_lda0_len
        jsr write_out
        lda x_end & $ffff
        jsr emit_label_here
        jmp pla_l
pla_done:
        rts

parse_bitor:
        jsr parse_bitxor
pbo_l:  lda cur_tok & $ffff
        cmp #TOK_OR
        bne pbo_done
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        jsr lexer_next_token
        jsr parse_bitxor
        jsr emit_plx
        ldx #(as_stx_tmp & $ffff)
        ldy #as_stx_tmp_len
        jsr write_out
        ldx #(as_ora_mem & $ffff)
        ldy #as_ora_mem_len
        jsr write_out
        jmp pbo_l
pbo_done:
        rts

parse_bitxor:
        jsr parse_bitand
pbx_l:  lda cur_tok & $ffff
        cmp #TOK_XOR
        bne pbx_done
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        jsr lexer_next_token
        jsr parse_bitand
        jsr emit_plx
        ldx #(as_stx_tmp & $ffff)
        ldy #as_stx_tmp_len
        jsr write_out
        ldx #(as_eor_mem & $ffff)
        ldy #as_eor_mem_len
        jsr write_out
        jmp pbx_l
pbx_done:
        rts

parse_bitand:
        jsr parse_eq
pba_l:  lda cur_tok & $ffff
        cmp #TOK_AND
        bne pba_done
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        jsr lexer_next_token
        jsr parse_eq
        jsr emit_plx
        ldx #(as_stx_tmp & $ffff)
        ldy #as_stx_tmp_len
        jsr write_out
        ldx #(as_and_mem & $ffff)
        ldy #as_and_mem_len
        jsr write_out
        jmp pba_l
pba_done:
        rts

parse_eq:
        jsr parse_rel
peq_l:  lda cur_tok & $ffff
        cmp #TOK_EQ
        beq peq_op
        cmp #TOK_NE
        bne peq_done
peq_op: pha
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        jsr lexer_next_token
        jsr parse_rel
        jsr emit_plx
        pla
        jsr emit_rel_op
        jmp peq_l
peq_done:
        rts

parse_rel:
        jsr parse_shift
prl_l:  lda cur_tok & $ffff
        cmp #TOK_LT
        beq prl_op
        cmp #TOK_LE
        beq prl_op
        cmp #TOK_GT
        beq prl_op
        cmp #TOK_GE
        bne prl_done
prl_op: pha
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        jsr lexer_next_token
        jsr parse_shift
        jsr emit_plx
        pla
        jsr emit_rel_op
        jmp prl_l
prl_done:
        rts

parse_shift:
        jsr parse_add
psh_l:  lda cur_tok & $ffff
        cmp #TOK_SHL
        beq psh_op
        cmp #TOK_SHR
        beq psh_op
        bne psh_done
psh_op: pha
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        jsr lexer_next_token
        jsr parse_add
        jsr emit_plx
        pla
        cmp #TOK_SHL
        bne psh_shr
        ldx #(as_jsr_shl & $ffff)
        ldy #as_jsr_shl_len
        jsr write_out
        jmp psh_l
psh_shr:
        ldx #(as_jsr_shr & $ffff)
        ldy #as_jsr_shr_len
        jsr write_out
        jmp psh_l
psh_done:
        rts

parse_add:
        jsr parse_mul
pad_l:  lda cur_tok & $ffff
        cmp #TOK_PLUS
        beq pad_op
        cmp #TOK_MINUS
        beq pad_op
        bne pad_done
pad_op: pha
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        jsr lexer_next_token
        jsr parse_mul
        jsr emit_plx
        pla
        cmp #TOK_PLUS
        bne pad_sub
        ldx #(as_stx_tmp & $ffff)
        ldy #as_stx_tmp_len
        jsr write_out
        ldx #(as_clc & $ffff)
        ldy #as_clc_len
        jsr write_out
        ldx #(as_adc_mem & $ffff)
        ldy #as_adc_mem_len
        jsr write_out
        jmp pad_l
pad_sub:
        ldx #(as_stx_tmp & $ffff)
        ldy #as_stx_tmp_len
        jsr write_out
        ldx #(as_sec & $ffff)
        ldy #as_sec_len
        jsr write_out
        ldx #(as_sbc_mem & $ffff)
        ldy #as_sbc_mem_len
        jsr write_out
        ldx #(as_eor_ffff & $ffff)
        ldy #as_eor_ffff_len
        jsr write_out
        ldx #(as_inc & $ffff)
        ldy #as_inc_len
        jsr write_out
        jmp pad_l
pad_done:
        rts

parse_mul:
        jsr parse_unary
pmu_l:  lda cur_tok & $ffff
        cmp #TOK_STAR
        beq pmu_op
        cmp #TOK_SLASH
        beq pmu_op
        cmp #TOK_PCT
        bne pmu_done
pmu_op: pha
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        jsr lexer_next_token
        jsr parse_unary
        jsr emit_plx
        pla
        cmp #TOK_STAR
        bne pmu_nmul
        ldx #(as_jsr_mul & $ffff)
        ldy #as_jsr_mul_len
        jsr write_out
        jmp pmu_l
pmu_nmul:
        cmp #TOK_SLASH
        bne pmu_pct
        ldx #(as_jsr_div & $ffff)
        ldy #as_jsr_div_len
        jsr write_out
        jmp pmu_l
pmu_pct:
        ldx #(as_jsr_div & $ffff)
        ldy #as_jsr_div_len
        jsr write_out
        ldx #(as_lda_rem & $ffff)
        ldy #as_lda_rem_len
        jsr write_out
        jmp pmu_l
pmu_done:
        rts

parse_unary:
        lda cur_tok & $ffff
        cmp #TOK_MINUS
        beq pu_neg
        cmp #TOK_TILDE
        beq pu_not
        cmp #TOK_BANG
        beq pu_bang
        cmp #TOK_INC
        beq pu_incdec
        cmp #TOK_DEC
        beq pu_incdec
        jmp parse_primary
pu_neg: jsr lexer_next_token
        jsr parse_unary
        ldx #(as_eor_ffff & $ffff)
        ldy #as_eor_ffff_len
        jsr write_out
        ldx #(as_inc & $ffff)
        ldy #as_inc_len
        jsr write_out
        rts
pu_not: jsr lexer_next_token
        jsr parse_unary
        ldx #(as_eor_ffff & $ffff)
        ldy #as_eor_ffff_len
        jsr write_out
        rts
pu_bang:
        jsr lexer_next_token
        jsr parse_unary
        jsr emit_logical_not
        rts
pu_incdec:
        lda cur_tok & $ffff
        sta tmp_a & $ffff
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_IDENT
        bne puid_err
        jsr add_var_lookup
        bcc puid_1
puid_err:
        jmp fail_syntax
puid_1: sta cur_slot & $ffff
        jsr lexer_next_token
        lda cur_slot & $ffff
        jsr emit_load_local
        lda tmp_a & $ffff
        cmp #TOK_INC
        beq puid_inc
        ldx #(as_dec & $ffff)
        ldy #as_dec_len
        jsr write_out
        jmp puid_st
puid_inc:
        ldx #(as_inc & $ffff)
        ldy #as_inc_len
        jsr write_out
puid_st:
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        lda cur_slot & $ffff
        jsr emit_store_local
        clc
        rts

parse_primary:
        lda cur_tok & $ffff
        cmp #TOK_INT
        beq pp_int
        cmp #TOK_IDENT
        bne ppv_n
        jmp pp_var
ppv_n:  cmp #TOK_LPAREN
        bne ppp_n
        jmp pp_par
ppp_n:  jmp fail_syntax
pp_int: lda num_val & $ffff
        pha
        jsr lexer_next_token
        ldx #(as_lda_pre & $ffff)
        ldy #as_lda_pre_len
        jsr write_out
        pla
        jsr emit_hex16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jsr write_out
        rts
pp_var: ; save ident name in var_name_sv (NOT the pushback: an enclosing
        ; assignment reads pb_str in emit_store_var_pb)
        ldy #0
ppv_sv: lda cur_tok_str & $ffff,y
        and #$00FF
        sta var_name_sv & $ffff,y
        beq ppv_svd
        iny
        cpy #31
        bcc ppv_sv
        stz var_name_sv+31 & $ffff
ppv_svd:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_LPAREN
        bne ppv_nc
        jmp pp_call
ppv_nc: ; plain variable: restore name into cur_tok_str and look up
        ldy #0
ppv_rs: lda var_name_sv & $ffff,y
        and #$00FF
        sta cur_tok_str & $ffff,y
        beq ppv_rsd
        iny
        cpy #31
        bcc ppv_rs
ppv_rsd:
        jsr add_var_lookup
        bcc ppv_1
        jmp fail_syntax
ppv_1: sta cur_slot & $ffff
        lda cur_slot & $ffff
        jsr emit_load_local      ; cur already = token after the ident
        rts
pp_call:
        ; function call: save name at call_names[call_depth*32]
        lda call_depth & $ffff
        cmp #8
        bcc ppc_dok
        jmp fail_syntax
ppc_dok:
        asl a
        asl a
        asl a
        asl a
        asl a                   ; *32
        clc
        adc #(call_names & $ffff)
        sta tmp_a & $ffff
        ldy #0
        sep #$20
ppc_cp: lda var_name_sv & $ffff,y
        sta (tmp_a & $ffff),y
        beq ppc_cpd
        iny
        bra ppc_cp
ppc_cpd:
        rep #$30
        inc call_depth & $ffff
        jsr parse_call_args
        bcs ppc_err
        dec call_depth & $ffff
        ldx #(as_jsr_pre & $ffff)
        ldy #as_jsr_pre_len
        jsr write_out
        lda call_depth & $ffff
        asl a
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(call_names & $ffff)
        tax
        jsr emit_strz
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jsr write_out
        ; caller cleans args: tax / tsc / clc / adc #(2*nargs) / tcs / txa
        ldx #(as_tax & $ffff)
        ldy #as_tax_len
        jsr write_out
        ldx #(as_tsc & $ffff)
        ldy #as_tsc_len
        jsr write_out
        ldx #(as_clc & $ffff)
        ldy #as_clc_len
        jsr write_out
        ldx #(as_adc & $ffff)
        ldy #as_adc_len
        jsr write_out
        lda nargs & $ffff
        asl a
        jsr emit_hex16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jsr write_out
        ldx #(as_tcs & $ffff)
        ldy #as_tcs_len
        jsr write_out
        ldx #(as_txa & $ffff)
        ldy #as_txa_len
        jsr write_out
        clc
        rts
ppc_err:
        jmp fail_syntax

; parse_call_args: cur = '(' ; evaluates args left-to-right, pha each,
; sets nargs, leaves cur past ')'
parse_call_args:
        jsr lexer_next_token
        stz nargs & $ffff
        lda cur_tok & $ffff
        cmp #TOK_RPAREN
        beq pca_done
pca_l:  jsr parse_expr
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        inc nargs & $ffff
        lda cur_tok & $ffff
        cmp #TOK_COMMA
        beq pca_c
        cmp #TOK_RPAREN
        beq pca_done
        sec
        rts
pca_c:  jsr lexer_next_token
        bra pca_l
pca_done:
        jsr lexer_next_token
        clc
        rts
pp_par: jsr lexer_next_token
        jsr parse_expr
        lda cur_tok & $ffff
        cmp #TOK_RPAREN
        bne ppp_err
        jsr lexer_next_token
        rts
ppp_err:
        jmp fail_syntax

; --- small emit helpers for the expression parser ---
emit_plx:
        ldx #(as_plx & $ffff)
        ldy #as_plx_len
        jmp write_out

emit_beq_id:                    ; A = label id
        pha
        ldx #(as_beq_pre & $ffff)
        ldy #as_beq_pre_len
        jsr write_out
        pla
        jsr emit_dec16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jmp write_out

emit_bne_id:                    ; A = label id
        pha
        ldx #(as_bne_pre & $ffff)
        ldy #as_bne_pre_len
        jsr write_out
        pla
        jsr emit_dec16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jmp write_out

emit_bmi_id:                    ; A = label id
        pha
        ldx #(as_bmi_pre & $ffff)
        ldy #as_bmi_pre_len
        jsr write_out
        pla
        jsr emit_dec16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jmp write_out

emit_bpl_id:                    ; A = label id
        pha
        ldx #(as_bpl_pre & $ffff)
        ldy #as_bpl_pre_len
        jsr write_out
        pla
        jsr emit_dec16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jmp write_out

; emit_rel_op: A = op token (EQ/NE/LT/LE/GT/GE); runtime X=lhs, A=rhs
emit_rel_op:
        pha
        ldx #(as_stx_tmp & $ffff)
        ldy #as_stx_tmp_len
        jsr write_out
        ldx #(as_sec & $ffff)
        ldy #as_sec_len
        jsr write_out
        ldx #(as_sbc_mem & $ffff)
        ldy #as_sbc_mem_len
        jsr write_out
        jsr emit_new_label
        sta x_end & $ffff
        jsr emit_new_label
        sta x_else & $ffff
        jsr emit_new_label
        sta x_no & $ffff
        pla
        ; A = rhs - lhs on entry. Branch to x_else (true) on the exact truth
        ; condition, to x_no (false) otherwise; fall-through lands on x_no.
        cmp #TOK_EQ
        beq ero_eq
        cmp #TOK_NE
        beq ero_ne
        cmp #TOK_LT
        beq ero_lt
        cmp #TOK_LE
        beq ero_le
        cmp #TOK_GT
        beq ero_gt
        ; GE: A <= 0  <=>  N=1 or Z=1
        lda x_else & $ffff
        jsr emit_bmi_id
        lda x_else & $ffff
        jsr emit_beq_id
        jmp ero_tail
ero_eq: lda x_else & $ffff
        jsr emit_beq_id
        jmp ero_tail
ero_ne: lda x_else & $ffff
        jsr emit_bne_id
        jmp ero_tail
ero_lt: ; A > 0  <=>  N=0 and Z=0
        lda x_no & $ffff
        jsr emit_bmi_id
        lda x_no & $ffff
        jsr emit_beq_id
        lda x_else & $ffff
        jsr emit_bpl_id
        jmp ero_tail
ero_le: ; A >= 0  <=>  N=0
        lda x_no & $ffff
        jsr emit_bmi_id
        lda x_else & $ffff
        jsr emit_bpl_id
        jmp ero_tail
ero_gt: ; A < 0  <=>  N=1
        lda x_else & $ffff
        jsr emit_bmi_id
        jmp ero_tail
ero_tail:
        lda x_no & $ffff
        jsr emit_label_here       ; fall-through false lands here
        ldx #(as_lda0 & $ffff)
        ldy #as_lda0_len
        jsr write_out
        lda x_end & $ffff
        jsr emit_jmp
        lda x_else & $ffff
        jsr emit_label_here
        ldx #(as_lda1 & $ffff)
        ldy #as_lda1_len
        jsr write_out
        lda x_end & $ffff
        jsr emit_label_here
        rts

; -------------------------------------------------------------------
; symbol table (locals): name -> slot index
; -------------------------------------------------------------------
add_var:                        ; cur_tok_str = name; returns C=1 if duplicate/full
        lda var_cnt & $ffff
        cmp #MAX_VARS
        bcs av_full
        jsr add_var_lookup
        bcc av_dup
        lda var_cnt & $ffff
        asl a
        asl a
        asl a
        asl a               ; var_cnt * VAR_LEN
        clc
        adc #(var_names & $ffff)
        sta tmp_a & $ffff
        ldy #0
        sep #$20
av_cp:  lda cur_tok_str & $ffff,y
        beq av_cpd
        sta (tmp_a & $ffff),y
        iny
        cpy #VAR_LEN-1
        bcc av_cp
        lda #0
        sta (tmp_a & $ffff),y
        bra av_ok
av_cpd: lda #0
        sta (tmp_a & $ffff),y
av_ok:  rep #$30
        pha
        lda var_cnt & $ffff
        asl a
        clc
        adc #(var_offs & $ffff)
        sta tmp_b & $ffff
        ldy #0
        lda var_off_in & $ffff
        sta (tmp_b & $ffff),y
        pla
        inc var_cnt & $ffff
        clc
        rts
av_dup: sec
        rts
av_full:
        sec
        rts

add_var_lookup:                 ; cur_tok_str = name -> A = slot, C=1 if unknown
        lda #0
        sta var_idx & $ffff
avl_l:  lda var_idx & $ffff
        cmp var_cnt & $ffff
        bcs avl_no
        ; compare name
        ldy var_idx & $ffff
        tya
        asl a
        asl a
        asl a
        asl a               ; idx*16
        clc
        adc #(var_names & $ffff)
        sta tmp_a & $ffff
        ldy #0
        sep #$20
avl_cm: lda (tmp_a & $ffff),y
        beq avl_cend
        cmp cur_tok_str & $ffff,y
        bne avl_next
        iny
        bra avl_cm
avl_cend:
        lda cur_tok_str & $ffff,y
        bne avl_next
        rep #$30
        lda var_idx & $ffff
        clc
        rts
avl_next:
        rep #$30
        lda var_idx & $ffff
        inc a
        sta var_idx & $ffff
        bra avl_l
avl_no: rep #$30
        sec
        rts

; -------------------------------------------------------------------
; lexer (with one-token pushback for assignment lookahead)
; -------------------------------------------------------------------
lexer_save:                     ; push current token
        lda cur_tok & $ffff
        sta pb_tok & $ffff
        lda src_pos & $ffff
        sta pb_pos & $ffff
        ldy #0
ls_cp:  lda cur_tok_str & $ffff,y
        sta pb_str & $ffff,y
        beq ls_cpd
        iny
        bra ls_cp
ls_cpd: lda #1
        sta pb_valid & $ffff
        rts

lexer_restore:
        lda pb_tok & $ffff
        sta cur_tok & $ffff
        lda pb_pos & $ffff
        sta src_pos & $ffff
        ldy #0
lr_cp:  lda pb_str & $ffff,y
        sta cur_tok_str & $ffff,y
        beq lr_done
        iny
        bra lr_cp
lr_done: stz pb_valid & $ffff
        rts

lexer_next_token:
lnt_ws: jsr l_peek_ch
        bcs lnt_eof
        cmp #$0021
        bcs lnt_d
        inc src_pos & $ffff
        bra lnt_ws
lnt_eof: lda #TOK_EOF
        sta cur_tok & $ffff
        clc
        rts
lnt_d:  cmp #$002F              ; '/'
        bne lnt_c25
        jmp lnt_slash
lnt_c25: cmp #$0025             ; '%'
        bne lnt_c7b
        lda #TOK_PCT
        jmp lnt_set
lnt_c7b: cmp #$007B             ; '{'
        bne lnt_c7d
        lda #TOK_LBRACE
        jmp lnt_set
lnt_c7d: cmp #$007D             ; '}'
        bne lnt_c28
        lda #TOK_RBRACE
        jmp lnt_set
lnt_c28: cmp #$0028             ; '('
        bne lnt_c29
        lda #TOK_LPAREN
        jmp lnt_set
lnt_c29: cmp #$0029             ; ')'
        bne lnt_c3b
        lda #TOK_RPAREN
        jmp lnt_set
lnt_c3b: cmp #$003B             ; ';'
        bne lnt_c2c
        lda #TOK_SEMI
        jmp lnt_set
lnt_c2c: cmp #$002C             ; ','
        bne lnt_c3d
        lda #TOK_COMMA
        jmp lnt_set
lnt_c3d: cmp #$003D             ; '='
        bne lnt_c21
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_as
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$003D              ; '=='
        bne s1005
        jmp lnt_eq
s1005:
lnt_as: lda #TOK_ASSIGN
        jmp lnt_set
lnt_c21: cmp #$0021             ; '!'
        bne lnt_c3c
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_bang
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$003D
        bne s1021
        jmp lnt_ne
s1021:
lnt_bang:
        lda #TOK_BANG
        jmp lnt_set
lnt_c3c: cmp #$003C             ; '<'
        bne lnt_c3e
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_lt
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$003D
        bne s1038
        jmp lnt_le
s1038:
        cmp #$003C
        bne s1040
        jmp lnt_shl
s1040:
lnt_lt:  lda #TOK_LT
        jmp lnt_set
lnt_c3e: cmp #$003E             ; '>'
        bne lnt_c26
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_gt
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$003D
        bne s1056
        jmp lnt_ge
s1056:
        cmp #$003E
        bne s1058
        jmp lnt_shr
s1058:
lnt_gt:  lda #TOK_GT
        jmp lnt_set
lnt_c26: cmp #$0026             ; '&'
        bne lnt_c7c
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_and
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$0026
        bne s1074
        jmp lnt_land
s1074:
lnt_and: lda #TOK_AND
        jmp lnt_set
lnt_c7c: cmp #$007C             ; '|'
        bne lnt_c2b
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_or
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$007C
        bne s1090
        jmp lnt_lor
s1090:
lnt_or:  lda #TOK_OR
        jmp lnt_set
lnt_c2b: cmp #$002B             ; '+'
        bne lnt_c2d
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_plus
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$002B
        bne s1106
        jmp lnt_inc
s1106:
lnt_plus:
        lda #TOK_PLUS
        jmp lnt_set
lnt_c2d: cmp #$002D             ; '-'
        bne lnt_c2a
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_minus
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$002D
        bne s1123
        jmp lnt_dec
s1123:
lnt_minus:
        lda #TOK_MINUS
        jmp lnt_set
lnt_c2a: cmp #$002A             ; '*'
        bne lnt_c2f
        lda #TOK_STAR
        jmp lnt_set
lnt_c2f: cmp #$005E             ; '^'
        bne lnt_c7e
        lda #TOK_XOR
        jmp lnt_set
lnt_c7e: cmp #$007E             ; '~'
        bne lnt_cnum
        lda #TOK_TILDE
        jmp lnt_set
lnt_cnum:
        cmp #$0030
        bcc lnt_id
        cmp #$003A
        bcs lnt_id
        jmp lnt_num
lnt_id: jsr l_is_ident_start
        bcc lnt_bad
        jmp lnt_ident
lnt_bad: jmp fail_syntax
lnt_eq: inc src_pos & $ffff
        lda #TOK_EQ
        bra lnt_set2
lnt_ne: inc src_pos & $ffff
        lda #TOK_NE
        bra lnt_set2
lnt_le: inc src_pos & $ffff
        lda #TOK_LE
        bra lnt_set2
lnt_ge: inc src_pos & $ffff
        lda #TOK_GE
        bra lnt_set2
lnt_shl: inc src_pos & $ffff
        lda #TOK_SHL
        bra lnt_set2
lnt_shr: inc src_pos & $ffff
        lda #TOK_SHR
        bra lnt_set2
lnt_land: inc src_pos & $ffff
        lda #TOK_LAND
        bra lnt_set2
lnt_lor: inc src_pos & $ffff
        lda #TOK_LOR
        bra lnt_set2
lnt_inc: inc src_pos & $ffff
        lda #TOK_INC
        bra lnt_set2
lnt_dec: inc src_pos & $ffff
        lda #TOK_DEC
lnt_set2:
        sta cur_tok & $ffff
        inc src_pos & $ffff
        clc
        rts
lnt_set: sta cur_tok & $ffff
        inc src_pos & $ffff
        clc
        rts
lnt_slash:
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_sl_tok
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$002F
        bne lnt_sl_tok
        inc src_pos & $ffff
        inc src_pos & $ffff
lnt_cmt: jsr l_peek_ch
        bcc lnt_cmt_c
        jmp lnt_eof
lnt_cmt_c:
        cmp #$000A
        beq lnt_cmt_e
        inc src_pos & $ffff
        bra lnt_cmt
lnt_cmt_e:
        jmp lnt_ws
lnt_sl_tok:
        lda #TOK_SLASH
        sta cur_tok & $ffff
        inc src_pos & $ffff
        clc
        rts

lnt_num: jsr l_peek_ch
        cmp #$0030
        bne lnt_decn
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_decn
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$0078
        beq lnt_hex
        cmp #$0058
        beq lnt_hex
lnt_decn: stz num_val & $ffff
lnt_dl: jsr l_peek_ch
        bcs lnt_tok_int
        cmp #$0030
        bcc lnt_tok_int
        cmp #$003A
        bcs lnt_tok_int
        and #$000F
        sta tmp_a & $ffff
        lda num_val & $ffff
        asl a
        asl a
        asl a
        sta tmp_b & $ffff
        lda num_val & $ffff
        asl a
        clc
        adc tmp_b & $ffff
        clc
        adc tmp_a & $ffff
        sta num_val & $ffff
        inc src_pos & $ffff
        bra lnt_dl
lnt_hex: inc src_pos & $ffff
        inc src_pos & $ffff
        stz num_val & $ffff
lnt_hl: jsr l_peek_ch
        bcs lnt_tok_int
        jsr hex_digit
        bcc lnt_tok_int
        sta tmp_a & $ffff
        lda num_val & $ffff
        asl a
        asl a
        asl a
        asl a
        clc
        adc tmp_a & $ffff
        sta num_val & $ffff
        inc src_pos & $ffff
        bra lnt_hl
lnt_tok_int:
        lda #TOK_INT
        sta cur_tok & $ffff
        clc
        rts

hex_digit:
        cmp #$0030
        bcc hx_no
        cmp #$003A
        bcc hx_9
        cmp #$0041
        bcc hx_no
        cmp #$0047
        bcc hx_A
        cmp #$0061
        bcc hx_no
        cmp #$0067
        bcc hx_a
hx_no:  clc
        rts
hx_9:   sec
        sbc #$0030
        rts
hx_A:   sec
        sbc #$0037
        rts
hx_a:   sec
        sbc #$0057
        rts

lnt_ident:
        stz cur_tok_len & $ffff
li_l:   jsr l_peek_ch
        bcs li_done
        sta tmp_a & $ffff
        jsr l_is_ident_char
        bcc li_done
        lda cur_tok_len & $ffff
        cmp #32
        bcs li_done
        lda tmp_a & $ffff
        ldx cur_tok_len & $ffff
        sep #$20
        sta cur_tok_str & $ffff,x
        rep #$30
        inc cur_tok_len & $ffff
        inc src_pos & $ffff
        bra li_l
li_done: ldx cur_tok_len & $ffff
        sep #$20
        stz cur_tok_str & $ffff,x
        rep #$30
        jsr kw_match
        sta cur_tok & $ffff
        clc
        rts

kw_match:
        ldx #(kw_int & $ffff)
        jsr str_eq
        bcs kw_i
        ldx #(kw_void & $ffff)
        jsr str_eq
        bcs kw_v
        ldx #(kw_return & $ffff)
        jsr str_eq
        bcs kw_r
        ldx #(kw_if & $ffff)
        jsr str_eq
        bcs kwt_if
        ldx #(kw_else & $ffff)
        jsr str_eq
        bcs kw_e
        ldx #(kw_while & $ffff)
        jsr str_eq
        bcs kw_w
        ldx #(kw_for & $ffff)
        jsr str_eq
        bcs kw_f
        lda #TOK_IDENT
        rts
kw_i:   lda #TOK_KW_INT
        rts
kw_v:   lda #TOK_KW_VOID
        rts
kw_r:   lda #TOK_KW_RET
        rts
kwt_if: lda #TOK_KW_IF
        rts
kw_e:   lda #TOK_KW_ELSE
        rts
kw_w:   lda #TOK_KW_WHILE
        rts
kw_f:   lda #TOK_KW_FOR
        rts

str_eq:
        stx tmp_a & $ffff
        ldy #0
        sep #$20
se_l2:  lda (tmp_a & $ffff),y
        beq se_end
        cmp cur_tok_str & $ffff,y
        bne se_no
        iny
        bra se_l2
se_end: lda cur_tok_str & $ffff,y
        beq se_yes
se_no:  rep #$30
        clc
        rts
se_yes: rep #$30
        sec
        rts

l_peek_ch:
        lda src_pos & $ffff
        cmp src_len & $ffff
        bcs lpc_eof
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        clc
        rts
lpc_eof:
        sec
        rts

l_is_ident_start:
        cmp #$005F
        beq liis_y
        bcc liis_chk_d
        cmp #$0041
        bcc liis_no
        cmp #$005B
        bcc liis_y
        cmp #$0061
        bcc liis_no
        cmp #$007B
        bcc liis_y
liis_no: clc
        rts
liis_chk_d:
        cmp #$0030
        bcc liis_no
        cmp #$003A
        bcc liis_y
        jmp liis_no
liis_y: sec
        rts

l_is_ident_char:
        jsr l_is_ident_start
        rts

; -------------------------------------------------------------------
; I/O + emit helpers
; -------------------------------------------------------------------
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
ra_ok:  clc
        rts
ra_err: sec
        rts

write_out:                      ; X = buf, Y = len -> fd 1
        lda #1
        cop #IO_WRITE
        rts

write_err:                      ; X = buf, Y = len -> fd 2
        lda #2
        cop #IO_WRITE
        rts

emit_str:                       ; X = ptr, Y = len
        jmp write_out

emit_strz:                      ; X = NUL-terminated string
        stx tmp_a & $ffff
        ldy #0
esz_l:  lda (tmp_a & $ffff),y
        and #$00FF
        beq esz_d
        iny
        bra esz_l
esz_d:  ldx tmp_a & $ffff
        jmp write_out

emit_ch:                        ; A = char
        pha
        sep #$20
        sta chbuf & $ffff
        rep #$30
        ldx #(chbuf & $ffff)
        ldy #1
        jsr write_out
        pla
        rts

emit_hex16:                     ; A = u16 -> 4 hex digits
        sta tmp_a & $ffff
        ldx #0
        lda tmp_a & $ffff
        xba
        lsr a
        lsr a
        lsr a
        lsr a
        jsr eh_nib
        lda tmp_a & $ffff
        xba
        and #$000F
        jsr eh_nib
        lda tmp_a & $ffff
        lsr a
        lsr a
        lsr a
        lsr a
        jsr eh_nib
        lda tmp_a & $ffff
        and #$000F
        jsr eh_nib
        ldx #(hex_buf & $ffff)
        ldy #4
        jmp write_out
eh_nib:
        and #$000F
        cmp #10
        bcc eh_d
        clc
        adc #55
        bra eh_s
eh_d:  clc
        adc #48
eh_s:  sep #$20
        sta hex_buf & $ffff,x
        rep #$30
        inx
        rts

emit_dec16:                     ; A = u16 -> decimal digits
        sta tmp_a & $ffff
        stz tmp_ov & $ffff
        ldy #0
ed_dl:  lda ed_divs & $ffff,y
        sta tmp_b & $ffff
        stz tmp_r & $ffff
ed_l:   lda tmp_a & $ffff
        sec
        sbc tmp_b & $ffff
        bcc ed_dn
        sta tmp_a & $ffff
        inc tmp_r & $ffff
        bra ed_l
ed_dn:  lda tmp_b & $ffff
        cmp #1
        beq ed_em
        lda tmp_r & $ffff
        ora tmp_ov & $ffff
        beq ed_z
ed_em:  lda tmp_r & $ffff
        clc
        adc #$0030
        phy                     ; emit_ch clobbers Y (the divisor index)
        jsr emit_ch
        ply
        lda #1
        sta tmp_ov & $ffff
ed_z:   iny
        iny
        cpy #10
        bne ed_dl
        rts

; -------------------------------------------------------------------
; emitted-code fragments
; -------------------------------------------------------------------
emit_file_header:               ; once per file: hdr1..hdr4
        ldx #(hdr1 & $ffff)
        ldy #hdr1_len
        jsr write_out
        ldx #(hdr2 & $ffff)
        ldy #hdr2_len
        jsr write_out
        ldx #(hdr3 & $ffff)
        ldy #hdr3_len
        jsr write_out
        ldx #(hdr4 & $ffff)
        ldy #hdr4_len
        jsr write_out
        clc
        rts

emit_fn_header:                 ; per function: .global _name / _name:
        ldx #(hdr5 & $ffff)
        ldy #hdr5_len
        jsr write_out
        ldx #(fn_name & $ffff)
        jsr emit_strz
        ldx #(hdr6 & $ffff)
        ldy #hdr6_len
        jsr write_out
        ldx #(fn_name & $ffff)
        jsr emit_strz
        ldx #(hdr7 & $ffff)
        ldy #hdr7_len
        jsr write_out
        clc
        rts
        clc
        rts

emit_prologue:
        ; lda _fp / pha / tsc / sta _fp ; if frame>0: sec / sbc #frame / tcs
        ldx #(as_enter & $ffff)
        ldy #as_enter_len
        jsr write_out
        lda nlocals & $ffff
        asl a
        sta frame_bytes & $ffff
        beq ep_done
        ldx #(as_alloc_pre & $ffff)
        ldy #as_alloc_pre_len
        jsr write_out
        lda frame_bytes & $ffff
        inc a                   ; +1: PHA stores at S before decrementing, so the
        jsr emit_hex16          ; byte at S would clobber the lowest local
        ldx #(as_alloc_post & $ffff)
        ldy #as_alloc_post_len
        jsr write_out
ep_done:
        clc
        rts

emit_leave:                     ; emit frame teardown (no rts); clobbers A
        ldx #(as_leave & $ffff)
        ldy #as_leave_len
        jmp write_out

emit_new_label:                 ; A out = new label id
        lda lbl_seq & $ffff
        inc lbl_seq & $ffff
        rts

emit_label_here:                ; A = label id
        pha
        ldx #(as_lbl_pre & $ffff)
        ldy #as_lbl_pre_len
        jsr write_out
        pla
        jsr emit_dec16
        ldx #(as_colon & $ffff)
        ldy #as_colon_len
        jmp write_out

emit_jmp:                       ; A = label id
        pha
        ldx #(as_jmp_pre & $ffff)
        ldy #as_jmp_pre_len
        jsr write_out
        pla
        jsr emit_dec16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jmp write_out

emit_jmp_label:
        jmp emit_jmp

emit_cond_false_jmp:            ; A = cond; emits cmp #0 / beq Lc<id> (id in A on entry? no:)
        ; caller passes label id in A before? We use lbl arg in A on entry to
        ; emit_cond_false_jmp? Redefine: on entry A = cond value, label id in
        ; cond_lbl cell. Emits: pha? -- cond in A; cmp #0; beq Lc<cond_lbl>
        sta tmp_a & $ffff               ; save cond (cmp clobbers A)
        ldx #(as_cmp0 & $ffff)
        ldy #as_cmp0_len
        jsr write_out
        lda tmp_a & $ffff
        cmp #0
        beq ecf_taken
        ; cond nonzero: fall through (no jump) -- but we always emit the beq;
        ; the branch is emitted unconditionally as text, so always emit:
ecf_taken:
        ; range-safe: the loop/if exit label may be >127 B away, so a short
        ; beq would overflow; emit bne Lskip / jmp Lend / Lskip: instead
        jsr emit_new_label
        sta x_skip & $ffff              ; skip label id (tmp_b dies in emit_dec16)
        pha
        ldx #(as_bne_pre & $ffff)
        ldy #as_bne_pre_len
        jsr write_out
        lda x_skip & $ffff
        jsr emit_dec16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jsr write_out
        lda cond_lbl & $ffff
        jsr emit_jmp
        lda x_skip & $ffff
        jsr emit_label_here
        pla
        rts

emit_logical_not:               ; runtime A = x -> A = (x==0)
        jsr emit_new_label
        sta x_end & $ffff
        jsr emit_new_label
        sta x_else & $ffff
        ldx #(as_cmp0 & $ffff)
        ldy #as_cmp0_len
        jsr write_out
        lda x_else & $ffff
        jsr emit_beq_id
        ldx #(as_lda0 & $ffff)
        ldy #as_lda0_len
        jsr write_out
        lda x_end & $ffff
        jsr emit_jmp
        lda x_else & $ffff
        jsr emit_label_here
        ldx #(as_lda1 & $ffff)
        ldy #as_lda1_len
        jsr write_out
        lda x_end & $ffff
        jsr emit_label_here
        rts

slot_off16:                      ; A = slot -> A = var_offs[slot] (signed fp offset)
        asl a
        clc
        adc #(var_offs & $ffff)
        sta tmp_a & $ffff
        ldy #0
        lda (tmp_a & $ffff),y
        rts

emit_load_local:                ; A = slot -> emits load; runtime value in A
        pha
        jsr slot_off16
        pha
        ldx #(as_load_fp & $ffff)
        ldy #as_load_fp_len
        jsr write_out
        ldx #(as_clc & $ffff)
        ldy #as_clc_len
        jsr write_out
        ldx #(as_adc & $ffff)
        ldy #as_adc_len
        jsr write_out
        pla
        jsr emit_hex16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jsr write_out
        ldx #(as_tax & $ffff)
        ldy #as_tax_len
        jsr write_out
        ldx #(as_lda_absx & $ffff)
        ldy #as_lda_absx_len
        jsr write_out
        pla
        rts

emit_store_local:               ; A = slot; runtime value on top of stack
        pha
        jsr slot_off16
        pha
        ldx #(as_load_fp & $ffff)
        ldy #as_load_fp_len
        jsr write_out
        ldx #(as_clc & $ffff)
        ldy #as_clc_len
        jsr write_out
        ldx #(as_adc & $ffff)
        ldy #as_adc_len
        jsr write_out
        pla
        jsr emit_hex16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jsr write_out
        ldx #(as_tax & $ffff)
        ldy #as_tax_len
        jsr write_out
        ldx #(as_pla & $ffff)
        ldy #as_pla_len
        jsr write_out
        ldx #(as_sta_absx & $ffff)
        ldy #as_sta_absx_len
        jsr write_out
        pla
        rts

emit_store_var_pb:              ; runtime value in A; store to var named in var_name_sv
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        ldy #0
esvp_cp:
        lda var_name_sv & $ffff,y
        and #$00FF
        sta cur_tok_str & $ffff,y
        beq esvp_cd
        iny
        bra esvp_cp
esvp_cd:
        jsr add_var_lookup
        bcc esvp_1
        jmp fail_syntax
esvp_1: jsr emit_store_local
        clc
        rts

emit_helpers:                   ; runtime support routines + DATA cells
        ldx #(hlp_text & $ffff)
        ldy #hlp_text_len
        jsr write_out
        bcs eh_fail
        clc
        rts
eh_fail:
        sec
        rts

fail_syntax:
        ldx #(msg_syntax & $ffff)
        ldy #msg_syntax_len
        jsr write_err
        lda #1
        cop #PROC_EXIT

fail_div0:
        ldx #(msg_div0 & $ffff)
        ldy #msg_div0_len
        jsr write_err
        lda #1
        cop #PROC_EXIT

fail_io:
        ldx #(msg_io & $ffff)
        ldy #msg_io_len
        jsr write_err
        lda #1
        cop #PROC_EXIT

; -------------------------------------------------------------------
; data
; -------------------------------------------------------------------
        .segment "DATA"
dpbase:       .word 0
src_len:      .word 0
src_pos:      .word 0
block_start:  .word 0
incr_pos:     .word 0
cur_tok:      .word 0
num_val:      .word 0
cur_tok_len:  .word 0
var_cnt:      .word 0
nlocals:      .word 0
var_idx:      .word 0
cur_slot:     .word 0
lbl_seq:      .word 0
lbl_else:     .word 0
lbl_end:      .word 0
lbl_top:      .word 0
cond_lbl:     .word 0
x_end:       .word 0
x_else:      .word 0
x_no:        .word 0
x_skip:      .word 0
frame_bytes:  .word 0
pb_valid:     .word 0
pb_tok:       .word 0
pb_pos:       .word 0
save_pos:     .word 0
save_tok:     .word 0
save_str:     .res 32
expr_val:     .word 0
fn_name:      .res 32
cur_tok_str:  .res 32
pb_str:       .res 32
hex_buf:      .res 4
chbuf:        .res 1
var_names:    .res MAX_VARS * VAR_LEN
var_offs:     .res MAX_VARS * 2
param_cnt:    .word 0
nargs:        .word 0
var_off_in:   .word 0
var_name_sv:  .res 32
call_depth:   .word 0
call_names:   .res 32 * 8
src_buf:      .res MAX_SRC

kw_int:       .byte "int", 0
kw_void:      .byte "void", 0
kw_return:    .byte "return", 0
kw_if:        .byte "if", 0
kw_else:      .byte "else", 0
kw_while:     .byte "while", 0
kw_for:       .byte "for", 0

hdr1:   .byte "        .setcpu ", 34, "65816", 34, 13, 10
hdr1_len = *-hdr1
hdr2:   .byte "        .p816", 13, 10
hdr2_len = *-hdr2
hdr3:   .byte "        .smart  on", 13, 10, 13, 10
hdr3_len = *-hdr3
hdr4:   .byte "        .segment ", 34, "CODE", 34, 13, 10
hdr4_len = *-hdr4
hdr5:   .byte "        .global _"
hdr5_len = *-hdr5
hdr6:   .byte 13, 10, "_"
hdr6_len = *-hdr6
hdr7:   .byte ":", 13, 10
hdr7_len = *-hdr7

as_enter: .byte "        lda _fp & $ffff", 13, 10, "        pha", 13, 10, "        tsc", 13, 10, "        sta _fp & $ffff", 13, 10
as_enter_len = *-as_enter
as_alloc_pre: .byte "        sec", 13, 10, "        sbc #$"
as_alloc_pre_len = *-as_alloc_pre
as_alloc_post: .byte 13, 10, "        tcs", 13, 10
as_alloc_post_len = *-as_alloc_post
as_leave: .byte "        lda _fp & $ffff", 13, 10, "        tcs", 13, 10, "        pla", 13, 10, "        sta _fp & $ffff", 13, 10
as_leave_len = *-as_leave
as_lbl_pre: .byte "Lc"
as_lbl_pre_len = *-as_lbl_pre
as_colon: .byte ":", 13, 10
as_colon_len = *-as_colon
as_jmp_pre: .byte "        jmp Lc"
as_jmp_pre_len = *-as_jmp_pre
as_crlf: .byte 13, 10
as_crlf_len = *-as_crlf
as_cmp0: .byte "        cmp #$0000", 13, 10
as_cmp0_len = *-as_cmp0
as_beq_pre: .byte "        beq Lc"
as_beq_pre_len = *-as_beq_pre
as_lda0: .byte "        lda #$0000", 13, 10
as_lda0_len = *-as_lda0
as_lda1: .byte "        lda #$0001", 13, 10
as_lda1_len = *-as_lda1
as_load_fp: .byte "        lda _fp & $ffff", 13, 10
as_load_fp_len = *-as_load_fp
as_clc: .byte "        clc", 13, 10
as_clc_len = *-as_clc
as_adc: .byte "        adc #$"
as_adc_len = *-as_adc
as_sta_tmp: .byte 13, 10, "        sta _tmp_addr & $ffff", 13, 10
as_sta_tmp_len = *-as_sta_tmp
as_ind_load: .byte "        phd", 13, 10, "        lda #(_tmp_addr & $ffff)", 13, 10, "        tcd", 13, 10, "        lda ($00)", 13, 10, "        pld", 13, 10
as_ind_load_len = *-as_ind_load


as_lda_pre: .byte "        lda #$"
as_lda_pre_len = *-as_lda_pre

as_plx: .byte "        plx", 13, 10
as_plx_len = *-as_plx

as_pha: .byte "        pha", 13, 10
as_pha_len = *-as_pha

as_pla: .byte "        pla", 13, 10
as_pla_len = *-as_pla

as_tax: .byte "        tax", 13, 10
as_tax_len = *-as_tax
as_tsc: .byte "        tsc", 13, 10
as_tsc_len = *-as_tsc
as_tcs: .byte "        tcs", 13, 10
as_tcs_len = *-as_tcs
as_jsr_pre: .byte "        jsr _"
as_jsr_pre_len = *-as_jsr_pre

as_phb: .byte "        phb", 13, 10
as_phb_len = *-as_phb

as_plb: .byte "        plb", 13, 10
as_plb_len = *-as_plb

as_sep20: .byte "        sep #$20", 13, 10
as_sep20_len = *-as_sep20

as_rep30: .byte "        rep #$30", 13, 10
as_rep30_len = *-as_rep30

as_lda00: .byte "        lda #$00", 13, 10
as_lda00_len = *-as_lda00

as_sec: .byte "        sec", 13, 10
as_sec_len = *-as_sec

as_lda_absx: .byte "        lda a:$0000,x", 13, 10   ; long: bank-0 abs,X, no DBR window
as_lda_absx_len = *-as_lda_absx

as_sta_absx: .byte "        sta a:$0000,x", 13, 10
as_sta_absx_len = *-as_sta_absx

as_stx_tmp: .byte "        stx _tmp_rhs & $ffff", 13, 10
as_stx_tmp_len = *-as_stx_tmp

as_adc_mem: .byte "        adc _tmp_rhs & $ffff", 13, 10
as_adc_mem_len = *-as_adc_mem

as_sbc_mem: .byte "        sbc _tmp_rhs & $ffff", 13, 10
as_sbc_mem_len = *-as_sbc_mem

as_and_mem: .byte "        and _tmp_rhs & $ffff", 13, 10
as_and_mem_len = *-as_and_mem

as_ora_mem: .byte "        ora _tmp_rhs & $ffff", 13, 10
as_ora_mem_len = *-as_ora_mem

as_eor_mem: .byte "        eor _tmp_rhs & $ffff", 13, 10
as_eor_mem_len = *-as_eor_mem

as_eor_ffff: .byte "        eor #$FFFF", 13, 10
as_eor_ffff_len = *-as_eor_ffff

as_inc: .byte "        inc a", 13, 10
as_inc_len = *-as_inc
as_txa: .byte "        txa", 13, 10
as_txa_len = *-as_txa
as_rts: .byte "        rts", 13, 10
as_rts_len = *-as_rts

as_dec: .byte "        dec a", 13, 10
as_dec_len = *-as_dec

as_bne_pre: .byte "        bne Lc"
as_bne_pre_len = *-as_bne_pre

as_bmi_pre: .byte "        bmi Lc"
as_bmi_pre_len = *-as_bmi_pre

as_bpl_pre: .byte "        bpl Lc"
as_bpl_pre_len = *-as_bpl_pre

as_jsr_mul: .byte "        jsr _mul16", 13, 10
as_jsr_mul_len = *-as_jsr_mul

as_jsr_div: .byte "        jsr _divmod16s", 13, 10
as_jsr_div_len = *-as_jsr_div

as_jsr_shl: .byte "        jsr _shl16", 13, 10
as_jsr_shl_len = *-as_jsr_shl

as_jsr_shr: .byte "        jsr _shr16", 13, 10
as_jsr_shr_len = *-as_jsr_shr

as_lda_rem: .byte "        lda _tmp_rem & $ffff", 13, 10
as_lda_rem_len = *-as_lda_rem

hlp_text: .byte "        .segment ",34,"DATA",34,"", 13, 10, "_fp:    .word 0", 13, 10, "_tmp_rhs: .word 0", 13, 10, "_tmp_rem: .word 0", 13, 10, "        .segment ",34,"CODE",34,"", 13, 10, "_mul16:", 13, 10, "        stx $20", 13, 10, "        sta $22", 13, 10, "        stz $24", 13, 10, "        ldy #16", 13, 10, "m16_l:  lsr $22", 13, 10, "        bcc m16_s", 13, 10, "        lda $24", 13, 10, "        clc", 13, 10, "        adc $20", 13, 10, "        sta $24", 13, 10, "m16_s:  asl $20", 13, 10, "        dey", 13, 10, "        bne m16_l", 13, 10, "        lda $24", 13, 10, "        rts", 13, 10, "_udivmod:", 13, 10, "        sta $32", 13, 10, "        stx $30", 13, 10, "        stz $34", 13, 10, "        stz $36", 13, 10, "        stz $38", 13, 10, "        ldy #16", 13, 10, "ud_l:   asl $30", 13, 10, "        rol $34", 13, 10, "        rol $36", 13, 10, "        bcc ud_chk", 13, 10, "        bra ud_sub", 13, 10, "ud_chk: lda $36", 13, 10, "        bne ud_sub", 13, 10, "        lda $34", 13, 10, "        cmp $32", 13, 10, "        bcc ud_no", 13, 10, "ud_sub: lda $34", 13, 10, "        sec", 13, 10, "        sbc $32", 13, 10, "        sta $34", 13, 10, "        lda $36", 13, 10, "        sbc #$00", 13, 10, "        sta $36", 13, 10, "        sec", 13, 10, "        bra ud_q", 13, 10, "ud_no:  clc", 13, 10, "ud_q:   rol $38", 13, 10, "        dey", 13, 10, "        bne ud_l", 13, 10, "        lda $34", 13, 10, "        sta _tmp_rem & $ffff", 13, 10, "        lda $38", 13, 10, "        rts", 13, 10, "_divmod16s:", 13, 10, "        stx $20", 13, 10, "        sta $22", 13, 10, "        stz $24", 13, 10, "        lda $20", 13, 10, "        bpl ds1", 13, 10, "        inc $24", 13, 10, "        eor #$FFFF", 13, 10, "        inc a", 13, 10, "        sta $20", 13, 10, "ds1:    lda $22", 13, 10, "        bpl ds2", 13, 10, "        lda $24", 13, 10, "        ora #2", 13, 10, "        sta $24", 13, 10, "        lda $22", 13, 10, "        eor #$FFFF", 13, 10, "        inc a", 13, 10, "        sta $22", 13, 10, "ds2:    ldx $20", 13, 10, "        lda $22", 13, 10, "        jsr _udivmod", 13, 10, "        sta $26", 13, 10, "        lda $24", 13, 10, "        and #3", 13, 10, "        cmp #1", 13, 10, "        beq ds_qn", 13, 10, "        cmp #2", 13, 10, "        beq ds_qn", 13, 10, "        bra ds_qok", 13, 10, "ds_qn:  lda $26", 13, 10, "        eor #$FFFF", 13, 10, "        inc a", 13, 10, "        sta $26", 13, 10, "ds_qok: lda $24", 13, 10, "        and #1", 13, 10, "        beq ds_rok", 13, 10, "        lda _tmp_rem & $ffff", 13, 10, "        eor #$FFFF", 13, 10, "        inc a", 13, 10, "        sta _tmp_rem & $ffff", 13, 10, "ds_rok: lda $26", 13, 10, "        rts", 13, 10, "_shl16:", 13, 10, "        stx $20", 13, 10, "        and #$000F", 13, 10, "        beq shl_d", 13, 10, "        tay", 13, 10, "shl_l:  asl $20", 13, 10, "        dey", 13, 10, "        bne shl_l", 13, 10, "        lda $20", 13, 10, "shl_d:  rts", 13, 10, "_shr16:", 13, 10, "        stx $20", 13, 10, "        and #$000F", 13, 10, "        beq shr_d", 13, 10, "        tay", 13, 10, "shr_l:  lsr $20", 13, 10, "        dey", 13, 10, "        bne shr_l", 13, 10, "        lda $20", 13, 10, "shr_d:  rts", 13, 10
hlp_text_len = *-hlp_text

ed_divs: .word 10000, 1000, 100, 10, 1

msg_syntax: .byte "cc816: syntax error", 13, 10
msg_syntax_len = *-msg_syntax
msg_div0:   .byte "cc816: division by zero", 13, 10
msg_div0_len = *-msg_div0
msg_io:     .byte "cc816: I/O error", 13, 10
msg_io_len = *-msg_io
