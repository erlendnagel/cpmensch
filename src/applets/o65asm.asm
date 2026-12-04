; o65asm.asm — Native 65816 assembler emitting .o65 format
; Reads input from fd 0 (stdin), writes .o65 image to fd 1 (stdout).

        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT = 4
IO_READ   = 64
IO_WRITE  = 66

MAX_SRC   = 2048
MAX_SYM   = 64
MAX_CODE  = 2048
SYM_LEN   = 16

        .segment "CODE"
start:
        clc
        xce
        rep #$30
        tdc
        sta dpbase & $ffff

        stz src_len & $ffff
        stz src_pos & $ffff
        stz code_len & $ffff
        stz sym_cnt & $ffff
        stz pass_num & $ffff

        jsr read_source
        bcs fail_io

        ; Pass 1: collect labels and compute instruction/data sizes
        lda #1
        sta pass_num & $ffff
        stz src_pos & $ffff
        stz code_len & $ffff
        jsr run_pass
        bcs fail_err

        ; Pass 2: emit machine code bytes into out_code
        lda #2
        sta pass_num & $ffff
        stz src_pos & $ffff
        stz code_len & $ffff
        jsr run_pass
        bcs fail_err

        jsr emit_o65
        bcs fail_io

        lda #0
        cop #PROC_EXIT

fail_io:
        lda #(msg_io & $ffff)
        ldx #msg_io_len
        jsr write_err
        lda #1
        cop #PROC_EXIT

fail_err:
        lda #(msg_asm & $ffff)
        ldx #msg_asm_len
        jsr write_err
        lda #1
        cop #PROC_EXIT

; -------------------------------------------------------------------
; read_source: reads chunks from fd 0 into src_buf until EOF (A=0).
; -------------------------------------------------------------------
read_source:
rs_loop:
        lda src_len & $ffff
        cmp #MAX_SRC
        bcs rs_ok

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
        bcs rs_err
        cmp #0
        beq rs_ok

        clc
        adc src_len & $ffff
        sta src_len & $ffff
        bra rs_loop

rs_ok:
        clc
        rts
rs_err:
        sec
        rts

; -------------------------------------------------------------------
; run_pass: scans src_buf line by line.
; -------------------------------------------------------------------
run_pass:
        lda #$0001
        sta m16_flag & $ffff
        sta x16_flag & $ffff

rp_line:
        lda src_pos & $ffff
        cmp src_len & $ffff
        bcs rp_done

        jsr skip_ws_inline
        jsr peek_byte
        bcc rp_have_ch
        bra rp_done

rp_have_ch:
        cmp #$000A
        beq rp_next_line
        cmp #$000D
        beq rp_next_line
        cmp #$003B              ; ';' comment
        beq rp_skip_to_eol

        jsr try_label_def
        bcs rp_err
        beq rp_after_label

        jsr parse_token
        beq rp_next_line

        jsr dispatch_stmt
        bcs rp_err
        bra rp_skip_to_eol

rp_after_label:
        jsr skip_ws_inline
        jsr peek_byte
        bcs rp_done
        cmp #$000A
        beq rp_next_line
        cmp #$000D
        beq rp_next_line
        cmp #$003B
        beq rp_skip_to_eol
        bra rp_err

rp_skip_to_eol:
        jsr peek_byte
        bcs rp_done
        cmp #$000A
        beq rp_next_line
        inc src_pos & $ffff
        bra rp_skip_to_eol

rp_next_line:
        inc src_pos & $ffff
        bra rp_line

rp_err:
        sec
        rts

rp_done:
        clc
        rts

; -------------------------------------------------------------------
; dispatch_stmt: matches current token in tok_buf and emits opcode +
; operands for supported instructions and .byte.
; -------------------------------------------------------------------
dispatch_stmt:
        ; Implied instructions
        jsr match_nop
        beq ds_nop
        jsr match_rts
        beq ds_rts
        jsr match_clc
        beq ds_clc
        jsr match_sec
        beq ds_sec
        jsr match_pha
        beq ds_pha
        jsr match_phx
        beq ds_phx
        jsr match_phy
        beq ds_phy
        jsr match_pla
        beq ds_pla
        jsr match_plx
        beq ds_plx
        jsr match_ply
        beq ds_ply

        ; INC: implied ("INC" or "INC A") or abs/dp
        jsr match_inc
        beq ds_inc

        ; Immediate 8-bit instructions: COP, SEP, REP
        jsr match_cop
        beq ds_cop
        jsr match_sep
        beq ds_sep
        jsr match_rep
        beq ds_rep

        ; M-width immediate/abs/dp instructions: LDA, AND, ORA
        jsr match_lda
        beq ds_lda
        jsr match_and
        beq ds_and
        jsr match_ora
        beq ds_ora

        ; X-width immediate/abs/dp instructions: LDX, LDY
        jsr match_ldx
        beq ds_ldx
        jsr match_ldy
        beq ds_ldy

        ; Store / jump / branch / directive
        jsr match_sta
        beq ds_sta
        jsr match_stz
        beq ds_stz
        jsr match_jsr
        beq ds_jsr
        jsr match_bne
        beq ds_bne
        jsr match_beq
        beq ds_beq
        jsr match_bcs
        beq ds_bcs
        jsr match_bcc
        beq ds_bcc
        jsr match_bra
        beq ds_bra
        jsr match_dot_byte
        beq ds_dot_byte

        sec
        rts

ds_nop:
        lda #$00EA
        jmp emit_byte_val
ds_rts:
        lda #$0060
        jmp emit_byte_val
ds_clc:
        lda #$0018
        jmp emit_byte_val
ds_sec:
        lda #$0038
        jmp emit_byte_val
ds_pha:
        lda #$0048
        jmp emit_byte_val
ds_phx:
        lda #$00DA
        jmp emit_byte_val
ds_phy:
        lda #$005A
        jmp emit_byte_val
ds_pla:
        lda #$0068
        jmp emit_byte_val
ds_plx:
        lda #$00FA
        jmp emit_byte_val
ds_ply:
        lda #$007A
        jmp emit_byte_val

ds_inc:
        jsr skip_ws_inline
        jsr peek_byte
        bcs ds_inc_impl
        cmp #$000A
        beq ds_inc_impl
        cmp #$000D
        beq ds_inc_impl
        cmp #$003B
        beq ds_inc_impl
        cmp #$0041              ; 'A'
        beq ds_inc_acc
        jsr parse_operand_addr
        bcs ds_inc_err
        lda #$00EE              ; INC abs
        jmp emit_op_addr16
ds_inc_acc:
        inc src_pos & $ffff
ds_inc_impl:
        lda #$001A              ; INC A (impl)
        jmp emit_byte_val
ds_inc_err:
        sec
        rts

ds_cop:
        jsr parse_imm_val
        bcs ds_fail
        pha
        lda #$0002
        jsr emit_byte_val
        pla
        jmp emit_byte_val

ds_sep:
        jsr parse_imm_val
        bcs ds_fail
        sta op_val & $ffff
        and #$0020
        beq ds_sep_chk_x
        stz m16_flag & $ffff
ds_sep_chk_x:
        lda op_val & $ffff
        and #$0010
        beq ds_sep_emit
        stz x16_flag & $ffff
ds_sep_emit:
        lda #$00E2
        jsr emit_byte_val
        bcs ds_fail
        lda op_val & $ffff
        jmp emit_byte_val

ds_rep:
        jsr parse_imm_val
        bcs ds_fail
        sta op_val & $ffff
        and #$0020
        beq ds_rep_chk_x
        lda #$0001
        sta m16_flag & $ffff
ds_rep_chk_x:
        lda op_val & $ffff
        and #$0010
        beq ds_rep_emit
        lda #$0001
        sta x16_flag & $ffff
ds_rep_emit:
        lda #$00C2
        jsr emit_byte_val
        bcs ds_fail
        lda op_val & $ffff
        jmp emit_byte_val

ds_lda:
        lda #$00A9              ; LDA #imm
        sta imm_op & $ffff
        lda #$00AD              ; LDA abs
        sta abs_op & $ffff
        lda m16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg

ds_and:
        lda #$0029              ; AND #imm
        sta imm_op & $ffff
        lda #$002D              ; AND abs
        sta abs_op & $ffff
        lda m16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg

ds_ora:
        lda #$0009              ; ORA #imm
        sta imm_op & $ffff
        lda #$000D              ; ORA abs
        sta abs_op & $ffff
        lda m16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg

ds_ldx:
        lda #$00A2              ; LDX #imm
        sta imm_op & $ffff
        lda #$00AE              ; LDX abs
        sta abs_op & $ffff
        lda x16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg

ds_ldy:
        lda #$00A0              ; LDY #imm
        sta imm_op & $ffff
        lda #$00AC              ; LDY abs
        sta abs_op & $ffff
        lda x16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg

ds_sta:
        jsr parse_operand_addr
        bcs ds_fail
        lda #$008D              ; STA abs
        jmp emit_op_addr16

ds_stz:
        jsr parse_operand_addr
        bcs ds_fail
        lda #$009C              ; STZ abs
        jmp emit_op_addr16

ds_jsr:
        jsr parse_operand_addr
        bcs ds_fail
        lda #$0020              ; JSR abs
        jmp emit_op_addr16

ds_bne:
        lda #$00D0
        jmp emit_rel8
ds_beq:
        lda #$00F0
        jmp emit_rel8
ds_bcs:
        lda #$00B0
        jmp emit_rel8
ds_bcc:
        lda #$0090
        jmp emit_rel8
ds_bra:
        lda #$0080
        jmp emit_rel8

ds_dot_byte:
        jsr skip_ws_inline
        jsr parse_num
        bcs ds_fail
        jmp emit_byte_val

ds_fail:
        sec
        rts

; -------------------------------------------------------------------
; emit_m_or_x_arg: handles "#expr" (8- or 16-bit based on width16_cur)
; or "addr_expr" (16-bit absolute).
; -------------------------------------------------------------------
emit_m_or_x_arg:
        jsr skip_ws_inline
        jsr peek_byte
        bcs emx_err
        cmp #$0023              ; '#'
        beq emx_imm

        jsr parse_operand_addr
        bcs emx_err
        lda abs_op & $ffff
        jmp emit_op_addr16

emx_imm:
        inc src_pos & $ffff
        jsr parse_num
        bcs emx_err
        sta op_val & $ffff

        lda imm_op & $ffff
        jsr emit_byte_val
        bcs emx_err

        lda op_val & $ffff
        jsr emit_byte_val
        bcs emx_err

        lda width16_cur & $ffff
        beq emx_done
        lda op_val+1 & $ffff
        jsr emit_byte_val
        bcs emx_err

emx_done:
        clc
        rts
emx_err:
        sec
        rts

; -------------------------------------------------------------------
; parse_imm_val: skips whitespace, expects '#', parses number into A.
; -------------------------------------------------------------------
parse_imm_val:
        jsr skip_ws_inline
        jsr peek_byte
        bcs piv_err
        cmp #$0023              ; '#'
        bne piv_err
        inc src_pos & $ffff
        jmp parse_num
piv_err:
        sec
        rts

; -------------------------------------------------------------------
; parse_operand_addr: parses a number or label name into op_val.
; In pass 1, forward labels resolve to 0 so code sizes match pass 2.
; -------------------------------------------------------------------
parse_operand_addr:
        jsr skip_ws_inline
        jsr parse_num
        bcc poa_have_num

        jsr parse_token
        beq poa_err

        jsr lookup_symbol
        bcc poa_have_sym

        lda pass_num & $ffff
        cmp #1
        bne poa_err
        lda #$0000
        sta op_val & $ffff
        clc
        rts

poa_have_num:
        sta op_val & $ffff
        clc
        rts

poa_have_sym:
        sta op_val & $ffff
        clc
        rts

poa_err:
        sec
        rts

; -------------------------------------------------------------------
; emit_op_addr16: emits opcode in A followed by 16-bit LE op_val.
; -------------------------------------------------------------------
emit_op_addr16:
        jsr emit_byte_val
        bcs eoa_err
        lda op_val & $ffff
        jsr emit_byte_val
        bcs eoa_err
        lda op_val+1 & $ffff
        jmp emit_byte_val
eoa_err:
        sec
        rts

; -------------------------------------------------------------------
; emit_rel8: parses target label/number, computes signed offset from
; (code_len + 2), and emits opcode in A + offset byte.
; -------------------------------------------------------------------
emit_rel8:
        sta rel_op & $ffff
        jsr parse_operand_addr
        bcs er_err

        lda op_val & $ffff
        sec
        sbc code_len & $ffff
        sec
        sbc #2
        sta op_val & $ffff

        lda rel_op & $ffff
        jsr emit_byte_val
        bcs er_err
        lda op_val & $ffff
        jmp emit_byte_val
er_err:
        sec
        rts

; -------------------------------------------------------------------
; emit_byte_val: in pass 2, stores low byte of A into out_code[code_len];
; advances code_len in both passes.
; -------------------------------------------------------------------
emit_byte_val:
        ldx code_len & $ffff
        cpx #MAX_CODE
        bcs ebv_full

        sta tmp_byte & $ffff
        lda pass_num & $ffff
        cmp #2
        bne ebv_inc

        sep #$20
        lda tmp_byte & $ffff
        ldx code_len & $ffff
        sta out_code & $ffff,x
        rep #$30

ebv_inc:
        inc code_len & $ffff
        clc
        rts
ebv_full:
        sec
        rts

; -------------------------------------------------------------------
; try_label_def / add_symbol / lookup_symbol
; -------------------------------------------------------------------
try_label_def:
        lda src_pos & $ffff
        sta scan_pos & $ffff
        stz tok_len & $ffff

tl_scan:
        lda scan_pos & $ffff
        cmp src_len & $ffff
        bcs tl_not_label

        ldx scan_pos & $ffff
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF

        cmp #$003A              ; ':'
        beq tl_found_colon
        cmp #$0020
        beq tl_not_label
        cmp #$0009
        beq tl_not_label
        cmp #$000A
        beq tl_not_label
        cmp #$000D
        beq tl_not_label
        cmp #$003B
        beq tl_not_label

        lda tok_len & $ffff
        cmp #(SYM_LEN - 1)
        bcs tl_err

        ldx scan_pos & $ffff
        sep #$20
        lda src_buf & $ffff,x
        ldx tok_len & $ffff
        sta tok_buf & $ffff,x
        rep #$30
        inc tok_len & $ffff
        inc scan_pos & $ffff
        bra tl_scan

tl_found_colon:
        lda tok_len & $ffff
        beq tl_err

        lda pass_num & $ffff
        cmp #1
        bne tl_adv

        jsr add_symbol
        bcs tl_err

tl_adv:
        inc scan_pos & $ffff
        lda scan_pos & $ffff
        sta src_pos & $ffff
        clc
        lda #0
        rts

tl_not_label:
        clc
        lda #1
        rts
tl_err:
        sec
        rts

add_symbol:
        lda sym_cnt & $ffff
        cmp #MAX_SYM
        bcs as_full

        asl a
        asl a
        asl a
        asl a
        sta tmp_off & $ffff

        ldx #0
as_copy:
        cpx tok_len & $ffff
        bcs as_pad

        sep #$20
        lda tok_buf & $ffff,x
        phx
        txa
        clc
        adc tmp_off & $ffff
        tax
        sta sym_names & $ffff,x
        plx
        rep #$30
        bra as_next

as_pad:
        sep #$20
        lda #0
        phx
        txa
        clc
        adc tmp_off & $ffff
        tax
        sta sym_names & $ffff,x
        plx
        rep #$30

as_next:
        inx
        cpx #SYM_LEN
        bcc as_copy

        ldx sym_cnt & $ffff
        txa
        asl a
        tax
        lda code_len & $ffff
        sta sym_vals & $ffff,x
        inc sym_cnt & $ffff
        clc
        rts
as_full:
        sec
        rts

lookup_symbol:
        stz sym_idx & $ffff
ls_loop:
        lda sym_idx & $ffff
        cmp sym_cnt & $ffff
        bcs ls_miss

        asl a
        asl a
        asl a
        asl a
        sta tmp_off & $ffff

        ldx #0
ls_cmp:
        cpx tok_len & $ffff
        beq ls_check_end

        sep #$20
        lda tok_buf & $ffff,x
        phx
        txa
        clc
        adc tmp_off & $ffff
        tax
        cmp sym_names & $ffff,x
        plx
        rep #$30
        bne ls_next
        inx
        bra ls_cmp

ls_check_end:
        sep #$20
        txa
        clc
        adc tmp_off & $ffff
        tax
        lda sym_names & $ffff,x
        rep #$30
        and #$00FF
        bne ls_next

        ldx sym_idx & $ffff
        txa
        asl a
        tax
        lda sym_vals & $ffff,x
        clc
        rts

ls_next:
        inc sym_idx & $ffff
        bra ls_loop
ls_miss:
        sec
        rts

; -------------------------------------------------------------------
; parse_token & parse_num
; -------------------------------------------------------------------
parse_token:
        stz tok_len & $ffff
pt_loop:
        jsr peek_byte
        bcs pt_end
        cmp #$0021
        bcc pt_end
        cmp #$003B
        beq pt_end

        cmp #$0061
        bcc pt_store
        cmp #$007B
        bcs pt_store
        sec
        sbc #$0020

pt_store:
        ldx tok_len & $ffff
        cpx #(SYM_LEN - 1)
        bcs pt_adv
        sep #$20
        sta tok_buf & $ffff,x
        rep #$30
        inc tok_len & $ffff

pt_adv:
        inc src_pos & $ffff
        bra pt_loop

pt_end:
        ldx tok_len & $ffff
        sep #$20
        lda #0
        sta tok_buf & $ffff,x
        rep #$30
        lda tok_len & $ffff
        rts

parse_num:
        stz num_acc & $ffff
        stz num_digits & $ffff

        jsr peek_byte
        bcs pn_fail
        cmp #$0024              ; '$' hex
        bne pn_dec_loop

        inc src_pos & $ffff
pn_hex_loop:
        jsr peek_byte
        bcs pn_check_cnt
        cmp #$0030
        bcc pn_check_cnt
        cmp #$003A
        bcc pn_hex_0_9
        cmp #$0041
        bcc pn_check_cnt
        cmp #$0047
        bcc pn_hex_A_F
        cmp #$0061
        bcc pn_check_cnt
        cmp #$0067
        bcs pn_check_cnt
        sec
        sbc #$0057
        bra pn_hex_add
pn_hex_A_F:
        sec
        sbc #$0037
        bra pn_hex_add
pn_hex_0_9:
        sec
        sbc #$0030
pn_hex_add:
        phx
        pha
        lda num_acc & $ffff
        asl a
        asl a
        asl a
        asl a
        sta num_acc & $ffff
        pla
        ora num_acc & $ffff
        sta num_acc & $ffff
        plx
        inc num_digits & $ffff
        inc src_pos & $ffff
        bra pn_hex_loop

pn_dec_loop:
        jsr peek_byte
        bcs pn_check_cnt
        cmp #$0030
        bcc pn_check_cnt
        cmp #$003A
        bcs pn_check_cnt
        sec
        sbc #$0030
        phx
        pha
        lda num_acc & $ffff
        asl a
        sta tmp_off & $ffff
        asl a
        asl a
        clc
        adc tmp_off & $ffff
        sta num_acc & $ffff
        pla
        clc
        adc num_acc & $ffff
        sta num_acc & $ffff
        plx
        inc num_digits & $ffff
        inc src_pos & $ffff
        bra pn_dec_loop

pn_check_cnt:
        lda num_digits & $ffff
        beq pn_fail
        lda num_acc & $ffff
        clc
        rts
pn_fail:
        sec
        rts

; -------------------------------------------------------------------
; Mnemonic & directive matchers (Z=1 on match, Z=0 otherwise)
; -------------------------------------------------------------------
match_nop:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'N'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'O'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'P'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_rts:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'R'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'T'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'S'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_clc:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'C'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'L'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'C'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_sec:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'S'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'E'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'C'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_pha:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'P'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'H'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'A'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_phx:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'P'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'H'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'X'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_phy:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'P'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'H'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'Y'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_pla:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'P'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'L'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'A'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_plx:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'P'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'L'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'X'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_ply:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'P'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'L'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'Y'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_inc:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'I'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'N'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'C'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_cop:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'C'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'O'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'P'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_sep:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'S'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'E'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'P'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_rep:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'R'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'E'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'P'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_lda:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'L'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'D'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'A'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_and:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'A'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'N'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'D'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_ora:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'O'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'R'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'A'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_ldx:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'L'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'D'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'X'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_ldy:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'L'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'D'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'Y'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_sta:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'S'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'T'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'A'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_stz:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'S'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'T'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'Z'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_jsr:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'J'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'S'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'R'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_bne:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'B'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'N'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'E'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_beq:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'B'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'E'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'Q'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_bcs:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'B'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'C'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'S'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_bcc:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'B'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'C'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'C'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_bra:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'B'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'R'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'A'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_dot_byte:
        lda tok_len & $ffff
        cmp #5
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'.'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'B'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'Y'
        bne mn_no8
        lda tok_buf+3 & $ffff
        cmp #'T'
        bne mn_no8
        lda tok_buf+4 & $ffff
        cmp #'E'
        bne mn_no8
        rep #$30
        lda #0
        rts

mn_no8:
        rep #$30
mn_no:
        lda #1
        rts

; -------------------------------------------------------------------
; emit_o65: writes 26-byte header + 7-byte TLV OS header + text bytes.
; -------------------------------------------------------------------
emit_o65:
        ldx #0
eo_zero_hdr:
        stz o65_hdr & $ffff,x
        inx
        inx
        cpx #32
        bcc eo_zero_hdr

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
        lda #$00
        sta o65_hdr+5 & $ffff
        lda #$00
        sta o65_hdr+6 & $ffff
        lda #$1A
        sta o65_hdr+7 & $ffff
        rep #$30

        lda code_len & $ffff
        sta o65_hdr+$0A & $ffff

        sep #$20
        lda #$04
        sta o65_tlv+0 & $ffff
        lda #$01
        sta o65_tlv+1 & $ffff
        rep #$30
        lda #$0400
        sta o65_tlv+2 & $ffff
        lda #$0000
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

        lda code_len & $ffff
        beq eo_ok
        tay
        lda #1
        ldx #(out_code & $ffff)
        cop #IO_WRITE
        bcs eo_err

eo_ok:
        clc
        rts
eo_err:
        sec
        rts

; -------------------------------------------------------------------
; Helpers: skip_ws_inline, peek_byte, write_err
; -------------------------------------------------------------------
skip_ws_inline:
sw_loop:
        jsr peek_byte
        bcs sw_done
        cmp #$0020
        beq sw_adv
        cmp #$0009
        beq sw_adv
sw_done:
        rts
sw_adv:
        inc src_pos & $ffff
        bra sw_loop

peek_byte:
        lda src_pos & $ffff
        cmp src_len & $ffff
        bcs pb_eof
        sep #$20
        ldx src_pos & $ffff
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        clc
        rts
pb_eof:
        sec
        rts

write_err:
        phx
        tax
        ply
        lda #2
        cop #IO_WRITE
        rts

msg_io:
        .byte "o65asm: i/o error", 13, 10
msg_io_len = * - msg_io

msg_asm:
        .byte "o65asm: syntax or table error", 13, 10
msg_asm_len = * - msg_asm

        .segment "DATA"
dpbase:      .word 0
src_len:     .word 0
src_pos:     .word 0
scan_pos:    .word 0
code_len:    .word 0
sym_cnt:     .word 0
pass_num:    .word 0
tok_len:     .word 0
num_acc:     .word 0
num_digits:  .word 0
tmp_off:     .word 0
sym_idx:     .word 0
m16_flag:    .word 0
x16_flag:    .word 0
width16_cur: .word 0
imm_op:      .word 0
abs_op:      .word 0
rel_op:      .word 0
op_val:      .word 0
tmp_byte:    .word 0

tok_buf:     .res SYM_LEN
sym_names:   .res MAX_SYM * SYM_LEN
sym_vals:    .res MAX_SYM * 2
src_buf:     .res MAX_SRC
out_code:    .res MAX_CODE
o65_hdr:     .res 32
o65_tlv:     .res 8
