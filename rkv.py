#!/usr/bin/env python3
"""rocm-kernel-verify -- check AMDGPU kernels against Lean specs.

Commands:
  build     compile the Lean library in lean/RKV
  extract   slice an .ll file into KIR JSON
  emit      turn KIR plus a case file into one Lean file
  check     do all of the above, run Lean, and print a verdict

Verdicts:
  PASS       Lean proved the spec for this case.
  FAIL       Lean found a counterexample. The report names it.
  UNDECIDED  The frontend refused part of the kernel. Nothing was proved.
  ERROR      The tool, the case or the environment must be fixed.

Standard library only. Python 3.10 or newer.
"""

from __future__ import annotations

import argparse
import json
import os
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT / "frontend"))

import emit_lean  # noqa: E402
import llir  # noqa: E402
import slicing as slicer  # noqa: E402

LEAN_DIR = ROOT / "lean"
BUILD_DIR = LEAN_DIR / ".build"
MODULES = ["RKV/Ops.lean", "RKV/Kir.lean", "RKV/Spec/Coverage.lean"]

VERSION = "0.2.0"

PASS, FAIL, UNDECIDED, ERROR = "PASS", "FAIL", "UNDECIDED", "ERROR"


# ----------------------------------------------------------------- plumbing


def _lean_env() -> dict[str, str]:
    env = dict(os.environ)
    prev = env.get("LEAN_PATH")
    env["LEAN_PATH"] = f"{BUILD_DIR}:{prev}" if prev else str(BUILD_DIR)
    return env


def _run_lean(path: pathlib.Path, olean: pathlib.Path | None,
              cwd: pathlib.Path, timeout: int) -> subprocess.CompletedProcess:
    cmd = ["lean", str(path)]
    if olean is not None:
        olean.parent.mkdir(parents=True, exist_ok=True)
        cmd += ["-o", str(olean)]
    return subprocess.run(cmd, cwd=cwd, env=_lean_env(), timeout=timeout,
                          capture_output=True, text=True)


def cmd_build(args) -> int:
    BUILD_DIR.mkdir(parents=True, exist_ok=True)
    for rel in MODULES:
        src = LEAN_DIR / rel
        olean = BUILD_DIR / rel.replace(".lean", ".olean")
        r = _run_lean(pathlib.Path(rel), olean, LEAN_DIR, args.timeout)
        if r.returncode != 0 or r.stdout.strip():
            sys.stderr.write(r.stdout + r.stderr)
            if r.returncode != 0:
                print(f"{ERROR}: building {rel} failed")
                return 1
        print(f"built {rel}")
    return 0


def load_case(path: pathlib.Path) -> dict:
    case = json.loads(path.read_text())
    for key in ("case", "kernel", "ir", "args", "launch", "values", "spec"):
        if key not in case:
            raise SystemExit(f"{ERROR}: case file has no {key!r}")
    return case


def do_extract(case: dict, base: pathlib.Path) -> dict:
    ir_path = (base / case["ir"]) if not os.path.isabs(case["ir"]) \
        else pathlib.Path(case["ir"])
    if not ir_path.exists():
        raise SystemExit(f"{ERROR}: IR file not found: {ir_path}")
    funcs = llir.parse_module(ir_path.read_text())
    fn = funcs.get(case["kernel"])
    if fn is None:
        raise SystemExit(
            f"{ERROR}: kernel {case['kernel']!r} not in {ir_path} "
            f"(found: {', '.join(sorted(funcs)) or 'nothing'})")
    names = {i: n for i, n in enumerate(case["args"])}
    if len(names) != len(fn.params):
        raise SystemExit(
            f"{ERROR}: case lists {len(names)} arguments but the kernel takes "
            f"{len(fn.params)}")
    kir = slicer.build_kir(fn, names)
    kir["target"] = case.get("target", "")
    return kir


def cmd_extract(args) -> int:
    case = load_case(pathlib.Path(args.case))
    kir = do_extract(case, ROOT)
    out = json.dumps(kir, indent=2)
    if args.out:
        pathlib.Path(args.out).write_text(out + "\n")
        print(f"wrote {args.out}: {len(kir['sites'])} sites, "
              f"{len(kir['blocks'])} blocks, "
              f"{len(kir['refusals'])} refusals")
    else:
        print(out)
    return 0


def cmd_emit(args) -> int:
    case = load_case(pathlib.Path(args.case))
    kir = json.loads(pathlib.Path(args.kir).read_text()) if args.kir \
        else do_extract(case, ROOT)
    src = emit_lean.emit(kir, case, module=args.module)
    pathlib.Path(args.out).write_text(src)
    print(f"wrote {args.out}")
    return 0


# -------------------------------------------------------------------- check


_AX = re.compile(r"depends on axioms: \[([^\]]*)\]", re.S)

# The three axioms of Lean's own logic. They are sound and carry no runtime.
_STANDARD_AXIOMS = {"propext", "Classical.choice", "Quot.sound"}

# What `native_decide` adds. Lean 4.34 and earlier name it `Lean.ofReduceBool`.
# Lean 4.35 and later mint one axiom per theorem, named
# `<thm>._native.native_decide.ax_<n>_<n>`.
_NATIVE_AXIOM = re.compile(r"(^Lean\.ofReduceBool$|_native\.native_decide\.ax)")


def _classify(r: subprocess.CompletedProcess) -> tuple[str, list[str]]:
    """Map Lean's output to a verdict plus the lines worth reporting."""
    out = r.stdout + r.stderr
    notes: list[str] = []

    finding = None
    for line in out.splitlines():
        s = line.strip()
        if s.startswith("some (") or s == "none":
            finding = s
        if "error" in s.lower():
            notes.append(s)

    if "sorryAx" in out:
        # A failed `native_decide` leaves `sorryAx` behind. Never call that a
        # PASS, whatever else the output says.
        if finding and finding != "none":
            notes.insert(0, f"counterexample: {finding}")
        return FAIL, notes + ["proof term depends on sorryAx"]

    if r.returncode != 0 or re.search(r":\s*error:", out):
        if "native_decide evaluated" in out or "evaluated that the proposition" in out:
            if finding and finding != "none":
                notes.insert(0, f"counterexample: {finding}")
            return FAIL, notes
        return ERROR, notes

    m = _AX.search(out)
    if not m:
        return ERROR, notes + ["no `#print axioms` line in Lean output"]
    axioms = [a.strip() for a in m.group(1).replace("\n", " ").split(",")
              if a.strip()]
    native = [a for a in axioms if _NATIVE_AXIOM.search(a)]
    extra = [a for a in axioms
             if a not in _STANDARD_AXIOMS and a not in native]
    if extra:
        return ERROR, notes + [f"unexpected axioms: {extra}"]
    if finding is not None and finding != "none":
        # The theorem passed but the evaluator disagrees. Never report PASS.
        return ERROR, notes + [
            "the proof succeeded but `#eval verdict` reported "
            f"{finding}; the two disagree"]
    notes.append(f"trust base: native_decide ({native[0]})" if native
                 else "trust base: the Lean kernel only")
    notes.append("eval cross-check: verdict = none")
    return PASS, notes


def cmd_check(args) -> int:
    case_path = pathlib.Path(args.case)
    case = load_case(case_path)
    report: dict[str, object] = {"case": case["case"],
                                 "kernel": case["kernel"],
                                 "target": case.get("target", ""),
                                 "spec": "P0-3 output coverage exactly once"}

    if cmd_build(args) != 0:
        report["verdict"] = ERROR
        report["notes"] = ["the Lean library did not build"]
        return _finish(report, args)

    kir = do_extract(case, ROOT)
    report["sites"] = len(kir["sites"])
    report["blocks"] = len(kir["blocks"])
    report["refusals"] = kir["refusals"]

    if kir["refusals"]:
        report["verdict"] = UNDECIDED
        report["notes"] = ["the slicer refused this kernel; "
                           "nothing was proved"]
        return _finish(report, args)
    if not kir["sites"]:
        report["verdict"] = UNDECIDED
        report["notes"] = ["the kernel has no global store to check"]
        return _finish(report, args)

    gen = pathlib.Path(args.gen or (case_path.parent / "Case.lean"))
    gen.write_text(emit_lean.emit(kir, case, module=args.module))
    report["generated"] = str(gen.relative_to(ROOT)) \
        if gen.is_relative_to(ROOT) else str(gen)

    try:
        r = _run_lean(gen.resolve(), None, LEAN_DIR, args.timeout)
    except subprocess.TimeoutExpired:
        report["verdict"] = ERROR
        report["notes"] = [f"lean timed out after {args.timeout}s"]
        return _finish(report, args)

    verdict, notes = _classify(r)
    report["verdict"] = verdict
    report["notes"] = notes
    if args.verbose:
        report["lean_output"] = (r.stdout + r.stderr).strip()
    return _finish(report, args)


def _finish(report: dict, args) -> int:
    if args.json:
        print(json.dumps(report, indent=2))
    else:
        print(f"case     : {report['case']}")
        print(f"kernel   : {report['kernel']}  ({report.get('target','')})")
        print(f"spec     : {report['spec']}")
        print(f"sites    : {report.get('sites', 0)}"
              + (f"   blocks: {report['blocks']}" if "blocks" in report
                 else ""))
        print(f"verdict  : {report['verdict']}")
        for n in report.get("notes", []):
            print(f"  - {n}")
        for ref in report.get("refusals", []):
            print(f"  refused {ref.get('id','')}: {ref['reason']}")
            if ref.get("where"):
                print(f"      {ref['where']}")
        if report.get("lean_output"):
            print("--- lean ---")
            print(report["lean_output"])
    return 0 if report["verdict"] == PASS else 1


# --------------------------------------------------------------------- main


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="rkv")
    ap.add_argument("--version", action="version",
                    version=f"rocm-kernel-verify {VERSION}")
    ap.add_argument("--timeout", type=int, default=900,
                    help="seconds allowed for one lean invocation")
    sub = ap.add_subparsers(dest="cmd", required=True)

    b = sub.add_parser("build", help="compile lean/RKV")
    b.set_defaults(func=cmd_build)

    e = sub.add_parser("extract", help="slice an .ll into KIR JSON")
    e.add_argument("--case", required=True)
    e.add_argument("-o", "--out")
    e.set_defaults(func=cmd_extract)

    m = sub.add_parser("emit", help="KIR plus case -> Lean")
    m.add_argument("--case", required=True)
    m.add_argument("--kir")
    m.add_argument("-o", "--out", required=True)
    m.add_argument("--module", default="Case")
    m.set_defaults(func=cmd_emit)

    c = sub.add_parser("check", help="extract, emit, run Lean, report")
    c.add_argument("--case", required=True)
    c.add_argument("--gen")
    c.add_argument("--module", default="Case")
    c.add_argument("--json", action="store_true")
    c.add_argument("-v", "--verbose", action="store_true")
    c.set_defaults(func=cmd_check)

    args = ap.parse_args(argv)
    try:
        return args.func(args)
    except slicer.Refusal as r:
        print(f"{UNDECIDED}: {r}")
        return 1
    except llir.ParseError as p:
        print(f"{ERROR}: cannot parse the IR: {p}")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
