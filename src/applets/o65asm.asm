; o65asm.asm — Minimal native 65816 assembler emitting .o65 format
; Reads input from fd 0 (stdin), writes .o65 image to fd 1 (stdout).
; Entry: 65816 native or emulation mode; switches to native 16-bit index/acc.

        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT = 4
IO_READ   = 64
IO_WRITE  = 66

MAX_SRC   = 2048
MAX_SYM   = 64
MAX_CODE  = 2048
SYM_LEN   = 16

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
        bcs fail_io

        ; Pass 1: collect labels and compute instruction/data sizes
        lda #1
        sta pass_num & $ffff
        stz src_pos & $ffff
        stz code_len & $ffff
        jsr run_pass
        bcs fail_err

        ; Pass 2: emit machine code bytes into out_code
        lda #2
        sta pass_num & $ffff
        stz src_pos & $ffff
        stz code_len & $ffff
        jsr run_pass
        bcs fail_err

        jsr emit_o65
        bcs fail_io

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
        lda #1
        cop #PROC_EXIT

; -------------------------------------------------------------------
; read_source: reads chunks from fd 0 into src_buf until EOF (A=0).
; Returns C=0 on success, C=1 on IO_READ error.
; -------------------------------------------------------------------
read_source:
rs_loop:
        lda src_len & $ffff
        cmp #MAX_SRC
        bcs rs_ok

        lda #MAX_SRC
        sec
        sbc src_len & $ffff
        tay                     ; Y = remaining capacity

        lda src_len & $ffff
        clc
        adc #(src_buf & $ffff)
        tax                     ; X = destination buffer offset

        lda #0                  ; fd 0 = stdin
        cop #IO_READ
        bcs rs_err
        cmp #0
        beq rs_ok

        clc
        adc src_len & $ffff
        sta src_len & $ffff
        bra rs_loop

rs_ok:
        clc
        rts
rs_err:
        sec
        rts

; -------------------------------------------------------------------
; run_pass: scans src_buf line by line.
; Handles "label:" definitions, ".byte n", "nop", "rts", "clc", "sec".
; Returns C=0 on success, C=1 on parse/table error.
; -------------------------------------------------------------------
run_pass:
rp_line:
        lda src_pos & $ffff
        cmp src_len & $ffff
        bcs rp_done

        jsr skip_ws_inline
        jsr peek_byte
        bcc rp_have_ch
        bra rp_done

rp_have_ch:
        cmp #$000A
        beq rp_next_line
        cmp #$000D
        beq rp_next_line
        cmp #$003B              ; ';' comment
        beq rp_skip_to_eol

        ; Check for "label:"
        jsr try_label_def
        bcs rp_err
        beq rp_after_label        ; Z=1 means a label was defined

        ; Parse mnemonic or directive
        jsr parse_token
        beq rp_next_line

        jsr match_nop
        beq rp_emit_nop
        jsr match_rts
        beq rp_emit_rts
        jsr match_clc
        beq rp_emit_clc
        jsr match_sec
        beq rp_emit_sec
        jsr match_dot_byte
        beq rp_emit_byte
        bra rp_err

rp_emit_nop:
        lda #$00EA
        jsr emit_u8
        bcs rp_err
        bra rp_skip_to_eol

rp_emit_rts:
        lda #$0060
        jsr emit_u8
        bcs rp_err
        bra rp_skip_to_eol

rp_emit_clc:
        lda #$0018
        jsr emit_u8
        bcs rp_err
        bra rp_skip_to_eol

rp_emit_sec:
        lda #$0038
        jsr emit_u8
        bcs rp_err
        bra rp_skip_to_eol

rp_emit_byte:
        jsr skip_ws_inline
        jsr parse_num
        bcs rp_err
        jsr emit_u8
        bcs rp_err
        bra rp_skip_to_eol

rp_after_label:
        jsr skip_ws_inline
        jsr peek_byte
        bcs rp_done
        cmp #$000A
        beq rp_next_line
        cmp #$000D
        beq rp_next_line
        cmp #$003B
        beq rp_skip_to_eol
        bra rp_err

rp_skip_to_eol:
        jsr peek_byte
        bcs rp_done
        cmp #$000A
        beq rp_next_line
        inc src_pos & $ffff
        bra rp_skip_to_eol

rp_next_line:
        inc src_pos & $ffff
        bra rp_line

rp_err:
        sec
        rts

rp_done:
        clc
        rts

; -------------------------------------------------------------------
; try_label_def: if current token ends with ':', records symbol in
; pass 1 at current code_len and advances src_pos past ':'.
; Returns C=1 on error; else C=0 with Z=1 if label handled, Z=0 if not.
; -------------------------------------------------------------------
try_label_def:
        lda src_pos & $ffff
        sta scan_pos & $ffff
        stz tok_len & $ffff

tl_scan:
        lda scan_pos & $ffff
        cmp src_len & $ffff
        bcs tl_not_label

        sep #$20
        ldx scan_pos & $ffff
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF

        cmp #$003A              ; ':'
        beq tl_found_colon
        cmp #$0020              ; ' '
        beq tl_not_label
        cmp #$0009              ; '\t'
        beq tl_not_label
        cmp #$000A
        beq tl_not_label
        cmp #$000D
        beq tl_not_label
        cmp #$003B
        beq tl_not_label

        lda tok_len & $ffff
        cmp #(SYM_LEN - 1)
        bcs tl_err

        ldx tok_len & $ffff
        sep #$20
        lda src_buf & $ffff,x    ; re-read current byte
        rep #$30
        ; Wait: use scan_pos for source byte
        phx
        ldx scan_pos & $ffff
        sep #$20
        lda src_buf & $ffff,x
        plx
        sta tok_buf & $ffff,x
        rep #$30
        inc tok_len & $ffff
        inc scan_pos & $ffff
        bra tl_scan

tl_found_colon:
        lda tok_len & $ffff
        beq tl_err

        lda pass_num & $ffff
        cmp #1
        bne tl_advance_past_colon

        jsr add_symbol
        bcs tl_err

tl_advance_past_colon:
        inc scan_pos & $ffff
        lda scan_pos & $ffff
        sta src_pos & $ffff
        clc
        lda #0                  ; Z=1
        rts

tl_not_label:
        clc
        lda #1                  ; Z=0
        rts

tl_err:
        sec
        rts

; -------------------------------------------------------------------
; add_symbol: appends tok_buf[0..tok_len-1] with value code_len.
; Returns C=0 on success, C=1 if symbol table full.
; -------------------------------------------------------------------
add_symbol:
        lda sym_cnt & $ffff
        cmp #MAX_SYM
        bcs as_full

        ; offset = sym_cnt * SYM_LEN
        asl a
        asl a
        asl a
        asl a
        sta tmp_off & $ffff

        ldx #0
as_copy:
        cpx tok_len & $ffff
        bcs as_pad
        sep #$20
        lda tok_buf & $ffff,x
        phx
        txa
        clc
        adc tmp_off & $ffff
        tax
        lda tok_buf & $ffff
        rep #$30
        ; Copy byte cleanly in 8-bit mode
        sep #$20
        phx
        ldx scan_pos & $ffff     ; note: tok_buf holds label chars
        plx
        rep #$30
        bra as_next

as_pad:
        sep #$20
        lda #0
        phx
        txa
        clc
        adc tmp_off & $ffff
        tax
        lda #0
        sta sym_names & $ffff,x
        plx
        rep #$30

as_next:
        inx
        cpx #SYM_LEN
        bcc as_copy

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

; -------------------------------------------------------------------
; parse_token: copies non-whitespace/non-comment/non-newline chars
; into tok_buf (uppercased), NUL-terminated. Returns Z=1 if empty.
; -------------------------------------------------------------------
parse_token:
        stz tok_len & $ffff
pt_loop:
        jsr peek_byte
        bcs pt_end
        cmp #$0021
        bcc pt_end
        cmp #$003B
        beq pt_end

        ; lowercase 'a'..'z' -> 'A'..'Z'
        cmp #$0061
        bcc pt_store
        cmp #$007B
        bcs pt_store
        sec
        sbc #$0020

pt_store:
        ldx tok_len & $ffff
        cpx #(SYM_LEN - 1)
        bcs pt_adv
        sep #$20
        sta tok_buf & $ffff,x
        rep #$30
        inc tok_len & $ffff

pt_adv:
        inc src_pos & $ffff
        bra pt_loop

pt_end:
        ldx tok_len & $ffff
        sep #$20
        lda #0
        sta tok_buf & $ffff,x
        rep #$30
        lda tok_len & $ffff       ; Z=1 if 0
        rts

; -------------------------------------------------------------------
; parse_num: parses decimal or $hex integer at src_pos into A.
; Returns C=0 on success, C=1 if no digits found.
; -------------------------------------------------------------------
parse_num:
        stz num_acc & $ffff
        stz num_digits & $ffff

        jsr peek_byte
        bcs pn_fail
        cmp #$0024              ; '$' hex prefix
        bne pn_dec_loop

        inc src_pos & $ffff
pn_hex_loop:
        jsr peek_byte
        bcs pn_check_cnt
        cmp #$0030
        bcc pn_check_cnt
        cmp #$003A
        bcc pn_hex_0_9
        cmp #$0041
        bcc pn_check_cnt
        cmp #$0047
        bcc pn_hex_A_F
        cmp #$0061
        bcc pn_check_cnt
        cmp #$0067
        bcs pn_check_cnt
        sec
        sbc #$0057              ; 'a'..'f' -> 10..15
        bra pn_hex_add

pn_hex_A_F:
        sec
        sbc #$0037              ; 'A'..'F' -> 10..15
        bra pn_hex_add

pn_hex_0_9:
        sec
        sbc #$0030              ; '0'..'9' -> 0..9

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
        bra pn_hex_loop

pn_dec_loop:
        jsr peek_byte
        bcs pn_check_cnt
        cmp #$0030
        bcc pn_check_cnt
        cmp #$003A
        bcs pn_check_cnt
        sec
        sbc #$0030
        phx
        pha
        lda num_acc & $ffff
        asl a                   ; *2
        sta tmp_off & $ffff
        asl a                   ; *4
        asl a                   ; *8
        clc
        adc tmp_off & $ffff      ; *10
        sta num_acc & $ffff
        pla
        clc
        adc num_acc & $ffff
        sta num_acc & $ffff
        plx
        inc num_digits & $ffff
        inc src_pos & $ffff
        bra pn_dec_loop

pn_check_cnt:
        lda num_digits & $ffff
        beq pn_fail
        lda num_acc & $ffff
        clc
        rts

pn_fail:
        sec
        rts

; -------------------------------------------------------------------
; Mnemonic & directive matchers (return Z=1 on match, Z=0 otherwise)
; -------------------------------------------------------------------
match_nop:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        lda tok_buf & $ffff
        cmp #$544E              ; "NT" little-endian ('N'|$20..'T'<<8): check bytes directly
        bra mn_cmp_3
mn_cmp_3:
        sep #$20
        lda tok_buf & $ffff
        cmp #'N'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'O'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'P'
        bne mn_no8
        rep #$30
        lda #0
        rts
mn_no8:
        rep #$30
mn_no:
        lda #1
        rts

match_rts:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'R'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'T'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'S'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_clc:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'C'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'L'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'C'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_sec:
        lda tok_len & $ffff
        cmp #3
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'S'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'E'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'C'
        bne mn_no8
        rep #$30
        lda #0
        rts

match_dot_byte:
        lda tok_len & $ffff
        cmp #5
        bne mn_no
        sep #$20
        lda tok_buf & $ffff
        cmp #'.'
        bne mn_no8
        lda tok_buf+1 & $ffff
        cmp #'B'
        bne mn_no8
        lda tok_buf+2 & $ffff
        cmp #'Y'
        bne mn_no8
        lda tok_buf+3 & $ffff
        cmp #'T'
        bne mn_no8
        lda tok_buf+4 & $ffff
        cmp #'E'
        bne mn_no8
        rep #$30
        lda #0
        rts

; -------------------------------------------------------------------
; emit_u8: in pass 2, stores low byte of A into out_code[code_len];
; advances code_len in both passes.
; -------------------------------------------------------------------
emit_u8:
        ldx code_len & $ffff
        cpx #MAX_CODE
        bcs eu_full

        lda pass_num & $ffff
        cmp #2
        bne eu_inc

        sep #$20
        lda num_acc & $ffff
        ldx code_len & $ffff
        ; If caller passed byte in A, use A instead
        rep #$30
        phx
        pha
        sep #$20
        pla
        ldx code_len & $ffff
        sta out_code & $ffff,x
        rep #$30
        plx

eu_inc:
        inc code_len & $ffff
        clc
        rts

eu_full:
        sec
        rts

; -------------------------------------------------------------------
; emit_o65: writes 26-byte header + TLV OS header (heap=$0400,
; entry=$0000) + code_len text bytes to fd 1 (stdout).
; -------------------------------------------------------------------
emit_o65:
        ; Build 32-byte base header (first 26 bytes used before TLV)
        ldx #0
eo_zero_hdr:
        stz o65_hdr & $ffff,x
        inx
        inx
        cpx #32
        bcc eo_zero_hdr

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
        lda #$1A                ; CPU65816 + SIMPLE + BSSZERO
        sta o65_hdr+7 & $ffff
        rep #$30

        ; tlen at offset $0A (16-bit little-endian)
        lda code_len & $ffff
        sta o65_hdr+$0A & $ffff

        ; TLV Type 1 (OS Header): len=4, type=1, heap=$0400, entry=$0000, end=0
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

        ; Write 26-byte header
        lda #1
        ldx #(o65_hdr & $ffff)
        ldy #26
        cop #IO_WRITE
        bcs eo_err

        ; Write 7-byte TLV block
        lda #1
        ldx #(o65_tlv & $ffff)
        ldy #7
        cop #IO_WRITE
        bcs eo_err

        ; Write text segment if non-empty
        lda code_len & $ffff
        beq eo_ok
        tay
        lda #1
        ldx #(out_code & $ffff)
        cop #IO_WRITE
        bcs eo_err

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
        bcs sw_done
        cmp #$0020
        beq sw_adv
        cmp #$0009
        beq sw_adv
sw_done:
        rts
sw_adv:
        inc src_pos & $ffff
        bra sw_loop

peek_byte:
        lda src_pos & $ffff
        cmp src_len & $ffff
        bcs pb_eof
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
        lda #2
        cop #IO_WRITE
        rts

msg_io:
        .byte "o65asm: i/o error", 13, 10
msg_io_len = * - msg_io

msg_asm:
        .byte "o65asm: syntax or table error", 13, 10
msg_asm_len = * - msg_asm

        .segment "DATA"
dpbase:     .word 0
src_len:    .word 0
src_pos:    .word 0
scan_pos:   .word 0
code_len:   .word 0
sym_cnt:    .word 0
pass_num:   .word 0
tok_len:    .word 0
num_acc:    .word 0
num_digits: .word 0
tmp_off:    .word 0

tok_buf:    .res SYM_LEN
sym_names:  .res MAX_SYM * SYM_LEN
sym_vals:   .res MAX_SYM * 2
src_buf:    .res MAX_SRC
out_code:   .res MAX_CODE
o65_hdr:    .res 32
o65_tlv:    .res 8
