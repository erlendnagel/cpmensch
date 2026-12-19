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

`tools/host/build.sh` compiles each `src/applets/*.c` applet with `cc816`,
`asm816`, and `ld816` inside the target emulator. The target linker uses
`crt0` and `/lib/syscall.a65`; no host C compiler is used. Successful applets
are packed into `/bin` and their sources into `/src`. Names listed in
`SKIP_C_WIP` are shipped as source only; remove a name when the applet is
ready. A failed compile, assembly, or link stops the build.

`ed` uses `tools/host/build-ed.js` to split its generated assembly into
conservatively sized modules for the assembler and linker limits. The script uses
the host to split the source; target `asm816` and `ld816` assemble and link the
modules.
