#!/bin/sh
# Host build (canvas §27: host toolchain until the Phase 3 native one):
# assemble + link the kernel with cc65 ca65/ld65 into build/kernel.bin
# (flat flash-page-0 image). cc65 is cloned/built into a cache dir on
# first use; set CC65_HOME to override.
set -e
cd "$(dirname "$0")/../.."

CC65_HOME="${CC65_HOME:-${XDG_CACHE_HOME:-$HOME/.cache}/cc65}"
if [ ! -x "$CC65_HOME/bin/ld65" ]; then
  rm -rf "$CC65_HOME"
  git clone --depth 1 https://github.com/cc65/cc65.git "$CC65_HOME"
  make -C "$CC65_HOME" -j"$(nproc 2>/dev/null || echo 4)" bin/ca65 bin/ld65
fi

CA65="$CC65_HOME/bin/ca65"
LD65="$CC65_HOME/bin/ld65"

mkdir -p build
"$CA65" -t none -I src/include -o build/kmain.o src/kernel/kmain.asm
"$LD65" -C src/kernel/kernel.cfg -o build/kernel.bin build/kmain.o
echo "build: build/kernel.bin ($(wc -c < build/kernel.bin) bytes)"
