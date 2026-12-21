"""P0-11: build the named-barrier contract from assembly.

gfx12 named barriers are `s_barrier_init <id>, <count>`,
`s_barrier_signal <id>` and `s_barrier_wait <id>`. The operand may be an
immediate or a register; a register is refused, because a barrier id this
model cannot read is one it cannot match.
"""

from __future__ import annotations

from . import isa
from .isa import IsaRefusal

# The complete gfx12 barrier set, measured by assembling each mnemonic for
# gfx1200 with `llvm-mc`:
#
#   s_barrier_init m0            accepted    id and count in m0
#   s_barrier_join m0            accepted    id in m0
#   s_barrier_signal imm | m0    accepted
#   s_barrier_signal_isfirst     accepted    both operand forms
#   s_barrier_wait imm           accepted
#   s_barrier_leave              accepted    no operand
#   s_get_barrier_state s0, imm  accepted    both operand forms
#   s_barrier                    REJECTED    "not supported on this GPU"
#
# Not one of them takes a phase or a parity. Each names a barrier, and the
# init also a member count. That is why this spec has no phase ledger: the
# hardware has no phase to check.
INIT = "s_barrier_init"
# Signalling, and signalling while learning whether you were first, both
# announce arrival. Which wave was first is used to branch, and this model
# does not follow that branch, but for "set up before use" a signal is a
# signal either way.
SIGNAL = ("s_barrier_signal", "s_barrier_signal_isfirst")
WAIT = ("s_barrier_wait",)
# Membership changes, refused by name. `s_barrier_leave` takes a wave out of
# a barrier and `s_barrier_join` puts one in, so after either the member
# count this model read from the init is no longer the count in force.
# Modelling that needs per-wave membership, which this model does not carry.
MEMBERSHIP = ("s_barrier_join", "s_barrier_leave")
END = ("s_endpgm", "s_endpgm_saved")


# Measured on gfx1200 output, not guessed. Compiling three
# `__builtin_amdgcn_s_barrier_init` calls with counts 2, 64 and 256 gave:
#
#     s_mov_b32 m0, 0x20000      count 2
#     s_mov_b32 m0, 0x400000     count 64
#     s_mov_b32 m0, 0x1000000    count 256
#
# so `m0 = (count << 16) | id`, with the barrier id in the low half. In all
# three the id was 0: the backend assigns the LDS barrier variable a slot,
# and the slot is not the literal a later `s_barrier_signal` takes.
M0_COUNT_SHIFT = 16
M0_ID_MASK = 0xFFFF


def m0_fields(value: int) -> tuple[int, int]:
    """The barrier id and member count packed into an `m0` value."""
    return (value & M0_ID_MASK, value >> M0_COUNT_SHIFT)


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
        # `m0` as last written in this block by an immediate. A block that
        # does not write it starts with None: a value carried in from
        # another block is not established here, and guessing one is how a
        # barrier gets matched to the wrong init.
        m0: int | None = None
        for ins in b.instrs:
            op = ins.op
            site = len(sites)
            if op in ("s_mov_b32", "s_mov_b32_e32") and ins.operands \
                    and ins.operands[0].strip().rstrip(",") == "m0":
                m0 = _imm(ins.operands[1]) if len(ins.operands) > 1 else None
                continue
            if op != INIT and ins.operands \
                    and ins.operands[0].strip().rstrip(",") == "m0":
                # Anything else that writes m0 makes it unreadable again.
                m0 = None
            if op in MEMBERSHIP:
                refusals.append({
                    "reason": f"`{op}` changes which waves a barrier waits "
                              "for, so the member count read from the init "
                              "is no longer the count in force; modelling "
                              "that needs per-wave membership, which this "
                              "model does not carry",
                    "where": f"{op} {', '.join(ins.operands)}".strip()})
                continue
            if op == INIT:
                # The usual shape on real output: one operand, `m0`,
                # with the id and count packed into it.
                if (len(ins.operands) == 1
                        and ins.operands[0].strip().rstrip(",") == "m0"
                        and m0 is not None):
                    bid, cnt = m0_fields(m0)
                    sites.append(f"{op} m0  ; m0 = {m0:#x}, "
                                 f"barrier {bid}, {cnt} member(s)")
                    ids.add(bid)
                    steps.append({"k": "binit", "id": bid, "count": cnt,
                                  "site": site})
                    continue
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
