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

## Phase 0 — Bring-up (done)

Boot path on the emulator: vectors → kernel init → `uart0_init` →
banner (§11, SGR-colored) → idle loop → `/>` from the hand-built shell stub
(`src/kernel/boot.asm`, hand-assembled to `boot.bin` until the Phase 3
assembler exists — ledger D1). Acceptance: `tests/t00boot.js`.

## Phase 1 — Kernel core (in progress)

`src/kernel/kmain.asm` — host-built with cc65 (`tools/host/build.sh` →
`build/kernel.bin`): COP dispatch with parity ENOSYS (§15), 100 Hz tick +
round-robin context switch (§10), PROC_GETPID/YIELD/EXIT/WAIT + MEM_INFO.
Acceptance so far: `tests/t01sched.js`. Remaining for the Phase 1 exit:
IPC, OFT/fd + pipes, CH376 block driver + cache, hd6fs v3 + mkfs, and the
§26c scripts t01race/t01cut/t01soak/t01maxmask (ledger D5).

Run it:

```sh
./rebuild.sh          # host build + verify tree + run all acceptance tests
node tests/t00boot.js # Phase 0 acceptance: byte-exact banner on console
node tests/t01sched.js
node emu/mensch.js --image build/kernel.bin
```
