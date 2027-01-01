# CP/Mensch

A preemptive-multitasking, spec-driven homebrew operating system targeting the **W65C265S ("Mensch")** single-board computer in 65816 native mode.

- **CPU:** W65C265S (65816 native mode, 16-bit `REP #$30` ABI standard) @ 3.6864 MHz
- **Memory:** 1 MB linear SRAM (`$000000`–`$0FFFFF`, CS5B), no bank switching
- **Storage:** SD card via parallel memory-mapped **CH376S** (`$00DF10`–`$00DF11`)
- **Console:** On-chip UART0 (`/dev/con`), 9600 8N1, VT100-compatible
- **Kernel:** 32 tasks, 64 OFT entries, 100 Hz preemptive round-robin tick, `COP` syscall ABI
- **Filesystem:** `hd6fs` v3 (inode-based, 512 B blocks, u32 offsets, direct + single + double indirect up to ~8.4 MB/file)
- **Executable format:** `o65` v1.3 (`simple` layout + base relocation)

---

## Project Status

CP/Mensch has completed **Phase 0** (bring-up), **Phase 1** (kernel core & storage), and **Phase 2** (shell & base utilities), and is **well into Phase 3** (native self-hosting development environment).

| Phase | Milestone | Status |
| --- | --- | --- |
| **0** | Emulator, boot stub, W65C265S memory map, color VT100 banner | **Complete** (`t00boot`) |
| **1** | 100 Hz scheduler, COP syscalls, IPC, OFT/fd/pipes, CH376S block cache, `hd6fs` v3 | **Complete** (`t01sched`, `t01race`, `t01cut`, `t01soak`, `t01maxmask`) |
| **2** | Shell (`sh`), redirection/pipelines, scripting, base utilities, `/doc/*.MD` | **Complete** (`t02shell`, `t02pipe`, `t02rc`, `t02utils`, `t02cp`, `t02sys`, `t02for`, `t02exp`, `t02built`, `t02fd2`) |
| **3** | Native toolchain (`asm816`, `cpp`, `ld816`, `ar`, `strip`, `cc816`, `pas816`, `make`, `syscall.a65`, `ed`) | **In Progress** (see details below) |
| **4** | Pascal productivity suite, `cui.lib` apps, Scheme/BASIC interpreters, games | Planned |
| **5** | Distribution packaging, `man` renderer, clean self-hosting SD card | Planned |

---

## Phase 3 Highlights (Current State)

The native toolchain compiles, assembles, archives, and links programs **on the emulated target**:

- **`asm816`** — Native two-pass 65816 assembler. Supports `CODE`/`DATA` segments, `.global`/`.import`, flat `.x65` and relocatable `.o65` object output, table-driven mnemonic dispatch (including `JSL`, `JML`, `BRL`, `PER`, `PEA`, `PEI`, `MVN`/`MVP`, `dp,S`, `(dp,S),Y`), `a:`/`d:` addressing prefixes, equate tracking, duplicate-symbol checks, and rel8/rel16 range checks. Verified byte-exact against host `ca65`/`ld65` (`t05asm`, `t05err`, `t05rng`).
- **`cpp`** — Native C/asm/gen preprocessor supporting `#include`, `#define`, `#undef`, `#ifdef`/`#else`/`#endif`, macro expansion, and partial-write-safe buffer flushing (`t05cpp`).
- **`ld816`** — Native streaming `o65` linker with indexed `.a65` archive resolution, cross-module `$80`/`$82`/`$83` WORD relocations with addends, type-`$00` gap splitting for deltas > 255, and `$BFFF` image-size guard for tagged C stack pointers (`t05ld`, `t05bigarchive`).
- **`ar` & `strip`** — Streamed v2 `.a65` archiver with u32 member sizes and export indexes (`ar c`/`t`/`x`), plus `strip` to drop trailing symbol/reloc aux bytes (`t05ar`, `t05bigarchive`).
- **`cc816`** — Native single-pass recursive-descent C compiler written in 65816 assembly. Supports:
  - Types: `int`, `short`, `signed`, `unsigned`, `char`, `long`, `unsigned long`, pointers (`*`, `**`), 1D arrays, `struct` (incl. by-value parameters & `->`), and file-scope `typedef` (up to 8).
  - Control flow: `if`/`else`, `while`, `do`/`while`, `for`, `switch`/`case`/`default`, `break`/`continue`, `goto`/labels.
  - Runtime: `crt0` with `argc`/`argv` relocation, tagged bank-0 stack pointers (`$C000`–`$FFFF`) decoded on generic derefs and in `_sread`/`_swrite`, on-demand 16-bit/32-bit/pointer helper emission (`t05cc`, `t06arg`, `t06stackptr`).
- **`/lib/syscall.a65`** — C-callable system call archive built on-target with `asm816` and `ar`, covering file, pathname, directory, and process calls (`t06syscall`).
- **`ed`** — Native C text editor built via `cc816` -> `asm816` -> `ld816` (`t06ed`).
- **`ls` and `wc`** — Native C utilities; `ls -l` displays 32-bit sizes and mtimes, and `wc` supports `-l`, `-w`, `-c`, and `-L` (`t06lswc`).
- **`pas816`** — Native Pascal compiler (ships as `/bin/pas816.x65`; still under development for full language/runtime completion).
- **`make`** — Minimal timestamp-based build driver with explicit rules, TAB recipes, `$(NAME)` variables, blank lines, and full-line comments. `-n` prints stale recipes without executing them and `-f` selects a makefile. Recipes run through `sh -c`; the JS/cc816 harness bootstraps make once, then native make rebuilds both itself and grep from `src/MAKEFILE` (`t07make`, `tools/host/build-make.js`).
- **`touch`** — Updates an hd6fs inode's mtime through `CTL_SETMTIME` without changing file contents; missing files are created empty (`t07touch`).

### Known Remaining Phase 3 Items
- **Bootstrap exit (`t03boot`):** `/bin/asm816` assembling itself on-target to produce a byte-identical binary.
- **Debugger / Profiler / Lints / Inspector:** `xdb`, `xprof`, `clint`/`plint`, and `od65`.
- **Known limits on record:**
  - `hd6fs` v3 supports direct + single + double indirect (16,515 blocks / ~8.4 MB max); triple indirect at inode offset `+28` is unused.
  - `asm816` limits: 2,048 symbols, 8,192 text relocations, 256 data relocations, and a 64 KB output bank.
  - `cpp` long-line chunking past `LINE_CAP` (512 B).
  - `cc816` diagnostics write to `fd 1` (stdout).

---

## Repository Layout

```text
├── docs/              Hardware PCB rev A spec, normative design canvas, Phase 3 step plan
├── doc/               On-target manual pages (*.MD), packed into /doc on the SD image
├── emu/
│   └── mensch.js      Single-file W65C265S / CH376S / UART0 emulator + CLI
├── src/
│   ├── include/       Single-sourced hardware & kernel constants (*.inc)
│   ├── kernel/        boot.asm (Phase 0 stub) & kmain.asm (kernel, scheduler, hd6fs v3)
│   ├── shell/         sh.asm (prompt, editor, redir, pipes, vars, globbing, if/for, .rc)
│   ├── libc/          crt0.asm, io.asm, mem.asm, stdio.asm, string.asm
│   ├── applets/       Native utilities & toolchain (ls, cat, cp, mv, rm, mkdir, rmdir,
│   │                  ps, mem, fsck, date, type, wc, hd, crc32, strings, asm816, cpp,
│   │                  ld816, ar, strip, cc816, pas816, make, touch, fd2test, ...)
│   └── LEDGER.md      Numbered patch ledger (D1–D202): symptom, root cause, regression
├── tools/host/        Host bootstrap build (ca65/ld65 via build.sh), mksd, mko65, mkldobj
├── tests/             Emulator-driven acceptance tests & committed byte-exact goldens
└── rebuild.sh         Rebuilds the full system, SD image (16 MiB), and runs test suite
```

---

## On-Target Directory Hierarchy

```text
/
├── boot/   kernel image, banner, boot config
├── bin/    .x65 executables (shell PATH=/bin)
├── lib/    .o65 objects and .a65 archives (e.g. /lib/syscall.a65)
├── etc/    rc.cmd boot script and system config
├── dev/    synthesized by kernel (con, con1, sd0, rtc, nul, zero, joy0, joy1)
├── src/    on-target source files
├── doc/    Markdown manual pages (one per /bin entry)
├── tmp/    scratch directory
├── home/   single-user working files
└── mnt/    mount points
```

---

## Things to fix

- finish making \__swait, \__sstat, \__spipe bank aware
- sh command length from 64 to 256 bytes. And clear to end of line when browsing command history.
- fix the issue where ed does not respond to any input
- nm is showing many lines with just a 0
- head can get stuck when consuming piped input
- ls does not list current working directory
- cc816 to C, using below two options first:
- cpp (first) - add __FILE__ and __LINE__ to cpp, and convert cpp to C
- then cc816 Near-heap + growable token buffer: Chunk/doubling allocator with a hard cap and clean OOM exit (2), plus a test for long identifiers/strings past old limits.
- cc816 Arena + checkpoint/restore: Bump storage with mark/rewind for function scopes, inner blocks, and parse-error recovery, plus a nested-shadowing test
- 8bit char in cc816
- sizeof / enum / ternary in cc816
- add a tool to change write protect status of a file / directory.
- update ls -l to show date/time instead of just the numeric timestamp
- get lint816.c to compile and use the rules for cpp, c816 and pas816
- Add a tiny in_asm_block toggle in lint816's line loop (tracking asm { and }) so C-only rules can be suppressed cleanly while MAX_LINE_LEN and asm-specific rules stay active when adding asm("   wai") or asm { ... } into cc816
- pas816.c : I/O + Lexer (pas816.c v0.1): Buffered StreamReader (reusing the lint816.c pattern), case-insensitive keyword table, comments ({...}, (*...*), //), and line tracking.

---

## Quick Start

### Build and Run All Acceptance Tests

Requires Node.js and `cc65` (`ca65`/`ld65`) on the host for bootstrapping:

```sh
./rebuild.sh
```

`./rebuild.sh` builds `build/kernel.bin`, packs the 16 MiB `build/sd.img` (with `hd6fs` v3, all `/bin/*.x65` applets, `/lib/syscall.a65`, and `/doc/*.MD`), checks the `$DF00`–`$DF1F` I/O shadow guard, runs `fsck`, and executes the byte-exact golden test suite.

### Boot Interactively in the Emulator

```sh
node emu/mensch.js --image build/kernel.bin --sd build/sd.img --forever
```

Press `Ctrl-C` to exit raw terminal mode.

### Compiling a C Program On-Target

```sh
cc816 < prog.c > prog.s
asm816 < prog.s > prog.o65
cpp -x asm -D__FAR_CALLS -I /include -o crt0.s /src/libc_crt0.asm
asm816 < crt0.s > crt0.o65
ld816 crt0.o65 prog.o65 /lib/syscallfar.a65 > prog.x65
```

---

## Development Discipline

1. **Always start on a green tree:** run `./rebuild.sh` before making changes.
2. **One step = one commit:** keep diffs reviewable and push once the step's acceptance test is green.
3. **Traceability:** every bug fix gets a numbered entry in `src/LEDGER.md` (symptom, root cause, regression script).
4. **Byte-exact testing:** acceptance tests compare emulator console output and/or artifacts against committed goldens.
5. **Single-sourced constants:** chip registers and ports live in `src/include/*.inc`; unverified hardware constants remain flagged `UNV` until datasheet-verified.
6. **Doc per binary:** every `/bin` entry ships with a matching `/doc/<tool>.MD` page.

---

## Key Documentation

- `docs/MENSCH-OS-Board-PCB.md` — Rev A hardware spec and normative OS design canvas (§1–§28)
- `docs/MENSCH-OS-Phase3-Step-Plan.md` — Phase 3 breakdown, save protocol, and bootstrap exit criteria
- `src/LEDGER.md` — Complete fix & milestone history (`D1`–`D202`)
- `doc/cc816.MD` — Native C compiler reference manual
- `doc/asm816.MD`, `doc/cpp.MD`, `doc/ld816.MD`, `doc/sh.MD` — Tool and shell manuals
