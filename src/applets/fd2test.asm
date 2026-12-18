; fd2test.x65 - D80 regression test: write to fd 1 (control) and fd 2 (stderr).
; After the D80 fix, child fd 2 is inherited from the parent (shell dup'd
; fd 1 -> fd 2 at startup), so both writes must reach the console.
        .setcpu "65816"
        .p816
        .smart  on

        .segment "CODE"
start:
        rep #$30
        ; write to fd 1 (stdout) - control, always worked
        lda #1
        ldx #(msg1 & $ffff)
        ldy #(msg1_end - msg1)
        cop #$42                ; IO_WRITE
        ; write to fd 2 (stderr) - the D80 bug: child fd 2 was never
        ; copied by load_image's li_fdc loop (loop counter corruption)
        lda #2
        ldx #(msg2 & $ffff)
        ldy #(msg2_end - msg2)
        cop #$42                ; IO_WRITE
        lda #0
        cop #$04                ; PROC_EXIT
msg1:   .byte "FD1-OK",13,10
msg1_end:
msg2:   .byte "FD2-OK",13,10
msg2_end:
