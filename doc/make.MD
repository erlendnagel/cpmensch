MAKE(1)
NAME
make — CP/Mensch dependency-driven build driver
SYNOPSIS
make [-f makefile] [-n] [-k] [-B] [-C dir] [VAR=value ...] [target ...]
DESCRIPTION
make automatically determines which pieces of a large program need to be recompiled, and issues commands to rebuild them. It reads dependency specifications and build recipes from a makefile, builds a graph of targets and prerequisites, evaluates modification timestamps (mtime), and executes recipe steps serially using CP/Mensch process primitives (PROC_NEW / PROC_WAIT).
OPTIONS
 * -f makefile
   Use makefile as the build specification file. If not specified, make defaults to reading MAKEFILE in the current working directory.
 * -n
   Dry-run mode. Print the expanded commands that would be executed to rebuild targets, without spawning child processes.
 * -k
   Keep going. Continue building independent targets even if a recipe command fails.
 * -B
   Unconditionally rebuild all targets regardless of modification timestamps.
 * -C dir
   Change working directory to dir (IO_CHDIR) before opening the makefile or evaluating target paths.
 * VAR=value
   Set variable override VAR to value. Command-line variable assignments take precedence over internal or makefile variable definitions.
MAKEFILE SYNTAX & RULES
 * Lines and comments: One directive per line. Lines starting with # are treated as comments. Blank lines are ignored.
 * Variable assignments: Written NAME = VAL or NAME=VAL. Variables are referenced in recipes using $(NAME) or $NAME.
 * Rules: Target rules are structured as:
   target ... : prerequisite ...
	recipe command line

   Recipe lines must begin with a horizontal tab character (\t).
 * Implicit pattern rules: Supports % pattern matching in targets and prerequisites (e.g. %.o65 : %.s). Built-in implicit rules are provided for standard toolchain pipelines:
   * %.i : %.c (cpp $< $@)
   * %.s : %.i (cc1 $< $@)
   * %.o65 : %.s (asm816 $< $@)
   * %.x65 : %.o65 (ld816 $< $@)
 * Automatic variables: Expand dynamically inside recipe commands:
   * $@ — Full path of the current target being built.
   * $<' — Name of the first prerequisite for the target.
   * $* — Stem extracted from a pattern rule match.
TARGET EVALUATION
If no explicit target operands are given on the command line, make builds the first non-pattern target defined in the makefile.
A target is rebuilt if:
 * The target file does not exist on disk (mtime returns $FFFFFFFF).
 * Any prerequisite has a modification timestamp greater than or equal to the target's timestamp.
 * Rebuilding is forced via the -B option.
EXIT STATUS
 * 0 — Target(s) successfully updated or already up-to-date.
 * 1 — A recipe command returned a non-zero exit code (and -k was not specified), or a recursive dependency build failed.
 * 2 — Fatal CLI usage error, failure to change directory (-C), makefile open error, syntax parse error, or no valid targets found.
DIAGNOSTICS
Fatal error messages are printed to standard error (fd 2):
 * make: usage: make [-f makefile] [-n] [-k] [-B] [-C dir] [VAR=val] [targets...]
 * make: cannot chdir
 * make: cannot open makefile
 * make: syntax error in makefile
 * make: no targets
SEE ALSO
asm816(1), ld816(1), ar(1), pas816(1)
