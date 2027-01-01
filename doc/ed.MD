# ED(1) - Minimal Line Editor

## NAME

**ed** — minimal line-oriented text editor for `cp/mensch`

## SYNOPSIS

```sh
ed [file]
```

## DESCRIPTION

**ed** is a small, line-oriented text editor written in C for `cc816` on the `cp/mensch` 65816 system. It reads commands from standard input (`fd 0`), writes output and diagnostics to standard output (`fd 1`), and stores the edited buffer in memory.

When invoked with a `file` argument, **ed** attempts to load that file into the buffer and prints the number of bytes read. When invoked without a filename, it starts with an empty buffer; a filename can be supplied later using `w <file>`.

Input lines end with CR, LF, or CRLF. When standard input is the console, **ed** echoes what you type and supports Backspace.

Lines are addressed starting at `1`. The editor maintains a single current line pointer (initially the last line after loading, or `0` when empty).

---

## COMMANDS

Each command is entered on its own line and takes effect immediately.

| Command | Description |
| --- | --- |
| `<N>` | Jump to line `N` (1-based), make it the current line, and print it. |
| `$` | Jump to and print the last line. |
| `+`, `-` | Move to and print the next or previous line. |
| `=` | Print the current line number, or `0` if the buffer is empty. |
| `f` | Show the current filename (`(none)` if unset), line count, current line number, modified status, and text-pool bytes used. |
| `a` | **Append** lines after the current line. Enter text one line at a time; finish with a single `.` on a line by itself. |
| `i` | **Insert** lines before the current line. Finish input with a single `.` on a line by itself. |
| `d` | **Delete** the current line. |
| `p` | **Print** the current line. |
| `n` | **Numbered print**: print the current line preceded by its 1-based line number and a tab. |
| `s/old/new/` | **Substitute** the first occurrence of `old` with `new` on the current line and print the updated line. Any non-NUL delimiter character may be used in place of `/`. |
| `w [file]` | **Write** the buffer to the current filename, or to `file` if supplied. Updates the current filename only after a successful write. Prints the total byte count written. |
| `q` | **Quit**. If the buffer has unsaved changes, prints `?unsaved` once as a warning; a second consecutive `q` exits anyway. |
| `Q` | **Quit immediately**, discarding any unsaved changes without warning. |
| `?` | Print a short summary of available commands. |

---

## DIAGNOSTICS

Errors are printed to standard output as short `?`-prefixed messages:

* `?open` — Failed to open the file specified at startup.
* `?read` — An input read or close failed.
* `?write` — The output file could not be opened, completely written, or closed.
* `?file` — No filename is set for `w`.
* `?filename too long` — A filename exceeds 127 characters.
* `?line too long` — A line or command exceeds its length limit. Overlong input lines are discarded. When loading a file, overlong lines are skipped, the other lines are retained, and the buffer is marked unsaved to prevent accidental loss.
* `?range` — Buffer is empty or the requested line number is out of range.
* `?mem` — Line limit (512 lines) or text pool limit (10,240 bytes) reached.
* `?nomatch` — Pattern in `s/old/new/` was not found on the current line.
* `?unsaved` — Buffer has been modified since the last write (repeat `q` or use `Q`).
* `?` — Unrecognized command.

---

## EXAMPLES

Create a new file and save it:

```sh
ed
a
hello world
second line
.
1
p
s/world/65816/
w /tmp/hello.txt
q
```

Edit an existing file:

```sh
ed /tmp/hello.txt
2
n
d
w
q
```

---

## BUILDING

The host build compiles, assembles, and links `ed` with the target tools in
the emulator using the standard C-applet pipeline:

```sh
node tools/host/build-c-applet.js src/applets/ed.c build/ed.x65
```

The bootstrap kernel, shell, target tools and syscall library must already be
present in `build/`.

---

## LIMITATIONS

* **Buffer size:** Maximum **512 lines** and **10,240 bytes** total text pool.
* **Line & path length:** Text lines and filenames are limited to **127 characters**; commands to **129 characters**. Longer input is rejected.
* **No pool compaction:** Deleted or replaced line text is not reclaimed from the 10,240-byte pool during a session. Repeated edits can exhaust the pool (`?mem`).
* **Single-line commands only:** Range addressing (e.g., `1,$p`, `1,3d`) and regular expressions are not supported.
* **Single substitution:** `s/old/new/` replaces only the **first** literal match on the current line.
* **Line endings:** Reads strip `\r` (CR); writes emit `\n` (LF).
* **Truncating writes:** `w` opens the target file with create and truncate flags (`2 | 256 | 512`), overwriting the existing file in place.
* **Partial writes:** A failed write can leave a truncated or partial file;
  it does not clear the buffer's dirty flag.

---

## SEE ALSO

**cc816**(1), **asm816**(1), **ld816**(1), **syscall**(2)