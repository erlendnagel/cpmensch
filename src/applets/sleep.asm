; sleep.asm — Sleep utility for CP/Mensch
; Suspends execution for the specified number of seconds or ticks.
; Usage: sleep <seconds|ticks> [-t]
;
; Uses long branches (BRL/JMP) or trampoline routines for all distant branch targets
; to prevent 65816 8-bit relative branch out-of-range errors (`-128..+127`).

        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT    = 4
PROC_SLEEP   = 8
IO_WRITE     = 66
LF_CHAR      = $0A
DEFAULT_TICKS = 100               ; 1 second = 100 ticks (10ms each)

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase & $ffff
        stx argv_dp & $ffff
        sty argc_save & $ffff

        lda #0
        sta is_ticks & $ffff
        sta ticks_want & $ffff
        lda #1
        sta arg_idx & $ffff

sl_arg_loop:
        lda arg_idx & $ffff
        cmp argc_save & $ffff
        bcc sl_arg_have
        brl sl_check_args

sl_arg_have:
        jsr get_argv_ptr
        sta cur_arg & $ffff

        sep #$20
        ldx cur_arg & $ffff
        lda $0000,x
        cmp #'-'
        bne sl_num_arg_8
        inx
        lda $0000,x
        cmp #'t'
        beq sl_opt_t_8
        rep #$30
        brl sl_usage_err

sl_opt_t_8:
        rep #$30
        lda #1
        sta is_ticks & $ffff
        inc arg_idx & $ffff
        brl sl_arg_loop

sl_num_arg_8:
        rep #$30
        jsr parse_num_arg
        bcc sl_num_ok
        brl sl_usage_err

sl_num_ok:
        inc arg_idx & $ffff
        brl sl_arg_loop

sl_check_args:
        lda ticks_want & $ffff
        bne sl_do_sleep
        brl sl_usage_err

sl_do_sleep:
        lda is_ticks & $ffff
        bne sl_sleep_ticks

        ; Convert seconds to ticks (100 ticks per second)
        ; ticks = seconds * 100
        lda ticks_want & $ffff
        asl a                     ; * 2
        sta tmp_mul & $ffff
        asl a                     ; * 4
        asl a                     ; * 8
        clc
        adc tmp_mul & $ffff       ; * 10
        asl a                     ; * 20
        sta tmp_mul & $ffff
        asl a                     ; * 40
        asl a                     ; * 80
        clc
        adc tmp_mul & $ffff       ; * 100
        bcs sl_overflow_err
        sta ticks_want & $ffff

sl_sleep_ticks:
        lda ticks_want & $ffff
        cop #PROC_SLEEP
        lda #0
        cop #PROC_EXIT

sl_overflow_err:
        brl sl_usage_err

sl_usage_err:
        lda #(err_usage & $ffff)
        ldx #err_usage_len
        jsr write_stderr
        lda #1
        cop #PROC_EXIT

; -------------------------------------------------------------------
; parse_num_arg: parses numeric argument at cur_arg into ticks_want.
; Returns C=0 on success, C=1 on invalid digit or arithmetic overflow.
; -------------------------------------------------------------------
parse_num_arg:
        lda cur_arg & $ffff
        sta opt_p & $ffff
        stz acc_val & $ffff
        stz has_dig & $ffff

pna_dig_loop:
        sep #$20
        ldx opt_p & $ffff
        lda $0000,x
        beq pna_end_8
        cmp #'0'
        bcc pna_err_8
        cmp #'9'+1
        bcs pna_err_8
        sec
        sbc #'0'
        and #$00ff
        rep #$30
        pha
        lda acc_val & $ffff
        asl a
        sta tmp_mul & $ffff
        asl a
        asl a
        clc
        adc tmp_mul & $ffff       ; acc_val * 10
        sta acc_val & $ffff
        pla
        clc
        adc acc_val & $ffff
        bcs pna_overflow_tramp
        sta acc_val & $ffff
        lda #1
        sta has_dig & $ffff
        inc opt_p & $ffff
        brl pna_dig_loop

pna_overflow_tramp:
        brl pna_err

pna_end_8:
        rep #$30
        lda has_dig & $ffff
        beq pna_err
        lda acc_val & $ffff
        beq pna_err
        sta ticks_want & $ffff
        clc
        rts

pna_err_8:
        rep #$30
pna_err:
        sec
        rts

; -------------------------------------------------------------------
; get_argv_ptr: returns pointer to argv[arg_idx] in A.
; -------------------------------------------------------------------
get_argv_ptr:
        lda arg_idx & $ffff
        asl a
        clc
        adc argv_dp & $ffff
        tax
        lda $00,x
        rts

; -------------------------------------------------------------------
; write_stderr: A = buffer offset (DBR-off), X = byte length.
; Writes to fd 2 (stderr).
; -------------------------------------------------------------------
write_stderr:
        phx
        tax
        ply
        lda #2
        cop #IO_WRITE
        rts

        .segment "DATA"
dpbase:     .word 0
argv_dp:    .word 0
argc_save:  .word 0
arg_idx:    .word 0
cur_arg:    .word 0
opt_p:      .word 0
acc_val:    .word 0
tmp_mul:    .word 0
has_dig:    .word 0
is_ticks:   .word 0
ticks_want: .word 0

err_usage:
        .byte "sleep: usage: sleep <seconds|ticks> [-t]",13,10
err_usage_len = * - err_usage
