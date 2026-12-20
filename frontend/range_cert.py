"""Build a range certificate for a kernel, for P0-7 to check.

The Lean checker `checkKernelAt` takes a certificate and says whether it
holds. Nothing produced one, so P0-7 could not be asked about a real
kernel. This module produces one.

The division of labour matters. This module only *proposes* a
certificate. Lean alone decides whether it holds, by `native_decide` on
`checkKernelAt`. So a mistake here cannot turn into a wrong PASS: a
proposal Lean rejects reads as UNDECIDED, which is the analysis declining
to answer. A `false` from P0-7 is never a counterexample. Finding a real
out-of-bounds access is P0-1's job, which runs the kernel.

The analysis is a forward interval walk over the blocks. KIR is in static
single assignment form, so applying a block's steps in order gives one
environment that is correct for every step at once, which is the shape
`checkStepFull` wants.
"""

TOP = None
MAX64 = 1 << 64


class _Bot:
    """No claim yet, which is not the same as `None`.

    `None` is the top of the lattice: it permits anything. A loop phi
    that joins its own back edge starts from whatever the join gives it,
    so starting at top leaves it at top for ever. Starting at bottom lets
    it descend to the loop's real bound.
    """

    def __repr__(self):
        return "BOT"


BOT = _Bot()


def _meet(a, b):
    """The tighter of two claims."""
    if a is None:
        return b
    if b is None:
        return a
    return (max(a[0], b[0]), min(a[1], b[1]))


def _join(a, b):
    """The looser of two claims, for a block with several entries."""
    if a is BOT:
        return b
    if b is BOT:
        return a
    if a is None or b is None:
        return None
    return (min(a[0], b[0]), max(a[1], b[1]))


def _add(w, a, b):
    if a is None or b is None:
        return None
    if not (0 < w <= 64) or a[1] + b[1] >= (1 << w):
        return None
    return (a[0] + b[0], a[1] + b[1])


def _mul(w, a, b):
    if a is None or b is None:
        return None
    if not (0 < w <= 64) or a[1] * b[1] >= (1 << w):
        return None
    return (a[0] * b[0], a[1] * b[1])


def _sub(a, b):
    if a is None or b is None or b[1] > a[0]:
        return None
    return (0, a[1])


def _align_opd(align, o):
    """An operand's alignment. Mirrors `RKV.alignOpd`."""
    if isinstance(o, dict) and "r" in o:
        return align[int(o["r"])] if int(o["r"]) < len(align) else 0
    if isinstance(o, dict) and "i" in o:
        return _ctz(int(o["i"]) & ((1 << 64) - 1))
    return 0


def _align_of(align, s):
    """What a step's result is provably a multiple of.

    Mirrors `RKV.alignOf`: only a left shift and a bitwise or are read. A
    shift by `k` places gives a multiple of `2 ** k` whatever it shifts,
    and an or of two multiples is a multiple. Every other step claims 0,
    which every value satisfies.
    """
    if s.get("op") != "bin":
        return 0
    kind = s.get("kind")
    if kind == "shl":
        b = s.get("b")
        if isinstance(b, dict) and "i" in b:
            w = int(s.get("w", 64))
            # The shift amount is masked to the width, as `evalBin` does.
            amt = int(b["i"]) & ((1 << w) - 1 if 0 < w < 64 else ~0)
            return min(amt, 64)
        return 0
    if kind == "or":
        return min(min(_align_opd(align, s.get("a")),
                       _align_opd(align, s.get("b"))), 64)
    return 0


def _round(iv, k):
    """Round a bound down to a multiple of `2 ** k`. Mirrors
    `RKV.ivRound`."""
    if iv is None or k == 0:
        return iv
    step = 1 << k
    return (iv[0], iv[1] - iv[1] % step)


def _ctz(m):
    """The count of low zero bits in `m`. Mirrors `RKV.ctz`."""
    k = 0
    while k < 64 and m % 2 == 0 and m > 0:
        m //= 2
        k += 1
    return k


def _and(a, b):
    """A bitwise and, with a one-value second operand read as a mask.

    Mirrors `RKV.ivAnd`. The bits a mask clears are bits the result
    cannot carry, so the result is a multiple of the power of two those
    low zero bits make up, and the bound rounds down to such a multiple.
    """
    if a is None and b is None:
        return None
    if a is None:
        return (0, b[1])
    if b is None:
        return (0, a[1])
    h = min(a[1], b[1])
    if b[0] == b[1]:
        step = 1 << _ctz(b[1])
        return (0, h - h % step)
    return (0, h)


def _or(a, b):
    """Two bounds on a bitwise or, and the tighter of them.

    A sum always holds, because an or never exceeds one. When both
    operands fit in `k` bits so does the or, which gives `2^k - 1`. That
    second bound is the useful one where a small field is folded into a
    large one: `255 | 31` is 255, not 286, and the split-K kernel's
    addresses are built that way. Mirrors `RKV.ivOr`.
    """
    if a is None or b is None:
        return None
    m = max(a[1], b[1])
    # Lean writes the exponent as `Nat.log2 m + 1`. For m > 0 that is
    # `m.bit_length()`; `Nat.log2 0` is 0, so for m = 0 it is 1, and the
    # sum then wins anyway.
    width = m.bit_length() if m else 1
    return (0, min(a[1] + b[1], (1 << width) - 1))


def _shl(a, b):
    if a is None or b is None:
        return None
    if b[1] >= 64 or a[1] * (1 << b[1]) >= MAX64:
        return None
    return (0, a[1] * (1 << b[1]))


def _lshr(w, a, b):
    """A right shift never raises a value, so the bound always stands.

    When the shift amount is pinned to one value that its own truncation
    leaves alone, the bound also divides: the hardware really does shift
    by that much. An amount that is not pinned is left alone, because
    truncation can turn a large claimed amount into a small real one, and
    a smaller shift divides by less. Mirrors `RKV.ivLshr`.
    """
    if a is None:
        return None
    if (b is not None and b[0] == b[1] and b[1] < 64
            and 0 < w < 64 and b[1] < (1 << w)):
        return (0, a[1] >> b[1])
    return (0, a[1])


# How many passes over one block before a bound that is still rising is
# given up on. The interval lattice has no finite height, so a loop that
# adds one each round raises a bound forever; without this the walk spends
# its whole budget and settles on nothing. The split-K kernel, 40 blocks
# and 22320 claims, measures it:
#
#     after  claims given up  time
#         3           61.4%  0.14s
#         6           49.1%  0.18s
#        12           25.2%  0.31s
#        25            3.7%  0.61s
#        50            3.7%  1.23s
#       200            3.7%  4.89s
#
# Past 25 the precision stops improving and only the cost rises: the 836
# claims left are the loop-carried addresses, which no number of passes
# will bound, because an interval cannot relate a loop counter to an
# address.
WIDEN_AFTER = 25


def _widen(prev, out, hits):
    """Merge an edge into a block's incoming claim, giving up on creep.

    Jumping straight to "no claim" is sound: a register with no claim
    cannot be used as an address, so an access through it reads as the
    analysis declining, which is what a loop-carried address deserves.
    """
    if prev is None:
        return list(out)
    merged = []
    for a, b in zip(prev, out):
        j = _join(a, b)
        rising = (hits >= WIDEN_AFTER and j is not None and a is not None
                  and (j[1] > a[1] or j[0] < a[0]))
        merged.append(None if rising else j)
    return merged


def _minmax(a, b):
    if a is None or b is None:
        return None
    return (0, max(a[1], b[1]))


def _cast(kind, frm, a):
    if a is None:
        return None
    if kind in ("zext", "trunc"):
        return (0, a[1])
    if kind == "sext":
        if frm > 0 and a[1] < (1 << (frm - 1)):
            return (0, a[1])
    return None


def _gep(base, idx, scale, off):
    if base is None or idx is None:
        return None
    return (base[0] + idx[0] * scale + off,
            base[1] + idx[1] * scale + off)


_BIN = {
    "add": lambda w, a, b: _add(w, a, b),
    "mul": lambda w, a, b: _mul(w, a, b),
    "sub": lambda w, a, b: _sub(a, b),
    "and": lambda w, a, b: _and(a, b),
    "or": lambda w, a, b: _or(a, b),
    "shl": lambda w, a, b: _shl(a, b),
    "lshr": lambda w, a, b: _lshr(w, a, b),
    "smin": lambda w, a, b: _minmax(a, b),
    "smax": lambda w, a, b: _minmax(a, b),
    "umin": lambda w, a, b: _minmax(a, b),
    "umax": lambda w, a, b: _minmax(a, b),
}

_SYMBOUND = {"bx": "gx", "by": "gy", "bz": "gz",
             "tx": "lx", "ty": "ly", "tz": "lz"}


def _opd(env, o):
    """What a claim says about an operand."""
    if "r" in o:
        r = int(o["r"])
        return env[r] if r < len(env) else None
    return (int(o["i"]), int(o["i"]))


def _buf_opd(bufs, o):
    if "r" in o:
        r = int(o["r"])
        return bufs[r] if r < len(bufs) else None
    return 0


def _transfer(sym_bounds, env, s, align=None):
    """One step's claim, mirroring Lean's `transfer`.

    When an alignment is given the bound is rounded down by what the
    result is a multiple of, which is what `RKV.transfer` does. Without
    one the raw bound is returned, which is `RKV.transferRaw`.
    """
    if align is not None:
        return _round(_transfer_raw(sym_bounds, env, s),
                      _align_of(align, s))
    return _transfer_raw(sym_bounds, env, s)


def _transfer_raw(sym_bounds, env, s):
    """One step's claim before rounding. Mirrors `RKV.transferRaw`."""
    op = s["op"]
    if op == "sym":
        return (0, sym_bounds[_SYMBOUND[s["sym"]]])
    if op == "const":
        return (0, (1 << int(s["w"])) - 1) if 0 < int(s["w"]) <= 64 else None
    if op == "bin":
        f = _BIN.get(s["kind"])
        if f is None:
            return None
        return f(int(s["w"]), _opd(env, s["a"]), _opd(env, s["b"]))
    if op == "cast":
        return _cast(s["kind"], int(s["frm"]), _opd(env, s["a"]))
    if op == "icmp":
        return (0, 1)
    if op == "sel":
        return _join(_opd(env, s["a"]), _opd(env, s["b"]))
    if op == "gep":
        return _gep(_opd(env, s["base"]), _opd(env, s["idx"]),
                    int(s["scale"]), int(s["off"]))
    return None


def _buf_transfer(bufs, s):
    """Which buffer a step's result points into."""
    if s["op"] == "gep":
        return _buf_opd(bufs, s["base"])
    if s["op"] == "sel":
        a = _buf_opd(bufs, s["a"])
        b = _buf_opd(bufs, s["b"])
        return a if a == b else None
    return 0


def _forced_nz(nregs, flag, steps):
    """Which flags a non-zero branch flag forces to be non-zero.

    `if (a && b)` compiles to `sel(a, b, 0)` feeding one branch, so taking
    that branch says both comparisons held, not only the register the
    branch reads. This walks the chain backwards, as Lean's `growForced`
    does, and must agree with it or Lean rejects the guard.
    """
    acc = {flag}
    for s in reversed(steps):
        if s.get("op") != "sel":
            continue
        d = int(s["dst"])
        b = s["b"]
        if d not in acc or "i" not in b or int(b["i"]) != 0:
            continue
        cc = s["c"].get("r")
        aa = s["a"].get("r")
        if cc is None or aa is None:
            continue
        if d in (cc, aa) or d >= nregs:
            continue
        acc.add(int(cc))
        acc.add(int(aa))
    return acc


def _leaves(reg, steps):
    """Whether no step writes the register."""
    return all(int(s["dst"]) != reg for s in steps if "dst" in s)


def _guards(kir, blk, env, nregs):
    """The guards a block's branch really proves.

    Only a comparison this checker can read becomes a guard: `slt` or
    `ult` of a register against a literal or another register, whose claim
    pins it to one value. Everything else is left out, which costs an
    answer, never soundness.
    """
    term = blk["term"]
    if term["t"] != "br" or "r" not in term["c"]:
        return []
    steps = blk["steps"]
    defs = {int(s["dst"]): s for s in steps if "dst" in s}
    forced = _forced_nz(nregs, int(term["c"]["r"]), steps)
    out = []
    for cond in sorted(forced):
        d = defs.get(cond)
        if d is None or d["op"] != "icmp" or d["kind"] not in ("slt", "ult"):
            continue
        if "r" not in d["a"]:
            continue
        reg = int(d["a"]["r"])
        w = int(d["w"])
        rest = steps[steps.index(d) + 1:]
        lim_reg = None
        if "i" in d["b"]:
            lim = int(d["b"]["i"])
        else:
            lim_reg = int(d["b"]["r"])
            pin = env[lim_reg] if lim_reg < len(env) else None
            # An upper bound is enough. The kernel compares against the
            # register's value, and `a < v` with `v <= lim` gives
            # `a < lim`. `RKV.guard_bound_le` proves it, and `guardOk`
            # checks only the upper component. Pinning would refuse
            # split-K's `smin K _`, which the walk bounds at `K` without
            # knowing which operand wins.
            if pin is None:
                continue
            lim = pin[1]
        hi = env[reg][1] if reg < len(env) and env[reg] is not None else None
        # Every condition `guardOk` and `provesGuard` will ask about. A
        # guard that fails one of them is left out rather than emitted,
        # so Lean is never handed a certificate that cannot check.
        if hi is None or not (0 < w <= 64) or lim <= 0:
            continue
        if hi >= (1 << (w - 1)) or lim >= (1 << (w - 1)):
            continue
        if cond >= nregs or reg >= nregs or cond == reg:
            continue
        if lim_reg is not None and cond == lim_reg:
            continue
        reads = [cond, reg] + ([lim_reg] if lim_reg is not None else [])
        if not all(_leaves(r, rest) for r in reads):
            continue
        out.append({"cond": cond, "reg": reg, "w": w, "lim": lim,
                    "limReg": lim_reg, "signed": d["kind"] == "slt"})
    return out


def _refine(env, guards):
    """Tighten the claims a taken branch justifies."""
    out = list(env)
    for g in guards:
        r = g["reg"]
        if r < len(out):
            out[r] = _meet(out[r], (0, g["lim"] - 1))
    return out


def _re_readable(blk, nregs):
    """Whether the block's steps can be read again at its end.

    Mirrors `RKV.reReadable`: no later step may overwrite what an earlier
    one read or wrote, and no step may read the register it writes.
    Static single assignment makes all three true of compiled IR.
    """
    steps = blk["steps"]
    for i, s in enumerate(steps):
        if "dst" not in s:
            continue
        d = int(s["dst"])
        reads = _op_regs(s)
        if d in reads:
            return False
        later = set()
        for t in steps[i + 1:]:
            if "dst" in t:
                later.add(int(t["dst"]))
        if d in later or (reads & later):
            return False
    return True


def _op_regs(s):
    """The registers one step reads. Mirrors `RKV.Op.regs`."""
    out = set()
    for key in ("a", "b", "c", "base", "idx", "ptr", "val"):
        o = s.get(key)
        if isinstance(o, dict) and "r" in o:
            out.add(int(o["r"]))
    return out


def _rederive(sym_bounds, blk, env, gs, nregs, align):
    """Apply a guard, then read the block's steps again under it.

    Mirrors `RKV.reDerive`, meet included: an edge may narrow what the
    block claims, never widen it. Without this a guard bounds only the
    register its comparison names, and the value a loop's back edge
    really carries is computed from that register.
    """
    out = _refine(env, gs)
    for s in blk["steps"]:
        if "dst" not in s:
            continue
        d = int(s["dst"])
        if d < nregs:
            out[d] = _meet(out[d], _transfer(sym_bounds, out, s, align))
    return out


def _align_walk(kir, nregs):
    """One alignment claim per register, for the whole kernel.

    Mirrors what `checkStep` and `checkPhiAlign` demand: a step's claim
    may be no stronger than its operation justifies, and a phi's may be
    no stronger than its weakest arm. The walk starts at zero, which
    every value satisfies, and rises to a fixpoint, so every claim it
    reaches is one the checker accepts.

    A starting value constrains its own register: a claim about it has
    to hold before anything runs. Zero is a multiple of everything, so
    only a non-zero starting value narrows anything.
    """
    align = [0] * nregs
    for _ in range(nregs + 2):
        nxt = list(align)
        for blk in kir["blocks"]:
            for ph in blk.get("phis", []):
                d = int(ph["dst"])
                if d < nregs:
                    vals = [_align_opd(align, a[1]) for a in ph["arms"]]
                    nxt[d] = min(vals) if vals else 0
            for st in blk["steps"]:
                if "dst" not in st:
                    continue
                d = int(st["dst"])
                if d < nregs:
                    nxt[d] = _align_of(align, st)
        if nxt == align:
            break
        align = nxt
    for pair in kir.get("init", []):
        d = int(pair[0])
        v = pair[1]
        val = int(v[1] if isinstance(v, (list, tuple)) else v) & ((1 << 64) - 1)
        if d < nregs and val != 0:
            align[d] = min(align[d], _ctz(val))
    return align


def _block_env(kir, sym_bounds, bufs, incoming, blk, nregs,
               self_idx=None, self_guards=(), align=None):
    """One environment that is true of the whole block.

    `checkStepFull` checks every step against a single environment, and a
    predecessor's edge must also fit inside it, so the environment has to
    cover both what enters the block and what its steps produce. Static
    single assignment makes one pass over the steps enough in the common
    case; the loop repeats it until nothing moves, so a register that
    enters with a value of its own still converges.

    """
    env = list(incoming)
    # A register the block itself writes starts at bottom rather than at
    # top. Without that, a loop phi that reads its own back edge joins
    # top with top and stays there, so a loop counter never bounds.
    for ph in blk.get("phis", []):
        d = int(ph["dst"])
        if d < nregs and incoming[d] is None:
            env[d] = BOT
    for s in blk["steps"]:
        d = s.get("dst")
        if d is not None and int(d) < nregs and incoming[int(d)] is None:
            env[int(d)] = BOT
    base = list(env)
    for _ in range(nregs + 2):
        nxt = list(base)
        # A value arriving on this block's own back edge passed the
        # branch that sends control there, so the guard holds of it, and
        # the steps may be read again under it. `RKV.edgeEnv` does the
        # same on the checker's side; refining the whole block's claim
        # would not be sound, because the pass that leaves the loop need
        # not satisfy the guard.
        renv = env
        if self_guards:
            renv = _rederive(sym_bounds, blk, env, self_guards, nregs,
                             align)
        for ph in blk.get("phis", []):
            d = int(ph["dst"])
            claim = None
            first = True
            for arm in ph["arms"]:
                src = env if int(arm[0]) != self_idx else renv
                v = _opd(src, arm[1])
                claim = v if first else _join(claim, v)
                first = False
            if d < nregs:
                nxt[d] = _join(base[d], claim)
        for s in blk["steps"]:
            if "dst" not in s:
                continue
            d = int(s["dst"])
            if d < nregs:
                nxt[d] = _join(base[d],
                               _transfer(sym_bounds, nxt, s, align))
        if nxt == env:
            break
        env = nxt
    # A register still at bottom was never reached. Report it as
    # anything, which is what the rest of the walk expects.
    return [None if v is BOT else v for v in env]


def analyse(kir, sym_bounds, scalars):
    """Walk the blocks to a fixpoint and return the certificate.

    `sym_bounds` gives the largest value each launch symbol can take.
    `scalars` gives the value of each scalar argument, by register.
    """
    nregs = int(kir["nregs"])
    nblocks = len(kir["blocks"])

    # One alignment claim for the whole kernel, settled before the
    # interval walk: a bound is rounded by what its value is a multiple
    # of, so the alignment has to be known first.
    align = _align_walk(kir, nregs)

    start = [(0, 0)] * nregs
    bufs = [0] * nregs
    # An LDS block is a buffer too, and its register starts pointing at it.
    for g in kir.get("lds", []):
        reg = int(g["reg"])
        if reg < nregs:
            bufs[reg] = int(g["buf"]) + 1
    for prm in kir["params"]:
        reg = int(prm["reg"])
        if reg >= nregs:
            continue
        if prm["is_ptr"]:
            bufs[reg] = int(prm["index"]) + 1
        elif reg in scalars:
            start[reg] = (scalars[reg], scalars[reg])

    # Which buffer each register points into does not depend on the walk,
    # so it is settled once, in block order.
    for blk in kir["blocks"]:
        for s in blk["steps"]:
            if "dst" not in s:
                continue
            d = int(s["dst"])
            if d < nregs:
                t = _buf_transfer(bufs, s)
                bufs[d] = t if t is not None else 0

    entry = int(kir["entry"])
    incoming = {entry: list(start)}
    envs = [None] * nblocks
    guards = [[] for _ in range(nblocks)]
    work = [entry]
    hits = [0] * nblocks
    budget = 400 * max(nblocks, 1)
    while work and budget > 0:
        budget -= 1
        i = work.pop()
        hits[i] += 1
        blk = kir["blocks"][i]
        # A block whose branch returns to itself may use its own guard on
        # that edge, which is what bounds a loop counter.
        t0 = blk["term"]
        selfg = ()
        if (t0.get("t") == "br" and int(t0.get("then", -1)) == i
                and int(t0.get("else", -2)) != i
                and _re_readable(blk, nregs)):
            selfg = tuple(_guards(kir, blk, incoming[i], nregs))
        env = _block_env(kir, sym_bounds, bufs, incoming[i], blk, nregs,
                         self_idx=i, self_guards=selfg, align=align)
        if envs[i] == env:
            continue
        envs[i] = env
        guards[i] = _guards(kir, blk, env, nregs)
        term = blk["term"]
        edges = []
        if term["t"] == "jmp":
            edges.append((int(term["b"]), env))
        elif term["t"] == "br":
            # The checker reads the block's steps again on this edge,
            # so the proposer must too, or it would claim less than the
            # certificate can carry.
            if (_re_readable(blk, nregs)
                    and int(term["then"]) != int(term["else"])):
                out_then = _rederive(sym_bounds, blk, env, guards[i],
                                     nregs, align)
            else:
                out_then = _refine(env, guards[i])
            edges.append((int(term["then"]), out_then))
            edges.append((int(term["else"]), env))
        for nxt, out in edges:
            if nxt >= nblocks:
                continue
            prev = incoming.get(nxt)
            merged = _widen(prev, out, hits[nxt])
            if merged != prev:
                incoming[nxt] = merged
                work.append(nxt)

    # A block the walk never entered is unreachable. Claim nothing about
    # it: `checkKernelAt` still has to find its steps checkable, and a
    # claim of nothing is what an unreachable block deserves.
    for i in range(nblocks):
        if envs[i] is None:
            envs[i] = [None] * nregs
    return {"envs": envs, "bufs": bufs, "guards": guards,
            "align": align,
            "width": nregs, "entry_env": start, "settled": not work}


def _iv(v):
    return "none" if v is None else f"some ({v[0]}, {v[1]})"


def _wrap(parts, indent, width=76):
    """Lay items out one per line only as far as the width needs."""
    out = []
    line = ""
    for i, part in enumerate(parts):
        piece = part + ("" if i == len(parts) - 1 else ",")
        if line and len(indent) + len(line) + 1 + len(piece) > width:
            out.append(indent + line)
            line = piece
        else:
            line = (line + " " + piece) if line else piece
    if line:
        out.append(indent + line)
    return "\n".join(out).lstrip()


def _env(e, indent="      "):
    return "#[" + _wrap([_iv(v) for v in e], indent) + "]"


def _guard(g, indent="        "):
    """One guard record, on one line.

    It must stay on one line. A structure instance ends where a field is
    indented less than the first field, and a record inside a nested list
    does not start at a fixed column, so a wrapped field can close the
    record early. A kernel with 40 blocks produced exactly that, and
    Lean read it as a missing brace.
    """
    lim = "none" if g["limReg"] is None else f"some {g['limReg']}"
    fields = [f"cond := {g['cond']}", f"reg := {g['reg']}",
              f"w := {g['w']}", f"lim := {g['lim']}",
              f"limReg := {lim}",
              "signed := " + ("true" if g["signed"] else "false")]
    return "{ " + ", ".join(fields) + " }"


def _sym_bounds(sb):
    fields = [f"{k} := {sb[k]}"
              for k in ("gx", "gy", "gz", "lx", "ly", "lz")]
    return "{ " + _wrap(fields, "    ") + " }"


def emit(cert, sym_bounds, sizes, kernel="kernel"):
    """Write the certificate as Lean, with the verdict that checks it.

    Only `verdict7` decides anything. Lean evaluates it; this module's
    claims are an input to that check, never a substitute for it.
    """
    envs = ",\n    ".join(_env(e) for e in cert["envs"])
    guards = ",\n    ".join(
        "[" + _wrap([_guard(g) for g in gs], "       ") + "]"
        for gs in cert["guards"])
    bufs = "#[" + _wrap([f"some {t}" for t in cert["bufs"]],
                        "      ") + "]"
    szs = "#[" + ", ".join(str(n) for n in sizes) + "]"
    return "\n".join([
        "-- One claim per register per block is a large literal, and a",
        "-- kernel with many blocks needs more elaborator room than the",
        "-- default. A 40-block kernel reached the limit here.",
        "set_option maxRecDepth 100000",
        "",
        "/-- One interval claim per register, per block. -/",
        "def rangeEnvs : Envs :=",
        "  #[" + envs + "]",
        "",
        "/-- Which buffer each pointer register reaches. -/",
        "def rangeBufs : BufEnv :=",
        f"  {bufs}",
        "",
        "/-- The guards each branch proves, read back out of the IR. -/",
        "def rangeGuards : GuardTab :=",
        "  #[" + guards + "]",
        "",
        "/-- What each register is a multiple of, as a power of two. An",
        "    interval carries no such fact, and a bound an `or` folds a",
        "    small field into sometimes turns on one. -/",
        "def rangeAlign : AlignEnv :=",
        "  #[" + _wrap([str(n) for n in cert["align"]], "      ") + "]",
        "",
        "/-- What the launch admits. -/",
        "def rangeSym : SymBounds :=",
        f"  {_sym_bounds(sym_bounds)}",
        "",
        "/-- The buffers, in bytes. -/",
        f"def rangeSizes : BufSizes := {szs}",
        "",
        "/-- True when the certificate holds. False means the analysis",
        "    could not bound every access, never that an access is out of",
        "    bounds: a false reads as UNDECIDED, and finding a real",
        "    out-of-bounds access is P0-1's job, which runs the kernel. -/",
        "def verdict7 : Bool :=",
        f"  checkInit {kernel} (rangeEnvs.at {kernel}.entry) rangeAlign"
        "  rangeBufs",
        f"    && checkKernelAt {kernel} rangeSym rangeEnvs rangeAlign"
        " rangeGuards",
        f"         rangeBufs rangeSizes {cert['width']}",
        "",
        "/-- Every access this kernel can perform, for every work item the",
        "    launch admits, is inside a buffer.",
        "",
        "    The statement is conditional on the certificate checking, so",
        "    this file compiles either way and `#eval verdict7` carries the",
        "    verdict. The condition is not a weakening: `rangeSoundAt` is",
        "    hand-written and proved, and what it needs is exactly that the",
        "    certificate holds. -/",
        "theorem p0_7_accesses_in_bounds_by_range (h : verdict7 = true) :",
        "    ∀ (c : Ctx), c.within rangeSym → ∀ fuel evs,",
        f"      run {kernel} c fuel = Except.ok evs →",
        "      ∀ i, i < evs.size →",
        f"        checkEvent {kernel} rangeSizes c evs[i]!",
        "          = Except.ok () := by",
        "  simp only [verdict7, Bool.and_eq_true] at h",
        "  exact rangeSoundAt (es := rangeEnvs) (al := rangeAlign)",
        "    (gt := rangeGuards)",
        f"    (b := rangeBufs) (width := {cert['width']})",
        "    (envsWidthOk_sound (by native_decide)) h.1 h.2",
        "",
        '#eval IO.println ("RKV p0_7 " ++ rangeBriefOf verdict7)',
        "#print axioms p0_7_accesses_in_bounds_by_range",
        "",
    ])


class Declined(Exception):
    """The analysis will not propose a certificate, and why.

    This is never a fault in the kernel. It says the analysis could not
    bound something, or the case file does not state what it needs.
    """


def from_case(kir, case):
    """The certificate for a kernel as a case file launches it.

    Raises `Declined` with a reason, rather than returning nothing, so the
    tool can say what it could not do.
    """
    launch = case.get("launch") or {}
    grid = launch.get("grid")
    block = launch.get("block")
    if not grid or not block or len(grid) < 3 or len(block) < 3:
        raise Declined("the case file gives no grid and block to bound "
                       "the launch symbols with")
    sym = {
        "gx": max(int(grid[0]) - 1, 0), "gy": max(int(grid[1]) - 1, 0),
        "gz": max(int(grid[2]) - 1, 0), "lx": max(int(block[0]) - 1, 0),
        "ly": max(int(block[1]) - 1, 0), "lz": max(int(block[2]) - 1, 0),
    }
    values = case.get("values") or {}
    scalars = {}
    for prm in kir["params"]:
        if prm["is_ptr"]:
            continue
        name = prm["name"]
        if name not in values:
            raise Declined(f"the case file gives no value for argument "
                           f"{name!r}, so nothing bounds it")
        scalars[int(prm["reg"])] = int(values[name])
    buffers = case.get("buffers") or {}
    sizes = []
    for prm in kir["params"]:
        if not prm["is_ptr"]:
            sizes.append(0)
            continue
        b = buffers.get(prm["name"])
        if b is None or "bytes" not in b:
            raise Declined(f"the case file gives no size for buffer "
                           f"{prm['name']!r} to check against")
        sizes.append(int(b["bytes"]))
    for g in kir.get("lds", []):
        sizes.append(int(g["bytes"]))
    cert = analyse(kir, sym, scalars)
    if not cert["settled"]:
        raise Declined("the interval walk did not settle within its "
                       "budget")
    # Only propose a certificate the checker can accept. Emitting one that
    # cannot be checked costs a large Lean literal and answers nothing,
    # and on a kernel with loops that literal is tens of thousands of
    # entries. The conditions below are the ones `checkAccess` asks about,
    # so a kernel that fails any of them is declined here instead.
    why = unbounded_access(kir, cert, sizes)
    if why is not None:
        raise Declined(why)
    return {"cert": cert, "sym": sym, "sizes": sizes}


_ACCESS = ("store", "load", "ldsStore", "ldsLoad")


def unbounded_access(kir, cert, sizes):
    """The first access the certificate cannot put inside a buffer.

    Returns a reason, or `None` when every access is covered. This mirrors
    `checkAccess`: a pointer needs a buffer tag, a bounded offset, and the
    highest byte it reaches must be inside that buffer.
    """
    envs = cert["envs"]
    bufs = cert["bufs"]
    for i, blk in enumerate(kir["blocks"]):
        env = envs[i] if i < len(envs) else []
        for st in blk["steps"]:
            if st.get("op") not in _ACCESS:
                continue
            ptr = st["ptr"]
            iv = _opd(env, ptr)
            tag = _buf_opd(bufs, ptr)
            where = f"block {i}, {st['op']}"
            if tag is None or tag == 0:
                return f"{where}: the pointer reaches no known buffer"
            if iv is None:
                return (f"{where}: the offset is not bounded, which is "
                        f"what a loop-carried address looks like")
            t = tag - 1
            if t >= len(sizes):
                return f"{where}: buffer {t} has no declared size"
            bytes_ = int(st["bytes"])
            if bytes_ <= 0 or iv[1] + bytes_ > sizes[t]:
                return (f"{where}: reaches byte {iv[1] + bytes_} of a "
                        f"{sizes[t]}-byte buffer")
    return None


def from_family(kir, case, members):
    """One certificate per launch the case file declares.

    A family's members are the launches the verdict must cover, so P0-7
    has to answer for each of them, not only for the base launch. Any
    member the analysis cannot bound declines the whole spec, naming that
    member: a verdict over a declared set means every member, and a
    certificate for six of seven would claim more than was checked.
    """
    out = []
    for m in members:
        sub = dict(case)
        sub["values"] = m["values"]
        sub["buffers"] = m["buffers"]
        sub["launch"] = m["launch"]
        try:
            got = from_case(kir, sub)
        except Declined as why:
            raise Declined(f"launch {m['label']}: {why}") from why
        got["label"] = m["label"]
        got["case"] = sub
        out.append(got)
    return out


def _join_and(names, indent="    ", width=76):
    """Lay a conjunction out, wrapping before the operator."""
    out = []
    line = indent + names[0]
    for name in names[1:]:
        if len(line) + 4 + len(name) > width:
            out.append(line)
            line = indent + "  && " + name
        else:
            line += " && " + name
    out.append(line)
    return "\n".join(out)


def emit_family(entries, inits, kernel="kernel"):
    """Write one certificate per member, and what each one proves.

    Each member's claim is conditional on its own check, so the file
    compiles whatever the checks say and `#eval verdict7` reports whether
    every one of them came out true.
    """
    # One claim per register per block, once per member, is a large
    # literal. A kernel with many blocks needs more elaborator room.
    lines = ["set_option maxRecDepth 100000", ""]
    for i, (got, init) in enumerate(zip(entries, inits)):
        cert = got["cert"]
        w = cert["width"]
        lines += [
            f"/-- Launch {got['label']}: the kernel as this member",
            "    starts it. -/",
            f"def rangeKernel_{i} : Kernel :=",
            f"  {{ {kernel} with init := #[{init}] }}",
            "",
            f"/-- Launch {got['label']}: one claim per register per block."
            " -/",
            f"def rangeEnvs_{i} : Envs :=",
            "  #[" + ",\n    ".join(_env(e) for e in cert["envs"]) + "]",
            "",
            f"def rangeBufs_{i} : BufEnv :=",
            "  #[" + _wrap([f"some {t}" for t in cert["bufs"]],
                           "      ") + "]",
            "",
            f"def rangeGuards_{i} : GuardTab :=",
            "  #[" + ",\n    ".join(
                "[" + _wrap([_guard(g) for g in gs], "       ") + "]"
                for gs in cert["guards"]) + "]",
            "",
            f"def rangeSym_{i} : SymBounds :=",
            f"  {_sym_bounds(got['sym'])}",
            "",
            f"def rangeSizes_{i} : BufSizes :=",
            "  #[" + ", ".join(str(n) for n in got["sizes"]) + "]",
            "",
            f"def rangeAlign_{i} : AlignEnv :=",
            "  #[" + _wrap([str(n) for n in got["cert"]["align"]],
                           "      ") + "]",
            "",
            f"def verdict7_{i} : Bool :=",
            f"  checkInit rangeKernel_{i}",
            f"      (rangeEnvs_{i}.at rangeKernel_{i}.entry)"
            f" rangeAlign_{i} rangeBufs_{i}",
            f"    && checkKernelAt rangeKernel_{i} rangeSym_{i}"
            f" rangeEnvs_{i}",
            f"         rangeAlign_{i} rangeGuards_{i} rangeBufs_{i}"
            f" rangeSizes_{i} {w}",
            "",
            f"/-- Launch {got['label']}: every access, for every work item"
            " this",
            "    launch admits, is inside a buffer. -/",
            f"theorem p0_7_member_{i} (h : verdict7_{i} = true) :",
            f"    ∀ (c : Ctx), c.within rangeSym_{i} → ∀ fuel evs,",
            f"      run rangeKernel_{i} c fuel = Except.ok evs →",
            "      ∀ i, i < evs.size →",
            f"        checkEvent rangeKernel_{i} rangeSizes_{i} c evs[i]!",
            "          = Except.ok () := by",
            f"  simp only [verdict7_{i}, Bool.and_eq_true] at h",
            f"  exact rangeSoundAt (es := rangeEnvs_{i})",
            f"    (al := rangeAlign_{i})",
            f"    (gt := rangeGuards_{i}) (b := rangeBufs_{i})"
            f" (width := {w})",
            "    (envsWidthOk_sound (by native_decide)) h.1 h.2",
            "",
        ]
    n = len(entries)
    lines += [
        "/-- True when every member's certificate holds. A false names no",
        "    member: the frontend declines before writing this file when a",
        "    member cannot be bounded, so a false here means the check and",
        "    the analysis disagree. -/",
        "def verdict7 : Bool :=",
        _join_and([f"verdict7_{i}" for i in range(n)]),
        "",
        "/-- What this file proves, one implication per launch. Each is",
        "    conditional on that launch's own check, which is why the file",
        "    compiles whatever the checks say. -/",
        "theorem p0_7_accesses_in_bounds_by_range :",
    ]
    for i in range(n):
        head = "    " if i == 0 else "  ∧ "
        lines += [
            f"{head}(verdict7_{i} = true →",
            f"      ∀ (c : Ctx), c.within rangeSym_{i} → ∀ fuel evs,",
            f"        run rangeKernel_{i} c fuel = Except.ok evs →",
            "        ∀ i, i < evs.size →",
            f"          checkEvent rangeKernel_{i} rangeSizes_{i} c evs[i]!",
            "            = Except.ok ())",
        ]
    lines += [
        "    :=",
        "  ⟨" + _wrap([f"p0_7_member_{i}" for i in range(n)], "   ") + "⟩",
        "",
        '#eval IO.println ("RKV p0_7 " ++ rangeBriefOf verdict7)',
        "#print axioms p0_7_accesses_in_bounds_by_range",
        "",
    ]
    return "\n".join(lines)
