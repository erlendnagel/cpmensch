; cat.x65 - Phase 2 base utility: cat [file] (chunked copy to stdout,
; canvas 10l windowed pattern; stdin when no file arg)
; Entry (canvas 19): A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con.
        .setcpu "65816"
        .p816
        .smart  on

PROC_EXIT = 4
PROC_YIELD= 6
IO_OPEN   = 60
IO_READ   = 64
IO_WRITE  = 66
O_RDONLY  = $0001
EAGAIN    = 11

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase & $ffff
        sep #$20
        lda $01                 ; DP flags: bit 0/1 = stdin/stdout nonblocking
        ora #3
        sta $01
        rep #$30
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
        bcs ct_rerr
        cmp #0
        beq ct_done
        sta rlen & $ffff
        lda #0
        sta woff & $ffff
ct_w:   lda rlen & $ffff
        sec
        sbc woff & $ffff
        beq ct_l                ; chunk fully written
        tay                     ; Y = rlen - woff
        ldx #(buf & $ffff)
        txa
        clc
        adc woff & $ffff
        tax                     ; X = buf + woff
        lda #1                  ; A = fd 1 (load last, before the COP)
        cop #IO_WRITE
        bcc ct_wupd
        sep #$20
        lda $00                 ; errno
        cmp #EAGAIN
        rep #$30
        bne ct_err
        bra ct_w                ; busy-retry on EAGAIN
ct_wupd: clc
        adc woff & $ffff
        sta woff & $ffff
        bra ct_w
ct_rerr: sep #$20
        lda $00                 ; errno
        cmp #EAGAIN
        rep #$30
        bne ct_err
        bra ct_l                ; busy-retry on EAGAIN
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
woff:   .word 0
buf:    .res 512
