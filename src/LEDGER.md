# Patch ledger — CP/Mensch (canvas §26a)

Every fix is a numbered ledger entry with symptom, root cause, and the
regression that guards it. The ledger starts at D1 and lives beside the
sources. Unverified port constants never enter the tree (§10h rule);
they are single-sourced in `src/include/*.inc` and marked UNV until
checked against the datasheets in `docs/` (§26b).

## D1 — Phase 0 scaffold established (2026-12-01)

- Symptom: no source tree; Phase 0 (bring-up) had no emulator and no
  boot path.
- Root cause: project started from the docs only.
- Fix: created the tree (`emu/`, `src/`, `tests/`, `rebuild.sh`);
  `emu/mensch.js` implements the W65C265S native mode, the §2 memory
  map (1 MB SRAM on CS5B, internal RAM/IO shadowing, paged flash
  window), UART0 and CH376S device models, and the §18 IRQ chain as a
  poll-order replica. `src/kernel/boot.bin` is hand-assembled from
  `src/kernel/boot.asm` — the real assembler arrives in Phase 3; until
  then boot.bin is hand-built and guarded byte-exact by t00boot.js.
- On record: console line endings are CRLF; the flash page latch
  (FA15/FA16 = P43/P45) is not yet modeled — the emulator selects page 0
  via API (host-set); all U0_*/CH_* constants are UNV placeholders
  parsed from `src/include/*.inc` by the emulator itself (§26b rule
  enforced by the tool, not by habit).
- Regression: `tests/t00boot.js` against `tests/golden/t00boot.console.txt`.

## D2 — Boot print loop hung / printed garbage (2026-12-01)

- Symptom: banner loop never finished on the emulator (BIT abs wait
  loop spun forever), then printed 0x80/0x00 bytes instead of banner
  text.
- Root cause: two 65816 width traps in the Phase 0 stub, both classic:
  (1) with M=0, `BIT abs` reads a 16-bit word ($DF07-$DF08), so the
  TX_EMPTY bit 7 of $DF07 never reached N — wait loops must use
  `LDA U0_STS / AND #STS_TX_EMPTY` (the canvas §10i pattern); (2) the
  STS poll clobbers A, so the char to print must be loaded *after* the
  poll (or kept in X), and byte-wise console I/O runs with `SEP #$20`
  (A 8-bit, X 16-bit) so `LDA banner,X` reads one byte and `STA U0_TXD`
  writes one byte.
- Fix: restructured all four print loops in `src/kernel/boot.asm`
  accordingly; emulator BIT memory operands fixed to read with the A
  width (real 65816 semantics).
- Regression: `tests/t00boot.js` (byte-exact banner + `/>` prompt +
  CR → fresh prompt).
