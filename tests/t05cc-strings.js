#!/usr/bin/env node
"use strict";
const fs = require("fs");
const os = require("os");
const path = require("path");
const { execFileSync } = require("child_process");
const root = path.join(__dirname, "..");
const { Machine, loadIncludes } = require("../emu/mensch.js");
const { readFile } = require("../tools/host/hd6fs-read.js");

const work = fs.mkdtempSync(path.join(os.tmpdir(), "t05cc-strings-"));
try {
  const source = path.join(work, "input.c");
  const cmd = path.join(work, "test.cmd");
  const image = path.join(work, "test.img");
  fs.writeFileSync(source, 'int main(void) { char *p; p = ""; p = "\\n"; p = "\\\\"; p = "\\\""; p = "\\t"; p = "\\0"; return (39 / 4) + (39 % 4); }\n');
  fs.writeFileSync(cmd, [
    "cc816 -n < /src/input.c > /tmp/input.s", "echo C$?",
    "asm816 < /tmp/input.s > /tmp/input.o65", "echo A$?",
    "cpp -x asm -I /include -o /tmp/crt0.s /src/crt0.asm",
    "asm816 < /tmp/crt0.s > /tmp/crt0.o65", "echo R$?",
    "ld816 /tmp/crt0.o65 /tmp/input.o65 > /o", "echo L$?",
    "cp /o /bin/ctest.x65", "ctest", "echo T$?", "echo STRINGEND", "",
  ].join("\n"));
  execFileSync("python3", ["tools/host/mksd.py", image, "8192",
    "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65",
    "bin/cc816.x65=build/cc816.x65", "bin/asm816.x65=build/asm816.x65",
    "bin/ld816.x65=build/ld816.x65", "bin/cp.x65=build/cp.x65",
    "bin/cpp.x65=build/cpp.x65", "include/syscalls.inc=src/include/syscalls.inc", `src/input.c=${source}`,
    "src/crt0.asm=src/libc/crt0.asm", `tmp/test.cmd=${cmd}`], { cwd: root });
  const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(image)));
  m.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
  m.uart.inject(Buffer.from("/tmp/test.cmd\n"));
  m.reset();
  m.run(300000000, 300000000);
  const consoleText = Buffer.from(m.uart.console).toString("latin1");
  for (const marker of ["C0", "A0", "R0", "L0", "T12", "STRINGEND"]) {
    if (!consoleText.includes(`\r\n${marker}\r\n`) || m.halted) throw new Error(consoleText);
  }
  const asm = readFile(m.ch.sd, "/tmp/input.s").toString("latin1");
  const records = [...asm.matchAll(/^_str\d+:\r?\n \.byte ([^\r\n]+)/gm)].map(m => m[1]);
  const expected = ["0", "10,0", "92,0", "34,0", "9,0", "0,0"];
  if (JSON.stringify(records) !== JSON.stringify(expected)) throw new Error(`unexpected string records: ${JSON.stringify(records)}`);
  console.log("t05cc-strings: PASS");
} finally {
  fs.rmSync(work, { recursive: true, force: true });
}
