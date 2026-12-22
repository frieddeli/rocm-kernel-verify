"""Read a direct-to-LDS load and the wait that retires it, from assembly.

A direct-to-LDS load writes LDS without passing through a register. On gfx9
that is `buffer_load_* ... lds`, and on gfx942 and gfx950 also
`global_load_lds_*`. Both were measured to assemble for gfx906, gfx90a,
gfx942, gfx950 and gfx1030; gfx11 and gfx12 do not take the `lds` form.

The load is tracked by `vmcnt`, not by `lgkmcnt` or `dscnt`, so `s_barrier`
does not wait for it. That is the hazard P0-15 decides, and it is why no
barrier in the kernel can stand in for the wait.

Nothing here is guessed. The LDS address of a landing comes from `m0`, and
an `m0` this module cannot read is a refusal, not an assumption.
"""
from __future__ import annotations

from . import isa


class LandingRefusal(Exception):
    def __init__(self, reason: str, where: str = "") -> None:
        super().__init__(reason)
        self.reason = reason
        self.where = where


# The `lds` modifier turns a vector-memory load into one that writes LDS.
_VMEM_LOAD = ("buffer_load", "global_load", "scratch_load", "tbuffer_load")

# gfx942 and gfx950 spell it in the opcode instead.
_LDS_OPCODE = ("global_load_lds", "buffer_load_lds", "scratch_load_lds")

# How many bytes each width moves. A width this table does not hold is
# refused rather than guessed.
_WIDTH = {
    "dword": 4, "dwordx2": 8, "dwordx3": 12, "dwordx4": 16,
    "ubyte": 1, "sbyte": 1, "ushort": 2, "sshort": 2,
    "b32": 4, "b64": 8, "b96": 12, "b128": 16,
    "u8": 1, "i8": 1, "u16": 2, "i16": 2,
    "b8": 1, "b16": 2,
}


def _width_of(op: str) -> int | None:
    """The bytes an opcode moves, from its suffix."""
    tail = op.rsplit("_", 1)[-1]
    return _WIDTH.get(tail)


def is_landing(ins: isa.Ins) -> bool:
    """A load that writes LDS directly."""
    if ins.op.startswith(_LDS_OPCODE):
        return True
    if not ins.op.startswith(_VMEM_LOAD):
        return False
    # `split_operands` splits on commas, so the address modifiers arrive
    # as one token: `0 offen lds`. The bare word is what counts, not a
    # register whose name merely starts with those letters.
    return any(part == "lds"
               for o in ins.operands for part in o.split())


def is_vmem(ins: isa.Ins) -> bool:
    """Any vector-memory operation, which advances `vmcnt`."""
    return ins.op.startswith(isa._VMEM_PREFIX) or \
        ins.op.startswith(isa._FLAT_PREFIX)


def vm_wait_of(ins: isa.Ins) -> int | None:
    """The `vmcnt` a wait names, or `None` when it names none.

    gfx12 spells the same counter `loadcnt`, and a wait on it retires a
    load exactly as `vmcnt` does.
    """
    if ins.op == "s_waitcnt":
        m = isa._WAIT.findall(ins.raw)
        for name, n in m:
            if name == "vmcnt":
                return int(n)
        return None
    if ins.op in ("s_wait_loadcnt", "s_wait_loadcnt_dscnt"):
        for o in ins.operands:
            o = o.strip()
            try:
                return int(o, 0)
            except ValueError:
                continue
        raise LandingRefusal(
            "a wait on the load counter whose operand cannot be read",
            ins.raw)
    return None


def _imm_of(tok: str) -> int | None:
    tok = tok.strip()
    try:
        return int(tok, 0)
    except ValueError:
        return None


def build(fn: isa.IsaFunction) -> dict:
    """One kernel as P0-15 reads it.

    `m0` is tracked only when an immediate in the same block set it, which
    is the one case this module can read without a value analysis. A
    landing whose `m0` came from anywhere else is refused by name.
    """
    sites: list[str] = []
    blocks: list[dict] = []
    refusals: list[dict] = []
    index = {label: i for i, label in enumerate(fn.order)}

    def site_of(ins: isa.Ins) -> int:
        name = (f"{fn.source_file}:{ins.dbg_line}"
                if fn.source_file and ins.dbg_line else f"asm:{ins.line}")
        sites.append(name)
        return len(sites) - 1

    for label in fn.order:
        b = fn.blocks[label]
        steps: list[dict] = []
        m0: int | None = None
        vregs: dict[str, int] = {}
        for ins in b.instrs:
            # An immediate into m0 or a vector register is the only value
            # this module reads. Anything else clears what it knew.
            if ins.op in ("s_mov_b32", "s_movk_i32") and ins.operands:
                dst = ins.operands[0].strip()
                val = _imm_of(ins.operands[1]) if len(ins.operands) > 1 \
                    else None
                if dst == "m0":
                    m0 = val
                continue
            if ins.op.startswith("v_mov_b32") and len(ins.operands) > 1:
                dst = ins.operands[0].strip()
                val = _imm_of(ins.operands[1])
                if val is None:
                    vregs.pop(dst, None)
                else:
                    vregs[dst] = val
                continue

            if is_landing(ins):
                w = _width_of(ins.op)
                if w is None:
                    refusals.append({
                        "reason": f"a direct-to-LDS load of a width this "
                                  f"model does not hold: `{ins.op}`",
                        "where": ins.raw})
                    continue
                if m0 is None:
                    refusals.append({
                        "reason": "a direct-to-LDS load whose `m0` this "
                                  "model cannot read; it writes LDS at "
                                  "`m0`, and tracking it would take a "
                                  "value analysis this frontend does not "
                                  "have",
                        "where": ins.raw})
                    continue
                steps.append({"kind": "landing",
                              "bytes": list(range(m0, m0 + w)),
                              "site": site_of(ins)})
                continue

            if ins.op.startswith("ds_read") or ins.op.startswith("ds_load"):
                w = _width_of(ins.op)
                addr = ins.operands[1].strip() if len(ins.operands) > 1 \
                    else ""
                base = vregs.get(addr)
                if w is None or base is None:
                    refusals.append({
                        "reason": "an LDS read whose address this model "
                                  "cannot read",
                        "where": ins.raw})
                    continue
                steps.append({"kind": "lread",
                              "bytes": list(range(base, base + w)),
                              "site": site_of(ins)})
                continue

            if ins.op.startswith("ds_write") or ins.op.startswith("ds_store"):
                w = _width_of(ins.op)
                addr = ins.operands[0].strip() if ins.operands else ""
                base = vregs.get(addr)
                if w is None or base is None:
                    refusals.append({
                        "reason": "an LDS write whose address this model "
                                  "cannot read",
                        "where": ins.raw})
                    continue
                steps.append({"kind": "lwrite",
                              "bytes": list(range(base, base + w)),
                              "site": site_of(ins)})
                continue

            n = vm_wait_of(ins)
            if n is not None:
                steps.append({"kind": "lwait", "n": n, "site": site_of(ins)})
                continue
            if ins.op == "s_barrier" or ins.op.startswith("s_barrier_"):
                # Recorded, so the report can say a barrier was there and
                # did not help.
                steps.append({"kind": "lbarrier", "site": site_of(ins)})
                continue
            if is_vmem(ins):
                steps.append({"kind": "vbump", "site": site_of(ins)})
                continue

        blocks.append({
            "steps": steps,
            "succs": [index[s] for s in b.succs if s in index],
            "preds": [],
        })

    for i, b in enumerate(blocks):
        for s in b["succs"]:
            blocks[s]["preds"].append(i)

    top = 0
    for b in blocks:
        for s in b["steps"]:
            for by in s.get("bytes", []):
                top = max(top, by + 1)

    return {
        "kernel": fn.name,
        "target": fn.target,
        "nbytes": top,
        "entry": index.get(fn.order[0], 0) if fn.order else 0,
        "blocks": blocks,
        "sites": sites,
        "gfx12": fn.family == getattr(isa, "GFX12", "gfx12"),
        "refusals": refusals,
    }


def from_text(text: str, kernel: str) -> dict:
    try:
        isa.check_target(text)
        return build(isa.parse_function(text, kernel))
    except (isa.IsaRefusal, LandingRefusal) as r:
        return {"kernel": kernel, "target": None, "nbytes": 0, "entry": 0,
                "blocks": [], "sites": [], "gfx12": False,
                "refusals": [{"reason": r.reason,
                              "where": getattr(r, "where", "")}]}
