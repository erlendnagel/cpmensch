; grep.x65 - Base utility: grep <pattern> [file]
; Matches literal substring per line (split on LF 10, strips CR 13).
; Exits 0 if >= 1 line matched, 1 if no match, 2 on error.
; Entry ABI: A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con.

        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT = 4
IO_OPEN   = 60
IO_READ   = 64
IO_WRITE  = 66
O_RDONLY  = $0001
IN_CAP    = 512
OUT_CAP   = 512
LINE_CAP  = 256
PAT_CAP   = 128

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase & $ffff

        stz fd & $ffff
        stz rlen & $ffff
        stz ridx & $ffff
        stz llen & $ffff
        stz outpos & $ffff
        stz patlen & $ffff
        stz matched & $ffff

        ; Require at least argv[1] (pattern): argc >= 2
        cpy #2
        bcc gr_usage_err

        ; Copy pattern from argv[1] (DP offset at argv[0]+2) into patbuf
        stx argv_dp & $ffff
        ldx argv_dp & $ffff
        lda $02,x               ; dp,X: argv[1] DP offset
        clc
        adc dpbase & $ffff      ; bank-0 NUL-terminated pattern ptr
        sta pat_src & $ffff

        ldy #0
gr_copy_pat:
        sep #$20
        ldx pat_src & $ffff
        lda $0000,x
        beq gr_pat_done
        cpy #PAT_CAP
        bcs gr_pat_trunc
        sta patbuf & $ffff,y
        rep #$30
        inc pat_src & $ffff
        iny
        bra gr_copy_pat

gr_pat_trunc:
        rep #$30
        bra gr_pat_stored
gr_pat_done:
        rep #$30
gr_pat_stored:
        sty patlen & $ffff
        beq gr_empty_pat_err

        ; Optional file argument: argc >= 3 -> argv[2] at argv_dp + 4
        lda argc_save & $ffff
        ; Note: Y held argc at entry; check entry Y directly:
        ; (re-read DP $10 argc to be safe across any earlier work)
        lda $0010
        cmp #3
        bcc gr_scan_loop

        ldx argv_dp & $ffff
        lda $04,x               ; dp,X: argv[2] DP offset
        clc
        adc dpbase & $ffff
        tax
        lda #O_RDONLY
        cop #IO_OPEN
        bcs gr_open_err
        sta fd & $ffff

gr_scan_loop:
        jsr next_byte           ; A = byte (0..255) or $FFFF on EOF; C=1 on err
        bcs gr_io_err
        cmp #$ffff
        beq gr_eof

        cmp #10                 ; LF terminates line
        beq gr_end_line
        cmp #13                 ; strip CR
        beq gr_scan_loop

        ldx llen & $ffff
        cpx #LINE_CAP
        bcs gr_scan_loop        ; cap line buffer safely
        sep #$20
        sta linebuf & $ffff,x
        rep #$30
        inc llen & $ffff
        bra gr_scan_loop

gr_end_line:
        jsr eval_and_emit_line
        bcs gr_io_err
        stz llen & $ffff
        bra gr_scan_loop

gr_eof:
        ; Process trailing non-empty line without final LF
        lda llen & $ffff
        beq gr_finish
        jsr eval_and_emit_line
        bcs gr_io_err

gr_finish:
        jsr flush_outbuf
        bcs gr_io_err
        lda matched & $ffff
        beq gr_no_match
        lda #0
        cop #PROC_EXIT
gr_no_match:
        lda #1
        cop #PROC_EXIT

gr_usage_err:
        lda #(err_usage & $ffff)
        ldx #err_usage_len
        jsr write_stderr
        lda #2
        cop #PROC_EXIT

gr_empty_pat_err:
        lda #(err_pat & $ffff)
        ldx #err_pat_len
        jsr write_stderr
        lda #2
        cop #PROC_EXIT

gr_open_err:
        lda #(err_open & $ffff)
        ldx #err_open_len
        jsr write_stderr
        lda #2
        cop #PROC_EXIT

gr_io_err:
        lda #(err_io & $ffff)
        ldx #err_io_len
        jsr write_stderr
        lda #2
        cop #PROC_EXIT

; -------------------------------------------------------------------
; next_byte: reads next byte from inbuf (refilling via IO_READ).
; Returns C=0, A = $FFFF at EOF, else A = byte ($00..$FF).
; Returns C=1 on IO_READ error.
; -------------------------------------------------------------------
next_byte:
        lda ridx & $ffff
        cmp rlen & $ffff
        bcc nb_have

        lda fd & $ffff
        ldx #(inbuf & $ffff)
        ldy #IN_CAP
        cop #IO_READ
        bcs nb_err
        cmp #0
        beq nb_eof
        sta rlen & $ffff
        stz ridx & $ffff

nb_have:
        ldx ridx & $ffff
        sep #$20
        lda inbuf & $ffff,x
        sta tmp_b & $ffff
        rep #$30
        inc ridx & $ffff
        lda tmp_b & $ffff
        and #$00ff
        clc
        rts

nb_eof:
        lda #$ffff
        clc
        rts

nb_err:
        sec
        rts

; -------------------------------------------------------------------
; eval_and_emit_line: searches linebuf[0 .. llen-1] for patbuf[0 .. patlen-1].
; If found, stages linebuf + CRLF into outbuf and marks matched = 1.
; Returns C=0 on success, C=1 on flush error.
; -------------------------------------------------------------------
eval_and_emit_line:
        jsr match_line
        bcc ee_done             ; C=0 -> no match

        lda #1
        sta matched & $ffff

        stz l_pos & $ffff
ee_copy_line:
        lda l_pos & $ffff
        cmp llen & $ffff
        bcs ee_crlf

        ldx l_pos & $ffff
        sep #$20
        lda linebuf & $ffff,x
        rep #$30
        jsr stage_byte
        bcs ee_err
        inc l_pos & $ffff
        bra ee_copy_line

ee_crlf:
        lda #13
        jsr stage_byte
        bcs ee_err
        lda #10
        jsr stage_byte
        bcs ee_err

ee_done:
        clc
        rts
ee_err:
        sec
        rts

; -------------------------------------------------------------------
; match_line: returns C=1 if patbuf[0..patlen-1] occurs in
; linebuf[0..llen-1], else C=0.
; -------------------------------------------------------------------
match_line:
        lda patlen & $ffff
        beq ml_no                 ; empty pattern rejected earlier
        cmp llen & $ffff
        beq ml_try_start
        bcs ml_no                 ; patlen > llen -> cannot match

ml_try_start:
        ; max start index = llen - patlen
        sec
        lda llen & $ffff
        sbc patlen & $ffff
        sta max_start & $ffff
        stz cand_idx & $ffff

ml_outer:
        lda cand_idx & $ffff
        cmp max_start & $ffff
        bcc ml_check_at
        beq ml_check_at
        bra ml_no

ml_check_at:
        stz p_idx & $ffff

ml_inner:
        lda p_idx & $ffff
        cmp patlen & $ffff
        bcs ml_yes                  ; all pattern chars matched

        lda cand_idx & $ffff
        clc
        adc p_idx & $ffff
        tax

        sep #$20
        lda linebuf & $ffff,x
        ldy p_idx & $ffff
        cmp patbuf & $ffff,y
        rep #$30
        bne ml_next_cand

        inc p_idx & $ffff
        bra ml_inner

ml_next_cand:
        inc cand_idx & $ffff
        bra ml_outer

ml_yes:
        sec
        rts
ml_no:
        clc
        rts

; -------------------------------------------------------------------
; stage_byte: appends low byte of A to outbuf, flushing when full.
; -------------------------------------------------------------------
stage_byte:
        pha
        lda outpos & $ffff
        cmp #OUT_CAP
        bcc sb_ok
        jsr flush_outbuf
        bcs sb_fail
sb_ok:
        pla
        sep #$20
        ldx outpos & $ffff
        sta outbuf & $ffff,x
        rep #$30
        inc outpos & $ffff
        clc
        rts
sb_fail:
        pla
        sec
        rts

; -------------------------------------------------------------------
; flush_outbuf: writes outbuf[0 .. outpos-1] to stdout (fd 1).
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
; write_stderr: A = buf (DBR-off), X = byte length.
; -------------------------------------------------------------------
write_stderr:
        phx
        tax
        ply
        lda #2
        cop #IO_WRITE
        rts

        .segment "DATA"
dpbase:    .word 0
argv_dp:   .word 0
argc_save: .word 0
pat_src:   .word 0
fd:        .word 0
rlen:      .word 0
ridx:      .word 0
llen:      .word 0
l_pos:     .word 0
patlen:    .word 0
cand_idx:  .word 0
max_start: .word 0
p_idx:     .word 0
outpos:    .word 0
matched:   .word 0
tmp_b:     .word 0
patbuf:    .res PAT_CAP
linebuf:   .res LINE_CAP
inbuf:     .res IN_CAP
outbuf:    .res OUT_CAP

err_usage:
        .byte "grep: usage: grep pattern [file]",13,10
err_usage_len = * - err_usage

err_pat:
        .byte "grep: empty pattern",13,10
err_pat_len = * - err_pat

err_open:
        .byte "grep: open failed",13,10
err_open_len = * - err_open

err_io:
        .byte "grep: i/o error",13,10
err_io_len = * - err_io
