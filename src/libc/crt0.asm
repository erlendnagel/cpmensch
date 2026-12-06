; libc/crt0.asm - Phase 3 step 6a: C startup module (canvas 19).
; Entry = image offset 0, so the first linked module must be crt0.o65.
; Kernel entry ABI (19): A=0, X=argv, Y=argc, DP $10/$12 = argc/argv,
; DBR=0, P = 16-bit M/X, bss zeroed, fd 0/1/2 = con.
; malloc_init/stdio_init join here in step 6b, once the libc modules carry
; .global exports for cross-module linking (ledger D100).

        .setcpu "65816"
        .p816
        .smart  on

        .segment "CODE"
        .import _main

crt0:
        rep #$30                 ; idempotent per contract
        lda $0010               ; argc (DP cell, canonical per 19 D2)
        sta _argc
        lda $0012               ; argv table DP offset
        sta _argv
        jsr _main               ; A = main's return value
        cop #4                  ; PROC_EXIT, A = exit status

        .segment "DATA"
_argc:  .word 0
_argv:  .word 0
