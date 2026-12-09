; tail.x65 - Base utility: tail [-n lines] [file ...]
; Emits the last N lines (default 10) from each input file or stdin.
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

; Circular line buffer configuration: max lines supported in ring buffer.
; Buffer size = RING_CAP * 128 bytes = 8192 bytes.
RING_CAP     = 64
LINE_MAX     = 128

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

tl_arg_loop:
        lda arg_idx & $ffff
        cmp argc_save & $ffff
        bcc tl_arg_have
        brl tl_check_stdin
tl_arg_have:
        jsr get_argv_ptr
        sta cur_arg & $ffff

        sep #$20
        ldx cur_arg & $ffff
        lda $0000,x
        cmp #'-'
        bne tl_file_arg_8
        inx
        lda $0000,x
        beq tl_stdin_dash_8
        cmp #'n'
        beq tl_opt_n_8
        rep #$30
        bra tl_file_arg

tl_stdin_dash_8:
        rep #$30
        lda #1
        sta saw_file & $ffff
        stz fd & $ffff
        brl tl_process_fd

tl_opt_n_8:
        rep #$30
        jsr parse_lines_opt
        bcc tl_opt_ok
        brl tl_usage_err
tl_opt_ok:
        inc arg_idx & $ffff
        brl tl_arg_loop

tl_file_arg_8:
        rep #$30
tl_file_arg:
        lda #1
        sta saw_file & $ffff
        ldx cur_arg & $ffff
        txa
        clc
        adc dpbase & $ffff
        tax                     ; X = bank-0 absolute of path
        lda #O_RDONLY
        cop #IO_OPEN
        bcc tl_file_ok
        inc had_err & $ffff
        lda #(err_open & $ffff)
        ldx #err_open_len
        jsr write_stderr
        inc arg_idx & $ffff
        brl tl_arg_loop

tl_file_ok:
        sta fd & $ffff

tl_process_fd:
        jsr process_stream
        bcs tl_stream_io_err

        lda fd & $ffff
        beq tl_next_arg
        cop #IO_CLOSE

tl_next_arg:
        inc arg_idx & $ffff
        brl tl_arg_loop

tl_check_stdin:
        lda saw_file & $ffff
        bne tl_finish_tramp
        stz fd & $ffff
        jsr process_stream
        bcs tl_stream_io_err

tl_finish_tramp:
        brl tl_finish

tl_finish:
        jsr flush_outbuf
        bcs tl_finish_io_err
        lda had_err & $ffff
        bne tl_exit_err
        lda #0
        cop #PROC_EXIT

tl_stream_io_err:
        inc had_err & $ffff
        lda #(err_io & $ffff)
        ldx #err_io_len
        jsr write_stderr
        lda fd & $ffff
        beq tl_next_arg_tramp
        cop #IO_CLOSE
tl_next_arg_tramp:
        brl tl_next_arg

tl_finish_io_err:
        lda #(err_io & $ffff)
        ldx #err_io_len
        jsr write_stderr
tl_exit_err:
        lda #1
        cop #PROC_EXIT

tl_usage_err:
        lda #(err_usage & $ffff)
        ldx #err_usage_len
        jsr write_stderr
        lda #1
        cop #PROC_EXIT

; -------------------------------------------------------------------
; process_stream: reads entire fd into a circular ring buffer of lines,
; then emits the final min(total_stored, lines_want) lines to stdout.
; Returns C=0 on success, C=1 on IO_READ / IO_WRITE error.
; -------------------------------------------------------------------
process_stream:
        stz ring_head & $ffff   ; next slot to write into
        stz ring_count & $ffff  ; total active lines in ring
        stz cur_len & $ffff     ; current line accumulator length

        ; initialize line 0 length cell
        ldx #0
        stz ring_lens & $ffff,x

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
        brl ps_read_loop

ps_have_byte:
        sep #$20
        ldx ridx & $ffff
        lda inbuf & $ffff,x
        sta ch & $ffff
        rep #$30

        inc ridx & $ffff
        jsr append_ring_byte

        sep #$20
        lda ch & $ffff
        cmp #LF_CHAR
        rep #$30
        bne ps_not_lf

        jsr finish_ring_line
ps_not_lf:
        brl ps_byte_loop

ps_eof:
        ; If stream ended without trailing LF, finalize partial line
        lda cur_len & $ffff
        beq ps_emit_lines
        jsr finish_ring_line

ps_emit_lines:
        jsr emit_tail_lines
        bcc ps_emit_ok
        sec
        rts
ps_emit_ok:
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
; append_ring_byte: stores ch byte in current ring buffer line if room.
; -------------------------------------------------------------------
append_ring_byte:
        lda cur_len & $ffff
        cmp #(LINE_MAX - 1)
        bcs arb_full             ; drop extra chars past 127 bytes

        ; calculate base offset = ring_head * 128
        lda ring_head & $ffff
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a                   ; *128
        clc
        adc cur_len & $ffff
        tax                     ; X = byte offset in ring_buf

        sep #$20
        lda ch & $ffff
        sta ring_buf & $ffff,x
        rep #$30

        inc cur_len & $ffff

        ; update line length stored in ring_lens array
        lda ring_head & $ffff
        asl a
        tax
        lda cur_len & $ffff
        sta ring_lens & $ffff,x
arb_full:
        rts

; -------------------------------------------------------------------
; finish_ring_line: advances ring_head and updates ring_count.
; -------------------------------------------------------------------
finish_ring_line:
        ; advance ring_head = (ring_head + 1) mod RING_CAP
        lda ring_head & $ffff
        inc a
        cmp #RING_CAP
        bcc frl_head_ok
        lda #0
frl_head_ok:
        sta ring_head & $ffff

        ; cap or update ring_count
        lda ring_count & $ffff
        cmp #RING_CAP
        bcs frl_count_max
        inc ring_count & $ffff
frl_count_max:
        stz cur_len & $ffff

        ; reset new line length cell to 0
        lda ring_head & $ffff
        asl a
        tax
        stz ring_lens & $ffff,x
        rts

; -------------------------------------------------------------------
; emit_tail_lines: writes the last N lines from the ring buffer to outbuf.
; -------------------------------------------------------------------
emit_tail_lines:
        lda lines_want & $ffff
        beq etl_done_tramp

        ; num_emit = min(ring_count, lines_want)
        lda ring_count & $ffff
        beq etl_done_tramp
        cmp lines_want & $ffff
        bcc etl_use_rc
        lda lines_want & $ffff
etl_use_rc:
        sta emit_n & $ffff

        ; start_idx = (ring_head + RING_CAP - emit_n) mod RING_CAP
        lda ring_head & $ffff
        clc
        adc #RING_CAP
        sec
        sbc emit_n & $ffff

etl_mod_loop:
        cmp #RING_CAP
        bcc etl_idx_ok
        sec
        sbc #RING_CAP
        bra etl_mod_loop
etl_idx_ok:
        sta emit_idx & $ffff

etl_line_loop:
        lda emit_n & $ffff
        beq etl_done_tramp

        ; print line emit_idx
        lda emit_idx & $ffff
        asl a
        tax
        lda ring_lens & $ffff,x
        sta line_len & $ffff

        ; ptr = emit_idx * 128
        lda emit_idx & $ffff
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        sta line_off & $ffff

        stz byte_idx & $ffff
etl_byte_loop:
        lda byte_idx & $ffff
        cmp line_len & $ffff
        bcs etl_next_line

        ldx line_off & $ffff
        clc
        adc line_off & $ffff
        tax

        sep #$20
        lda ring_buf & $ffff,x
        sta ch & $ffff
        rep #$30

        jsr stage_byte
        bcs etl_err

        inc byte_idx & $ffff
        bra etl_byte_loop

etl_next_line:
        ; emit_idx = (emit_idx + 1) mod RING_CAP
        lda emit_idx & $ffff
        inc a
        cmp #RING_CAP
        bcc etl_inc_ok
        lda #0
etl_inc_ok:
        sta emit_idx & $ffff

        dec emit_n & $ffff
        brl etl_line_loop

etl_done_tramp:
        bra etl_done

etl_done:
        clc
        rts
etl_err:
        sec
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
        brl plo_dig_loop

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
fd:         .word 0
rlen:       .word 0
ridx:       .word 0
outpos:     .word 0
had_err:    .word 0
ch:         .word 0
cur_len:    .word 0
ring_head:  .word 0
ring_count: .word 0
emit_n:     .word 0
emit_idx:   .word 0
line_len:   .word 0
line_off:   .word 0
byte_idx:   .word 0
inbuf:      .res 512
outbuf:     .res 512
ring_lens:  .res RING_CAP * 2
ring_buf:   .res RING_CAP * LINE_MAX

err_usage:
        .byte "tail: usage: tail [-n lines] [file ...]",13,10
err_usage_len = * - err_usage

err_open:
        .byte "tail: open failed",13,10
err_open_len = * - err_open

err_io:
        .byte "tail: i/o error",13,10
err_io_len = * - err_io
