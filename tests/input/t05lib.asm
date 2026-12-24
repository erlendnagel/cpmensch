        .setcpu "65816"
        .p816
; Phase 3 step 5 acceptance: hand-written asm program using libc
; (syscall wrappers + malloc/free + stdio). Preprocessed by cpp on-target.
; Entry (offset 0) must be main: the o65 TLV entry field is 0, so the
; #includes go after the code.
        .segment "CODE"
main:
        jsr malloc_init
        bcs fail
        lda #$0302              ; O_WRONLY|O_CREAT|O_TRUNC
        ldx #(path1 & $ffff)
        jsr open
        bcs fail
        sta $60                 ; fd
        lda $60
        ldx #(msg & $ffff)
        ldy #19
        jsr write
        bcs fail
        lda $60
        jsr close
        lda #100
        jsr malloc
        bcs fail
        jsr puthex              ; heap ptr (deterministic in the emulator)
        jsr free
        lda #1                  ; O_RDONLY
        ldx #(path1 & $ffff)
        jsr open
        bcs fail
        sta $60
        lda $60
        ldx #(buf & $ffff)
        ldy #64
        jsr read
        sta $62                 ; n
        lda #1
        ldx #(buf & $ffff)
        ldy $62
        jsr write
        lda $60
        jsr close
        ldx #(okmsg & $ffff)
        jsr puts
        lda #0
        cop #PROC_EXIT
fail:
        lda #1
        cop #PROC_EXIT

        .segment "DATA"
path1:
        .byte "/tmp/t05lib.txt",0
msg:
        .byte "CP/MENSCH libc ok",13,10
okmsg:
        .byte "LIB OK",13,10,0
buf:
        .res 64

#include "/src/libc_io.asm"
#include "/src/libc_mem.asm"
#include "/src/libc_stdio.asm"
        .include "syscalls.inc"
