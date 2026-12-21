"""P0-12: build the matrix-accumulator contract from assembly.

A `v_mfma_*` writes its accumulator over many cycles, and the hardware does
not interlock every case. The ISA requires wait states between the
instruction and the next read or write of its destination, and a register
dependency does not supply them.

Every number below was measured. One matrix instruction followed by an
immediate read of its destination was compiled for sixteen shapes on gfx90a,
gfx942 and gfx950, and the wait states the compiler inserted before the read
are the gap the hazard needs. `s_nop n` supplies `n + 1` of them.

A (target, shape) pair that was not measured is refused. Guessing a gap
would let a kernel pass on a number nobody checked.
"""

from __future__ import annotations

from . import isa
from .isa import IsaRefusal

# Measured: wait states required between a matrix instruction and the next
# read or write of its destination. Read off compiled output, per target.
NEED = {
    "gfx90a": {
        "f32_32x32x8f16": 19, "f32_16x16x16f16": 11,
        "f32_32x32x4f16": 19, "f32_16x16x4f16": 11,
        "f32_4x4x4f16": 5,
        "f32_32x32x1f32": 19, "f32_16x16x1f32": 11,
        "f32_16x16x4f32": 11, "f32_32x32x2f32": 19, "f32_4x4x1f32": 5,
        "i32_32x32x8i8": 19, "i32_16x16x16i8": 11,
        "f32_32x32x4bf16_1k": 19, "f32_16x16x16bf16_1k": 11,
        "f32_32x32x8bf16_1k": 19, "f32_16x16x4bf16_1k": 11,
    },
    "gfx942": {
        "f32_32x32x8_f16": 11, "f32_16x16x16_f16": 7,
        "f32_32x32x4_f16": 19, "f32_16x16x4_f16": 11,
        "f32_4x4x4_f16": 5,
        "f32_32x32x1_2b_f32": 18, "f32_16x16x1_4b_f32": 10,
        "f32_16x16x4_f32": 10, "f32_32x32x2_f32": 18, "f32_4x4x1_16b_f32": 4,
        "f32_32x32x4_2b_bf16": 19, "f32_16x16x16_bf16": 7,
        "f32_32x32x8_bf16": 11, "f32_16x16x4_4b_bf16": 11,
    },
    "gfx950": {
        "f32_32x32x8_f16": 12, "f32_16x16x16_f16": 8,
        "f32_32x32x4_f16": 20, "f32_16x16x4_f16": 12,
        "f32_4x4x4_f16": 5,
        "f32_32x32x1_2b_f32": 18, "f32_16x16x1_4b_f32": 10,
        "f32_16x16x4_f32": 10, "f32_32x32x2_f32": 18, "f32_4x4x1_16b_f32": 4,
        "f32_32x32x4_2b_bf16": 20, "f32_16x16x16_bf16": 8,
        "f32_32x32x8_bf16": 12, "f32_16x16x4_4b_bf16": 12,
    },
}

MFMA_PREFIX = "v_mfma_"
NOP = "s_nop"


def shape_of(op: str) -> str:
    """The shape part of a `v_mfma_*` mnemonic."""
    base = op
    for suffix in ("_e64", "_vgprcd_e64", "_e64_dpp"):
        if base.endswith(suffix):
            base = base[: -len(suffix)]
    return base[len(MFMA_PREFIX):] if base.startswith(MFMA_PREFIX) else base


def _nop_count(ins: isa.Ins) -> int | None:
    """Wait states an `s_nop` supplies, or None if the operand is unreadable."""
    if not ins.operands:
        return 1
    try:
        return int(ins.operands[0].strip().rstrip(","), 0) + 1
    except ValueError:
        return None


def build_mwir(fn: isa.IsaFunction, target: str | None) -> dict:
    live = [l for l in fn.order
            if fn.blocks[l].instrs or fn.blocks[l].succs]
    if not live:
        raise IsaRefusal("the kernel body is empty")

    table = NEED.get(target or "")
    names: list[str] = []
    sites: list[str] = []
    refusals: list[dict] = []
    blocks = []
    nmfma = 0

    def reg_index(name: str) -> int:
        if name not in names:
            names.append(name)
        return names.index(name)

    for label in live:
        steps = []
        instrs = list(fn.blocks[label].instrs)
        for i, ins in enumerate(instrs):
            op = ins.op
            text = f"{op} {', '.join(ins.operands)}".strip()
            site = len(sites)
            base = op.split("_e64")[0] if "_e64" in op else op
            if base.startswith(MFMA_PREFIX):
                nmfma += 1
                shape = shape_of(op)
                if table is None:
                    refusals.append({
                        "reason": f"target {target} has no measured wait-state "
                                  "table, and guessing a gap would let a "
                                  "kernel pass on a number nobody checked",
                        "where": text})
                    continue
                if shape not in table:
                    refusals.append({
                        "reason": f"shape `{shape}` was not measured on "
                                  f"{target}; the gap it needs is unknown, "
                                  "and this spec refuses rather than guess",
                        "where": text})
                    continue
                if not ins.operands:
                    refusals.append({
                        "reason": f"`{op}` names no destination",
                        "where": text})
                    continue
                defs = [reg_index(r) for r in isa.regs_of(ins.operands[0])]
                # The accumulator is the third source. A later matrix
                # instruction that takes these registers as ITS accumulator
                # is the forwarding case, which the hardware allows with a
                # much smaller gap. It is refused rather than modelled:
                # reporting the table's gap there would be a fault that is
                # not one, and modelling it wrongly would be worse.
                acc = (isa.regs_of(ins.operands[3])
                       if len(ins.operands) > 3 else [])
                uses: list[int] = []
                for operand in ins.operands[1:]:
                    uses += [reg_index(r) for r in isa.regs_of(operand)]
                forwarded = False
                for later in instrs[i + 1:]:
                    lbase = later.op.split("_e64")[0]
                    touched = set()
                    for operand in later.operands:
                        touched |= set(isa.regs_of(operand))
                    if not (touched & set(isa.regs_of(ins.operands[0]))):
                        continue
                    if (lbase.startswith(MFMA_PREFIX)
                            and len(later.operands) > 3
                            and set(isa.regs_of(later.operands[3]))
                            & set(isa.regs_of(ins.operands[0]))):
                        forwarded = True
                    break
                if forwarded:
                    refusals.append({
                        "reason": "this matrix instruction's accumulator "
                                  "feeds straight into another one, which "
                                  "the hardware forwards with a smaller gap "
                                  "than a plain read needs; that gap was not "
                                  "measured, so this spec refuses",
                        "where": text})
                    continue
                sites.append(text)
                steps.append({"k": "mfma", "defs": defs, "uses": uses,
                              "need": table[shape], "site": site,
                              "acc": [reg_index(r) for r in acc]})
            elif op == NOP:
                n = _nop_count(ins)
                if n is None:
                    refusals.append({
                        "reason": "`s_nop` takes an operand this model "
                                  "cannot read, so the wait states it "
                                  "supplies are unknown",
                        "where": text})
                    continue
                sites.append(text)
                steps.append({"k": "gap", "n": n - 1, "site": site})
            else:
                sites.append(text)
                d = (isa.regs_of(ins.operands[0]) if ins.operands else [])
                u: list[str] = []
                for operand in ins.operands[1:]:
                    u += isa.regs_of(operand)
                steps.append({"k": "other",
                              "defs": [reg_index(r) for r in d],
                              "uses": [reg_index(r) for r in u],
                              "site": site})
        sites.append(f"end of block {label}")
        steps.append({"k": "leave", "site": len(sites) - 1})
        blocks.append({"steps": steps})

    if nmfma == 0:
        raise IsaRefusal("the kernel runs no matrix instruction, so there "
                         "is nothing for this spec to decide")

    return {"nregs": len(names), "blocks": blocks, "sites": sites,
            "regs": names, "refusals": refusals, "nmfma": nmfma,
            "target": target}


def mwir_from_text(text: str, kernel: str) -> dict:
    fn = isa.parse_function(text, kernel)
    return build_mwir(fn, isa.target_of(text))
