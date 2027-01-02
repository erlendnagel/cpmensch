# CP/Mensch agent rules

## Host-first toolchain iteration

- For `cc816.c`/`ld816.c` inner edits, run `sh tools/host/shim/run_tests.sh` first. It is an ASan/UBSan structural and bounds check, not a substitute for target-oracle parity.
- Use targeted builds only; do not start a full `rebuild.sh` loop for a small toolchain edit.
- When an emulator gate is necessary, capture one raw run under `.artifacts/emu_fail/` and distill it with `python3 tools/host/distill_emu_fail.py`. Read the concise `latest.summary`, not repeated full transcripts.
- Allow **at most one retry per hypothesis**. Record the hypothesis and result, change one variable, and never blindly re-run an unchanged failing command; stop and report the evidence if it still fails.
- Keep raw logs, generated runners, and other ephemeral files in ignored `.artifacts/` paths.
