; cc816 process calls.
        .setcpu "65816"
        .p816
        .smart on
        .segment "CODE"
        .global __sexit, __syield, __ssleep, __sgetpid, __swait

__sexit:
        lda 3,s
        cop #4

__syield:
        phb
        cop #6
        plb
        lda #0
        rts

__ssleep:
        lda 3,s
        phb
        cop #8
        plb
        lda #0
        rts

__sgetpid:
        cop #12
        bcs proc_error
        rts

; Return the reaped PID and optionally store its status in the image bank.
__swait:
        lda 5,s
        cop #2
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
