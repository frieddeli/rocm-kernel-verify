"""Turn KIR plus a case file into one Lean 4 file.

The generated file is data, not logic. All of the reasoning lives in
`lean/RKV/`. The generated file binds the launch, the region and the sliced
store sites, then asks Lean for the verdict.

Derived from the design of facebookresearch/lean_kernel_verify (MIT).
"""

from __future__ import annotations

import json

_SYM = {"bx": "gx", "by": "gy", "bz": "gz",
        "tx": "lx", "ty": "ly", "tz": "lz"}

_BIN = {
    "add": "add", "sub": "sub", "mul": "mul", "shl": "shl",
    "lshr": "lshr", "ashr": "ashr", "and": "and_", "or": "or_",
    "xor": "xor_", "udiv": "udiv", "sdiv": "sdiv", "urem": "urem",
    "srem": "srem", "smin": "smin", "smax": "smax", "umin": "umin",
    "umax": "umax",
}

_CMP = {"eq", "ne", "slt", "sle", "sgt", "sge", "ult", "ule", "ugt", "uge"}

MASK64 = (1 << 64) - 1


class EmitError(Exception):
    pass


def bind_args(e: dict, values: dict[str, int]) -> dict:
    """Replace every `arg` node with the constant from the case file."""
    k = e["k"]
    if k == "arg":
        name = e["name"]
        if name not in values:
            raise EmitError(f"case file has no value for argument {name!r}")
        return {"k": "const", "w": e["w"], "v": int(values[name])}
    if k in ("const", "sym"):
        return e
    out = dict(e)
    for field in ("a", "b", "c"):
        if field in e and isinstance(e[field], dict):
            out[field] = bind_args(e[field], values)
    return out


def expr_to_lean(e: dict) -> str:
    k = e["k"]
    if k == "const":
        return f"(.const {int(e['w'])} {int(e['v']) & MASK64})"
    if k == "sym":
        s = _SYM.get(e["name"])
        if s is None:
            raise EmitError(f"unknown launch symbol {e['name']!r}")
        return f"(.sym .{s})"
    if k == "bin":
        op = _BIN.get(e["op"])
        if op is None:
            raise EmitError(f"unknown binary op {e['op']!r}")
        return (f"(.bin .{op} {int(e['w'])} "
                f"{expr_to_lean(e['a'])} {expr_to_lean(e['b'])})")
    if k == "cast":
        if e["op"] not in ("zext", "sext", "trunc"):
            raise EmitError(f"unknown cast {e['op']!r}")
        return (f"(.cast .{e['op']} {int(e['frm'])} {int(e['w'])} "
                f"{expr_to_lean(e['a'])})")
    if k == "icmp":
        if e["op"] not in _CMP:
            raise EmitError(f"unknown compare {e['op']!r}")
        return (f"(.icmp .{e['op']} {int(e['w'])} "
                f"{expr_to_lean(e['a'])} {expr_to_lean(e['b'])})")
    if k == "select":
        return (f"(.sel {int(e['w'])} {expr_to_lean(e['c'])} "
                f"{expr_to_lean(e['a'])} {expr_to_lean(e['b'])})")
    if k == "not1":
        return f"(.not1 {expr_to_lean(e['a'])})"
    if k == "and1":
        return f"(.and1 {expr_to_lean(e['a'])} {expr_to_lean(e['b'])})"
    if k == "or1":
        return f"(.or1 {expr_to_lean(e['a'])} {expr_to_lean(e['b'])})"
    raise EmitError(f"unknown expression kind {k!r}")


def emit(kir: dict, case: dict, module: str = "Case") -> str:
    spec = case["spec"]["p0_3"]
    buf = spec["buffer"]
    values = dict(case["values"])
    grid = case["launch"]["grid"]
    block = case["launch"]["block"]

    sites = [s for s in kir["sites"] if s["buffer"] == buf]
    if not sites:
        raise EmitError(f"no sliced store writes buffer {buf!r}")

    lines = [
        "/-",
        "  GENERATED FILE. Do not edit.",
        f"  Produced by rocm-kernel-verify from case {case['case']!r}.",
        "",
        f"  kernel     : {case['kernel']}",
        f"  target     : {case['target']}",
        f"  IR         : {case['ir']}",
        f"  store sites: {len(sites)} sliced, "
        f"{len(kir['refusals'])} refused",
        "",
        "  This file holds a Class B per-input check. It uses "
        "`native_decide`,",
        "  so it trusts the Lean compiler, the C compiler and the runtime.",
        "  The verdict covers only the launch and the argument values above.",
        "-/",
        "import RKV.Spec.Coverage",
        "",
        f"namespace RKV.{module}",
        "",
        "def launch : Launch :=",
        f"  {{ gridX := {grid[0]}, gridY := {grid[1]}, gridZ := {grid[2]},",
        f"    blockX := {block[0]}, blockY := {block[1]}, "
        f"blockZ := {block[2]} }}",
        "",
        "def region : Region :=",
        f"  {{ base := {spec['base']}, elemBytes := {spec['elem_bytes']}, "
        f"count := {spec['count']} }}",
        "",
        "def sites : List Site :=",
    ]

    for i, s in enumerate(sites):
        addr = expr_to_lean(bind_args(s["addr"], values))
        pred = expr_to_lean(bind_args(s["pred"], values))
        head = "  [ " if i == 0 else "  , "
        lines.append(f"{head}{{ id := {json.dumps(s['id'])}")
        lines.append(f"    , bytes := {int(s['bytes'])}")
        lines.append(f"    , addr := {addr}")
        lines.append(f"    , pred := {pred} }}")
    lines.append("  ]")

    lines += [
        "",
        "/-- The first finding, or `none` when the spec holds. -/",
        "def verdict : Option Finding := coverage launch region sites",
        "",
        "#eval verdict",
        "",
        "/-- Spec P0-3: the launch covers the region exactly once. -/",
        "theorem p0_3_coverage_exactly_once :",
        "    coversExactlyOnce launch region sites = true := by",
        "  native_decide",
        "",
        "#print axioms p0_3_coverage_exactly_once",
        "",
        f"end RKV.{module}",
        "",
    ]
    return "\n".join(lines)
