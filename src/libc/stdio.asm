; libc/stdio.asm - Phase 3 step 5: minimal console stdio (65816).
;   puts:   X = NUL-terminated string (DBR-off) -> written to fd 1 + CRLF
;   puthex: A = u16 -> 4 hex digits on fd 1

        .segment "CODE"
        .include "syscalls.inc"

puts:
        stx $2a                 ; string DBR-off into DP temp
        ldy #0
p_l:
        lda ($2a),y             ; (dp),Y: 16-bit load (pointer is a DBR-off)
        and #$00FF              ; low byte = string char (NUL ends it)
        beq p_d
        iny
        bra p_l
p_d:
        sty $2c                 ; len
        lda #1                  ; fd 1
        ldx $2a
        ldy $2c
        cop #IO_WRITE
        lda #1
        ldx #(crlf & $ffff)
        ldy #2
        cop #IO_WRITE
        rts

puthex:
        sta $2c
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a                   ; bits 12-15
        jsr ph_n
        lda $2c
        xba
        and #$0f                ; bits 8-11
        jsr ph_n
        lda $2c
        lsr a
        lsr a
        lsr a
        lsr a                   ; bits 4-7
        jsr ph_n
        lda $2c
        and #$0f                ; bits 0-3
        jsr ph_n
        rts

ph_n:
        and #$0f
        cmp #10
        bcc ph_d
        clc
        adc #55                 ; 'A'..'F'
        bra ph_w
ph_d:
        clc
        adc #48                 ; '0'..'9'
ph_w:
        sta chbyte              ; 1-byte buffer in DATA (DBR-off for IO_WRITE)
        pha
        lda #1
        ldx #(chbyte & $ffff)
        ldy #1
        cop #IO_WRITE
        pla
        rts

        .segment "DATA"
crlf:
        .byte 13, 10
chbyte:
        .byte 0
