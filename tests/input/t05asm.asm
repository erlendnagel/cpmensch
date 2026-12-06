START:
        NOP
        LDA #$1234
        STA $1000
        LDX #$0100
        STX $1002
        INC $1000
        JSR SUB
        BRA START
SUB:
        BNE SUB
        RTS
        .BYTE $01,$02,$03
        .WORD $BEEF
