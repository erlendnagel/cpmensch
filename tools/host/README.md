# Host tools — CP/Mensch

The native toolchain (assembler/linker/C compiler, canvas §13 Phase 3)
is self-hosting from Phase 3 on; until then the project builds on the
host ("the toolchain never crosses back to the host except for
emergencies" — §13, which presupposes a host toolchain during bring-up).

## Cross-assembler / linker / compiler: cc65

- Source: [cc65/cc65 on GitHub](https://github.com/cc65/cc65)
  (`ca65` assembler, `ld65` linker, `cc65` C compiler, `cl65` driver).
- Use in this project: host-side assembly/linking of kernel and test
  images while the native o65 toolchain (§10b/§10c) does not exist yet.
  cc65 targets the 6502 family, not 65816 native mode, and ld65 does not
  emit o65 — so cc65 output is for host-side testing and for bringing up
  code paths in the emulator, never for shipped .x65 images. The
  canonical Phase 0 boot image remains the hand-assembled
  `src/kernel/boot.bin` (ledger D1), guarded by `tests/t00boot.js`.
- Clone/build (host, once per machine):
  `git clone https://github.com/cc65/cc65.git && make -C cc65 -j`
  (produces `cc65/src/ca65/ca65`, `ld65`, `cc65`, `cl65`).

## C applets

`tools/host/build.sh` preprocesses each `src/applets/*.c` applet with `cpp`
and compiles it with `cc816`, `asm816`, and `ld816` inside the target emulator.
D218: cc816's default call ABI is far (JSL/RTL), so applets build with the
default convention and link the far `crt0` (`cpp -D__FAR_CALLS`) plus
`/lib/syscallfar.a65`; `-n` pins the legacy near-call convention. No host C
compiler is used. Successful applets
are packed into `/bin` and their sources into `/src`. Names listed in
`SKIP_C_WIP` are shipped as source only; remove a name when the applet is
ready. A failed compile, assembly, or link stops the build.

## Minimal make bootstrap

`make` and `grep` are built specially by `tools/host/build-make.js`, called
once from `tools/host/build.sh`. The driver first uses `build-c-applet.js
--far` to bootstrap make through the JS/cc816 harness. It then runs that
native make against `src/MAKEFILE` in clean, incremental, touched, and
post-touch stages. The driver checks artifact bytes and inode mtimes, proving
both that a clean incremental pass is silent and that touching the shared
`/include/errno.h` prerequisite rebuilds both outputs before becoming clean
again. Run it directly with:

```sh
node tools/host/build-make.js
```

This is a focused self-host acceptance driver, not a replacement for the full
`rebuild.sh` suite. `tests/t07make.js` and `tests/t07touch.js` provide smaller
regression runs, including owner-aware 512-byte task-stack sampling through
`tools/host/stack-audit.js`.
