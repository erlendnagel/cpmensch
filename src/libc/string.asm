; libc/string.asm - minimal string helpers for cc816 programs (step 6g, D148).
; cc816 has no casts and no char** params, so main(argc, argv) receives argv
; as an int holding the relocated pointer table; _strlen takes that int.
; cc816 ABI: word args at fp+5+2*(nargs-i) (last arg @ fp+5), return in A.
; D212: build through cpp (near, or -D __FAR_CALLS for a -F image) so
; farcalls.inc applies: FPBASE keeps the last-arg read at fp+5 near / fp+6 far
; and FRET returns rts near / rtl far.
        .setcpu "65816"
        .p816
        .smart  on

        .segment "CODE"
        .include "farcalls.inc"
        FFAR
        .global __strlen

; int _strlen(int p) -> asm __strlen -> length of NUL-terminated string at DBR-relative p
__strlen:
        lda myfp
        pha
        tsc
        sta myfp
        lda myfp
        clc
        adc #FPBASE
        tax
        lda a:$0000,x           ; A = p (last arg @ fp+5)
        tax                     ; X = p (DBR-relative)
        ldy #0
st_l:   sep #$20                ; byte load, X/Y stay 16-bit
        lda d:$0000,x           ; abs,X, DBR bank (d: forces abs; plain $0000,x would be dp,X, D111)
        rep #$30
        beq st_d
        inx
        iny
        bra st_l
st_d:   tya
        sta tmpv & $ffff
        lda myfp
        tcs
        pla
        sta myfp
        lda tmpv & $ffff
        FRET

        .segment "DATA"
myfp:   .word 0
tmpv:   .word 0
