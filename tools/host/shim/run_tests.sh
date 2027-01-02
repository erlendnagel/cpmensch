#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
cd "$root"

cc=${CC:-cc}
out=${SHIM_OUT:-.artifacts/shim}
mkdir -p "$out"

cflags="-std=c11 -O1 -g -funsigned-char -fsanitize=address,undefined -fno-omit-frame-pointer -Wall -Wextra -Wno-implicit-function-declaration -Wno-int-conversion"

$cc $cflags -Itools/host/shim \
    tools/host/shim/shim_cc816_main.c tools/host/shim/syscall_shim.c \
    -o "$out/cc816"
$cc $cflags -Itools/host/shim \
    tools/host/shim/shim_ld816_main.c tools/host/shim/syscall_shim.c \
    -o "$out/ld816"

ASAN_OPTIONS="detect_leaks=1:halt_on_error=1${ASAN_OPTIONS:+:$ASAN_OPTIONS}" \
UBSAN_OPTIONS="halt_on_error=1:print_stacktrace=1${UBSAN_OPTIONS:+:$UBSAN_OPTIONS}" \
    "$out/cc816" --self-test
ASAN_OPTIONS="detect_leaks=1:halt_on_error=1${ASAN_OPTIONS:+:$ASAN_OPTIONS}" \
UBSAN_OPTIONS="halt_on_error=1:print_stacktrace=1${UBSAN_OPTIONS:+:$UBSAN_OPTIONS}" \
    "$out/ld816" --self-test

tmp=$(mktemp -d "${TMPDIR:-/tmp}/cpm-shim.XXXXXX")
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
{
    printf 'CPU: 65816 native\nPC = $00F123\nlast-opcodes: A9 01 00 60\n'
    i=0
    while [ "$i" -lt 80 ]; do
        printf 'noise line %s\n' "$i"
        i=$((i + 1))
    done
    printf 'FAIL case 7\nError: unimplemented opcode $FC at $00F123\n'
} > "$tmp/raw.log"
python3 tools/host/distill_emu_fail.py "$tmp/raw.log" -o "$tmp/latest.summary"
grep -q '^cpu: 65816 native$' "$tmp/latest.summary"
grep -q '^pc: \$00F123$' "$tmp/latest.summary"
grep -q '^last-opcodes: A9 01 00 60$' "$tmp/latest.summary"
[ "$(wc -l < "$tmp/latest.summary")" -le 60 ]
printf 'PASS distiller compact summary and CPU/PC/opcode fields\n'
