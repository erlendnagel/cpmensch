#!/usr/bin/env node
"use strict";

const path = require("path");
const { execFileSync } = require("child_process");

const root = path.join(__dirname, "..");
execFileSync("sh", [path.join(root, "tools/host/shim/run_tests.sh")], {
  cwd: root,
  stdio: "inherit",
  env: process.env,
});
console.log("t08shim: PASS (host C applets with ASan/UBSan; no emulator)");
