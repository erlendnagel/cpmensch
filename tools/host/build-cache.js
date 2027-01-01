"use strict";

// Content-hash cache for expensive on-target build artifacts
// (lib/syscall.a65, C applet .x65 files). Each entry is a directory named
// by the sha256 over the input file contents plus extra key strings, so a
// cache hit is only ever returned for byte-identical inputs. The cache is
// purely a transport (local disk, CI cache): correctness comes from the
// content key, never from the cache location.
//
// Cache root defaults to build/cache, which build.sh never cleans.

const crypto = require("crypto");
const fs = require("fs");
const path = require("path");

const ROOT = path.join(__dirname, "..", "..");

function resolveInput(f) {
  return path.isAbsolute(f) ? f : path.join(ROOT, f);
}

function hashInputs(files, extra) {
  const h = crypto.createHash("sha256");
  for (const f of files) {
    h.update("\0" + f + "\0");
    h.update(fs.readFileSync(resolveInput(f)));
  }
  for (const e of extra || []) h.update("\0" + e + "\0");
  return h.digest("hex");
}

function entryDir(key, cacheRoot) {
  return path.join(cacheRoot || path.join(ROOT, "build", "cache"), key);
}

// Returns { name: Buffer } when every requested file is present, else null.
function load(key, names, cacheRoot) {
  const dir = entryDir(key, cacheRoot);
  const out = {};
  for (const n of names) {
    const p = path.join(dir, n);
    if (!fs.existsSync(p)) return null;
    out[n] = fs.readFileSync(p);
  }
  return out;
}

function store(key, files, cacheRoot) {
  const dir = entryDir(key, cacheRoot);
  fs.mkdirSync(dir, { recursive: true });
  for (const [n, data] of Object.entries(files)) {
    fs.writeFileSync(path.join(dir, n), data);
  }
}

module.exports = { hashInputs, load, store, entryDir, ROOT };
