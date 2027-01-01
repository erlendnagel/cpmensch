#!/usr/bin/env node
/* diffld.js — D226 differential harness: src/applets/ld816.c (C port, built
 * on-target as build/ld816c.x65) vs the src/applets/ld816.asm oracle
 * (build/ld816.x65), byte-comparing output files, exit codes and stderr on a
 * shared fixture set (single-bank, multi-bank @N, ar archive pull/no-pull/
 * bank-inheritance, far legacy patch lists for TEXT and DATA LONG sites, and
 * every fatal path: dup, undef, xbank, mixed, bank0, fmt, open, usage,
 * c_size, bank_size).
 *
 * NOT auto-run by CI (lives in tools/host, not tests/): a full pass takes
 * many minutes of emulated time because the cc816-compiled port is slow.
 * Run manually:  node tools/host/diffld.js
 * Options:       --build-only   build build/ld816c.x65 and exit
 *                --diff-only    skip the build, use existing build/ld816c.x65
 *                CASES=a-b      run only cases a..b (default all)
 *
 * Fixtures are generated host-side with the same wire format mkldobj.py
 * emits (26-byte header, TLV terminator, text, data, undefs, text relocs,
 * data relocs, exports) plus a65 v2 archives (10-byte header, members,
 * index). Shell command lines are limited to 61 chars (sh.asm expbuf cap).
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const root = path.join(__dirname, "../..");
const { Machine, loadIncludes } = require(path.join(root, "emu/mensch.js"));
const { readFile } = require(path.join(root, "tools/host/hd6fs-read.js"));

const args = process.argv.slice(2);
const buildOnly = args.includes("--build-only");
const diffOnly = args.includes("--diff-only");

function boot(pack, scriptLines, doneMark, maxSteps) {
  const work = fs.mkdtempSync(path.join(root, "build/diffld-"));
  try {
    for (const l of scriptLines) {
      if (l.length > 61) throw new Error("shell line too long (" + l.length + "): " + l);
    }
    const cmdPath = path.join(work, "run.cmd");
    fs.writeFileSync(cmdPath, scriptLines.join("\n") + "\n");
    const img = path.join(work, "d.img");
    execFileSync("python3", ["tools/host/mksd.py", img, "8192"]
      .concat(pack).concat(["tmp/run.cmd=" + cmdPath]), { cwd: root, stdio: "pipe" });
    const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(img)));
    m.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
    m.uart.inject(Buffer.from("/tmp/run.cmd\n"));
    m.reset();
    let steps = 0;
    while (steps < maxSteps && !m.halted &&
           !Buffer.from(m.uart.console).includes(Buffer.from(doneMark + "\r\n"))) {
      steps += m.run(10000000, 10000000);
    }
    return { m, console: Buffer.from(m.uart.console).toString("latin1"), steps, work };
  } catch (e) {
    fs.rmSync(work, { recursive: true, force: true });
    throw e;
  }
}

/* ---------------- phase 1: build build/ld816c.x65 on-target ---------------- */
function buildLd816c() {
  const script = [
    "cd /tmp",
    "cpp -x c -o l.i /ld816.c", "echo P$?",
    "cc816 < l.i > l.s", "echo C$?",
    "asm816 < l.s > l.o", "echo A$?",
    "cpp -x asm -D__FAR_CALLS -I /include -o c.s /src/crt0.asm", "echo R$?",
    "asm816 < c.s > c.o", "echo S$?",
    "ld816 c.o l.o /lib/syscallfar.a65 > /o", "echo L$?",
    "echo LBUILDEND", "",
  ];
  const pack = [
    "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65",
    "bin/cpp.x65=build/cpp.x65", "bin/cc816.x65=build/cc816.x65",
    "bin/asm816.x65=build/asm816.x65", "bin/ld816.x65=build/ld816.x65",
    "lib/syscallfar.a65=build/syscallfar.a65",
    "include/syscalls.inc=src/include/syscalls.inc",
    "include/farcalls.inc=src/include/farcalls.inc",
    "src/crt0.asm=src/libc/crt0.asm",
    "/ld816.c=src/applets/ld816.c",
  ];
  const r = boot(pack, script, "LBUILDEND", Number(process.env.MAX_STEPS || 3000000000));
  try {
    const ok = ["P0", "C0", "A0", "R0", "S0", "L0"]
      .every(t => r.console.includes("\r\n" + t + "\r\n")) && !r.m.halted;
    if (!ok) {
      console.error(r.console.slice(-1500));
      throw new Error("ld816c build failed");
    }
    const out = readFile(r.m.ch.sd, "/o");
    fs.writeFileSync(path.join(root, "build/ld816c.x65"), out);
    const t = out.readUInt16LE(10), d = out.readUInt16LE(14), b = out.readUInt16LE(18);
    console.log("built build/ld816c.x65: tlen=" + t + " dlen=" + d + " blen=" + b +
      " total=" + (t + d + b) + " free@C000=" + (49152 - t - d - b));
  } finally {
    fs.rmSync(r.work, { recursive: true, force: true });
  }
}

/* ---------------- fixture builders (wire format per ld816.asm) ---------------- */
function mkobj(o) {
  const text = o.text || Buffer.alloc(0);
  const data = o.data || Buffer.alloc(0);
  const tlen = text.length, dlen = data.length;
  const hdr = Buffer.alloc(26);
  hdr[0] = 1; hdr[2] = 0x6f; hdr[3] = 0x36; hdr[4] = 0x35;
  hdr.writeUInt16LE(o.mode === undefined ? 0x9A00 : o.mode, 6);
  hdr.writeUInt16LE(tlen, 10);
  hdr.writeUInt16LE(dlen, 14);
  hdr.writeUInt16LE(0x0400, 24);
  const parts = [hdr, Buffer.from([0]), text, data];
  const u = o.undefs || [];
  const ub = Buffer.alloc(2); ub.writeUInt16LE(u.length, 0); parts.push(ub);
  for (const n of u) {
    const nb = Buffer.from(n, "latin1");
    parts.push(Buffer.from([nb.length]), nb);
  }
  const tables = [[o.trel || [], false], [o.drel || [], true]];
  for (const [relocs, isData] of tables) {
    let prev = 0;
    for (const [off0, typ, sym] of relocs) {
      const off = off0 + (isData ? tlen : 0);
      let delta = off - prev;
      prev = off;
      if (delta <= 0) throw new Error("reloc delta must be > 0");
      while (delta > 255) {
        parts.push(Buffer.from([255, 0, 0, 0]));
        delta -= 255;
      }
      const r = Buffer.alloc(4);
      r[0] = delta; r[1] = typ; r.writeUInt16LE(sym, 2);
      parts.push(r);
    }
    parts.push(Buffer.from([0]));
  }
  const e = o.exports || [];
  const eb = Buffer.alloc(2); eb.writeUInt16LE(e.length, 0); parts.push(eb);
  for (const [n, seg, off] of e) {
    const nb = Buffer.from(n, "latin1");
    const x = Buffer.alloc(3);
    x[0] = seg; x.writeUInt16LE(off, 1);
    parts.push(Buffer.from([nb.length]), nb, x);
  }
  return Buffer.concat(parts);
}

function mklib(members) {
  const hdr = Buffer.alloc(10);
  hdr.writeUInt16LE(0x3661, 0);
  hdr.writeUInt16LE(0x0235, 2);
  let off = 10;
  const bodies = [];
  const idx = [];
  for (const m of members) {
    const nb = Buffer.from(m.name, "latin1");
    const b = Buffer.alloc(1 + nb.length + 8);
    b[0] = nb.length;
    nb.copy(b, 1);
    b.writeUInt16LE(off & 0xFFFF, 1 + nb.length);
    b.writeUInt16LE((off >>> 16) & 0xFFFF, 3 + nb.length);
    b.writeUInt16LE(m.obj.length & 0xFFFF, 5 + nb.length);
    b.writeUInt16LE((m.obj.length >>> 16) & 0xFFFF, 7 + nb.length);
    idx.push(b);
    bodies.push(m.obj);
    off += m.obj.length;
  }
  hdr.writeUInt32LE(off, 6);
  idx.push(Buffer.from([0]));
  return Buffer.concat([hdr].concat(bodies).concat(idx));
}

/* ---------------- phase 2: differential vs the oracle ---------------- */
const FAR = 0x9E00;   // 0x9A00 | bit10 (far-call tag)

function fixtures(work) {
  const f = {};
  f["m1.o"] = fs.readFileSync(path.join(root, "tests/input/t05ld1.o65"));
  f["m2.o"] = fs.readFileSync(path.join(root, "tests/input/t05ld2.o65"));
  f["mb1.o"] = mkobj({ text: Buffer.from([0xA9, 0x01, 0x00, 0x60]), exports: [["f1", 2, 0]] });
  f["mb2.o"] = mkobj({
    text: Buffer.from([0xA9, 0x00, 0x34, 0x12, 0x00, 0x60, 0x60, 0x60]),
    undefs: ["f1"], trel: [[2, 0x84, 0]], exports: [["f2", 2, 0]],
  });
  f["am.o"] = mkobj({
    text: Buffer.from([0xA9, 0x00, 0x34, 0x12, 0x00, 0x60]),
    undefs: ["libf"], trel: [[2, 0x80, 0]], exports: [["main", 2, 0]],
  });
  f["am2.o"] = mkobj({ text: Buffer.from([0x60]), exports: [["main", 2, 0]] });
  f["am3.o"] = mkobj({
    text: Buffer.from([0xA9, 0x00, 0x34, 0x12, 0x00, 0x60, 0x60, 0x60]),
    undefs: ["libf"], trel: [[2, 0x84, 0]], exports: [["main", 2, 0]],
  });
  f["lib.a"] = mklib([{
    name: "libf",
    obj: mkobj({ text: Buffer.from([0xA9, 0x2A, 0x00, 0x60]), exports: [["libf", 2, 0]] }),
  }]);
  f["f1.o"] = mkobj({
    mode: FAR,
    text: Buffer.from([0xA9, 0x00, 0x34, 0x12, 0x00, 0x60, 0x60, 0x60]),
    trel: [[2, 0x86, 0]], exports: [["main", 2, 0]],
  });
  f["f2.o"] = mkobj({
    mode: FAR,
    text: Buffer.from([0x60, 0x60]),
    data: Buffer.from([0xA9, 0x00, 0x34, 0x12, 0x00, 0x60, 0x60, 0x60]),
    drel: [[2, 0x87, 0]], exports: [["main", 2, 0]],
  });
  f["d1.o"] = mkobj({ text: Buffer.from([0x60]), exports: [["dup", 2, 0]] });
  f["d2.o"] = mkobj({ text: Buffer.from([0x60]), exports: [["dup", 2, 0]] });
  f["u1.o"] = mkobj({
    text: Buffer.from([0xA9, 0x00, 0x34, 0x12, 0x00, 0x60]),
    undefs: ["nope"], trel: [[2, 0x80, 0]], exports: [["main", 2, 0]],
  });
  f["x1.o"] = mkobj({ text: Buffer.from([0x60]), exports: [["x1", 2, 0]] });
  f["x2.o"] = mkobj({
    text: Buffer.from([0xA9, 0x00, 0x34, 0x12, 0x00, 0x60]),
    undefs: ["x1"], trel: [[2, 0x80, 0]], exports: [["main", 2, 0]],
  });
  f["n1.o"] = mkobj({ text: Buffer.from([0x60]), exports: [["main", 2, 0]] });
  f["bm.o"] = mkobj({ mode: 0x8A00, text: Buffer.from([0x60]), exports: [["main", 2, 0]] });
  f["bad.o"] = Buffer.alloc(32, 0x58);
  f["big1.o"] = mkobj({
    text: Buffer.alloc(0xC001), exports: [["_main", 2, 0]],
  });
  f["big2.o"] = mkobj({
    text: Buffer.alloc(0xFFF0), data: Buffer.alloc(0x20), exports: [["_main", 2, 0]],
  });
  const medText = Buffer.alloc(0x1234);
  medText[2] = 0x78; medText[3] = 0x56;
  const medData = Buffer.alloc(0x120);
  medData[1] = 0x9A; medData[2] = 0xBC;
  f["med.o"] = mkobj({
    text: medText, data: medData,
    trel: [[2, 0x82, 0]], drel: [[1, 0x83, 0]],
    exports: [["_main", 2, 0], ["medd", 3, 0]],
  });
  for (const [name, buf] of Object.entries(f)) {
    fs.writeFileSync(path.join(work, name), buf);
  }
  return Object.keys(f);
}

// [num, oracleArgs, portArgs, outA, outB]  (null outputs = no file compare)
const CASES = [
  [1,  "/tmp/m1.o /tmp/m2.o > /tmp/oa01",        "/tmp/m1.o /tmp/m2.o > /tmp/ob01",        "/tmp/oa01", "/tmp/ob01"],
  [2,  "@1 /tmp/mb1.o @2 /tmp/mb2.o > /tmp/oa02", "@1 /tmp/mb1.o @2 /tmp/mb2.o > /tmp/ob02", "/tmp/oa02", "/tmp/ob02"],
  [3,  "/tmp/am.o /tmp/lib.a > /tmp/oa03",       "/tmp/am.o /tmp/lib.a > /tmp/ob03",       "/tmp/oa03", "/tmp/ob03"],
  [4,  "/tmp/am2.o /tmp/lib.a > /tmp/oa04",      "/tmp/am2.o /tmp/lib.a > /tmp/ob04",      "/tmp/oa04", "/tmp/ob04"],
  [5,  "@1 /tmp/am3.o @2 /tmp/lib.a > /tmp/oa05", "@1 /tmp/am3.o @2 /tmp/lib.a > /tmp/ob05", "/tmp/oa05", "/tmp/ob05"],
  [6,  "/tmp/f1.o > /tmp/oa06",                  "/tmp/f1.o > /tmp/ob06",                  "/tmp/oa06", "/tmp/ob06"],
  [7,  "/tmp/f2.o > /tmp/oa07",                  "/tmp/f2.o > /tmp/ob07",                  "/tmp/oa07", "/tmp/ob07"],
  [8,  "/tmp/d1.o /tmp/d2.o > /tmp/oa08",        "/tmp/d1.o /tmp/d2.o > /tmp/ob08",        "/tmp/oa08", "/tmp/ob08"],
  [9,  "/tmp/u1.o > /tmp/oa09",                  "/tmp/u1.o > /tmp/ob09",                  "/tmp/oa09", "/tmp/ob09"],
  [10, "@1 /tmp/x1.o @2 /tmp/x2.o > /tmp/oa10",  "@1 /tmp/x1.o @2 /tmp/x2.o > /tmp/ob10",  "/tmp/oa10", "/tmp/ob10"],
  [11, "/tmp/n1.o /tmp/f1.o > /tmp/oa11",        "/tmp/n1.o /tmp/f1.o > /tmp/ob11",        "/tmp/oa11", "/tmp/ob11"],
  [12, "/tmp/m1.o @1 /tmp/mb1.o > /tmp/oa12",    "/tmp/m1.o @1 /tmp/mb1.o > /tmp/ob12",    "/tmp/oa12", "/tmp/ob12"],
  [13, "/tmp/bm.o > /tmp/oa13",                  "/tmp/bm.o > /tmp/ob13",                  "/tmp/oa13", "/tmp/ob13"],
  [14, "/tmp/bad.o > /tmp/oa14",                 "/tmp/bad.o > /tmp/ob14",                 "/tmp/oa14", "/tmp/ob14"],
  [15, "/tmp/nope.o > /tmp/oa15",                "/tmp/nope.o > /tmp/ob15",                "/tmp/oa15", "/tmp/ob15"],
  [16, "",                                       "",                                       null, null],
  [17, "/tmp/big1.o > /tmp/oa17",                "/tmp/big1.o > /tmp/ob17",                "/tmp/oa17", "/tmp/ob17"],
  [18, "/tmp/big2.o > /tmp/oa18",                "/tmp/big2.o > /tmp/ob18",                "/tmp/oa18", "/tmp/ob18"],
  [19, "/tmp/med.o > /tmp/oa19",                 "/tmp/med.o > /tmp/ob19",                 "/tmp/oa19", "/tmp/ob19"],
];

function runDiff() {
  const range = (process.env.CASES || "").split("-").map(Number);
  const selected = range.length === 2 && range[0]
    ? CASES.filter(c => c[0] >= range[0] && c[0] <= range[1]) : CASES;
  const work = fs.mkdtempSync(path.join(root, "build/diffld-corpus-"));
  let names;
  try {
    names = fixtures(work);
  } catch (e) {
    fs.rmSync(work, { recursive: true, force: true });
    throw e;
  }
  const script = ["cd /tmp"];
  for (const [n, oa, ob] of selected) {
    const p = String(n).padStart(2, "0");
    script.push("echo X" + p);
    script.push(("ld816 " + oa).trim());
    script.push("echo A" + p + "=$?");
    script.push("echo Y" + p);
    script.push(("ld816c " + ob).trim());
    script.push("echo B" + p + "=$?");
    script.push("echo Z" + p);
  }
  script.push("echo ALLDONE", "");
  const pack = [
    "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65",
    "bin/ld816.x65=build/ld816.x65", "bin/ld816c.x65=build/ld816c.x65",
  ];
  for (const name of names) pack.push("tmp/" + name + "=" + path.join(work, name));
  let r;
  try {
    r = boot(pack, script, "ALLDONE", Number(process.env.MAX_STEPS || 30000000000));
  } catch (e) {
    fs.rmSync(work, { recursive: true, force: true });
    throw e;
  }
  try {
    const cons = r.console;
    if (r.m.halted) console.log("WARNING: machine halted");
    if (!cons.includes("ALLDONE")) console.log("WARNING: ALLDONE not reached, steps=" + r.steps);
    const seg = (a, b) => {
      const i = cons.indexOf(a);
      if (i < 0) return null;
      const j = cons.indexOf(b, i + a.length);
      return j < 0 ? null : cons.slice(i + a.length, j);
    };
    const code = (mark) => {
      const i = cons.indexOf(mark);
      if (i < 0) return null;
      const mm = /^(\d+)/.exec(cons.slice(i + mark.length));
      return mm ? parseInt(mm[1], 10) : null;
    };
    const readSD = (p) => { try { return readFile(r.m.ch.sd, p); } catch (e) { return null; } };
    let pass = 0, fail = 0;
    for (const [n, , , outA, outB] of selected) {
      const p = String(n).padStart(2, "0");
      const segA = seg("X" + p + "\r\n", "A" + p + "=");
      const segB = seg("Y" + p + "\r\n", "B" + p + "=");
      const ea = code("A" + p + "="), eb = code("B" + p + "=");
      const problems = [];
      if (segA === null || segB === null) problems.push("markers missing");
      else if (segA !== segB) problems.push("stderr differs: A=" + JSON.stringify(segA) + " B=" + JSON.stringify(segB));
      if (ea !== eb) problems.push("exit differs: A=" + ea + " B=" + eb);
      if (outA !== null) {
        const ba = readSD(outA), bb = readSD(outB);
        if (ba === null || bb === null) {
          if (ba !== bb) problems.push("output presence differs: A=" + (ba === null ? "missing" : "ok") + " B=" + (bb === null ? "missing" : "ok"));
        } else if (!ba.equals(bb)) {
          problems.push("output bytes differ: A=" + ba.length + "B B=" + bb.length + "B" +
            " firstDiff=" + firstDiff(ba, bb));
        }
      }
      if (problems.length === 0) {
        pass++;
        console.log("case " + p + " PASS (exit=" + ea + (outA ? " out=" + readSD(outA).length + "B" : "") + ")");
      } else {
        fail++;
        console.log("case " + p + " FAIL: " + problems.join("; "));
      }
    }
    console.log("diffld: " + pass + " pass, " + fail + " fail, " + selected.length + " cases");
    if (fail > 0) process.exitCode = 1;
  } finally {
    fs.rmSync(r.work, { recursive: true, force: true });
    fs.rmSync(work, { recursive: true, force: true });
  }
}

function firstDiff(a, b) {
  const n = Math.min(a.length, b.length);
  for (let i = 0; i < n; i++) if (a[i] !== b[i]) return i + " (A=" + a[i] + " B=" + b[i] + ")";
  return "length " + a.length + " vs " + b.length;
}

if (!diffOnly) buildLd816c();
if (!buildOnly) runDiff();
