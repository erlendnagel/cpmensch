# MENSCH-OS Office Shell — Design Brief & Interchange Contracts

The shell is a **coordinator, not an integrator** (spreadsheet brief §14.3):
a small task that launches applets, owns shared conventions (clipboard,
status line, menu style), and brokers notifications. Integration itself
lives in the kernel's files/pipes/IPC and in one interchange format,
specified once here so Calc, DB, WP, Kermit, and the spooler can be built
against it from day one.

## 1. Shell process design

- **One ordinary OS task**, image ~4-8 KB, heap ~2 KB, stack slice 512 B.
  It holds no data of the applets; it can be killed and restarted without
  losing anything but the menu screen.
- **Applet registry**: a 256-B table in bss, one entry per known applet:
  `{name[8], path[12], argv hint byte, flags}`. Filled at boot from a
  text file (`OFFICE.REG`) so applets can be added/renamed without
  rebuilding the shell — the registry file is lines of
  `NAME=TASK.X65[,flags]`, parsed with the same tolerant line reader as
  the §13 imports (mixed EOLs, comments with `#`).
- **Launch protocol**: menu selection → build argv table in the shell's
  heap → `PROC_NEW` (A = image name, X = argv, Y = argc). Two modes:
  - **Takeover** (default): the applet gets the console; shell waits via
    `PROC_WAIT`, redraws the menu on exit status 0, shows the exit line
    otherwise. The fd inheritance rule gives the child console fds 0-2
    automatically (opened once at shell boot, inherited ever since).
  - **Detach** (registry flag `D`): `RFORK`-style spawn with RFNOWAIT —
    the spooler and a kermit server run this way, reappearing only in the
    status line.
- **Applet return contract**: exit status 0 = clean; nonzero = shown as
  `APP: <name> EXIT <n>` on the menu line. No applet ever hangs the
  shell: `PROC_WAIT` with pid 0 (any child) means even a crashed child
  returns.

## 2. Menu system

Single-level command center, no nesting deeper than one:

```
 MENSCH OFFICE                            10:24:03
 ------------------------------------------------------------
  C)alc   D)ata   W)rite   K)ermit   S)pool   F)iles   U)til
 ------------------------------------------------------------
 F1 Calc   F2 Data   F3 Write   F4 Kermit   F5 Spool   F10 Menu
```

- **Menu = registry order**, keys assigned from the registry's hint byte
  (defaults C/D/W/K/S/F/U), never hardcoded to names.
- **One keypress per action**, letter keys mirrored in the F-key line
  (F1-F8 select, F9 status toggle, F10 always "back to menu" inside
  applets — the one convention every applet must honor, because the
  shell reclaims the console on it).
- **VT100 protocol**: yellow-on-black base, inverse-video selection,
  amber for numbers/system data, green reserved for "OK" confirmations
  (the MENSCH CALC style, §reference screens). The shell draws the top
  bar + rule lines; applets own everything between line 2 and line 23.
- **Redraw discipline**: applets never repaint the shell's lines; the
  shell never repaints an applet's region. Handoff = full clear + each
  side redraws itself. One exception: the status line (§4) is
  negotiated, not owned.

## 3. Clipboard protocol

The clipboard is a **file plus a rendezvous tag**, not a daemon, for rev A.

- File: `CLIP` in the working directory. Writers append; readers
  copy-and-delete. All coordination through one rendezvous exchange:
  tag `$CLIP`, value = pid — the writer rendezvous-blocks until the
  previous reader acknowledges (prevents interleaved fragments); a
  timeout is not available (rendezvous blocks indefinitely), so the
  convention is: **the shell clears CLIP at menu redraw**, which drains
  any stuck writer on return from an applet.
- Payload = **DIF fragment** (§5 profile): a `DATA` section without
  the `TABLE`/`VECTOR` headers, prefixed by a two-line mini-header:

  ```
  MENSCHCLIP,1
  <sourcename>,<r0>,<c0>
  ... DIF BOT/tuple stream ...
  ```

  `<sourcename>` (8 chars, `$FF`-padded convention) is for the paste
  prompt ("Paste from CALC"); `<r0>,<c0>` is the fragment's origin so
  the receiving app can offer origin-relative paste (WP ignores it,
  Calc uses it for reference-relative paste, DB uses it as the first
  record's implied key hint).
- Text fallback: if a writer has no DIF form (WP selection), the
  mini-header says `MENSCHCLIP,0` and the payload is plain text to EOF.
  Readers detect DIF by the `1` — no magic sniffing beyond that.
- Clipboard is the **only** sanctioned cross-app paste path; applets
  must not open each other's native files for writing, ever.

## 4. Status-line conventions

Line 24 (the last VT100 row) is a **negotiated shared resource**:

| Columns | Owner | Content |
| --- | --- | --- |
| 1-39 | Current applet | App status, free form: cell ref, mode, message ("RECALC OK", "SAVED", "SAVE ERR: ENOSPC") |
| 40-55 | Shell (via applet cooperation) | System area: `SP2 K1 10:24` (spooler queue depth 2, kermit session 1 active, wall clock HH:MM) |
| 56-79 | Shell | `MENSCH` mark + battery-low/fatal flags if ever |

- **Update protocol**: the system area updates on a 1 Hz shell tick
  (shell `PROC_SLEEP`s 100 ticks when idle at the menu; applets in
  foreground see the shell update it only when they explicitly yield
  the line — simplest contract: **the foreground applet redraws the
  whole line 24 on its own events, embedding the system area verbatim
  from its last `IPC_NOTE` data** — notes carry the packed status word:
  `Y = (queue_depth << 8) | kermit_sessions`; wall clock read from
  `/dev/rtc`). The shell broadcasts this status word by note to all
  office pids on change; applets cache the last one.
- **Colors**: app status = white or amber (amber = numeric, white =
  message); system area = green when idle, amber when a spooler queue
  is nonempty or a kermit transfer is live. Green "OK" only for
  confirmations, per the style guide.
- Rule: line 24 is never scrolled, never used for prompts.

## 5. Interchange contract #1: the MENSCH DIF profile

Calc, DB, WP, Kermit all speak **DIF** per the §13.2 reader, constrained
by this profile so every pair interchanges with zero negotiation:

| Element | Profile rule |
| --- | --- |
| Encoding | ASCII, 7-bit; high-bit bytes map to `.` on import |
| Line ends | Any of CR/LF/CRLF; writers emit CR LF |
| Header | `TABLE`, `VECTORS`, `TUPLES`, `DATA` exactly; `LABEL` optional (query/sheet name, quoted) |
| VECTORS | Column count as decimal on the second line (per DIF's string-line convention) |
| Column names | A `LABEL` pair per column OR the first BOT tuple row read as header text — profile picks: **first row is data unless VECTORS line 2 is a quoted string**, in which case a single comma-joined names line follows |
| Numbers | Q16.16 decimal, max 4 fractional digits, no exponent (era DIF has none; the §10.2 accumulator parses this exactly) |
| Text | Quoted, `""` escape, no length limit beyond the reader's 256-B line buffer |
| Empty cell | Skipped tuple (`0,0`) — importers must not materialize empties (§9 sparse rule) |
| NA/error | `0,0` after BOT with EOD-style marker → importers write NA/ERR poison, never 0 |

**Extension keywords** (the forward-compat escape, o65's "unknown bit =
reject" turned on its head for a *data* format: unknown keywords are
**skipped** by readers, because data must keep flowing):

| Keyword | Meaning | Rev A status |
| --- | --- | --- |
| `MSHEET,ver` | Origin was MENSCH CALC; ver = applet version | emitted by Calc, ignored by others |
| `MKEY,name` | The next column is the record key (DB hint) | emitted by DB export, honored by Calc only as a marker column |
| `MFMT,...` | Per-column display format hints (Calc §4 syntax) | optional everywhere |

## 6. Interchange contract #2: DB export format (precise)

The database exports **query results** as a MENSCH-DIF-profile file.
Filename convention: `<queryname>.DBX` (so `DIR` shows provenance) — but
the loader never trusts the extension, it trusts the header (§10b
lesson): a `.DBX` is a profile-DIF file whose header keywords are:

```
TABLE
"<query name>"
VECTORS
<colcount>
TUPLES
<rowcount>
LABEL
"<source table>:<selection clause>"
MSHEET
1
DATA
0,0
... rows as DIF tuples, column-major within each row per DIF's
    BOT semantics (profile fixes: one BOT per row, tuples in
    column order 0..N-1) ...
-1,1
```

Precise tuple rules (this is the contract both apps code against):

1. **One BOT (`-1,0`) per record**, followed by exactly `colcount`
   tuples in column order. Row cursor advances at BOT.
2. **Numeric field**: `-1` then the value on the string line as decimal
   (Q16.16, 4 fractional digits max). NULL exports as `0,0` (profile
   NA) — it imports as NA poison in Calc, and DB's own import restores
   it as NULL, never as 0.
3. **Text field**: `1` then the quoted string, `""` escapes.
4. **Key column**: if the source has a declared key, it exports first
   and `MKEY,<colname>` appears before `DATA`; receivers treat it as
   ordinary data unless they honor MKEY.
5. **Booleans**: exported as `TRUE`/`FALSE` quoted text (DIF has no
   boolean; Calc maps them to 1/0 on import with a one-time hint).
6. **TUPLES count is advisory**: readers stop at EOD (`-1,1`), never
   trust the count for allocation (import budget comes from the heap,
   §13.1) — but writers must emit it correctly for human readers.
7. **Direction**: DB→Calc is a finished query (values only, no query
   language crosses the boundary — Calc never speaks DB query syntax;
   the live-link rendezvous in spreadsheet §14.2 carries only a query
   id + row cursor, both u16).

Calc's side of the contract (already built): the §13.2 DIF reader with
the profile's NA/empty/4-fraction rules. Calc→DB export uses the same
file with `MSHEET` emitted and `LABEL` = sheet name + range.

## 7. Spooler & Kermit hooks (shell-brokered)

- **Spooler** runs detached (registry flag `D`). Jobs: applets write a
  spool file `<name>.PRN` then send the spooler a rendezvous
  `{tag=$SPOOL, value=pid}`; the spooler walks its queue directory,
  prints, deletes, and notes the origin pid on completion. The shell
  reflects queue depth in the status word (§4) — that note goes to the
  shell too (it is a normal IPC_NOTE to pid = shell).
- **Kermit** runs interactively (takeover) or detached as a server.
  Download-complete notes the shell; the shell notes the office pids
  so a running Calc can refresh its file list (§14.2 arrival note).
- **WP merge**: reads `<doc>` plus a `.DBX`/`.PRN` data file at merge
  time, fields `<<colname>>` resolved by column order; a `<<colname>>`
  not found = merge error line naming the field (no silent blanks).

## 8. Ledger rules for this module

- The registry file, clipboard, and status word are all
  **rebuildable state** — the shell must come up correctly from a bare
  SD: missing registry = menu with just F)iles + U)til; missing CLIP =
  empty clipboard; no notes yet = blank system area. Never cache
  anything across shell restarts.
- Rendezvous blocking (clipboard, spool submit) has no timeout by
  design — every one of these protocols must also have a
  file-only fallback path that works with no other task alive
  (the "runs from the bare monitor" rule).
- The status-word note format is frozen from rev A: `Y = packed word`;
  adding fields means a new note value convention, never overloading
  (the pid/OFT reuse lesson: identities never silently rebind).
- One style guide page (colors, F10, line 24, amber/green semantics)
  ships in `OFFICE.DOC` and is normative for all five applets.

## 9. Build priorities

1. Shell skeleton: registry parse, menu draw, takeover/detach spawn,
   PROC_WAIT redraw.
2. Status-word note broadcast + line-24 convention (needs only
   `/dev/rtc` + a stub spooler).
3. MENSCH DIF profile conformance test: one golden `.DBX` file +
   Calc's §13.2 reader importing it bit-exact — the day-one contract
   test both apps code against.
4. Clipboard: DIF-fragment file + `$CLIP` rendezvous, Calc and WP as
   first writer/reader pair.
5. Spooler note round trip (queue depth → status word → line 24).
6. Kermit arrival notes.