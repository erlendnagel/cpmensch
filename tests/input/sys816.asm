; sys816.asm - C-callable syscall shims for cc816 programs (assemble with asm816,
; link with ld816 together with the C module and crt0).
; cc816 ABI: word args at fp+5+2*(i-1) (arg1 at fp+5), caller cleans up,
; 16-bit return in A, 32-bit in A=lo/X=hi. Callee prologue/epilogue as cc816.
        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT  = 4
IO_OPEN    = 60
IO_CLOSE   = 62
IO_READ    = 64
IO_WRITE   = 66
IO_CTL     = 70
IO_GETWD   = 78

O_RDONLY   = $0001
CTL_REWIND = 2
CTL_READDIR = 3

        .segment "CODE"
        .global __sopen
        .global __sclose
        .global __sread
        .global __swrite
        .global __sctl
        .global __sgetwd
        .global __sreaddir
        .global _fp

; int _sopen(char *path)            arg: path @ fp+5 ; ret fd or -1
__sopen:
        lda myfp
        pha
        tsc
        sta myfp
        lda myfp
        clc
        adc #$0005
        tax
        lda a:$0000,x
        tax
        lda #$0001              ; O_RDONLY (literal: asm816 #sym bug w/ .global)
        cop #IO_OPEN
        bcc sopen_ok
        lda #$FFFF
sopen_ok:
        sta tmpv & $ffff        ; save return value
        lda myfp
        tcs
        pla
        sta myfp
        lda tmpv & $ffff        ; restore return value into A
        rts

; int _sclose(int fd)                arg: fd @ fp+5
__sclose:
        lda myfp
        pha
        tsc
        sta myfp
        lda myfp
        clc
        adc #$0005
        tax
        lda a:$0000,x
        cop #IO_CLOSE
        bcc sclose_ok
        lda #$FFFF
sclose_ok:
        sta tmpv & $ffff        ; save return value
        lda myfp
        tcs
        pla
        sta myfp
        lda tmpv & $ffff        ; restore return value into A
        rts

; int _sread(int fd, char *buf, int len)   args @ fp+5, fp+7, fp+9
__sread:
        lda myfp
        pha
        tsc
        sta myfp
        lda myfp
        clc
        adc #$0005
        tax
        lda a:$0000,x
        tay                     ; Y = len (last arg @ fp+5)
        lda myfp
        clc
        adc #$0009
        tax
        lda a:$0000,x
        sta tmpv & $ffff        ; save fd (first arg @ fp+9)
        lda myfp
        clc
        adc #$0007
        tax
        lda a:$0000,x
        tax                     ; X = buf (@ fp+7)
        lda tmpv & $ffff        ; A = fd
        cop #IO_READ
        bcc sread_ok
        lda #$FFFF
sread_ok:
        sta tmpv & $ffff        ; save return value
        lda myfp
        tcs
        pla
        sta myfp
        lda tmpv & $ffff        ; restore return value into A
        rts

; int _swrite(int fd, char *buf, int len)
__swrite:
        lda myfp
        pha
        tsc
        sta myfp
        lda myfp
        clc
        adc #$0005
        tax
        lda a:$0000,x
        tay                     ; Y = len (last arg @ fp+5)
        lda myfp
        clc
        adc #$0009
        tax
        lda a:$0000,x
        sta tmpv & $ffff        ; save fd (first arg @ fp+9)
        lda myfp
        clc
        adc #$0007
        tax
        lda a:$0000,x
        tax                     ; X = buf (@ fp+7)
        lda tmpv & $ffff        ; A = fd
        cop #IO_WRITE
        bcc swrite_ok
        lda #$FFFF
swrite_ok:
        sta tmpv & $ffff        ; save return value
        lda myfp
        tcs
        pla
        sta myfp
        lda tmpv & $ffff        ; restore return value into A
        rts

; int _sctl(int fd, int cmd)        args @ fp+5, fp+7 ; ret A (ino for readdir)
__sctl:
        lda myfp
        pha
        tsc
        sta myfp
        lda myfp
        clc
        adc #$0005
        tax
        lda a:$0000,x
        tay                     ; Y = cmd (last arg @ fp+5)
        lda myfp
        clc
        adc #$0007
        tax
        lda a:$0000,x           ; A = fd (@ fp+7)
        cop #IO_CTL
        bcc sctl_ok
        lda #$FFFF
sctl_ok:
        sta tmpv & $ffff        ; save return value
        lda myfp
        tcs
        pla
        sta myfp
        lda tmpv & $ffff        ; restore return value into A
        rts

; int _sgetwd(char *buf)             arg @ fp+5 ; ret 0 ok / -1
__sgetwd:
        lda myfp
        pha
        tsc
        sta myfp
        tdc
        sta dpbase & $ffff
        lda myfp
        clc
        adc #$0005
        tax
        lda a:$0000,x
        clc
        adc dpbase & $ffff      ; bank-0 absolute
        tax
        cop #IO_GETWD
        bcc sgetwd_ok
        lda #$FFFF
sgetwd_ok:
        sta tmpv & $ffff        ; save return value
        lda myfp
        tcs
        pla
        sta myfp
        lda tmpv & $ffff        ; restore return value into A
        rts

; int _sreaddir(int fd, char *de)    args @ fp+5, fp+7
; ret: ino (>0), 0 = end, -1 = err. Copies the 32 B dirent (DP $08) to de.
__sreaddir:
        lda myfp
        pha
        tsc
        sta myfp
        tdc
        sta dpbase & $ffff
        lda myfp
        clc
        adc #$0007
        tax
        lda a:$0000,x           ; A = fd (@ fp+7)
        ldy #$0003              ; CTL_READDIR (literal: asm816 #sym bug w/ .global)
        cop #IO_CTL
        bcs srd_err
        pha                     ; save ino
        ; copy 32 B from DP $08 (bank-0 abs = dpbase+8) to de (DBR-off)
        lda myfp
        clc
        adc #$0005
        tax
        lda a:$0000,x
        tay                     ; Y = de (last arg @ fp+5)
        lda dpbase & $ffff
        clc
        adc #$0008
        tax                     ; X = bank-0 src = dpbase+8 (load last: tay clobbers nothing, but tax does)
        lda #32
        sta tmpv & $ffff
srd_cp: lda tmpv & $ffff
        beq srd_cd
        sec
        sbc #1
        sta tmpv & $ffff
        lda a:$0000,x           ; long,X, bank 0
        sta $0000,y             ; abs,Y, DBR = image bank
        inx
        iny
        bra srd_cp
srd_cd:  pla                     ; ino
        sta tmpv & $ffff        ; save return value
        lda myfp
        tcs
        pla
        sta myfp
        lda tmpv & $ffff        ; restore return value into A
        rts
srd_err:
        lda #$FFFF
        sta tmpv & $ffff        ; save return value
        lda myfp
        tcs
        pla
        sta myfp
        lda tmpv & $ffff        ; restore return value into A
        rts

        .segment "DATA"
dpbase: .word 0
myfp:   .word 0
_fp:    .word 0
tmpv:   .word 0
