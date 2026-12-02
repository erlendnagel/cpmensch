; hello.x65 - Phase 1 smoke applet: write a line to stdout (fd 1), exit 0.
; Entry state per canvas 19: P native 16-bit, DBR = image bank, D = task DP,
; A=0, X=argv, Y=argc, fd 0/1/2 pre-bound to con.
        .setcpu "65816"
        .p816
        .smart  on

        .segment "CODE"
start:                          ; entry offset 0 within the image bank
        rep #$30
        lda #1                  ; fd 1 = stdout
        ldx #(msg & $ffff)      ; DBR-off buffer (DBR = image bank)
        ldy #19
        cop #$42                ; IO_WRITE (sig 66)
        lda #0
        cop #$04                ; PROC_EXIT (sig 4), status 0
msg:    .byte "HELLO FROM APPLET",13,10
