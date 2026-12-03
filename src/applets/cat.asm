; cat.x65 - Phase 2 base utility: cat [file] (chunked copy to stdout,
; canvas 10l windowed pattern; stdin when no file arg)
; Entry (canvas 19): A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con.
        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT = 4
IO_OPEN   = 60
IO_READ   = 64
IO_WRITE  = 66
O_RDONLY  = $0001

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase & $ffff
        lda #0                  ; default fd = stdin
        sta fd & $ffff
        cpy #2                  ; argc > 1 -> open argv[1]
        bcc ct_l
        txa
        clc
        adc #2                  ; argv[1] cell at X+2
        tax
        lda $00,x               ; dp,X: argv[1] DP offset
        clc
        adc dpbase & $ffff      ; bank-0 absolute path
        tax
        lda #O_RDONLY
        cop #IO_OPEN
        bcs ct_err
        sta fd & $ffff
ct_l:   lda fd & $ffff
        ldx #(buf & $ffff)
        ldy #512
        cop #IO_READ
        bcs ct_err
        cmp #0
        beq ct_done
        sta rlen & $ffff
        lda #1
        ldx #(buf & $ffff)
        ldy rlen & $ffff
        cop #IO_WRITE
        bra ct_l
ct_done:
        lda #0
        bra ct_ex
ct_err:
        lda #1
ct_ex:  cop #PROC_EXIT

        .segment "DATA"
dpbase: .word 0
fd:     .word 0
rlen:   .word 0
buf:    .res 512
