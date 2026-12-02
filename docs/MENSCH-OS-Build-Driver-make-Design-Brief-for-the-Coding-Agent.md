# MENSCH-OS Build Driver (make) — Design Brief

The build driver turns the four toolchain stages (preprocessor, compiler,
assembler, linker — each its own OS task per the cc/cpp/as briefs) into
one command. Its model is classic make: **a dependency graph over files,
driven by hd6fs timestamps** — but sized to this OS's reality: one
console, serial builds, and mtime resolution of one second (the ToD
clock, per the board draft's timer plan: fs mtimes are second-granularity).

## 1. What make is (and is not)

- **It is a graph walker**: targets, prerequisites, recipes; rebuild a
  target when a prerequisite is newer (or missing); stop on first
  failure unless `-k`.
- **It is NOT a shell**: recipes are not piped shell command lines in
  rev A. A recipe line names **one .x65 image plus argv** and make
  spawns it via PROC_NEW directly, captures the exit status via
  PROC_WAIT, and checks it. No metacharacters, no variable expansion
  into shell syntax, no sub-shell state. This is the same
  boring-is-robust choice as cc's codegen model: the OS gives make
  process creation and exit statuses natively — use them, don't wrap a
  shell around them (a shell driver is a later, optional feature, and
  it composes: shell recipes are exactly a `.x65` named `sh`).
- **It is macro-free and conditional-free**: no `%if` in makefiles.
  Conditionals belong to cpp (gen dialect); a makefile that needs
  conditional content is preprocessed first: `cpp -x gen Makefile.src
  -o Makefile` is an ordinary recipe step. Make's own parser stays a
  small, flat grammar.

## 2. Makefile grammar (the whole language)

```
# comment
NAME = value              # variable, = with no shell escaping

target: prereq prereq ...
<TAB>toolname arg arg    # one recipe line = one task spawn
<TAB>...

%.o65: %.s               # implicit (pattern) rule
<TAB>as -o $@ $<

.PHONY: all clean         # phony targets (see §4)

include file.mk           # plain splice, make's own (no cpp machinery)
```

| Element | Rule |
| --- | --- |
| Variables | `NAME = value`, used as `$(NAME)`; single-assignment discipline (redefinition = warning + last wins); values are argv tokens, never evaluated as expressions |
| Automatic variables | `$@` target, `$<` first prerequisite, `$*` pattern stem — the classic three, nothing more |
| Recipe lines | start with a real TAB (era convention, checked with a diagnostic that says "missing TAB" — the classic makefile error, caught explicitly); one task per line; empty recipe = target is mark-only |
| Pattern rules | `%` in one prerequisite and the target; the FIRST matching rule wins (no search order surprises; declared in the manual) |
| `include` | textual splice at parse time (depth 8); a makefile that wants cpp features preprocesses itself (§1) |
| No suffixes, no double-colon, no order-only, no functions | the omitted 80% of real make that nobody misses until they have a debugger and a profiler; each is a later, individually reviewed addition |

## 3. Built-in rules: the toolchain pipeline as defaults

The cc brief §7 pipeline becomes make's implicit rules, overridable by
any explicit rule:

```
%.i : %.c        ->  cpp -x c -o $@ $<
%.s : %.i        ->  cc -o $@ $<
%.s : %.s.c      ->  (cc on preprocessed C: covered by the chain above)
%.o65 : %.s      ->  as -o $@ $<
%.x65 : %.o65    ->  link -o $@ $< crt0.o65 runtime.o65 [libc]
```

- Suffixes drive stages: `.c → .i → .s → .o65 → .x65`; make walks the
  chain automatically, building every missing intermediate — that is
  the entire point of having the four tools as separate images.
- The final link pulls `crt0.o65` plus the runtime/libc objects from
  `/lib` (cc brief §13) — the built-in rule's fixed argv, overridable
  with one explicit rule.

### 3a. Calling other tools: install and clean

Recipes spawn **any OS task**, not just toolchain stages — the graph
walker doesn't care whether the recipe compiles or housekeeps. The two
canonical housekeeping targets, as conventions every makefile shares:

```
.PHONY: install
install: myapp.x65
<TAB>ftcp myapp.x65 /bin/myapp.x65        # copy tool (Util applet)

.PHONY: clean
clean:
<TAB>fdel myapp.o65 myapp.s myapp.i
<TAB>fdel *.x65 ...                      # or explicit list; rev A
                                          # has no glob — the makefile
                                          # lists what it built (below)
```

| Target | Contract |
| --- | --- |
| `install` | depends on the built `.x65`; its recipe copies via a Util image (`ftcp`-style, or the Commander in batch mode) to the destination directory (`/bin`, `/applets`). **The convention: destination paths are variables** (`BIN = /bin`) so one line relocates a whole project. Install recipes must not delete or overwrite anything they didn't build (the clipboard rule: tools don't touch what they don't own) — an existing target file at the destination is replaced by copy-over, and that is the declared semantic |
| `clean` | `.PHONY`, removes **only files the makefile itself lists** — no directory walks, no globs in rev A (argv comes from the target table, and the table knows exactly what was built; explicit lists are auditable and unglobbed). The recipe spawns a delete applet (`fdel`) per line. `clean` is never a built-in; every makefile owns its own list |
| `distclean` / `install -n` | conventions beyond rev A: covered by `-n` dry run (prints the fdel/ftcp argv without spawning) |

**Why this works without a shell**: `install` and `clean` are the proof
of the §1 design. Copying and deleting are already fd-layer operations
(IO_CTL has no unlink... they exist as Util applet behavior or as
kernel IO_CTL commands per §10d's table); the makefile just names the
image and the argv, and PROC_NEW/PROC_WAIT does the rest. A failed
delete (file in use, open by another task) returns a nonzero status and
make reports `clean: FAILED (exit n)` — the toolchain-format diagnostic
again, never a silent partial clean.

The same openness covers every other "make should call X": running
kermit to fetch sources (`kermit -r srcs.zip`), invoking the sheet's
golden `.DBX` test, anything that is an image plus argv — **a recipe is
just a build step, and on this OS a build step is a task spawn**.
- Cleaning: no built-in `clean`; the makefile defines it (rev A has no
  rm -r semantics anyway — `clean` recipes spawn the commander/Util
  applet with argv).

## 4. Timestamps: the one-second rule

hd6fs mtimes come from the ToD clock: **one-second resolution**. Two
builds inside the same second can race (an edit at 10:24:03.9 vs a
target stamped 10:24:03.0 is NOT newer by mtime). The honest scheme:

- Make compares `prereq_mtime > target_mtime` strictly; equal timestamps
  mean **rebuild** (conservative direction — an unnecessary rebuild is
  seconds, a missed rebuild is a mystery bug; the reject-don't-ignore
  rule applied to staleness).
- `make -B` forces everything (the escape hatch for the paranoid and
  for clock hiccups after kermit'd files arrive with odd mtimes).
- A target may set `.STAMP` convention: recipe `touch $@`-equivalent
  (a Util applet invocation) for aggregate targets whose real output
  is many files.
- Make **never rewrites source mtimes** and never edits files: it reads
  and spawns only (the office-shell clipboard rule: tools don't touch
  what they don't own).

## 5. Execution model on this OS

- **Serial builds, always**: one recipe in flight; make waits on
  PROC_WAIT. Rationale: the console is shared, and I/O bandwidth (SD
  block queue, 8-entry ring) is the real bottleneck — parallel recipes
  would contend on `WCHAN_SD` without gaining throughput. Document;
  revisit only if a second console/file-only builds ever exist.
- **Depth limit**: make may spawn make (`$(MAKE)` is just the make
  image's name in a recipe) with recursion depth 8 (a table, not a
  call — the no-recursion discipline).
- **Memory**: makefile parsed into a heap-resident target table
  `{name, mtime, prereq list, recipe argv array}`; a 200-line makefile
  ≈ 8-16 KB. Image ~10-14 KB. Runs as a normal OS task; all file I/O
  via the fd layer.
- **Statuses**: recipe exit != 0 → stop (or `-k` continues to
  independent targets), print `target: FAILED (exit n)` on fd 2;
  make's own exit = nonzero if anything failed (the shell/office
  contract from cc brief §8).
- **Dry run**: `-n` prints recipe argv lines without spawning (the
  toolchain's only "what would happen" inspector in rev A).

## 6. CLI

```
make [-f makefile] [-n] [-k] [-B] [-C dir] [VAR=value] [targets...]
```

| Flag | Meaning |
| --- | --- |
| `-f` | makefile name (default `MAKEFILE` — one canonical name, like the registry file; hd8.3-style naming) |
| `-n` | dry run |
| `-k` | keep going after failures |
| `-B` | always rebuild |
| `-C` | chdir first (IO_CHDIR, syscall 76) — sub-make convenience |
| `VAR=value` | command-line overrides appended to the variable table (last wins, same as redefinition) |
| default target | first non-pattern target in the file; `all` by convention |

## 7. Ledger rules

- **Equal timestamps rebuild**: the conservative comparison is a
  documented semantic, not an accident (§4) — its test is a golden
  case that edits a file and rebuilds within the same second.
- Recipe argv is built by **token substitution, never re-parsing**: a
  `$(NAME)` containing a space is two argv tokens, and a value can
  never inject a new TAB or `:` (there is no shell to inject into —
  the grammar's safety is structural, and must stay that way).
- The first-matching-pattern rule is declared, not best-matching: an
  audit must be able to say "this rule ran" from the makefile text
  alone (`-n` proves it in one run).
- Diagnostics in toolchain format on fd 2; a failed make names the
  target and the failing tool's exit status, never a bare "error".
- Make never deletes intermediates it built itself without `clean`
  recipes — deleting what you didn't create is the kernel's EXIT job,
  not a build driver's.

## 8. Build priorities

1. Parser + target table; explicit rules; serial execution with
   PROC_NEW/PROC_WAIT and status checking; `-f`, default target.
2. Timestamps + the equal-rebuild rule; missing-target and
   missing-prerequisite semantics (the `.o65` chain from one `.c`).
3. Variables + automatic `$@ $< $*`; pattern rules (the built-in chain
   of §3); `-n`.
4. `include`, `-C`, `-k`, `-B`; make-in-make depth guard.
5. Golden suite: a toolchain-sized test makefile building the §10a
   runtime with every stage exercised; the same-second rebuild test.
6. The self-host capstone: `make` rebuilds the whole toolchain (cpp,
   cc, as, link, make) from clean, from within the running OS.