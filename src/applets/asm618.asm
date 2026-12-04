; asm618.asm — Native 65816 assembler emitting .o65 format
; Reads input from fd 0 (stdin), writes .o65 image to fd 1 (stdout).

        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT = 4
IO_READ   = 64
IO_WRITE  = 66

PTR       = $10                 ; scratch dp cell for match_name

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
        bcc LBR1
        jmp fail_io
LBR1:

        ; Pass 1: collect labels and compute instruction/data sizes
        lda #1
        sta pass_num & $ffff
        lda #0                  ; 16-bit clear: emulator STZ stores one byte only
        sta src_pos & $ffff
        sta code_len & $ffff
        jsr run_pass
        bcc LBR2
        jmp fail_err
LBR2:

        ; Pass 2: emit machine code bytes into out_code
        lda #2
        sta pass_num & $ffff
        lda #0                  ; 16-bit clear: emulator STZ stores one byte only
        sta src_pos & $ffff
        sta code_len & $ffff
        jsr run_pass
        bcc LBR3
        jmp fail_err
LBR3:

        jsr emit_o65
        bcc LBR4
        jmp fail_io
LBR4:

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
        bcc LBR5
        jmp rs_ok
LBR5:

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
        bcc LBR6
        jmp rs_err
LBR6:
        cmp #0
        bne LBR7
        jmp rs_ok
LBR7:

        clc
        adc src_len & $ffff
        sta src_len & $ffff
        jmp rs_loop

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
        bcc LBR9
        jmp rp_done
LBR9:

        jsr skip_ws_inline
        jsr peek_byte
        bcs LBR10
        jmp rp_have_ch
LBR10:
        jmp rp_done

rp_have_ch:
        cmp #$000A
        bne LBR12
        jmp rp_next_line
LBR12:
        cmp #$000D
        bne LBR13
        jmp rp_next_line
LBR13:
        cmp #$003B              ; ';' comment
        bne LBR14
        jmp rp_skip_to_eol
LBR14:

        jsr try_label_def
        bcc LBR15
        jmp rp_err
LBR15:
        bne LBR16
        jmp rp_after_label
LBR16:
rp_stmt:
        jsr parse_token
        bne LBR17
        jmp rp_next_line
LBR17:

        jsr dispatch_stmt
        bcc LBR18
        jmp rp_err
LBR18:
        jmp rp_skip_to_eol

rp_after_label:
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR20
        jmp rp_done
LBR20:
        cmp #$000A
        bne LBR21
        jmp rp_next_line
LBR21:
        cmp #$000D
        bne LBR22
        jmp rp_next_line
LBR22:
        cmp #$003B
        bne LBR23
        jmp rp_skip_to_eol
LBR23:
        jmp rp_stmt               ; label + statement on one line

rp_skip_to_eol:
        jsr peek_byte
        bcc LBR25
        jmp rp_done
LBR25:
        cmp #$000A
        bne LBR26
        jmp rp_next_line
LBR26:
        inc src_pos & $ffff
        jmp rp_skip_to_eol

rp_next_line:
        inc src_pos & $ffff
        jmp rp_line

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
        bne LBR29
        jmp ds_nop
LBR29:
        jsr match_rts
        bne LBR30
        jmp ds_rts
LBR30:
        jsr match_clc
        bne LBR31
        jmp ds_clc
LBR31:
        jsr match_sec
        bne LBR32
        jmp ds_sec
LBR32:
        jsr match_pha
        bne LBR33
        jmp ds_pha
LBR33:
        jsr match_phx
        bne LBR34
        jmp ds_phx
LBR34:
        jsr match_phy
        bne LBR35
        jmp ds_phy
LBR35:
        jsr match_pla
        bne LBR36
        jmp ds_pla
LBR36:
        jsr match_plx
        bne LBR37
        jmp ds_plx
LBR37:
        jsr match_ply
        bne LBR38
        jmp ds_ply
LBR38:

        ; INC: implied ("INC" or "INC A") or abs/dp
        jsr match_inc
        bne LBR39
        jmp ds_inc
LBR39:

        ; Immediate 8-bit instructions: COP, SEP, REP
        jsr match_cop
        bne LBR40
        jmp ds_cop
LBR40:
        jsr match_sep
        bne LBR41
        jmp ds_sep
LBR41:
        jsr match_rep
        bne LBR42
        jmp ds_rep
LBR42:

        ; M-width immediate/abs/dp instructions: LDA, AND, ORA
        jsr match_lda
        bne LBR43
        jmp ds_lda
LBR43:
        jsr match_and
        bne LBR44
        jmp ds_and
LBR44:
        jsr match_ora
        bne LBR45
        jmp ds_ora
LBR45:

        ; X-width immediate/abs/dp instructions: LDX, LDY
        jsr match_ldx
        bne LBR46
        jmp ds_ldx
LBR46:
        jsr match_ldy
        bne LBR47
        jmp ds_ldy
LBR47:

        ; Store / jump / branch / directive
        jsr match_sta
        bne LBR48
        jmp ds_sta
LBR48:
        jsr match_stz
        bne LBR49
        jmp ds_stz
LBR49:
        jsr match_jsr
        bne LBR50
        jmp ds_jsr
LBR50:
        jsr match_bne
        bne LBR51
        jmp ds_bne
LBR51:
        jsr match_beq
        bne LBR52
        jmp ds_beq
LBR52:
        jsr match_bcs
        bne LBR53
        jmp ds_bcs
LBR53:
        jsr match_bcc
        bne LBR54
        jmp ds_bcc
LBR54:
        jsr match_bra
        bne LBR55
        jmp ds_bra
LBR55:
        jsr match_dot_byte
        bne LBR56
        jmp ds_dot_byte
LBR56:
        jsr match_dot_word
        bne LBR400
        jmp ds_dot_word
LBR400:
        jsr match_dot_res
        bne LBR401
        jmp ds_dot_res
LBR401:
        jsr match_dot_ascii
        bne LBR402
        jmp ds_dot_ascii
LBR402:
        ldx #(nm_adc & $ffff)
        jsr match_name
        bne LBR500
        jmp ds_adc
LBR500:
        ldx #(nm_sbc & $ffff)
        jsr match_name
        bne LBR501
        jmp ds_sbc
LBR501:
        ldx #(nm_cmp & $ffff)
        jsr match_name
        bne LBR502
        jmp ds_cmp
LBR502:
        ldx #(nm_eor & $ffff)
        jsr match_name
        bne LBR503
        jmp ds_eor
LBR503:
        ldx #(nm_bit & $ffff)
        jsr match_name
        bne LBR504
        jmp ds_bit
LBR504:
        ldx #(nm_cpx & $ffff)
        jsr match_name
        bne LBR505
        jmp ds_cpx
LBR505:
        ldx #(nm_cpy & $ffff)
        jsr match_name
        bne LBR506
        jmp ds_cpy
LBR506:
        ldx #(nm_stx & $ffff)
        jsr match_name
        bne LBR507
        jmp ds_stx
LBR507:
        ldx #(nm_sty & $ffff)
        jsr match_name
        bne LBR508
        jmp ds_sty
LBR508:
        ldx #(nm_jmp & $ffff)
        jsr match_name
        bne LBR509
        jmp ds_jmp
LBR509:
        ldx #(nm_inx & $ffff)
        jsr match_name
        bne LBR510
        jmp ds_inx
LBR510:
        ldx #(nm_iny & $ffff)
        jsr match_name
        bne LBR511
        jmp ds_iny
LBR511:
        ldx #(nm_dex & $ffff)
        jsr match_name
        bne LBR512
        jmp ds_dex
LBR512:
        ldx #(nm_dey & $ffff)
        jsr match_name
        bne LBR513
        jmp ds_dey
LBR513:
        ldx #(nm_tax & $ffff)
        jsr match_name
        bne LBR514
        jmp ds_tax
LBR514:
        ldx #(nm_txa & $ffff)
        jsr match_name
        bne LBR515
        jmp ds_txa
LBR515:
        ldx #(nm_tay & $ffff)
        jsr match_name
        bne LBR516
        jmp ds_tay
LBR516:
        ldx #(nm_tya & $ffff)
        jsr match_name
        bne LBR517
        jmp ds_tya
LBR517:
        ldx #(nm_tsx & $ffff)
        jsr match_name
        bne LBR518
        jmp ds_tsx
LBR518:
        ldx #(nm_txs & $ffff)
        jsr match_name
        bne LBR519
        jmp ds_txs
LBR519:
        ldx #(nm_clv & $ffff)
        jsr match_name
        bne LBR520
        jmp ds_clv
LBR520:
        ldx #(nm_cld & $ffff)
        jsr match_name
        bne LBR521
        jmp ds_cld
LBR521:
        ldx #(nm_sed & $ffff)
        jsr match_name
        bne LBR522
        jmp ds_sed
LBR522:
        ldx #(nm_cli & $ffff)
        jsr match_name
        bne LBR523
        jmp ds_cli
LBR523:
        ldx #(nm_sei & $ffff)
        jsr match_name
        bne LBR524
        jmp ds_sei
LBR524:
        ldx #(nm_dec & $ffff)
        jsr match_name
        bne LBR525
        jmp ds_dec
LBR525:
        ldx #(nm_asl & $ffff)
        jsr match_name
        bne LBR526
        jmp ds_asl
LBR526:
        ldx #(nm_lsr & $ffff)
        jsr match_name
        bne LBR527
        jmp ds_lsr
LBR527:
        ldx #(nm_rol & $ffff)
        jsr match_name
        bne LBR528
        jmp ds_rol
LBR528:
        ldx #(nm_ror & $ffff)
        jsr match_name
        bne LBR529
        jmp ds_ror
LBR529:
        ldx #(nm_bmi & $ffff)
        jsr match_name
        bne LBR530
        jmp ds_bmi
LBR530:
        ldx #(nm_bpl & $ffff)
        jsr match_name
        bne LBR531
        jmp ds_bpl
LBR531:
        ldx #(nm_bvc & $ffff)
        jsr match_name
        bne LBR532
        jmp ds_bvc
LBR532:
        ldx #(nm_bvs & $ffff)
        jsr match_name
        bne LBR533
        jmp ds_bvs
LBR533:

        sec
        rts

ds_dot_word:
        jsr skip_ws_inline
        jsr parse_num
        bcs dsw_fail
        sta op_val & $ffff
        jsr emit_byte_val
        bcs dsw_fail
        lda op_val+1 & $ffff
        jsr emit_byte_val
        bcs dsw_fail
        jsr skip_ws_inline
        jsr peek_byte
        bcs dsw_done
        cmp #$002C
        bne dsw_done
        inc src_pos & $ffff
        jmp ds_dot_word
dsw_done:
        clc
        rts

ds_dot_res:
        jsr skip_ws_inline
        jsr parse_num
        bcs dsw_fail
        sta res_cnt & $ffff
dsw_l:   lda res_cnt & $ffff
        beq dsw_done
        lda #0
        jsr emit_byte_val
        bcs dsw_fail
        dec res_cnt & $ffff
        jmp dsw_l

ds_dot_ascii:
        jsr skip_ws_inline
        jsr peek_byte
        bcs dsw_fail
        cmp #$0022              ; '"'
        bne dsw_fail
        inc src_pos & $ffff
dsa_l:  jsr peek_byte
        bcs dsa_done
        cmp #$0022
        beq dsa_done
        cmp #$000A
        beq dsw_fail
        sta tmp_byte & $ffff
        inc src_pos & $ffff
        lda tmp_byte & $ffff
        jsr emit_byte_val
        bcs dsw_fail
        jmp dsa_l
dsw_fail:
        jmp ds_fail
dsa_done:
        inc src_pos & $ffff
        clc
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
        bcc LBR410
        jmp ds_inc_impl
LBR410:
        cmp #$000A
        bne LBR411
        jmp ds_inc_impl
LBR411:
        cmp #$000D
        bne LBR412
        jmp ds_inc_impl
LBR412:
        cmp #$003B
        bne LBR60
        jmp ds_inc_impl
LBR60:
        cmp #$0041              ; 'A'
        bne LBR61
        jmp ds_inc_acc
LBR61:
        jsr parse_operand_addr
        bcc LBR62
        jmp ds_inc_err
LBR62:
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
        bcc LBR63
        jmp ds_fail
LBR63:
        pha
        lda #$0002
        jsr emit_byte_val
        pla
        jmp emit_byte_val

ds_sep:
        jsr parse_imm_val
        bcc LBR64
        jmp ds_fail
LBR64:
        sta op_val & $ffff
        and #$0020
        bne LBR65
        jmp ds_sep_chk_x
LBR65:
        stz m16_flag & $ffff
ds_sep_chk_x:
        lda op_val & $ffff
        and #$0010
        bne LBR66
        jmp ds_sep_emit
LBR66:
        stz x16_flag & $ffff
ds_sep_emit:
        lda #$00E2
        jsr emit_byte_val
        bcc LBR67
        jmp ds_fail
LBR67:
        lda op_val & $ffff
        jmp emit_byte_val

ds_rep:
        jsr parse_imm_val
        bcc LBR68
        jmp ds_fail
LBR68:
        sta op_val & $ffff
        and #$0020
        bne LBR69
        jmp ds_rep_chk_x
LBR69:
        lda #$0001
        sta m16_flag & $ffff
ds_rep_chk_x:
        lda op_val & $ffff
        and #$0010
        bne LBR70
        jmp ds_rep_emit
LBR70:
        lda #$0001
        sta x16_flag & $ffff
ds_rep_emit:
        lda #$00C2
        jsr emit_byte_val
        bcc LBR71
        jmp ds_fail
LBR71:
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
        bcc LBR72
        jmp ds_fail
LBR72:
        lda #$008D              ; STA abs
        jmp emit_op_addr16

ds_stz:
        jsr parse_operand_addr
        bcc LBR73
        jmp ds_fail
LBR73:
        lda #$009C              ; STZ abs
        jmp emit_op_addr16

ds_jsr:
        jsr parse_operand_addr
        bcc LBR74
        jmp ds_fail
LBR74:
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
ds_bmi:
        lda #$0030
        jmp emit_rel8
ds_bpl:
        lda #$0010
        jmp emit_rel8
ds_bvc:
        lda #$0050
        jmp emit_rel8
ds_bvs:
        lda #$0070
        jmp emit_rel8

ds_adc:
        lda #$0069              ; ADC #imm
        sta imm_op & $ffff
        lda #$006D              ; ADC abs
        sta abs_op & $ffff
        lda m16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg
ds_sbc:
        lda #$00E9
        sta imm_op & $ffff
        lda #$00ED
        sta abs_op & $ffff
        lda m16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg
ds_cmp:
        lda #$00C9
        sta imm_op & $ffff
        lda #$00CD
        sta abs_op & $ffff
        lda m16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg
ds_eor:
        lda #$0049
        sta imm_op & $ffff
        lda #$004D
        sta abs_op & $ffff
        lda m16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg
ds_bit:
        lda #$0089
        sta imm_op & $ffff
        lda #$002C
        sta abs_op & $ffff
        lda m16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg
ds_cpx:
        lda #$00E0
        sta imm_op & $ffff
        lda #$00EC
        sta abs_op & $ffff
        lda x16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg
ds_cpy:
        lda #$00C0
        sta imm_op & $ffff
        lda #$00CC
        sta abs_op & $ffff
        lda x16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg
ds_stx:
        jsr parse_operand_addr
        bcs sx_fail
        lda #$008E              ; STX abs
        jmp emit_op_addr16
ds_sty:
        jsr parse_operand_addr
        bcs sx_fail
        lda #$008C              ; STY abs
        jmp emit_op_addr16
ds_jmp:
        jsr parse_operand_addr
        bcs sx_fail
        lda #$004C              ; JMP abs
        jmp emit_op_addr16

sx_fail:
        jmp ds_fail
ds_inx:
        lda #$00E8
        jmp emit_byte_val
ds_iny:
        lda #$00C8
        jmp emit_byte_val
ds_dex:
        lda #$00CA
        jmp emit_byte_val
ds_dey:
        lda #$0088
        jmp emit_byte_val
ds_tax:
        lda #$00AA
        jmp emit_byte_val
ds_txa:
        lda #$008A
        jmp emit_byte_val
ds_tay:
        lda #$00A8
        jmp emit_byte_val
ds_tya:
        lda #$0098
        jmp emit_byte_val
ds_tsx:
        lda #$00BA
        jmp emit_byte_val
ds_txs:
        lda #$009A
        jmp emit_byte_val
ds_clv:
        lda #$00B8
        jmp emit_byte_val
ds_cld:
        lda #$00D8
        jmp emit_byte_val
ds_sed:
        lda #$00F8
        jmp emit_byte_val
ds_cli:
        lda #$0058
        jmp emit_byte_val
ds_sei:
        lda #$0078
        jmp emit_byte_val

; ds_acc_or_abs: 'A' -> acc opcode in imm_op, else abs opcode in abs_op
ds_dec:
        jmp dec_lookup               ; tail: acc_or_abs emits and returns
ds_asl:
        jmp asl_lookup               ; tail: acc_or_abs emits and returns
ds_lsr:
        jmp lsr_lookup               ; tail: acc_or_abs emits and returns
ds_rol:
        jmp rol_lookup               ; tail: acc_or_abs emits and returns
ds_ror:
        jmp ror_lookup               ; tail: acc_or_abs emits and returns

; acc_or_abs pattern: A-operand -> acc opcode, else parse addr -> abs opcode.
; Uses imm_op/abs_op as scratch for the two opcodes; returns via emit_op_addr16
; for abs, emit_byte_val for acc. Shared helper: acc_or_abs (X=acc op, Y=abs op)
acc_or_abs:
        stx imm_op & $ffff
        sty abs_op & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcs aoa_err
        cmp #$0041              ; 'A'
        beq aoa_acc
        cmp #$0061              ; 'a'
        beq aoa_acc
        jsr parse_operand_addr
        bcs aoa_err
        lda abs_op & $ffff
        jmp emit_op_addr16
aoa_acc:
        inc src_pos & $ffff
        lda imm_op & $ffff
        jmp emit_byte_val
aoa_err:
        sec
        rts
dec_lookup:
        ldx #$003A              ; DEC A
        ldy #$00CE              ; DEC abs
        jsr acc_or_abs
        rts
asl_lookup:
        ldx #$000A
        ldy #$000E
        jsr acc_or_abs
        rts
lsr_lookup:
        ldx #$004A
        ldy #$004E
        jsr acc_or_abs
        rts
rol_lookup:
        ldx #$002A
        ldy #$002E
        jsr acc_or_abs
        rts
ror_lookup:
        ldx #$006A
        ldy #$006E
        jsr acc_or_abs
        rts

ds_dot_byte:
        jsr skip_ws_inline
        jsr parse_num
        bcc LBR75
        jmp ds_fail
LBR75:
        jsr emit_byte_val
        bcs ds_fail
        jsr skip_ws_inline
        jsr peek_byte
        bcs LBR75c
        cmp #$002C              ; ',' -> another value
        bne LBR75c
        inc src_pos & $ffff
        jmp ds_dot_byte
LBR75c:
        clc
        rts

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
        bcc LBR76
        jmp emx_err
LBR76:
        cmp #$0023              ; '#'
        bne LBR77
        jmp emx_imm
LBR77:

        jsr parse_operand_addr
        bcc LBR78
        jmp emx_err
LBR78:
        lda abs_op & $ffff
        jmp emit_op_addr16

emx_imm:
        inc src_pos & $ffff
        jsr parse_num
        bcc LBR79
        jmp emx_err
LBR79:
        sta op_val & $ffff

        lda imm_op & $ffff
        jsr emit_byte_val
        bcc LBR80
        jmp emx_err
LBR80:

        lda op_val & $ffff
        jsr emit_byte_val
        bcc LBR81
        jmp emx_err
LBR81:

        lda width16_cur & $ffff
        bne LBR82
        jmp emx_done
LBR82:
        lda op_val+1 & $ffff
        jsr emit_byte_val
        bcc LBR83
        jmp emx_err
LBR83:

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
        bcc LBR84
        jmp piv_err
LBR84:
        cmp #$0023              ; '#'
        beq LBR85
        jmp piv_err
LBR85:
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
        bcs LBR86
        jmp poa_have_num
LBR86:

        jsr parse_token
        bne LBR87
        jmp poa_err
LBR87:

        jsr lookup_symbol
        bcs LBR88
        jmp poa_have_sym
LBR88:

        lda pass_num & $ffff
        cmp #1
        beq LBR89
        jmp poa_err
LBR89:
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
        bcc LBR90
        jmp eoa_err
LBR90:
        lda op_val & $ffff
        jsr emit_byte_val
        bcc LBR91
        jmp eoa_err
LBR91:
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
        bcc LBR92
        jmp er_err
LBR92:

        lda op_val & $ffff
        sec
        sbc code_len & $ffff
        sec
        sbc #2
        sta op_val & $ffff

        lda rel_op & $ffff
        jsr emit_byte_val
        bcc LBR93
        jmp er_err
LBR93:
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
        bcc LBR94
        jmp ebv_full
LBR94:

        sta tmp_byte & $ffff
        lda pass_num & $ffff
        cmp #2
        beq LBR95
        jmp ebv_inc
LBR95:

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
        bcc LBR96
        jmp tl_not_label
LBR96:

        ldx scan_pos & $ffff
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF

        cmp #$003A              ; ':'
        bne LBR97
        jmp tl_found_colon
LBR97:
        cmp #$0020
        bne LBR98
        jmp tl_not_label
LBR98:
        cmp #$0009
        bne LBR99
        jmp tl_not_label
LBR99:
        cmp #$000A
        bne LBR100
        jmp tl_not_label
LBR100:
        cmp #$000D
        bne LBR101
        jmp tl_not_label
LBR101:
        cmp #$003B
        bne LBR102
        jmp tl_not_label
LBR102:

        lda tok_len & $ffff
        cmp #(SYM_LEN - 1)
        bcc LBR103
        jmp tl_err
LBR103:

        ldx scan_pos & $ffff
        sep #$20
        lda src_buf & $ffff,x
        ldx tok_len & $ffff
        sta tok_buf & $ffff,x
        rep #$30
        inc tok_len & $ffff
        inc scan_pos & $ffff
        jmp tl_scan

tl_found_colon:
        lda tok_len & $ffff
        bne LBR105
        jmp tl_err
LBR105:

        lda pass_num & $ffff
        cmp #1
        beq LBR106
        jmp tl_adv
LBR106:

        jsr add_symbol
        bcc LBR107
        jmp tl_err
LBR107:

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
        bcc LBR108
        jmp as_full
LBR108:

        asl a
        asl a
        asl a
        asl a
        sta tmp_off & $ffff

        ldx #0
as_copy:
        cpx tok_len & $ffff
        bcc LBR109
        jmp as_pad
LBR109:

        sep #$20
        lda tok_buf & $ffff,x
        phx
        pha                     ; keep data byte: txa below clobbers A
        txa
        clc
        adc tmp_off & $ffff
        tax
        pla
        sta sym_names & $ffff,x
        plx
        rep #$30
        jmp as_next

as_pad:
        sep #$20
        phx
        txa
        clc
        adc tmp_off & $ffff
        tax
        plx
        lda #0
        sta sym_names & $ffff,x
        rep #$30

as_next:
        inx
        cpx #SYM_LEN
        bcs LBR111
        jmp as_copy
LBR111:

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
        bcc LBR112
        jmp ls_miss
LBR112:

        asl a
        asl a
        asl a
        asl a
        sta tmp_off & $ffff

        ldx #0
ls_cmp:
        cpx tok_len & $ffff
        bne LBR113
        jmp ls_check_end
LBR113:

        sep #$20
        lda tok_buf & $ffff,x
        phx
        pha                     ; keep data byte: txa below clobbers A
        txa
        clc
        adc tmp_off & $ffff
        tax
        pla
        cmp sym_names & $ffff,x
        beq LBR114              ; test before plx: PLX sets Z from pulled X
        plx
        rep #$30
        jmp ls_next
LBR114:
        plx
        rep #$30
        inx
        jmp ls_cmp

ls_check_end:
        sep #$20
        txa
        clc
        adc tmp_off & $ffff
        tax
        lda sym_names & $ffff,x
        rep #$30
        and #$00FF
        beq LBR116
        jmp ls_next
LBR116:

        ldx sym_idx & $ffff
        txa
        asl a
        tax
        lda sym_vals & $ffff,x
        clc
        rts

ls_next:
        inc sym_idx & $ffff
        jmp ls_loop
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
        bcc LBR118
        jmp pt_end
LBR118:
        cmp #$0021
        bcs LBR119
        jmp pt_end
LBR119:
        cmp #$003B
        bne LBR120
        jmp pt_end
LBR120:

        cmp #$0061
        bcs LBR121
        jmp pt_store
LBR121:
        cmp #$007B
        bcc LBR122
        jmp pt_store
LBR122:
        sec
        sbc #$0020

pt_store:
        ldx tok_len & $ffff
        cpx #(SYM_LEN - 1)
        bcc LBR123
        jmp pt_adv
LBR123:
        sep #$20
        sta tok_buf & $ffff,x
        rep #$30
        inc tok_len & $ffff

pt_adv:
        inc src_pos & $ffff
        jmp pt_loop

pt_end:
        ldx tok_len & $ffff
        sep #$20
        lda #0
        sta tok_buf & $ffff,x
        rep #$30
        lda tok_len & $ffff
        rts

parse_num:
        lda #0                  ; 16-bit clear: emulator STZ stores one byte only
        sta num_acc & $ffff
        sta num_digits & $ffff

        jsr peek_byte
        bcc LBR125
        jmp pn_fail
LBR125:
        cmp #$0024              ; '$' hex
        beq LBR126
        jmp pn_dec_loop
LBR126:

        inc src_pos & $ffff
pn_hex_loop:
        jsr peek_byte
        bcc LBR127
        jmp pn_check_cnt
LBR127:
        cmp #$0030
        bcs LBR128
        jmp pn_check_cnt
LBR128:
        cmp #$003A
        bcs LBR129
        jmp pn_hex_0_9
LBR129:
        cmp #$0041
        bcs LBR130
        jmp pn_check_cnt
LBR130:
        cmp #$0047
        bcs LBR131
        jmp pn_hex_A_F
LBR131:
        cmp #$0061
        bcs LBR132
        jmp pn_check_cnt
LBR132:
        cmp #$0067
        bcc LBR133
        jmp pn_check_cnt
LBR133:
        sec
        sbc #$0057
        jmp pn_hex_add
pn_hex_A_F:
        sec
        sbc #$0037
        jmp pn_hex_add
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
        jmp pn_hex_loop

pn_dec_loop:
        jsr peek_byte
        bcc LBR137
        jmp pn_check_cnt
LBR137:
        cmp #$0030
        bcs LBR138
        jmp pn_check_cnt
LBR138:
        cmp #$003A
        bcc LBR139
        jmp pn_check_cnt
LBR139:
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
        jmp pn_dec_loop

pn_check_cnt:
        lda num_digits & $ffff
        bne LBR141
        jmp pn_fail
LBR141:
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
        beq LBR142
        jmp mn_no
LBR142:
        sep #$20
        lda tok_buf & $ffff
        cmp #'N'
        beq LBR143
        jmp mn_no8
LBR143:
        lda tok_buf+1 & $ffff
        cmp #'O'
        beq LBR144
        jmp mn_no8
LBR144:
        lda tok_buf+2 & $ffff
        cmp #'P'
        beq LBR145
        jmp mn_no8
LBR145:
        rep #$30
        lda #0
        rts

match_rts:
        lda tok_len & $ffff
        cmp #3
        beq LBR146
        jmp mn_no
LBR146:
        sep #$20
        lda tok_buf & $ffff
        cmp #'R'
        beq LBR147
        jmp mn_no8
LBR147:
        lda tok_buf+1 & $ffff
        cmp #'T'
        beq LBR148
        jmp mn_no8
LBR148:
        lda tok_buf+2 & $ffff
        cmp #'S'
        beq LBR149
        jmp mn_no8
LBR149:
        rep #$30
        lda #0
        rts

match_clc:
        lda tok_len & $ffff
        cmp #3
        beq LBR150
        jmp mn_no
LBR150:
        sep #$20
        lda tok_buf & $ffff
        cmp #'C'
        beq LBR151
        jmp mn_no8
LBR151:
        lda tok_buf+1 & $ffff
        cmp #'L'
        beq LBR152
        jmp mn_no8
LBR152:
        lda tok_buf+2 & $ffff
        cmp #'C'
        beq LBR153
        jmp mn_no8
LBR153:
        rep #$30
        lda #0
        rts

match_sec:
        lda tok_len & $ffff
        cmp #3
        beq LBR154
        jmp mn_no
LBR154:
        sep #$20
        lda tok_buf & $ffff
        cmp #'S'
        beq LBR155
        jmp mn_no8
LBR155:
        lda tok_buf+1 & $ffff
        cmp #'E'
        beq LBR156
        jmp mn_no8
LBR156:
        lda tok_buf+2 & $ffff
        cmp #'C'
        beq LBR157
        jmp mn_no8
LBR157:
        rep #$30
        lda #0
        rts

match_pha:
        lda tok_len & $ffff
        cmp #3
        beq LBR158
        jmp mn_no
LBR158:
        sep #$20
        lda tok_buf & $ffff
        cmp #'P'
        beq LBR159
        jmp mn_no8
LBR159:
        lda tok_buf+1 & $ffff
        cmp #'H'
        beq LBR160
        jmp mn_no8
LBR160:
        lda tok_buf+2 & $ffff
        cmp #'A'
        beq LBR161
        jmp mn_no8
LBR161:
        rep #$30
        lda #0
        rts

match_phx:
        lda tok_len & $ffff
        cmp #3
        beq LBR162
        jmp mn_no
LBR162:
        sep #$20
        lda tok_buf & $ffff
        cmp #'P'
        beq LBR163
        jmp mn_no8
LBR163:
        lda tok_buf+1 & $ffff
        cmp #'H'
        beq LBR164
        jmp mn_no8
LBR164:
        lda tok_buf+2 & $ffff
        cmp #'X'
        beq LBR165
        jmp mn_no8
LBR165:
        rep #$30
        lda #0
        rts

match_phy:
        lda tok_len & $ffff
        cmp #3
        beq LBR166
        jmp mn_no
LBR166:
        sep #$20
        lda tok_buf & $ffff
        cmp #'P'
        beq LBR167
        jmp mn_no8
LBR167:
        lda tok_buf+1 & $ffff
        cmp #'H'
        beq LBR168
        jmp mn_no8
LBR168:
        lda tok_buf+2 & $ffff
        cmp #'Y'
        beq LBR169
        jmp mn_no8
LBR169:
        rep #$30
        lda #0
        rts

match_pla:
        lda tok_len & $ffff
        cmp #3
        beq LBR170
        jmp mn_no
LBR170:
        sep #$20
        lda tok_buf & $ffff
        cmp #'P'
        beq LBR171
        jmp mn_no8
LBR171:
        lda tok_buf+1 & $ffff
        cmp #'L'
        beq LBR172
        jmp mn_no8
LBR172:
        lda tok_buf+2 & $ffff
        cmp #'A'
        beq LBR173
        jmp mn_no8
LBR173:
        rep #$30
        lda #0
        rts

match_plx:
        lda tok_len & $ffff
        cmp #3
        beq LBR174
        jmp mn_no
LBR174:
        sep #$20
        lda tok_buf & $ffff
        cmp #'P'
        beq LBR175
        jmp mn_no8
LBR175:
        lda tok_buf+1 & $ffff
        cmp #'L'
        beq LBR176
        jmp mn_no8
LBR176:
        lda tok_buf+2 & $ffff
        cmp #'X'
        beq LBR177
        jmp mn_no8
LBR177:
        rep #$30
        lda #0
        rts

match_ply:
        lda tok_len & $ffff
        cmp #3
        beq LBR178
        jmp mn_no
LBR178:
        sep #$20
        lda tok_buf & $ffff
        cmp #'P'
        beq LBR179
        jmp mn_no8
LBR179:
        lda tok_buf+1 & $ffff
        cmp #'L'
        beq LBR180
        jmp mn_no8
LBR180:
        lda tok_buf+2 & $ffff
        cmp #'Y'
        beq LBR181
        jmp mn_no8
LBR181:
        rep #$30
        lda #0
        rts

match_inc:
        lda tok_len & $ffff
        cmp #3
        beq LBR182
        jmp mn_no
LBR182:
        sep #$20
        lda tok_buf & $ffff
        cmp #'I'
        beq LBR183
        jmp mn_no8
LBR183:
        lda tok_buf+1 & $ffff
        cmp #'N'
        beq LBR184
        jmp mn_no8
LBR184:
        lda tok_buf+2 & $ffff
        cmp #'C'
        beq LBR185
        jmp mn_no8
LBR185:
        rep #$30
        lda #0
        rts

match_cop:
        lda tok_len & $ffff
        cmp #3
        beq LBR186
        jmp mn_no
LBR186:
        sep #$20
        lda tok_buf & $ffff
        cmp #'C'
        beq LBR187
        jmp mn_no8
LBR187:
        lda tok_buf+1 & $ffff
        cmp #'O'
        beq LBR188
        jmp mn_no8
LBR188:
        lda tok_buf+2 & $ffff
        cmp #'P'
        beq LBR189
        jmp mn_no8
LBR189:
        rep #$30
        lda #0
        rts

match_sep:
        lda tok_len & $ffff
        cmp #3
        beq LBR190
        jmp mn_no
LBR190:
        sep #$20
        lda tok_buf & $ffff
        cmp #'S'
        beq LBR191
        jmp mn_no8
LBR191:
        lda tok_buf+1 & $ffff
        cmp #'E'
        beq LBR192
        jmp mn_no8
LBR192:
        lda tok_buf+2 & $ffff
        cmp #'P'
        beq LBR193
        jmp mn_no8
LBR193:
        rep #$30
        lda #0
        rts

match_rep:
        lda tok_len & $ffff
        cmp #3
        beq LBR194
        jmp mn_no
LBR194:
        sep #$20
        lda tok_buf & $ffff
        cmp #'R'
        beq LBR195
        jmp mn_no8
LBR195:
        lda tok_buf+1 & $ffff
        cmp #'E'
        beq LBR196
        jmp mn_no8
LBR196:
        lda tok_buf+2 & $ffff
        cmp #'P'
        beq LBR197
        jmp mn_no8
LBR197:
        rep #$30
        lda #0
        rts

match_lda:
        lda tok_len & $ffff
        cmp #3
        beq LBR198
        jmp mn_no
LBR198:
        sep #$20
        lda tok_buf & $ffff
        cmp #'L'
        beq LBR199
        jmp mn_no8
LBR199:
        lda tok_buf+1 & $ffff
        cmp #'D'
        beq LBR200
        jmp mn_no8
LBR200:
        lda tok_buf+2 & $ffff
        cmp #'A'
        beq LBR201
        jmp mn_no8
LBR201:
        rep #$30
        lda #0
        rts

match_and:
        lda tok_len & $ffff
        cmp #3
        beq LBR202
        jmp mn_no
LBR202:
        sep #$20
        lda tok_buf & $ffff
        cmp #'A'
        beq LBR203
        jmp mn_no8
LBR203:
        lda tok_buf+1 & $ffff
        cmp #'N'
        beq LBR204
        jmp mn_no8
LBR204:
        lda tok_buf+2 & $ffff
        cmp #'D'
        beq LBR205
        jmp mn_no8
LBR205:
        rep #$30
        lda #0
        rts

match_ora:
        lda tok_len & $ffff
        cmp #3
        beq LBR206
        jmp mn_no
LBR206:
        sep #$20
        lda tok_buf & $ffff
        cmp #'O'
        beq LBR207
        jmp mn_no8
LBR207:
        lda tok_buf+1 & $ffff
        cmp #'R'
        beq LBR208
        jmp mn_no8
LBR208:
        lda tok_buf+2 & $ffff
        cmp #'A'
        beq LBR209
        jmp mn_no8
LBR209:
        rep #$30
        lda #0
        rts

match_ldx:
        lda tok_len & $ffff
        cmp #3
        beq LBR210
        jmp mn_no
LBR210:
        sep #$20
        lda tok_buf & $ffff
        cmp #'L'
        beq LBR211
        jmp mn_no8
LBR211:
        lda tok_buf+1 & $ffff
        cmp #'D'
        beq LBR212
        jmp mn_no8
LBR212:
        lda tok_buf+2 & $ffff
        cmp #'X'
        beq LBR213
        jmp mn_no8
LBR213:
        rep #$30
        lda #0
        rts

match_ldy:
        lda tok_len & $ffff
        cmp #3
        beq LBR214
        jmp mn_no
LBR214:
        sep #$20
        lda tok_buf & $ffff
        cmp #'L'
        beq LBR215
        jmp mn_no8
LBR215:
        lda tok_buf+1 & $ffff
        cmp #'D'
        beq LBR216
        jmp mn_no8
LBR216:
        lda tok_buf+2 & $ffff
        cmp #'Y'
        beq LBR217
        jmp mn_no8
LBR217:
        rep #$30
        lda #0
        rts

match_sta:
        lda tok_len & $ffff
        cmp #3
        beq LBR218
        jmp mn_no
LBR218:
        sep #$20
        lda tok_buf & $ffff
        cmp #'S'
        beq LBR219
        jmp mn_no8
LBR219:
        lda tok_buf+1 & $ffff
        cmp #'T'
        beq LBR220
        jmp mn_no8
LBR220:
        lda tok_buf+2 & $ffff
        cmp #'A'
        beq LBR221
        jmp mn_no8
LBR221:
        rep #$30
        lda #0
        rts

match_stz:
        lda tok_len & $ffff
        cmp #3
        beq LBR222
        jmp mn_no
LBR222:
        sep #$20
        lda tok_buf & $ffff
        cmp #'S'
        beq LBR223
        jmp mn_no8
LBR223:
        lda tok_buf+1 & $ffff
        cmp #'T'
        beq LBR224
        jmp mn_no8
LBR224:
        lda tok_buf+2 & $ffff
        cmp #'Z'
        beq LBR225
        jmp mn_no8
LBR225:
        rep #$30
        lda #0
        rts

match_jsr:
        lda tok_len & $ffff
        cmp #3
        beq LBR226
        jmp mn_no
LBR226:
        sep #$20
        lda tok_buf & $ffff
        cmp #'J'
        beq LBR227
        jmp mn_no8
LBR227:
        lda tok_buf+1 & $ffff
        cmp #'S'
        beq LBR228
        jmp mn_no8
LBR228:
        lda tok_buf+2 & $ffff
        cmp #'R'
        beq LBR229
        jmp mn_no8
LBR229:
        rep #$30
        lda #0
        rts

match_bne:
        lda tok_len & $ffff
        cmp #3
        beq LBR230
        jmp mn_no
LBR230:
        sep #$20
        lda tok_buf & $ffff
        cmp #'B'
        beq LBR231
        jmp mn_no8
LBR231:
        lda tok_buf+1 & $ffff
        cmp #'N'
        beq LBR232
        jmp mn_no8
LBR232:
        lda tok_buf+2 & $ffff
        cmp #'E'
        beq LBR233
        jmp mn_no8
LBR233:
        rep #$30
        lda #0
        rts

match_beq:
        lda tok_len & $ffff
        cmp #3
        beq LBR234
        jmp mn_no
LBR234:
        sep #$20
        lda tok_buf & $ffff
        cmp #'B'
        beq LBR235
        jmp mn_no8
LBR235:
        lda tok_buf+1 & $ffff
        cmp #'E'
        beq LBR236
        jmp mn_no8
LBR236:
        lda tok_buf+2 & $ffff
        cmp #'Q'
        beq LBR237
        jmp mn_no8
LBR237:
        rep #$30
        lda #0
        rts

match_bcs:
        lda tok_len & $ffff
        cmp #3
        beq LBR238
        jmp mn_no
LBR238:
        sep #$20
        lda tok_buf & $ffff
        cmp #'B'
        beq LBR239
        jmp mn_no8
LBR239:
        lda tok_buf+1 & $ffff
        cmp #'C'
        beq LBR240
        jmp mn_no8
LBR240:
        lda tok_buf+2 & $ffff
        cmp #'S'
        beq LBR241
        jmp mn_no8
LBR241:
        rep #$30
        lda #0
        rts

match_bcc:
        lda tok_len & $ffff
        cmp #3
        beq LBR242
        jmp mn_no
LBR242:
        sep #$20
        lda tok_buf & $ffff
        cmp #'B'
        beq LBR243
        jmp mn_no8
LBR243:
        lda tok_buf+1 & $ffff
        cmp #'C'
        beq LBR244
        jmp mn_no8
LBR244:
        lda tok_buf+2 & $ffff
        cmp #'C'
        beq LBR245
        jmp mn_no8
LBR245:
        rep #$30
        lda #0
        rts

match_bra:
        lda tok_len & $ffff
        cmp #3
        beq LBR246
        jmp mn_no
LBR246:
        sep #$20
        lda tok_buf & $ffff
        cmp #'B'
        beq LBR247
        jmp mn_no8
LBR247:
        lda tok_buf+1 & $ffff
        cmp #'R'
        beq LBR248
        jmp mn_no8
LBR248:
        lda tok_buf+2 & $ffff
        cmp #'A'
        beq LBR249
        jmp mn_no8
LBR249:
        rep #$30
        lda #0
        rts

match_dot_byte:
        lda tok_len & $ffff
        cmp #5
        beq LBR250
        jmp mn_no
LBR250:
        sep #$20
        lda tok_buf & $ffff
        cmp #'.'
        beq LBR251
        jmp mn_no8
LBR251:
        lda tok_buf+1 & $ffff
        cmp #'B'
        beq LBR252
        jmp mn_no8
LBR252:
        lda tok_buf+2 & $ffff
        cmp #'Y'
        beq LBR253
        jmp mn_no8
LBR253:
        lda tok_buf+3 & $ffff
        cmp #'T'
        beq LBR254
        jmp mn_no8
LBR254:
        lda tok_buf+4 & $ffff
        cmp #'E'
        beq LBR255
        jmp mn_no8
LBR255:
        rep #$30
        lda #0
        rts

mn_no8:
        rep #$30
mn_no:
        lda #1
        rts

; match_name: X = name ptr (DATA, null-terminated). A=0 on match, 1 else.
match_name:
        stx PTR                 ; dp cell
        ldy #0
        sep #$20
mnm_l:  lda (PTR),y
        beq mnm_end
        cpy tok_len & $ffff
        bcs mnm_no
        cmp tok_buf & $ffff,y
        bne mnm_no
        iny
        jmp mnm_l
mnm_end:
        cpy tok_len & $ffff
        bne mnm_no
        rep #$30
        lda #0
        rts
mnm_no: rep #$30
        lda #1
        rts

match_dot_word:
        lda tok_len & $ffff
        cmp #5
        beq LBR300
        jmp mn_no
LBR300:
        sep #$20
        lda tok_buf & $ffff
        cmp #'.'
        beq LBR301
        jmp mn_no8
LBR301:
        lda tok_buf+1 & $ffff
        cmp #'W'
        beq LBR302
        jmp mn_no8
LBR302:
        lda tok_buf+2 & $ffff
        cmp #'O'
        beq LBR303
        jmp mn_no8
LBR303:
        lda tok_buf+3 & $ffff
        cmp #'R'
        beq LBR304
        jmp mn_no8
LBR304:
        lda tok_buf+4 & $ffff
        cmp #'D'
        beq LBR305
        jmp mn_no8
LBR305:
        rep #$30
        lda #0
        rts

match_dot_res:
        lda tok_len & $ffff
        cmp #4
        beq LBR306
        jmp mn_no
LBR306:
        sep #$20
        lda tok_buf & $ffff
        cmp #'.'
        beq LBR307
        jmp mn_no8
LBR307:
        lda tok_buf+1 & $ffff
        cmp #'R'
        beq LBR308
        jmp mn_no8
LBR308:
        lda tok_buf+2 & $ffff
        cmp #'E'
        beq LBR309
        jmp mn_no8
LBR309:
        lda tok_buf+3 & $ffff
        cmp #'S'
        beq LBR310
        jmp mn_no8
LBR310:
        rep #$30
        lda #0
        rts

match_dot_ascii:
        lda tok_len & $ffff
        cmp #6
        beq LBR311
        jmp mn_no
LBR311:
        sep #$20
        lda tok_buf & $ffff
        cmp #'.'
        beq LBR312
        jmp mn_no8
LBR312:
        lda tok_buf+1 & $ffff
        cmp #'A'
        beq LBR313
        jmp mn_no8
LBR313:
        lda tok_buf+2 & $ffff
        cmp #'S'
        beq LBR314
        jmp mn_no8
LBR314:
        lda tok_buf+3 & $ffff
        cmp #'C'
        beq LBR315
        jmp mn_no8
LBR315:
        lda tok_buf+4 & $ffff
        cmp #'I'
        beq LBR316
        jmp mn_no8
LBR316:
        lda tok_buf+5 & $ffff
        cmp #'I'
        beq LBR317
        jmp mn_no8
LBR317:
        rep #$30
        lda #0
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
        bcs LBR256
        jmp eo_zero_hdr
LBR256:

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
        lda #$8A                ; mode word hi: CPU65816(bit15) | simple(bit11) | bsszero(bit9)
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
        bcc LBR257
        jmp eo_err
LBR257:

        lda #1
        ldx #(o65_tlv & $ffff)
        ldy #7
        cop #IO_WRITE
        bcc LBR258
        jmp eo_err
LBR258:

        lda code_len & $ffff
        bne LBR259
        jmp eo_ok
LBR259:
        tay
        lda #1
        ldx #(out_code & $ffff)
        cop #IO_WRITE
        bcc LBR260
        jmp eo_err
LBR260:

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
        bcc LBR261
        jmp sw_done
LBR261:
        cmp #$0020
        bne LBR262
        jmp sw_adv
LBR262:
        cmp #$0009
        bne LBR263
        jmp sw_adv
LBR263:
sw_done:
        rts
sw_adv:
        inc src_pos & $ffff
        jmp sw_loop

peek_byte:
        lda src_pos & $ffff
        cmp src_len & $ffff
        bcc LBR265
        jmp pb_eof
LBR265:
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
        .byte "asm618: i/o error", 13, 10
msg_io_len = * - msg_io

msg_asm:
        .byte "asm618: syntax or table error", 13, 10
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
res_cnt:     .word 0

nm_adc:      .byte "ADC",0
nm_sbc:      .byte "SBC",0
nm_cmp:      .byte "CMP",0
nm_eor:      .byte "EOR",0
nm_bit:      .byte "BIT",0
nm_cpx:      .byte "CPX",0
nm_cpy:      .byte "CPY",0
nm_stx:      .byte "STX",0
nm_sty:      .byte "STY",0
nm_jmp:      .byte "JMP",0
nm_inx:      .byte "INX",0
nm_iny:      .byte "INY",0
nm_dex:      .byte "DEX",0
nm_dey:      .byte "DEY",0
nm_tax:      .byte "TAX",0
nm_txa:      .byte "TXA",0
nm_tay:      .byte "TAY",0
nm_tya:      .byte "TYA",0
nm_tsx:      .byte "TSX",0
nm_txs:      .byte "TXS",0
nm_clv:      .byte "CLV",0
nm_cld:      .byte "CLD",0
nm_sed:      .byte "SED",0
nm_cli:      .byte "CLI",0
nm_sei:      .byte "SEI",0
nm_dec:      .byte "DEC",0
nm_asl:      .byte "ASL",0
nm_lsr:      .byte "LSR",0
nm_rol:      .byte "ROL",0
nm_ror:      .byte "ROR",0
nm_bmi:      .byte "BMI",0
nm_bpl:      .byte "BPL",0
nm_bvc:      .byte "BVC",0
nm_bvs:      .byte "BVS",0

tok_buf:     .res SYM_LEN
sym_names:   .res MAX_SYM * SYM_LEN
sym_vals:    .res MAX_SYM * 2
src_buf:     .res MAX_SRC
out_code:    .res MAX_CODE
o65_hdr:     .res 32
o65_tlv:     .res 8
