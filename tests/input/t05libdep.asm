        .setcpu "65816"
        .p816
        .a16
        .i16
        .segment "CODE"
        .global ext_func, ext_data
ext_func:
        lda #42
        jsr helper
        rts
helper:
        rts
        .segment "DATA"
ext_data:
        .word $1234
