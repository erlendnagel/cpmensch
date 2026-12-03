# Phase 2 step plan — shell and base utilities (breakdown of canvas §13 Phase 2)

This document breaks Phase 2 (canvas §13, grammar §28, acceptance scripts §26c
`t02pipe` / `t02rc`) into small, independently completable steps. It exists
because a previous attempt tried to finish the whole shell from `sh.asm` in one
step and failed at the save step. The rules below prevent that failure mode.

## Save protocol (applies to every step — this is the anti-failure mechanism)

1. Session start: run `./rebuild.sh` first (canvas §26a/§27). Never touch code
   on a red tree.
2. One step = one commit. Never accumulate two steps in one commit; never leave
   the tree dirty between steps.
3. Commit and push immediately after the step's own check is green — before
   starting the next step. A green, pushed step is safe; an unpushed green step
   is the failure mode that was hit last time.
4. Each step ends with a ledger entry (symptom/root cause/regression, canvas
   §26a) naming the test that guards it, and a doc page if it ships a `/bin`
   entry (canvas §13 sizing note: the doc page is part of done).
5. Each step's diff stays small enough to review in one pass. If a step's diff
   grows past ~400 changed lines, split it before committing.
6. Every step must keep `./rebuild.sh` green (t00boot + t01sched byte-exact,
   mksd fsck clean) plus the step's own new acceptance script.

## Standing conventions for all steps

- Phase named at session start with governing canvas sections and the §26c
  script that defines done (§27 operating rules).
- Sources stay in 65816 assembly, host-built with cc65 ca65/ld65 via
  `tools/host/build.sh` until the Phase 3 native toolchain exists
  (tools/host/README.md). Applets live in `src/applets/`, the shell in
  `src/shell/sh.asm`, and build.sh already packs both into `/bin`.
- Tests are emulator-driven with committed golden output; a pass is a
  byte-exact console match, not eyeballing (§26c).
- The canvas is normative where habit disagrees (§27).

## Current state (verified by ledger D6, PR #5)

- Phase 1 kernel is complete and green: full §10d syscall surface (PROC 0–12,
  IPC 20/22, MEM 40–44, IO 60–78 including IO_DUP 72 with `$FF` lowest-free
  and explicit-target forms, IO_PIPE 74, IO_CHDIR 76, IO_GETWD 78), hd6fs v3,
  block cache, CH376 driver; boot spawns `/bin/sh.x65`.
- `src/shell/sh.asm` v1 works in the emulator: prompt = cwd + `"> "`, raw line
  editor (echo/backspace/CR), builtins `echo`/`cd`/`pwd`/`exit`, external
  commands via PROC_NEW + PROC_WAIT, `/etc/rc.cmd` executed once at boot.
- Missing for Phase 2: redirection, pipelines, word expansion/globbing,
  `.RC` scripts, remaining builtins, history, and all base utilities except
  the four shell builtins; acceptance scripts t02pipe/t02rc do not exist yet.

## Steps

### Step 1 — Lock in the v1 shell with a byte-exact acceptance test (smallest possible first save)

- Governing: §13 Phase 2, §26c, §27. Done when: `tests/t02shell.js` passes
  byte-exact and `./rebuild.sh` is green.
- Work: test scaffolding only — new `tests/t02shell.js` + `tests/input/t02shell.txt`
  + `tests/golden/t02shell.console.txt`, wired into `rebuild.sh`'s test loop.
  Input drives: boot → rc.cmd line → prompt → `echo` → `pwd` → `cd /` →
  `pwd` → external applet (`hello`) → `exit`. No `sh.asm` changes unless a
  latent bug surfaces; if one does, it is its own ledger entry.
- Why first: zero assembler risk, tiny diff, and it creates the golden-output
  safety net every later step extends. Commit + push the moment it is green.
- Ledger: D7.

### Step 2 — Redirection in the shell (`<`, `>`, `>>`)

- Governing: §28 redirections, §10d IO_OPEN 60 / IO_DUP 72. Shell-side done in
  Step 2 (ledger D8): tokenizer, apply/restore via IO_DUP, §13a error format.
  The end-to-end `tests/t02redir.js` golden (`echo hi > /tmp/f`, `>>`, `<`,
  error path) moved to Step 2b because shell fs I/O currently wedges the
  kernel (D8) — the test is written and run there.
- Work: extend `exec_line` in `sh.asm` to collect redirections during
  tokenization, open files before spawn, IO_DUP onto fd 0/1 with explicit
  target, restore after PROC_WAIT. Parse only — no pipelines yet.
- Save: commit + push green, ledger D8.

### Step 2b — Kernel fs/IRQ hardening (inserted 2026-12-03 after Step 2 findings, ledger D8)

- Step 2 found that shell redirection wedges the kernel at `halt` whenever the
  shell does fs I/O with IRQs live (boot-time polled I/O is fine). Before
  pipelines, fix the kernel/emulator gaps documented in ledger D8:
  fs_create_path (create fails), fs_write persistence (writes don't reach the
  SD image), the child entry-frame argc bug, and the post-external parent
  corruption. Each gets its own ledger entry and regression.
- Done when: `tests/t02redir.js` passes byte-exact — `echo hi > /tmp/f`,
  `cat /tmp/f`, `echo more >> /tmp/f`, `cat < /tmp/f`, plus the open-failure
  error path (`sh: cannot open /nodir/f (<errno>)` and statement abort).
- Save: commit + push green, ledger D9.

### Step 3 — Pipelines (`a | b | c`)

- Governing: §28 pipelines, §10d IO_PIPE 74 / IO_DUP 72. Done when
  `tests/t02pipe1.js` golden passes on small data (`echo` | external `cat`-style
  applet, 2 and 3 stages, `$?` = last stage's status).
- Work: split the line on `|`; per stage IO_PIPE, IO_DUP write→1/read→0
  chain, PROC_NEW, then PROC_WAIT on all stage pids. Keep Step 2's redirection
  orthogonal (redirections attach to the stage, per §28 grammar).
- Save: commit + push green, ledger D9.

### Step 4 — Phase 2 headline: `cat big.txt | wc` with big.txt ≫ RAM

- Governing: §13 Phase 2 exit criterion, §10l windowed access, §26c t02pipe.
  Done when `tests/t02pipe.js` passes byte-exact: generate big.txt = 10× RAM
  on the host (mksd), pipe `cat big.txt | wc`, byte counts match a
  precomputed golden sum.
- Work: `src/applets/cat.asm` with §10l windowed reads (never whole-file in
  RAM), `src/applets/wc.asm` counting lines/words/bytes from stdin. This step
  proves streaming end-to-end and is the reason pipelines exist.
- Save: commit + push green, ledger D10.

### Step 5 — Word expansion v1 (quoting, parameters, globbing)

- Governing: §28 word expansion. Done when `tests/t02exp.js` golden passes:
  `"..."`/`'...'`/`\X` quoting, `$name`/`${name}`/`$1`–`$9`/`$#`/`$?`,
  last-component `*`/`?` globbing sorted, no-match passes through literally.
- Work: expansion pass in `sh.asm` between tokenize and resolve; glob buffer
  capped at one 4 KB heap buffer (§28a, E2BIG beyond).
- Save: commit + push green, ledger D11.

### Step 6 — Command resolution and `.RC` scripts (+ t02rc)

- Governing: §28 command resolution, §26c t02rc. Done when
  `tests/t02rc.js` passes byte-exact: rc.cmd executes 5 commands at boot and
  the console log matches golden; `/bin/WORD.RC` runs through the same parser
  with `$0`–`$n` bound.
- Work: resolution order builtin → `/bin/WORD.RC` → `/bin/WORD.X65` (word
  containing `/` → direct path, same order); script runner reusing exec_line
  recursively; build.sh packs a 5-command rc.cmd.
- Save: commit + push green, ledger D12.

### Step 7 — Remaining builtins and interactive history

- Governing: §28 builtins + interactive section. Done when `tests/t02built.js`
  golden passes: `true`/`false`/`unset`/`return [n]`/`read var`/`let`/`test`
  (incl. use in `if`), and the 5-entry history ring with up/down ($11/$12)
  in interactive mode only.
- Work: one builtin at a time inside `sh.asm`; `if`/`for`/block/`&` parsing
  per §28 grammar as part of this step (each is small once the parser exists).
- Save: commit + push green, ledger D13.

### Step 8 — Base utilities, file batch: ls, cat (from Step 4), cp, rm, mv, mkdir, hd

- Governing: §13 Phase 2 base set, §10j device names, §10k tree, §13a error
  format `PROG: message (errno)`. Done when `tests/t02utils.js` golden passes
  over a scripted session exercising each utility, and each ships with a
  `/doc/<tool>.MD` page.
- Work: one applet per file in `src/applets/` (2–3 per commit max, each
  committed as soon as its own checks pass), using IO_CTL 70 commands
  (READDIR/MKDIR/RMDIR/UNLINK/RENAME) where the shell needs them too.
- Save: commit + push per utility batch, ledger D14.

### Step 9 — Base utilities, system batch: ps, mem, fsck, date, type

- Governing: §13 Phase 2 base set, §10d MEM_INFO 44, /dev/rtc. Done when
  `tests/t02sys.js` golden passes: `ps` lists live tasks, `mem` prints the
  MEM_INFO summary, `fsck` reports clean on the image, `date` reads the rtc,
  `type` resolves builtin/script/image per §28.
- Work: same applet-per-file pattern as Step 8.
- Save: commit + push per utility batch, ledger D15.

### Step 10 — Phase 2 close-out

- Governing: §13 Phase 2 exit + §26c. Done when `./rebuild.sh` is green with
  the full suite (t00boot, t01sched, t02shell, t02redir, t02pipe1, t02pipe,
  t02exp, t02rc, t02built, t02utils, t02sys) byte-exact, every `/bin` entry
  has a `/doc` page, ledger entries D7–D15 are in, and the phase exit is
  reviewed against the canvas: `cat big.txt | wc` (big.txt ≫ RAM) and rc.cmd
  at boot both demonstrated on the emulator, ready for hardware.
- Save: final commit + push, then the Phase 2 exit PR against main.

## Dependency order (why this sequence)

Step 1's golden net makes every later step safe to save. Redirection (2)
before pipelines (3) because pipelines are built from dup/pipe primitives and
Step 2 proves the dup path. The big-file pipe (4) comes before expansion (5)
so the headline exit criterion lands early and motivates the streaming
discipline in every later utility. Scripts (6) and builtins (7) ride on the
parser that 2–5 extend. Utilities (8–9) depend only on the kernel syscall
surface, so they can proceed in parallel with shell polish if a shell step
stalls — but shell steps 2–7 come first because they are the phase's core.
