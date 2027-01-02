#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");

const root = path.join(__dirname, "..");
const sourcePath = path.join(root, "src/applets/cc816.c");
const source = fs.readFileSync(sourcePath, "latin1");
const stripped = source.replace(/\/\*[\s\S]*?\*\//g, "").replace(/\/\/[^\n]*/g, "");
const fail = message => { throw new Error("t08shim static check: " + message); };
const definitions = [...source.matchAll(/^(?:int|void)\s+([a-z_][a-z0-9_]*)\([^\n]*\)\s*\{/gm)];
const globals = [...source.matchAll(/^(?:int|char)\s+([a-z_][a-z0-9_]*)(?:\[\d+\])?\s*(?:=|;)/gm)];
if (definitions.length !== 49) fail(`expected 49 definitions, got ${definitions.length}`);
if (definitions.length + 13 > 62) fail("Slice D MAX_SYM headroom below two slots");
if (!/^#define STR_CAP 127$/m.test(source) || !/^#define POOL_CAP 32$/m.test(source) ||
    !/^int var_offs\[96\];$/m.test(source) || !/^char var_ty\[128\];$/m.test(source)) {
  fail("string pool cap mismatch");
}

let maxLocals = 0;
for (const match of definitions) {
  const header = match[0];
  const open = header.indexOf("(");
  const close = header.lastIndexOf(")");
  const params = header.slice(open + 1, close).trim();
  const paramCount = !params || params === "void" ? 0 : params.split(",").length;
  const body = source.slice(match.index + header.length);
  const leading = body.match(/^\n((?:\s+(?:int|char)\s+[^;]+;\n)*)/);
  const declarations = leading ? leading[1].match(/^\s+(?:int|char)\s+[^;]+;$/gm) || [] : [];
  const localCount = declarations.reduce((n, line) => n + 1 + (line.match(/,/g) || []).length, 0);
  maxLocals = Math.max(maxLocals, paramCount + localCount);
}
if (globals.length + maxLocals > 58) {
  fail(`Slice D MAX_VARS headroom below six slots: ${globals.length}+${maxLocals}`);
}

const topLevel = [...source.matchAll(/^(?:int|void|char)\s+[a-z_][a-z0-9_]*(?:\[\d+\])?(?:\([^\n]*\))?\s*(?:=|\{|;)/gm)];
if (!topLevel.length) fail("no top-level declarations");
let worstGap = 0;
for (let i = 1; i < topLevel.length; i++) {
  worstGap = Math.max(worstGap, topLevel[i].index - topLevel[i - 1].index);
}
const firstDeclaration = topLevel[0].index;
const lastTail = source.length - topLevel[topLevel.length - 1].index;
if (firstDeclaration >= 3600 || worstGap >= 3600 || lastTail >= 3600) {
  fail(`source window first=${firstDeclaration} worst=${worstGap} tail=${lastTail}`);
}
if ([...source].some(c => c.charCodeAt(0) > 127)) fail("non-ASCII source");
if (/\+\+|--|\bfor\s*\(|\bgoto\b|\bsizeof\b|\?/.test(stripped)) fail("forbidden C-subset construct");
if (/\b[a-z_][a-z0-9_]*\s*\[\s*[a-z_][a-z0-9_]*\s*\[/.test(stripped)) {
  fail("nested subscript in compiler implementation");
}

const truncated = definitions.map(m => ("_" + m[1]).slice(0, 12));
if (new Set(truncated).size !== truncated.length) fail("NAME_CAP truncation collision");
const protoPath = path.join(root, "tools/host/shim/cc816_protos.h");
const protos = [...fs.readFileSync(protoPath, "latin1").matchAll(/^(?:int|void)\s+([a-z_][a-z0-9_]*)\(/gm)].map(m => m[1]);
const defNames = definitions.map(m => m[1]);
if (JSON.stringify(protos.sort()) !== JSON.stringify(defNames.sort())) fail("prototype/definition mismatch");

if (process.env.CC816_X65) {
  const image = fs.readFileSync(path.resolve(root, process.env.CC816_X65));
  if (image.length < 26 || image[2] !== 0x6f || image[3] !== 0x36 || image[4] !== 0x35) {
    fail("invalid cc816c x65 header");
  }
  const mode = image.readUInt16LE(6);
  if ((mode & 0x0400) !== 0) fail("cc816c executable is not in its required near-call mode");
  const tlen = image.readUInt16LE(10);
  const dlen = image.readUInt16LE(14);
  const blen = image.readUInt16LE(18);
  const free = 49152 - tlen - dlen - blen;
  if (free < 8192) fail(`$C000 headroom ${free} is below 8192`);
  console.log(`t08shim: image budget PASS (mode=0x${mode.toString(16)}, tlen=${tlen}, free=${free}, margin=${free - 8192})`);
}

console.log(`t08shim: static caps PASS (defs=${definitions.length}, globals=${globals.length}, maxLocals=${maxLocals}, first=${firstDeclaration}, worstGap=${worstGap})`);
execFileSync("sh", [path.join(root, "tools/host/shim/run_tests.sh")], {
  cwd: root,
  stdio: "inherit",
  env: process.env,
});
console.log("t08shim: PASS (host C applets with ASan/UBSan; no emulator)");
