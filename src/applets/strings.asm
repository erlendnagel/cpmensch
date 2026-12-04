; strings.x65 - Base utility: strings [file]
; Emits sequences of >= 4 printable chars (or tab) followed by CRLF.
; Reads argv[1] if given, else stdin (fd 0).
; Entry (canvas 19): A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con.
        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT = 4
IO_OPEN   = 60
IO_READ   = 64
IO_WRITE  = 66
O_RDONLY  = $0001
MIN_RUN   = 4

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase & $ffff

        stz fd & $ffff          ; default fd = 0 (stdin)
        stz runlen & $ffff      ; current run length
        stz outpos & $ffff      ; staged output bytes in outbuf
        stz had_err & $ffff

        cpy #2                  ; argc >= 2 -> open argv[1]
        bcc st_read_loop

        txa
        clc
        adc #2                  ; &argv[1] in caller DP
        tax
        lda $00,x               ; dp,X: argv[1] DP offset
        clc
        adc dpbase & $ffff      ; bank-0 address of path string
        tax
        lda #O_RDONLY
        cop #IO_OPEN
        bcc st_ok1
        jmp st_open_err
st_ok1:
        sta fd & $ffff

st_read_loop:
        lda fd & $ffff
        ldx #(inbuf & $ffff)
        ldy #512
        cop #IO_READ
        bcc st_ok2
        jmp st_io_err
st_ok2:
        cmp #0
        bne st_ok8
        jmp st_eof
st_ok8:
        sta rlen & $ffff
        lda #0                  ; 16-bit clear: emulator STZ stores one byte only
        sta ridx & $ffff

st_byte_loop:
        lda ridx & $ffff
        cmp rlen & $ffff
        bcs st_read_loop

        sep #$20
        ldx ridx & $ffff
        lda inbuf & $ffff,x
        sta ch & $ffff
        rep #$30

        inc ridx & $ffff
        jsr check_printable     ; C=1 if printable/TAB, C=0 otherwise
        bcs st_is_print

        ; Non-printable character: end current run
        lda runlen & $ffff
        beq st_byte_loop        ; nothing buffered in active run
        cmp #MIN_RUN
        bcc st_discard_run      ; run < MIN_RUN: drop buffered chars

        ; Qualifying run ended: emit CRLF and reset run
        jsr emit_crlf
        bcc st_ok3
        jmp st_io_err
st_ok3:
        stz runlen & $ffff
        bra st_byte_loop

st_discard_run:
        stz runlen & $ffff
        bra st_byte_loop

st_is_print:
        lda runlen & $ffff
        cmp #MIN_RUN
        bcs st_emit_char_direct ; already >= MIN_RUN: stream directly

        ; Still accumulating in runbuf[0 .. MIN_RUN-1]
        ldx runlen & $ffff
        sep #$20
        lda ch & $ffff
        sta runbuf & $ffff,x
        rep #$30
        inc runlen & $ffff

        lda runlen & $ffff
        cmp #MIN_RUN
        bne st_byte_loop

        ; Just reached MIN_RUN: flush runbuf[0 .. MIN_RUN-1] to outbuf
        ldx #0
st_flush_min:
        phx
        sep #$20
        lda runbuf & $ffff,x
        sta ch & $ffff
        rep #$30
        jsr stage_byte
        plx
        bcc st_ok4
        jmp st_io_err
st_ok4:
        inx
        cpx #MIN_RUN
        bne st_flush_min
        jmp st_byte_loop

st_emit_char_direct:
        jsr stage_byte
        bcc st_ok5
        jmp st_io_err
st_ok5:
        inc runlen & $ffff
        jmp st_byte_loop

st_eof:
        ; Flush any active run that reached MIN_RUN before EOF
        lda runlen & $ffff
        cmp #MIN_RUN
        bcc st_flush_out
        jsr emit_crlf
        bcc st_ok6
        jmp st_io_err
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
dpbase:  .word 0
fd:      .word 0
rlen:    .word 0
ridx:    .word 0
runlen:  .word 0
outpos:  .word 0
had_err: .word 0
ch:      .word 0
runbuf:  .res MIN_RUN
inbuf:   .res 512
outbuf:  .res 512

err_open:
        .byte "strings: open failed",13,10
err_open_len = * - err_open

err_io:
        .byte "strings: i/o error",13,10
err_io_len = * - err_io
