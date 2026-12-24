; pasrt.asm — Standalone 65816 runtime library for pas816 programs
; Provides:
;   _mul_u16  (pop lhs u16, rhs in A -> A = lhs * rhs u16)
;   _div_i16  (pop lhs i16, rhs in A -> A = lhs / rhs i16)
;   _mod_i16  (pop lhs i16, rhs in A -> A = lhs mod rhs i16)
;   _rd_u16   (reads decimal line from fd 0 -> A = signed i16)
;   _prt_u16  (prints signed i16 in A + CRLF to fd 1)

        .setcpu "65816"
        .p816
        .smart  on

        .include "syscalls.inc"

        .segment "CODE"
        .global _mul_u16, _div_i16, _mod_i16, _rd_u16, _prt_u16

_mul_u16:
        rep #$30
        sta _m_b & $ffff
        pla
        sta _m_a & $ffff
        stz _m_acc & $ffff
_m_loop:
        lda _m_b & $ffff
        beq _m_done
        lsr a
        sta _m_b & $ffff
        bcc _m_no_add
        lda _m_acc & $ffff
        clc
        adc _m_a & $ffff
        sta _m_acc & $ffff
_m_no_add:
        asl _m_a & $ffff
        bra _m_loop
_m_done:
        lda _m_acc & $ffff
        rts

_div_i16:
        rep #$30
        jsr _idivmod16
        lda _d_q & $ffff
        rts

_mod_i16:
        rep #$30
        jsr _idivmod16
        lda _d_r & $ffff
        rts

_idivmod16:
        sta _d_d & $ffff
        pla
        sta _d_ret & $ffff
        pla
        sta _d_n & $ffff
        lda _d_ret & $ffff
        pha
        stz _d_q_neg & $ffff
        stz _d_r_neg & $ffff
        lda _d_n & $ffff
        bpl _id_n_pos
        lda #1
        sta _d_r_neg & $ffff
        sta _d_q_neg & $ffff
        lda _d_n & $ffff
        eor #$FFFF
        inc a
        sta _d_n & $ffff
_id_n_pos:
        lda _d_d & $ffff
        bpl _id_d_pos
        lda _d_q_neg & $ffff
        eor #1
        sta _d_q_neg & $ffff
        lda _d_d & $ffff
        eor #$FFFF
        inc a
        sta _d_d & $ffff
_id_d_pos:
        lda _d_d & $ffff
        jsr _udivmod16
        lda _d_q_neg & $ffff
        beq _id_q_ok
        lda _d_q & $ffff
        eor #$FFFF
        inc a
        sta _d_q & $ffff
_id_q_ok:
        lda _d_r_neg & $ffff
        beq _id_r_ok
        lda _d_r & $ffff
        eor #$FFFF
        inc a
        sta _d_r & $ffff
_id_r_ok:
        rts

_udivmod16:
        stz _d_q & $ffff
        stz _d_r & $ffff
        lda _d_d & $ffff
        beq _d_done
        ldx #16
_d_loop:
        asl _d_n & $ffff
        rol _d_r & $ffff
        lda _d_r & $ffff
        cmp _d_d & $ffff
        bcc _d_next
        sec
        sbc _d_d & $ffff
        sta _d_r & $ffff
        inc _d_q & $ffff
_d_next:
        dex
        bne _d_loop
_d_done:
        rts

_rd_u16:
        rep #$30
        stz _in_val & $ffff
        stz _in_neg & $ffff
        lda #0
        ldx #(_in_buf & $ffff)
        ldy #16
        cop #IO_READ
        tay
        ldx #0
_rl_ws_loop:
        cpy #0
        beq _rl_done
        sep #$20
        lda _in_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$002D
        beq _rl_minus
        cmp #$002B
        beq _rl_plus
        cmp #$0030
        bcs _rl_dig_loop
        inx
        dey
        bra _rl_ws_loop
_rl_minus:
        lda #1
        sta _in_neg & $ffff
        inx
        dey
        bra _rl_dig_loop
_rl_plus:
        inx
        dey
        bra _rl_dig_loop
_rl_dig_loop:
        cpy #0
        beq _rl_apply_sign
        sep #$20
        lda _in_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$0030
        bcc _rl_apply_sign
        cmp #$003A
        bcs _rl_apply_sign
        sec
        sbc #$0030
        pha
        lda _in_val & $ffff
        asl a
        sta _rt_tmp & $ffff
        asl a
        asl a
        clc
        adc _rt_tmp & $ffff
        sta _in_val & $ffff
        pla
        clc
        adc _in_val & $ffff
        sta _in_val & $ffff
        inx
        dey
        bra _rl_dig_loop
_rl_apply_sign:
        lda _in_neg & $ffff
        beq _rl_done
        lda _in_val & $ffff
        eor #$FFFF
        inc a
        sta _in_val & $ffff
_rl_done:
        lda _in_val & $ffff
        rts

_prt_u16:
        rep #$30
        stz _dig_cnt & $ffff
        ldx #0
        bit #$8000
        beq _p_nonneg
        eor #$FFFF
        inc a
        sta _rem_val & $ffff
        sep #$20
        lda #'-'
        sta _num_buf & $ffff,x
        rep #$30
        inx
        bra _p_digits
_p_nonneg:
        sta _rem_val & $ffff
_p_digits:
        ldy #$0000
_p_10k:
        lda _rem_val & $ffff
        cmp #10000
        bcc _p_10k_done
        sec
        sbc #10000
        sta _rem_val & $ffff
        iny
        bra _p_10k
_p_10k_done:
        tya
        jsr _edd
        ldy #$0000
_p_1k:
        lda _rem_val & $ffff
        cmp #1000
        bcc _p_1k_done
        sec
        sbc #1000
        sta _rem_val & $ffff
        iny
        bra _p_1k
_p_1k_done:
        tya
        jsr _edd
        ldy #$0000
_p_100:
        lda _rem_val & $ffff
        cmp #100
        bcc _p_100_done
        sec
        sbc #100
        sta _rem_val & $ffff
        iny
        bra _p_100
_p_100_done:
        tya
        jsr _edd
        ldy #$0000
_p_10:
        lda _rem_val & $ffff
        cmp #10
        bcc _p_10_done
        sec
        sbc #10
        sta _rem_val & $ffff
        iny
        bra _p_10
_p_10_done:
        tya
        jsr _edd
        lda _rem_val & $ffff
        clc
        adc #$0030
        sep #$20
        sta _num_buf & $ffff,x
        inx
        lda #13
        sta _num_buf & $ffff,x
        inx
        lda #10
        sta _num_buf & $ffff,x
        inx
        rep #$30
        txy
        lda #1
        ldx #(_num_buf & $ffff)
        cop #IO_WRITE
        rts

_edd:
        cmp #$0000
        bne _edd_show
        ldy _dig_cnt & $ffff
        bne _edd_show
        rts
_edd_show:
        inc _dig_cnt & $ffff
        clc
        adc #$0030
        sep #$20
        sta _num_buf & $ffff,x
        rep #$30
        inx
        rts

        .segment "DATA"
_m_a:      .word 0
_m_b:      .word 0
_m_acc:    .word 0
_d_n:      .word 0
_d_d:      .word 0
_d_q:      .word 0
_d_r:      .word 0
_d_q_neg:  .word 0
_d_r_neg:  .word 0
_d_ret:    .word 0
_in_val:   .word 0
_in_neg:   .word 0
_rt_tmp:   .word 0
_in_buf:   .res 16
_rem_val:  .word 0
_dig_cnt:  .word 0
_num_buf:  .res 8
