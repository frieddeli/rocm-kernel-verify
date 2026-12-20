"""Parse gfx9 assembly into WIR, the wait-counter contract.

`s_waitcnt` does not exist in LLVM IR. The backend inserts it, in the
`SIInsertWaitcnts` pass, long after the point `llir.py` reads. So the spec
about it reads the other thing the same compiler emits: the ISA.

WIR keeps only what a wait-counter question needs: for each instruction, the
registers it reads, the registers a memory operation will later write, which
counter that operation sits on, and every `s_waitcnt`. Control flow is kept
whole, as a graph, because the answer depends on every path into a use.

If the parser cannot read something exactly, it raises `IsaRefusal`. A
refusal is reported as UNDECIDED. It is never reported as a PASS.

Derived from the design of facebookresearch/lean_kernel_verify (MIT).
"""

from __future__ import annotations

import re
from dataclasses import dataclass, field


class IsaRefusal(Exception):
    def __init__(self, reason: str, where: str | None = None):
        super().__init__(reason)
        self.reason = reason
        self.where = where


# Counters. gfx9 has vmcnt, lgkmcnt and expcnt. This model covers the first
# two, which are the ones that order a load against its use. A wait naming
# expcnt alone is refused rather than read as a wait for nothing. expcnt
# orders a
# *source* register against reuse, a different hazard; see docs/specs.md.
VM, LGKM = "vm", "lgkm"
# gfx10 and gfx11 count a memory operation that writes memory and returns
# nothing in a separate counter, `vscnt`. No register ever waits on it,
# because such an operation fills no register, so the model records the
# operation without letting it advance `vmcnt`. Counting a store in `vmcnt`
# on these targets would make every later wait look stronger than it is.
VS = "vs"

# Classes within lgkmcnt. They matter because lgkm operations of different
# classes may return out of order, so only `lgkmcnt(0)` orders them.
DS, SMEM, FLAT = "ds", "smem", "flat"

# gfx12 counters. `vm` doubles as loadcnt and `vs` as storecnt, because they
# behave the same way; dscnt and kmcnt are new, being the two halves of the
# old shared lgkmcnt.
DSCNT, KMCNT = "dscnt", "kmcnt"

_VMEM_PREFIX = ("global_", "buffer_", "scratch_", "image_", "tbuffer_")
_FLAT_PREFIX = ("flat_",)
_DS_PREFIX = ("ds_",)
_SMEM_PREFIX = ("s_load", "s_store", "s_buffer_load", "s_buffer_store",
                "s_memtime", "s_memrealtime", "s_dcache_", "s_atc_")

# A memory operation that writes a register, rather than memory.
_RETURNS = ("_load", "_read", "_memtime", "_memrealtime")
# One that writes memory and returns nothing, so every operand is read.
_WRITES_ONLY = ("_store", "_write")

_TARGET = re.compile(r'^\s*\.amdgcn_target\s+"[^"]*--(gfx\w+)')

_VSCNT_WAIT = {"s_waitcnt_vscnt"}

# gfx12 gives each counter its own opcode and a single hex operand.
_GFX12_WAITS = {
    "s_wait_loadcnt":  "vm",
    "s_wait_storecnt": "vs",
    "s_wait_dscnt":    "ds",
    "s_wait_kmcnt":    "km",
}
# `s_wait_alu` waits on a register dependency inside the ALU, not on a
# memory counter. It appears throughout gfx12 output and means nothing to
# this model, so it is accounted for and otherwise ignored.
_ALU_WAITS = {"s_wait_alu", "s_wait_depctr", "s_wait_bvhcnt",
              "s_wait_samplecnt", "s_wait_expcnt"}


def _vscnt_count(ins: "Ins") -> int | None:
    """The count in `s_waitcnt_vscnt null, 0x0`, decimal or hex."""
    for tok in reversed(ins.operands):
        t = tok.strip()
        try:
            return int(t, 0)
        except ValueError:
            continue
    return None


_LABEL = re.compile(r"^(\.?[\w.$@]+):\s*(?:;.*)?$")
_WAIT = re.compile(r"\b(vmcnt|lgkmcnt|expcnt)\s*\(\s*(\d+)\s*\)")
_REG_RANGE = re.compile(r"^(v|s|a)\[(\d+):(\d+)\]$")
_REG_ONE = re.compile(r"^(v|s|a)(\d+)$")
# `.loc <file> <line> <col>` is how the assembler carries the line table.
_LOC = re.compile(r"^\.loc\s+(\d+)\s+(\d+)")
_FILE = re.compile(r'^\.file\s+(\d+)\s+(?:"([^"]*)"\s+)?"([^"]*)"')

# Operand tokens that are not registers and carry no hazard.
_NOT_A_REG = {"off", "glc", "slc", "dlc", "gds", "lds", "scc", "exec",
              "exec_lo", "exec_hi", "m0", "null", "vmcnt", "lgkmcnt",
              "expcnt", "idxen", "offen", "tfe", "nv", "a16", "d16",
              "unorm", "da", "r128", "compr", "done", "vm"}

_BRANCH_COND = ("s_cbranch_",)
_BRANCH_UNCOND = ("s_branch",)
_TERMINATES = ("s_endpgm",)
# A branch this model cannot follow. Refuse rather than guess the target.
_INDIRECT = ("s_setpc", "s_swappc", "s_call", "s_rfe")

# Which wait-counter scheme a target uses.
#   gfx9  : vmcnt counts loads and stores; lgkmcnt; expcnt.
#   gfx10 : vmcnt counts loads only; vscnt counts stores; lgkmcnt; expcnt.
#           gfx11 is the same scheme.
#   gfx12 : four separate counters, each with its own opcode:
#           `s_wait_loadcnt` (loads), `s_wait_storecnt` (stores),
#           `s_wait_dscnt` (LDS) and `s_wait_kmcnt` (scalar memory). The old
#           shared `lgkmcnt` is split in two, so a wait on one says nothing
#           about the other. Counts are written in hex.
GFX9, GFX10, GFX12 = "gfx9", "gfx10", "gfx12"


def family_of(target: str) -> str | None:
    """The wait-counter scheme of a `gfxNNN` target, or None if unmodelled.

    Settled by compiling the same kernel for each target and reading the
    wait a fence between two stores produces: gfx906 gives
    `s_waitcnt vmcnt(0)`, gfx1030 and gfx1100 give `s_waitcnt_vscnt null, 0`,
    and gfx1200 gives neither.
    """
    if target.startswith("gfx9"):
        return GFX9
    if target.startswith(("gfx10", "gfx11")):
        return GFX10
    if target.startswith("gfx12"):
        return GFX12
    return None


@dataclass
class Ins:
    op: str
    operands: list[str]
    line: int
    raw: str
    dbg_line: int | None = None


@dataclass
class IsaBlock:
    label: str
    instrs: list[Ins] = field(default_factory=list)
    succs: list[str] = field(default_factory=list)
    # True when the block ends without a terminator, so it falls through.
    falls_through: bool = True


@dataclass
class IsaFunction:
    name: str
    blocks: dict[str, IsaBlock]
    order: list[str]
    source_file: str | None = None
    target: str | None = None
    family: str = GFX9


def _strip_comment(s: str) -> str:
    out, i, n = [], 0, len(s)
    while i < n:
        if s[i] == ";":
            break
        out.append(s[i])
        i += 1
    return "".join(out).rstrip()


def split_operands(text: str) -> list[str]:
    """Split an operand list on top-level commas, keeping `v[8:11]` whole."""
    out, depth, cur = [], 0, []
    for ch in text:
        if ch in "[(":
            depth += 1
        elif ch in "])":
            depth -= 1
        if ch == "," and depth == 0:
            out.append("".join(cur).strip())
            cur = []
            continue
        cur.append(ch)
    last = "".join(cur).strip()
    if last:
        out.append(last)
    return out


def regs_of(tok: str) -> list[str]:
    """The physical registers an operand names, or none."""
    t = tok.strip()
    # Drop a modifier that rides on the operand, such as `offset:16`.
    t = t.split()[0] if t.split() else t
    t = t.rstrip(",")
    # Drop VOP3 modifiers: -v0, |v0|, abs(v0), neg(v0).
    t = t.strip("-|")
    m = re.match(r"^(?:abs|neg|sext)\((.*)\)$", t)
    if m:
        t = m.group(1).strip()
    if t in _NOT_A_REG or t.startswith("vcc"):
        # vcc is a condition register. A memory operation never writes it, so
        # it can never hold a pending load, and it is left out on purpose.
        return []
    m = _REG_RANGE.match(t)
    if m:
        kind, lo, hi = m.group(1), int(m.group(2)), int(m.group(3))
        if hi < lo or hi - lo > 63:
            raise IsaRefusal(f"register range {t!r} is not understood")
        return [f"{kind}{i}" for i in range(lo, hi + 1)]
    m = _REG_ONE.match(t)
    if m:
        return [f"{m.group(1)}{int(m.group(2))}"]
    return []


def classify(op: str, family: str = GFX9) -> tuple[str | None, str | None,
                                                   bool]:
    """(counter, lgkm class, writes a register) for a memory operation.

    Returns `(None, None, False)` when the opcode touches no counter.
    """
    if op.startswith(_FLAT_PREFIX):
        if family == GFX12:
            # On gfx12 the counters are split four ways, so a strict
            # reading would have to name WHICH two, and the pair depends on
            # the pointer's address space: a load takes loadcnt plus
            # dscnt, a store storecnt plus dscnt. An assembly file does not
            # carry that address space, so the pair cannot be chosen.
            # Refused rather than picked; see docs/specs.md.
            raise IsaRefusal(f"flat operation {op!r} on gfx12 is not "
                             "modelled")
        # A flat operation may reach LDS, so it counts on both counters and
        # both have to be waited. This is the STRICT reading of an unknown:
        # LLVM sends the LDS event only for a LOCAL or FLAT operand, and
        # the assembly does not say which the operand was. Strict is safe
        # in the direction that matters, because more counters pending
        # makes a PASS harder to earn and never easier.
        returns = any(k in op for k in _RETURNS) or "_atomic" in op
        return FLAT, FLAT, returns
    if op.startswith(_DS_PREFIX):
        returns = any(k in op for k in _RETURNS) or "_atomic" in op
        # gfx12 gives LDS its own counter, so there is no class to track:
        # two operations in one counter always retire in order.
        if family == GFX12:
            return DSCNT, None, returns
        return LGKM, DS, returns
    if op.startswith(_SMEM_PREFIX):
        returns = any(k in op for k in _RETURNS)
        if family == GFX12:
            return KMCNT, None, returns
        return LGKM, SMEM, returns
    if op.startswith(_VMEM_PREFIX):
        returns = any(k in op for k in _RETURNS) or "_atomic" in op
        # On gfx10 and gfx11 an operation that returns nothing sits in
        # vscnt, so it must not advance vmcnt.
        if family in (GFX10, GFX12) and not returns:
            return VS, None, False
        return VM, None, returns
    return None, None, False


def _is_mem(op: str) -> bool:
    return classify(op)[0] is not None


def target_of(text: str) -> str | None:
    """The `gfxNNN` the assembler recorded, if the file states one."""
    for ln in text.splitlines():
        m = _TARGET.match(ln)
        if m:
            return m.group(1)
        if ln.strip().endswith(":") and not ln.strip().startswith("."):
            break      # the first kernel body; the directive comes before it
    return None


def check_target(text: str) -> str:
    """Refuse any target whose wait counters this model does not describe.

    Three schemes are modelled, and the differences matter. On gfx10 and
    gfx11 a store sits in `vscnt` rather than `vmcnt`; counting it in
    `vmcnt` would make every later wait look as though it covered more than
    it did, and that turns a missing wait into a PASS. On gfx12 the shared
    `lgkmcnt` is split into `dscnt` and `kmcnt`, so a wait on one says
    nothing about the other; treating them as one counter would again pass a
    use that nothing had waited for. A wrong PASS is the one answer this
    tool must never give, so an unknown target is refused.
    """
    t = target_of(text)
    if t is None:
        raise IsaRefusal("the file states no `.amdgcn_target`, so the "
                         "wait-counter model cannot be confirmed")
    if family_of(t) is None:
        raise IsaRefusal(f"target {t} has a wait-counter scheme this model "
                         f"does not describe; gfx9, gfx10, gfx11 and gfx12 "
                         f"are modelled")
    return t


def parse_function(text: str, kernel: str) -> IsaFunction:
    """Parse one kernel's body out of an `.s` file."""
    # Named `tgt`, because `target` is the branch-target variable below.
    tgt = check_target(text)
    family = family_of(tgt) or GFX9
    lines = text.splitlines()
    start = None
    for i, ln in enumerate(lines):
        if ln.strip() == f"{kernel}:" or ln.strip().startswith(f"{kernel}:"):
            start = i + 1
            break
    if start is None:
        raise IsaRefusal(f"the ISA holds no label {kernel!r}")

    files: dict[int, str] = {}
    src_file: str | None = None
    blocks: dict[str, IsaBlock] = {}
    order: list[str] = []
    cur = IsaBlock(label="entry")
    blocks["entry"] = cur
    order.append("entry")
    pending_loc: int | None = None

    i = start
    while i < len(lines):
        raw = lines[i]
        s = _strip_comment(raw).strip()
        i += 1
        if not s:
            continue
        if s.startswith(".Lfunc_end") or s == ".size":
            break

        mf = _FILE.match(s)
        if mf:
            fid, name = int(mf.group(1)), mf.group(3)
            files[fid] = name
            if src_file is None and fid == 0:
                src_file = name
            continue
        ml = _LOC.match(s)
        if ml:
            fid, line = int(ml.group(1)), int(ml.group(2))
            # A line from an inlined header belongs to that header. Only the
            # kernel's own file is carried, as in the LLVM IR frontend.
            # With no `.file` seen yet there is nothing to compare against,
            # so the location is dropped rather than guessed at.
            pending_loc = (line if src_file is not None
                           and files.get(fid) == src_file else None)
            continue
        m = _LABEL.match(s)
        if m:
            label = m.group(1)
            if label.startswith(".Ltmp"):
                # A debug label, not a branch target. It does not break the
                # block.
                continue
            if label not in blocks:
                blocks[label] = IsaBlock(label=label)
                order.append(label)
            if cur.falls_through and cur.label != label:
                cur.succs = [label]
            cur = blocks[label]
            continue

        if s.startswith("."):
            # Any other directive: alignment, cfi, amdhsa metadata. The
            # label test comes first, because a block label starts with a
            # dot too.
            continue

        parts = s.split(None, 1)
        op = parts[0]
        operands = split_operands(parts[1]) if len(parts) > 1 else []
        ins = Ins(op=op, operands=operands, line=i, raw=s,
                  dbg_line=pending_loc)

        if op.startswith(_INDIRECT):
            raise IsaRefusal(f"branch `{op}` cannot be followed", s)

        cur.instrs.append(ins)

        if op.startswith(_TERMINATES):
            cur.succs = []
            cur.falls_through = False
            cur = _fresh(blocks, order, i)
        elif op.startswith(_BRANCH_UNCOND):
            if not operands:
                raise IsaRefusal("branch without a target", s)
            cur.succs = [operands[0]]
            cur.falls_through = False
            cur = _fresh(blocks, order, i)
        elif op.startswith(_BRANCH_COND):
            if not operands:
                raise IsaRefusal("conditional branch without a target", s)
            target = operands[0]
            nxt = _fresh(blocks, order, i)
            cur.succs = [target, nxt.label]
            cur.falls_through = False
            cur = nxt

    fn = IsaFunction(name=kernel, blocks=blocks, order=order,
                     source_file=src_file, target=tgt, family=family)
    _check_targets(fn)
    return fn


def _fresh(blocks: dict[str, IsaBlock], order: list[str], at: int) -> IsaBlock:
    """A block for the instructions after a terminator, until a real label."""
    label = f".Lflow{at}"
    b = IsaBlock(label=label)
    blocks[label] = b
    order.append(label)
    return b


def _check_targets(fn: IsaFunction) -> None:
    for b in fn.blocks.values():
        for t in b.succs:
            if t not in fn.blocks:
                raise IsaRefusal(f"branch to unknown label {t!r}")


def build_wir(fn: IsaFunction) -> dict:
    """Turn a parsed kernel into WIR."""
    refusals: list[dict] = []

    # Drop blocks nothing reaches and that hold nothing, so an empty tail
    # block after `s_endpgm` does not appear in the graph.
    live = [l for l in fn.order
            if fn.blocks[l].instrs or fn.blocks[l].succs]
    if not live:
        raise IsaRefusal("the kernel body is empty")
    index = {l: i for i, l in enumerate(live)}

    reg_index: dict[str, int] = {}

    def rid(name: str) -> int:
        if name not in reg_index:
            reg_index[name] = len(reg_index)
        return reg_index[name]

    site_names: list[str] = []
    seen_at: dict[str, int] = {}
    src = fn.source_file.split("/")[-1] if fn.source_file else None

    def site_of(ins: Ins) -> int:
        if src and ins.dbg_line:
            key = f"{src}:{ins.dbg_line}"
        else:
            key = f"isa:{ins.line}"
        n = seen_at.get(key, 0)
        seen_at[key] = n + 1
        site_names.append(f"{key}#{n}")
        return len(site_names) - 1

    blocks = []
    preds: dict[int, list[int]] = {i: [] for i in range(len(live))}
    n_mem = n_wait = 0
    for label in live:
        blk = fn.blocks[label]
        steps = []
        for ins in blk.instrs:
            if ins.op in _VSCNT_WAIT:
                # Waits on the store counter. No register is ever filled by
                # a store, so nothing in this model waits on it. The step is
                # recorded so the instruction is accounted for, and it
                # changes no state.
                n = _vscnt_count(ins)
                if n is None:
                    refusals.append({"reason": "s_waitcnt_vscnt with no "
                                               "count", "where": ins.raw})
                    continue
                steps.append({"k": "wait", "vm": -1, "lgkm": -1, "ds": -1,
                              "km": -1, "vs": n, "site": site_of(ins)})
                n_wait += 1
                continue
            if fn.family == GFX12 and ins.op in _ALU_WAITS:
                # Not a memory counter. Recorded as a step that changes
                # nothing, so the instruction is accounted for.
                steps.append({"k": "wait", "vm": -1, "lgkm": -1, "ds": -1,
                              "km": -1, "vs": -1, "site": site_of(ins)})
                n_wait += 1
                continue
            if fn.family == GFX12 and ins.op in _GFX12_WAITS:
                n = _vscnt_count(ins)      # one hex operand, same reader
                if n is None:
                    refusals.append({"reason": f"{ins.op} with no count",
                                     "where": ins.raw})
                    continue
                which = _GFX12_WAITS[ins.op]
                step = {"k": "wait", "vm": -1, "lgkm": -1, "ds": -1,
                        "km": -1, "vs": -1, "site": site_of(ins)}
                step[which] = n
                steps.append(step)
                n_wait += 1
                continue
            if fn.family == GFX12 and ins.op.startswith("s_wait"):
                # A form this model does not know, such as a combined
                # `s_wait_loadcnt_dscnt`. Reading it as nothing would be a
                # guess about what it covers, so it is refused.
                refusals.append({"reason": f"unknown gfx12 wait {ins.op!r}",
                                 "where": ins.raw})
                continue
            if ins.op == "s_waitcnt" or ins.op.startswith("s_waitcnt_"):
                found = _WAIT.findall(" ".join(ins.operands))
                if not found:
                    refusals.append({"reason": "s_waitcnt with no counter",
                                     "where": ins.raw})
                    continue
                counts = {k: int(v) for k, v in found}
                # expcnt is not modelled. It orders a write's DATA register
                # against reuse, which is a different hazard from the one
                # P0-5 asks about, so a wait that also names vmcnt or
                # lgkmcnt is read for those and loses nothing. A wait that
                # names expcnt ALONE would become a wait for nothing, which
                # reads as an ordering the model does not have. Refuse it.
                if not ({"vmcnt", "lgkmcnt"} & set(counts)):
                    refusals.append(
                        {"reason": "s_waitcnt on expcnt alone, which this "
                                   "model does not cover",
                         "where": ins.raw})
                    continue
                steps.append({"k": "wait",
                              "vm": counts.get("vmcnt", -1),
                              "lgkm": counts.get("lgkmcnt", -1),
                              "ds": -1, "km": -1, "vs": -1,
                              "site": site_of(ins)})
                n_wait += 1
                continue

            try:
                operand_regs = [regs_of(t) for t in ins.operands]
            except IsaRefusal as r:
                refusals.append({"reason": r.reason, "where": ins.raw})
                continue

            counter, cls, returns = classify(ins.op, fn.family)
            if counter is not None:
                defs: list[str] = []
                uses: list[str] = []
                if returns and operand_regs:
                    defs = operand_regs[0]
                    for rs in operand_regs[1:]:
                        uses.extend(rs)
                else:
                    for rs in operand_regs:
                        uses.extend(rs)
                steps.append({"k": "mem", "counter": counter,
                              "cls": cls or "vmem",
                              "defs": [rid(r) for r in defs],
                              "uses": [rid(r) for r in uses],
                              "site": site_of(ins)})
                n_mem += 1
                continue

            flat = [r for rs in operand_regs for r in rs]
            if not flat:
                continue
            # Every register an ordinary instruction names is read for the
            # purpose of this spec, including the one it writes: overwriting
            # a register that an outstanding load will later land in is the
            # same hazard, and needs the same wait.
            steps.append({"k": "use", "uses": [rid(r) for r in flat],
                          "site": site_of(ins)})

        succs = [index[t] for t in blk.succs if t in index]
        for t in succs:
            preds[t].append(index[label])
        blocks.append({"label": label, "steps": steps, "succs": succs})

    for i, b in enumerate(blocks):
        b["preds"] = preds[i]

    return {
        "wir_version": "0.1",
        "kernel": fn.name,
        "source_file": src,
        "target": fn.target,
        "family": fn.family,
        "nregs": len(reg_index),
        "regs": [name for name, _ in sorted(reg_index.items(),
                                            key=lambda kv: kv[1])],
        "entry": 0,
        "blocks": blocks,
        "sites": site_names,
        "n_mem": n_mem,
        "n_wait": n_wait,
        "refusals": refusals,
    }


def wir_from_text(text: str, kernel: str) -> dict:
    try:
        return build_wir(parse_function(text, kernel))
    except IsaRefusal as r:
        return {
            "wir_version": "0.1", "kernel": kernel, "source_file": None,
            "target": None, "family": None,
            "nregs": 0, "regs": [], "entry": 0, "blocks": [], "sites": [],
            "n_mem": 0, "n_wait": 0,
            "refusals": [{"reason": r.reason, "where": r.where}],
        }
