; libc/string.asm - minimal string helpers for cc816 programs (step 6g, D148).
; cc816 has no casts and no char** params, so main(argc, argv) receives argv
; as an int holding the relocated pointer table; _strlen takes that int.
; cc816 ABI: word args at fp+5+2*(nargs-i) (last arg @ fp+5), return in A.
        .setcpu "65816"
        .p816
        .smart  on

        .segment "CODE"
        .global __strlen

; int _strlen(int p) -> asm __strlen -> length of NUL-terminated string at DBR-relative p
__strlen:
        lda myfp
        pha
        tsc
        sta myfp
        lda myfp
        clc
        adc #$0005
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
        rts

        .segment "DATA"
myfp:   .word 0
tmpv:   .word 0
