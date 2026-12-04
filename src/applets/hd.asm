; hd.x65 - Hexdump utility with side-by-side ASCII and VT100 SGR styling
; Format per line:
;   00000000  48 45 4C 4C 4F 20 57 4F  52 4C 44 0D 0A .. .. ..  |HELLO WORLD.....|
; Reads argv[1] if provided, else stdin (fd 0).
; Entry ABI: A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con.

        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT = 4
IO_OPEN   = 60
IO_READ   = 64
IO_WRITE  = 66
O_RDONLY  = $0001
LINE_MAX  = 16
OUT_CAP   = 256

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase & $ffff

        stz fd & $ffff
        stz off_lo & $ffff
        stz off_hi & $ffff
        stz rlen & $ffff
        stz ridx & $ffff
        stz outpos & $ffff

        cpy #2                  ; argc >= 2 -> open argv[1]
        bcc hd_main_loop

        txa
        clc
        adc #2                  ; &argv[1] in caller DP
        tax
        lda $00,x               ; argv[1] DP offset
        clc
        adc dpbase & $ffff      ; bank-0 path address
        tax
        lda #O_RDONLY
        cop #IO_OPEN
        bcs hd_open_err
        sta fd & $ffff

hd_main_loop:
        jsr read_line_chunk     ; fills lbuf[0 .. llen-1] (0..16 bytes); A = llen
        bcs hd_io_err
        cmp #0
        beq hd_done

        jsr format_and_emit_line
        bcs hd_io_err

        ; Advance 32-bit byte offset by llen
        lda off_lo & $ffff
        clc
        adc llen & $ffff
        sta off_lo & $ffff
        lda off_hi & $ffff
        adc #$0000
        sta off_hi & $ffff

        bra hd_main_loop

hd_done:
        jsr flush_outbuf
        bcs hd_io_err
        lda #0
        cop #PROC_EXIT

hd_open_err:
        lda #(err_open & $ffff)
        ldx #err_open_len
        jsr write_stderr
        lda #1
        cop #PROC_EXIT

hd_io_err:
        lda #(err_io & $ffff)
        ldx #err_io_len
        jsr write_stderr
        lda #1
        cop #PROC_EXIT

; -------------------------------------------------------------------
; read_line_chunk: gathers up to LINE_MAX (16) bytes from fd into lbuf.
; Returns A = llen (0 on EOF), C=0 on success, C=1 on IO_READ error.
; -------------------------------------------------------------------
read_line_chunk:
        stz llen & $ffff
rl_loop:
        lda llen & $ffff
        cmp #LINE_MAX
        bcs rl_full

        lda ridx & $ffff
        cmp rlen & $ffff
        bcc rl_take_byte

        lda fd & $ffff
        ldx #(inbuf & $ffff)
        ldy #512
        cop #IO_READ
        bcs rl_err
        cmp #0
        beq rl_full
        sta rlen & $ffff
        lda #0                  ; 16-bit clear: emulator STZ stores one byte only
        sta ridx & $ffff

rl_take_byte:
        sep #$20
        ldx ridx & $ffff
        lda inbuf & $ffff,x
        ldx llen & $ffff
        sta lbuf & $ffff,x
        rep #$30
        inc ridx & $ffff
        inc llen & $ffff
        bra rl_loop

rl_full:
        lda llen & $ffff
        clc
        rts
rl_err:
        sec
        rts

; -------------------------------------------------------------------
; format_and_emit_line: formats lbuf[0 .. llen-1] at off_hi:off_lo
; with VT100 SGR attributes and stages into outbuf.
; Returns C=0 on success, C=1 on IO_WRITE error.
; -------------------------------------------------------------------
format_and_emit_line:
        ; 1. Offset column in amber/yellow (ESC[33m)
        lda #(sgr_amber & $ffff)
        ldx #sgr_amber_len
        jsr stage_bytes
        bcc fe_ok1
        jmp fe_err
fe_ok1:

        lda off_hi & $ffff
        jsr stage_hex16
        bcc fe_ok2
        jmp fe_err
fe_ok2:
        lda off_lo & $ffff
        jsr stage_hex16
        bcc fe_ok3
        jmp fe_err
fe_ok3:

        ; Two spaces after offset
        lda #' '
        jsr stage_byte1
        bcc fe_ok4
        jmp fe_err
fe_ok4:
        lda #' '
        jsr stage_byte1
        bcc fe_ok5
        jmp fe_err
fe_ok5:

        ; Reset SGR for hex bytes
        lda #(sgr_reset & $ffff)
        ldx #sgr_reset_len
        jsr stage_bytes
        bcc fe_ok6
        jmp fe_err
fe_ok6:

        ; 2. 16 hex byte slots (extra space after byte 7)
        stz col_idx & $ffff
fe_hex_loop:
        lda col_idx & $ffff
        cmp #LINE_MAX
        bcs fe_ascii_col

        cmp #8
        bne fe_no_midgap
        lda #' '
        jsr stage_byte1
        bcc fe_ok7
        jmp fe_err
fe_ok7:

fe_no_midgap:
        lda col_idx & $ffff
        cmp llen & $ffff
        bcs fe_hex_pad

        sep #$20
        ldx col_idx & $ffff
        lda lbuf & $ffff,x
        rep #$30
        jsr stage_hex8
        bcc fe_ok8
        jmp fe_err
fe_ok8:
        bra fe_hex_sp

fe_hex_pad:
        lda #' '
        jsr stage_byte1
        bcc fe_ok9
        jmp fe_err
fe_ok9:
        lda #' '
        jsr stage_byte1
        bcc fe_ok10
        jmp fe_err
fe_ok10:

fe_hex_sp:
        lda #' '
        jsr stage_byte1
        bcc fe_ok11
        jmp fe_err
fe_ok11:

        inc col_idx & $ffff
        bra fe_hex_loop

; 3. Separator " |" in amber (ESC[33m)
fe_ascii_col:
        lda #(sgr_amber & $ffff)
        ldx #sgr_amber_len
        jsr stage_bytes
        bcc fe_ok12
        jmp fe_err
fe_ok12:

        lda #' '
        jsr stage_byte1
        bcc fe_ok13
        jmp fe_err
fe_ok13:
        lda #'|'
        jsr stage_byte1
        bcc fe_ok14
        jmp fe_err
fe_ok14:

        ; 4. 16 ASCII characters (ESC[1;33m for printable, ESC[33m for '.')
        stz col_idx & $ffff
fe_asc_loop:
        lda col_idx & $ffff
        cmp #LINE_MAX
        bcs fe_line_end

        cmp llen & $ffff
        bcs fe_asc_pad

        sep #$20
        ldx col_idx & $ffff
        lda lbuf & $ffff,x
        rep #$30
        and #$00ff
        cmp #$20
        bcc fe_asc_dot
        cmp #$7f
        bcs fe_asc_dot

        pha
        lda #(sgr_bright & $ffff)
        ldx #sgr_bright_len
        jsr stage_bytes
        pla
        bcc fe_ok15
        jmp fe_err
fe_ok15:
        jsr stage_byte1
        bcc fe_ok16
        jmp fe_err
fe_ok16:
        bra fe_asc_next

fe_asc_dot:
        lda #(sgr_amber & $ffff)
        ldx #sgr_amber_len
        jsr stage_bytes
        bcc fe_ok17
        jmp fe_err
fe_ok17:
        lda #'.'
        jsr stage_byte1
        bcc fe_ok18
        jmp fe_err
fe_ok18:
        bra fe_asc_next

fe_asc_pad:
        lda #' '
        jsr stage_byte1
        bcc fe_ok19
        jmp fe_err
fe_ok19:

fe_asc_next:
        inc col_idx & $ffff
        bra fe_asc_loop

; 5. Closing '|' + SGR reset + CRLF
fe_line_end:
        lda #(sgr_amber & $ffff)
        ldx #sgr_amber_len
        jsr stage_bytes
        bcc fe_ok20
        jmp fe_err
fe_ok20:

        lda #'|'
        jsr stage_byte1
        bcc fe_ok21
        jmp fe_err
fe_ok21:

        lda #(sgr_reset & $ffff)
        ldx #sgr_reset_len
        jsr stage_bytes
        bcc fe_ok22
        jmp fe_err
fe_ok22:

        lda #13
        jsr stage_byte1
        bcc fe_ok23
        jmp fe_err
fe_ok23:
        lda #10
        jsr stage_byte1
        bcc fe_ok24
        jmp fe_err
fe_ok24:

        clc
        rts
fe_err:
        sec
        rts

; -------------------------------------------------------------------
; stage_hex16: stages 4 uppercase hex digits for 16-bit value in A.
; -------------------------------------------------------------------
stage_hex16:
        pha
        lda 1,s
        xba
        jsr stage_hex8
        bcs sh16_err
        pla
        jsr stage_hex8
        bcs sh16_err2
        clc
        rts
sh16_err:
        pla
sh16_err2:
        sec
        rts

; -------------------------------------------------------------------
; stage_hex8: stages 2 uppercase hex digits for low byte of A.
; -------------------------------------------------------------------
stage_hex8:
        pha
        lda 1,s
        and #$00ff
        lsr a
        lsr a
        lsr a
        lsr a
        jsr nibble_to_ascii
        jsr stage_byte1
        bcs sh8_err
        pla
        jsr nibble_to_ascii
        jsr stage_byte1
        bcs sh8_err2
        clc
        rts
sh8_err:
        pla
sh8_err2:
        sec
        rts

nibble_to_ascii:
        and #$000f
        cmp #10
        bcc nta_dec
        adc #'A' - 10 - 1
        rts
nta_dec:
        adc #'0'
        rts

; -------------------------------------------------------------------
; stage_byte1: appends low byte of A into outbuf, flushing if full.
; -------------------------------------------------------------------
stage_byte1:
        pha
        lda outpos & $ffff
        cmp #OUT_CAP
        bcc sb1_ok_cap
        jsr flush_outbuf
        bcs sb1_err
sb1_ok_cap:
        pla
        sep #$20
        ldx outpos & $ffff
        sta outbuf & $ffff,x
        rep #$30
        inc outpos & $ffff
        clc
        rts
sb1_err:
        pla
        sec
        rts

; -------------------------------------------------------------------
; stage_bytes: A = buf offset (DBR-off), X = byte count.
; -------------------------------------------------------------------
stage_bytes:
        sta tmp_src & $ffff
        stx tmp_cnt & $ffff
        stz tmp_idx & $ffff
sbs_loop:
        lda tmp_idx & $ffff
        cmp tmp_cnt & $ffff
        bcs sbs_done

        lda tmp_src & $ffff
        sec
        sbc #(strbase & $ffff)
        clc
        adc tmp_idx & $ffff
        tax
        sep #$20
        lda strbase & $ffff,x
        rep #$30
        jsr stage_byte1
        bcs sbs_err

        inc tmp_idx & $ffff
        bra sbs_loop

sbs_done:
        clc
        rts
sbs_err:
        sec
        rts

; -------------------------------------------------------------------
; flush_outbuf: flushes outbuf[0 .. outpos-1] to stdout (fd 1).
; -------------------------------------------------------------------
flush_outbuf:
        lda outpos & $ffff
        beq fo_empty
        ldy outpos & $ffff
        lda #1
        ldx #(outbuf & $ffff)
        cop #IO_WRITE
        bcs fo_err
        stz outpos & $ffff
fo_empty:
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
dpbase:   .word 0
fd:       .word 0
off_lo:   .word 0
off_hi:   .word 0
rlen:     .word 0
ridx:     .word 0
llen:     .word 0
col_idx:  .word 0
outpos:   .word 0
tmp_src:  .word 0
tmp_cnt:  .word 0
tmp_idx:  .word 0
lbuf:     .res LINE_MAX
inbuf:    .res 512
outbuf:   .res OUT_CAP

strbase = sgr_reset

sgr_reset:
        .byte 27,"[0m"
sgr_reset_len = * - sgr_reset

sgr_amber:
        .byte 27,"[33m"
sgr_amber_len = * - sgr_amber

sgr_bright:
        .byte 27,"[1;33m"
sgr_bright_len = * - sgr_bright

err_open:
        .byte "hd: open failed",13,10
err_open_len = * - err_open

err_io:
        .byte "hd: i/o error",13,10
err_io_len = * - err_io
