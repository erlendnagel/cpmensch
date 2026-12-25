"use strict";

function instrumentStackAudit(machine) {
  const minima = Array(32).fill(0xFFFF);
  const originalStep = machine.step.bind(machine);
  let activeSlot = -1;
  machine.step = function () {
    originalStep();
    const cur = this.read16(0x200);
    if (cur % 48 !== 0) return;
    const slot = cur / 48;
    const pcb = 0x300 + cur;
    const dp = 0x2000 + slot * 0x100;
    if (activeSlot !== slot) {
      activeSlot = -1;
      if (this.d === dp && this.pbr === this.read(pcb + 8)) activeSlot = slot;
      else return;
    }
    if (this.s < minima[activeSlot]) minima[activeSlot] = this.s;
  };
  return () => minima.map((sp, slot) => ({
    slot,
    sp,
    base: 0x4000 + slot * 0x200,
    margin: sp === 0xFFFF ? null : sp - (0x4000 + slot * 0x200),
  }));
}

module.exports = { instrumentStackAudit };
