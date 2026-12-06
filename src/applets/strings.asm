; strings.x65 - Base utility: strings [file] ...
; Emits sequences of >= 4 printable chars (or tab) followed by CRLF.
; Reads argv[1] if given, else stdin (fd 0).
; Entry (canvas 19): A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con.
        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT = 4
IO_OPEN   = 60
IO_CLOSE  = 62
IO_READ   = 64
IO_WRITE  = 66
O_RDONLY  = $0001
MIN_RUN   = 4
MAX_MIN_RUN = 256             ; -n cap: runbuf must hold min_run bytes

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase & $ffff
        stx argv_dp & $ffff
        sty argc_save & $ffff

        lda #MIN_RUN
        sta min_run & $ffff
        stz runlen & $ffff
        stz outpos & $ffff
        stz had_err & $ffff
        lda #1
        sta arg_idx & $ffff
        stz saw_file & $ffff

st_arg_loop:
        lda arg_idx & $ffff
        cmp argc_save & $ffff
        bcc st_arg_have
        brl st_check_stdin
st_arg_have:

        jsr get_argv_ptr
        sta cur_arg & $ffff

        sep #$20
        ldx cur_arg & $ffff
        lda $0000,x
        cmp #'-'
        bne st_file_arg_8
        inx
        lda $0000,x
        beq st_stdin_dash_8
        cmp #'n'
        beq st_opt_n_8
        rep #$30
        bra st_file_arg

st_stdin_dash_8:
        rep #$30
        lda #1
        sta saw_file & $ffff
        stz fd & $ffff
        bra st_process_fd

st_opt_n_8:
        rep #$30
        jsr parse_min_run_opt
        bcc ps_not_usg_err
        brl st_usage_err
ps_not_usg_err:
        inc arg_idx & $ffff
        bra st_arg_loop

st_file_arg_8:
        rep #$30
st_file_arg:
        lda #1
        sta saw_file & $ffff
        ldx cur_arg & $ffff
        txa
        clc
        adc dpbase & $ffff
        tax                     ; X = bank-0 absolute of path (kernel reads bank 0)
        lda #O_RDONLY
        cop #IO_OPEN
        bcc st_file_ok
        inc had_err & $ffff
        lda #(err_open & $ffff)
        ldx #err_open_len
        jsr write_stderr
        inc arg_idx & $ffff
        bra st_arg_loop

st_file_ok:
        sta fd & $ffff

st_process_fd:
        stz runlen & $ffff
        stz rlen & $ffff
        stz ridx & $ffff
        jsr process_stream
        bcs st_stream_io_err

        lda fd & $ffff
        beq st_next_arg
        cop #IO_CLOSE

st_next_arg:
        inc arg_idx & $ffff
        brl st_arg_loop

st_check_stdin:
        lda saw_file & $ffff
        bne st_finish
        stz fd & $ffff
        stz runlen & $ffff
        stz rlen & $ffff
        stz ridx & $ffff
        jsr process_stream
        bcs st_stream_io_err

st_finish:
        jsr flush_outbuf
        bcs st_finish_io_err
        lda had_err & $ffff
        bne st_exit_err
        lda #0
        cop #PROC_EXIT

st_stream_io_err:
        inc had_err & $ffff
        lda #(err_io & $ffff)
        ldx #err_io_len
        jsr write_stderr
        lda fd & $ffff
        beq st_next_arg
        cop #IO_CLOSE
        bra st_next_arg

st_finish_io_err:
        lda #(err_io & $ffff)
        ldx #err_io_len
        jsr write_stderr
st_exit_err:
        lda #1
        cop #PROC_EXIT

st_usage_err:
        lda #(err_usage & $ffff)
        ldx #err_usage_len
        jsr write_stderr
        lda #1
        cop #PROC_EXIT

process_stream:
ps_read_loop:
        lda fd & $ffff
        ldx #(inbuf & $ffff)
        ldy #512
        cop #IO_READ
        bcc ps_not_rd_err
        brl ps_err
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
        bcs ps_read_loop

        sep #$20
        ldx ridx & $ffff
        lda inbuf & $ffff,x
        sta ch & $ffff
        rep #$30

        inc ridx & $ffff
        jsr check_printable
        bcs ps_is_print

        lda runlen & $ffff
        beq ps_byte_loop
        cmp min_run & $ffff
        bcc ps_discard_run

        jsr emit_crlf
        bcs ps_err
        stz runlen & $ffff
        bra ps_byte_loop

ps_discard_run:
        stz runlen & $ffff
        bra ps_byte_loop

ps_is_print:
        lda runlen & $ffff
        cmp min_run & $ffff
        bcs ps_emit_char_direct

        ldx runlen & $ffff
        sep #$20
        lda ch & $ffff
        sta runbuf & $ffff,x
        rep #$30
        inc runlen & $ffff

        lda runlen & $ffff
        cmp min_run & $ffff
        bne ps_byte_loop

        ldx #0
ps_flush_min:
        phx
        sep #$20
        lda runbuf & $ffff,x
        sta ch & $ffff
        rep #$30
        jsr stage_byte
        plx
        bcs ps_err
        inx
        cpx min_run & $ffff
        bne ps_flush_min
        jmp ps_byte_loop

ps_emit_char_direct:
        jsr stage_byte
        bcs ps_err
        inc runlen & $ffff
        jmp ps_byte_loop

ps_eof:
        lda runlen & $ffff
        cmp min_run & $ffff
        bcc ps_ok
        jsr emit_crlf
        bcs ps_err
ps_ok:
        clc
        rts
ps_err:
        sec
        rts

get_argv_ptr:
        lda arg_idx & $ffff
        asl a
        clc
        adc argv_dp & $ffff
        tax
        lda $00,x               ; argv[i] DP offset (callers read via dp,X;
        rts                     ; st_file_arg adds dpbase for the kernel open)

parse_min_run_opt:
        lda cur_arg & $ffff
        inc a
        inc a
        sta opt_p & $ffff
        sep #$20
        ldx opt_p & $ffff
        lda $0000,x
        bne pmo_have_str
        rep #$30
        inc arg_idx & $ffff
        lda arg_idx & $ffff
        cmp argc_save & $ffff
        bcs pmo_err
        jsr get_argv_ptr
        sta opt_p & $ffff
pmo_have_str:
        rep #$30
        stz acc_val & $ffff
        stz has_dig & $ffff
pmo_dig_loop:
        sep #$20
        ldx opt_p & $ffff
        lda $0000,x
        beq pmo_end
        cmp #'0'
        bcc pmo_err_8
        cmp #'9'+1
        bcs pmo_err_8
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
        sta acc_val & $ffff
        lda #1
        sta has_dig & $ffff
        inc opt_p & $ffff
        bra pmo_dig_loop
pmo_end:
        rep #$30
        lda has_dig & $ffff
        beq pmo_err
        lda acc_val & $ffff
        beq pmo_err
        cmp #MAX_MIN_RUN+1
        bcs pmo_err
        sta min_run & $ffff
        clc
        rts
pmo_err_8:
        rep #$30
pmo_err:
        sec
        rts

st_ok6:

st_flush_out:
        jsr flush_outbuf
        bcc st_ok7
        jmp st_io_err
st_ok7:
        lda #0
        cop #PROC_EXIT

st_open_err:
        lda #(err_open & $ffff)
        ldx #err_open_len
        jsr write_stderr
        lda #1
        cop #PROC_EXIT

st_io_err:
        lda #(err_io & $ffff)
        ldx #err_io_len
        jsr write_stderr
        lda #1
        cop #PROC_EXIT

; -------------------------------------------------------------------
; check_printable: tests ch (low byte).
; Returns C=1 if ch == $09 (TAB) or $20 <= ch <= $7E; else C=0.
; Preserves 16-bit mode on exit.
; -------------------------------------------------------------------
check_printable:
        sep #$20
        lda ch & $ffff
        cmp #$09
        beq cp_yes
        cmp #$20
        bcc cp_no
        cmp #$7F
        bcs cp_no
cp_yes:
        rep #$30
        sec
        rts
cp_no:
        rep #$30
        clc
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
; emit_crlf: stages CR (13) then LF (10).
; Returns C=0 on success, C=1 on IO_WRITE error.
; -------------------------------------------------------------------
emit_crlf:
        sep #$20
        lda #13
        sta ch & $ffff
        rep #$30
        jsr stage_byte
        bcs ec_fail
        sep #$20
        lda #10
        sta ch & $ffff
        rep #$30
        jsr stage_byte
        bcs ec_fail
        clc
        rts
ec_fail:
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
; write_stderr: A = buf (DBR-off), X = len
write_stderr:
        phx                     ; save len on stack
        tax                     ; X = buf (DBR-off)
        ply                     ; Y = len
        lda #2                  ; fd 2 = stderr
        cop #IO_WRITE
        rts

.segment "DATA"
dpbase:    .word 0
argv_dp:   .word 0
argc_save: .word 0
arg_idx:   .word 0
cur_arg:   .word 0
opt_p:     .word 0
acc_val:   .word 0
tmp_mul:   .word 0
has_dig:   .word 0
saw_file:  .word 0
min_run:   .word 0
fd:        .word 0
rlen:      .word 0
ridx:      .word 0
runlen:    .word 0
outpos:    .word 0
had_err:   .word 0
ch:        .word 0
runbuf:    .res MAX_MIN_RUN
inbuf:     .res 512
outbuf:    .res 512

err_usage:
        .byte "strings: usage: strings [-n len] [file ...]",13,10
err_usage_len = * - err_usage

err_open:
        .byte "strings: open failed",13,10
err_open_len = * - err_open

err_io:
        .byte "strings: i/o error",13,10
err_io_len = * - err_io
