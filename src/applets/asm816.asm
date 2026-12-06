; asm816.asm — Native 65816 assembler emitting .o65 format
; Reads input from fd 0 (stdin), writes .o65 image to fd 1 (stdout).

        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT = 4
IO_READ   = 64
IO_WRITE  = 66

PTR       = $10                 ; scratch dp cell for match_name

MAX_SRC   = 16384
MAX_SYM   = 256
MAX_CODE  = 16384
SYM_LEN   = 32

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
        lda #(msg_line & $ffff)
        ldx #msg_line_len
        jsr write_err
        stz hex_ix & $ffff
        lda cur_line & $ffff
        jsr hex4
        lda #1
        ldx #(hexbuf & $ffff)
        ldy #4
        cop #IO_WRITE
        lda #(msg_crlf & $ffff)
        ldx #msg_crlf_len
        jsr write_err
        jsr err_show_line
        lda #(msg_pass & $ffff)
        ldx #msg_pass_len
        jsr write_err
        lda pass_num & $ffff
        and #$00FF
        clc
        adc #$30
        ldx #0
        sep #$20
        sta hexbuf & $ffff,x
        rep #$30
        lda #1
        ldx #(hexbuf & $ffff)
        ldy #1
        cop #IO_WRITE
        lda #(msg_tok & $ffff)
        ldx #msg_tok_len
        jsr write_err
        lda src_pos & $ffff
        cmp src_len & $ffff
        bcc LBR950
        lda src_len & $ffff
LBR950: clc
        adc #(src_buf & $ffff)
        tax                     ; X = src_buf + src_pos
        lda src_len & $ffff
        sec
        sbc src_pos & $ffff
        cmp #40
        bcc LBR951
        lda #40
LBR951: tay                     ; Y = count
        lda #1
        cop #IO_WRITE
        lda #(msg_sl & $ffff)
        ldx #msg_sl_len
        jsr write_err
        stz hex_ix & $ffff
        lda src_len & $ffff
        jsr hex4
        lda #1
        ldx #(hexbuf & $ffff)
        ldy #4
        cop #IO_WRITE
        lda #(msg_crlf & $ffff)
        ldx #msg_crlf_len
        jsr write_err
        lda #(msg_crlf & $ffff)
        ldx #msg_crlf_len
        jsr write_err
        lda #1
        cop #PROC_EXIT

; err_show_line: write the source line cur_line (0-based) to fd 2, max 48 chars
err_show_line:
        stz scan_pos & $ffff
        stz tok_len & $ffff       ; reuse as line counter
esl_l:  lda tok_len & $ffff
        cmp cur_line & $ffff
        beq esl_print             ; scan_pos is already at start of cur_line
        lda scan_pos & $ffff
        cmp src_len & $ffff
        bcs esl_print
        ldx scan_pos & $ffff
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$000A
        beq esl_nl
        inc scan_pos & $ffff
        jmp esl_l
esl_nl: inc scan_pos & $ffff
        inc tok_len & $ffff
        jmp esl_l
esl_print:
        ; copy chars of the line into hexbuf (max 48)
        stz hex_ix & $ffff
esl_c:  lda scan_pos & $ffff
        cmp src_len & $ffff
        bcs esl_wr
        ldx scan_pos & $ffff
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$000A
        beq esl_wr
        cmp #$000D
        beq esl_wr
        ldx hex_ix & $ffff
        cpx #48
        bcs esl_wr
        sep #$20
        sta hexbuf & $ffff,x
        rep #$30
        inc hex_ix & $ffff
        inc scan_pos & $ffff
        jmp esl_c
esl_wr: lda #1
        ldx #(hexbuf & $ffff)
        ldy hex_ix & $ffff
        cop #IO_WRITE
        lda #(msg_crlf & $ffff)
        ldx #msg_crlf_len
        jsr write_err
        rts

; hex4: A = u16 -> four hex digits at hexbuf (hex_ix indexes)
hex4:   sta tmp_byte & $ffff
        lda tmp_byte+1 & $ffff
        lsr a
        lsr a
        lsr a
        lsr a
        jsr hexdig
        lda tmp_byte+1 & $ffff
        and #$0F
        jsr hexdig
        lda tmp_byte & $ffff
        lsr a
        lsr a
        lsr a
        lsr a
        jsr hexdig
        lda tmp_byte & $ffff
        and #$0F
        jsr hexdig
        rts
hexdig: ; A = low nibble -> ASCII at hexbuf[hex_ix++]
        cmp #10
        bcc LBR640
        clc
        adc #7
LBR640: clc
        adc #$30
        ldx hex_ix & $ffff
        sep #$20
        sta hexbuf & $ffff,x
        rep #$30
        inc hex_ix & $ffff
        rts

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
        stz cur_line & $ffff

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
        inc cur_line & $ffff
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
        stz op_grp & $ffff      ; default ALU group for the mode emitter
        stz sr_op & $ffff       ; 0 = instruction has no dp,S form
        ; ca65-dialect no-op directives (flat single-image model)
        ldx #(nm_dot_setcpu & $ffff)
        jsr match_name
        bne LBR600
        jmp ds_noop
LBR600:
        ldx #(nm_dot_p816 & $ffff)
        jsr match_name
        bne LBR601
        jmp ds_noop
LBR601:
        ldx #(nm_dot_smart & $ffff)
        jsr match_name
        bne LBR602
        jmp ds_noop
LBR602:
        ldx #(nm_dot_segment & $ffff)
        jsr match_name
        bne LBR603
        jmp ds_noop
LBR603:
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
; (ds_noop lives with the dot handlers)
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
        ldx #(nm_tdc & $ffff)
        jsr match_name
        bne LBR534
        jmp ds_tdc
LBR534:
        ldx #(nm_tcd & $ffff)
        jsr match_name
        bne LBR535
        jmp ds_tcd
LBR535:
        ldx #(nm_tsc & $ffff)
        jsr match_name
        bne LBR536
        jmp ds_tsc
LBR536:
        ldx #(nm_tcs & $ffff)
        jsr match_name
        bne LBR537
        jmp ds_tcs
LBR537:
        ldx #(nm_xce & $ffff)
        jsr match_name
        bne LBR538
        jmp ds_xce
LBR538:
        ldx #(nm_xba & $ffff)
        jsr match_name
        bne LBR539
        jmp ds_xba
LBR539:
        ldx #(nm_phb & $ffff)
        jsr match_name
        bne LBR540
        jmp ds_phb
LBR540:
        ldx #(nm_plb & $ffff)
        jsr match_name
        bne LBR541
        jmp ds_plb
LBR541:
        ldx #(nm_phd & $ffff)
        jsr match_name
        bne LBR542
        jmp ds_phd
LBR542:
        ldx #(nm_pld & $ffff)
        jsr match_name
        bne LBR543
        jmp ds_pld
LBR543:
        ldx #(nm_php & $ffff)
        jsr match_name
        bne LBR544
        jmp ds_php
LBR544:
        ldx #(nm_plp & $ffff)
        jsr match_name
        bne LBR545
        jmp ds_plp
LBR545:
        ldx #(nm_rti & $ffff)
        jsr match_name
        bne LBR546
        jmp ds_rti
LBR546:

        sec
        rts

ds_dot_word:
        jsr skip_ws_inline
        jsr eval_expr
        bcs dsw_fail
        lda op_val & $ffff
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
        jsr eval_expr
        bcs dsw_fail
        lda op_val & $ffff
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

ds_noop:
        clc                     ; accepted-and-ignored directive (args skipped by caller)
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
        lda #3                  ; INCDEC group
        sta op_grp & $ffff
        lda #$001A
        sta acc_op & $ffff
        lda #$00EE
        sta abs_op & $ffff
        lda #1
        sta width16_cur & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR410
        jmp ds_inc_acc
LBR410:
        cmp #$000A
        bne LBR411
        jmp ds_inc_acc
LBR411:
        cmp #$000D
        bne LBR412
        jmp ds_inc_acc
LBR412:
        cmp #$003B
        bne LBR60
        jmp ds_inc_acc
LBR60:
        cmp #$0041              ; 'A'
        beq ds_inc_a
        cmp #$0061              ; 'a'
        beq ds_inc_a
        jmp emit_m_or_x_arg
ds_inc_a:
        inc src_pos & $ffff
ds_inc_acc:
        lda acc_op & $ffff      ; INC A (impl)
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
        lda #$00A3              ; LDA dp,S
        sta sr_op & $ffff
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
        lda #1                  ; XY group
        sta op_grp & $ffff
        lda #$00A2              ; LDX #imm
        sta imm_op & $ffff
        lda #$00AE              ; LDX abs
        sta abs_op & $ffff
        lda x16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg

ds_ldy:
        lda #1
        sta op_grp & $ffff
        lda #$00A0              ; LDY #imm
        sta imm_op & $ffff
        lda #$00AC              ; LDY abs
        sta abs_op & $ffff
        lda x16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg

ds_sta:
        lda #$0089              ; STA #imm (unused, no imm form)
        sta imm_op & $ffff
        lda #$008D              ; STA abs
        sta abs_op & $ffff
        lda #$0083              ; STA dp,S
        sta sr_op & $ffff
        lda m16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg

ds_stz:
        lda #4                  ; STZ group (64 dp / 9C abs / 74 dpX / 9E absX)
        sta op_grp & $ffff
        lda #$009C
        sta abs_op & $ffff
        lda #$0064
        sta acc_op & $ffff
        lda m16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg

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
        lda #1
        sta op_grp & $ffff
        lda #$00E0
        sta imm_op & $ffff
        lda #$00EC
        sta abs_op & $ffff
        lda x16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg
ds_cpy:
        lda #1
        sta op_grp & $ffff
        lda #$00C0
        sta imm_op & $ffff
        lda #$00CC
        sta abs_op & $ffff
        lda x16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg
ds_stx:
        lda #1
        sta op_grp & $ffff
        lda #$008E
        sta abs_op & $ffff
        sta imm_op & $ffff
        lda x16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg
ds_sty:
        lda #1
        sta op_grp & $ffff
        lda #$008C
        sta abs_op & $ffff
        sta imm_op & $ffff
        lda x16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg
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
ds_tdc:
        lda #$007B
        jmp emit_byte_val
ds_tcd:
        lda #$005B
        jmp emit_byte_val
ds_tsc:
        lda #$003B
        jmp emit_byte_val
ds_tcs:
        lda #$001B
        jmp emit_byte_val
ds_xce:
        lda #$00FB
        jmp emit_byte_val
ds_xba:
        lda #$00EB
        jmp emit_byte_val
ds_phb:
        lda #$008B
        jmp emit_byte_val
ds_plb:
        lda #$00AB
        jmp emit_byte_val
ds_phd:
        lda #$000B
        jmp emit_byte_val
ds_pld:
        lda #$002B
        jmp emit_byte_val
ds_php:
        lda #$0008
        jmp emit_byte_val
ds_plp:
        lda #$0028
        jmp emit_byte_val
ds_rti:
        lda #$0040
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

; acc_or_abs pattern: A-operand -> acc opcode, else full operand modes.
; X=acc op, Y=abs op; caller sets op_grp (2=shift, 3=incdec) and width16_cur.
acc_or_abs:
        stx acc_op & $ffff
        sty abs_op & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcs aoa_acc
        cmp #$0041              ; 'A'
        beq aoa_acc
        cmp #$0061              ; 'a'
        beq aoa_acc
        jmp emit_m_or_x_arg
aoa_acc:
        lda acc_op & $ffff
        jmp emit_byte_val
aoa_err:
        sec
        rts
dec_lookup:
        lda #3
        sta op_grp & $ffff
        lda #1
        sta width16_cur & $ffff
        ldx #$003A              ; DEC A
        ldy #$00CE              ; DEC abs
        jsr acc_or_abs
        rts
asl_lookup:
        lda #2
        sta op_grp & $ffff
        lda #1
        sta width16_cur & $ffff
        ldx #$000A
        ldy #$000E
        jsr acc_or_abs
        rts
lsr_lookup:
        lda #2
        sta op_grp & $ffff
        lda #1
        sta width16_cur & $ffff
        ldx #$004A
        ldy #$004E
        jsr acc_or_abs
        rts
rol_lookup:
        lda #2
        sta op_grp & $ffff
        lda #1
        sta width16_cur & $ffff
        ldx #$002A
        ldy #$002E
        jsr acc_or_abs
        rts
ror_lookup:
        lda #2
        sta op_grp & $ffff
        lda #1
        sta width16_cur & $ffff
        ldx #$006A
        ldy #$006E
        jsr acc_or_abs
        rts

ds_dot_byte:
        jsr skip_ws_inline
        jsr peek_byte
        bcs LBR75c
        cmp #$0022              ; '"' -> string literal
        bne LBR75n
        inc src_pos & $ffff
dsb_s:  jsr peek_byte
        bcs ds_fail
        cmp #$0022
        beq dsb_sd
        cmp #$000A
        beq ds_fail
        jsr emit_byte_val
        bcs ds_fail
        inc src_pos & $ffff
        jmp dsb_s
dsb_sd: inc src_pos & $ffff
        jmp dsb_cont
LBR75n:
        jsr eval_expr
        bcs ds_fail
        lda op_val & $ffff
        jsr emit_byte_val
        bcs ds_fail
dsb_cont:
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
; emit_m_or_x_arg: full operand emitter. Handlers set imm_op/abs_op (and
; acc_op + op_grp for shift/inc-dec/xy groups) plus width16_cur, then jump
; here. Modes: #imm, abs, abs,X, abs,Y, dp, dp,X, dp,Y, (dp),Y.
; dp is chosen iff the operand was one plain numeric literal < $100 and the
; mode/group supports dp (pass-independent, so pass-1 sizes match pass-2).
; -------------------------------------------------------------------
emit_m_or_x_arg:
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR76
        jmp emx_err
LBR76:
        cmp #$0023              ; '#'
        beq LBR901
        jmp emx_notimm
LBR901:
        inc src_pos & $ffff
        jsr eval_expr
        bcc LBR701
        jmp emx_err
LBR701:
        lda imm_op & $ffff
        jsr emit_byte_val
        bcc LBR702
        jmp emx_err
LBR702:
        lda op_val & $ffff
        jsr emit_byte_val
        bcc LBR703
        jmp emx_err
LBR703:
        lda width16_cur & $ffff
        bne LBR902
        jmp emx_done
LBR902:
        lda op_val+1 & $ffff
        jsr emit_byte_val
        bcc LBR801
        jmp emx_err
LBR801:
        jmp emx_done

emx_notimm:
        cmp #$0028              ; '(' -> (dp),Y
        beq LBR904
        jmp emx_addr
LBR904:
        inc src_pos & $ffff
        jsr eval_expr
        bcc LBR802
        jmp emx_err
LBR802:
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR803
        jmp emx_err
LBR803:
        cmp #$0029              ; ')'
        beq LBR804
        jmp emx_err
LBR804:
        inc src_pos & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR805
        jmp emx_err
LBR805:
        cmp #$002C              ; ','
        beq LBR806
        jmp emx_err
LBR806:
        inc src_pos & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR807
        jmp emx_err
LBR807:
        cmp #$0059              ; 'Y'
        beq emx_indy
        cmp #$0079              ; 'y'
        beq emx_indy
        jmp emx_err
emx_indy:
        inc src_pos & $ffff
        lda imm_op & $ffff
        clc
        adc #8                  ; (dp),Y = imm opcode + 8 (ALU group)
        jsr emit_byte_val
        bcc LBR808
        jmp emx_err
LBR808:
        lda op_val & $ffff
        jmp emit_byte_val       ; 8-bit dp operand

emx_addr:
        jsr eval_expr
        bcc LBR809
        jmp emx_err
LBR809:
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR905
        jmp emx_plain
LBR905:
        cmp #$002C              ; ','
        beq LBR906
        jmp emx_plain
LBR906:
        inc src_pos & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR810
        jmp emx_err
LBR810:
        cmp #$0058              ; 'X'
        beq emx_ix
        cmp #$0078              ; 'x'
        beq emx_ix
        cmp #$0059              ; 'Y'
        beq emx_iy
        cmp #$0079              ; 'y'
        beq emx_iy
        cmp #$0053              ; 'S' -> dp,S stack-relative
        beq emx_is
        cmp #$0073              ; 's'
        beq emx_is
        jmp emx_err
emx_is: inc src_pos & $ffff
        lda sr_op & $ffff
        bne emx_is_ok
        jmp emx_err              ; instruction has no sr,S form
emx_is_ok:
        jsr emit_byte_val
        bcc LBR837
        jmp emx_err
LBR837:
        lda op_val & $ffff
        jmp emit_byte_val       ; 8-bit dp,S operand
emx_ix: inc src_pos & $ffff
        lda #1
        sta mode_idx & $ffff
        bra emx_mode
emx_iy: inc src_pos & $ffff
        lda #2
        sta mode_idx & $ffff
        bra emx_mode
emx_plain:
        stz mode_idx & $ffff
emx_mode:
        ; dp iff plain numeric literal < $100, and dp,Y only exists for XY group
        stz use_dp & $ffff
        lda plain_num & $ffff
        bne LBR907
        jmp emx_calc
LBR907:
        lda op_val & $ffff
        cmp #$0100
        bcs emx_calc
        lda mode_idx & $ffff
        cmp #2
        bne emx_setdp
        lda op_grp & $ffff
        cmp #1
        beq emx_setdp
        bra emx_calc
emx_setdp:
        lda #1
        sta use_dp & $ffff
emx_calc:
        jsr calc_mode_opcode
        lda final_op & $ffff
        jsr emit_byte_val
        bcc LBR811
        jmp emx_err
LBR811:
        lda use_dp & $ffff
        bne emx_dpbyte
        lda op_val & $ffff
        jsr emit_byte_val
        bcc LBR812
        jmp emx_err
LBR812:
        lda op_val+1 & $ffff
        jsr emit_byte_val
        bcc LBR813
        jmp emx_err
LBR813:
        bra emx_done
emx_dpbyte:
        lda op_val & $ffff
        jsr emit_byte_val
        bcc LBR814
        jmp emx_err
LBR814:
emx_done:
        clc
        rts
emx_err:
        sec
        rts

; calc_mode_opcode: op_grp/mode_idx/use_dp in -> final_op out.
; groups: 0=ALU, 1=XY (ldx/ldy/stx/sty/cpx/cpy), 2=shift, 3=inc/dec
calc_mode_opcode:
        lda use_dp & $ffff
        bne LBR908
        jmp cmo_abs
LBR908:
        lda op_grp & $ffff
        cmp #4
        bne LBR909
        jmp cmo_dp_stz
LBR909:
        cmp #1
        bne LBR910
        jmp cmo_dp_xy
LBR910:
        cmp #2
        bne LBR911
        jmp cmo_dp_shift
LBR911:
        cmp #3
        bne LBR912
        jmp cmo_dp_incdec
LBR912:
        ; ALU: dp = abs-8, dpX = abs+8
        lda mode_idx & $ffff
        cmp #1
        bne cmo_dp_alu
        lda abs_op & $ffff
        clc
        adc #8
        sta final_op & $ffff
        rts
cmo_dp_alu:
        lda abs_op & $ffff
        sec
        sbc #8
        sta final_op & $ffff
        rts
cmo_dp_stz:
        lda mode_idx & $ffff
        cmp #1
        bne cmo_dp_stz_plain
        lda acc_op & $ffff
        clc
        adc #$10
        sta final_op & $ffff
        rts
cmo_dp_stz_plain:
        lda acc_op & $ffff
        sta final_op & $ffff
        rts
cmo_dp_xy:
        lda mode_idx & $ffff
        cmp #1
        bne cmo_dp_xy_plain
        lda abs_op & $ffff
        clc
        adc #8
        sta final_op & $ffff
        rts
cmo_dp_xy_plain:
        lda abs_op & $ffff
        sec
        sbc #8
        sta final_op & $ffff
        rts
cmo_dp_shift:
        lda mode_idx & $ffff
        cmp #1
        bne cmo_dp_shift_plain
        lda acc_op & $ffff
        clc
        adc #$0C
        sta final_op & $ffff
        rts
cmo_dp_shift_plain:
        lda acc_op & $ffff
        sec
        sbc #4
        sta final_op & $ffff
        rts
cmo_dp_incdec:
        lda mode_idx & $ffff
        cmp #1
        bne cmo_dp_incdec_plain
        lda abs_op & $ffff
        clc
        adc #8
        sta final_op & $ffff
        rts
cmo_dp_incdec_plain:
        lda abs_op & $ffff
        sec
        sbc #8
        sta final_op & $ffff
        rts
cmo_abs:
        lda mode_idx & $ffff
        bne LBR913
        jmp cmo_abs_plain
LBR913:
        cmp #1
        bne cmo_absy
        lda abs_op & $ffff
        clc
        adc #$10
        sta final_op & $ffff
        rts
cmo_absy:
        lda op_grp & $ffff
        cmp #1
        beq cmo_absy_xy
        lda imm_op & $ffff      ; ALU abs,Y = imm+0x10
        clc
        adc #$10
        sta final_op & $ffff
        rts
cmo_absy_xy:
        lda abs_op & $ffff
        clc
        adc #$10
        sta final_op & $ffff
        rts
cmo_abs_plain:
        lda abs_op & $ffff
        sta final_op & $ffff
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
        jsr eval_expr
        bcs piv_err
        lda op_val & $ffff
        rts
piv_err:
        sec
        rts

; -------------------------------------------------------------------
; parse_operand_addr: parses an expression (number/label/expr) into op_val.
; In pass 1, forward labels resolve to 0 so code sizes match pass 2.
; -------------------------------------------------------------------
parse_operand_addr:
        jsr skip_ws_inline
        jsr eval_expr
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

        ; signed 8-bit displacement range check [-128..+127]
        bit #$0080
        bne er_neg                ; Z=0 -> bit 7 set -> negative displacement
er_pos: lda op_val & $ffff
        and #$FF00
        bne er_err                ; out of range (> +127)
        bra er_ok
er_neg: lda op_val & $ffff
        and #$FF00
        cmp #$FF00
        bne er_err                ; out of range (< -128)
er_ok:  lda rel_op & $ffff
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
        cmp #$003D              ; '=' -> equate (name = expr)
        bne LBR98
        jmp tl_found_equals
LBR98:
        cmp #$0020
        bne LBR99
        jmp tl_chk_eq
LBR99:
        cmp #$0009
        bne LBR620
        jmp tl_chk_eq
LBR620:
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
        cmp #$0061              ; uppercase a-z so labels match parse_token's tok_buf
        bcc tl_up_st
        cmp #$007B
        bcs tl_up_st
        sec
        sbc #$0020
tl_up_st:
        ldx tok_len & $ffff
        sta tok_buf & $ffff,x
        rep #$30
        inc tok_len & $ffff
        inc scan_pos & $ffff
        jmp tl_scan

tl_chk_eq:
        ; at whitespace: equate iff next non-ws char is '='
        lda scan_pos & $ffff
        sta tmp_off & $ffff
tce_l:  inc scan_pos & $ffff
        lda scan_pos & $ffff
        cmp src_len & $ffff
        bcc tce_c
        jmp tl_not_label
tce_c:  ldx scan_pos & $ffff
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$0020
        beq tce_l
        cmp #$0009
        beq tce_l
        cmp #$003D
        bne tce_no
        jmp tl_found_equals
tce_no: jmp tl_not_label

tl_found_equals:
        lda tok_len & $ffff
        bne tfe_ok
        jmp tl_err
tfe_ok:
        ; save the name: eval_expr's parse_token clobbers tok_buf/tok_len
        ldx #0
tfe_sav: cpx tok_len & $ffff
        bcs tfe_savd
        sep #$20
        lda tok_buf & $ffff,x
        sta name_sav & $ffff,x
        rep #$30
        inx
        jmp tfe_sav
tfe_savd:
        sep #$20
        lda #0
        sta name_sav & $ffff,x
        rep #$30
        lda tok_len & $ffff
        sta name_sav_len & $ffff
        inc scan_pos & $ffff          ; past '='
        lda scan_pos & $ffff
        sta src_pos & $ffff
        jsr eval_expr
        bcc LBR621
        jmp tl_err
LBR621:
        lda pass_num & $ffff
        cmp #1
        bne LBR622
        ; restore the name for add_sym_val
        ldx #0
tfe_rst: cpx name_sav_len & $ffff
        bcs tfe_rstd
        sep #$20
        lda name_sav & $ffff,x
        sta tok_buf & $ffff,x
        rep #$30
        inx
        jmp tfe_rst
tfe_rstd:
        sep #$20
        lda #0
        sta tok_buf & $ffff,x
        rep #$30
        lda name_sav_len & $ffff
        sta tok_len & $ffff
        jsr add_sym_val
        bcc LBR622
        jmp tl_err
LBR622:
        clc
        lda #0
        rts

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
        jsr lookup_symbol
        bcc as_dup                ; C=0 = found: duplicate label
        lda sym_cnt & $ffff
        cmp #MAX_SYM
        bcc LBR108
        jmp as_full
as_dup:
        sec                       ; C=1 signals symbol error
        rts
LBR108:

        asl a
        asl a
        asl a
        asl a
        asl a                     ; x SYM_LEN (32)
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
        rep #$30
        txa
        clc
        adc tmp_off & $ffff     ; 16-bit: tmp_off can exceed $FF
        tax
        sep #$20
        pla
        sta sym_names & $ffff,x
        plx
        rep #$30
        jmp as_next

as_pad:
        phx                     ; 16-bit push (caller is 16-bit): plx below must match
        txa
        clc
        adc tmp_off & $ffff     ; 16-bit: tmp_off can exceed $FF
        tax
        sep #$20
        lda #0
        sta sym_names & $ffff,x
        rep #$30
        plx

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

; add_sym_val: like add_symbol but stores op_val (constant) instead of code_len
add_sym_val:
        jsr lookup_symbol
        bcc asv_dup               ; C=0 = found: duplicate constant
        lda sym_cnt & $ffff
        cmp #MAX_SYM
        bcc LBR630
        jmp asv_full
asv_dup:
        sec
        rts
LBR630:
        asl a
        asl a
        asl a
        asl a
        asl a                     ; x SYM_LEN (32)
        sta tmp_off & $ffff
        ldx #0
asv_copy:
        cpx tok_len & $ffff
        bcc LBR631
        jmp asv_pad
LBR631:
        sep #$20
        lda tok_buf & $ffff,x
        phx
        pha
        rep #$30
        txa
        clc
        adc tmp_off & $ffff     ; 16-bit: tmp_off can exceed $FF
        tax
        sep #$20
        pla
        sta sym_names & $ffff,x
        plx
        rep #$30
        jmp asv_next
asv_pad:
        phx                     ; 16-bit push (caller is 16-bit): plx below must match
        txa
        clc
        adc tmp_off & $ffff     ; 16-bit: tmp_off can exceed $FF
        tax
        sep #$20
        lda #0
        sta sym_names & $ffff,x
        rep #$30
        plx
asv_next:
        inx
        cpx #SYM_LEN
        bcs LBR632
        jmp asv_copy
LBR632:
        ldx sym_cnt & $ffff
        txa
        asl a
        tax
        lda op_val & $ffff
        sta sym_vals & $ffff,x
        inc sym_cnt & $ffff
        clc
        rts
asv_full:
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
        asl a                     ; x SYM_LEN (32)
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
        rep #$30
        txa
        clc
        adc tmp_off & $ffff     ; 16-bit: tmp_off can exceed $FF
        tax
        sep #$20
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
        rep #$30
        txa
        clc
        adc tmp_off & $ffff     ; 16-bit: tmp_off can exceed $FF
        tax
        sep #$20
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
        ; operator/separator chars end a token (expressions like nl+2)
        cmp #$002B              ; '+'
        beq pt_end
        cmp #$002D              ; '-'
        beq pt_end
        cmp #$0026              ; '&'
        beq pt_end
        cmp #$002A              ; '*'
        beq pt_end
        cmp #$002F              ; '/'
        beq pt_end
        cmp #$002C              ; ','
        beq pt_end
        cmp #$0028              ; '('
        beq pt_end
        cmp #$0029              ; ')'
        beq pt_end
        cmp #$003C              ; '<'
        beq pt_end
        cmp #$003E              ; '>'
        beq pt_end
        cmp #$003D              ; '='
        beq pt_end
        cmp #$007C              ; '|'
        beq pt_end
        cmp #$005E              ; '^'
        beq pt_end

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

; -------------------------------------------------------------------
; eval_expr: expression evaluator -> op_val (u16), C=0 on success.
;   expr   := term (('+'|'-'|'&') term)*
;   term   := factor (('*'|'/') factor)*
;   factor := ['-'|'<'|'>'] primary
;   primary:= '(' expr ')' | '*' | number | 'c' | symbol
; plain_num cell = 1 iff the whole expression was one numeric/char literal
; (drives the dp-vs-abs choice; pass-independent so pass 1 sizes match).
; -------------------------------------------------------------------
eval_expr:
        stz plain_num & $ffff
        jsr eval_term
        bcc LBR815
        jmp ee_err
LBR815:
ee_loop:
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR914
        jmp ee_done
LBR914:
        cmp #$002B              ; '+'
        bne ee_m
        inc src_pos & $ffff
        lda op_val & $ffff
        sta expr_acc & $ffff
        jsr eval_term
        bcc LBR816
        jmp ee_err
LBR816:
        lda op_val & $ffff
        clc
        adc expr_acc & $ffff
        sta op_val & $ffff
        jmp ee_loop
ee_m:   cmp #$002D              ; '-'
        bne ee_a
        inc src_pos & $ffff
        lda op_val & $ffff
        sta expr_acc & $ffff
        jsr eval_term
        bcc LBR817
        jmp ee_err
LBR817:
        lda expr_acc & $ffff
        sec
        sbc op_val & $ffff
        sta op_val & $ffff
        jmp ee_loop
ee_a:   cmp #$0026              ; '&'
        bne ee_o
        inc src_pos & $ffff
        lda op_val & $ffff
        sta expr_acc & $ffff
        jsr eval_term
        bcc LBR818
        jmp ee_err
LBR818:
        lda op_val & $ffff
        and expr_acc & $ffff
        sta op_val & $ffff
        jmp ee_loop
ee_o:   cmp #$007C              ; '|'
        bne ee_x
        inc src_pos & $ffff
        lda op_val & $ffff
        sta expr_acc & $ffff
        jsr eval_term
        bcc LBR835
        jmp ee_err
LBR835:
        lda op_val & $ffff
        ora expr_acc & $ffff
        sta op_val & $ffff
        jmp ee_loop
ee_x:   cmp #$005E              ; '^'
        bne ee_done
        inc src_pos & $ffff
        lda op_val & $ffff
        sta expr_acc & $ffff
        jsr eval_term
        bcc LBR836
        jmp ee_err
LBR836:
        lda op_val & $ffff
        eor expr_acc & $ffff
        sta op_val & $ffff
        jmp ee_loop
ee_done: clc
        rts
ee_err: sec
        rts

eval_term:
        jsr eval_factor
        bcc LBR819
        jmp et_err
LBR819:
        lda num_acc & $ffff
        sta op_val & $ffff
et_loop:
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR915
        jmp et_done
LBR915:
        cmp #$002A              ; '*'
        bne et_d
        inc src_pos & $ffff
        jsr eval_factor
        bcc LBR820
        jmp et_err
LBR820:
        jsr mul16
        jmp et_loop
et_d:   cmp #$002F              ; '/'
        bne et_done
        inc src_pos & $ffff
        jsr eval_factor
        bcc LBR821
        jmp et_err
LBR821:
        lda num_acc & $ffff
        beq et_err              ; div by zero
        jsr div16
        jmp et_loop
et_done: clc
        rts
et_err: sec
        rts

eval_factor:
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR822
        jmp ef_err
LBR822:
        cmp #$0028              ; '('
        beq LBR916
        jmp ef_un
LBR916:
        inc src_pos & $ffff
        jsr eval_expr
        bcc LBR823
        jmp ef_err
LBR823:
        lda op_val & $ffff
        sta num_acc & $ffff
        stz plain_num & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR824
        jmp ef_err
LBR824:
        cmp #$0029              ; ')'
        beq LBR825
        jmp ef_err
LBR825:
        inc src_pos & $ffff
        clc
        rts
ef_un:  cmp #$002D              ; '-'
        bne ef_lo
        inc src_pos & $ffff
        jsr eval_factor
        bcc LBR826
        jmp ef_err
LBR826:
        lda #0
        sec
        sbc num_acc & $ffff
        sta num_acc & $ffff
        clc
        rts
ef_lo:  cmp #$003C              ; '<' low byte
        bne ef_hi
        inc src_pos & $ffff
        jsr eval_factor
        bcc LBR827
        jmp ef_err
LBR827:
        lda num_acc & $ffff
        and #$00FF
        sta num_acc & $ffff
        clc
        rts
ef_hi:  cmp #$003E              ; '>' high byte
        bne ef_prim
        inc src_pos & $ffff
        jsr eval_factor
        bcc LBR828
        jmp ef_err
LBR828:
        lda num_acc+1 & $ffff
        sta num_acc & $ffff
        stz num_acc+1 & $ffff
        clc
        rts
ef_prim:
        jsr peek_byte
        bcc LBR829
        jmp ef_err
LBR829:
        cmp #$002A              ; '*' location counter
        bne ef_num
        inc src_pos & $ffff
        lda code_len & $ffff
        sta num_acc & $ffff
        stz plain_num & $ffff
        clc
        rts
ef_num:
        cmp #$0027              ; '\'' char literal
        beq LBR917
        jmp ef_try_num
LBR917:
        inc src_pos & $ffff
        jsr peek_byte
        bcc LBR830
        jmp ef_err
LBR830:
        and #$00FF
        sta num_acc & $ffff
        inc src_pos & $ffff
        jsr peek_byte
        bcc LBR831
        jmp ef_err
LBR831:
        cmp #$0027
        beq LBR832
        jmp ef_err
LBR832:
        inc src_pos & $ffff
        lda #1
        sta plain_num & $ffff
        clc
        rts
ef_try_num:
        lda src_pos & $ffff
        sta scan_pos & $ffff
        jsr parse_num
        bcs LBR918
        jmp ef_have_num
LBR918:
        lda scan_pos & $ffff
        sta src_pos & $ffff
        jsr parse_token
        bne LBR833
        jmp ef_err
LBR833:
        jsr lookup_symbol
        bcs ef_fwd
        sta num_acc & $ffff
        stz plain_num & $ffff
        clc
        rts
ef_fwd: lda pass_num & $ffff
        cmp #1
        beq LBR834
        jmp ef_err
LBR834:
        stz num_acc & $ffff
        stz plain_num & $ffff
        clc
        rts
ef_have_num:
        sta num_acc & $ffff
        lda #1
        sta plain_num & $ffff
        clc
        rts
ef_err: sec
        rts

; mul16: op_val * num_acc -> op_val (low 16 bits)
mul16:  lda op_val & $ffff
        sta mul_a & $ffff
        stz mul_r & $ffff
        lda #16
        sta mul_n & $ffff
mul_l:  lsr num_acc & $ffff
        bcc mul_nb
        lda mul_r & $ffff
        clc
        adc mul_a & $ffff
        sta mul_r & $ffff
mul_nb: asl mul_a & $ffff
        dec mul_n & $ffff
        bne mul_l
        lda mul_r & $ffff
        sta op_val & $ffff
        rts

; div16: op_val / num_acc -> op_val (num_acc must be nonzero)
div16:  lda op_val & $ffff
        sta div_d & $ffff
        stz div_r & $ffff
        stz div_q & $ffff
        lda #16
        sta div_n & $ffff
div_l:  asl div_d & $ffff
        rol div_r & $ffff
        rol div_q & $ffff
        lda div_r & $ffff
        sec
        sbc num_acc & $ffff
        bcc div_no
        sta div_r & $ffff
        inc div_q & $ffff
div_no: dec div_n & $ffff
        bne div_l
        lda div_q & $ffff
        sta op_val & $ffff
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
        lda #1                  ; fd 1 = console for spawned children (fd 2 is not wired)
        cop #IO_WRITE
        rts

msg_io:
        .byte "asm816: i/o error", 13, 10
msg_io_len = * - msg_io

msg_asm:
        .byte "asm816: syntax or table error"
msg_asm_len = * - msg_asm
msg_line:
        .byte " line "
msg_line_len = * - msg_line
msg_crlf:
        .byte 13, 10
msg_crlf_len = * - msg_crlf
msg_pass:
        .byte " pass="
msg_pass_len = * - msg_pass
msg_tok:
        .byte " tok="
msg_tok_len = * - msg_tok
msg_sl:
        .byte " srclen="
msg_sl_len = * - msg_sl

nm_dot_setcpu:  .byte ".SETCPU",0
nm_dot_p816:    .byte ".P816",0
nm_dot_smart:   .byte ".SMART",0
nm_dot_segment: .byte ".SEGMENT",0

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
acc_op:      .word 0
rel_op:      .word 0
op_val:      .word 0
tmp_byte:    .word 0
res_cnt:     .word 0
op_grp:      .word 0
mode_idx:    .word 0
use_dp:      .word 0
sr_op:       .word 0
final_op:    .word 0
plain_num:   .word 0
mul_a:       .word 0
mul_r:       .word 0
mul_n:       .word 0
div_d:       .word 0
div_r:       .word 0
div_q:       .word 0
div_n:       .word 0
cur_line:    .word 0
expr_acc:    .word 0
hex_ix:      .word 0
hexbuf:      .res 8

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
nm_tdc:      .byte "TDC",0
nm_tcd:      .byte "TCD",0
nm_tsc:      .byte "TSC",0
nm_tcs:      .byte "TCS",0
nm_xce:      .byte "XCE",0
nm_xba:      .byte "XBA",0
nm_phb:      .byte "PHB",0
nm_plb:      .byte "PLB",0
nm_phd:      .byte "PHD",0
nm_pld:      .byte "PLD",0
nm_php:      .byte "PHP",0
nm_plp:      .byte "PLP",0
nm_rti:      .byte "RTI",0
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
name_sav:    .res SYM_LEN
name_sav_len: .word 0
sym_names:   .res MAX_SYM * SYM_LEN
sym_vals:    .res MAX_SYM * 2
src_buf:     .res MAX_SRC
out_code:    .res MAX_CODE
o65_hdr:     .res 32
o65_tlv:     .res 8
