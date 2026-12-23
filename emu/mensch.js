#!/usr/bin/env node
/*
 * mensch.js — CP/Mensch Phase 0 emulator (canvas docs/MENSCH-OS-Board-PCB-Draft.md §26a).
 * Single-file JS emulator, asm6303.js lineage, extended to:
 *   - W65C265S native mode (65816 core, M/X flags, DBR/PBR, native vectors)
 *   - §2 memory map: 1 MB linear SRAM on CS5B, internal 512 B SRAM + IO at
 *     bank 0 low, 39SF010A flash window $008000-$00FFFF (32 KB bank-selected)
 *   - UART0 model at U0_* registers (console)
 *   - CH376S model at CH_DATA/CH_CMD (SD block device, init-level in Phase 0)
 *   - §18 IRQ chain as a poll-order replica (tick > UART0 > CH376)
 * Chip constants are single-sourced from src/include/*.inc (§26b) — this
 * file parses them, never retypes them.
 *
 * CLI: node emu/mensch.js --image src/kernel/boot.bin [--sd build/sd.img]
 *        [--input file] [--max-steps N] [--idle N] [--forever]
 *        [--out file] [--trace]
 *      --sd       SD card image (without it there is no /bin, so no shell)
 *      --idle N   stop after N steps without UART input (0 = never; default:
 *                 same as --max-steps, so the CLI runs to the prompt)
 *      --forever  no step cap (still stops on halt or --idle); with a TTY
 *                 stdin the console is interactive (type at the prompt,
 *                 Ctrl-C quits)
 * Module: const { Machine, loadIncludes } = require("./mensch.js")
 * Machine's optional third argument { rtcSeconds } fixes the boot clock in
 * seconds since 2000-01-01 UTC; otherwise reset samples the host clock.
 */
"use strict";
const fs = require("fs");
const path = require("path");

/* ---------- single-source constants from src/include/*.inc (§26b) ------ */
function loadIncludes(repoRoot) {
  const K = {};
  const dir = path.join(repoRoot, "src", "include");
  for (const f of fs.readdirSync(dir)) {
    if (!f.endsWith(".inc")) continue;
    for (const ln of fs.readFileSync(path.join(dir, f), "utf8").split("\n")) {
      const m = ln.match(/^(\w+)\s*=\s*\$([0-9A-Fa-f]+)/);
      if (m) K[m[1]] = parseInt(m[2], 16);
    }
  }
  return K;
}

/* ---------- device models ------------------------------------------------ */
class UART0 {
  constructor(K) {
    this.K = K;
    this.csr = 0; this.ier = 0;
    this.rxBuf = [];          // injected console input
    this.console = [];        // bytes written to TXD
  }
  get sts() {
    return (this.K.STS_TX_EMPTY) | (this.rxBuf.length ? this.K.STS_RX_READY : 0);
  }
  read(a) {
    const K = this.K;
    if (a === K.U0_STS) return this.sts;
    if (a === K.U0_RXD) return this.rxBuf.length ? this.rxBuf.shift() : 0;
    if (a === K.U0_CSR) return this.csr;
    if (a === K.U0_IER) return this.ier;
    return 0xFF;
  }
  write(a, v) {
    const K = this.K;
    if (a === K.U0_CSR) this.csr = v;
    else if (a === K.U0_IER) this.ier = v;
    else if (a === K.U0_TXD) this.console.push(v & 0xFF);
  }
  inject(bytes) { this.rxBuf.push(...bytes); }
}

class CH376 {
  constructor(K, sdImage) {
    this.K = K;
    this.sd = sdImage || null;   // Uint8Array raw SD image (block I/O target)
    this.status = 0;
    this.intLine = false;     // INT# -> P56 (active low)
    this.awaitArg = null;     // command expecting argument byte(s)
    this.lbaLeft = 0;
    this.lba = 0;
    this.echo = 0;
    this.ioBuf = null;        // sector buffer in flight (read: source, write: dest)
    this.ioIdx = 0;
  }
  readCmd() { const s = this.status; this.status = 0; this.intLine = false; return s; }
  writeCmd(v) {
    const K = this.K;
    if (this.lbaLeft > 0) {                 // LBA u32, low byte first
      this.lba = (this.lba + (v & 0xFF) * (2 ** (8 * (4 - this.lbaLeft)))) >>> 0;
      this.lbaLeft--;
      if (this.lbaLeft === 0) this.lbaReady();
      return;
    }
    if (this.awaitArg !== null) {
      if (this.awaitArg !== 0) this.echo = (~this.awaitArg) & 0xFF;   // arg echo only for CHECK_EXIST
      this.awaitArg = null;
      this.setStatus(K.USB_INT_SUCCESS);
      return;
    }
    switch (v) {
      case K.CMD_CHECK_EXIST: this.awaitArg = 0xAA; break;
      case K.CMD_SET_USB_MODE: this.awaitArg = 0; break;   // mode byte follows on the cmd port
      case K.CMD_DISK_CONNECT: case K.CMD_DISK_MOUNT:
        this.setStatus(K.USB_INT_SUCCESS); break;
      case K.CMD_DISK_READ: this.lba = 0; this.lbaLeft = 4; this.op = "read"; break;
      case K.CMD_DISK_WRITE: this.lba = 0; this.lbaLeft = 4; this.op = "write"; break;
      case K.CMD_RD_USB_DATA0: break;       // data port streams the sector
      case K.CMD_WR_REQ_DATA: break;        // data port receives the sector
      default: this.setStatus(0xFF); break;                    // unknown: error path (§10h)
    }
  }
  lbaReady() {
    const K = this.K;
    if (!this.sd) { this.setStatus(0xFF); return; }
    if (this.op === "read") {
      this.ioBuf = this.sd.subarray(this.lba * 512, this.lba * 512 + 512);
      this.ioIdx = 0;
      this.setStatus(K.USB_INT_DISK_READ);
    } else {
      this.ioBuf = new Uint8Array(512);
      this.ioIdx = 0;
      this.setStatus(K.USB_INT_DISK_WRITE);
    }
  }
  setStatus(s) { this.status = s; this.intLine = true; }
  readData() {
    if (this.op === "read" && this.ioBuf && this.ioIdx < 512) {
      if (++this.ioIdx === 512) this.setStatus(this.K.USB_INT_SUCCESS);
      return this.ioBuf[this.ioIdx - 1];
    }
    return this.echo;
  }
  writeData(v) {
    if (this.op === "write" && this.ioBuf && this.ioIdx < 512) {
      this.ioBuf[this.ioIdx++] = v & 0xFF;
      if (this.ioIdx === 512) {
        this.sd.set(this.ioBuf, this.lba * 512);
        this.setStatus(this.K.USB_INT_SUCCESS);
      }
    }
  }
}

/* ---------- machine: bus + CPU ------------------------------------------ */
const C = 0x01, Z = 0x02, I = 0x04, D = 0x08, XF = 0x10, M = 0x20, V = 0x40, N = 0x80;
const CYCLES_PER_TICK = 36864;   // 3.6864 MHz / 100 Hz (§18: T1 = tick)
const MENSCH_EPOCH_MS = Date.UTC(2000, 0, 1);
const BOOT_TIME = 0x0D08, BOOT_TIME_MAGIC = 0x0D0C;

class Machine {
  constructor(K, sdImage, { rtcSeconds } = {}) {
    this.K = K;
    this.rtcSeconds = rtcSeconds;
    this.mem = new Uint8Array(0x1000000);      // CS5B: $000000-$0FFFFF linear SRAM
    this.iram = new Uint8Array(0x200);         // internal 512 B SRAM, bank 0 $0000-$01FF
    this.flash = new Uint8Array(0x20000);       // 39SF010A 128Kx8
    this.flashPage = 0;                          // 32 KB FA15/FAMS bank selected by the host
    this.uart = new UART0(K);
    this.sdImage = sdImage || null;              // raw SD image backing CH376 (--sd)
    this.ch = new CH376(K, this.sdImage);
    this.cycles = 0;
    this.tickCount = 0;
    this.a = 0; this.x = 0; this.y = 0; this.s = 0x01FF;
    this.d = 0; this.dbr = 0; this.pbr = 0; this.pc = 0; this.p = 0x34; // e=0 native, M=X=1 at reset
    this.halted = false;
    this.irqStack = [];                        // true = hardware-IRQ frame (MAXMASKED excludes ISR time)
    this.onCOP = null;                            // host hook for COP (Phase 1+)
    this.onBRK = null;
    this.irqStat = 0;                             // IRQ_STAT register (canvas 18 replica)
    this.maskedCycles = 0;                        // cycles spent with I=1 (MAXMASKED, 15)
    this.maskedBase = 0;
    this.maxMasked = 0;
  }

  loadFlashPage0(buf) {
    if (buf.length !== 0x8000)
      throw new Error(`loadFlashPage0: expected 32768 bytes, got ${buf.length}`);
    this.flash.set(buf, 0);
  }

  /* ----- bus (§2 map) ----- */
  read(a) {
    a &= 0xFFFFFF;
    const bank = a >> 16, off = a & 0xFFFF;
    if (bank === 0 && off < 0x200) return this.iram[off];
    if (bank === 0 && off >= 0xDF00 && off < 0xDF20) return this.ioRead(off); // internal I/O + CH376 only; rest of the page is flash window (ledger D10)
    if (bank === 0 && off >= 0x8000) return this.flash[(this.flashPage << 15) + (off - 0x8000)];
    if (a < 0x100000) return this.mem[a];
    return 0xFF;                                  // CS6B/CS7B unpopulated: open bus
  }
  write(a, v) {
    a &= 0xFFFFFF; v &= 0xFF;
    const bank = a >> 16, off = a & 0xFFFF;
    if (bank === 0 && off < 0x200) { this.iram[off] = v; return; }
    if (bank === 0 && off >= 0xDF00 && off < 0xDF20) { this.ioWrite(off, v); return; }
    if (bank === 0 && off >= 0x8000) return;      // flash: read-only in emulator
    if (a < 0x100000) { this.mem[a] = v; return; }
  }
  ioRead(off) {
    const K = this.K;
    if (off === K.U0_CSR || off === K.U0_TXD || off === K.U0_RXD || off === K.U0_STS || off === K.U0_IER)
      return this.uart.read(off);
    if (off === K.IRQ_STAT) return this.irqStat;
    if (off === K.CH_CMD) return this.ch.readCmd();
    if (off === K.CH_DATA) return this.ch.readData();
    return 0xFF;
  }
  ioWrite(off, v) {
    const K = this.K;
    if (off === K.U0_CSR || off === K.U0_TXD || off === K.U0_IER) { this.uart.write(off, v); return; }
    if (off === K.CH_CMD) { this.ch.writeCmd(v); return; }
    if (off === K.CH_DATA) { this.ch.writeData(v); return; }
  }
  read16(a) { return this.read(a) | (this.read(a + 1) << 8); }
  read24(a) { return this.read(a) | (this.read(a + 1) << 8) | (this.read(a + 2) << 16); }
  write16(a, v) { this.write(a, v & 0xFF); this.write(a + 1, (v >> 8) & 0xFF); }

  /* ----- CPU helpers ----- */
  fetch8() { const v = this.read((this.pbr << 16) | this.pc); this.pc = (this.pc + 1) & 0xFFFF; return v; }
  fetch16() { const lo = fetch8raw(this); const hi = fetch8raw(this); return lo | (hi << 8); }
  fetch24() { const lo = fetch8raw(this), mid = fetch8raw(this), hi = fetch8raw(this); return lo | (mid << 8) | (hi << 16); }
  getA() { return M & this.p ? this.a & 0xFF : this.a & 0xFFFF; }
  setA(v) { if (M & this.p) { this.a = (this.a & 0xFF00) | (v & 0xFF); } else this.a = v & 0xFFFF; this.setNZ(this.getA(), M & this.p ? 0xFF : 0xFFFF); }
  getXY(reg) { const r = reg === "x" ? this.x : this.y; return (XF & this.p) ? r & 0xFF : r & 0xFFFF; }
  setXY(reg, v) { if (reg === "x") this.x = (XF & this.p) ? (this.x & 0xFF00) | (v & 0xFF) : v & 0xFFFF; else this.y = (XF & this.p) ? (this.y & 0xFF00) | (v & 0xFF) : v & 0xFFFF; this.setNZ(this.getXY(reg), XF & this.p ? 0xFF : 0xFFFF); }
  setNZ(v, mask) { this.p = (this.p & ~(Z | N)) | ((v & mask) === 0 ? Z : 0) | ((v & (mask === 0xFF ? 0x80 : 0x8000)) ? N : 0); }
  push8(v) { this.write(this.s, v & 0xFF); this.s = (this.s - 1) & 0xFFFF; }
  push16(v) { this.push8((v >> 8) & 0xFF); this.push8(v & 0xFF); }
  pull8() { this.s = (this.s + 1) & 0xFFFF; return this.read(this.s); }
  pull16() { const lo = this.pull8(); return lo | (this.pull8() << 8); }
  setC(v) { this.p = v ? (this.p | C) : (this.p & ~C); }
  getC() { return (this.p & C) !== 0; }

  reset() {
    const seconds = this.rtcSeconds ?? Math.floor((Date.now() - MENSCH_EPOCH_MS) / 1000);
    if (!Number.isInteger(seconds) || seconds < 0 || seconds > 0xFFFFFFFF)
      throw new RangeError("RTC time must fit unsigned 32-bit seconds since 2000-01-01 UTC");
    this.write16(BOOT_TIME, seconds & 0xFFFF);
    this.write16(BOOT_TIME + 2, Math.floor(seconds / 0x10000));
    this.write16(BOOT_TIME_MAGIC, 0x6D74);
    this.p |= I;
    this.dbr = 0; this.pbr = 0;
    this.pc = this.read16(this.K.VEC_RESET);
  }
  irq(vector) {                       // native IRQ/COP/BRK entry (§15)
    this.irqStack.push(vector === this.K.VEC_IRQ);
    this.push8(this.pbr); this.push16(this.pc); this.push8(this.p);
    this.p = (this.p | I) & ~D; this.pbr = 0;
    this.pc = this.read16(vector);
  }

  /* ----- addressing modes: return 24-bit effective address ----- */
  ea(mode) {
    switch (mode) {
      case "imm": { const a = (this.pbr << 16) | this.pc; const w = (M & this.p) ? 1 : 2; this.pc = (this.pc + w) & 0xFFFF; return { a, imm: true, w }; }
      case "immX": { const a = (this.pbr << 16) | this.pc; const w = (XF & this.p) ? 1 : 2; this.pc = (this.pc + w) & 0xFFFF; return { a, imm: true, w }; }
      case "dp": return { a: this.d + this.fetch8() };
      case "dpX": return { a: this.d + ((this.fetch8() + this.getXY("x")) & 0xFFFF) };
      case "dpY": return { a: this.d + ((this.fetch8() + this.getXY("y")) & 0xFFFF) };
      case "dpInd": { const p = this.d + this.fetch8(); return { a: (this.dbr << 16) | this.read16(p) }; }
      case "dpIndX": { const p = this.d + ((this.fetch8() + this.getXY("x")) & 0xFFFF); return { a: (this.dbr << 16) | this.read16(p) }; }
      case "dpIndY": { const p = this.d + this.fetch8(); return { a: ((this.dbr << 16) | this.read16(p)) + this.getXY("y") }; }
      case "dpIndL": { const p = this.d + this.fetch8(); return { a: this.read24(p) }; }
      case "dpIndLY": { const p = this.d + this.fetch8(); return { a: this.read24(p) + this.getXY("y") }; }
      case "abs": return { a: (this.dbr << 16) | this.fetch16() };
      case "absX": return { a: ((this.dbr << 16) | this.fetch16()) + this.getXY("x") };
      case "absY": return { a: ((this.dbr << 16) | this.fetch16()) + this.getXY("y") };
      case "long": return { a: this.fetch24() };
      case "longX": return { a: (this.fetch24() + this.getXY("x")) & 0xFFFFFF };
      case "srS": return { a: (this.s + this.fetch8()) & 0xFFFF };
      case "srSIndY": { const p = (this.s + this.fetch8()) & 0xFFFF; return { a: this.read16(p) + this.getXY("y") }; }
    }
    throw new Error("bad mode " + mode);
  }
  load(e, w) {                        // read operand of width w (1/2)
    if (e.imm) return w === 1 ? this.read(e.a) : this.read16(e.a);
    return w === 1 ? this.read(e.a) : this.read16(e.a);
  }
  store(e, v, w) { if (w === 1) this.write(e.a, v & 0xFF); else this.write16(e.a, v & 0xFFFF); }

  alu(op, v) {
    const w = (M & this.p) ? 0xFF : 0xFFFF;
    const a = this.getA();
    if (op === "and") this.setA(a & v);
    else if (op === "ora") this.setA(a | v);
    else if (op === "eor") this.setA(a ^ v);
    else if (op === "bit") this.setNZ(v, w), this.p = (this.p & ~(N | V | Z)) | (v & (w === 0xFF ? 0xC0 : 0xC000)) | (((a & v) & w) === 0 ? Z : 0);
    else if (op === "adc") {
      if (D & this.p) throw new Error("decimal mode unsupported (ledger)");
      const c = this.getC() ? 1 : 0, r = a + v + c;
      this.p = (this.p & ~(V | C)) | (((~(a ^ v) & (a ^ r)) & (w === 0xFF ? 0x80 : 0x8000)) ? V : 0) | (r > w ? C : 0);
      this.setA(r & (w | 1)); this.setNZ(this.getA(), w);
    } else if (op === "sbc") {
      if (D & this.p) throw new Error("decimal mode unsupported (ledger)");
      const c = this.getC() ? 1 : 0, r = a - v - (1 - c);
      this.p = (this.p & ~(V | C)) | (((a ^ v) & (a ^ r) & (w === 0xFF ? 0x80 : 0x8000)) ? V : 0) | (r >= 0 ? C : 0);
      this.setA(r & (w | 1)); this.setNZ(this.getA(), w);
    } else if (op === "cmp") {
      const r = a - v;
      this.p = (this.p & ~C) | (a >= v ? C : 0); this.setNZ(r & (w | 1), w);
    }
  }

  step() {
    if (this.halted) return;
    const op = this.fetch8();
    const wA = (M & this.p) ? 1 : 2, wX = (XF & this.p) ? 1 : 2;
    const pc0 = this.pc;
    const branch = (cond, opc) => { const o = this.fetch8(); if (cond) this.pc = (this.pc + ((o << 24) >> 24)) & 0xFFFF; };
    switch (op) {
      /* --- loads/stores --- */
      case 0xA9: this.setA(this.load(this.ea("imm"), wA)); break;
      case 0xA5: this.setA(this.load(this.ea("dp"), wA)); break;
      case 0xB5: this.setA(this.load(this.ea("dpX"), wA)); break;
      case 0xAD: this.setA(this.load(this.ea("abs"), wA)); break;
      case 0xBD: this.setA(this.load(this.ea("absX"), wA)); break;
      case 0xB9: this.setA(this.load(this.ea("absY"), wA)); break;
      case 0xAF: this.setA(this.load(this.ea("long"), wA)); break;
      case 0xBF: this.setA(this.load(this.ea("longX"), wA)); break;
      case 0xA7: this.setA(this.load(this.ea("dpIndL"), wA)); break;
      case 0xA3: this.setA(this.load(this.ea("srS"), wA)); break;
      case 0xB1: this.setA(this.load(this.ea("dpIndY"), wA)); break;
      case 0xB2: this.setA(this.load(this.ea("dpInd"), wA)); break;
      case 0xB7: this.setA(this.load(this.ea("dpIndLY"), wA)); break;
      case 0xA1: this.setA(this.load(this.ea("dpIndX"), wA)); break;
      case 0xB3: this.setA(this.load(this.ea("srSIndY"), wA)); break;
      case 0xA2: this.setXY("x", this.load(this.ea("immX"), wX)); break;
      case 0xA6: this.setXY("x", this.load(this.ea("dp"), wX)); break;
      case 0xB6: this.setXY("x", this.load(this.ea("dpY"), wX)); break;
      case 0xAE: this.setXY("x", this.load(this.ea("abs"), wX)); break;
      case 0xBE: this.setXY("x", this.load(this.ea("absY"), wX)); break;
      case 0xA0: this.setXY("y", this.load(this.ea("immX"), wX)); break;
      case 0xA4: this.setXY("y", this.load(this.ea("dp"), wX)); break;
      case 0xB4: this.setXY("y", this.load(this.ea("dpX"), wX)); break;
      case 0xAC: this.setXY("y", this.load(this.ea("abs"), wX)); break;
      case 0xBC: this.setXY("y", this.load(this.ea("absX"), wX)); break;
      case 0x85: this.store(this.ea("dp"), this.getA(), wA); break;
      case 0x95: this.store(this.ea("dpX"), this.getA(), wA); break;
      case 0x8D: this.store(this.ea("abs"), this.getA(), wA); break;
      case 0x9D: this.store(this.ea("absX"), this.getA(), wA); break;
      case 0x99: this.store(this.ea("absY"), this.getA(), wA); break;
      case 0x8F: this.store(this.ea("long"), this.getA(), wA); break;
      case 0x9F: this.store(this.ea("longX"), this.getA(), wA); break;
      case 0x91: this.store(this.ea("dpIndY"), this.getA(), wA); break;
      case 0x92: this.store(this.ea("dpInd"), this.getA(), wA); break;
      case 0x97: this.store(this.ea("dpIndLY"), this.getA(), wA); break;
      case 0x81: this.store(this.ea("dpIndX"), this.getA(), wA); break;
      case 0x87: this.store(this.ea("dpIndL"), this.getA(), wA); break;
      case 0x83: this.store(this.ea("srS"), this.getA(), wA); break;
      case 0x86: this.store(this.ea("dp"), this.getXY("x"), wX); break;
      case 0x8E: this.store(this.ea("abs"), this.getXY("x"), wX); break;
      case 0x96: this.store(this.ea("dpY"), this.getXY("x"), wX); break;
      case 0x84: this.store(this.ea("dp"), this.getXY("y"), wX); break;
      case 0x8C: this.store(this.ea("abs"), this.getXY("y"), wX); break;
      case 0x94: this.store(this.ea("dpX"), this.getXY("y"), wX); break;
      /* STZ stores the accumulator width (m), not always one byte */
      case 0x64: this.store(this.ea("dp"), 0, wA); break;
      case 0x9C: this.store(this.ea("abs"), 0, wA); break;
      case 0x74: this.store(this.ea("dpX"), 0, wA); break;
      case 0x9E: this.store(this.ea("absX"), 0, wA); break;
      /* --- logic/arith --- */
      case 0x29: this.alu("and", this.load(this.ea("imm"), wA)); break;
      case 0x25: this.alu("and", this.load(this.ea("dp"), wA)); break;
      case 0x2D: this.alu("and", this.load(this.ea("abs"), wA)); break;
      case 0x35: this.alu("and", this.load(this.ea("dpX"), wA)); break;
      case 0x3D: this.alu("and", this.load(this.ea("absX"), wA)); break;
      case 0x39: this.alu("and", this.load(this.ea("absY"), wA)); break;
      case 0x2F: this.alu("and", this.load(this.ea("long"), wA)); break;
      case 0x31: this.alu("and", this.load(this.ea("dpIndY"), wA)); break;   // ca65 emits $31 for and (dp),y
      case 0x32: this.alu("and", this.load(this.ea("dpInd"), wA)); break;
      case 0x04: { const e = this.ea("dp");  const m = this.load(e, wA); const mask = wA === 1 ? 0xFF : 0xFFFF;
        this.p = (this.p & ~Z) | (((this.getA() & m) & mask) === 0 ? Z : 0); this.store(e, (m | this.getA()) & mask, wA); break; }   // TSB dp
      case 0x0C: { const e = this.ea("abs"); const m = this.load(e, wA); const mask = wA === 1 ? 0xFF : 0xFFFF;
        this.p = (this.p & ~Z) | (((this.getA() & m) & mask) === 0 ? Z : 0); this.store(e, (m | this.getA()) & mask, wA); break; }   // TSB abs
      case 0x14: { const e = this.ea("dp");  const m = this.load(e, wA); const mask = wA === 1 ? 0xFF : 0xFFFF;
        this.p = (this.p & ~Z) | (((this.getA() & m) & mask) === 0 ? Z : 0); this.store(e, (m & ~this.getA()) & mask, wA); break; }   // TRB dp
      case 0x1C: { const e = this.ea("abs"); const m = this.load(e, wA); const mask = wA === 1 ? 0xFF : 0xFFFF;
        this.p = (this.p & ~Z) | (((this.getA() & m) & mask) === 0 ? Z : 0); this.store(e, (m & ~this.getA()) & mask, wA); break; }   // TRB abs
      case 0x09: this.alu("ora", this.load(this.ea("imm"), wA)); break;
      case 0x05: this.alu("ora", this.load(this.ea("dp"), wA)); break;
      case 0x0D: this.alu("ora", this.load(this.ea("abs"), wA)); break;
      case 0x15: this.alu("ora", this.load(this.ea("dpX"), wA)); break;
      case 0x1D: this.alu("ora", this.load(this.ea("absX"), wA)); break;
      case 0x19: this.alu("ora", this.load(this.ea("absY"), wA)); break;
      case 0x0F: this.alu("ora", this.load(this.ea("long"), wA)); break;
      case 0x11: this.alu("ora", this.load(this.ea("dpIndY"), wA)); break;   // ca65 emits $11 for ora (dp),y
      case 0x12: this.alu("ora", this.load(this.ea("dpInd"), wA)); break;
      case 0x49: this.alu("eor", this.load(this.ea("imm"), wA)); break;
      case 0x45: this.alu("eor", this.load(this.ea("dp"), wA)); break;
      case 0x4D: this.alu("eor", this.load(this.ea("abs"), wA)); break;
      case 0x55: this.alu("eor", this.load(this.ea("dpX"), wA)); break;
      case 0x5D: this.alu("eor", this.load(this.ea("absX"), wA)); break;
      case 0x59: this.alu("eor", this.load(this.ea("absY"), wA)); break;
      case 0x4F: this.alu("eor", this.load(this.ea("long"), wA)); break;
      case 0x52: this.alu("eor", this.load(this.ea("dpInd"), wA)); break;
      case 0x89: this.alu("bit", this.load(this.ea("imm"), wA)); break;
      case 0x24: this.alu("bit", this.load(this.ea("dp"), wA)); break;
      case 0x2C: this.alu("bit", this.load(this.ea("abs"), wA)); break;
      case 0x34: this.alu("bit", this.load(this.ea("dpX"), wA)); break;
      case 0x3C: this.alu("bit", this.load(this.ea("absX"), wA)); break;
      case 0x69: this.alu("adc", this.load(this.ea("imm"), wA)); break;
      case 0x65: this.alu("adc", this.load(this.ea("dp"), wA)); break;
      case 0x6D: this.alu("adc", this.load(this.ea("abs"), wA)); break;
      case 0x75: this.alu("adc", this.load(this.ea("dpX"), wA)); break;
      case 0x7D: this.alu("adc", this.load(this.ea("absX"), wA)); break;
      case 0x79: this.alu("adc", this.load(this.ea("absY"), wA)); break;
      case 0x6F: this.alu("adc", this.load(this.ea("long"), wA)); break;
      case 0x72: this.alu("adc", this.load(this.ea("dpInd"), wA)); break;
      case 0xE9: this.alu("sbc", this.load(this.ea("imm"), wA)); break;
      case 0xE5: this.alu("sbc", this.load(this.ea("dp"), wA)); break;
      case 0xED: this.alu("sbc", this.load(this.ea("abs"), wA)); break;
      case 0xF5: this.alu("sbc", this.load(this.ea("dpX"), wA)); break;
      case 0xFD: this.alu("sbc", this.load(this.ea("absX"), wA)); break;
      case 0xF9: this.alu("sbc", this.load(this.ea("absY"), wA)); break;
      case 0xEF: this.alu("sbc", this.load(this.ea("long"), wA)); break;
      case 0xF2: this.alu("sbc", this.load(this.ea("dpInd"), wA)); break;
      case 0xE3: this.alu("sbc", this.load(this.ea("srS"), wA)); break;
      case 0xC9: this.alu("cmp", this.load(this.ea("imm"), wA)); break;
      case 0xC5: this.alu("cmp", this.load(this.ea("dp"), wA)); break;
      case 0xCD: this.alu("cmp", this.load(this.ea("abs"), wA)); break;
      case 0xD5: this.alu("cmp", this.load(this.ea("dpX"), wA)); break;
      case 0xDD: this.alu("cmp", this.load(this.ea("absX"), wA)); break;
      case 0xD9: this.alu("cmp", this.load(this.ea("absY"), wA)); break;
      case 0xD1: this.alu("cmp", this.load(this.ea("dpIndY"), wA)); break;   // cmp (dp),y
      case 0xD2: this.alu("cmp", this.load(this.ea("dpInd"), wA)); break;
      case 0xCF: this.alu("cmp", this.load(this.ea("long"), wA)); break;
      case 0xC3: this.alu("cmp", this.load(this.ea("srS"), wA)); break;
      case 0xE0: { const v = this.load(this.ea("immX"), wX); this.p = (this.p & ~C) | (this.getXY("x") >= v ? C : 0); this.setNZ((this.getXY("x") - v) & 0xFFFF, wX === 1 ? 0xFF : 0xFFFF); break; }
      case 0xE4: { const v = this.load(this.ea("dp"), wX); this.p = (this.p & ~C) | (this.getXY("x") >= v ? C : 0); this.setNZ((this.getXY("x") - v) & 0xFFFF, wX === 1 ? 0xFF : 0xFFFF); break; }
      case 0xEC: { const v = this.load(this.ea("abs"), wX); this.p = (this.p & ~C) | (this.getXY("x") >= v ? C : 0); this.setNZ((this.getXY("x") - v) & 0xFFFF, wX === 1 ? 0xFF : 0xFFFF); break; }
      case 0xC0: { const v = this.load(this.ea("immX"), wX); this.p = (this.p & ~C) | (this.getXY("y") >= v ? C : 0); this.setNZ((this.getXY("y") - v) & 0xFFFF, wX === 1 ? 0xFF : 0xFFFF); break; }
      case 0xC4: { const v = this.load(this.ea("dp"), wX); this.p = (this.p & ~C) | (this.getXY("y") >= v ? C : 0); this.setNZ((this.getXY("y") - v) & 0xFFFF, wX === 1 ? 0xFF : 0xFFFF); break; }
      case 0xCC: { const v = this.load(this.ea("abs"), wX); this.p = (this.p & ~C) | (this.getXY("y") >= v ? C : 0); this.setNZ((this.getXY("y") - v) & 0xFFFF, wX === 1 ? 0xFF : 0xFFFF); break; }
      /* --- inc/dec/shift --- */
      case 0x1A: this.setA((this.getA() + 1)); break;
      case 0x3A: this.setA((this.getA() - 1)); break;
      case 0xE8: this.setXY("x", this.getXY("x") + 1); break;
      case 0xC8: this.setXY("y", this.getXY("y") + 1); break;
      case 0xCA: this.setXY("x", this.getXY("x") - 1); break;
      case 0x88: this.setXY("y", this.getXY("y") - 1); break;
      case 0xE6: { const e = this.ea("dp"); this.store(e, this.load(e, wA) + 1, wA); this.setNZ(this.load(e, wA), wA === 1 ? 0xFF : 0xFFFF); break; }
      case 0xEE: { const e = this.ea("abs"); this.store(e, this.load(e, wA) + 1, wA); this.setNZ(this.load(e, wA), wA === 1 ? 0xFF : 0xFFFF); break; }
      case 0xD6: { const e = this.ea("dpX"); this.store(e, this.load(e, wA) - 1, wA); this.setNZ(this.load(e, wA), wA === 1 ? 0xFF : 0xFFFF); break; }
      case 0xDE: { const e = this.ea("absX"); this.store(e, this.load(e, wA) - 1, wA); this.setNZ(this.load(e, wA), wA === 1 ? 0xFF : 0xFFFF); break; }
      case 0xFE: { const e = this.ea("absX"); this.store(e, this.load(e, wA) + 1, wA); this.setNZ(this.load(e, wA), wA === 1 ? 0xFF : 0xFFFF); break; }
      case 0xC6: { const e = this.ea("dp"); this.store(e, this.load(e, wA) - 1, wA); this.setNZ(this.load(e, wA), wA === 1 ? 0xFF : 0xFFFF); break; }
      case 0xCE: { const e = this.ea("abs"); this.store(e, this.load(e, wA) - 1, wA); this.setNZ(this.load(e, wA), wA === 1 ? 0xFF : 0xFFFF); break; }
      case 0x0A: this.setA(shift(this, "asl", this.getA())); break;
      case 0x4A: this.setA(shift(this, "lsr", this.getA())); break;
      case 0x2A: this.setA(shift(this, "rol", this.getA())); break;
      case 0x6A: this.setA(shift(this, "ror", this.getA())); break;
      case 0x06: { const e = this.ea("dp"); const w = (M & this.p) ? 1 : 2; this.store(e, shift(this, "asl", this.load(e, w)), w); break; }
      case 0x46: { const e = this.ea("dp"); const w = (M & this.p) ? 1 : 2; this.store(e, shift(this, "lsr", this.load(e, w)), w); break; }
      case 0x26: { const e = this.ea("dp"); const w = (M & this.p) ? 1 : 2; this.store(e, shift(this, "rol", this.load(e, w)), w); break; }
      case 0x66: { const e = this.ea("dp"); const w = (M & this.p) ? 1 : 2; this.store(e, shift(this, "ror", this.load(e, w)), w); break; }
      case 0x0E: { const e = this.ea("abs"); const w = (M & this.p) ? 1 : 2; this.store(e, shift(this, "asl", this.load(e, w)), w); break; }
      case 0x4E: { const e = this.ea("abs"); const w = (M & this.p) ? 1 : 2; this.store(e, shift(this, "lsr", this.load(e, w)), w); break; }
      case 0x2E: { const e = this.ea("abs"); const w = (M & this.p) ? 1 : 2; this.store(e, shift(this, "rol", this.load(e, w)), w); break; }
      case 0x6E: { const e = this.ea("abs"); const w = (M & this.p) ? 1 : 2; this.store(e, shift(this, "ror", this.load(e, w)), w); break; }
      /* --- transfers --- */
      case 0xAA: this.setXY("x", this.getA()); break;
      case 0xA8: this.setXY("y", this.getA()); break;
      case 0x8A: this.setA(this.getXY("x")); break;
      case 0x98: this.setA(this.getXY("y")); break;
      case 0xBA: this.setXY("x", this.s); break;
      case 0x9B: this.setXY("y", this.getXY("x")); break;
      case 0xBB: this.setXY("x", this.getXY("y")); break;
      case 0x1B: this.s = this.getA(); break;
      case 0x9A: this.s = this.getXY("x"); break;          // TXS (width per XF)
      case 0x3B: this.setA(this.s); break;
      case 0x5B: this.d = this.getA(); break;
      case 0x7B: this.setA(this.d); break;
      case 0xEB: { const t = this.a & 0xFF; this.a = ((this.a >> 8) & 0xFF) | (t << 8); this.setNZ(this.a & 0xFF, 0xFF); break; }
      case 0xFB: this.p &= ~0x100; this.p |= 0; break;   // XCE: emulator is native-only (e stays 0)
      /* --- stack --- */
      case 0x48: if (M & this.p) this.push8(this.a & 0xFF); else this.push16(this.a & 0xFFFF); break;
      case 0x08: this.push8(this.p); break;
      case 0x8B: this.push8(this.dbr); break;
      case 0x4B: this.push8(this.pbr); break;              // PHK
      case 0x0B: this.push16(this.d); break;
      case 0xDA: if (XF & this.p) this.push8(this.x & 0xFF); else this.push16(this.x & 0xFFFF); break;
      case 0x5A: if (XF & this.p) this.push8(this.y & 0xFF); else this.push16(this.y & 0xFFFF); break;
      case 0x68: this.setA(M & this.p ? this.pull8() : this.pull16()); break;
      case 0x28: this.p = this.pull8() & ~0x100; break;
      case 0xAB: this.dbr = this.pull8(); break;
      case 0x2B: this.d = this.pull16(); break;
      case 0xFA: this.setXY("x", XF & this.p ? this.pull8() : this.pull16()); break;
      case 0x7A: this.setXY("y", XF & this.p ? this.pull8() : this.pull16()); break;
      case 0xF4: this.push16(this.fetch16()); break;
      /* --- jumps/branches --- */
      case 0x4C: this.pc = this.fetch16(); break;
      case 0x5C: { const a = this.fetch24(); this.pbr = a >> 16; this.pc = a & 0xFFFF; break; }
      case 0x6C: { const p = this.fetch16(); this.pc = this.read16(p); break; }
      case 0xDC: { const p = this.fetch16(); this.pc = this.read16((p + this.getXY("x")) & 0xFFFF); break; }
      case 0x20: { const a = this.fetch16(); this.push16(this.pc); this.pc = a; break; }
      case 0x22: { const a = this.fetch24(); this.push8(this.pbr); this.push16(this.pc); this.pbr = a >> 16; this.pc = a & 0xFFFF; break; }
      case 0xFC: { const p = this.fetch16(); this.push16(this.pc); this.pc = this.read16((p + this.getXY("x")) & 0xFFFF); break; }
      case 0x60: this.pc = this.pull16(); break;   // JSR pushes post-operand PC here
      case 0x6B: { const a = this.pull16(); this.pbr = this.pull8(); this.pc = a; break; }
      case 0x40: { this.irqStack.pop(); this.p = this.pull8() & ~0x100; this.pc = this.pull16(); this.pbr = this.pull8(); break; }
      case 0x80: branch(true); break;
      case 0x82: { const o = this.fetch16(); this.pc = (this.pc + o) & 0xFFFF; break; }
      case 0x10: branch(!(this.p & N)); break;
      case 0x30: branch(!!(this.p & N)); break;
      case 0x50: branch(!(this.p & V)); break;
      case 0x70: branch(!!(this.p & V)); break;
      case 0x90: branch(!(this.p & C)); break;
      case 0xB0: branch(!!(this.p & C)); break;
      case 0xD0: branch(!(this.p & Z)); break;
      case 0xF0: branch(!!(this.p & Z)); break;
      /* --- flags/misc --- */
      case 0x18: this.p &= ~C; break;
      case 0x38: this.p |= C; break;
      case 0x58: this.p &= ~I; break;
      case 0x78: this.p |= I; break;
      case 0xB8: this.p &= ~V; break;
      case 0xD8: this.p &= ~D; break;
      case 0xF8: this.p |= D; break;
      case 0xC2: { const v = this.fetch8(); this.p &= ~(v & 0x30) & 0xFF | (this.p & ~0x30); break; }
      case 0xE2: { const v = this.fetch8(); this.p |= v & 0x30; break; }
      case 0xEA: break;
      case 0xCB: this.p |= I; this.halted = true; break;   // WAI
      case 0x00: {                                        // BRK (native vector §15)
        this.fetch8(); this.irq(this.K.VEC_BRK);
        if (this.onBRK) this.onBRK();
        break;
      }
      case 0x02: {                                        // COP -> host hook (§15)
        const sig = this.fetch8(); this.irq(this.K.VEC_COP);
        if (this.onCOP) this.onCOP(sig);
        break;
      }
      case 0x54: case 0x44: {                             // MVN/MVP
        const dst = this.fetch8(), src = this.fetch8();
        const n = (this.a & 0xFFFF) + 1;
        for (let i = 0; i < n; i++) {
          this.write((dst << 16) | ((this.y + i) & 0xFFFF), this.read((src << 16) | ((this.x + i) & 0xFFFF)));
        }
        this.x = (this.x + n) & 0xFFFF; this.y = (this.y + n) & 0xFFFF; this.a = (this.a - n) & 0xFFFF;
        this.dbr = dst;
        break;
      }
      default:
        throw new Error(`unimplemented opcode $${op.toString(16).padStart(2, "0")} at $${((this.pbr << 16) | pc0).toString(16).padStart(6, "0")}`);
    }
    this.cycles += 2;   // rough per-instruction cost; tick math only needs order of magnitude in Phase 0
    const inISR = this.irqStack.length > 0 && this.irqStack[this.irqStack.length - 1];
    if ((this.p & I) && !inISR) {               // MAXMASKED instrumentation (canvas 15):
      this.maskedCycles += 2;                   // task-context masked time only
      if (this.maskedCycles - this.maskedBase > this.maxMasked) this.maxMasked = this.maskedCycles - this.maskedBase;
    } else this.maskedBase = this.maskedCycles;
    this.pollIRQ();
  }

  /* §18 poll-order replica: tick(1) > UART0 RX(2) > CH376(4). IRQ masked = none. */
  pollIRQ() {
    if (this.p & I) return;
    if (this.cycles >= (this.tickCount + 1) * CYCLES_PER_TICK) {
      this.tickCount++;
      this.irqStat = 1;
      this.irq(this.K.VEC_IRQ);
      return;
    }
    if ((this.uart.ier & this.K.IER_RX_EN) && this.uart.rxBuf.length) { this.irqStat = 2; this.irq(this.K.VEC_IRQ); return; }
    if (this.ch.intLine) { this.irqStat = 4; this.irq(this.K.VEC_IRQ); return; }
  }

  run(maxSteps, idleStop) {
    let steps = 0, quiet = 0, lastRx = this.uart.rxBuf.length;
    const idle = idleStop === undefined ? 5000 : idleStop;   // 0 = never idle-stop
    while (steps < maxSteps && !this.halted) {
      this.step();
      steps++;
      if (this.uart.rxBuf.length !== lastRx) { lastRx = this.uart.rxBuf.length; quiet = 0; }
      else if (idle && ++quiet > idle) break;
    }
    return steps;
  }
}
function fetch8raw(m) { return m.fetch8(); }
function shift(m, op, v) {
  const w = (M & m.p) ? 0xFF : 0xFFFF, sign = w === 0xFF ? 0x80 : 0x8000;
  let r;
  if (op === "asl") { r = (v << 1) & w; m.setC(!!(v & sign)); }
  else if (op === "lsr") { r = (v >> 1) & w; m.setC(!!(v & 1)); }
  else if (op === "rol") { r = ((v << 1) | (m.getC() ? 1 : 0)) & w; m.setC(!!(v & sign)); }
  else { r = ((v >> 1) | (m.getC() ? sign : 0)) & w; m.setC(!!(v & 1)); }
  m.setNZ(r, w);
  return r;
}

/* ---------- CLI ---------- */
function main() {
  const args = process.argv.slice(2);
  const opt = {};
  // --key value pairs, but a bare --flag (last arg or followed by another
  // --flag) is boolean true -- the old i+=2 pairing silently dropped a
  // trailing --forever (ledger D56)
  for (let i = 0; i < args.length; i++) {
    if (args[i].slice(0, 2) !== "--") continue;
    const key = args[i].slice(2);
    if (i + 1 < args.length && args[i + 1].slice(0, 2) !== "--") opt[key] = args[++i];
    else opt[key] = true;
  }
  const repoRoot = path.join(__dirname, "..");
  const K = loadIncludes(repoRoot);
  const m = new Machine(K, opt.sd ? new Uint8Array(fs.readFileSync(path.resolve(opt.sd))) : null);
  if (opt.image) m.loadFlashPage0(fs.readFileSync(path.resolve(opt.image)));
  if (opt.input) m.uart.inject(fs.readFileSync(path.resolve(opt.input)));
  m.reset();
  const maxSteps = opt.forever ? Infinity
    : parseInt(typeof opt["max-steps"] === "string" ? opt["max-steps"] : "1000000", 10);
  // default: no idle stop (run to max-steps); --idle N stops after N quiet
  // steps, --idle 0 disables the idle stop explicitly
  const idleStop = opt.idle !== undefined && typeof opt.idle === "string" ? parseInt(opt.idle, 10) : maxSteps;
  if (opt.forever) {
    // Run indefinitely. Step in chunks and yield to the event loop between
    // them (a single run(Infinity) would block the loop: no stdin delivery,
    // no console output until killed). Without --input, a TTY stdin is raw
    // and forwarded to the emulated UART; Ctrl-C (byte 3 in raw mode) quits.
    (async () => {
      const tty = !!process.stdin.isTTY && !opt.input;
      let quit = false;
      if (tty) process.stdin.setRawMode(true);
      if (!opt.input) {
        process.stdin.resume();
        process.stdin.on("data", (d) => {
          for (const b of d) {
            if (tty && b === 3) quit = true;
            else m.uart.inject([b]);
          }
        });
      }
      let steps = 0, flushed = 0;
      while (!m.halted && !quit) {
        steps += m.run(100000, 0);
        if (m.uart.console.length > flushed) {
          process.stdout.write(Buffer.from(m.uart.console.slice(flushed)));
          flushed = m.uart.console.length;
        }
        await new Promise((r) => setImmediate(r));
      }
      if (tty) { process.stdin.setRawMode(false); process.stdin.pause(); }
      if (opt.trace) process.stderr.write(`\n[${steps} steps, halted=${m.halted}]\n`);
    })();
    return;
  }
  const steps = m.run(maxSteps, idleStop);
  const out = Buffer.from(m.uart.console);
  if (opt.out) fs.writeFileSync(path.resolve(opt.out), out);
  else process.stdout.write(out);
  if (opt["dump-sd"] && m.sdImage) fs.writeFileSync(path.resolve(opt["dump-sd"]), Buffer.from(m.sdImage));
  if (opt.trace) process.stderr.write(`\n[${steps} steps, halted=${m.halted}]\n`);
}

if (require.main === module) main();
module.exports = { Machine, loadIncludes, UART0, CH376 };
