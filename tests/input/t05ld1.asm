        .setcpu "65816"
        .p816
        .a16
        .i16
        .include "syscalls.inc"
        .segment "CODE"
        .global main
        .import ext_func, ext_data
main:   jsr ext_func
        lda ext_data
        sta my_data
        lda my_data
        cop #PROC_EXIT
        .segment "DATA"
my_data: .word 0
