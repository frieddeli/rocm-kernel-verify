"""Turn KIR plus a case file into one Lean 4 file.

The generated file is data, not logic. All of the reasoning lives in
`lean/RKV/`. The generated file binds the kernel, the launch and the region,
then asks Lean for the verdict.

Derived from the design of facebookresearch/lean_kernel_verify (MIT).
"""

from __future__ import annotations

import json

MASK64 = (1 << 64) - 1

_SYM = {"bx": "gx", "by": "gy", "bz": "gz",
        "tx": "lx", "ty": "ly", "tz": "lz"}

_BIN = {"add": "add", "sub": "sub", "mul": "mul", "shl": "shl",
        "lshr": "lshr", "ashr": "ashr", "and": "and_", "or": "or_",
        "xor": "xor_", "udiv": "udiv", "sdiv": "sdiv", "urem": "urem",
        "srem": "srem", "smin": "smin", "smax": "smax", "umin": "umin",
        "umax": "umax"}

_CMP = {"eq", "ne", "slt", "sle", "sgt", "sge", "ult", "ule", "ugt", "uge"}

DEFAULT_FUEL = 100000


class EmitError(Exception):
    pass


def _opd(o: dict) -> str:
    if "r" in o:
        return f"(.reg {int(o['r'])})"
    return f"(.imm {int(o['i']) & MASK64})"


def _step(s: dict) -> str:
    op = s.get("op")
    if op == "store":
        return (f".store {int(s['site'])} {_opd(s['ptr'])} "
                f"{int(s['bytes'])}")
    dst = int(s["dst"])
    if op == "sym":
        sym = _SYM.get(s["sym"])
        if sym is None:
            raise EmitError(f"unknown launch symbol {s['sym']!r}")
        return f".assign {dst} (.sym .{sym})"
    if op == "bin":
        kind = _BIN.get(s["kind"])
        if kind is None:
            raise EmitError(f"unknown binary op {s['kind']!r}")
        return (f".assign {dst} (.bin .{kind} {int(s['w'])} "
                f"{_opd(s['a'])} {_opd(s['b'])})")
    if op == "cast":
        if s["kind"] not in ("zext", "sext", "trunc"):
            raise EmitError(f"unknown cast {s['kind']!r}")
        return (f".assign {dst} (.cast .{s['kind']} {int(s['frm'])} "
                f"{int(s['w'])} {_opd(s['a'])})")
    if op == "icmp":
        if s["kind"] not in _CMP:
            raise EmitError(f"unknown compare {s['kind']!r}")
        return (f".assign {dst} (.icmp .{s['kind']} {int(s['w'])} "
                f"{_opd(s['a'])} {_opd(s['b'])})")
    if op == "sel":
        return (f".assign {dst} (.sel {_opd(s['c'])} {_opd(s['a'])} "
                f"{_opd(s['b'])})")
    if op == "gep":
        return (f".assign {dst} (.gep {_opd(s['base'])} {_opd(s['idx'])} "
                f"{int(s['idxw'])} {int(s['scale'])} "
                f"{int(s['off']) & MASK64})")
    raise EmitError(f"unknown step {op!r}")


def _term(t: dict) -> str:
    kind = t["t"]
    if kind == "ret":
        return ".ret"
    if kind == "jmp":
        return f".jmp {int(t['b'])}"
    if kind == "br":
        return f".br {_opd(t['c'])} {int(t['then'])} {int(t['else'])}"
    raise EmitError(f"unknown terminator {kind!r}")


def _block(b: dict) -> list[str]:
    phis = ", ".join(
        "{ dst := %d, arms := #[%s] }"
        % (int(p["dst"]),
           ", ".join(f"({int(a[0])}, {_opd(a[1])})" for a in p["arms"]))
        for p in b["phis"])
    steps = ", ".join(_step(s) for s in b["steps"])
    return [f"    {{ phis := #[{phis}]",
            f"    , steps := #[{steps}]",
            f"    , term := {_term(b['term'])} }}"]


def _init(kir: dict, case: dict) -> str:
    values = case["values"]
    out = []
    for p in kir["params"]:
        if p["is_ptr"]:
            out.append(f"({int(p['reg'])}, ⟨{int(p['index']) + 1}, 0⟩)")
        else:
            name = p["name"]
            if name not in values:
                raise EmitError(
                    f"case file has no value for argument {name!r}")
            out.append(f"({int(p['reg'])}, ⟨0, {int(values[name]) & MASK64}⟩)")
    return ", ".join(out)


def _buffer_index(kir: dict, name: str) -> int:
    for p in kir["params"]:
        if p["name"] == name:
            if not p["is_ptr"]:
                raise EmitError(f"argument {name!r} is not a pointer")
            return int(p["index"])
    raise EmitError(f"the kernel has no argument named {name!r}")


def emit(kir: dict, case: dict, module: str = "Case") -> str:
    if kir.get("refusals"):
        raise EmitError("cannot emit: the slicer refused this kernel")
    spec = case["spec"]["p0_3"]
    grid = case["launch"]["grid"]
    block = case["launch"]["block"]
    fuel = int(case.get("fuel", DEFAULT_FUEL))
    buf = _buffer_index(kir, spec["buffer"])

    lines = [
        "/-",
        "  GENERATED FILE. Do not edit.",
        f"  Produced by rocm-kernel-verify from case {case['case']!r}.",
        "",
        f"  kernel      : {case['kernel']}",
        f"  target      : {case['target']}",
        f"  IR          : {case['ir']}",
        f"  store sites : {len(kir['sites'])}",
        f"  KIR         : {len(kir['blocks'])} blocks, "
        f"{sum(len(b['steps']) for b in kir['blocks'])} steps, "
        f"{kir['nregs']} registers",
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
        f"def fuel : Nat := {fuel}",
        "",
        "def launch : Launch :=",
        f"  {{ gridX := {grid[0]}, gridY := {grid[1]}, gridZ := {grid[2]},",
        f"    blockX := {block[0]}, blockY := {block[1]}, "
        f"blockZ := {block[2]} }}",
        "",
        "def region : Region :=",
        f"  {{ buf := {buf}, base := {int(spec['base'])},",
        f"    elemBytes := {int(spec['elem_bytes'])}, "
        f"count := {int(spec['count'])} }}",
        "",
        "def kernel : Kernel :=",
        f"  {{ nregs := {int(kir['nregs'])}",
        f"  , init := #[{_init(kir, case)}]",
        f"  , entry := {int(kir['entry'])}",
        "  , blocks := #[",
    ]

    for i, b in enumerate(kir["blocks"]):
        body = _block(b)
        sep = "   " if i == 0 else "  ,"
        lines.append(f"{sep} -- block {i}")
        lines.extend(body)
    lines.append("    ]")

    names = ", ".join(json.dumps(s) for s in kir["sites"])
    lines += [
        f"  , sites := #[{names}] }}",
        "",
        "/-- The first finding, or `none` when the spec holds. -/",
        "def verdict : Option Finding := coverage kernel launch region fuel",
        "",
        "#eval verdict",
        "",
        "/-- Spec P0-3: the launch covers the region exactly once. -/",
        "theorem p0_3_coverage_exactly_once :",
        "    coversExactlyOnce kernel launch region fuel = true := by",
        "  native_decide",
        "",
        "#print axioms p0_3_coverage_exactly_once",
        "",
        f"end RKV.{module}",
        "",
    ]
    return "\n".join(lines)
