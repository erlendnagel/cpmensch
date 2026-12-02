; W65C265S single-source include (canvas §26b: never retyped, one file
; per chip). UNV = unverified placeholder, must be checked against
; docs/w65c265s.pdf before Phase 1 commit. A build containing any UNV
; constant is bring-up code, not a release.
;
; Native-mode vector addresses (canvas §15/§18, §26b)
VEC_COP   = $FFE4   ; UNV
VEC_BRK   = $FFE6   ; UNV (native-mode BRK, separate from COP)
VEC_ABORT = $FFE8   ; UNV
VEC_NMI   = $FFEA   ; UNV
VEC_IRQ   = $FFEE   ; UNV
VEC_RESET = $FFFC   ; UNV

; On-chip UART0 register block, internal IO space (canvas §10i).
; The 265S UART register file interleaves through IO space (odd/even
; stride) — offsets below are placeholders until the datasheet numbers
; land.
U0_CSR  = $00DF01   ; UNV  CSRA: baud rate select + mode bits
U0_TXD  = $00DF03   ; UNV  transmit holding register
U0_RXD  = $00DF05   ; UNV  receive data register (read clears RX ready)
U0_STS  = $00DF07   ; UNV  status: TX empty / RX ready / error bits
U0_IER  = $00DF09   ; UNV  interrupt enable (RX, TX)

; STS bit masks (canvas §10i)
STS_TX_EMPTY = $80  ; UNV  bit 7: transmit holding register empty
STS_RX_READY = $01  ; UNV  bit 0: receive data ready

; IER bit masks
IER_RX_EN = $01     ; UNV
IER_TX_EN = $02     ; UNV

; CSR baud select codes @ 3.6864 MHz FCLK (canvas §10i/§26b)
CSR_9600_8N1 = $1F  ; UNV

; Emulator IRQ-source register (canvas 18 poll-order replica): the JS
; emulator writes the source bitmask here before entering VEC_IRQ so the
; kernel's poll chain can dispatch without ambiguity.
;   bit 0 = system tick, bit 1 = UART0 RX, bit 2 = CH376 INT# (P56)
IRQ_STAT = $00DF0B  ; emulator-only (26a poll-order replica)
