#!/bin/sh
# CP/Mensch rebuild script (canvas §26a): run at the start of every session
# before touching code. Verifies the source tree, ledger, and build state,
# then runs the §26c acceptance scripts (emulator-driven batch tests with
# committed golden output).
set -e
cd "$(dirname "$0")"

command -v node >/dev/null 2>&1 || { echo "rebuild: node is required"; exit 1; }

for f in \
  emu/mensch.js \
  src/LEDGER.md \
  src/include/w65c265s.inc \
  src/include/ch376.inc \
  src/kernel/boot.asm \
  src/kernel/boot.bin \
  tests/t00boot.js \
  tests/input/t00boot.txt \
  tests/golden/t00boot.console.txt
do
  [ -f "$f" ] || { echo "rebuild: missing $f"; exit 1; }
done

for t in tests/t*.js; do
  node "$t" || exit 1
done

echo "rebuild: OK"
