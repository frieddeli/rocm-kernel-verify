"""P0-11: build the named-barrier contract from assembly.

gfx12 named barriers are `s_barrier_init <id>, <count>`,
`s_barrier_signal <id>` and `s_barrier_wait <id>`. The operand may be an
immediate or a register; a register is refused, because a barrier id this
model cannot read is one it cannot match.
"""

from __future__ import annotations

from . import isa
from .isa import IsaRefusal

INIT = "s_barrier_init"
SIGNAL = ("s_barrier_signal", "s_barrier_signal_isfirst")
WAIT = ("s_barrier_wait", "s_barrier_leave")
END = ("s_endpgm", "s_endpgm_saved")


def _imm(tok: str) -> int | None:
    """An immediate barrier id, or None if the operand is not one."""
    tok = tok.strip().rstrip(",")
    try:
        return int(tok, 0)
    except ValueError:
        return None


def build_bwir(fn: isa.IsaFunction) -> dict:
    live = [l for l in fn.order
            if fn.blocks[l].instrs or fn.blocks[l].succs]
    if not live:
        raise IsaRefusal("the kernel body is empty")
    index = {l: i for i, l in enumerate(live)}

    sites: list[str] = []
    refusals: list[dict] = []
    ids: set[int] = set()
    blocks = []

    for label in live:
        b = fn.blocks[label]
        steps = []
        for ins in b.instrs:
            op = ins.op
            site = len(sites)
            if op == INIT:
                if len(ins.operands) < 2:
                    # Measured on real gfx1200 output: the compiler
                    # packs the barrier id and the member count into `m0`
                    # and writes `s_barrier_init m0`, so neither is in the
                    # instruction. Matching that init to a signal would
                    # need `m0` tracked through the kernel, and this model
                    # does not track it.
                    refusals.append({
                        "reason": f"`{op}` names neither a barrier id nor a "
                                  "member count; the compiler packs both "
                                  "into `m0`, and matching this init to a "
                                  "signal would need `m0` tracked",
                        "where": f"{op} {', '.join(ins.operands)}"})
                    continue
                bid = _imm(ins.operands[0])
                cnt = _imm(ins.operands[1])
                if bid is None or cnt is None:
                    refusals.append({
                        "reason": f"`{op}` takes its barrier id or count "
                                  "from a register, and a barrier id this "
                                  "model cannot read is one it cannot match",
                        "where": f"{op} {', '.join(ins.operands)}"})
                    continue
                sites.append(f"{op} {', '.join(ins.operands)}")
                ids.add(bid)
                steps.append({"k": "binit", "id": bid, "count": cnt,
                              "site": site})
            elif op in SIGNAL or op in WAIT:
                if not ins.operands:
                    refusals.append({
                        "reason": f"`{op}` names no barrier, so this model "
                                  "cannot tell which one it means",
                        "where": op})
                    continue
                bid = _imm(ins.operands[0])
                if bid is None:
                    refusals.append({
                        "reason": f"`{op}` takes its barrier id from a "
                                  "register, and a barrier id this model "
                                  "cannot read is one it cannot match",
                        "where": f"{op} {', '.join(ins.operands)}"})
                    continue
                sites.append(f"{op} {', '.join(ins.operands)}")
                ids.add(bid)
                steps.append({"k": "bsignal" if op in SIGNAL else "bwait",
                              "id": bid, "site": site})
            elif op in END:
                sites.append(op)
                steps.append({"k": "bend", "site": site})
        blocks.append({
            "steps": steps,
            "succs": [index[s] for s in b.succs if s in index],
            "preds": [],
        })

    for i, b in enumerate(blocks):
        for s in b["succs"]:
            blocks[s]["preds"].append(i)

    if not ids:
        raise IsaRefusal("the kernel uses no named barrier, so there is "
                         "nothing for this spec to decide")

    return {
        "nbar": max(ids) + 1,
        "entry": 0,
        "blocks": blocks,
        "sites": sites,
        "refusals": refusals,
        "ids": sorted(ids),
    }


def bwir_from_text(text: str, kernel: str) -> dict:
    fn = isa.parse_function(text, kernel)
    out = build_bwir(fn)
    out["target"] = isa.target_of(text)
    return out
