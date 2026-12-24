; cc816 process calls.
        .setcpu "65816"
        .p816
        .smart on
        .segment "CODE"
        .global __sexit, __syield, __ssleep, __sgetpid, __swait
        .include "syscalls.inc"

__sexit:
        lda 3,s
        cop #PROC_EXIT

__syield:
        phb
        cop #PROC_YIELD
        plb
        lda #0
        rts

__ssleep:
        lda 3,s
        phb
        cop #PROC_SLEEP
        plb
        lda #0
        rts

__sgetpid:
        cop #PROC_GETPID
        bcs proc_error
        rts

; Return the reaped PID and optionally store its status in the image bank.
__swait:
        lda 5,s
        cop #PROC_WAIT
        bcs proc_error
        sta $02
        lda 3,s
        beq wait_done
        tax
        tya
        sta d:$0000,x
wait_done:
        lda $02
        rts
proc_error:
        lda #$ffff
        rts
