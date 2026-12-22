"""Turn KIR plus a case file into one Lean 4 file.

The generated file is data, not logic. All of the reasoning lives in
`lean/RKV/`. The generated file binds the kernel, the launch and the region,
then asks Lean for the verdict.

Derived from the design of facebookresearch/lean_kernel_verify (MIT).
"""

from __future__ import annotations

import re

import range_cert
import range_family

import json

import family as family_mod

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
    if op == "ldsLoad":
        return (f".ldsLoad {int(s['site'])} {_opd(s['ptr'])} "
                f"{int(s['bytes'])}")
    if op == "ldsStore":
        # The stored value when the frontend could translate it, so P0-6 can
        # compare two lanes rather than only their dependence. `none` where
        # it could not: that is not a guess, and P0-6 reads it as one.
        val = ("none" if s.get("value") is None
               else f"(some {_opd(s['value'])})")
        return (f".ldsStore {int(s['site'])} {_opd(s['ptr'])} "
                f"{int(s['bytes'])} {val}")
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
    for g in kir.get("lds", []):
        out.append(f"({int(g['reg'])}, ⟨{int(g['buf']) + 1}, 0⟩)")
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


# gfx906 and gfx90a run 64 lanes to a wavefront. RDNA defaults to 32.
_DEFAULT_WAVE = 64


def _lds_starts(kir: dict, case: dict) -> str:
    """Where each buffer starts in one flat LDS byte space."""
    n = len(kir["params"]) + len(kir.get("lds", []))
    starts = [0] * n
    at = 0
    for g in kir.get("lds", []):
        starts[int(g["buf"])] = at
        at += int(g["bytes"])
    return ", ".join(str(x) for x in starts)


def _lds_total(kir: dict) -> int:
    return sum(int(g["bytes"]) for g in kir.get("lds", [])) or 1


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
    # LDS buffers follow the parameters, and the compiler states their size.
    for g in kir.get("lds", []):
        out.append(str(int(g["bytes"])))
    return ", ".join(out)


_LANE_OK = ("invariant", "varying", "unknown")


def _fp_width(kir: dict, site: int) -> int:
    """The stored value's float width at one site, 0 if it stores none.

    A width the slicer could not name is 0, and so is a site with no LDS
    store. Both keep the stricter answer: P0-6 compares bit patterns, and
    may call a fault what a reader of the float would not see.
    """
    for b in kir["blocks"]:
        for st in b["steps"]:
            if st.get("op") == "ldsStore" and int(st["site"]) == site:
                w = int(st.get("fp", 0))
                if w not in (0, 16, 32, 64, 80, 128):
                    raise EmitError(
                        f"the slicer gave an unknown float width {w} "
                        f"for site {site}")
                return w
    return 0


def _lane_dep(kir: dict, site: int) -> str:
    """What the frontend said the lanes store at one site."""
    for b in kir["blocks"]:
        for st in b["steps"]:
            if st.get("op") == "ldsStore" and int(st["site"]) == site:
                dep = st.get("lane", "unknown")
                if dep not in _LANE_OK:
                    raise EmitError(
                        f"the slicer gave an unknown lane dependence "
                        f"{dep!r} for site {site}")
                return dep
    return "unknown"


def _family_lines(kir: dict, case: dict, members: list[dict],
                  want_region: bool, want_sizes: bool) -> list[str]:
    """Emit the family as a list of complete parameter sets.

    Each member is rendered through exactly the functions a single launch
    goes through, on a case built from that member, so a member cannot
    drift from what the same launch would have meant on its own.
    """
    lines = [
        "/-- The launches this verdict covers. A finite, declared set: each",
        "    member is decided on its own, and a verdict over them is not a",
        "    verdict over a range. -/",
        "def family : List Member := [",
    ]
    for i, m in enumerate(members):
        sub = dict(case)
        sub["values"] = m["values"]
        sub["buffers"] = m["buffers"]
        g, b = m["launch"]["grid"], m["launch"]["block"]
        r = m["region"]
        # The case file names the output buffer; the KIR numbers it. The
        # single-launch path resolves it the same way.
        rbuf = (_buffer_index(kir, r["buffer"])
                if want_region and r.get("buffer") else 0)
        sep = "   " if i == 0 else "  ,"
        lines += [
            f"{sep} {{ label  := {json.dumps(m['label'])}",
            f"    , launch := {{ gridX := {int(g[0])}, gridY := {int(g[1])},"
            f" gridZ := {int(g[2])},",
            f"                  blockX := {int(b[0])}, "
            f"blockY := {int(b[1])}, blockZ := {int(b[2])} }}",
            f"    , init   := #[{_init(kir, sub)}]",
            f"    , region := {{ buf := {rbuf}, "
            f"base := {int(r.get('base', 0)) if want_region else 0},",
            "                  elemBytes := "
            f"{int(r.get('elem_bytes', 1)) if want_region else 1},"
            f" count := {int(r.get('count', 0)) if want_region else 0} }}",
            f"    , sizes  := #[{_buf_sizes(kir, sub) if want_sizes else ''}]"
            " }",
        ]
    lines += ["  ]", ""]
    return lines


def emit(kir: dict, case: dict, module: str = "Case",
         specs: list[str] | None = None) -> str:
    """Write the Lean file. `specs` limits which specs it proves."""
    if kir.get("refusals"):
        raise EmitError("cannot emit: the slicer refused this kernel")
    asked = list(specs) if specs is not None else list(case["spec"])
    want3 = "p0_3" in asked
    want1 = "p0_1" in asked
    want2 = "p0_2" in asked
    want4 = "p0_4" in asked
    want6 = "p0_6" in asked
    want7 = "p0_7" in asked
    want8 = "p0_8" in asked
    want13 = "p0_13" in asked
    if (want4 or want6 or want13) and kir.get("lds_refusals"):
        asked_lds = "p0_4" if want4 else ("p0_6" if want6 else "p0_13")
        raise EmitError(
            f"cannot emit spec {asked_lds}: the slicer "
            "refused an LDS address")
    if not (want3 or want1 or want2 or want4 or want6
            or want7 or want8 or want13):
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
        "import RKV.Spec.Race",
        "import RKV.Spec.Init",
        "import RKV.Spec.Family",
        "import RKV.Spec.Range",
        "import RKV.Spec.Linear",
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
    # P0-1 checks against these, and `ldsMap` names them, so P0-4 and P0-6
    # need them too. Emitting them only for P0-1 made a case that asked for
    # P0-4 alone fail on an unknown identifier, which the tool then reported
    # as a FAIL against the kernel. Every example asks for P0-1 as well, so
    # nothing caught it until P0-6 arrived.
    if want1 or want4 or want6 or want13:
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
    lines.append(f"  , sites := #[{names}]")
    # Whether the lanes store the same thing, by site. Only P0-6 reads it.
    # A site with no LDS store reads as `unknown`, which is what an absent
    # entry would mean anyway, so nothing is claimed by omission.
    deps = ["LaneDep." + _lane_dep(kir, i)
            for i in range(len(kir["sites"]))]
    lines.append(f"  , laneDep := #[{', '.join(deps)}]")
    # The stored value's float width, by site, and 0 where it stores no
    # float. A site with no LDS store reads as 0, which is what an absent
    # entry would mean, so nothing is claimed by omission. 0 is also the
    # stricter answer: P0-6 then compares bit patterns.
    fps = [str(_fp_width(kir, i)) for i in range(len(kir["sites"]))]
    lines += [f"  , fpWidth := #[{', '.join(fps)}] }}", ""]

    # A family is a finite, declared set of launches, each decided on its
    # own. It is not a proof over a range, and the wording here must not
    # suggest one: the report says how many launches it covered.
    members = family_mod.expand(case) if case.get("family") else []
    if members:
        lines += _family_lines(kir, case, members, want3,
                               want1 or want4 or want6 or want13)

    if want3:
        lines += [
            "/-- Spec P0-3: the first finding, or `none` when it holds. -/",
            "def verdict3 : Option (String × Finding) := "
            "familyCoverage kernel family fuel",
            "",
        ] if members else [
            "/-- Spec P0-3: the first finding, or `none` when it holds. -/",
            "def verdict3 : Option Finding := "
            "coverage kernel launch region fuel",
            "",
        ]
    if want1:
        lines += [
            "/-- Spec P0-1: the first finding, or `none` when it holds. -/",
            "def verdict1 : Option (String × BoundsFinding) := "
            "familyBounds kernel family fuel",
            "",
        ] if members else [
            "/-- Spec P0-1: the first finding, or `none` when it holds. -/",
            "def verdict1 : Option BoundsFinding := "
            "bounds kernel launch bufSizes fuel",
            "",
        ]
    if want2:
        lines += [
            "/-- Spec P0-2: the first finding, or `none` when it holds. -/",
            "def verdict2 : Option (String × BarrierFinding) := "
            "familyBarriers kernel family fuel",
            "",
        ] if members else [
            "/-- Spec P0-2: the first finding, or `none` when it holds. -/",
            "def verdict2 : Option BarrierFinding := "
            "barriers kernel launch fuel",
            "",
        ]
    if want4 or want6 or want13:
        spec4 = (case["spec"].get("p0_4") or case["spec"].get("p0_6")
                 or case["spec"].get("p0_13") or {})
        wave = int(spec4.get("wave_size", _DEFAULT_WAVE))
        epochs = int(spec4.get("max_epochs", 16))
        if wave <= 0:
            raise EmitError("wave_size must be positive")
        lines += [
            "/-- Lanes of one wavefront run in lockstep, so they are one "
            "unit. -/",
            f"def waveSize : Nat := {wave}",
            "",
            "/-- Room for this many barriers per work item, plus one. -/",
            f"def maxEpochs : Nat := {epochs}",
            "",
            "/-- Where each LDS buffer sits in one flat byte space. -/",
            "def ldsMap : LdsMap :=",
            f"  {{ starts := #[{_lds_starts(kir, case)}]",
            "  , sizes  := bufSizes",
            f"  , total  := {_lds_total(kir)} }}",
            "",
        ]
    if want4:
        lines += [
            "/-- Spec P0-4: the first finding, or `none` when it holds. -/",
            "def verdict4 : Option (String × RaceFinding) :=",
            "  familyRaces kernel family ldsMap waveSize maxEpochs fuel",
            "",
        ] if members else [
            "/-- Spec P0-4: the first finding, or `none` when it holds. -/",
            "def verdict4 : Option RaceFinding :=",
            "  races kernel launch ldsMap waveSize maxEpochs fuel",
            "",
        ]
    if want13:
        if members:
            raise EmitError(
                "cannot emit spec p0_13 for a family: the spec reasons "
                "about one launch at a time")
        lines += [
            "/-- Spec P0-13: the first LDS byte read with no write before "
            "it. -/",
            "def verdict13 : Option UFinding :=",
            "  initFaults kernel launch ldsMap maxEpochs fuel",
            "",
        ]
    if want6:
        lines += [
            "/-- Spec P0-6: the first finding, or `none` when it holds. -/",
            "def verdict6 : Option (String × RaceFinding) :=",
            "  familyLanes kernel family ldsMap waveSize maxEpochs fuel",
            "",
        ] if members else [
            "/-- Spec P0-6: the first finding, or `none` when it holds. -/",
            "def verdict6 : Option RaceFinding :=",
            "  laneConflicts kernel launch ldsMap waveSize maxEpochs fuel",
            "",
        ]

    # Every `#eval` runs before any theorem, so a failing proof still leaves
    # the counterexamples of the other specs in the output.
    if want3:
        lines.append('#eval IO.println ("RKV p0_3 " ++ '
            + ('familyBriefOf briefOf verdict3)' if members
               else 'briefOf verdict3)'))
    if want1:
        lines.append(
            '#eval IO.println ("RKV p0_1 " ++ '
            + ('familyBriefOf boundsBriefOf verdict1)' if members
               else 'boundsBriefOf verdict1)'))
    if want2:
        lines.append(
            '#eval IO.println ("RKV p0_2 " ++ '
            + ('familyBriefOf barrierBriefOf verdict2)' if members
               else 'barrierBriefOf verdict2)'))
    if want4:
        lines.append(
            '#eval IO.println ("RKV p0_4 " ++ '
            + ('familyBriefOf raceBriefOf verdict4)' if members
               else 'raceBriefOf verdict4)'))
    if want13:
        lines.append(
            '#eval IO.println ("RKV p0_13 " ++ uBriefOf verdict13)')
    if want6:
        lines.append(
            '#eval IO.println ("RKV p0_6 " ++ '
            + ('familyBriefOf raceBriefOf verdict6)' if members
               else 'raceBriefOf verdict6)'))
    lines.append("")

    if want3:
        lines += [
            "/-- The launch covers the region exactly once. -/",
            "theorem p0_3_coverage_exactly_once :",
            "    familyCoverageOk kernel family fuel = true := by" if members
            else "    coversExactlyOnce kernel launch region fuel = true := by",
            "  native_decide",
            "",
        ]
    if want1:
        lines += [
            "/-- Every global access of the launch is in bounds. -/",
            "theorem p0_1_accesses_in_bounds :",
            "    familyBoundsOk kernel family fuel = true := by" if members
            else "    allAccessesInBounds kernel launch bufSizes fuel = true := by",
            "  native_decide",
            "",
        ]
    if want2:
        lines += [
            "/-- Every workgroup's work items agree on their barriers. -/",
            "theorem p0_2_barriers_agree :",
            "    familyBarriersOk kernel family fuel = true := by" if members
            else "    barriersAgree kernel launch fuel = true := by",
            "  native_decide",
            "",
        ]
    if want4:
        lines += [
            "/-- No two wavefronts touch one LDS byte in one epoch with a "
            "write among them. -/",
            "theorem p0_4_lds_race_free :",
            ("    familyRacesOk kernel family ldsMap waveSize maxEpochs "
             "fuel = true := by") if members else
            ("    ldsRaceFree kernel launch ldsMap waveSize maxEpochs fuel "
             "= true := by"),
            "  native_decide",
            "",
        ]
    if want6:
        lines += [
            "/-- No two lanes of one wavefront write one LDS byte at one "
            "instruction, where the hardware fixes no order. -/",
            "theorem p0_6_lane_write_safe :",
            ("    familyLanesOk kernel family ldsMap waveSize maxEpochs "
             "fuel = true := by") if members else
            ("    laneWriteSafe kernel launch ldsMap waveSize maxEpochs "
             "fuel = true := by"),
            "  native_decide",
            "",
        ]
    if want13:
        lines += [
            "/-- Every LDS byte the launch reads was written before the "
            "read. -/",
            "theorem p0_13_lds_read_after_write :",
            "    ldsInitSafe kernel launch ldsMap maxEpochs fuel = true "
            ":= by",
            "  native_decide",
            "",
        ]
    if want3:
        lines.append("#print axioms p0_3_coverage_exactly_once")
    if want1:
        lines.append("#print axioms p0_1_accesses_in_bounds")
    if want2:
        lines.append("#print axioms p0_2_barriers_agree")
    if want4:
        lines.append("#print axioms p0_4_lds_race_free")
    if want13:
        lines.append("#print axioms p0_13_lds_read_after_write")
    if want6:
        lines.append("#print axioms p0_6_lane_write_safe")
    if want7:
        # P0-7 reasons about every work item a launch admits, so it needs
        # a certificate rather than one context. A case file with a family
        # declares several launches, and the verdict has to cover each of
        # them, so each gets its own certificate. `range_cert` builds
        # them; Lean alone decides whether they hold.
        try:
            if members:
                entries = range_cert.from_family(kir, case, members)
                inits = [_init(kir, e["case"]) for e in entries]
                body = range_cert.emit_family(entries, inits)
            else:
                got = range_cert.from_case(kir, case)
                body = range_cert.emit(got["cert"], got["sym"],
                                       got["sizes"])
        except range_cert.Declined as why:
            raise EmitError(
                f"cannot emit spec p0_7: the range analysis refused this "
                f"kernel: {why}") from why
        lines.append("")
        lines.append(body)
    if want8:
        # P0-8 reasons about a *range* of launches. Every bound it uses
        # moves with the launch's own argument, so one check covers the
        # whole range rather than a list of its members. The reading is
        # mechanical and refuses rather than guesses.
        try:
            cert = range_family.read(kir, case)
            body = range_family.emit(cert)
        except range_family.Declined as why:
            raise EmitError(
                f"cannot emit spec p0_8: the range analysis refused this "
                f"kernel: {why}") from why
        lines.append("")
        lines.append(body)

    lines += ["", f"end RKV.{module}", ""]
    return "\n".join(lines)


_COUNTER = {"vm": "Counter.vm", "lgkm": "Counter.lgkm",
            "both": "Counter.both", "vs": "Counter.vs",
            # gfx12: the two halves of the old shared lgkmcnt.
            "dscnt": "Counter.ds", "kmcnt": "Counter.km"}
_CLS = {"ds": "LgkmClass.ds", "smem": "LgkmClass.smem",
        "flat": "LgkmClass.flat", "vmem": "LgkmClass.none",
        # gfx12 counters carry no class: each is a queue of its own.
        None: "LgkmClass.none"}


def _lean_str(s: str) -> str:
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def _nat_array(xs) -> str:
    return "#[" + ", ".join(str(int(x)) for x in xs) + "]"


def _wstep(s: dict) -> str:
    k = s["k"]
    if k == "use":
        return f".use {_nat_array(s['uses'])} {int(s['site'])}"
    if k == "wait":
        def opt(v):
            v = int(v)
            return "none" if v < 0 else f"(some {v})"
        return (f".wait {opt(s['vm'])} {opt(s['lgkm'])} "
                f"{opt(s.get('ds', -1))} {opt(s.get('km', -1))} "
                f"{int(s['site'])}")
    if k == "mem":
        c = _COUNTER[s["counter"]]
        cls = _CLS[s["cls"]]
        return (f".mem {c} {cls} {_nat_array(s['defs'])} "
                f"{_nat_array(s['uses'])} {int(s['site'])}")
    raise EmitError(f"unknown WIR step {k!r}")



def emit_footprint(kir: dict, case: dict, fuel: int | None = None) -> str:
    """A module that prints what one launch touches, per buffer.

    P0-17 does not need a new kernel literal: P0-1's is the same one, and
    writing a second emitter for it would be two things to keep in step.
    So this reuses `emit` and keeps everything down to the kernel, then
    replaces the verdict section with the footprint.

    The split is by `def verdict`, which is the first definition after the
    kernel in every module `emit` writes. A module without one would be a
    module that asked for no spec, and `emit` refuses that already.
    """
    text = emit(kir, case, module="Foot", specs=["p0_1"])
    cut = text.find("\ndef verdict")
    if cut < 0:
        raise EmitError("emit wrote no verdict, so P0-17 cannot find the "
                        "end of the kernel")
    head = text[:cut]
    # A doc comment belongs to the declaration after it, so cutting at the
    # declaration leaves the comment behind with nothing to document, and
    # Lean then reads the next command as part of it.
    head = re.sub(r"\n/--(?:[^-]|-(?!/))*-/\s*$", "\n", head)
    head = head.replace("import RKV.Spec.Coverage",
                        "import RKV.Spec.Coverage\nimport RKV.Spec.Footprint",
                        1)
    if fuel is not None:
        head = re.sub(r"^def fuel : Nat := \d+$", f"def fuel : Nat := {fuel}",
                      head, count=1, flags=re.M)
    return head + "\n".join([
        "",
        "-- P0-17: what this launch touches, per buffer. The bounds check",
        "-- throws these accesses away; this keeps them.",
        "open RKV.Footprint",
        "",
        "def foot : Except Err (Array BufFoot) :=",
        "  footprintOf kernel launch bufSizes.size fuel",
        "",
        '#eval IO.println ("RKV p0_17 " ++ footBrief foot)',
        "",
    ])


def emit_wir(wir: dict, module: str = "Wait", fuel: int = 200) -> str:
    """One Lean file proving spec P0-5 for one kernel's ISA."""
    if wir.get("refusals"):
        raise EmitError(
            f"cannot emit spec p0_5: {wir['refusals'][0]['reason']}")
    if not wir["blocks"]:
        raise EmitError("cannot emit spec p0_5: the kernel body is empty")

    lines = [
        "/- Generated by rkv.py. Do not edit. -/",
        "import RKV.Spec.Waitcnt",
        "",
        f"namespace RKV.{module}",
        "open RKV",
        "",
        "-- The block table is one large literal, so the elaborator needs",
        "-- more room than its default.",
        "set_option maxRecDepth 100000",
        "",
        f"/-- {wir['kernel']}, from its {wir.get('family', 'gfx9')} ISA. -/",
        "def wir : Wir :=",
        f"  {{ nregs := {int(wir['nregs'])}",
        f"  , entry := {int(wir['entry'])}",
        "  , blocks := #[",
    ]
    rows = []
    for b in wir["blocks"]:
        steps = ", ".join(_wstep(s) for s in b["steps"])
        rows.append(f"      {{ steps := #[{steps}]"
                    f", succs := {_nat_array(b['succs'])}"
                    f", preds := {_nat_array(b['preds'])} }}")
    lines.append(",\n".join(rows))
    lines += [
        "    ]",
        "  , sites := #[" + ", ".join(_lean_str(s) for s in wir["sites"])
        + "]",
        "  , regs := #[" + ", ".join(_lean_str(s) for s in wir["regs"])
        + "]",
        # Only the wording of a finding depends on this, never a verdict.
        f"  , gfx12 := {'true' if wir.get('family') == 'gfx12' else 'false'}"
        " }",
        "",
        f"/-- Rounds the fixpoint may take before it is called stuck. -/",
        f"def fuel : Nat := {int(fuel)}",
        "",
        "/-- Spec P0-5: the first finding, or `none` when it holds. -/",
        "def verdict5 : Option WaitFinding := waitcnt wir fuel",
        "",
        '#eval IO.println ("RKV p0_5 " ++ waitBriefOf verdict5)',
        "",
        "/-- No register is read before a wait covers the load that fills",
        "    it, on any path. This holds for every launch and every",
        "    argument: it is a property of the code. -/",
        "theorem p0_5_waits_cover_uses :",
        "    waitsCoverUses wir fuel = true := by",
        "  native_decide",
        "",
        "#print axioms p0_5_waits_cover_uses",
        "",
        f"end RKV.{module}",
        "",
    ]
    return "\n".join(lines)
