        .setcpu "65816"
        .p816
        .smart on

        .include "syscalls.inc"

O_RDWR  = $0004
O_CREAT = $0100

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase & $ffff
        cpy #2
        bne usage
        txa
        clc
        adc #2
        tax
        lda $00,x
        clc
        adc dpbase & $ffff
        tax
        lda #O_RDWR|O_CREAT
        cop #IO_OPEN
        bcs io_error
        sta fd & $ffff
        ldy #CTL_SETMTIME
        cop #IO_CTL
        bcs close_error
        lda fd & $ffff
        cop #IO_CLOSE
        bcs io_error
        lda #0
        cop #PROC_EXIT

close_error:
        lda fd & $ffff
        cop #IO_CLOSE

io_error:
        lda #2
        ldx #(msg_io & $ffff)
        ldy #msg_io_len
        cop #IO_WRITE
        lda #3
        cop #PROC_EXIT

usage:
        lda #2
        ldx #(msg_usage & $ffff)
        ldy #msg_usage_len
        cop #IO_WRITE
        lda #1
        cop #PROC_EXIT

        .segment "DATA"
dpbase:   .res 2
fd:       .res 2
msg_io:   .byte "touch: I/O error", 10
msg_io_len = *-msg_io
msg_usage: .byte "usage: touch file", 10
msg_usage_len = *-msg_usage
