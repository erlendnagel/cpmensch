#!/usr/bin/env node
"use strict";
const fs = require("fs");
const os = require("os");
const path = require("path");
const { spawnSync, execFileSync } = require("child_process");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const temp = fs.mkdtempSync(path.join(os.tmpdir(), "mensch-stat-"));
const imagePath = path.join(temp, "sd.img");
const appletPath = path.join(root, "build", "t06stat.x65");

try {
  execFileSync(process.execPath, [
    path.join(root, "tools", "host", "build-c-applet.js"),
    path.join(__dirname, "input", "t06stat.c"),
    appletPath,
    "--near",   // D218: byte-exact golden was produced with the near-call ABI
  ], { cwd: root, stdio: "pipe" });
  const build = spawnSync("python3", [
    path.join(root, "tools", "host", "mksd.py"),
    imagePath,
    "4096",
    "sh=build/t06stat.x65",
  ], { cwd: root, encoding: "utf8" });
  if (build.status !== 0) throw new Error(`mksd failed: ${build.stderr}`);

  const machine = new Machine(
    loadIncludes(root),
    new Uint8Array(fs.readFileSync(imagePath)),
    { rtcSeconds: 0x12345678 }
  );
  machine.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
  machine.reset();
  const steps = machine.run(50000000, 50000000);
  const got = Buffer.from(machine.uart.console);
  const want = fs.readFileSync(path.join(__dirname, "golden", "t06stat.console.txt"));
  if (got.equals(want) && !machine.halted && got.includes(Buffer.from("STATTESTEND\n"))) {
    console.log(`t06stat: PASS (${got.length} console bytes byte-exact, ${steps} steps)`);
    process.exitCode = 0;
  } else {
    console.error(`t06stat: FAIL (got ${got.length} bytes, want ${want.length}${machine.halted ? ", machine halted" : ""})`);
    const n = Math.min(got.length, want.length);
    for (let i = 0; i < n; i++) {
      if (got[i] !== want[i]) {
        console.error(`  first diff at byte ${i}: got 0x${got[i].toString(16)}, want 0x${want[i].toString(16)}`);
        console.error(`  got tail: ${JSON.stringify(got.subarray(Math.max(0, i - 20), i + 60).toString("latin1"))}`);
        break;
      }
    }
    console.error(`  console tail: ${JSON.stringify(got.subarray(-400).toString("latin1"))}`);
    process.exitCode = 1;
  }
} catch (error) {
  console.error(`t06stat: FAIL (${error.message})`);
  process.exitCode = 1;
} finally {
  fs.rmSync(temp, { recursive: true, force: true });
}
