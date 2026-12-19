#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const root = path.join(__dirname, "../..");
const { Machine, loadIncludes } = require(path.join(root, "emu/mensch.js"));
const { readFile } = require("./hd6fs-read.js");

if (process.argv.length !== 4) throw new Error("usage: build-ed.js <source.c> <output.x65>");
const source = path.resolve(process.argv[2]);
const output = path.resolve(process.argv[3]);
const work = fs.mkdtempSync(path.join(root, "build/ed-build-"));

function runTarget(name, commands, files, results) {
  const commandFile = path.join(work, `${name}.cmd`);
  const image = path.join(work, `${name}.img`);
  fs.writeFileSync(commandFile, [...commands, "echo ED_BUILD_END", ""].join("\n"));
  execFileSync("python3", ["tools/host/mksd.py", image, "8192",
    "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65",
    "bin/cc816.x65=build/cc816.x65", "bin/asm816.x65=build/asm816.x65",
    "bin/ld816.x65=build/ld816.x65", `tmp/build.cmd=${commandFile}`, ...files],
  { cwd: root, stdio: "pipe" });
  const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(image)));
  m.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
  m.uart.inject(Buffer.from("/tmp/build.cmd\n"));
  m.reset();
  let steps = 0;
  while (steps < 1000000000 && !m.halted &&
         !Buffer.from(m.uart.console).includes(Buffer.from("ED_BUILD_END\r\n"))) {
    steps += m.run(5000000, 5000000);
  }
  const transcript = Buffer.from(m.uart.console).toString("latin1");
  let pos = 0;
  for (const result of [...results, "ED_BUILD_END"]) {
    pos = transcript.indexOf(`\r\n${result}\r\n`, pos);
    if (pos < 0 || m.halted) {
      let diagnostic = "";
      try { diagnostic = readFile(m.ch.sd, "/tmp/out").toString("latin1").slice(-500); }
      catch (e) { if (!e.message.startsWith("missing ")) throw e; }
      throw new Error(`ed target build failed: ${transcript.slice(-1200)}\n${diagnostic}`);
    }
    pos += result.length + 2;
  }
  return m;
}

function splitAssembly(assembly) {
  const header = ' .setcpu "65816"\n .p816\n .smart  on\n .segment "CODE"\n';
  const parts = assembly.split(/(?=^ \.global _)/m);
  const chunks = [];
  let chunk = "";
  for (const part of parts) {
    if (Buffer.byteLength(header + chunk + part) > 19000 && chunk) {
      chunks.push(chunk);
      chunk = "";
    }
    chunk += part;
    if (Buffer.byteLength(header + chunk) > 19000) {
      throw new Error("ed assembly function exceeds the assembler source limit");
    }
  }
  if (chunk) chunks.push(chunk);
  if (chunks.length > 4) throw new Error("ed assembly needs too many linker modules");

  const definitions = new Map();
  for (const [i, text] of chunks.entries()) {
    for (const match of text.matchAll(/^([A-Za-z_]\w*):/gm)) {
      const name = match[1].toLowerCase();
      if (definitions.has(name)) throw new Error(`duplicate assembly label ${name}`);
      definitions.set(name, i);
    }
  }
  if (!definitions.has("_main")) throw new Error("ed assembly has no _main");
  const exports = chunks.map(() => new Set());
  exports[definitions.get("_main")].add("_main");
  for (const [i, text] of chunks.entries()) {
    for (const match of text.matchAll(/\b[A-Za-z_]\w*\b/g)) {
      const name = match[0].toLowerCase();
      const owner = definitions.get(name);
      if (owner !== undefined && owner !== i) exports[owner].add(name);
    }
  }
  return chunks.map((text, i) => {
    for (const name of exports[i]) {
      if (name.length > 12) throw new Error(`cross-module symbol exceeds linker limit: ${name}`);
    }
    const globals = [...exports[i]].map(name => ` .global ${name}\n`).join("");
    const result = header + globals + text.replace(/^ \.global .*[\r]?\n/gm, "");
    if (Buffer.byteLength(result) > 20480) throw new Error("ed assembly chunk exceeds assembler source limit");
    return result;
  });
}

try {
  const compiled = runTarget("compile", [
    "cc816 < /src/ed.c > /tmp/out", "echo C$?",
  ], [`src/ed.c=${source}`], ["C0"]);
  const assembly = readFile(compiled.ch.sd, "/tmp/out").toString("latin1");
  const chunks = splitAssembly(assembly);
  const files = ["src/crt0.asm=src/libc/crt0.asm", "lib/syscall.a65=build/syscall.a65"];
  const commands = ["cd /tmp", "echo D$?"];
  const results = ["D0"];
  for (const [i, chunk] of chunks.entries()) {
    const file = path.join(work, `part${i}.s`);
    fs.writeFileSync(file, chunk, "latin1");
    files.push(`src/p${i}.s=${file}`);
    commands.push(`asm816 < /src/p${i}.s > p${i}`, `echo A${i}$?`);
    results.push(`A${i}0`);
  }
  commands.push("asm816 < /src/crt0.asm > c", "echo R$?");
  results.push("R0");
  commands.push(`ld816 c ${chunks.map((_, i) => `p${i}`).join(" ")} /lib/syscall.a65 > /tmp/out`, "echo L$?");
  results.push("L0");
  const linked = runTarget("link", commands, files, results);
  fs.writeFileSync(output, readFile(linked.ch.sd, "/tmp/out"));
} finally {
  fs.rmSync(work, { recursive: true, force: true });
}
