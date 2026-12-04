; crc32.x65 - Base utility: CRC-32 checksum (IEEE 802.3 standard)
; Emits 8-digit uppercase hex CRC32 followed by CRLF.
; Reads argv[1] if provided, else reads stdin (fd 0).
; Entry ABI: A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con.

        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT = 4
IO_OPEN   = 60
IO_READ   = 64
IO_WRITE  = 66
O_RDONLY  = $0001

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase & $ffff

        stz fd & $ffff
        stz rlen & $ffff
        stz ridx & $ffff

        ; Initialize 32-bit CRC accumulator to $FFFFFFFF
        lda #$ffff
        sta crc_lo & $ffff
        sta crc_hi & $ffff

        cpy #2                  ; argc >= 2 -> open argv[1]
        bcc crc_read_loop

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
        bcc crc_op_ok
        jmp crc_open_err
crc_op_ok:
        sta fd & $ffff

crc_read_loop:
        lda fd & $ffff
        ldx #(inbuf & $ffff)
        ldy #512
        cop #IO_READ
        bcc crc_rd_ok
        jmp crc_io_err
crc_rd_ok:
        cmp #0
        bne crc_rd_nz
        jmp crc_done
crc_rd_nz:
        sta rlen & $ffff
        lda #0                  ; 16-bit clear: emulator STZ stores one byte only
        sta ridx & $ffff

crc_byte_loop:
        lda ridx & $ffff
        cmp rlen & $ffff
        bcc crc_bl
        jmp crc_read_loop
crc_bl:

        ; Load current byte
        sep #$20
        ldx ridx & $ffff
        lda inbuf & $ffff,x
        sta ch & $ffff
        rep #$30
        inc ridx & $ffff

        ; --- Update 32-bit CRC with byte in ch ---
        ; crc_lo ^= (u16)ch
        lda crc_lo & $ffff
        eor ch & $ffff
        sta crc_lo & $ffff

        ldy #8                  ; 8 bits per byte
crc_bit_loop:
        ; Shift 32-bit CRC right by 1: LSR crc_hi, ROR crc_lo
        lsr crc_hi & $ffff
        ror crc_lo & $ffff
        bcc crc_bit_next        ; If low bit was 0, no XOR polynomial

        ; Low bit was 1: XOR reflected polynomial $EDB88320
        lda crc_lo & $ffff
        eor #$8320
        sta crc_lo & $ffff
        lda crc_hi & $ffff
        eor #$edb8
        sta crc_hi & $ffff

crc_bit_next:
        dey
        bne crc_bit_loop
        jmp crc_byte_loop

crc_done:
        ; Final XOR with $FFFFFFFF
        lda crc_lo & $ffff
        eor #$ffff
        sta crc_lo & $ffff
        lda crc_hi & $ffff
        eor #$ffff
        sta crc_hi & $ffff

        ; Format 32-bit hex value into outbuf: crc_hi (MSW) then crc_lo (LSW)
        lda crc_hi & $ffff
        ldx #0
        jsr hex_word_to_ascii
        lda crc_lo & $ffff
        ldx #4
        jsr hex_word_to_ascii

        ; Append CRLF (13, 10)
        sep #$20
        ldx #8
        lda #13
        sta outbuf & $ffff,x
        inx
        lda #10
        sta outbuf & $ffff,x
        rep #$30

        ; Write 10-byte output (8 hex digits + CRLF) to stdout (fd 1)
        lda #1
        ldx #(outbuf & $ffff)
        ldy #10
        cop #IO_WRITE
        bcc crc_wr_ok
        jmp crc_io_err
crc_wr_ok:

        lda #0
        cop #PROC_EXIT

crc_open_err:
        lda #(err_open & $ffff)
        ldx #err_open_len
        jsr write_stderr
        lda #1
        cop #PROC_EXIT

crc_io_err:
        lda #(err_io & $ffff)
        ldx #err_io_len
        jsr write_stderr
        lda #1
        cop #PROC_EXIT

; -------------------------------------------------------------------
; hex_word_to_ascii: Converts 16-bit word in A to 4 uppercase hex digits.
; Inputs: A = 16-bit word, X = output buffer offset (DBR-off).
; -------------------------------------------------------------------
hex_word_to_ascii:
        sta tmpw & $ffff
        txa
        sta tmpw+2 & $ffff      ; ptr (0 or 4)
        lda tmpw+1 & $ffff      ; high byte first
        jsr hex_byte_ascii
        lda tmpw & $ffff        ; then low byte
        jsr hex_byte_ascii
        rts

; hex_byte_ascii: low byte of A -> 2 uppercase hex digits at outbuf+ptr.
; 16-bit mode; ptr in tmpw+2 stays <= 7 so the 8-bit indexed store is safe.
hex_byte_ascii:
        pha
        lsr a
        lsr a
        lsr a
        lsr a
        and #$000f
        jsr nibble16
        ldx tmpw+2 & $ffff
        sep #$20
        sta outbuf & $ffff,x
        rep #$30
        inx
        stx tmpw+2 & $ffff
        pla
        and #$000f
        jsr nibble16
        ldx tmpw+2 & $ffff
        sep #$20
        sta outbuf & $ffff,x
        rep #$30
        inx
        stx tmpw+2 & $ffff
        rts

nibble16:
        cmp #10
        bcc nta_num
        adc #'A' - 10 - 1
        rts
nta_num:
        adc #'0'
        rts

; -------------------------------------------------------------------
; write_stderr: A = buf (DBR-off), X = byte length.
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
dpbase:  .word 0
fd:      .word 0
rlen:    .word 0
ridx:    .word 0
ch:      .word 0
crc_lo:  .word 0
crc_hi:  .word 0
inbuf:   .res 512
outbuf:  .res 16
tmpw:    .res 4

err_open:
        .byte "crc32: open failed",13,10
err_open_len = * - err_open

err_io:
        .byte "crc32: i/o error",13,10
err_io_len = * - err_io
