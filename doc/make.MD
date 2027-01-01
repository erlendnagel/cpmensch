MAKE(1)
NAME
make — minimal dependency-driven build driver for CP/Mensch

SYNOPSIS
make [-n] [-f makefile] [target ...]

DESCRIPTION
make reads explicit dependency rules, compares hd6fs inode modification
timestamps, and runs stale recipes serially. Each recipe is executed by one
`sh -c` process, so shell pipelines and redirection work without temporary
script files. The default goal is the first target in the makefile.

OPTIONS
 * -n
   Dry-run: print each expanded stale recipe to standard output instead of
   spawning a shell. No recipe runs and no target is created or updated.
   Dependency walking still takes place; a planned prerequisite rebuild marks
   its dependents stale so the printed plan matches a successful real build,
   assuming each recipe succeeds and updates its target.
 * -f makefile
   Read makefile instead of MAKEFILE in the current directory.
 * target ...
   Build the named targets in order instead of only the default goal.

Options may appear in either order before the target operands.

MAKEFILE SYNTAX
 * Rules: `target: prerequisite ...` on one line. Exactly one target is
   allowed per rule; prerequisites are separated by spaces or tabs.
 * Recipes: following lines must begin with a horizontal tab. The tab is
   removed and the remaining text is expanded and passed to `sh -c`.
 * Variables: `NAME = value` defines or replaces a variable. `$(NAME)`
   substitutes its value in rules and recipes. Variables must be defined
   before use; command-line assignments are not supported.
 * Blank and whitespace-only lines are ignored. Full-line comments whose
   first non-whitespace character is `#` are ignored when the line does not
   begin with TAB. A line beginning with TAB remains a recipe, so TAB followed
   by `#` is passed to the shell. Inline comments are not stripped.

No pattern or implicit rules, multiple-target rules, automatic variables,
functions, conditionals, includes, phony declarations, or other directives
are supported. Unsupported syntax is an error rather than being ignored.

TARGET EVALUATION
A target is stale when its file does not exist or any prerequisite has a
strictly newer inode mtime. Equal or older prerequisites leave it clean.
Prerequisites with their own rules are brought up to date first. Cycles and
missing prerequisites are errors. There is no content-hash state file and
no hybrid timestamp/hash mode.

LIMITS
The fixed tables hold 16 rules, 32 prerequisites, 24 recipes, and 8
variables. Dependency depth is 16, input lines are at most 255 bytes, and
expanded shell recipes are at most 60 bytes. Target and prerequisite names
are at most 63 bytes; variable names are at most 15 bytes and values at most
127 bytes. Exceeding a fixed bound is a capacity error, never truncation.
The implementation uses one 64-KiB image bank and fixed static storage; it
does not allocate a far heap.

EXIT STATUS
 * 0 — requested targets are up to date or were rebuilt successfully.
 * 1 — command-line, makefile syntax/graph, missing-prerequisite, or recipe
   failure.
 * 2 — fixed-table, line, recipe, or dependency-depth capacity exceeded.
 * 3 — makefile, file-metadata, process-spawn, or process-wait I/O failure.

DIAGNOSTICS
All diagnostics are written to standard error (fd 2), never standard output.

EXAMPLE
# Compiler selection remains a plain variable (D218: default far-call ABI).
CC = cc816

all: prog.x65

prog.s: prog.c
	$(CC) < prog.c > prog.s

prog.x65: prog.s
	asm816 < prog.s > prog.x65

SEE ALSO
sh(1), touch(1), cc816(1), asm816(1), ld816(1)
