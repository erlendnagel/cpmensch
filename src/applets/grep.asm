; grep.x65 - Base utility: grep [-n] [-v] <pattern> [file]
; Matches literal substring per line (split on LF 10, strips CR 13).
;   -n : prefix output lines with 1-based line number and ':'
;   -v : invert match (select lines that do NOT match pattern)
; Exits 0 if >= 1 line selected, 1 if none selected, 2 on error.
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
        stz flag_n & $ffff
        stz flag_v & $ffff
        stz arg_idx & $ffff
        stz pat_set & $ffff
        stz file_set & $ffff

        ; Line numbers start at 1 (32-bit counter: lineno_hi:lineno_lo)
        lda #1
        sta lineno_lo & $ffff
        stz lineno_hi & $ffff

        ; Save entry argc (Y) and argv DP base (X)
        tya
        sta argc_save & $ffff
        stx argv_dp & $ffff

        ; Start scanning positional arguments at argv[1] (index 1)
        lda #1
        sta arg_idx & $ffff

gr_arg_loop:
        lda arg_idx & $ffff
        cmp argc_save & $ffff
        bcs gr_args_done

        jsr get_argv_ptr        ; A = bank-0 address of argv[arg_idx]
        sta cur_arg & $ffff

        ; Check if pat_set == 0 and arg starts with '-' and has >= 2 chars
        lda pat_set & $ffff
        bne gr_non_flag

        sep #$20
        ldx cur_arg & $ffff
        lda $0000,x
        cmp #'-'
        bne gr_non_flag_8
        inx
        lda $0000,x
        beq gr_non_flag_8       ; lone "-" is treated as pattern, not a flag
        rep #$30

        ; Parse combined flag characters in this argv entry
        jsr parse_flag_word
        bcs gr_usage_err
        inc arg_idx & $ffff
        bra gr_arg_loop

gr_non_flag_8:
        rep #$30

gr_non_flag:
        lda pat_set & $ffff
        bne gr_check_file

        ; First non-flag argument is <pattern>
        jsr copy_pattern
        bcs gr_usage_err
        lda #1
        sta pat_set & $ffff
        inc arg_idx & $ffff
        bra gr_arg_loop

gr_check_file:
        lda file_set & $ffff
        bne gr_usage_err        ; too many positional arguments

        ldx cur_arg & $ffff
        lda #O_RDONLY
        cop #IO_OPEN
        bcs gr_open_err
        sta fd & $ffff
        lda #1
        sta file_set & $ffff
        inc arg_idx & $ffff
        bra gr_arg_loop

gr_args_done:
        lda pat_set & $ffff
        beq gr_usage_err
        lda patlen & $ffff
        beq gr_empty_pat_err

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
        jsr inc_lineno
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
; get_argv_ptr: returns bank-0 pointer to argv[arg_idx] in A.
; -------------------------------------------------------------------
get_argv_ptr:
        lda arg_idx & $ffff
        asl a                   ; 2 bytes per DP pointer entry
        clc
        adc argv_dp & $ffff
        tax
        lda $00,x               ; dp,X: argv[i] DP offset
        clc
        adc dpbase & $ffff
        rts

; -------------------------------------------------------------------
; parse_flag_word: parses characters after '-' at (cur_arg + 1).
; Accepts 'n' and 'v'. Sets C=1 on unknown flag character.
; -------------------------------------------------------------------
parse_flag_word:
        lda cur_arg & $ffff
        inc a
        sta flg_ptr & $ffff

pfw_loop:
        sep #$20
        ldx flg_ptr & $ffff
        lda $0000,x
        beq pfw_ok
        cmp #'n'
        beq pfw_set_n
        cmp #'v'
        beq pfw_set_v
        rep #$30
        sec
        rts

pfw_set_n:
        rep #$30
        lda #1
        sta flag_n & $ffff
        bra pfw_next

pfw_set_v:
        rep #$30
        lda #1
        sta flag_v & $ffff
        bra pfw_next

pfw_next:
        inc flg_ptr & $ffff
        bra pfw_loop

pfw_ok:
        rep #$30
        clc
        rts

; -------------------------------------------------------------------
; copy_pattern: copies NUL-terminated string at cur_arg into patbuf.
; Sets patlen. Returns C=0.
; -------------------------------------------------------------------
copy_pattern:
        lda cur_arg & $ffff
        sta pat_src & $ffff
        ldy #0
cp_loop:
        sep #$20
        ldx pat_src & $ffff
        lda $0000,x
        beq cp_done
        cpy #PAT_CAP
        bcs cp_trunc
        sta patbuf & $ffff,y
        rep #$30
        inc pat_src & $ffff
        iny
        bra cp_loop

cp_trunc:
        rep #$30
        bra cp_store
cp_done:
        rep #$30
cp_store:
        sty patlen & $ffff
        clc
        rts

; -------------------------------------------------------------------
; inc_lineno: increments 32-bit lineno_hi:lineno_lo by 1.
; -------------------------------------------------------------------
inc_lineno:
        inc lineno_lo & $ffff
        bne il_done
        inc lineno_hi & $ffff
il_done:
        rts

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
; eval_and_emit_line: checks literal match, applies -v inversion,
; optionally stages "<lineno>:", then stages linebuf + CRLF.
; Returns C=0 on success, C=1 on flush error.
; -------------------------------------------------------------------
eval_and_emit_line:
        jsr match_line          ; C=1 if pattern found, C=0 if not found
        bcc ee_not_found
        lda #1
        bra ee_got_raw
ee_not_found:
        lda #0
ee_got_raw:
        ; If flag_v != 0, invert match result (0 <-> 1)
        ldx flag_v & $ffff
        beq ee_select_ok
        eor #$0001
ee_select_ok:
        beq ee_done             ; not selected -> skip line

        lda #1
        sta matched & $ffff

        ; If flag_n != 0, emit decimal line number followed by ':'
        lda flag_n & $ffff
        beq ee_copy_line
        jsr emit_lineno_prefix
        bcs ee_err

ee_copy_line:
        stz l_pos & $ffff
ee_copy_loop:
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
        bra ee_copy_loop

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
; emit_lineno_prefix: formats 32-bit lineno_hi:lineno_lo in decimal,
; stages digits + ':' into outbuf.
; -------------------------------------------------------------------
emit_lineno_prefix:
        lda lineno_lo & $ffff
        sta rem_lo & $ffff
        lda lineno_hi & $ffff
        sta rem_hi & $ffff
        stz num_len & $ffff

elp_div_loop:
        ; Divide 32-bit rem_hi:rem_lo by 10 -> quotient in q_hi:q_lo, rem in A (0..9)
        jsr div32_by_10
        clc
        adc #'0'
        ldx num_len & $ffff
        sep #$20
        sta numbuf & $ffff,x
        rep #$30
        inc num_len & $ffff

        lda q_lo & $ffff
        sta rem_lo & $ffff
        lda q_hi & $ffff
        sta rem_hi & $ffff
        ora rem_lo & $ffff
        bne elp_div_loop

        ; Emit digits in reverse (most-significant first)
        ldx num_len & $ffff
elp_emit_digits:
        dex
        phx
        sep #$20
        lda numbuf & $ffff,x
        rep #$30
        jsr stage_byte
        plx
        bcs elp_err
        cpx #0
        bne elp_emit_digits

        lda #':'
        jsr stage_byte
        bcs elp_err
        clc
        rts
elp_err:
        sec
        rts

; -------------------------------------------------------------------
; div32_by_10: divides 32-bit rem_hi:rem_lo by 10.
; Outputs: q_hi:q_lo = quotient, A = remainder (0..9).
; -------------------------------------------------------------------
div32_by_10:
        stz q_lo & $ffff
        stz q_hi & $ffff
        stz acc_rem & $ffff
        ldy #32

d32_loop:
        ; Shift rem_hi:rem_lo left by 1; MSB into C
        asl rem_lo & $ffff
        rol rem_hi & $ffff

        ; acc_rem = (acc_rem << 1) + C
        lda acc_rem & $ffff
        rol a
        sta acc_rem & $ffff

        ; Shift q_hi:q_lo left by 1
        asl q_lo & $ffff
        rol q_hi & $ffff

        ; If acc_rem >= 10: acc_rem -= 10, set LSB of q_lo
        lda acc_rem & $ffff
        cmp #10
        bcc d32_no_sub
        sec
        sbc #10
        sta acc_rem & $ffff
        inc q_lo & $ffff

d32_no_sub:
        dey
        bne d32_loop

        lda acc_rem & $ffff
        rts

; -------------------------------------------------------------------
; match_line: returns C=1 if patbuf[0..patlen-1] occurs in
; linebuf[0..llen-1], else C=0.
; -------------------------------------------------------------------
match_line:
        lda patlen & $ffff
        beq ml_no
        cmp llen & $ffff
        beq ml_try_start
        bcs ml_no

ml_try_start:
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
        bcs ml_yes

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
argc_save: .word 0
argv_dp:   .word 0
arg_idx:   .word 0
cur_arg:   .word 0
flg_ptr:   .word 0
pat_src:   .word 0
pat_set:   .word 0
file_set:  .word 0
flag_n:    .word 0
flag_v:    .word 0
fd:        .word 0
rlen:      .word 0
ridx:      .word 0
llen:      .word 0
l_pos:     .word 0
lineno_lo: .word 0
lineno_hi: .word 0
rem_lo:    .word 0
rem_hi:    .word 0
q_lo:      .word 0
q_hi:      .word 0
acc_rem:   .word 0
num_len:   .word 0
patlen:    .word 0
cand_idx:  .word 0
max_start: .word 0
p_idx:     .word 0
outpos:    .word 0
matched:   .word 0
tmp_b:     .word 0
numbuf:    .res 12
patbuf:    .res PAT_CAP
linebuf:   .res LINE_CAP
inbuf:     .res IN_CAP
outbuf:    .res OUT_CAP

err_usage:
        .byte "grep: usage: grep [-n] [-v] pattern [file]",13,10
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
