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
  make -C "$CC65_HOME" -j"$(nproc 2>/dev/null || echo 4)" ca65 ld65
fi

CA65="$CC65_HOME/bin/ca65"
LD65="$CC65_HOME/bin/ld65"

mkdir -p build
"$CA65" -t none -I src/include -o build/kmain.o src/kernel/kmain.asm
"$LD65" -C src/kernel/kernel.cfg -o build/kernel.bin build/kmain.o
# pad to the full 32 KB flash bank so the $FFE0 vectors are inside the image
truncate -s 32768 build/kernel.bin
# The $DF00-$DF1F internal I/O window shadows image offsets $5F00-$5F1F:
# only fill may sit there, otherwise it executes as I/O register garbage.
python3 - build/kernel.bin <<'PYEOF'
import sys
img = open(sys.argv[1], "rb").read()
if any(b != 0xFF for b in img[0x5F00:0x5F20]):
    sys.exit("build: kernel.bin offsets $5F00-$5F1F overlap the $DF00-$DF1F I/O window")
PYEOF
cp build/kernel.bin src/kernel/boot.bin
echo "build: build/kernel.bin ($(wc -c < build/kernel.bin) bytes)"

# applets: flat binaries at $020000 wrapped as o65 .x65 (canvas 10b), then
# packed into the hd6fs v3 SD image as /bin/<name>.x65 plus /bin/main.x65
# (MAIN selects the boot applet, default hello).
MAIN="${MAIN:-sh}"
APPLETS=""
SRCS=""
# WIP Phase 3 applets that do not assemble yet (committed ahead of their PR;
# ledger D29): excluded from the image until complete, loudly, so a broken
# WIP file can never silently ship or silently vanish.
SKIP_WIP=" grep tail "
for a in src/applets/*.asm src/shell/*.asm; do
  n="$(basename "$a" .asm)"
  case "$SKIP_WIP" in *" $n "*) echo "build: skipping WIP applet $n (does not assemble yet)"; continue;; esac
  "$CA65" -t none -I src/include -o "build/$n.o" "$a"
  "$LD65" -C src/applets/applet.cfg -o "build/$n.bin" "build/$n.o"
  python3 tools/host/mko65.py "build/$n.bin" "build/$n.x65" 0x0000 4096 0
  APPLETS="$APPLETS $n=build/$n.x65"
  SRCS="$SRCS src/$n.asm=$a"
done
# Bootstrap the shipped library with the native assembler and archiver.
cat > build/syscall-build.cmd <<'CMDEOF'
cd /tmp
if cpp -x asm -I /include -o i.i i.asm {asm816 < i.i > i.o;}
echo I$?
if cpp -x asm -I /include -o p.i p.asm {asm816 < p.i > p.o;}
echo P$?
if cpp -x asm -I /include -o d.i d.asm {asm816 < d.i > d.o;}
echo D$?
if cpp -x asm -I /include -o r.i r.asm {asm816 < r.i > r.o;}
echo R$?
cd /tmp
echo C$?
ar c /lib/syscall.a65 i.o p.o d.o r.o
echo A$?
echo SYSBUILDEND
CMDEOF
python3 tools/host/mksd.py build/syscall-build.img 8192 \
  "bin/main.x65=build/sh.x65" "bin/sh.x65=build/sh.x65" \
  "bin/asm816.x65=build/asm816.x65" "bin/ar.x65=build/ar.x65" \
  "bin/cpp.x65=build/cpp.x65" "include/syscalls.inc=src/include/syscalls.inc" \
  "tmp/i.asm=src/libc/sysio.asm" "tmp/p.asm=src/libc/syspath.asm" \
  "tmp/d.asm=src/libc/sysdir.asm" "tmp/r.asm=src/libc/sysproc.asm" \
  "tmp/build.cmd=build/syscall-build.cmd"
node tools/host/build-syscall.js

# Compile C applets using the target tools, never the host C compiler.
SKIP_C_WIP=""
for a in src/applets/*.c; do
  [ -f "$a" ] || continue
  n="$(basename "$a" .c)"
  SRCS="$SRCS src/$n.c=$a"
  case "$SKIP_C_WIP" in *" $n "*) echo "build: skipping WIP C applet $n"; continue;; esac
  case "$n" in make|grep) continue;; esac
  if [ -f "src/applets/$n.asm" ] || [ -f "src/shell/$n.asm" ]; then
    echo "build: C applet $n conflicts with an assembly applet" >&2
    exit 1
  fi
  echo "build: compiling C applet $n on target"
  node tools/host/build-c-applet.js "$a" "build/$n.x65"
  APPLETS="$APPLETS $n=build/$n.x65"
done
node tools/host/build-make.js
APPLETS="$APPLETS make=build/make.x65 grep=build/grep.x65"
SRCS="$SRCS src/MAKEFILE=src/MAKEFILE"

# acceptance-test applets (canvas 26c .t65 scripts): built to build/<n>.x65
# for the tests/ drivers; never packed into the golden sd.img.
for t in tests/*.t65; do
  [ -e "$t" ] || continue
  n="$(basename "$t" .t65)"
  "$CA65" -t none -I src/include -o "build/$n.o" "$t"
  "$LD65" -C src/applets/applet.cfg -o "build/$n.bin" "build/$n.o"
  python3 tools/host/mko65.py "build/$n.bin" "build/$n.x65" 0x0000 4096 0
done
# Phase 3 step 1 reference: host ca65/ld65 build of tests/input/t05asm.asm,
# wrapped in asm816's exact o65 emitter layout (zero dbase/stack fields, no
# trailing reloc bytes) so tests/t05asm.js can byte-compare the on-target
# /out.x65 against it.
printf '.setcpu "65816"\n.p816\n.a16\n.i16\n.include "t05asm.asm"\n' > build/t05ref.asm
"$CA65" -t none -I src/include -I tests/input -o build/t05ref.o build/t05ref.asm
"$LD65" -C src/applets/applet.cfg -o build/t05ref.bin build/t05ref.o
python3 - build/t05ref.bin build/t05ref.x65 <<'PYEOF'
import struct, sys
text = open(sys.argv[1], "rb").read()
hdr = bytearray(26)
hdr[0] = 1
hdr[2:5] = b"o65"
hdr[7] = 0x8A                          # CPU65816 | simple | bsszero, obj=0
struct.pack_into("<H", hdr, 10, len(text))   # tlen; tbase and all other fields 0
tlv = bytes([4, 1]) + struct.pack("<HH", 0x0400, 0) + bytes([0])
open(sys.argv[2], "wb").write(bytes(hdr) + tlv + text)
PYEOF
# Phase 3 step 2 reference: host ca65/ld65 build of the hand-preprocessed
# t05cpp.c sample (tests/input/t05cpp.pp.asm), same o65 wrapper as t05ref,
# for tests/t05cpp.js to byte-compare the on-target /o against.
printf '.setcpu "65816"\n.p816\n.a16\n.i16\n.include "t05cpp.pp.asm"\n' > build/t05cppef.asm
"$CA65" -t none -I src/include -I tests/input -o build/t05cppef.o build/t05cppef.asm
"$LD65" -C src/applets/applet.cfg -o build/t05cppef.bin build/t05cppef.o
python3 - build/t05cppef.bin build/t05cpp.ref.x65 <<'PYEOF'
import struct, sys
text = open(sys.argv[1], "rb").read()
hdr = bytearray(26)
hdr[0] = 1
hdr[2:5] = b"o65"
hdr[7] = 0x8A                          # CPU65816 | simple | bsszero, obj=0
struct.pack_into("<H", hdr, 10, len(text))   # tlen; tbase and all other fields 0
tlv = bytes([4, 1]) + struct.pack("<HH", 0x0400, 0) + bytes([0])
open(sys.argv[2], "wb").write(bytes(hdr) + tlv + text)
PYEOF
# Phase 3 step 3 reference: host ca65/ld65 link of tests/input/t05ld1.asm +
# t05ld2.asm (the same two modules packed as /tmp/ld1.o65, /tmp/ld2.o65 o65
# objects), wrapped like t05ref, for tests/t05ld.js to byte-compare the
# on-target ld816 output against.
"$CA65" -t none -I src/include -o build/t05ld1.o tests/input/t05ld1.asm
"$CA65" -t none -I src/include -o build/t05ld2.o tests/input/t05ld2.asm
"$LD65" -C src/applets/applet.cfg -o build/t05ld.bin build/t05ld1.o build/t05ld2.o
python3 - build/t05ld.bin build/t05ld.ref.x65 <<'PYEOF'
import struct, sys
text = open(sys.argv[1], "rb").read()
hdr = bytearray(26)
hdr[0] = 1
hdr[2:5] = b"o65"
hdr[7] = 0x8A                          # CPU65816 | simple | bsszero, obj=0
struct.pack_into("<H", hdr, 10, len(text))   # tlen; tbase and all other fields 0
tlv = bytes([4, 1]) + struct.pack("<HH", 0x0400, 0) + bytes([0])
open(sys.argv[2], "wb").write(bytes(hdr) + tlv + text)
PYEOF
# Phase 3 step 5: libc sources packed for on-target cpp #include; test
# program and driver script for tests/t05lib.js. Host reference: ca65/ld65
# build of tests/input/t05lib.asm (includes libc/*.asm via -I src).
{ printf '.setcpu "65816"\n.p816\n.a16\n.i16\n'; sed -e 's/^#include/.include/' -e 's|/src/libc_\([a-z]*\)\.asm|libc/\1.asm|' -e 's|/src/||' tests/input/t05lib.asm; } > build/t05libref.asm
# preprocessed (includes resolved) copy packed for the on-target asm816 run
sed -e 's|^#include "/src/libc_\([a-z]*\)\.asm"|; === libc/\1.asm ===|' -e '/^; ===/!s|^|; |' tests/input/t05lib.asm > /dev/null
python3 - <<'PYINNER2'
import re
src = open("tests/input/t05lib.asm").read()
out = []
for line in src.splitlines(True):
    m = re.match(r'#include "/src/libc_(\w+)\.asm"', line)
    if m:
        out.append(open("src/libc/%s.asm" % m.group(1)).read())
    else:
        out.append(line)
open("build/t05lib.i", "w").write("".join(out))
PYINNER2
"$CA65" -t none -I src/include -I tests/input -I src -o build/t05libref.o build/t05libref.asm
"$LD65" -C src/applets/applet.cfg -o build/t05libref.bin build/t05libref.o
python3 - build/t05libref.bin build/t05libref.x65 <<'PYINNER'
import struct, sys
text = open(sys.argv[1], "rb").read()
hdr = bytearray(26)
hdr[0] = 1
hdr[2:5] = b"o65"
hdr[7] = 0x8A
struct.pack_into("<H", hdr, 10, len(text))
tlv = bytes([4, 1]) + struct.pack("<HH", 0x0400, 0) + bytes([0])
open(sys.argv[2], "wb").write(bytes(hdr) + tlv + text)
PYINNER
cat > build/t05lib.cmd <<'CMDEOF'
cpp -x asm -I /include -o /tmp/t05lib.s /tmp/t05lib.i
asm816 < /tmp/t05lib.s > /o
cp /o /bin/tl.x65
tl
crc32 /tmp/t05lib.txt
echo DONE
CMDEOF
# Phase 3 step 4 script (tests/t05ar.js): ar c/t/x round-trip of the two
# ld816 fixture modules, relink+run the extracted copies, strip an object
# and a live applet. Run via `/tmp/t.cmd` (console input ring is ~62 B).
cat > build/t05ar.cmd <<'CMDEOF'
ar c /tmp/l.a65 /tmp/a.o65 /tmp/b.o65
ar t /tmp/l.a65
ar x /tmp/l.a65 /tmp
crc32 /tmp/a.o65
crc32 /tmp/b.o65
ld816 /tmp/a.o65 /tmp/l.a65 > /o
cp /o /bin/o.x65
o
echo $?
strip /tmp/a.o65 /tmp/as.o65
strip /bin/crc32.x65 /tmp/sc.x65
cp /tmp/sc.x65 /bin/sc.x65
sc /tmp/l.a65
CMDEOF
# Exercise u32 archive offsets and object tables beyond 64 KiB.
python3 - <<'PYEOF'
from pathlib import Path
import struct
from tools.host.mkldobj import build
obj = Path("tests/input/t05ld2.o65").read_bytes()
undef = 27 + struct.unpack_from("<H", obj, 10)[0] + struct.unpack_from("<H", obj, 14)[0]
assert obj[undef:undef + 2] == b"\0\0"
Path("build/t05big.o65").write_bytes(
    obj[:undef] + struct.pack("<H", 300) + (bytes([255]) + b"z" * 255) * 300 + obj[undef + 2:])
Path("build/t05pad.bin").write_bytes(bytes(range(256)) * 274)
Path("build/t05mid.o65").write_bytes(
    build(7, 2, "a92a0020000060", "3412", "helper", "4:80:0", "", "ext_func:2:0,ext_data:3:0"))
Path("build/t05leaf.o65").write_bytes(build(1, 0, "60", "", "", "", "", "helper:2:0"))
text = bytearray(i % 251 for i in range(5000))
text[511:513] = b"\x01\x00"
Path("build/t05large.o65").write_bytes(
    build(len(text), 2, text.hex(), "0300", "", "511:82:3", "0:82:2", ""))
text[511:513] = b"\x04\x00"
hdr = bytearray(26)
hdr[0], hdr[2:5], hdr[7] = 1, b"o65", 0x8A
struct.pack_into("<H", hdr, 10, len(text) + 2)
Path("build/t05large.ref.x65").write_bytes(hdr + bytes([4, 1, 0, 4, 0, 0, 0]) + text + b"\x05\x00")
Path("build/t05old.a65").write_bytes(b"a65\x01\x01\x00\x03old\x01\x00\x00\x00x")
Path("build/t05trunc.a65").write_bytes(b"a65\x01\x01\x00\x04x")
name = b"../escape"
Path("build/t05escape.a65").write_bytes(
    b"a65\x02\x01\x00" + struct.pack("<I", 15 + len(name)) +
    bytes([len(name)]) + name + bytes(4) + b"\0")
name = b"ext_func"
Path("build/t05badindex.a65").write_bytes(
    b"a65\x02\x00\x00" + struct.pack("<I", 10) +
    bytes([len(name)]) + name + struct.pack("<II", 0xFFFF0000, 100) + b"\0")
PYEOF
"$CA65" -t none -I src/include -o build/t05libdep.o tests/input/t05libdep.asm
"$LD65" -C src/applets/applet.cfg -o build/t05libdep.bin build/t05ld1.o build/t05libdep.o
python3 - <<'PYEOF'
from pathlib import Path
import struct
text = Path("build/t05libdep.bin").read_bytes()
hdr = bytearray(26)
hdr[0], hdr[2:5], hdr[7] = 1, b"o65", 0x8A
struct.pack_into("<H", hdr, 10, len(text))
Path("build/t05libdep.ref.x65").write_bytes(hdr + bytes([4, 1, 0, 4, 0, 0, 0]) + text)
PYEOF
cat > build/t05bigar.cmd <<'CMDEOF'
ar c /tmp/h.a65 /tmp/pad /tmp/big.o65
echo C$?
ar t /tmp/h.a65
echo T$?
mkdir /tmp/ex
echo M$?
ar x /tmp/h.a65 /tmp/ex
echo X$?
ld816 /tmp/a.o65 /tmp/h.a65 > /h
echo L$?
ar c /tmp/t.a65 /tmp/leaf.o65 /tmp/mid.o65
ld816 /tmp/a.o65 /tmp/t.a65 > /r
echo D$?
ld816 /tmp/large.o65 > /w
echo W$?
ld816 /tmp/large.o65 | cat > /z
echo Z$?
ar t /tmp/old.a65
echo O$?
ar t /tmp/trunc.a65
echo B$?
ar x /tmp/escape.a65 /tmp/ex
echo P$?
ld816 /tmp/a.o65 /tmp/badidx.a65 > /bad
echo I$?
ar c /tmp/empty.a65
ld816 /tmp/a.o65 /tmp/empty.a65 > /bad
echo U$?
echo BIGARCHIVEEND
CMDEOF
# A source larger than the compiler's replay window, with a definition at EOF.
{
  i=0
  while [ "$i" -lt 250 ]; do
    printf 'int forward(int, int); /* padding */\n'
    i=$((i + 1))
  done
  printf 'int forward(int a, int b) { return a + b; }\nint main(void) { return forward(20, 22); }\n'
} > build/t05stream.c
{
  printf 'int main(void) {\n'
  i=0
  while [ "$i" -lt 500 ]; do
    printf '  /* padding */\n'
    i=$((i + 1))
  done
  printf '  return 42;\n}\n'
} > build/t05oversize.c
# Phase 3 step 6a script (tests/t05cc.js): on-target C compile of
# tests/input/t05cc.c through cc816 -> asm816 -> ld816 (with libc crt0),
# run the linked image, echo $? (console input ring is ~62 B per line).
cat > build/t05cc.cmd <<'CMDEOF'
cc816 < /tmp/t05cc.c > /tmp/t.s
crc32 /tmp/t.s
asm816 < /tmp/t.s > /tmp/t.o65
cpp -x asm -I /include -o /tmp/crt0.s /src/libc_crt0.asm
asm816 < /tmp/crt0.s > /tmp/crt0.o65
ld816 /tmp/crt0.o65 /tmp/t.o65 > /o
cp /o /bin/tc.x65
tc
echo $?
cc816 < /tmp/t05cb.c > /tmp/t2.s
crc32 /tmp/t2.s
asm816 < /tmp/t2.s > /tmp/t2.o65
ld816 /tmp/crt0.o65 /tmp/t2.o65 > /o
cp /o /bin/tc2.x65
tc2
echo $?
cc816 < /tmp/t05cd.c > /tmp/t3.s
crc32 /tmp/t3.s
asm816 < /tmp/t3.s > /tmp/t3.o65
ld816 /tmp/crt0.o65 /tmp/t3.o65 > /o
cp /o /bin/tc3.x65
tc3
echo $?
cc816 < /tmp/t05ce.c > /tmp/t4.s
crc32 /tmp/t4.s
asm816 < /tmp/t4.s > /tmp/t4.o65
ld816 /tmp/crt0.o65 /tmp/t4.o65 > /o
cp /o /bin/tc4.x65
tc4
echo $?
cc816 < /tmp/t05cf.c > /tmp/t6.s
crc32 /tmp/t6.s
asm816 < /tmp/t6.s > /tmp/t6.o65
ld816 /tmp/crt0.o65 /tmp/t6.o65 > /o
cp /o /bin/tc6.x65
tc6
echo $?
cc816 < /tmp/t05cg.c > /tmp/t7.s
echo C$?
crc32 /tmp/t7.s
asm816 < /tmp/t7.s > /tmp/t7.o65
echo A$?
ld816 /tmp/crt0.o65 /tmp/t7.o65 > /o
echo L$?
cp /o /bin/tc7.x65
tc7
echo $?
cc816 < /tmp/t05ch.c > /tmp/t8.s
echo C$?
crc32 /tmp/t8.s
asm816 < /tmp/t8.s > /tmp/t8.o65
echo A$?
ld816 /tmp/crt0.o65 /tmp/t8.o65 > /o
echo L$?
cp /o /bin/tc8.x65
tc8
echo $?
cc816 < /tmp/t05ci.c > /tmp/t9.s
echo C$?
crc32 /tmp/t9.s
asm816 < /tmp/t9.s > /tmp/t9.o65
echo A$?
ld816 /tmp/crt0.o65 /tmp/t9.o65 > /o
echo L$?
cp /o /bin/tc9.x65
tc9
echo $?
cc816 < /tmp/t05cj.c > /tmp/t10.s
echo C$?
crc32 /tmp/t10.s
asm816 < /tmp/t10.s > /tmp/t10.o65
echo A$?
ld816 /tmp/crt0.o65 /tmp/t10.o65 > /o
echo L$?
cp /o /bin/tc10.x65
tc10
echo $?
cc816 < /tmp/t05ck.c > /tmp/t11.s
echo C$?
crc32 /tmp/t11.s
asm816 < /tmp/t11.s > /tmp/t11.o65
echo A$?
ld816 /tmp/crt0.o65 /tmp/t11.o65 > /o
echo L$?
cp /o /bin/tc11.x65
tc11
echo $?
cc816 < /tmp/t05cl.c > /tmp/invalid.s
echo X$?
cc816 < /tmp/t05cm.c > /tmp/invalid.s
echo X$?
cc816 < /tmp/t05cn.c > /tmp/invalid.s
echo X$?
cc816 < /tmp/t05co.c > /tmp/invalid.s
echo X$?
cc816 < /tmp/t05cp.c > /tmp/invalid.s
echo X$?
cc816 < /tmp/t05cq.c > /tmp/t12.s
echo C$?
asm816 < /tmp/t12.s > /tmp/t12.o65
echo A$?
ld816 /tmp/crt0.o65 /tmp/t12.o65 > /o
echo L$?
cp /o /bin/tc12.x65
tc12
echo $?
cc816 < /tmp/t05stream.c > /tmp/t13.s
echo B$?
asm816 < /tmp/t13.s > /tmp/t13.o65
echo A$?
ld816 /tmp/crt0.o65 /tmp/t13.o65 > /o
echo L$?
cp /o /bin/tc13.x65
tc13
echo $?
cat /tmp/t05cs.c | cc816 > /tmp/t14.s
echo P$?
asm816 < /tmp/t14.s > /tmp/t14.o65
echo A$?
ld816 /tmp/crt0.o65 /tmp/t14.o65 > /o
echo L$?
cp /o /bin/tc14.x65
tc14
echo $?
cc816 < /tmp/t05cs.c | cat > /tmp/t15.s
echo P$?
asm816 < /tmp/t15.s > /tmp/t15.o65
echo A$?
ld816 /tmp/crt0.o65 /tmp/t15.o65 > /o
echo L$?
cp /o /bin/tc15.x65
tc15
echo $?
cat /tmp/t05cs.c | cc816 | cat > /tmp/t16.s
echo D$?
asm816 < /tmp/t16.s > /tmp/t16.o65
echo A$?
ld816 /tmp/crt0.o65 /tmp/t16.o65 > /o
echo L$?
cp /o /bin/tc16.x65
tc16
echo $?
cc816 < /tmp/t05cv.c > /tmp/t17.s
echo C$?
asm816 < /tmp/t17.s > /tmp/t17.o65
echo A$?
ld816 /tmp/crt0.o65 /tmp/t17.o65 > /o
echo L$?
cp /o /bin/tc17.x65
tc17
echo $?
cc816 < /tmp/t05oversize.c > /tmp/invalid.s
echo O$?
cc816 < /tmp/t05cr.c > /tmp/invalid.s
echo X$?
cc816 < /tmp/t05ct.c > /tmp/invalid.s
echo X$?
cc816 < /tmp/t05cu.c > /tmp/invalid.s
echo X$?
cc816 < /tmp/t05cw.c > /tmp/invalid.s
echo X$?
echo DONE
CMDEOF
# Phase 3 step 6g script (tests/t06lsc.js): compile a small C tool (ls) with
# the on-target cc816 and the shipped syscall library.
cat > build/t06lsc.cmd <<'CMDEOF'
cc816 < /tmp/lsc.c > /tmp/ls.s
echo C$?
asm816 < /tmp/ls.s > /tmp/ls.o65
echo A$?
ar t /lib/syscall.a65 > /tmp/syslist
echo S$?
cpp -x asm -I /include -o /tmp/crt0.s /src/libc_crt0.asm
asm816 < /tmp/crt0.s > /tmp/crt0.o65
echo R$?
ld816 /tmp/crt0.o65 /tmp/ls.o65 /lib/syscall.a65 > /o
echo L$?
cp /o /bin/lsc.x65
echo K$?
lsc
echo E$?
echo DONE
CMDEOF
# Phase 3 step 6h script (tests/t06arg.js): compile a C tool that reads
# argc/argv (crt0 relocates the argv strings into the image bank, string.asm
# provides _strlen), run `argt alpha beta`: must print argc=3/alpha/beta, exit 0.
cat > build/t06arg.cmd <<'CMDEOF'
cc816 < /tmp/argt.c > /tmp/a.s
echo C$?
asm816 < /tmp/a.s > /tmp/a.o65
echo A$?
ar t /lib/syscall.a65 > /tmp/syslist
echo S$?
asm816 < /src/libc_string.asm > /tmp/t.o65
echo T$?
cpp -x asm -I /include -o /tmp/crt0.s /src/libc_crt0.asm
asm816 < /tmp/crt0.s > /tmp/c.o65
echo R$?
ld816 /tmp/c.o65 /tmp/t.o65 /tmp/a.o65 /lib/syscall.a65 > /o
echo L$?
cp /o /bin/argt.x65
echo K$?
argt alpha beta
echo E$?
echo DONE
CMDEOF
cat > build/t06syscall.cmd <<'CMDEOF'
cc816 < /tmp/t06syscall.c > /tmp/sc.s
echo C$?
asm816 < /tmp/sc.s > /tmp/sc.o65
echo A$?
cpp -x asm -I /include -o /tmp/crt0.s /src/libc_crt0.asm
asm816 < /tmp/crt0.s > /tmp/crt0.o65
echo R$?
ld816 /tmp/crt0.o65 /tmp/sc.o65 /lib/syscall.a65 > /o
echo L$?
cp /o /bin/sct.x65
echo K$?
sct
echo E$?
cc816 < /tmp/t06sysproc.c > /tmp/sp.s
echo B$?
asm816 < /tmp/sp.s > /tmp/sp.o65
echo F$?
ld816 /tmp/crt0.o65 /tmp/sp.o65 /lib/syscall.a65 > /o
echo G$?
cp /o /bin/spt.x65
echo H$?
spt
echo J$?
cc816 < /tmp/t06sysipc.c > /tmp/si.s
echo M$?
asm816 < /tmp/si.s > /tmp/si.o65
echo N$?
ld816 /tmp/crt0.o65 /tmp/si.o65 /lib/syscall.a65 > /o
echo O$?
cp /o /bin/sit.x65
echo P$?
sit
echo Q$?
cc816 < /tmp/t06syschild.c > /tmp/ch.s
echo T$?
asm816 < /tmp/ch.s > /tmp/ch.o65
echo U$?
ld816 /tmp/crt0.o65 /tmp/ch.o65 > /o
echo V$?
cp /o /bin/chd.x65
echo W$?
cc816 < /tmp/t06sysargv.c > /tmp/sv.s
echo X$?
asm816 < /tmp/sv.s > /tmp/sv.o65
echo Y$?
ld816 /tmp/crt0.o65 /tmp/sv.o65 /lib/syscall.a65 > /o
echo Z$?
cp /o /bin/svt.x65
echo D$?
svt
echo S$?
cc816 < /tmp/t06sysbound.c > /tmp/sb.s
echo B$?
asm816 < /tmp/sb.s > /tmp/sb.o65
echo F$?
ld816 /tmp/crt0.o65 /tmp/sb.o65 /lib/syscall.a65 > /o
echo G$?
cp /o /bin/sbt.x65
echo H$?
sbt
echo J$?
echo SYSCALLEND
CMDEOF
# boot script (Phase 2): /etc/rc.cmd runs once at shell startup (5 commands,
# Phase 2 step 6 acceptance)
printf 'echo CP/MENSCH READY\npwd\necho SHELL UP\necho RC LINE 4\necho RC LINE 5\n' > build/rc.cmd
# packed .RC script for t02rc: bare word `t` resolves to /bin/t.rc
printf 'echo T.RC $1\n' > build/t.rc
# pack every doc page: one /doc/<tool>.MD per /bin entry (canvas 13 sizing note)
DOCS=""
for d in doc/*.MD; do DOCS="$DOCS doc/$(basename "$d")=$d"; done
LIBC=""
for a in src/libc/*.asm; do
  [ -f "$a" ] || continue
  LIBC="$LIBC src/libc_$(basename "$a")=$a"
done
python3 tools/host/mksd.py build/sd.img 16384 $APPLETS $SRCS "lib/syscall.a65=build/syscall.a65" "include/errno.h=src/include/errno.h" "include/fcntl.h=src/include/fcntl.h" "include/syscalls.h=src/include/syscalls.h" "include/syscalls.inc=src/include/syscalls.inc" "etc/rc.cmd=build/rc.cmd" "bin/t.rc=build/t.rc" "tmp/t05.asm=tests/input/t05asm.asm" \
  "tmp/t05err.asm=tests/input/t05err.asm" \
  "tmp/t05dup.asm=tests/input/t05dup.asm" \
  "tmp/t05rng.asm=tests/input/t05rng.asm" \
  "tmp/t05rng2.asm=tests/input/t05rng2.asm" \
  "tmp/c=tests/input/t05cpp.c" \
  "tmp/h=tests/input/t05cpp.h" \
  "tmp/a.o65=tests/input/t05ld1.o65" \
  "tmp/b.o65=tests/input/t05ld2.o65" \
  "tmp/ld1.asm=tests/input/t05ld1.asm" \
  "tmp/ld2.asm=tests/input/t05ld2.asm" \
  "tmp/t.cmd=build/t05ar.cmd" \
  "tmp/tl.cmd=build/t05lib.cmd" \
  "tmp/tcc.cmd=build/t05cc.cmd" \
  "tmp/t05lib.i=build/t05lib.i" \
  "tmp/t05cc.c=tests/input/t05cc.c" "tmp/t05cb.c=tests/input/t05cb.c" "tmp/t05cd.c=tests/input/t05cd.c" "tmp/t05ce.c=tests/input/t05ce.c" "tmp/t05cf.c=tests/input/t05cf.c" "tmp/t05cg.c=tests/input/t05cg.c" "tmp/t05ch.c=tests/input/t05ch.c" "tmp/t05ci.c=tests/input/t05ci.c" "tmp/t05cj.c=tests/input/t05cj.c" "tmp/t05ck.c=tests/input/t05ck.c" "tmp/t05cl.c=tests/input/t05cl.c" "tmp/t05cm.c=tests/input/t05cm.c" "tmp/t05cn.c=tests/input/t05cn.c" "tmp/t05co.c=tests/input/t05co.c" "tmp/t05cp.c=tests/input/t05cp.c" "tmp/t05cq.c=tests/input/t05cq.c" "tmp/t05cr.c=tests/input/t05cr.c" "tmp/t05cs.c=tests/input/t05cs.c" "tmp/t05ct.c=tests/input/t05ct.c" "tmp/t05cu.c=tests/input/t05cu.c" "tmp/t05cv.c=tests/input/t05cv.c" "tmp/t05cw.c=tests/input/t05cw.c" "tmp/t05stream.c=build/t05stream.c" "tmp/t05oversize.c=build/t05oversize.c" "tmp/lsc.c=tests/input/lsc.c" "tmp/sys816.asm=tests/input/sys816.asm" "tmp/lsc.cmd=build/t06lsc.cmd" "tmp/argt.c=tests/input/argt.c" "tmp/argt.cmd=build/t06arg.cmd" \
  "tmp/t06syscall.c=tests/input/t06syscall.c" "tmp/t06sysproc.c=tests/input/t06sysproc.c" "tmp/t06sysipc.c=tests/input/t06sysipc.c" "tmp/t06syschild.c=tests/input/t06syschild.c" "tmp/t06sysargv.c=tests/input/t06sysargv.c" "tmp/t06sysbound.c=tests/input/t06sysbound.c" "tmp/sc.cmd=build/t06syscall.cmd" $LIBC $DOCS
python3 tools/host/mksd.py --fsck build/sd.img
python3 tools/host/mksd.py build/t05bigar.img 8192 \
  "bin/main.x65=build/sh.x65" "bin/sh.x65=build/sh.x65" \
  "bin/ar.x65=build/ar.x65" "bin/ld816.x65=build/ld816.x65" "bin/mkdir.x65=build/mkdir.x65" \
  "bin/cat.x65=build/cat.x65" \
  "etc/rc.cmd=build/rc.cmd" "tmp/a.o65=tests/input/t05ld1.o65" \
  "tmp/pad=build/t05pad.bin" "tmp/big.o65=build/t05big.o65" "tmp/bigar.cmd=build/t05bigar.cmd" \
  "tmp/leaf.o65=build/t05leaf.o65" "tmp/mid.o65=build/t05mid.o65" "tmp/large.o65=build/t05large.o65" \
  "tmp/old.a65=build/t05old.a65" "tmp/trunc.a65=build/t05trunc.a65" \
  "tmp/escape.a65=build/t05escape.a65" "tmp/badidx.a65=build/t05badindex.a65"
