; t07farheap.asm - C-callable far-heap descriptor producer (D221).
; Test-scoped helper (promotion to src/libc is a follow-up). C side:
;   __far void *far_heap(int banks);          A=off(0), X=bank on success,
;                                             A/X=$FFFF on ENOMEM
;   int far_read(int off, int *buf, int len);  A=0 ok, A=errno on error
;   int far_write(int off, int *buf, int len); A=0 ok, A=errno on error
; buf must be an image (DBR-relative) address: pass a global array, not a
; local (locals yield bit-15 tagged stack pointers, which MEM_FREAD and
; MEM_FWRITE do not decode). Arguments are read at SA7/SA5/SA3 (the last
; argument sits closest to S; far-call offsets via farcalls.inc).
        .setcpu "65816"
        .p816
        .smart on
        .segment "CODE"
        .global _far_heap, _far_read, _far_write
        .include "syscalls.inc"
        .include "farcalls.inc"
        FFAR

; __far void *far_heap(int banks): MEM_SBRK returns the base bank in A.
; The far cell [off u16][bank u16] matches the kernel descriptor
; P_FBASE<<16 | offset, so the C caller can dereference the result
; directly through the _fderef/_fstore helpers (no bounce needed).
_far_heap:
        lda SA3,s               ; banks (only argument)
        cop #MEM_SBRK           ; A = base bank, C=1 ENOMEM
        bcs fh_err
        tax                     ; X = bank (cell high word)
        lda #0                  ; A = offset 0 (cell low word)
        FRET
fh_err:
        lda #$FFFF              ; invalid descriptor; P_FLEN stays 0, so
        tax                     ; far_read/far_write fail with ENOMEM
        FRET

; int far_read(int off, int *buf, int len): far heap -> image buffer.
_far_read:
        lda SA5,s               ; buf (image/DBR address)
        tax                     ; X = buf (LDX has no stack-relative mode)
        lda SA3,s               ; len (bytes)
        tay                     ; Y = len (LDY has no stack-relative mode)
        lda SA7,s               ; off (A loaded last)
        cop #MEM_FREAD          ; C=1 + A=errno; A/X/Y preserved on success
        bcs fr_err
        lda #0
        FRET
fr_err:
        FRET                    ; A = errno from the kernel

; int far_write(int off, int *buf, int len): image buffer -> far heap.
_far_write:
        lda SA5,s               ; buf (image/DBR address)
        tax                     ; X = buf
        lda SA3,s               ; len (bytes)
        tay                     ; Y = len
        lda SA7,s               ; off (A loaded last)
        cop #MEM_FWRITE
        bcs fw_err
        lda #0
        FRET
fw_err:
        FRET                    ; A = errno from the kernel
