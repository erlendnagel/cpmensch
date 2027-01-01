#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const root = path.join(__dirname, "..");
const { Machine, loadIncludes } = require(path.join(root, "emu/mensch.js"));
const work = fs.mkdtempSync(path.join(root, "build/test-stackptr-"));

try {
  const image = path.join(work, "test.img");
  const cmd = path.join(work, "test.cmd");
  const big = path.join(work, "big.o65");
  const marker = Buffer.from("STACKPTREND\r\n");
  execFileSync("python3", ["-c",
    `from tools.host.mkldobj import build; open('${big}', 'wb').write(build(1, 60000, '60', '00' * 60000, '', '', '', '_main:2:0'))`],
    { cwd: root, stdio: "pipe" });
  fs.writeFileSync(cmd, [
    "cpp -x asm -I /include -o /tmp/io.s /src/sysio.asm",
    "asm816 < /tmp/io.s > /tmp/io.o",
    "echo I$?",
    "cpp -x asm -I /include -o /tmp/p.s /src/syspath.asm",
    "asm816 < /tmp/p.s > /tmp/p",
    "echo P$?",
    "cpp -x asm -I /include -o /tmp/c.s /src/crt0.asm",
    "asm816 < /tmp/c.s > /tmp/c",
    "echo T$?",
    "cc816 -n < /src/test.c > /tmp/test.s",
    "echo C$?",
    "asm816 < /tmp/test.s > /tmp/t",
    "echo A$?",
    "cc816 -n < /src/sio.c > /tmp/sio.s",
    "echo D$?",
    "asm816 < /tmp/sio.s > /tmp/s",
    "echo E$?",
    "ld816 /tmp/c /tmp/t /tmp/s /tmp/io.o /tmp/p > /bin/s.x65",
    "echo L$?",
    "s",
    "echo R$?",
    "ld816 /big > /o",
    "echo X$?",
    "echo STACKPTREND",
    "",
  ].join("\n"));
  execFileSync("python3", ["tools/host/mksd.py", image, "8192",
    "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65",
    "bin/asm816.x65=build/asm816.x65", "bin/cc816.x65=build/cc816.x65",
    "bin/ld816.x65=build/ld816.x65", "bin/cpp.x65=build/cpp.x65",
    "include/syscalls.inc=src/include/syscalls.inc", "include/farcalls.inc=src/include/farcalls.inc",
    "src/sysio.asm=src/libc/sysio.asm",
    "src/syspath.asm=src/libc/syspath.asm", "src/crt0.asm=src/libc/crt0.asm",
    "src/test.c=tests/input/t06stackptr.c", "src/sio.c=tests/input/t06stackio.c",
    "tmp/in.txt=tests/input/t06stackptr.txt", `/big=${big}`, `tmp/t.cmd=${cmd}`],
    { cwd: root, stdio: "pipe" });

  const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(image)));
  m.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
  m.uart.inject(Buffer.from("/tmp/t.cmd\n"));
  m.reset();
  let steps = 0;
  while (steps < 200000000 && !m.halted &&
         !Buffer.from(m.uart.console).includes(marker)) {
    steps += m.run(1000000, 1000000);
  }
  let got = Buffer.from(m.uart.console);
  const end = got.indexOf(marker);
  if (end >= 0) got = got.subarray(0, end + marker.length);
  const want = fs.readFileSync(path.join(__dirname, "golden", "t06stackptr.console.txt"));
  if (!m.halted && end >= 0 && got.equals(want)) {
    console.log(`t06stackptr: PASS (${got.length} console bytes byte-exact, ${steps} steps)`);
    process.exitCode = 0;
  } else {
    console.error(`t06stackptr: FAIL (got ${got.length} bytes, want ${want.length}${m.halted ? ", machine halted" : ""})`);
    const n = Math.min(got.length, want.length);
    for (let i = 0; i < n; i++) {
      if (got[i] !== want[i]) {
        console.error(`  first diff at byte ${i}: got 0x${got[i].toString(16)}, want 0x${want[i].toString(16)}`);
        console.error(`  context got : ${JSON.stringify(got.subarray(Math.max(0, i - 20), i + 20).toString("latin1"))}`);
        console.error(`  context want: ${JSON.stringify(want.subarray(Math.max(0, i - 20), i + 20).toString("latin1"))}`);
        break;
      }
    }
    console.error(JSON.stringify(got.toString("latin1")));
    process.exitCode = 1;
  }
} finally {
  fs.rmSync(work, { recursive: true, force: true });
}
