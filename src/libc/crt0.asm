; libc/crt0.asm - Phase 3 step 6a: C startup module (canvas 19).
; Entry = image offset 0, so the first linked module must be crt0.o65.
; Kernel entry ABI (19): A=0, X=argv, Y=argc, DP $10/$12 = argc/argv,
; DBR=image bank, P = 16-bit M/X, bss zeroed, fd 0/1/2 = con.
; malloc_init/stdio_init join here in step 6b, once the libc modules carry
; .global exports for cross-module linking (ledger D100).
; Step 6g (D148): argv strings live in the bank-0 DP page, but C pointers are
; DBR-relative, so crt0 relocates them into _argbuf (image bank) and builds
; _argvt (word pointers), then calls main(argc, argv) with the cc816 word-arg
; ABI (argc pushed first -> fp+7, argv -> fp+5).
; D210 (Phase 4.3): build with -D __FAR_CALLS (cpp) for a far-call image:
; main is then called with JSL and reads its params at _fp+6 base (argc ->
; fp+8, argv -> fp+6); the .farcalls directive tags the object so ld816
; accepts it only alongside other far-call modules.

        .setcpu "65816"
        .p816
        .smart  on

        .segment "CODE"
        .import _main
        .include "syscalls.inc"

crt0:
        rep #$30                 ; idempotent per contract
        lda $0010               ; argc (DP cell, canonical per 19 D2)
        sta _argc
        lda $0012               ; argv table DP offset
        sta _argv
        jsr build_argv          ; relocate DP-page strings into _argbuf/_argvt
        lda _argc & $ffff
        pha                     ; arg1: argc
        lda #(_argvt & $ffff)
        pha                     ; arg2: argv (relocated table)
%ifdef __FAR_CALLS
        .farcalls               ; D210: tag object as far-call convention
        jsl _main               ; A = main's return value (params at _fp+6)
%else
        jsr _main               ; A = main's return value
%endif
        tax
        tsc
        clc
        adc #4                  ; drop the two word args
        tcs
        txa
        cop #PROC_EXIT          ; A = exit status

; build_argv: copy each argv string from the bank-0 DP page into _argbuf
; (image bank) and store its DBR-relative pointer into _argvt[i].
build_argv:
        rep #$30
        tdc
        sta dpbase & $ffff
        stz argvi & $ffff
        stz bufp & $ffff
        lda _argc & $ffff
        beq ba_done
ba_l:   lda argvi & $ffff
        cmp _argc & $ffff
        bcs ba_done
        lda argvi & $ffff
        asl a
        clc
        adc _argv & $ffff       ; DP offset of table entry i
        clc
        adc dpbase & $ffff
        tax                     ; X = bank-0 abs of table entry
        lda a:$0000,x           ; A = string DP offset
        clc
        adc dpbase & $ffff
        tax                     ; X = bank-0 abs of string
        lda bufp & $ffff
        sta strt & $ffff       ; remember string start
        lda bufp & $ffff
        clc
        adc #(_argbuf & $ffff)
        tay                     ; Y = dst (DBR-relative)
ba_cp:  sep #$20
        rep #$10                ; keep X/Y 16-bit for the byte copy (D147)
        lda a:$0000,x           ; byte, bank 0
        sta $0000,y             ; byte, DBR (image bank)
        cmp #0
        rep #$30
        beq ba_cd
        inx
        iny
        inc bufp & $ffff
        bra ba_cp
ba_cd:  inc bufp & $ffff        ; past the NUL
        lda argvi & $ffff
        asl a
        tax                     ; X = 2*i
        lda strt & $ffff
        clc
        adc #(_argbuf & $ffff)
        sta _argvt & $ffff,x    ; _argvt[i] = DBR-relative pointer (abs,X via & $ffff, D111)
        inc argvi & $ffff
        bra ba_l
ba_done:
        rts

        .segment "DATA"
_argc:  .word 0
_argv:  .word 0
dpbase: .word 0
argvi:  .word 0
bufp:   .word 0
strt:   .word 0
_argvt: .res 64               ; up to 32 relocated argv pointers
_argbuf: .res 256             ; relocated argv strings
