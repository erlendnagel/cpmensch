; strip.asm — Phase 3 step 4: strip o65 symbol aux from an image.
;   strip <in> <out>
; Copies the 26-byte o65 header + TLV options + text + data segments and
; drops everything after (for .o65 objects: undef/reloc/export symbol aux;
; for .x65 executables: trailing reloc-terminator bytes). The stripped
; executable still runs (PROC_NEW loads hdr+TLV+text) and is smaller.
; Entry ABI: DP+$10 = argc, DP+$12 = argv table offset, strings at DP $70+.

        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT  = 4
IO_OPEN    = 60
IO_CLOSE   = 62
IO_READ    = 64
IO_WRITE   = 66

O_RDONLY   = $0001
O_WRONLY   = $0002
O_CREAT    = $0100
O_TRUNC    = $0200

IMG_CAP    = 8192

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase
        lda $0010
        sta argc
        cmp #3
        bcs srb_034
        jmp au_usage
srb_034:
        lda $0012
        sta argv_dp
        lda #1
        sta arg_idx
        jsr get_arg_dp
        sta inpath
        lda #2
        sta arg_idx
        jsr get_arg_dp
        sta outpath

        lda inpath
        jsr read_file
        bcc srb_048
        jmp au_io
srb_048:
        sta inlen

        ; validate o65 magic (byte compares)
        sep #$20
        rep #$10
        lda inbuf+0
        cmp #$01
        beq srb_054
        jmp au_fmt
srb_054:
        lda inbuf+2
        cmp #'o'
        beq srb_057
        jmp au_fmt
srb_057:
        lda inbuf+3
        cmp #'6'
        beq srb_060
        jmp au_fmt
srb_060:
        lda inbuf+4
        cmp #'5'
        beq srb_063
        jmp au_fmt
srb_063:
        rep #$30

        ; out = hdr(26) + TLV + text(tlen) + data(dlen)
        lda inbuf+$0A
        sta tlen
        lda inbuf+$0B
        sta tlen+1
        lda inbuf+$0E
        sta dlen
        lda inbuf+$0F
        sta dlen+1
        lda tlen
        clc
        adc dlen
        sta bodylen

        ldy #0
        sep #$20
        rep #$10
        ; copy 26-byte header
st_h:   cpy #26
        bcs st_tlv
        lda inbuf,y
        sta outbuf,y
        iny
        bra st_h
        ; copy TLV: entries [len][type][payload], len=0 terminates
st_tlv: lda inbuf,y
        sta outbuf,y
        beq st_body          ; terminator copied
        tax                 ; X = len
        iny
        inx                 ; copy type + payload = len+1 bytes
st_tl:  cpx #0
        beq st_tlv
        lda inbuf,y
        sta outbuf,y
        iny
        dex
        bra st_tl
        ; copy text+data (16-bit length: bodies exceed 255 bytes)
st_body:
        iny                     ; y sat on the TLV terminator: body starts past it
        rep #$30
        lda bodylen
        sta cp_len
st_b:   lda cp_len
        ora cp_len+1
        beq st_wr
        sep #$20
        lda inbuf,y
        sta outbuf,y
        rep #$30
        iny
        lda cp_len
        bne st_b1
        dec cp_len+1
st_b1:  dec cp_len
        bra st_b
st_wr:   rep #$30
        tya
        sta outlen
        lda outpath
        ldy #O_WRONLY|O_CREAT|O_TRUNC
        jsr open_dp_path
        bcs au_io
        sta outfd
        lda outfd
        ldx #(outbuf & $ffff)
        ldy outlen
        cop #IO_WRITE
        bcs st_ce
        lda outfd
        cop #IO_CLOSE
        lda #0
        cop #PROC_EXIT
st_ce:  lda outfd
        cop #IO_CLOSE
au_io:  lda #(msg_io & $ffff)
        ldx #msg_io_len
        jsr write_err
        lda #2
        cop #PROC_EXIT
au_fmt: lda #(msg_fmt & $ffff)
        ldx #msg_fmt_len
        jsr write_err
        lda #2
        cop #PROC_EXIT
au_usage:
        lda #(msg_usage & $ffff)
        ldx #msg_usage_len
        jsr write_err
        lda #2
        cop #PROC_EXIT

get_arg_dp:
        lda arg_idx
        asl a
        clc
        adc argv_dp
        tax
        lda $00,x
        rts

open_dp_path:                   ; A = path DP off, Y = flags -> A = fd, C=1
        sta op_path
        tya
        sta op_flags
        lda op_path
        clc
        adc dpbase
        tax
        lda op_flags
        cop #IO_OPEN
        rts

read_file:                      ; A = path DP off -> inbuf, A = len; C=1 err
        ldy #O_RDONLY
        jsr open_dp_path
        bcs rf_err
        sta rf_fd
        lda #0
        sta rf_len
rf_l:   lda rf_fd
        pha
        lda #IMG_CAP
        sec
        sbc rf_len
        tay
        lda #(inbuf & $ffff)
        clc
        adc rf_len
        tax
        pla
        cop #IO_READ
        bcs rf_ce
        cmp #0
        beq rf_d
        clc
        adc rf_len
        sta rf_len
        bra rf_l
rf_d:   lda rf_fd
        cop #IO_CLOSE
        lda rf_len
        clc
        rts
rf_ce:  lda rf_fd
        cop #IO_CLOSE
rf_err: sec
        rts

write_err:
        stx t1
        pha
        ldy t1
        plx
        lda #1
        cop #IO_WRITE
        rts

        .segment "DATA"
dpbase:      .res 2
argc:        .res 2
argv_dp:     .res 2
arg_idx:     .res 2
inpath:      .res 2
outpath:     .res 2
op_path:     .res 2
op_flags:    .res 2
rf_fd:       .res 2
rf_len:      .res 2
inlen:       .res 2
tlen:        .res 2
dlen:        .res 2
bodylen:     .res 2
cp_len:      .res 2
outlen:      .res 2
outfd:       .res 2
t1:          .res 2
inbuf:       .res IMG_CAP
outbuf:      .res IMG_CAP

msg_usage:  .byte "strip: usage: strip <in> <out>",13,10
msg_usage_len = *-msg_usage
msg_fmt:    .byte "strip: not an o65 image",13,10
msg_fmt_len = *-msg_fmt
msg_io:     .byte "strip: i/o error",13,10
msg_io_len = *-msg_io
