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
  src/MAKEFILE \
  src/applets/make.c \
  src/applets/touch.asm \
  src/applets/cpp.asm \
  src/include/syscalls.h \
  src/include/syscalls.inc \
  src/shell/sh.asm \
  doc/make.MD \
  doc/sh.MD \
  doc/touch.MD \
  tools/host/build-make.js \
  tools/host/stack-audit.js \
  tests/t07make.js \
  tests/t07touch.js \
  tests/golden/t07make.console.txt \
  tests/golden/t07touch.console.txt \
  src/include/w65c265s.inc \
  src/include/ch376.inc \
  src/kernel/boot.asm \
  src/kernel/boot.bin \
  src/kernel/kmain.asm \
  src/kernel/kernel.cfg \
  tools/host/build.sh \
  tests/t00boot.js \
  tests/t01sched.js \
  tests/t01race.js \
  tests/t01soak.js \
  tests/t01cut.js \
  tests/t01maxmask.js \
  tests/t01race.t65 \
  tests/t01soak.t65 \
  tests/t01cut.t65 \
  tests/input/t01maxmask.txt \
  tests/golden/t01race.console.txt \
  tests/golden/t01soak.console.txt \
  tests/t02shell.js \
  tests/t02pipe.js \
  tests/t03pipe.js \
  tests/t04applets.js \
  tests/t05asm.js \
  tests/t05asm-stream.js \
  tests/t05asm-self.js \
  tests/t05err.js \
  tests/t05rng.js \
  tests/t05cpp.js \
  tests/t05ld.js \
  tests/t05ar.js \
  tests/t05bigarchive.js \
  tests/input/t05libdep.asm \
  tests/input/t05ar.txt \
  tests/golden/t05ar.console.txt \
  tests/t05lib.js \
  tests/input/t05lib.txt \
  tests/golden/t05lib.console.txt \
  tests/input/t05lib.asm \
  tests/t05cc.js \
  tests/input/t05cc.txt \
  tests/input/t05cc.c \
  tests/input/t05cd.c \
  tests/input/t05cg.c \
  tests/input/t05ch.c \
  tests/input/t05ci.c \
  tests/input/t05cj.c \
  tests/input/t05ck.c \
  tests/input/t05cl.c \
  tests/input/t05cm.c \
  tests/input/t05cn.c \
  tests/input/t05co.c \
  tests/input/t05cp.c \
  tests/input/t05cq.c \
  tests/input/t05cr.c \
  tests/input/t05cs.c \
  tests/input/t05ct.c \
  tests/input/t05cu.c \
  tests/input/t05cv.c \
  tests/input/t05cw.c \
  tests/golden/t05cc.console.txt \
  src/libc/crt0.asm \
  src/applets/cc816.asm \
  tests/input/t05ld.txt \
  tests/input/t05ld1.asm \
  tests/input/t05ld2.asm \
  tests/input/t05ld1.o65 \
  tests/input/t05ld2.o65 \
  tests/golden/t05ld.console.txt \
  tests/input/t05asm.asm \
  tests/input/t05err.asm \
  tests/input/t05dup.asm \
  tests/input/t05rng.asm \
  tests/input/t05rng2.asm \
  tests/input/t05cpp.txt \
  tests/input/t05cpp.c \
  tests/input/t05cpp.h \
  tests/input/t05cpp.pp.asm \
  tests/input/t05asm.txt \
  tests/input/t05err.txt \
  tests/input/t05rng.txt \
  tests/golden/t05asm.console.txt \
  tests/golden/t05err.console.txt \
  tests/golden/t05rng.console.txt \
  tests/golden/t05cpp.console.txt \
  tests/t02utils.js \
  tests/t02cp.js \
  tests/t02fs32.js \
  tests/t02mtime.t65 \
  tests/t02mtime.js \
  tests/t02sources.js \
  tests/t02sys.js \
  tests/t02for.js \
  tests/input/t02for.txt \
  tests/golden/t02for.console.txt \
  tests/t02exp.js \
  tests/input/t02exp.txt \
  tests/golden/t02exp.console.txt \
  tests/t02rc.js \
  tests/input/t02rc.txt \
  tests/golden/t02rc.console.txt \
  tests/t02built.js \
  tests/input/t02built.txt \
  tests/golden/t02built.console.txt \
  tests/input/t00boot.txt \
  tests/input/t02shell.txt \
  tests/input/t02pipe.txt \
  tests/input/t03pipe.txt \
  tests/input/t04applets.txt \
  tests/input/t02utils.txt \
  tests/input/t02cp.txt \
  tests/input/t02sys.txt \
  tests/golden/t02utils.console.txt \
  tests/golden/t02cp.console.txt \
  tests/golden/t02sys.console.txt \
  tests/golden/t00boot.console.txt \
  tests/golden/t02shell.console.txt \
  tests/golden/t02pipe.console.txt \
  tests/golden/t03pipe.console.txt \
  tests/golden/t04applets.console.txt \
  tests/t06lsc.js \
  tests/input/t06lsc.txt \
  tests/input/lsc.c \
  tests/input/sys816.asm \
  tests/golden/t06lsc.console.txt \
  tests/t06arg.js \
  tests/t06memps.js \
  tests/t06syscall.js \
  tests/t02fd2.js \
  tests/input/t02fd2.txt \
  src/applets/fd2test.asm \
  tests/t06capp.js \
  tests/t06ed.js \
  tests/input/t06capp.c \
  tests/input/t06syscall.c \
  tests/input/t06sysproc.c \
  tests/input/t06sysipc.c \
  tests/input/t06syschild.c \
  tests/input/t06sysargv.c \
  tests/input/t06sysbound.c \
  tools/host/build-syscall.js \
  tools/host/build-c-applet.js \
  tools/host/hd6fs-read.js \
  src/libc/sysio.asm \
  src/libc/syspath.asm \
  src/libc/sysdir.asm \
  src/libc/sysproc.asm \
  tests/input/t06arg.txt \
  tests/input/argt.c \
  tests/golden/t06arg.console.txt
do
  [ -f "$f" ] || { echo "rebuild: missing $f"; exit 1; }
done

tools/host/build.sh || exit 1   # host toolchain: build/kernel.bin

for t in tests/t*.js; do
  node "$t" || exit 1
  if [ "$t" = "tests/t05asm-self.js" ]; then
    node "$t" || exit 1
    node "$t" || exit 1
    node "$t" || exit 1
    node "$t" || exit 1
  fi
done

echo "rebuild: OK"
