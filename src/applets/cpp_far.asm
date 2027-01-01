; cpp_far.asm - far-heap helpers for the C cpp port (D224).
; C side (src/applets/cpp.c):
;   int far_init(void);                         0 ok, errno on ENOMEM
;   int far_read(int off, char *buf, int len);  0 ok, errno on error
;   int far_write(int off, char *buf, int len); 0 ok, errno on error
; buf must be an image (DBR-relative) address: pass a global array, not a
; local (locals yield bit-15 tagged stack pointers, which MEM_FREAD and
; MEM_FWRITE do not decode). Arguments are read at SA7/SA5/SA3 (the last
; argument sits closest to S; far-call offsets via farcalls.inc).
; Modeled on tests/input/t07farheap.asm (D221). Far-heap layout used by
; cpp.c: macro bodies at index*256 (0..24575), include-frame saves at
; INC_FAR_BASE(24576) + level*1024 -- both inside the one MEM_SBRK bank.
        .setcpu "65816"
        .p816
        .smart on
        .segment "CODE"
        .global _far_init, _far_read, _far_write
        .include "syscalls.inc"
        .include "farcalls.inc"
        FFAR

; int far_init(void): grab one 64 KiB far-heap bank (P_FLEN=1).
_far_init:
        lda #1                  ; banks
        cop #MEM_SBRK           ; A = base bank, C=1 + A=errno on ENOMEM
        bcs fi_err
        lda #0
        FRET
fi_err:
        FRET                    ; A = errno from the kernel

; int far_read(int off, char *buf, int len): far heap -> image buffer.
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

; int far_write(int off, char *buf, int len): image buffer -> far heap.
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
