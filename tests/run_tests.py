#!/usr/bin/env python3
"""Test suite for rocm-kernel-verify. Standard library only.

  python3 tests/run_tests.py            # everything, Lean included
  python3 tests/run_tests.py --fast     # frontend only, no Lean

A verifier that can only say PASS is worthless, so most of these tests check
that the tool says FAIL or UNDECIDED when it should.
"""

from __future__ import annotations

import argparse
import json
import pathlib
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "frontend"))

import llir  # noqa: E402
import slicing as slicer  # noqa: E402

GOOD_LL = ROOT / "examples/splitk/splitk.gfx906.ll"
GOOD_CASE = ROOT / "examples/splitk/case.json"
BUG_CASE = ROOT / "examples/splitk-bug/case.json"
LOOP_CASE = ROOT / "tests/fixtures/loop_store_case.json"
ARGS = {0: "A", 1: "B", 2: "dst", 3: "M", 4: "N", 5: "K", 6: "ldd",
        7: "kt_per", 8: "dst_z_stride"}

failures: list[str] = []
passed = 0


def check(name: str, cond: bool, detail: str = "") -> None:
    global passed
    if cond:
        passed += 1
        print(f"  ok   {name}")
    else:
        failures.append(f"{name}: {detail}")
        print(f"  FAIL {name}  {detail}")


def run_rkv(case: pathlib.Path, module: str = "T") -> dict:
    with tempfile.TemporaryDirectory() as td:
        gen = pathlib.Path(td) / f"{module}.lean"
        r = subprocess.run(
            [sys.executable, "-I", str(ROOT / "rkv.py"), "check",
             "--case", str(case), "--gen", str(gen),
             "--module", module, "--json"],
            capture_output=True, text=True, cwd=ROOT)
    out = r.stdout
    start = out.find("{")
    if start < 0:
        return {"verdict": "ERROR", "notes": [out + r.stderr]}
    try:
        return json.loads(out[start:])
    except json.JSONDecodeError:
        return {"verdict": "ERROR", "notes": [out + r.stderr]}


def mutate(base: pathlib.Path, **changes) -> pathlib.Path:
    """Write a copy of a case file with some fields replaced."""
    c = json.loads(base.read_text())
    for dotted, value in changes.items():
        node = c
        parts = dotted.split(".")
        for p in parts[:-1]:
            node = node[p]
        node[parts[-1]] = value
    c["case"] = "mutated-" + "-".join(changes)
    out = pathlib.Path(tempfile.mkdtemp()) / "case.json"
    out.write_text(json.dumps(c))
    return out


# ------------------------------------------------------------- frontend


def test_parser() -> None:
    print("parser")
    fn = llir.parse_module(GOOD_LL.read_text())["splitk_kernel"]
    check("entry block resolved", fn.entry != "0", f"entry={fn.entry}")
    check("parameter count", len(fn.params) == 9, str(len(fn.params)))
    check("pointer params tagged addrspace 1",
          all(p.addrspace == 1 for p in fn.params if p.ty == "ptr"))
    ops = [i.op for b in fn.blocks.values() for i in b.instrs]
    check("no unparsed integer ops",
          all(i.op != "opaque" or i.raw.split()[2] in ("fmul", "fadd")
              for b in fn.blocks.values() for i in b.instrs
              if i.op == "opaque"),
          "an integer instruction was left opaque")
    gstores = [i for b in fn.blocks.values() for i in b.instrs
               if i.op == "store" and i.attrs.get("addrspace") == 1]
    check("16 global stores", len(gstores) == 16, str(len(gstores)))
    check("debug lines present", len(fn.dbg_line) > 0)
    check("store maps to a source line",
          fn.line_of(gstores[0]) is not None)
    check("ops seen", "gep" in ops and "phi" in ops)


def test_slicer() -> None:
    print("slicer")
    fn = llir.parse_module(GOOD_LL.read_text())["splitk_kernel"]
    loops = slicer.loop_blocks(fn)
    check("loops detected", len(loops) >= 1, str(sorted(loops)))
    kir = slicer.slice_stores(fn, ARGS)
    check("16 sites sliced", len(kir["sites"]) == 16,
          str(len(kir["sites"])))
    check("no refusals", not kir["refusals"],
          json.dumps(kir["refusals"][:1]))
    check("all sites write dst",
          all(s["buffer"] == "dst" for s in kir["sites"]))
    check("site ids carry the source line",
          all(":" in s["id"] for s in kir["sites"]))
    # A pointer argument must never be read as an integer.
    try:
        env = slicer.build_env(fn, ARGS)
        slicer.value(env, "%2", 64)
        check("pointer as integer refused", False, "no refusal raised")
    except slicer.Refusal:
        check("pointer as integer refused", True)


def test_refusal_fixture() -> None:
    print("refusal fixture")
    ll = (ROOT / "tests/fixtures/loop_store.ll").read_text()
    fn = llir.parse_module(ll)["loop_store"]
    kir = slicer.slice_stores(fn, {0: "dst", 1: "n"})
    check("store in a loop is refused",
          len(kir["sites"]) == 0 and len(kir["refusals"]) == 1,
          f"sites={len(kir['sites'])} refusals={len(kir['refusals'])}")
    if kir["refusals"]:
        check("refusal names the reason",
              "loop" in kir["refusals"][0]["reason"],
              kir["refusals"][0]["reason"])


def test_emitter() -> None:
    print("emitter")
    sys.path.insert(0, str(ROOT / "frontend"))
    import emit_lean
    fn = llir.parse_module(GOOD_LL.read_text())["splitk_kernel"]
    kir = slicer.slice_stores(fn, ARGS)
    case = json.loads(GOOD_CASE.read_text())
    src = emit_lean.emit(kir, case)
    check("generated file imports the spec",
          "import RKV.Spec.Coverage" in src)
    check("generated file marks itself generated", "GENERATED FILE" in src)
    check("generated file prints axioms", "#print axioms" in src)
    check("no unbound argument left", '"k": "arg"' not in src
          and ".arg" not in src)
    # An argument missing from the case file must raise, not emit nonsense.
    bad = json.loads(GOOD_CASE.read_text())
    del bad["values"]["ldd"]
    try:
        emit_lean.emit(kir, bad)
        check("missing argument raises", False, "no error")
    except emit_lean.EmitError:
        check("missing argument raises", True)


# ------------------------------------------------------------------ Lean


def test_end_to_end() -> None:
    print("end to end (Lean)")
    r = run_rkv(GOOD_CASE, "Good")
    check("good kernel PASSes", r["verdict"] == "PASS",
          f"{r['verdict']} {r.get('notes')}")
    check("PASS names its trust base",
          any("native_decide" in n for n in r.get("notes", [])))

    r = run_rkv(BUG_CASE, "Bug")
    check("buggy kernel FAILs", r["verdict"] == "FAIL",
          f"{r['verdict']} {r.get('notes')}")
    check("FAIL names a source line",
          any("splitk_bug.hip:" in n for n in r.get("notes", [])),
          str(r.get("notes")))
    check("FAIL names a double write",
          any("doubleWrite" in n for n in r.get("notes", [])),
          str(r.get("notes")))

    r = run_rkv(LOOP_CASE, "Loop")
    check("store in a loop is UNDECIDED", r["verdict"] == "UNDECIDED",
          f"{r['verdict']} {r.get('notes')}")


def test_negatives() -> None:
    print("negative cases (Lean)")
    cases = [
        ("zero split-K stride", {"values.dst_z_stride": 0}, "doubleWrite"),
        ("one slice instead of two", {"launch.grid": [2, 2, 1]},
         "notWritten"),
        ("region half the real size", {"spec.p0_3.count": 16384},
         "outOfRegion"),
        ("wrong leading dimension", {"values.ldd": 64}, None),
    ]
    for i, (name, changes, want) in enumerate(cases):
        path = mutate(GOOD_CASE, **changes)
        r = run_rkv(path, f"Neg{i}")
        check(f"{name} -> FAIL", r["verdict"] == "FAIL",
              f"{r['verdict']} {r.get('notes')}")
        if want:
            check(f"{name} -> {want}",
                  any(want in n for n in r.get("notes", [])),
                  str(r.get("notes")))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--fast", action="store_true",
                    help="skip the tests that run Lean")
    a = ap.parse_args()

    test_parser()
    test_slicer()
    test_refusal_fixture()
    test_emitter()
    if not a.fast:
        test_end_to_end()
        test_negatives()

    print()
    if failures:
        print(f"{len(failures)} failure(s), {passed} passed")
        for f in failures:
            print(f"  - {f}")
        return 1
    print(f"all {passed} checks passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
