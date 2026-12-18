#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");
const { execFileSync, spawnSync } = require("child_process");
const root = path.join(__dirname, "..");
const { Machine, loadIncludes } = require(path.join(root, "emu/mensch.js"));
const work = fs.mkdtempSync(path.join(root, "build/test-c-applet-"));
try {
  const output = path.join(work, "test.x65");
  execFileSync(process.execPath, ["tools/host/build-c-applet.js", "tests/input/t06capp.c", output], {
    cwd: root, stdio: "pipe",
  });
  const image = path.join(work, "test.img");
  const cmd = path.join(work, "test.cmd");
  fs.writeFileSync(cmd, "capp\necho R$?\necho CAPPEND\n");
  execFileSync("python3", ["tools/host/mksd.py", image, "8192",
    "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65",
    `bin/capp.x65=${output}`, `tmp/test.cmd=${cmd}`], { cwd: root, stdio: "pipe" });
  const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(image)));
  m.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
  m.uart.inject(Buffer.from("/tmp/test.cmd\n"));
  m.reset();
  let steps = 0;
  while (steps < 30000000 && !m.halted &&
         !Buffer.from(m.uart.console).includes(Buffer.from("CAPPEND\r\n"))) {
    steps += m.run(1000000, 1000000);
  }
  const transcript = Buffer.from(m.uart.console).toString("latin1");
  if (m.halted || !transcript.includes("\r\nR42\r\nCAPPEND\r\n")) {
    throw new Error(`target-built applet failed: ${transcript.slice(-1000)}`);
  }
  const previous = fs.readFileSync(output);
  const failed = spawnSync(process.execPath, [
    "tools/host/build-c-applet.js", "tests/input/t05cr.c", output,
  ], { cwd: root, encoding: "utf8" });
  if (failed.error) throw failed.error;
  if (failed.status === 0 || !failed.stderr.includes("target build failed") ||
      !failed.stderr.includes("cc816: line 2:") ||
      !fs.readFileSync(output).equals(previous)) {
    throw new Error("failed target compile did not preserve the previous output");
  }
  const missing = path.join(work, "missing.c");
  fs.writeFileSync(missing, "int main(void) { return missing(); }\n");
  const linkFailed = spawnSync(process.execPath, [
    "tools/host/build-c-applet.js", missing, output,
  ], { cwd: root, encoding: "utf8" });
  if (linkFailed.error) throw linkFailed.error;
  if (linkFailed.status === 0 || !linkFailed.stderr.includes("L2") ||
      !fs.readFileSync(output).equals(previous)) {
    throw new Error("failed target link did not preserve the previous output");
  }
  console.log("t06capp: PASS (native compile, syscall link, execution, failure handling)");
} finally {
  fs.rmSync(work, { recursive: true, force: true });
}
