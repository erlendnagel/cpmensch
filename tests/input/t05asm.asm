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
        JSL $1234
        JMP ($1000)
        JMP ($1000,X)
        BRL FAR2
        PER FAR2
        PEA $1234
        PEI ($10)
        LDA $10,S
        STA ($20,S),Y
        ORA ($30,S),Y
        LDA ($40)
        STA ($50)
        AND ($20)
        LDA [$60]
        STA [$70]
        LDA [$80],Y
        STA [$90],Y
        RTL
        TXY
        TYX
        WAI
        STP
FAR2:   NOP
