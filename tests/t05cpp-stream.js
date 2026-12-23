#!/usr/bin/env node
"use strict";
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const root = path.join(__dirname, "..");
const { Machine, loadIncludes } = require(path.join(root, "emu/mensch.js"));
const { readFile } = require(path.join(root, "tools/host/hd6fs-read.js"));

const work = fs.mkdtempSync(path.join(root, "build/t05cpp-stream-"));
try {
  const files = {
    stream: "plain\n".repeat(400) + "#define LATE 123\nLATE\n",
    near: "!".repeat(510) + "\n",
    over: "ok\n" + "!".repeat(512) + "\n",
    parent: 'before\n#include "/tmp/first"\nmiddle\n#include "/tmp/first"\nafter\n',
    first: '#ifndef FIRST\n#define FIRST 1\nfirst\n#include "/tmp/second"\nlast\n#endif\n',
    second: "#ifndef SECOND\n#define SECOND 1\nnested\n#endif\n",
    d0: '#include "/tmp/d1"\n',
    d1: '#include "/tmp/d2"\n',
    d2: '#include "/tmp/d3"\n',
    d3: '#include "/tmp/d4"\n',
    d4: '#include "/tmp/d5"\n',
    d5: "too deep\n",
    cmd: [
      "cpp -x asm -o /tmp/out /tmp/stream", "echo S$?",
      "cpp -x asm -o /tmp/nearout /tmp/near", "echo N$?",
      "cpp -x asm -o /tmp/overout /tmp/over", "echo F$?",
      "cpp -x asm -o /tmp/nested /tmp/parent", "echo I$?",
      "cpp -x asm -o /tmp/deep /tmp/d0", "echo D$?",
      "echo CPPSTREAMEND", "",
    ].join("\n"),
  };
  for (const [name, content] of Object.entries(files))
    fs.writeFileSync(path.join(work, name), content);
  const image = path.join(work, "test.img");
  execFileSync("python3", ["tools/host/mksd.py", image, "8192",
    "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65",
    `bin/cpp.x65=${process.env.CPP_BIN || "build/cpp.x65"}`,
    ...Object.keys(files).map(name => `tmp/${name}=${path.join(work, name)}`),
  ], { cwd: root, stdio: "pipe" });
  const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(image)));
  m.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
  m.uart.inject(Buffer.from("/tmp/cmd\n"));
  m.reset();
  let steps = 0;
  while (steps < 300000000 && !m.halted &&
         !Buffer.from(m.uart.console).includes(Buffer.from("CPPSTREAMEND\r\n")))
    steps += m.run(5000000, 5000000);
  const transcript = Buffer.from(m.uart.console).toString("latin1");
  const lines = transcript.split(/\r?\n/);
  for (const line of ["S0", "N0", "F1", "I0", "D1", "CPPSTREAMEND",
    "cpp: line too long (512 at 2)", "cpp: include nesting too deep (4) at /tmp/d4:1"])
    if (!lines.includes(line))
      throw new Error(`missing ${JSON.stringify(line)} in transcript: ${transcript}`);
  for (const [name, want] of Object.entries({
    out: "plain\n".repeat(400) + "123\n",
    nearout: files.near,
    nested: "before\nfirst\nnested\nlast\nmiddle\nafter\n",
  })) {
    const got = readFile(m.ch.sd, `/tmp/${name}`).toString("latin1");
    if (got !== want) throw new Error(`${name}: output differs (${got.length} vs ${want.length} bytes)`);
  }
  if (m.halted) throw new Error("machine halted");
  console.log("t05cpp-stream: PASS");
} finally {
  fs.rmSync(work, { recursive: true, force: true });
}
