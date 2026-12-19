"""Would interval analysis over the KIR answer roadmap item 1?

Item 1 asks for a verdict over a RANGE of launches rather than the ones a
case file names. This probe runs a non-relational interval analysis over a
KIR the tool itself produced, and reports how tightly each access bounds.

It is a probe, not part of the tool. Nothing imports it and the suite does
not run it. See README.md in this directory for what it established and
what it did not.

    python3 rkv.py extract --case examples/splitk/case.json -o k.json
    python3 docs/probes/range_probe.py k.json --grid 2,2,2 --block 256,1,1 \
        --arg ldd=128 --arg dst_z_stride=16384 --arg M=128 --arg N=128 \
        --arg K=256 --arg kt_per=4
"""
import argparse
import json

TOP = "top"
M64 = (1 << 64) - 1


def clamp(r):
    """Drop a range that has left the 64-bit value space. Wrapping is real,
    and a range that wraps bounds nothing."""
    if r is TOP:
        return TOP
    lo, hi = r
    if lo < 0 or hi > M64 or lo > hi:
        return TOP
    return (lo, hi)


def lift(v, env):
    if "i" in v:
        return (v["i"], v["i"])
    return env.get(v["r"], TOP)


def join(a, b):
    if a is TOP or b is TOP:
        return TOP
    return (min(a[0], b[0]), max(a[1], b[1]))


def binop(kind, a, b):
    """Interval transfer functions. Each one over-approximates, and anything
    not listed gives TOP rather than a guess."""
    if a is TOP or b is TOP:
        return TOP
    al, ah = a
    bl, bh = b
    if kind == "add":
        return clamp((al + bl, ah + bh))
    if kind == "sub":
        return clamp((al - bh, ah - bl))
    if kind == "mul":
        return clamp((al * bl, ah * bh))
    if kind == "shl":
        return clamp((al << bl, ah << bh)) if bl == bh else TOP
    if kind in ("lshr", "ashr"):
        return clamp((al >> bh, ah >> bl)) if bl == bh else TOP
    if kind == "and":
        # A constant mask bounds the result whatever the other side holds.
        if bl == bh:
            return (0, bh)
        if al == ah:
            return (0, ah)
        return (0, min(ah, bh))
    if kind == "or":
        return clamp((max(al, bl), ah + bh))
    if kind == "udiv":
        return (al // bl, ah // bl) if bl == bh and bl > 0 else TOP
    if kind in ("urem", "srem"):
        return (0, bl - 1) if bl == bh and bl > 0 else TOP
    if kind in ("umin", "smin"):
        return clamp((min(al, bl), min(ah, bh)))
    if kind in ("umax", "smax"):
        return clamp((max(al, bl), max(ah, bh)))
    return TOP


def cfg(kir):
    """Successors of each block, and the edges that carry a guard."""
    succ, cond = {}, {}
    for i, blk in enumerate(kir["blocks"]):
        t = blk.get("term") or {}
        if t.get("t") == "br":
            succ[i] = [t["then"], t["else"]]
            cond[i] = (t["c"].get("r"), t["then"], t["else"])
        elif t.get("t") == "jmp":
            succ[i] = [t["b"]]
        else:
            succ[i] = []
    return succ, cond


def comparisons(kir, reg, want_true):
    """The comparisons implied by a predicate register holding `want_true`.

    A kernel guards its edge stores, and the guard does not survive
    compilation as one comparison: `if (r < M && c < N)` becomes a `sel`
    chain feeding a single branch, so a predicate has to be taken apart
    before it says anything.
    """
    defs = kir.setdefault("_defs", {})
    if not defs:
        for blk in kir["blocks"]:
            for st in blk["steps"]:
                if "dst" in st:
                    defs[st["dst"]] = st

    out, seen = [], set()

    def walk(r, truth):
        if r is None or (r, truth) in seen:
            return
        seen.add((r, truth))
        d = defs.get(r)
        if d is None:
            return
        if d["op"] == "icmp":
            out.append((d["kind"], d["a"], d["b"], truth))
        elif d["op"] == "sel" and d["b"].get("i") == 0 and truth:
            # `sel(c, a, 0)` is non-zero only when c holds and a is
            # non-zero, so both sides hold. On the false side either may
            # have failed, and neither can be assumed.
            walk(d["c"].get("r"), True)
            walk(d["a"].get("r"), True)

    walk(reg, want_true)
    return out


def refine(env, facts):
    """Tighten what the comparisons bound. Returns a new environment."""
    out = dict(env)
    for kind, a, b, truth in facts:
        ra = a.get("r")
        if ra is None:
            continue
        av, bv = lift(a, out), lift(b, out)
        if av is TOP or bv is TOP:
            continue
        lo, hi = av
        if kind in ("slt", "ult"):
            hi, lo = (min(hi, bv[1] - 1), lo) if truth else (hi, max(lo, bv[0]))
        elif kind in ("sle", "ule"):
            hi, lo = (min(hi, bv[1]), lo) if truth else (hi, max(lo, bv[0] + 1))
        elif kind in ("sgt", "ugt"):
            lo, hi = (max(lo, bv[0] + 1), hi) if truth else (lo, min(hi, bv[1]))
        elif kind in ("sge", "uge"):
            lo, hi = (max(lo, bv[0]), hi) if truth else (lo, min(hi, bv[1] - 1))
        else:
            continue
        out[ra] = (lo, hi) if lo <= hi else TOP
    return out


def joinEnv(a, b):
    if a is None:
        return dict(b)
    out = {}
    for k in set(a) | set(b):
        if k in a and k in b:
            out[k] = join(a[k], b[k])
        else:
            out[k] = TOP
    return out


def step(kir, blk, env, base, off, addrs, blk_i):
    """Run one block's steps over a copy of the incoming state."""
    env = dict(env)
    base, off = dict(base), dict(off)
    for ph in blk.get("phis", []):
        acc = None
        for arm in ph["arms"]:
            v = lift(arm[1], env)
            acc = v if acc is None else join(acc, v)
        env[ph["dst"]] = acc if acc is not None else TOP
    for s in blk["steps"]:
        op, d, new = s["op"], s.get("dst"), TOP
        if op == "sym":
            new = env.get(("sym", s["sym"]), TOP)
        elif op == "assign":
            new = lift(s["v"], env)
        elif op == "bin":
            new = binop(s["kind"], lift(s["a"], env), lift(s["b"], env))
        elif op == "cast":
            a = lift(s["a"], env)
            if s["kind"] in ("zext", "trunc"):
                new = a
            elif s["kind"] == "sext":
                lim = 1 << (s["frm"] - 1)
                new = a if (a is not TOP and a[1] < lim) else TOP
        elif op == "icmp":
            new = (0, 1)
        elif op == "sel":
            new = join(lift(s["a"], env), lift(s["b"], env))
        elif op == "gep":
            bs = s["base"].get("r")
            idx = lift(s["idx"], env)
            cur = off.get(bs, TOP)
            if bs in base and cur is not TOP and idx is not TOP:
                tot = binop("mul", idx, (s["scale"], s["scale"]))
                tot = binop("add", tot, cur)
                tot = binop("add", tot, (s["off"], s["off"]))
                if tot is not TOP:
                    base[d] = base[bs]
                    off[d] = tot
        elif op in ("store", "load"):
            ptr = s["ptr"].get("r")
            addrs.setdefault(s["site"], []).append(
                (base.get(ptr), off.get(ptr, TOP), s["bytes"]))
            continue
        elif op in ("ldsStore", "ldsLoad", "barrier"):
            continue
        if d is not None:
            env[d] = new
    return env, base, off


def analyse(kir, grid, block, argrange, rounds=200, guards=False):
    # The KIR names the work-item id tx/ty/tz and the WORKGROUP id bx/by/bz.
    # There is no block-dimension symbol. Reading bx as the block dimension
    # is what made the first two runs of this probe meaningless.
    start = {("sym", "tx"): (0, block[0] - 1),
             ("sym", "ty"): (0, block[1] - 1),
             ("sym", "tz"): (0, block[2] - 1),
             ("sym", "bx"): (0, grid[0] - 1),
             ("sym", "by"): (0, grid[1] - 1),
             ("sym", "bz"): (0, grid[2] - 1)}
    base0, off0 = {}, {}
    for i, prm in enumerate(kir["params"]):
        # Key by the register the steps name, not by the position in the
        # parameter list. The two agree today, because the parameters are
        # the first values the frontend numbers, but nothing in the KIR
        # says they must, and a mismatch would read one argument's range
        # as another's.
        reg = int(prm["reg"])
        buf = int(prm["index"])
        if prm["is_ptr"]:
            # A pointer is its own base, at offset zero from itself. The
            # bounds question is about the offset, not the address.
            start[reg] = TOP
            base0[reg] = buf
            off0[reg] = (0, 0)
        else:
            start[reg] = argrange.get(prm["name"], TOP)

    succ, cond = cfg(kir)
    entry = kir.get("entry", 0)
    if not isinstance(entry, int):
        entry = 0

    incoming = {entry: (start, base0, off0)}
    addrs = {}
    work = [entry]
    seen_rounds = 0
    while work and seen_rounds < rounds:
        seen_rounds += 1
        i = work.pop(0)
        if i not in incoming:
            continue
        env_in, b_in, o_in = incoming[i]
        addrs_here = {}
        env, b, o = step(kir, kir["blocks"][i], env_in, b_in, o_in,
                         addrs_here, i)
        for site, got in addrs_here.items():
            addrs.setdefault(site, []).extend(got)
        for s in succ.get(i, []):
            out_env = env
            if guards and i in cond:
                creg, then_b, else_b = cond[i]
                if s == then_b and s != else_b:
                    out_env = refine(env, comparisons(kir, creg, True))
                elif s == else_b and s != then_b:
                    out_env = refine(env, comparisons(kir, creg, False))
            prev = incoming.get(s)
            merged = (joinEnv(prev[0] if prev else None, out_env),
                      {**(prev[1] if prev else {}), **b},
                      {**(prev[2] if prev else {}), **o})
            if prev is None or merged[0] != prev[0] or merged[2] != prev[2]:
                incoming[s] = merged
                if s not in work:
                    work.append(s)
    return addrs


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("kir")
    ap.add_argument("--grid", default="1,1,1")
    ap.add_argument("--block", default="64,1,1")
    ap.add_argument("--arg", action="append", default=[],
                    help="NAME=VALUE, or NAME=LO:HI for a range")
    ap.add_argument("--guards", action="store_true",
                    help="respect the comparisons that guard each block")
    a = ap.parse_args()

    argrange = {}
    for item in a.arg:
        name, _, spec = item.partition("=")
        lo, _, hi = spec.partition(":")
        argrange[name] = (int(lo), int(hi or lo))

    kir = json.load(open(a.kir))
    grid = tuple(int(x) for x in a.grid.split(","))
    blk = tuple(int(x) for x in a.block.split(","))

    found = analyse(kir, grid, blk, argrange, guards=a.guards)
    kinds = {}
    for b in kir["blocks"]:
        for st in b["steps"]:
            if st["op"] in ("store", "load"):
                kinds[st["site"]] = st["op"]

    seen = {}
    for site, got in found.items():
        acc_base, acc_off, by = None, None, 0
        for b, o, w in got:
            by = max(by, w)
            if b is None or o is TOP:
                acc_off = TOP
                acc_base = b
                break
            acc_base = b
            acc_off = o if acc_off is None else join(acc_off, o)
        seen[site] = (acc_base, acc_off, by)

    bounded = [s for s, v in seen.items()
               if v[0] is not None and v[1] is not TOP]
    print(f"{len(seen)} store/load sites, {len(bounded)} bounded")
    unb = [(s, kinds.get(s)) for s in sorted(seen) if s not in bounded]
    if unb:
        print(f"unbounded: {unb}")
    highest = max((seen[s][1][1] + seen[s][2] for s in bounded), default=0)
    print(f"highest offset reached, store width included: {highest}")
    for site in sorted(bounded):
        b, o, by = seen[site]
        print(f"   site {site} ({kinds.get(site)}): "
              f"param {b} offset {o} bytes {by}")


main()
