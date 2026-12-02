# MENSCH-OS Trade & Hobby Applets — Design Brief

The office suite gets its "why would anyone use this machine" apps:
small, single-purpose calculators and utilities for **electrical trade
work** and **radio amateur (HAM) work**, plus a **chart tool** that
turns numbers into on-screen and printed graphs. All are ordinary OS
applets per the office-shell conventions (yellow/black VT100 style,
takeover mode, DIF/DBX interchange with Calc and the DB), one screen
each, no integration monoliths.

Design ground rules (inherited, not reinvented):
- **16-bit integer + Q16.16 fixed point** everywhere (the sheet's number
  model); no floats in any of these applets.
- Engineering constants live in **data tables** (d included), not code,
  so regulation updates (AREI/VDE, band plans) are file edits.
- Results export as **MENSCH DIF profile** files → paste into Calc
  sheets, DB tables, or the chart tool. Files are the contract.
- Each applet is 8-16 KB; the whole suite shares one `units.a65`-style
  math/units library image or object set in `/lib`.

## 1. Electrician applets

Built to the AREI rules for Belgian installations, with VDE where AREI
is silent — the tables encoded per current regulation text, with the
table version displayed on screen (an installation calculator whose
tables are invisible to the user is a liability, not a tool).

| Applet | Function | Core math | Notes |
| --- | --- | --- | --- |
| **WIRE** | cable sizing + voltage drop | `ΔU = 2·L·I·ρ/A` (single-phase), `√3·L·I·ρ/A` (three-phase); ρ from material table (Cu/Al); correction factors for ambient temp, grouping, burial from AREI tables | input: load W or A, length, material, insulation; output: minimum A per AREI table + drop %; flags >3% (lighting) / >5% (other) per AREI limits |
| **VDROP** | drop check on an existing run | same formula family, A given | companion to WIRE for verification visits |
| **LOOP** | fault-loop impedance check | `Zs = U0 / Ia`; compare against `Zs ≤ U0·Cmin / Ia` per breaker type/discharge curve table | breaker tables (B/C/D curves, RCD types) are data files |
| **CCTR** | conduit/ trunking fill | Σ(cable outer areas) ≤ fill % per conduit type and count | manufacturer outer-diameter table editable on SD |
| **PFC** | power-factor correction | `Qc = P·(tanφ1 − tanφ2)`, capacitor kvar from a standard-value table | reactive-energy billing checks |
| **DIVC** | voltage divider / current in series R | Ohm's law family with 2-3 inputs given, third solved | the universal electrician scratchpad |
| **DEE** | dBm/dBV/W/V ↔ conversions | `10·log10` via the Q16.16 log table; 600 Ω / 50 Ω aware | shared with the HAM suite |
| **PHASE** | three-phase quickies: P=√3·U·I·cosφ, motor current from mechanical output + efficiency table | | |

Common UI: one screen = one calculation; `F9` cycles the 12 last
calculations (a tiny in-memory history); `E`xport writes the last
result set as a DIF table. WIRE and LOOP are the flagship pair — the
ones an installer would actually carry instead of a slide rule.

**Data files** (in `/etc` or `/data`): `arei.wire` (cross-section →
ampacity per insulation/method), `arei.group` (grouping factors),
`arei.imm` (maximum impedance per breaker), `cable.od` (outer
diameters). Each has a version line and the regulation reference in
the header; the applet displays the version — the "trust but show"
rule.

## 2. Radio amateur applets

| Applet | Function | Core math | Notes |
| --- | --- | --- | --- |
| **OHM** | Ohm/Z law scratchpad: R, L, C, X at f; series/parallel pairs | `XL = 2πfL`, `XC = 1/(2πfC)` in Q16.16 with π, 1/x from tables | reactance solver both ways (find C for X at f) |
| **ATTEN** | attenuator pads: Pi and T, balanced and unbalanced | closed-form with `K = 10^(dB/20)` via log tables; 50/75/600 Ω | outputs nearest E24 resistor values + actual dB achieved (the honest rounding) |
| **SWR** | SWR ↔ return loss ↔ reflected % ↔ mismatch loss conversions | `Γ = (SWR−1)/(SWR+1)` family, all closed-form | also reads a measured forward/reverse power pair |
| **WAVE** | frequency ↔ wavelength ↔ dipole/director lengths | `λ = c/f` with c in a table; `λ/2·k` with end-effect factor ~0.95 per wire type (data file: `antenna.k`) | 468/f-style quick figures plus metric; band edges from `bands.ham` (region 1 band plan, editable) |
| **LCALC** | resonant LC: f from L,C and inverse; reactance charts | `f = 1/(2π√(LC))`; √ from the Q16.16 sqrt routine (sheet/§10a family) | |
| **SMITH** | simplified Smith: single point Z → Γ → SWR, normalize/de-normalize to Z0 | `Γ = (Z−Z0)/(Z+Z0)` complex divide in 32-bit fixed point | NOT a graphical chart rev A — the numeric transforms only; a plotted chart is CHART's job (§3) |
| **MORSE** | Koch-method trainer via the speaker (W65C265S sound generators) | timing at wpm from the 100 Hz tick | straight-key decode needs an input line on J3 — later rev |
| **DBT** | decibel family: dB, dBm, dBV, dBi/dBd conversions with the 50 Ω base | shared with DEE | |
| **QTR** | UTC/local clock + grayline? (UTC from ToD; grayline needs date math) | day-of-year solar declination table | rev B; QTH data (locator) is one data file `qth.ham` |

The HAM flagship is **ATTEN + SWR + WAVE** — three lookups hams do
constantly at a bench terminal. `bands.ham` and `qth.ham` are data
files so regulation/band changes never touch code.

**A note on what's deliberately NOT in scope**: digital modes (RTTY/PSK
decode) need DSP-class sampling; morse *decode* needs audio-in
hardware the board doesn't have in rev A. The suite stays at the
calculator/measurement-conversion level, which is exactly the level
where a 65816 at 3.7 MHz is a pleasure, not a fight.

## 3. CHART — the graph tool

Reads a MENSCH-DIF-profile file (a Calc range dump, a DB `.DBX`
query result, a hand-typed CSV) and renders **bar charts** (rev A
core), with line charts and simple pie (stacked bar) later. One
command: `chart data.dbx` — no session state beyond the loaded data.

### 3.1 Input

- Format: the DIF profile exactly as the DB exports it (§6 of the
  office-shell brief) — `VECTORS` = series count, first optional label
  row = category names, numbers Q16.16. Columns become series; rows
  become categories (with a `-t` flag to transpose).
- Data limits: streaming input (the §13 pump), categories heap-bound
  (~1,000 rows × (2 B value + label offset) ≈ 8-20 KB), series ≤ 4
  on screen.

### 3.2 Rendering — 80-column VT100 bar charts

Two renderers, same data:

**Screen** (the classic half-block trick, and the reason this works
so well on a character terminal):

- Vertical bars: each category = one character column pair (bar +
  gap); bar height in half-block rows — `▀` (upper half) for the odd
  half, `█` full — giving **48 rows of resolution on a 24-line
  screen**, i.e. 1/48 quantization of the axis, plenty for trend
  reading. Axis: left-edge value labels every 4 rows, amber; bars
  yellow; multi-series = side-by-side bar columns per category
  (A|B|C legend letters in the header).
- Horizontal bars: category labels left, bars drawn with full blocks
  across the 60-70 usable columns — better for many categories or long
  names (the electrician's "top 10 highest-drop runs" report).
- Zero line and negatives: baseline row drawn with `-`; negative
  values extend downward with dim (inverse) blocks.
- Auto-scaling: nice-axis algorithm (1/2/5 × 10^n steps via the
  Q16.16 mul/div), zero included when any value is negative; the axis
  min/max/scale printed in the corner so the chart is honest about
  what it did.

**Print**: same layout in pure ASCII (`#` fill), 80-column page via
the spooler (per the office-shell spool contract), one page per chart
plus a data table footer option (`-v`).

### 3.3 The DIF/Calc round trip (the payoff)

```
WIRE (voltage-drop survey)          DBX export of a DB query
        │                                  │
        ▼                                  ▼
   runs.dif ──────► CHART -b runs.dif ◄──── q.dbx
                        │
                        ▼
              screen / spooler print
```

The chart tool is the third leg of the office data story: Calc for
formulas, DB for records, CHART for *seeing* either. Because its input
is exactly the interchange format both other tools already emit, it
needed zero new formats — the standard payoff of files-as-contract.

### 3.4 Engineering notes

- All geometry fits 16-bit math: scale factors are Q16.16 multiplies;
  bar height = `value × scale / halfblock` — one `mul16` + one folded
  `div` per bar (the §10a discipline: constant divisors fold).
- Negative/overflow: values exceeding the axis clamp with a `^` marker
  on the bar and a diagnostic line listing clipped categories — never
  silently truncated bars (the REF! lesson: visible, not wrapped).
- Text-mode fallback: if the terminal reports no half-block support
  (unknown TERM), fall back to `#`-filled bars on screen too — degrade,
  don't fail.
- Heap: labels pooled like the sheet's expression pool (append-only,
  compacted on load); ~16 KB covers a 1,000-category chart.

### 3.5 Rev B (cheap, same engine)

- Line charts: connect adjacent category values with `.`/`*` plots
  and vertical bar-spine interpolation (no true vector graphics; the
  honest character-terminal method).
- Stacked bars / proportion bars (the "pie" that isn't).
- `-t` transpose, multiple DIF files as series overlay.

## 4. Where these applets fit the ecosystem

- Office-shell registry entries: `W)ire…` is a Tools submenu or direct
  registry names (`WIRE`, `CHART`, `SWR`...) — the registry is the
  whole menu integration story (office brief §1).
- Export paths: every applet's `E`xport writes DIF; the clipboard
  `$CLIP` rendezvous also carries DIF fragments (office brief §3) —
  copy a chart's source table straight into Calc.
- Printing via the spooler note-back contract; kermit ships the `.dif`
  files or printed reports to a PC.
- All constants tables are `cpp`-preprocess-able text (`%include`,
  version guards) so table maintenance uses the same tools as code.

## 5. Build priorities

1. Units/math library consolidation (Q16.16 log/exp/√ tables + Ohm
   helpers) + WIRE and OHM (one trade, one HAM calculator to prove the
   pattern).
2. CHART rev A: DIF profile in, horizontal + vertical bars, nice axis,
   ASCII print path (the demo piece — it makes the whole suite visible).
3. The rest of the electrician set (VDROP, LOOP, CCTR, PFC).
4. The rest of the HAM set (ATTEN, SWR, WAVE, LCALC, SMITH-numeric).
5. Data-file versioning display + the AREI/ham table golden tests.
6. MORSE trainer; rev-B chart types.