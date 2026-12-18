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
    if op == "load":
        return (f".load {int(s['site'])} {_opd(s['ptr'])} "
                f"{int(s['bytes'])}")
    if op == "barrier":
        return f".barrier {int(s['site'])}"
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


def _buf_sizes(kir: dict, case: dict) -> str:
    """Buffer size in bytes, indexed by kernel parameter position."""
    buffers = case.get("buffers", {})
    out = []
    for p in kir["params"]:
        if not p["is_ptr"]:
            out.append("0")
            continue
        b = buffers.get(p["name"])
        if b is None or "bytes" not in b:
            raise EmitError(
                f"spec p0_1 needs a size for buffer {p['name']!r}; "
                f"add it under \"buffers\" in the case file")
        out.append(str(int(b["bytes"])))
    return ", ".join(out)


def emit(kir: dict, case: dict, module: str = "Case",
         specs: list[str] | None = None) -> str:
    """Write the Lean file. `specs` limits which specs it proves."""
    if kir.get("refusals"):
        raise EmitError("cannot emit: the slicer refused this kernel")
    asked = list(specs) if specs is not None else list(case["spec"])
    want3 = "p0_3" in asked
    want1 = "p0_1" in asked
    want2 = "p0_2" in asked
    if not (want3 or want1 or want2):
        raise EmitError("the case file requests no spec")
    if want1 and kir.get("load_refusals"):
        raise EmitError(
            "cannot emit spec p0_1: the slicer refused a load address")
    grid = case["launch"]["grid"]
    block = case["launch"]["block"]
    fuel = int(case.get("fuel", DEFAULT_FUEL))
    spec = case["spec"].get("p0_3") or {}
    buf = _buffer_index(kir, spec["buffer"]) if want3 else 0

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
        "import RKV.Spec.Bounds",
        "import RKV.Spec.Barrier",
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
    ]
    if want3:
        lines += [
            "def region : Region :=",
            f"  {{ buf := {buf}, base := {int(spec['base'])},",
            f"    elemBytes := {int(spec['elem_bytes'])}, "
            f"count := {int(spec['count'])} }}",
            "",
        ]
    if want1:
        lines += [
            "def bufSizes : BufSizes :=",
            f"  #[{_buf_sizes(kir, case)}]",
            "",
        ]
    lines += [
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
    lines += [f"  , sites := #[{names}] }}", ""]

    if want3:
        lines += [
            "/-- Spec P0-3: the first finding, or `none` when it holds. -/",
            "def verdict3 : Option Finding := "
            "coverage kernel launch region fuel",
            "",
        ]
    if want1:
        lines += [
            "/-- Spec P0-1: the first finding, or `none` when it holds. -/",
            "def verdict1 : Option BoundsFinding := "
            "bounds kernel launch bufSizes fuel",
            "",
        ]
    if want2:
        lines += [
            "/-- Spec P0-2: the first finding, or `none` when it holds. -/",
            "def verdict2 : Option BarrierFinding := "
            "barriers kernel launch fuel",
            "",
        ]

    # Every `#eval` runs before any theorem, so a failing proof still leaves
    # the counterexamples of the other specs in the output.
    if want3:
        lines.append('#eval IO.println ("RKV p0_3 " ++ briefOf verdict3)')
    if want1:
        lines.append(
            '#eval IO.println ("RKV p0_1 " ++ boundsBriefOf verdict1)')
    if want2:
        lines.append(
            '#eval IO.println ("RKV p0_2 " ++ barrierBriefOf verdict2)')
    lines.append("")

    if want3:
        lines += [
            "/-- The launch covers the region exactly once. -/",
            "theorem p0_3_coverage_exactly_once :",
            "    coversExactlyOnce kernel launch region fuel = true := by",
            "  native_decide",
            "",
        ]
    if want1:
        lines += [
            "/-- Every global access of the launch is in bounds. -/",
            "theorem p0_1_accesses_in_bounds :",
            "    allAccessesInBounds kernel launch bufSizes fuel = true := by",
            "  native_decide",
            "",
        ]
    if want2:
        lines += [
            "/-- Every workgroup's work items agree on their barriers. -/",
            "theorem p0_2_barriers_agree :",
            "    barriersAgree kernel launch fuel = true := by",
            "  native_decide",
            "",
        ]
    if want3:
        lines.append("#print axioms p0_3_coverage_exactly_once")
    if want1:
        lines.append("#print axioms p0_1_accesses_in_bounds")
    if want2:
        lines.append("#print axioms p0_2_barriers_agree")
    lines += ["", f"end RKV.{module}", ""]
    return "\n".join(lines)
