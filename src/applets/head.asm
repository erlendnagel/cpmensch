; head.x65 - Base utility: head [-n lines] [file ...]
; Emits the first N lines (default 10) from each input file or stdin.
; Entry (canvas 19): A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con.
        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT    = 4
IO_OPEN      = 60
IO_CLOSE     = 62
IO_READ      = 64
IO_WRITE     = 66
O_RDONLY     = $0001
DEF_LINES    = 10
MAX_LINES    = 65535
LF_CHAR      = $0A

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase & $ffff
        stx argv_dp & $ffff
        sty argc_save & $ffff

        lda #DEF_LINES
        sta lines_want & $ffff
        stz outpos & $ffff
        stz had_err & $ffff
        lda #1
        sta arg_idx & $ffff
        stz saw_file & $ffff

hd_arg_loop:
        lda arg_idx & $ffff
        cmp argc_save & $ffff
        bcc hd_arg_have
        brl hd_check_stdin
hd_arg_have:
        jsr get_argv_ptr
        sta cur_arg & $ffff

        sep #$20
        ldx cur_arg & $ffff
        lda $0000,x
        cmp #'-'
        bne hd_file_arg_8
        inx
        lda $0000,x
        beq hd_stdin_dash_8
        cmp #'n'
        beq hd_opt_n_8
        rep #$30
        bra hd_file_arg

hd_stdin_dash_8:
        rep #$30
        lda #1
        sta saw_file & $ffff
        stz fd & $ffff
        bra hd_process_fd

hd_opt_n_8:
        rep #$30
        jsr parse_lines_opt
        bcc hd_opt_ok
        brl hd_usage_err
hd_opt_ok:
        inc arg_idx & $ffff
        bra hd_arg_loop

hd_file_arg_8:
        rep #$30
hd_file_arg:
        lda #1
        sta saw_file & $ffff
        ldx cur_arg & $ffff
        txa
        clc
        adc dpbase & $ffff
        tax                     ; X = bank-0 absolute of path
        lda #O_RDONLY
        cop #IO_OPEN
        bcc hd_file_ok
        inc had_err & $ffff
        lda #(err_open & $ffff)
        ldx #err_open_len
        jsr write_stderr
        inc arg_idx & $ffff
        bra hd_arg_loop

hd_file_ok:
        sta fd & $ffff

hd_process_fd:
        stz lines_seen & $ffff
        stz rlen & $ffff
        stz ridx & $ffff
        jsr process_stream
        bcs hd_stream_io_err

        lda fd & $ffff
        beq hd_next_arg
        cop #IO_CLOSE

hd_next_arg:
        inc arg_idx & $ffff
        brl hd_arg_loop

hd_check_stdin:
        lda saw_file & $ffff
        bne hd_finish
        stz fd & $ffff
        stz lines_seen & $ffff
        stz rlen & $ffff
        stz ridx & $ffff
        jsr process_stream
        bcs hd_stream_io_err

hd_finish:
        jsr flush_outbuf
        bcs hd_finish_io_err
        lda had_err & $ffff
        bne hd_exit_err
        lda #0
        cop #PROC_EXIT

hd_stream_io_err:
        inc had_err & $ffff
        lda #(err_io & $ffff)
        ldx #err_io_len
        jsr write_stderr
        lda fd & $ffff
        beq hd_next_arg_tramp
        cop #IO_CLOSE
hd_next_arg_tramp:
        brl hd_next_arg

hd_finish_io_err:
        lda #(err_io & $ffff)
        ldx #err_io_len
        jsr write_stderr
hd_exit_err:
        lda #1
        cop #PROC_EXIT

hd_usage_err:
        lda #(err_usage & $ffff)
        ldx #err_usage_len
        jsr write_stderr
        lda #1
        cop #PROC_EXIT

; -------------------------------------------------------------------
; process_stream: copies up to lines_want lines from fd to outbuf.
; Returns C=0 on success, C=1 on IO_READ / IO_WRITE error.
; -------------------------------------------------------------------
process_stream:
        lda lines_want & $ffff
        beq ps_done_lines

ps_read_loop:
        lda fd & $ffff
        ldx #(inbuf & $ffff)
        ldy #512
        cop #IO_READ
        bcc ps_not_rd_err
        brl ps_err_tramp
ps_not_rd_err:
        cmp #0
        bne ps_not_eof
        brl ps_eof
ps_not_eof:
        sta rlen & $ffff
        lda #0
        sta ridx & $ffff

ps_byte_loop:
        lda ridx & $ffff
        cmp rlen & $ffff
        bcc ps_have_byte
        bra ps_read_loop

ps_have_byte:
        sep #$20
        ldx ridx & $ffff
        lda inbuf & $ffff,x
        sta ch & $ffff
        rep #$30

        inc ridx & $ffff
        jsr stage_byte
        bcc ps_staged_ok
        brl ps_err_tramp

ps_staged_ok:
        sep #$20
        lda ch & $ffff
        cmp #LF_CHAR
        rep #$30
        bne ps_byte_loop

        inc lines_seen & $ffff
        lda lines_seen & $ffff
        cmp lines_want & $ffff
        bcc ps_byte_loop

ps_done_lines:
        clc
        rts

ps_eof:
        clc
        rts

ps_err_tramp:
        sec
        rts

get_argv_ptr:
        lda arg_idx & $ffff
        asl a
        clc
        adc argv_dp & $ffff
        tax
        lda $00,x
        rts

; -------------------------------------------------------------------
; parse_lines_opt: parses -n<num> or -n <num> into lines_want.
; Returns C=0 if valid (1..MAX_LINES), C=1 on invalid/missing arg.
; -------------------------------------------------------------------
parse_lines_opt:
        lda cur_arg & $ffff
        inc a
        inc a
        sta opt_p & $ffff
        sep #$20
        ldx opt_p & $ffff
        lda $0000,x
        bne plo_have_str
        rep #$30
        inc arg_idx & $ffff
        lda arg_idx & $ffff
        cmp argc_save & $ffff
        bcc plo_get_arg
        brl plo_err
plo_get_arg:
        jsr get_argv_ptr
        sta opt_p & $ffff
plo_have_str:
        rep #$30
        stz acc_val & $ffff
        stz has_dig & $ffff
plo_dig_loop:
        sep #$20
        ldx opt_p & $ffff
        lda $0000,x
        beq plo_end_8
        cmp #'0'
        bcc plo_err_8
        cmp #'9'+1
        bcs plo_err_8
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
        adc tmp_mul & $ffff
        sta acc_val & $ffff
        pla
        clc
        adc acc_val & $ffff
        bcs plo_overflow_tramp
        sta acc_val & $ffff
        lda #1
        sta has_dig & $ffff
        inc opt_p & $ffff
        bra plo_dig_loop

plo_overflow_tramp:
        brl plo_err

plo_end_8:
        rep #$30
        lda has_dig & $ffff
        beq plo_err
        lda acc_val & $ffff
        beq plo_err
        sta lines_want & $ffff
        clc
        rts

plo_err_8:
        rep #$30
plo_err:
        sec
        rts

; -------------------------------------------------------------------
; stage_byte: appends ch (low byte) to outbuf; flushes if full.
; Returns C=0 on success, C=1 on IO_WRITE error.
; -------------------------------------------------------------------
stage_byte:
        lda outpos & $ffff
        cmp #512
        bcc sb_store
        jsr flush_outbuf
        bcs sb_fail
sb_store:
        ldx outpos & $ffff
        sep #$20
        lda ch & $ffff
        sta outbuf & $ffff,x
        rep #$30
        inc outpos & $ffff
        clc
        rts
sb_fail:
        sec
        rts

; -------------------------------------------------------------------
; flush_outbuf: writes outbuf[0 .. outpos-1] to stdout (fd 1).
; Returns C=0 on success, C=1 on error.
; -------------------------------------------------------------------
flush_outbuf:
        lda outpos & $ffff
        beq fo_ok
        ldy outpos & $ffff
        lda #1
        ldx #(outbuf & $ffff)
        cop #IO_WRITE
        bcs fo_err
        stz outpos & $ffff
fo_ok:
        clc
        rts
fo_err:
        sec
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
saw_file:   .word 0
lines_want: .word 0
lines_seen: .word 0
fd:         .word 0
rlen:       .word 0
ridx:       .word 0
outpos:     .word 0
had_err:    .word 0
ch:         .word 0
inbuf:      .res 512
outbuf:     .res 512

err_usage:
        .byte "head: usage: head [-n lines] [file ...]",13,10
err_usage_len = * - err_usage

err_open:
        .byte "head: open failed",13,10
err_open_len = * - err_open

err_io:
        .byte "head: i/o error",13,10
err_io_len = * - err_io
