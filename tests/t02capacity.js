#!/usr/bin/env node
"use strict";

const assert = require("assert");
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require("../emu/mensch.js");

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build/sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
m.reset();
m.run(2000000, 2000000);

function command(input) {
  const start = m.uart.console.length;
  for (let i = 0; i < input.length; i += 32) {
    m.uart.inject(Buffer.from(input.slice(i, i + 32)));
    m.run(500000, 500000);
  }
  m.uart.inject(Buffer.from("\r"));
  m.run(2000000, 2000000);
  assert(!m.halted, "machine halted");
  return Buffer.from(m.uart.console.slice(start)).toString("latin1");
}

const fits = "a".repeat(56);
assert(command("echo " + fits).includes("\r\n" + fits + "\r\n"));
assert(command("echo " + "b".repeat(57)).includes("\r\nsh: command line too long\r\n"));
assert(command("echo $?").includes("\r\n2\r\n"));
command("read x");
command("z".repeat(56));
assert(command("echo $x").includes("\r\n" + "z".repeat(56) + "\r\n"));
command("read x");
command("z".repeat(60));
assert(command("echo $x").includes("\r\nsh: command line too long\r\n"));
assert(command("echo $?").includes("\r\n2\r\n"));
command("read x");
command("z".repeat(100));
assert(command("echo $x$x$x").includes("\r\nsh: command line too long\r\n"));
assert(command("echo $x*").includes("\r\nsh: command line too long\r\n"));
assert(command("for ( i in a ) { echo $x }").includes("\r\nsh: command line too long\r\n"));
assert(command('echo "a b"').includes("\r\na b\r\n"));
assert(command("").startsWith("\r\n/> "));
assert(command("   ").startsWith("   \r\n/> "));
console.log("t02capacity: PASS");
