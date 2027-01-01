#!/usr/bin/env node
"use strict";

// t08host: host-only fast tests. No emulator, no build/ artifacts, no
// kernel: pure Node/Python checks of the host tools so tool changes get
// seconds-of-feedback verification before any emulated run.
//   - build-cache.js: key determinism/sensitivity, store/load round trip
//   - mko65.py: o65 header/TLV/text layout round trip
//   - mksd.py + hd6fs-read.js: image pack, read back, stat, fsck

const assert = require("assert");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { execFileSync } = require("child_process");
const root = path.join(__dirname, "..");
const cache = require(path.join(root, "tools/host/build-cache.js"));
const { readFile, statFile } = require(path.join(root, "tools/host/hd6fs-read.js"));

const work = fs.mkdtempSync(path.join(os.tmpdir(), "t08host-"));
try {
  // ---- build-cache.js ---------------------------------------------------
  const f1 = path.join(work, "f1");
  const f2 = path.join(work, "f2");
  fs.writeFileSync(f1, "alpha");
  fs.writeFileSync(f2, "beta");
  const k1 = cache.hashInputs([f1, f2], ["v1"]);
  assert.strictEqual(cache.hashInputs([f1, f2], ["v1"]), k1, "key not deterministic");
  assert.notStrictEqual(cache.hashInputs([f2, f1], ["v1"]), k1,
    "input order participates in the key");
  fs.writeFileSync(f1, "alpha2");
  assert.notStrictEqual(cache.hashInputs([f1, f2], ["v1"]), k1, "content change ignored");
  fs.writeFileSync(f1, "alpha");
  assert.notStrictEqual(cache.hashInputs([f1, f2], ["v2"]), k1, "extra key ignored");

  const cacheRoot = path.join(work, "cache");
  assert.strictEqual(cache.load(k1, ["a.bin"], cacheRoot), null, "empty cache hit");
  cache.store(k1, { "a.bin": Buffer.from([1, 2, 3]), "b.bin": Buffer.from([4]) }, cacheRoot);
  const hit = cache.load(k1, ["a.bin", "b.bin"], cacheRoot);
  assert.deepStrictEqual([...hit["a.bin"]], [1, 2, 3]);
  assert.deepStrictEqual([...hit["b.bin"]], [4]);
  assert.strictEqual(cache.load(k1, ["missing.bin"], cacheRoot), null,
    "partial entry must not hit");
  assert.strictEqual(cache.load("0".repeat(64), ["a.bin"], cacheRoot), null,
    "unknown key hit");

  // ---- mko65.py ---------------------------------------------------------
  const text = Buffer.alloc(300);
  for (let i = 0; i < text.length; i++) text[i] = i & 0xFF;
  const bin = path.join(work, "t.bin");
  const x65 = path.join(work, "t.x65");
  fs.writeFileSync(bin, text);
  execFileSync("python3", [path.join(root, "tools/host/mko65.py"),
    bin, x65, "0x0000", "4096", "0"]);
  const o = fs.readFileSync(x65);
  assert.strictEqual(o[0], 1, "o65 version byte");
  assert.strictEqual(o.subarray(2, 5).toString("latin1"), "o65", "o65 magic");
  assert.strictEqual(o.readUInt16LE(6), 0x8A00, "o65 mode word");
  assert.strictEqual(o.readUInt16LE(8), 0, "tbase");
  assert.strictEqual(o.readUInt16LE(10), text.length, "tlen");
  assert.strictEqual(o.readUInt16LE(24), 0x200, "stack field");
  assert.strictEqual(o[26], 4, "TLV option size");
  assert.strictEqual(o[27], 1, "TLV OS-header type");
  assert.strictEqual(o.readUInt16LE(28), 4096, "TLV heap");
  assert.strictEqual(o.readUInt16LE(30), 0, "TLV entry");
  assert.strictEqual(o[32], 0, "TLV terminator");
  assert.deepStrictEqual(o.subarray(33, 33 + text.length), text, "text segment");
  assert.deepStrictEqual([...o.subarray(33 + text.length)], [0, 0, 0, 0],
    "relocation terminators");
  assert.strictEqual(o.length, 33 + text.length + 4, "total size");

  // ---- mksd.py + hd6fs-read.js ------------------------------------------
  const hello = Buffer.from("hello world\n", "latin1");
  const helloPath = path.join(work, "hello.txt");
  fs.writeFileSync(helloPath, hello);
  const image = path.join(work, "t.img");
  execFileSync("python3", [path.join(root, "tools/host/mksd.py"), image, "4096",
    `/hello.txt=${helloPath}`, `bin/t.x65=${x65}`]);
  const img = new Uint8Array(fs.readFileSync(image));
  assert.deepStrictEqual(readFile(img, "/hello.txt"), hello, "readFile text");
  assert.deepStrictEqual(readFile(img, "/bin/t.x65"), o, "readFile binary");
  assert.strictEqual(statFile(img, "/hello.txt").size, hello.length, "statFile size");
  assert.throws(() => readFile(img, "/missing"), /missing/, "missing file must throw");
  execFileSync("python3", [path.join(root, "tools/host/mksd.py"), "--fsck", image]);

  console.log("t08host: PASS (build-cache keys/round-trip, mko65 layout, mksd+hd6fs round-trip+fsck; no emulator)");
} finally {
  fs.rmSync(work, { recursive: true, force: true });
}
