"""Propose a certificate for a *range* of launches, not a list of them.

`range_cert` builds one certificate per launch, with every bound a
number. That answers for the launches a case file names. It cannot answer
for a range, because over a range the address and the buffer both move
with the argument and no number separates them.

This module reads the kernel's own shape instead:

1. which register holds the varied argument,
2. the guard that compares an index against it,
3. the element size the index is scaled by,
4. the width of the access, and
5. the buffer's size as a linear form in the same argument.

It then emits `guardedAccessFits`, whose soundness theorem in
`RKV/Spec/Linear.lean` concludes for every argument value at once.

The reading is mechanical and refuses rather than guesses. A kernel whose
accesses are not all of this shape is declined, with the access named.
Lean decides; this proposes.
"""

from __future__ import annotations

import re

# `bytes_for(n, 4)` means a buffer of `4 * n` bytes, which is the linear
# form this module compares against.
_BYTES_FOR = re.compile(r"^bytes_for\((\w+),\s*(\d+)\)$")

# The accesses a verdict has to cover. An LDS access is not included: LDS
# is sized by the launch, not by an argument, so a range says nothing
# about it and a kernel that uses it is declined.
_GLOBAL = ("store", "load")
_LDS = ("ldsStore", "ldsLoad")


class Declined(Exception):
    """The analysis will not propose a certificate, and says why."""


def _opd_reg(o) -> int | None:
    """The register an operand names, or None if it is an immediate."""
    if isinstance(o, dict) and "r" in o:
        return o["r"]
    return None


def _opd_imm(o) -> int | None:
    if isinstance(o, dict) and "i" in o:
        return o["i"]
    return None


def _arg_reg(kir: dict, name: str) -> int:
    """The register holding a named kernel argument."""
    for p in kir["params"]:
        if p["name"] == name:
            return p["reg"]
    raise Declined(f"the kernel has no argument named {name!r}")


def _buffer_form(rule: str, vary: str) -> int:
    """The element size a buffer rule states, for the varied argument.

    Only `bytes_for(<vary>, <k>)` is read. Any other rule leaves the
    buffer's size unrelated to the argument, so a range cannot be stated
    against it.
    """
    m = _BYTES_FOR.match(rule)
    if not m:
        raise Declined(
            f"the buffer rule {rule!r} does not size the buffer by an "
            f"argument; a range needs `bytes_for({vary}, <bytes>)`")
    if m.group(1) != vary:
        raise Declined(
            f"the buffer rule {rule!r} sizes by {m.group(1)!r}, but the "
            f"family varies {vary!r}")
    return int(m.group(2))


def _guards(kir: dict, argreg: int) -> dict[int, tuple[int, bool]]:
    """Every index a guard bounds by the argument, the block it bounds it
    in, and whether the bound is strict.

    Two shapes are read, because a compiler writes both:

    * `icmp slt <index>, <arg>` taken, which is `i < n`, a strict bound.
    * `icmp sgt <index>, <arg>` **not** taken, which is `i <= n`.

    The second is how `if (i <= n)` compiles: the comparison is inverted
    and the store sits on the `else` edge. Reading it matters. Without
    it a kernel written with `<=` would be declined for its shape, and
    the point of a range is to refuse it on the arithmetic instead.
    """
    out: dict[int, tuple[int, bool]] = {}
    for blk in kir["blocks"]:
        # condition register -> (index register, strict, edge)
        conds: dict[int, tuple[int, bool, str]] = {}
        for st in blk["steps"]:
            if st.get("op") != "icmp":
                continue
            if _opd_reg(st.get("b")) != argreg:
                continue
            idx = _opd_reg(st.get("a"))
            if idx is None:
                continue
            if st.get("kind") == "slt":
                conds[st["dst"]] = (idx, True, "then")
            elif st.get("kind") == "sgt":
                conds[st["dst"]] = (idx, False, "else")
        term = blk.get("term") or {}
        if term.get("t") != "br":
            continue
        c = _opd_reg(term.get("c"))
        if c in conds:
            idx, strict, edge = conds[c]
            out[term[edge]] = (idx, strict)
    return out


def _chain(kir: dict, blk: dict, want: int) -> dict[int, int]:
    """Registers that carry the guarded index, by how much they shift it.

    Only a sign or zero extension is followed, which neither raises nor
    lowers a value in range. Anything else ends the chain, so an index
    the kernel reworks is simply not carried.
    """
    carry = {want: 0}
    for st in blk["steps"]:
        if st.get("op") != "cast":
            continue
        if st.get("kind") not in ("sext", "zext"):
            continue
        src = _opd_reg(st.get("a"))
        if src in carry:
            carry[st["dst"]] = carry[src]
    return carry


def read(kir: dict, case: dict) -> dict:
    """Read a range certificate off the kernel, or decline.

    Returns the arguments `guardedAccessFits` needs, per access.
    """
    fam = case.get("family") or {}
    vary = fam.get("vary")
    if not vary:
        raise Declined("the case file declares no family to range over")
    if "range" not in fam:
        raise Declined(
            "the family names launches one by one; a range needs "
            '"range": [low, high]')
    lo, hi = fam["range"]
    if not (isinstance(lo, int) and isinstance(hi, int) and 0 < lo <= hi):
        raise Declined(f"the range [{lo}, {hi}] is not a run of sizes")

    if kir.get("refusals"):
        raise Declined(
            f"the frontend refused part of this kernel: "
            f"{kir['refusals'][0]}")
    for blk in kir["blocks"]:
        for st in blk["steps"]:
            if st.get("op") in _LDS:
                raise Declined(
                    "the kernel uses LDS, which a launch sizes rather "
                    "than an argument, so a range says nothing about it")

    argreg = _arg_reg(kir, vary)
    args = case.get("args") or []
    argidx = args.index(vary) if vary in args else None
    if argidx is None:
        raise Declined(f"{vary!r} is not in the kernel's argument list")

    bufs = fam.get("buffers") or {}
    guards = _guards(kir, argreg)
    if not guards:
        raise Declined(
            f"no guard compares an index against {vary!r}; without one "
            f"nothing bounds the index as {vary!r} grows")

    found = []
    for bi, blk in enumerate(kir["blocks"]):
        got = guards.get(bi)
        idx = got[0] if got else None
        strict = got[1] if got else True
        carry = _chain(kir, blk, idx) if idx is not None else {}
        # Which register a gep in this block puts where.
        geps: dict[int, tuple[int, int, int]] = {}
        for st in blk["steps"]:
            if st.get("op") == "gep":
                base = _opd_reg(st.get("base"))
                src = _opd_reg(st.get("idx"))
                if src in carry and base is not None:
                    geps[st["dst"]] = (base, st["scale"], st["off"])
        for st in blk["steps"]:
            if st.get("op") not in _GLOBAL:
                continue
            ptr = _opd_reg(st.get("ptr"))
            site = kir["sites"][st["site"]] if st.get("site") is not None \
                else "?"
            if ptr not in geps:
                raise Declined(
                    f"block {bi}, {st['op']} at {site}: the address does "
                    f"not come from an index this guard bounds")
            base, scale, off = geps[ptr]
            name = None
            for p in kir["params"]:
                if p["reg"] == base:
                    name = p["name"]
            if name is None or name not in bufs:
                raise Declined(
                    f"block {bi}, {st['op']} at {site}: the buffer it "
                    f"writes has no size rule in the family block")
            elem = _buffer_form(bufs[name], vary)
            found.append({
                "block": bi, "site": site, "kind": st["op"],
                "buffer": name, "arg": argidx, "scale": scale,
                "off": off, "bytes": st["bytes"], "elem": elem,
                "strict": strict,
            })

    if not found:
        raise Declined("the kernel makes no global access to bound")
    return {"vary": vary, "arg": argidx, "low": lo, "high": hi,
            "accesses": found}


def fits(a: dict) -> bool:
    """The Python mirror of `guardedAccessFits`.

    A strict guard bounds the index at `arg - 1`, so the access reaches
    `(arg - 1) * scale + off + bytes`. A guard that is not strict bounds
    it at `arg`, which is one element further. Either is inside a buffer
    of `elem * arg` bytes when, term by term, the constant is not
    positive and the coefficient fits.

    The whole difference between the repository's two example kernels is
    the `- scale` below.
    """
    const = a["off"] + a["bytes"] - (a["scale"] if a["strict"] else 0)
    coeff = a["scale"]
    return const <= 0 and coeff <= a["elem"]


def unproved(cert: dict) -> dict | None:
    """The first access the certificate cannot put inside its buffer."""
    for a in cert["accesses"]:
        if not fits(a):
            return a
    return None


def _lin(elem: int, arg: int) -> str:
    """A buffer size as a Lean `LinB`: `elem` bytes per element, on the
    varied argument."""
    coeff = ["0"] * arg + [str(elem)]
    return "{ const := 0, coeff := #[" + ", ".join(coeff) + "] }"


def emit(cert: dict, kernel: str = "kernel") -> str:
    """The Lean for a range certificate.

    One `guardedAccessFits` per access, and one theorem per access that
    concludes the access stays inside its buffer. The argument values are
    a variable, so each theorem is one statement about the whole range
    rather than a list of statements about its members.

    Every theorem is conditional on its own check, so the module compiles
    whether or not the kernel is proved. A kernel that is not proved is
    reported as undecided and never blamed.
    """
    out: list[str] = []
    acc = cert["accesses"]
    out.append("/-! ## P0-8: in bounds for every launch in a range")
    out.append("")
    out.append("Every bound below moves with the launch's own argument,")
    out.append(f"so one check covers every `{cert['vary']}` in")
    out.append(f"`{cert['low']} .. {cert['high']}` rather than a list of")
    out.append("them. `rangeArg` is the argument's position in the")
    out.append("kernel's parameter list. -/")
    out.append("")
    out.append(f"def rangeArg : Nat := {cert['arg']}")
    out.append(f"def rangeLow : Nat := {cert['low']}")
    out.append(f"def rangeHigh : Nat := {cert['high']}")
    out.append("")
    for i, a in enumerate(acc):
        fn = "guardedAccessFits" if a["strict"] else "guardedAccessFitsLe"
        out.append(f"/-- `{a['site']}`, a {a['bytes']}-byte "
                   f"{a['kind']} into `{a['buffer']}`.")
        out.append(f"    The guard is "
                   f"{'strict' if a['strict'] else 'not strict'}, and "
                   f"the element is {a['scale']} bytes. -/")
        out.append(f"def rangeSize_{i} : LinB :=")
        out.append(f"  {_lin(a['elem'], a['arg'])}")
        out.append("")
        out.append(f"def rangeFits_{i} : Bool :=")
        out.append(f"  {fn} rangeArg {a['scale']} {a['off']} "
                   f"{a['bytes']} rangeSize_{i}")
        out.append("")
    out.append("/-- The whole verdict: every access, read together. -/")
    out.append("def verdict8 : Bool :=")
    out.append("  " + "\n    && ".join(f"rangeFits_{i}"
                                       for i in range(len(acc))))
    out.append("")
    for i, a in enumerate(acc):
        fn = "guardedAccessFits_sound" if a["strict"] \
            else "guardedAccessFitsLe_sound"
        rel = "<" if a["strict"] else "≤"
        out.append(f"/-- `{a['site']}` stays inside `{a['buffer']}`, for")
        out.append("    every launch the range admits.")
        out.append("")
        out.append("    `vals` is the launch's arguments and is a")
        out.append("    variable, so this is one statement about the")
        out.append("    whole range. The hypotheses are the kernel's own")
        out.append("    structure: a register holds the argument, and the")
        out.append(f"    guard puts the index {rel} it. -/")
        out.append(f"theorem p0_8_access_{i} (h : verdict8 = true)")
        out.append("    (vals : Array Nat) (regs : Array Val)")
        out.append("    (p : ArgPin) (idx : Nat)")
        out.append("    (hp : p.holds vals regs)")
        out.append("    (harg : p.arg = rangeArg)")
        out.append(f"    (hg : regs[idx]!.v.toNat {rel} "
                   "regs[p.reg]!.v.toNat) :")
        out.append(f"    ((regs[idx]!.v.toNat * {a['scale']} "
                   f"+ {a['off']} : Nat) : Int) + {a['bytes']}")
        out.append(f"      ≤ rangeSize_{i}.eval vals := by")
        unfold = ", ".join(["verdict8"]
                           + (["Bool.and_eq_true"] if len(acc) > 1 else [])
                           + [f"rangeFits_{j}" for j in range(len(acc))])
        out.append(f"  simp only [{unfold}] at h")
        path = "h" if len(acc) == 1 else _conj_path(i, len(acc))
        out.append(f"  exact {fn} {path} vals hp harg hg")
        out.append("")
    # The headline, which states every access at once. Each access keeps
    # its own guard as a hypothesis, because a strict guard and one that
    # is not strict are different facts about the kernel.
    out.append("/-- Every access of the kernel, for every launch the")
    out.append("    range admits.")
    out.append("")
    out.append("    This is the spec's own statement. Each part is one")
    out.append("    access, under the guard that bounds it. -/")
    out.append("theorem p0_8_accesses_in_bounds_over_a_range")
    out.append("    (h : verdict8 = true)")
    out.append("    (vals : Array Nat) (regs : Array Val)")
    out.append("    (p : ArgPin) (idx : Nat)")
    out.append("    (hp : p.holds vals regs)")
    out.append("    (harg : p.arg = rangeArg) :")
    parts = []
    for i, a in enumerate(acc):
        rel = "<" if a["strict"] else "≤"
        parts.append(
            f"(regs[idx]!.v.toNat {rel} regs[p.reg]!.v.toNat →\n"
            f"      ((regs[idx]!.v.toNat * {a['scale']} + {a['off']}"
            f" : Nat) : Int) + {a['bytes']}\n"
            f"        ≤ rangeSize_{i}.eval vals)")
    out.append("    " + "\n    ∧ ".join(parts) + " :=")
    proof = ", ".join(f"fun hg => p0_8_access_{i} h vals regs p idx hp "
                      f"harg hg" for i in range(len(acc)))
    if len(acc) == 1:
        out.append(f"  {proof}")
    else:
        out.append("  \u27e8" + proof + "\u27e9")
    out.append("")
    out.append('#eval IO.println ("RKV p0_8 "')
    out.append('  ++ (if verdict8 then "ok"')
    out.append('      else "theRangeAnalysisCouldNotBound"))')
    out.append("#print axioms p0_8_accesses_in_bounds_over_a_range")
    for i in range(len(acc)):
        out.append(f"#print axioms p0_8_access_{i}")
    return "\n".join(out)


def _conj_path(i: int, n: int) -> str:
    """Which part of a left-nested conjunction an access is.

    `a && b && c` parses as `(a && b) && c`, so after `Bool.and_eq_true`
    the hypothesis is `((a ∧ b) ∧ c)`.
    """
    if i == n - 1:
        return "h.2"
    return "h.1" + ".1" * (n - 2 - i) if n > 2 else "h.1"
