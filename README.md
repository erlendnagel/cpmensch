# cpmensch

Multitasking Control Program for the Mensch 65265 SBC — a CP/M-style
distribution for the W65C265S board described in
[docs/MENSCH-OS-Board-PCB-Draft.md](docs/MENSCH-OS-Board-PCB-Draft.md)
(the normative project canvas: memory map, kernel, syscalls, roadmap,
housekeeping rules).

## Source tree

- `docs/` — project canvas + chip datasheets (normative)
- `src/` — 65816 OS sources; `src/LEDGER.md` is the patch ledger (§26a,
  starts at D1); `src/include/` single-sources every chip constant (§26b)
- `emu/mensch.js` — single-file JS emulator: 65816 native mode, §2 memory
  map, UART0 + CH376S models, §18 IRQ poll-order replica (§26a)
- `tools/host/` — host cross-toolchain (cc65) for bring-up builds
- `tests/` — §26c acceptance scripts + committed golden console output
- `rebuild.sh` — session-start script: verifies tree, runs all tests

## Phase 0 — Bring-up (current)

Boot path on the emulator: vectors → kernel init → `uart0_init` →
banner (§11) → idle loop → `/>` from the hand-built shell stub
(`src/kernel/boot.asm`, hand-assembled to `boot.bin` until the Phase 3
assembler exists — ledger D1).

Run it:

```sh
./rebuild.sh          # verify tree + run acceptance tests
node tests/t00boot.js # Phase 0 acceptance: byte-exact banner on console
node emu/mensch.js --image src/kernel/boot.bin --input tests/input/t00boot.txt
```
