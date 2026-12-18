"""Slice global stores out of a parsed AMDGPU function into KIR.

For every store to addrspace(1) the slicer produces two expressions:

  * `addr`  -- the byte offset inside a named buffer;
  * `pred`  -- the condition under which the store executes.

Both are closed expressions over the launch symbols (`bx`, `by`, `bz`, `tx`)
and the kernel arguments. If any operand cannot be expressed exactly, the
slicer raises `Refusal`. A refusal is reported as UNDECIDED. It is never
reported as a PASS.

Derived from the design of facebookresearch/lean_kernel_verify (MIT).
"""

from __future__ import annotations

from dataclasses import dataclass

from llir import Block, Function, Instr, int_width


class Refusal(Exception):
    """The slicer cannot translate this construct exactly."""

    def __init__(self, reason: str, where: str = ""):
        super().__init__(f"{reason}" + (f" at {where}" if where else ""))
        self.reason = reason
        self.where = where


# ------------------------------------------------------------------ the CFG


def successors(b: Block) -> list[str]:
    t = b.term
    if t is None or t.op == "ret":
        return []
    if t.op == "switch":
        raise Refusal("switch terminator", t.raw)
    if t.attrs.get("kind") == "jmp":
        return [str(t.attrs["dest"])]
    return [str(t.attrs["then"]), str(t.attrs["else"])]


def _sccs(fn: Function) -> list[set[str]]:
    """Tarjan, iterative, so a deep CFG cannot overflow the stack."""
    index: dict[str, int] = {}
    low: dict[str, int] = {}
    on: dict[str, bool] = {}
    stack: list[str] = []
    out: list[set[str]] = []
    counter = 0

    for root in fn.order:
        if root in index:
            continue
        work: list[tuple[str, int]] = [(root, 0)]
        while work:
            v, pi = work[-1]
            if pi == 0:
                index[v] = low[v] = counter
                counter += 1
                stack.append(v)
                on[v] = True
            succs = successors(fn.blocks[v])
            if pi < len(succs):
                work[-1] = (v, pi + 1)
                w = succs[pi]
                if w not in fn.blocks:
                    continue
                if w not in index:
                    work.append((w, 0))
                elif on.get(w):
                    low[v] = min(low[v], index[w])
            else:
                work.pop()
                if work:
                    p = work[-1][0]
                    low[p] = min(low[p], low[v])
                if low[v] == index[v]:
                    comp = set()
                    while True:
                        w = stack.pop()
                        on[w] = False
                        comp.add(w)
                        if w == v:
                            break
                    out.append(comp)
    return out


def loop_blocks(fn: Function) -> set[str]:
    out: set[str] = set()
    for comp in _sccs(fn):
        if len(comp) > 1:
            out |= comp
        else:
            (v,) = tuple(comp)
            if v in successors(fn.blocks[v]):
                out.add(v)
    return out


def post_dominators(fn: Function) -> dict[str, set[str]]:
    """Iterative post-dominator sets. Exit blocks are those that return."""
    labels = [b for b in fn.order if b in fn.blocks]
    exits = [b for b in labels if not successors(fn.blocks[b])]
    if not exits:
        raise Refusal("function has no return block")
    allset = set(labels)
    pdom = {b: set(allset) for b in labels}
    for e in exits:
        pdom[e] = {e}
    changed = True
    while changed:
        changed = False
        for b in reversed(labels):
            if b in exits:
                continue
            succs = [s for s in successors(fn.blocks[b]) if s in fn.blocks]
            if not succs:
                continue
            new = set(allset)
            for s in succs:
                new &= pdom[s]
            new.add(b)
            if new != pdom[b]:
                pdom[b] = new
                changed = True
    return pdom


def control_deps(fn: Function, target: str,
                 pdom: dict[str, set[str]]) -> list[tuple[str, bool]]:
    """Branches that `target` is control dependent on.

    Returns (block_label, taken_branch_is_then) pairs. The conjunction of those
    branch conditions is the path predicate of `target`.
    """
    deps: list[tuple[str, bool]] = []
    for p, blk in fn.blocks.items():
        t = blk.term
        if t is None or t.op != "br" or t.attrs.get("kind") != "cond":
            continue
        then_l, else_l = str(t.attrs["then"]), str(t.attrs["else"])
        for succ, is_then in ((then_l, True), (else_l, False)):
            if succ not in fn.blocks:
                continue
            # target post-dominates succ, but not p itself
            if target in pdom[succ] and target not in pdom[p]:
                deps.append((p, is_then))
    return deps


# ------------------------------------------------------- expression building

def E(kind: str, **kw) -> dict:
    d = {"k": kind}
    d.update(kw)
    return d


def const(width: int, value: int) -> dict:
    return E("const", w=width, v=int(value))


_ID_SYM = {"bx", "by", "bz", "tx", "ty", "tz"}


@dataclass
class Env:
    fn: Function
    defs: dict[str, Instr]
    param_of: dict[str, int]
    loops: set[str]
    arg_names: dict[int, str]
    ptr_params: set[str]

    def arg_sym(self, reg: str, width: int) -> dict:
        idx = self.param_of[reg]
        name = self.arg_names.get(idx, f"arg{idx}")
        return E("arg", name=name, w=width)


def build_env(fn: Function, arg_names: dict[int, str]) -> Env:
    defs: dict[str, Instr] = {}
    for b in fn.blocks.values():
        for ins in b.instrs:
            if ins.dst:
                defs[ins.dst] = ins
    return Env(fn=fn, defs=defs,
               param_of={p.reg: p.idx for p in fn.params},
               loops=loop_blocks(fn), arg_names=arg_names,
               ptr_params={p.reg for p in fn.params if p.ty == "ptr"})


def _literal(tok: str, width: int) -> dict | None:
    t = tok.strip()
    if t in ("true",):
        return const(1, 1)
    if t in ("false",):
        return const(1, 0)
    if t in ("null",):
        return const(width, 0)
    if t in ("poison", "undef"):
        raise Refusal(f"operand is {t}")
    try:
        return const(width, int(t, 0))
    except ValueError:
        return None


def value(env: Env, tok: str, width: int, depth: int = 0) -> dict:
    """Translate one SSA operand into a KIR expression."""
    if depth > 256:
        raise Refusal("expression nested deeper than 256")
    lit = _literal(tok, width)
    if lit is not None:
        return lit
    if not tok.startswith("%"):
        raise Refusal(f"operand {tok!r} is not a register or a literal")
    if tok in env.param_of:
        if tok in env.ptr_params:
            raise Refusal(
                f"pointer argument {tok} is used as an integer")
        return env.arg_sym(tok, width)
    ins = env.defs.get(tok)
    if ins is None:
        raise Refusal(f"no definition for {tok}")
    if ins.block in env.loops:
        raise Refusal(f"value is computed inside a loop ({ins.op})", ins.raw)

    op = ins.op
    if op == "id":
        return E("sym", name=ins.attrs["which"], w=32)
    if op == "copy":
        return value(env, ins.args[0], width, depth + 1)
    if op == "bin":
        w = int(ins.attrs.get("width") or width)
        return E("bin", op=ins.attrs["kind"], w=w,
                 a=value(env, ins.args[0], w, depth + 1),
                 b=value(env, ins.args[1], w, depth + 1))
    if op == "cast":
        return E("cast", op=ins.attrs["kind"],
                 frm=int(ins.attrs["from"]), w=int(ins.attrs["to"]),
                 a=value(env, ins.args[0], int(ins.attrs["from"]), depth + 1))
    if op == "icmp":
        w = int(ins.attrs["width"])
        pred = str(ins.attrs["pred"])
        if pred == "samesign":  # `icmp samesign ult` keeps the real predicate
            raise Refusal("icmp samesign without a predicate", ins.raw)
        return E("icmp", op=pred, w=w,
                 a=value(env, ins.args[0], w, depth + 1),
                 b=value(env, ins.args[1], w, depth + 1))
    if op == "select":
        w = int(ins.attrs.get("width") or width)
        return E("select", w=w,
                 c=value(env, ins.args[0], 1, depth + 1),
                 a=value(env, ins.args[1], w, depth + 1),
                 b=value(env, ins.args[2], w, depth + 1))
    if op == "phi":
        raise Refusal("address or predicate depends on a phi node", ins.raw)
    if op == "load":
        raise Refusal("address or predicate depends on a memory load", ins.raw)
    if op == "gep":
        raise Refusal("pointer used as an integer", ins.raw)
    raise Refusal(f"unsupported instruction `{op}`", ins.raw)


def address(env: Env, tok: str, depth: int = 0) -> tuple[str, dict]:
    """Resolve a pointer to (buffer name, byte-offset expression)."""
    if depth > 64:
        raise Refusal("pointer chain longer than 64")
    if tok in env.param_of:
        idx = env.param_of[tok]
        return env.arg_names.get(idx, f"arg{idx}"), const(64, 0)
    ins = env.defs.get(tok)
    if ins is None:
        raise Refusal(f"no definition for pointer {tok}")
    if ins.op == "copy":
        return address(env, ins.args[0], depth + 1)
    if ins.op != "gep":
        raise Refusal(f"pointer comes from `{ins.op}`", ins.raw)
    if ins.block in env.loops:
        raise Refusal("pointer is computed inside a loop", ins.raw)

    base, off = address(env, ins.args[0], depth + 1)
    iw = int(ins.attrs["index_width"])
    idx = value(env, ins.args[1], iw)
    if iw != 64:
        idx = E("cast", op="sext", frm=iw, w=64, a=idx)
    scale = int(ins.attrs["elem_bytes"])
    term = E("bin", op="mul", w=64, a=idx, b=const(64, scale))
    off = E("bin", op="add", w=64, a=off, b=term)
    if "base_const" in ins.attrs:
        off = E("bin", op="add", w=64, a=off,
                b=const(64, int(ins.attrs["base_const"])))
    return base, off


def predicate(env: Env, blk: str, pdom: dict[str, set[str]]) -> dict:
    deps = control_deps(env.fn, blk, pdom)
    out: dict | None = None
    for p, is_then in deps:
        if p in env.loops:
            raise Refusal(f"store is guarded by a branch inside a loop ({p})")
        t = env.fn.blocks[p].term
        cond = value(env, t.args[0], 1)
        if not is_then:
            cond = E("not1", a=cond)
        out = cond if out is None else E("and1", a=out, b=cond)
    return out if out is not None else const(1, 1)


# ------------------------------------------------------------------- public


def slice_stores(fn: Function, arg_names: dict[int, str],
                 addrspace: int = 1) -> dict:
    """Return the KIR for every store to `addrspace` in `fn`."""
    env = build_env(fn, arg_names)
    pdom = post_dominators(fn)
    sites, refusals = [], []
    src = fn.source_file.split("/")[-1] if fn.source_file else None
    seen_at: dict[str, int] = {}
    for label in fn.order:
        blk = fn.blocks.get(label)
        if blk is None:
            continue
        for ins in blk.instrs:
            if ins.op != "store" or ins.attrs.get("addrspace") != addrspace:
                continue
            try:
                if label in env.loops:
                    raise Refusal("store is inside a loop", ins.raw)
                buf, off = address(env, ins.args[1])
                sline = fn.line_of(ins)
                if src and sline:
                    key = f"{src}:{sline}"
                    n = seen_at.get(key, 0)
                    seen_at[key] = n + 1
                    sid = f"{key}#{n}"
                else:
                    sid = f"ir:{ins.line}"
                sites.append({
                    "id": sid,
                    "src_file": src,
                    "src_line": sline,
                    "ir_line": ins.line,
                    "bytes": int(ins.attrs["bytes"]),
                    "buffer": buf,
                    "addr": off,
                    "pred": predicate(env, label, pdom),
                })
            except Refusal as r:
                sline = fn.line_of(ins)
                refusals.append({"id": (f"{src}:{sline}" if src and sline
                                        else f"ir:{ins.line}"),
                                 "src_file": src, "src_line": sline,
                                 "ir_line": ins.line,
                                 "reason": r.reason, "where": r.where})
    return {"sites": sites, "refusals": refusals}
