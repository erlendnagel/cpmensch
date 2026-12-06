; cc816.asm - Phase 3 step 6a: native C compiler, stage 1a (canvas 20,
; C-compiler design brief 2/5/6). C89 subset: a single function
;   int <name>(void) { return <const-expr>; }
; const-expr: integer literals (decimal, 0x hex), unary minus, binary
; + - * / %, parentheses; fully constant-folded (brief 6), emitted as one
; lda #imm16 + rts. Emits 65816 assembly text (never binary relocation).
; Reads C source from fd 0 (stdin), writes .s to fd 1 (stdout);
; diagnostics to fd 2 with exit status 1 (brief 8/15).

        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT  = 4
IO_READ    = 64
IO_WRITE   = 66

MAX_SRC    = 4096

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
TOK_LBRACE  = 6
TOK_RBRACE  = 7
TOK_LPAREN  = 8
TOK_RPAREN  = 9
TOK_SEMI    = 10
TOK_PLUS    = 11
TOK_MINUS   = 12
TOK_STAR    = 13
TOK_SLASH   = 14
TOK_PCT     = 15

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

        jsr read_all
        bcc cc_go
        jmp fail_io
cc_go:
        jsr lexer_next_token
        jsr parse_program
        bcc pp_ok
        jmp fail_syntax
pp_ok:
        jsr emit_program
        bcc ep_ok
        jmp fail_io
ep_ok:
        lda #0
        cop #PROC_EXIT

; -------------------------------------------------------------------
; parser: program := 'int' IDENT '(' 'void' ')' '{' 'return' expr ';' '}'
; -------------------------------------------------------------------
parse_program:
        lda cur_tok & $ffff
        cmp #TOK_KW_INT
        beq pp_1
        sec
        rts
pp_1:   jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_IDENT
        beq pp_2
        sec
        rts
pp_2:   ; save function name
        ldy #0
pp_cp:  lda cur_tok_str & $ffff,y
        and #$00FF
        sta fn_name & $ffff,y
        beq pp_cpd
        iny
        cpy #31
        bcc pp_cp
        sep #$20
        stz fn_name+31 & $ffff
        rep #$30
pp_cpd: jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_LPAREN
        beq pp_3
        sec
        rts
pp_3:   jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_KW_VOID
        beq pp_4
        sec
        rts
pp_4:   jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_RPAREN
        beq pp_5
        sec
        rts
pp_5:   jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_LBRACE
        beq pp_6
        sec
        rts
pp_6:   jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_KW_RET
        beq pp_7
        sec
        rts
pp_7:   jsr lexer_next_token
        jsr parse_expr          ; A = folded constant
        sta expr_val & $ffff
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        beq pp_8
        sec
        rts
pp_8:   jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_RBRACE
        beq pp_9
        sec
        rts
pp_9:   jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_EOF
        beq pp_done
        sec
        rts
pp_done:
        clc
        rts

; -------------------------------------------------------------------
; expressions (constant-folded, 16-bit wrap per brief 14)
; -------------------------------------------------------------------
parse_expr:
        jsr parse_term
pe_l:   ldx cur_tok & $ffff      ; keep A = accumulated value
        cpx #TOK_PLUS
        beq pe_add
        cpx #TOK_MINUS
        beq pe_sub
        rts
pe_add: pha                     ; lhs
        jsr lexer_next_token
        jsr parse_term          ; A = rhs; cur_tok = following token
        plx                     ; X = lhs
        stx tmp_a
        clc
        adc tmp_a               ; A = lhs + rhs
        bra pe_l
pe_sub: pha
        jsr lexer_next_token
        jsr parse_term          ; A = rhs
        sta tmp_a               ; tmp_a = rhs
        plx                     ; X = lhs
        txa                     ; A = lhs
        sec
        sbc tmp_a               ; A = lhs - rhs
        bra pe_l

parse_term:
        jsr parse_factor
pt_l:   ldx cur_tok & $ffff
        cpx #TOK_STAR
        beq pt_mul
        cpx #TOK_SLASH
        beq pt_div
        cpx #TOK_PCT
        beq pt_mod
        rts
pt_mul: pha
        jsr lexer_next_token
        jsr parse_factor        ; A = rhs
        plx                     ; X = lhs
        jsr mul16               ; A = lhs * rhs
        bra pt_l
pt_div: pha
        jsr lexer_next_token
        jsr parse_factor        ; A = rhs
        plx                     ; X = lhs
        jsr divmod16s           ; A = quotient, tmp_m = remainder, C=1 div0
        bcc pt_dok
        jmp fail_div0
pt_dok: bra pt_l
pt_mod: pha
        jsr lexer_next_token
        jsr parse_factor
        plx
        jsr divmod16s
        bcc pt_mok
        jmp fail_div0
pt_mok: lda tmp_m
        bra pt_l

parse_factor:
        lda cur_tok & $ffff
        cmp #TOK_INT
        beq pf_int
        cmp #TOK_MINUS
        beq pf_neg
        cmp #TOK_LPAREN
        beq pf_par
        jmp fail_syntax
pf_int: lda num_val & $ffff
        pha                     ; lexer clobbers A
        jsr lexer_next_token
        pla
        rts
pf_neg: jsr lexer_next_token
        jsr parse_factor
        eor #$FFFF
        inc a
        rts
pf_par: jsr lexer_next_token
        jsr parse_expr          ; A = value
        pha                     ; lexer/token check clobber A
        lda cur_tok & $ffff
        cmp #TOK_RPAREN
        beq pf_pr
        jmp fail_syntax
pf_pr:  jsr lexer_next_token
        pla
        rts

; mul16: X = lhs, A = rhs -> A = (lhs*rhs) & $FFFF
mul16:  sta tmp_a               ; multiplicand
        stx tmp_b               ; multiplier
        stz tmp_r
        ldy #16
m16_l:  lsr tmp_b
        bcc m16_s
        lda tmp_r
        clc
        adc tmp_a
        sta tmp_r
m16_s:  asl tmp_a
        dey
        bne m16_l
        lda tmp_r
        rts

; divmod16s: X = lhs, A = rhs -> A = lhs/rhs (trunc toward zero, C89),
; tmp_m = lhs%rhs; C=1 on division by zero
divmod16s:
        stx tmp_a               ; lhs
        sta tmp_b               ; rhs
        lda tmp_b
        bne dvs_nz
        sec
        rts
dvs_nz: stz tmp_neg
        stz tmp_lneg
        lda tmp_a
        bpl dvs_lp
        eor #$FFFF
        inc a
        sta tmp_a
        lda #1
        sta tmp_lneg
dvs_lp: lda tmp_b
        bpl dvs_rp
        eor #$FFFF
        inc a
        sta tmp_b
        lda tmp_neg
        eor #1
        sta tmp_neg
dvs_rp: lda tmp_a
        ldx tmp_b
        jsr udivmod             ; A = |lhs|/|rhs|, tmp_r = remainder
        sta tmp_q
        lda tmp_lneg
        beq dvs_rn
        lda tmp_r
        eor #$FFFF
        inc a
        sta tmp_r
dvs_rn: lda tmp_neg
        beq dvs_qn
        lda tmp_q
        eor #$FFFF
        inc a
        sta tmp_q
dvs_qn: lda tmp_r
        sta tmp_m
        lda tmp_q
        clc
        rts

; udivmod: A = dividend, X = divisor -> A = quotient, tmp_r = remainder
udivmod:
        sta tmp_n
        stx tmp_d
        stz tmp_r
        stz tmp_q
        stz tmp_ov
        ldy #16
ud_l:   asl tmp_n
        rol tmp_r
        bcc ud_nv
        inc tmp_ov
ud_nv:  lda tmp_ov
        bne ud_ge
        lda tmp_r
        cmp tmp_d
        bcc ud_no
ud_ge:  lda tmp_r
        sec
        sbc tmp_d
        sta tmp_r
        stz tmp_ov
        sec                     ; quotient bit = 1
        bra ud_q
ud_no:  clc                     ; quotient bit = 0
ud_q:   lda tmp_q
        rol a                   ; q = q*2 + bit
        sta tmp_q
        dey
        bne ud_l
        lda tmp_q
        rts

; -------------------------------------------------------------------
; lexer
; -------------------------------------------------------------------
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
        bra lnt_set
lnt_c7b: cmp #$007B             ; '{'
        bne lnt_c7d
        lda #TOK_LBRACE
        bra lnt_set
lnt_c7d: cmp #$007D             ; '}'
        bne lnt_c28
        lda #TOK_RBRACE
        bra lnt_set
lnt_c28: cmp #$0028             ; '('
        bne lnt_c29
        lda #TOK_LPAREN
        bra lnt_set
lnt_c29: cmp #$0029             ; ')'
        bne lnt_c3b
        lda #TOK_RPAREN
        bra lnt_set
lnt_c3b: cmp #$003B             ; ';'
        bne lnt_c2b
        lda #TOK_SEMI
        bra lnt_set
lnt_c2b: cmp #$002B             ; '+'
        bne lnt_c2d
        lda #TOK_PLUS
        bra lnt_set
lnt_c2d: cmp #$002D             ; '-'
        bne lnt_c2a
        lda #TOK_MINUS
        bra lnt_set
lnt_c2a: cmp #$002A             ; '*'
        bne lnt_cnum
        lda #TOK_STAR
        bra lnt_set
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

lnt_num: jsr l_peek_ch           ; A = first digit
        cmp #$0030
        bne lnt_dec
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_dec
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$0078              ; 'x'
        beq lnt_hex
        cmp #$0058              ; 'X'
        beq lnt_hex
lnt_dec: stz num_val & $ffff
lnt_dl: jsr l_peek_ch
        bcs lnt_tok_int
        cmp #$0030
        bcc lnt_tok_int
        cmp #$003A
        bcs lnt_tok_int
        and #$000F
        sta tmp_a
        lda num_val & $ffff
        asl a
        asl a
        asl a
        sta tmp_b
        lda num_val & $ffff
        asl a
        clc
        adc tmp_b
        clc
        adc tmp_a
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
        sta tmp_a
        lda num_val & $ffff
        asl a
        asl a
        asl a
        asl a
        clc
        adc tmp_a
        sta num_val & $ffff
        inc src_pos & $ffff
        bra lnt_hl
lnt_tok_int:
        lda #TOK_INT
        sta cur_tok & $ffff
        clc
        rts

hex_digit:                      ; A = char -> A = 0..15, C=1 valid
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
        sta tmp_a
        jsr l_is_ident_char
        bcc li_done
        lda cur_tok_len & $ffff
        cmp #32
        bcs li_done
        lda tmp_a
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
        lda #TOK_IDENT
        rts
kw_i:   lda #TOK_KW_INT
        rts
kw_v:   lda #TOK_KW_VOID
        rts
kw_r:   lda #TOK_KW_RET
        rts

str_eq:                         ; X = NUL-terminated kw, C=1 if == cur_tok_str
        stx tmp_a
        ldy #0
        sep #$20
se_l:   lda (tmp_a),y
        beq se_end
        cmp cur_tok_str & $ffff,y
        bne se_no
        iny
        bra se_l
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
        cmp #$005F              ; '_'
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
        bcs liic_y
        rts
liic_y: sec
        rts

; -------------------------------------------------------------------
; I/O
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

write_out:                      ; X = buf, Y = len -> fd 1 (A=fd, X=buf, Y=len)
        lda #1
        cop #IO_WRITE
        rts

write_err:                      ; X = buf, Y = len -> fd 2
        lda #2
        cop #IO_WRITE
        rts

emit_strz:                      ; X = NUL-terminated string -> fd 1
        stx tmp_a
        ldy #0
esz_l:  lda (tmp_a),y
        and #$00FF
        beq esz_d
        iny
        bra esz_l
esz_d:  ldx tmp_a
        jmp write_out

emit_hex16:                     ; A = u16 -> 4 hex digits on fd 1
        sta tmp_a
        ldx #0
        lda tmp_a
        xba
        lsr a
        lsr a
        lsr a
        lsr a                   ; bits 15-12
        jsr eh_nib
        lda tmp_a
        xba
        and #$000F              ; bits 11-8
        jsr eh_nib
        lda tmp_a
        lsr a
        lsr a
        lsr a
        lsr a                   ; bits 7-4
        jsr eh_nib
        lda tmp_a
        and #$000F              ; bits 3-0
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

; -------------------------------------------------------------------
; output: the .s assembly for the parsed program
; -------------------------------------------------------------------
emit_program:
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
        ldx #(hdr8 & $ffff)
        ldy #hdr8_len
        jsr write_out
        lda expr_val & $ffff
        jsr emit_hex16
        ldx #(hdr9 & $ffff)
        ldy #hdr9_len
        jsr write_out
        clc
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
cur_tok:      .word 0
num_val:      .word 0
cur_tok_len:  .word 0
expr_val:     .word 0
fn_name:      .res 32
cur_tok_str:  .res 32
hex_buf:      .res 4
src_buf:      .res MAX_SRC

kw_int:       .byte "int", 0
kw_void:      .byte "void", 0
kw_return:    .byte "return", 0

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
hdr8:   .byte "        rep #$30", 13, 10, "        lda #$"
hdr8_len = *-hdr8
hdr9:   .byte 13, 10, "        rts", 13, 10
hdr9_len = *-hdr9

msg_syntax: .byte "cc816: syntax error", 13, 10
msg_syntax_len = *-msg_syntax
msg_div0:   .byte "cc816: division by zero", 13, 10
msg_div0_len = *-msg_div0
msg_io:     .byte "cc816: I/O error", 13, 10
msg_io_len = *-msg_io
