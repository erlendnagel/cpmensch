; CP/Mensch Phase 0 boot image (canvas docs/MENSCH-OS-Board-PCB-Draft.md
; §13 Phase 0: vectors -> kernel init -> uart0_init -> banner (§11) ->
; idle loop + hand-built shell stub). Canonical source; boot.bin is the
; hand-assembled artifact until the Phase 3 assembler exists (ledger D1).
; Loaded into 39SF010A flash page 0, mapped at $00E000-$00FFFF (§2).
; All chip constants single-sourced from src/include/*.inc (§26b).

        * = $E000

reset:
        SEI                     ; pre-scheduler: polling only (§10i n4)
        CLC
        XCE                     ; -> native mode
        REP #$30                ; 16-bit A/X/Y
        LDA #$01FF
        TCS                     ; S = top of bank-0 low RAM
; ---- uart0_init (canvas §10i; boot phase keeps IER = 0, polls TX) ----
        LDA #CSR_9600_8N1       ; w65c265s.inc (UNV)
        STA U0_CSR
        LDA #$0000
        STA U0_IER
        SEP #$20                ; A = 8-bit for byte-wise console I/O;
                                ; X stays 16-bit for banner indexing
; ---- banner (canvas §11), polled TX ----
; (poll STS first, then load the char: the poll clobbers A)
        LDX #$0000
pr_banner:
wtx1:   LDA U0_STS              ; wait STS_TX_EMPTY (LDA+AND, not BIT abs:
        AND #STS_TX_EMPTY       ; 16-bit A makes BIT abs read $DF07-$DF08)
        BEQ wtx1
        LDA banner,X
        BEQ sh_prompt
        STA U0_TXD
        INX
        BRA pr_banner
; ---- hand-built shell stub: print "/>", echo input, CR -> LF + "/>" --
sh_prompt:
        LDX #$0000
pr_prompt:
wtx2:   LDA U0_STS
        AND #STS_TX_EMPTY
        BEQ wtx2
        LDA prompt,X
        BEQ sh_wait
        STA U0_TXD
        INX
        BRA pr_prompt
sh_wait:
        LDA U0_STS
        AND #STS_RX_READY
        BEQ sh_wait
        LDA U0_RXD              ; read clears RX ready
        CMP #$0D
        BNE sh_echo
        LDX #$0000
wtx4:   LDA U0_STS
        AND #STS_TX_EMPTY
        BEQ wtx4
        LDA crlf,X
        BEQ sh_wait
        STA U0_TXD
        INX
        BRA wtx4
sh_echo:
        TAX                     ; keep the byte in X across the STS poll
wtx3:   LDA U0_STS
        AND #STS_TX_EMPTY
        BEQ wtx3
        STX U0_TXD              ; echo
        BRA sh_wait
halt:   BRA halt

; ---- banner: canvas §11 logo (5 rows, 76 cols) + sign-on block -------
;      console line ending is CRLF (ledger D1). NUL-terminated.
        * = $E100
; §11 color variant (one-string change): logo bands SGR 33 / 1;33 / 33;43,
; then SGR 0 before the sign-on block. Sign-on stays plain.
banner:
        .text "\e[33m  _____   ____        /   __  __   _____    _   _     ____    _____   _   _\r\n"
        .text "\e[33m / ____| |  _ \\      /   |  \\/  | |  ___|  | \\ | |   / ___|  / ____| | | | |\r\n"
        .text "\e[1;33m | |     | |_) |    /    | |\\/| | | |_     |  \\| |   \\___ \\  | |     | |_| |\r\n"
        .text "\e[33;43m | |___  |  __/    /     | |  | | | |___   | |\\  |    ___) | | |___  |  _  |\r\n"
        .text "\e[33;43m \\_____| |_|     /       |_|  |_| |_____|  |_| \\_|   |____/  \\_____| |_| |_|\r\n\e[0m"
        .text "    CP/MENSCH REV A -- MICROCOMPUTER DISK OPERATING SYSTEM\r\n"
        .text "    65816 @ 3.6864 MHZ   1 MB RAM   32 TASKS   100 HZ TICK\r\n"
        .text "    SD: MOUNTED (hd6fs v3)\r\n"
        .byte $00

        * = $E400
prompt: .text "/>", $00         ; the prompt is the cwd at root (§11)
crlf:   .text "\n/>", $00       ; printed after a CR echo

; ---- native vectors (canvas §15/§18/§26b) in flash page 0 ------------
        * = $FFE0
        .word $0000             ; $FFE0 reserved
        .word $0000             ; $FFE2 reserved
        .word halt              ; $FFE4 COP
        .word halt              ; $FFE6 BRK
        .word halt              ; $FFE8 ABORT
        .word halt              ; $FFEA NMI
        .word $0000             ; $FFEC reserved
        .word halt              ; $FFEE IRQ
        .word $0000, $0000, $0000, $0000, $0000, $0000  ; $FFF0-$FFFB
        .word reset             ; $FFFC RESET
        .word $0000             ; $FFFE
