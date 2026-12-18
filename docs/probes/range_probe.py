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


def analyse(kir, grid, block, argrange, rounds=60):
    # The KIR names the work-item id tx/ty/tz and the WORKGROUP id bx/by/bz.
    # There is no block-dimension symbol. Reading bx as the block dimension
    # is what made the first two runs of this probe meaningless.
    sym = {"tx": (0, block[0] - 1), "ty": (0, block[1] - 1),
           "tz": (0, block[2] - 1),
           "bx": (0, grid[0] - 1), "by": (0, grid[1] - 1),
           "bz": (0, grid[2] - 1)}

    env, base, off = {}, {}, {}
    for i, prm in enumerate(kir["params"]):
        if prm["is_ptr"]:
            # A pointer is its own base, at offset zero from itself. The
            # bounds question is about the offset, not the address.
            env[i] = TOP
            base[i] = i
            off[i] = (0, 0)
        else:
            env[i] = argrange.get(prm["name"], TOP)

    addrs = []
    for _ in range(rounds):
        changed = False
        for blk in kir["blocks"]:
            for ph in blk.get("phis", []):
                acc = None
                for arm in ph["arms"]:
                    v = lift(arm[1], env)
                    acc = v if acc is None else join(acc, v)
                if env.get(ph["dst"]) != acc:
                    env[ph["dst"]] = acc
                    changed = True
            for s in blk["steps"]:
                op, d, new = s["op"], s.get("dst"), TOP
                if op == "sym":
                    new = sym.get(s["sym"], TOP)
                elif op == "assign":
                    new = lift(s["v"], env)
                elif op == "bin":
                    new = binop(s["kind"], lift(s["a"], env),
                                lift(s["b"], env))
                elif op == "cast":
                    a = lift(s["a"], env)
                    if s["kind"] in ("zext", "trunc"):
                        new = a
                    elif s["kind"] == "sext":
                        # Sound only when the source cannot be negative.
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
                    addrs.append((s["site"], base.get(ptr),
                                  off.get(ptr, TOP), s["bytes"]))
                    continue
                elif op in ("ldsStore", "ldsLoad", "barrier"):
                    continue
                if d is not None and env.get(d) != new:
                    env[d] = new
                    changed = True
        if not changed:
            break
    return addrs


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("kir")
    ap.add_argument("--grid", default="1,1,1")
    ap.add_argument("--block", default="64,1,1")
    ap.add_argument("--arg", action="append", default=[],
                    help="NAME=VALUE, or NAME=LO:HI for a range")
    a = ap.parse_args()

    argrange = {}
    for item in a.arg:
        name, _, spec = item.partition("=")
        lo, _, hi = spec.partition(":")
        argrange[name] = (int(lo), int(hi or lo))

    kir = json.load(open(a.kir))
    grid = tuple(int(x) for x in a.grid.split(","))
    block = tuple(int(x) for x in a.block.split(","))

    seen = {}
    for site, b, o, by in analyse(kir, grid, block, argrange):
        seen[site] = (b, o, by)
    kinds = {}
    for blk in kir["blocks"]:
        for st in blk["steps"]:
            if st["op"] in ("store", "load"):
                kinds[st["site"]] = st["op"]

    bounded = [s for s, v in seen.items() if v[0] is not None and v[1] is not TOP]
    print(f"{len(seen)} store/load sites, {len(bounded)} bounded")
    unbounded = [(s, kinds.get(s)) for s in sorted(seen) if s not in bounded]
    if unbounded:
        print(f"unbounded: {unbounded}")
    highest = max((v[1][1] + v[2] for s, v in seen.items()
                   if s in bounded), default=0)
    print(f"highest offset reached, store width included: {highest}")
    for site in sorted(bounded):
        b, o, by = seen[site]
        print(f"   site {site} ({kinds.get(site)}): "
              f"param {b} offset {o} bytes {by}")


main()
