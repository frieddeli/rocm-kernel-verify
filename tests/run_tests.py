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
import shutil
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "frontend"))

import emit_lean  # noqa: E402
import llir  # noqa: E402
import slicing  # noqa: E402

FIX = ROOT / "tests/fixtures"
GOOD_LL = ROOT / "examples/splitk/splitk.gfx906.ll"
GOOD_CASE = ROOT / "examples/splitk/case.json"
BUG_CASE = ROOT / "examples/splitk-bug/case.json"
LOOP_CASE = FIX / "loop_store_case.json"
LOOP_BUG_CASE = FIX / "loop_store_bug_case.json"
LOAD_CASE = FIX / "load_addr_case.json"
SPLIT_CASE = FIX / "load_from_load_case.json"
BARRIER_CASE = ROOT / "examples/barrier/case.json"
BARRIER_BUG_CASE = ROOT / "examples/barrier-bug/case.json"
LDS_SHARE_CASE = FIX / "lds_share_case.json"
LDS_RACE_CASE = FIX / "lds_race_case.json"
SPLITK_RACE_CASE = ROOT / "examples/splitk-race/case.json"
TRACE = FIX / "capture_trace.jsonl"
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
    # The race spec costs about two minutes on this kernel. Drop it unless
    # this mutation is itself about the race spec, so the suite stays usable.
    if not any(d.startswith("spec.p0_4") for d in changes):
        c["spec"].pop("p0_4", None)
    out = pathlib.Path(tempfile.mkdtemp()) / "case.json"
    out.write_text(json.dumps(c))
    return out


def sv(r: dict, spec: str) -> str:
    """The verdict of one spec inside a report."""
    return (r.get("specs") or {}).get(spec, {}).get("verdict", "MISSING")


def kir_of(ll: pathlib.Path, kernel: str, names: dict[int, str]) -> dict:
    fn = llir.parse_module(ll.read_text())[kernel]
    return slicing.build_kir(fn, names)


# ------------------------------------------------------------- frontend


def test_parser() -> None:
    print("parser")
    fn = llir.parse_module(GOOD_LL.read_text())["splitk_kernel"]
    check("entry block resolved", fn.entry != "0", f"entry={fn.entry}")
    check("parameter count", len(fn.params) == 9, str(len(fn.params)))
    check("pointer params tagged addrspace 1",
          all(p.addrspace == 1 for p in fn.params if p.ty == "ptr"))
    opaque = [i for b in fn.blocks.values() for i in b.instrs
              if i.op == "opaque"]
    check("only float maths is left opaque",
          all(o.raw.split()[2] in ("fmul", "fadd") for o in opaque),
          "an integer instruction was left opaque")
    gstores = [i for b in fn.blocks.values() for i in b.instrs
               if i.op == "store" and i.attrs.get("addrspace") == 1]
    check("16 global stores", len(gstores) == 16, str(len(gstores)))
    check("debug lines present", len(fn.dbg_line) > 0)
    check("store maps to a source line", fn.line_of(gstores[0]) is not None)


def test_slicer() -> None:
    print("slicer")
    k = kir_of(GOOD_LL, "splitk_kernel", ARGS)
    check("no refusals", not k["refusals"], json.dumps(k["refusals"][:1]))
    check("16 store sites", k["n_stores"] == 16, str(k["n_stores"]))
    check("control flow kept whole", len(k["blocks"]) == 40,
          str(len(k["blocks"])))
    steps = sum(len(b["steps"]) for b in k["blocks"])
    check("slice is far smaller than the IR", steps < 1000, str(steps))
    named = [x for x in k["sites"] if "splitk.hip:" in x]
    check("every site id names a line",
          all("splitk.hip:" in x or x.startswith("ir:") for x in k["sites"]))
    check("nearly every site id names a source line",
          len(named) >= len(k["sites"]) - 4,
          f"{len(named)} of {len(k['sites'])}")
    check("278 sites in all", len(k["sites"]) == 278, str(len(k["sites"])))
    check("every block has a terminator",
          all(b["term"]["t"] in ("ret", "jmp", "br") for b in k["blocks"]))
    check("parameters are registers 0..n",
          [p["reg"] for p in k["params"]] == list(range(9)),
          str([p["reg"] for p in k["params"]]))

    # Loops are now sliced, not refused.
    kl = kir_of(FIX / "loop_store.ll", "loop_store", {0: "dst", 1: "n"})
    check("a store inside a loop is sliced", not kl["refusals"]
          and len(kl["sites"]) == 1,
          f"refusals={kl['refusals']} sites={len(kl['sites'])}")
    check("the loop keeps a phi",
          any(b["phis"] for b in kl["blocks"]))

    # An address from a load is still refused.
    kd = kir_of(FIX / "load_addr.ll", "load_addr", {0: "dst", 1: "idx"})
    check("an address from a load is refused", len(kd["refusals"]) == 1,
          json.dumps(kd["refusals"]))
    if kd["refusals"]:
        check("the refusal names the load",
              "load" in kd["refusals"][0]["reason"],
              kd["refusals"][0]["reason"])

    # Global loads are recorded, LDS loads are not.
    check("global loads are recorded", k["n_loads"] == 2, str(k["n_loads"]))
    check("barriers are recorded", k["n_barriers"] == 2,
          str(k["n_barriers"]))
    check("LDS buffers are found and sized",
          [g["bytes"] for g in k["lds"]] == [8192, 8192], json.dumps(k["lds"]))
    check("LDS accesses are recorded", k["n_lds"] == 258, str(k["n_lds"]))
    check("no LDS address was refused", not k["lds_refusals"],
          json.dumps(k["lds_refusals"]))
    check("every access and barrier gets a site",
          len(k["sites"]) == k["n_stores"] + k["n_loads"] + k["n_barriers"]
          + k["n_lds"],
          f"{len(k['sites'])} != {k['n_stores']}+{k['n_loads']}"
          f"+{k['n_barriers']}+{k['n_lds']}")

    # A refused load address must not poison the store slice.
    ks = kir_of(FIX / "load_from_load.ll", "load_from_load",
                {0: "dst", 1: "src", 2: "idx"})
    check("a refused load leaves the stores sliced",
          not ks["refusals"] and len(ks["load_refusals"]) == 1,
          f"refusals={ks['refusals']} loads={ks['load_refusals']}")
    check("marking is atomic",
          all(st.get("op") != "load" or "ptr" in st
              for b in ks["blocks"] for st in b["steps"]))


def test_emitter() -> None:
    print("emitter")
    k = kir_of(GOOD_LL, "splitk_kernel", ARGS)
    case = json.loads(GOOD_CASE.read_text())
    src = emit_lean.emit(k, case)
    check("imports the spec", "import RKV.Spec.Coverage" in src)
    check("marks itself generated", "GENERATED FILE" in src)
    check("prints axioms", "#print axioms" in src)
    check("binds every parameter", src.count("⟨0, ") >= 6)
    check("names the buffer by index", "buf := 2" in src,
          "dst is parameter 2")

    bad = json.loads(GOOD_CASE.read_text())
    del bad["values"]["ldd"]
    try:
        emit_lean.emit(k, bad)
        check("missing argument raises", False, "no error")
    except emit_lean.EmitError:
        check("missing argument raises", True)

    bad2 = json.loads(GOOD_CASE.read_text())
    bad2["spec"]["p0_3"]["buffer"] = "nosuch"
    try:
        emit_lean.emit(k, bad2)
        check("unknown buffer raises", False, "no error")
    except emit_lean.EmitError:
        check("unknown buffer raises", True)

    kd = kir_of(FIX / "load_addr.ll", "load_addr", {0: "dst", 1: "idx"})
    try:
        emit_lean.emit(kd, json.loads(LOAD_CASE.read_text()))
        check("a refused kernel is never emitted", False, "no error")
    except emit_lean.EmitError:
        check("a refused kernel is never emitted", True)


# ------------------------------------------------------------------ Lean


def rkv(*argv: str) -> subprocess.CompletedProcess:
    return subprocess.run([sys.executable, "-I", str(ROOT / "rkv.py"), *argv],
                          capture_output=True, text=True, cwd=ROOT)


def test_capture() -> None:
    print("host capture")
    # The library must still compile. It is built against a stub of the HIP
    # declarations, so this works without ROCm.
    if shutil.which("g++"):
        r = subprocess.run(["make", "-C", str(ROOT / "host"), "check"],
                           capture_output=True, text=True)
        check("the capture library compiles clean", r.returncode == 0,
              (r.stdout + r.stderr).strip()[-300:])
    else:
        print("  skip the compile check: no g++")

    r = rkv("signature", "--ir", str(GOOD_LL))
    check("the signature comes from the IR",
          r.stdout.strip() == "p,p,p,i4,i4,i4,i8,i4,i8",
          f"{r.stdout.strip()} {r.stderr.strip()}")
    r = rkv("signature", "--ir", str(GOOD_LL), "--export")
    check("--export prints a shell assignment",
          r.stdout.strip().startswith("RKV_SIG="), r.stdout.strip())

    names = "A,B,dst,M,N,K,ldd,kt_per,dst_z_stride"
    with tempfile.TemporaryDirectory() as td:
        out = pathlib.Path(td) / "case.json"
        r = rkv("capture", "--trace", str(TRACE), "--ir", str(GOOD_LL),
                "--names", names, "--out", str(out))
        check("a real trace becomes a case file",
              r.returncode == 0 and out.exists(),
              f"{r.returncode} {r.stdout} {r.stderr}")
        if out.exists():
            got = json.loads(out.read_text())
            want = json.loads(GOOD_CASE.read_text())
            check("the captured launch matches the hand-written one",
                  got["launch"]["grid"] == want["launch"]["grid"]
                  and got["launch"]["block"] == want["launch"]["block"],
                  json.dumps(got["launch"]))
            check("the captured values match the hand-written ones",
                  got["values"] == want["values"], json.dumps(got["values"]))
            check("the captured buffer sizes match",
                  {k: v["bytes"] for k, v in got["buffers"].items()}
                  == {k: v["bytes"] for k, v in want["buffers"].items()},
                  json.dumps(got["buffers"]))
            check("P0-3 is left for a person to fill in",
                  "p0_3" not in got["spec"] and "spec_todo_p0_3" in got)
            check("the other three specs are asked for",
                  set(got["spec"]) == {"p0_1", "p0_2", "p0_4"},
                  json.dumps(sorted(got["spec"])))

        # A wrong number of names must not be papered over.
        r = rkv("capture", "--trace", str(TRACE), "--ir", str(GOOD_LL),
                "--names", "A,B,dst", "--out", str(out))
        check("too few names is an error", r.returncode != 0, r.stdout)

        # A trace the library itself refused must not become a case file.
        bad = pathlib.Path(td) / "bad.jsonl"
        bad.write_text(json.dumps({
            "record": "launch", "n": 0, "grid": [1, 1, 1],
            "block": [1, 1, 1], "shared": 0,
            "refused": "RKV_SIG is not set"}) + "\n")
        r = rkv("capture", "--trace", str(bad), "--ir", str(GOOD_LL),
                "--out", out)
        check("a refused launch stays UNDECIDED",
              r.returncode != 0 and "UNDECIDED" in r.stdout,
              f"{r.returncode} {r.stdout}")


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
    check("a loop-carried store PASSes", r["verdict"] == "PASS",
          f"{r['verdict']} {r.get('notes')}")

    r = run_rkv(LOOP_BUG_CASE, "LoopBug")
    check("a buggy loop store FAILs", r["verdict"] == "FAIL",
          f"{r['verdict']} {r.get('notes')}")
    check("the loop FAIL is a double write",
          any("doubleWrite" in n for n in r.get("notes", [])),
          str(r.get("notes")))

    r = run_rkv(LOAD_CASE, "Load")
    check("an address from a load is UNDECIDED",
          r["verdict"] == "UNDECIDED", f"{r['verdict']} {r.get('notes')}")


def test_bounds() -> None:
    print("spec P0-1 (Lean)")
    r = run_rkv(GOOD_CASE, "B0")
    check("good kernel passes both specs",
          sv(r, "p0_3") == "PASS" and sv(r, "p0_1") == "PASS",
          f"p0_3={sv(r,'p0_3')} p0_1={sv(r,'p0_1')}")

    # One element short on A. The loads run off its end.
    r = run_rkv(mutate(GOOD_CASE, **{"buffers.A.bytes": 131068}), "B1")
    check("a short buffer FAILs P0-1", sv(r, "p0_1") == "FAIL",
          f"{sv(r,'p0_1')} {r.get('notes')}")
    check("P0-3 is unaffected by the short buffer",
          sv(r, "p0_3") == "PASS", sv(r, "p0_3"))
    check("the P0-1 finding names the access",
          any("outside site=" in n for n in r.get("notes", [])),
          str(r.get("notes")))

    # A refused load address blocks P0-1 only.
    r = run_rkv(SPLIT_CASE, "B2")
    check("a refused load leaves P0-3 provable", sv(r, "p0_3") == "PASS",
          f"{sv(r,'p0_3')} {r.get('notes')}")
    check("a refused load makes P0-1 UNDECIDED",
          sv(r, "p0_1") == "UNDECIDED", sv(r, "p0_1"))
    check("the overall verdict is the worst of the two",
          r["verdict"] == "UNDECIDED", r["verdict"])


def test_barriers() -> None:
    print("spec P0-2 (Lean)")
    r = run_rkv(BARRIER_CASE, "Ba0")
    check("agreeing barriers pass all three specs",
          sv(r, "p0_3") == "PASS" and sv(r, "p0_1") == "PASS"
          and sv(r, "p0_2") == "PASS",
          f"{sv(r,'p0_3')}/{sv(r,'p0_1')}/{sv(r,'p0_2')}")

    r = run_rkv(BARRIER_BUG_CASE, "Ba1")
    check("divergent barriers FAIL P0-2", sv(r, "p0_2") == "FAIL",
          f"{sv(r,'p0_2')} {r.get('notes')}")
    check("the finding counts the barriers per work item",
          any("barrierCountDiffers" in n for n in r.get("notes", [])),
          str(r.get("notes")))
    # The whole point: the other two specs cannot see this bug.
    check("coverage still passes on the divergent kernel",
          sv(r, "p0_3") == "PASS", sv(r, "p0_3"))
    check("bounds still passes on the divergent kernel",
          sv(r, "p0_1") == "PASS", sv(r, "p0_1"))


def test_races() -> None:
    print("spec P0-4 (Lean)")
    r = run_rkv(LDS_SHARE_CASE, "R0")
    check("LDS shared across wavefronts with a barrier passes P0-4",
          sv(r, "p0_4") == "PASS", f"{sv(r,'p0_4')} {r.get('notes')}")

    r = run_rkv(LDS_RACE_CASE, "R1")
    check("the same kernel without the barrier FAILs P0-4",
          sv(r, "p0_4") == "FAIL", f"{sv(r,'p0_4')} {r.get('notes')}")
    check("the finding names the two wavefronts and the byte",
          any("ldsRace" in n and "wave=" in n and "byte=" in n
              for n in r.get("notes", [])), str(r.get("notes")))
    # The other three specs cannot see a race.
    check("coverage still passes on the racing kernel",
          sv(r, "p0_3") == "PASS", sv(r, "p0_3"))
    check("barriers still agree on the racing kernel",
          sv(r, "p0_2") == "PASS", sv(r, "p0_2"))

    # One whole wavefront, so every access is intra-wave and none can race.
    r = run_rkv(mutate(LDS_RACE_CASE, **{"spec.p0_4.wave_size": 128}), "R2")
    check("one wavefront cannot race itself", sv(r, "p0_4") == "PASS",
          f"{sv(r,'p0_4')} {r.get('notes')}")


def test_negatives() -> None:
    print("negative cases (Lean)")
    cases = [
        ("zero split-K stride", GOOD_CASE, {"values.dst_z_stride": 0},
         "doubleWrite"),
        ("one slice instead of two", GOOD_CASE, {"launch.grid": [2, 2, 1]},
         "notWritten"),
        ("region half the real size", GOOD_CASE,
         {"spec.p0_3.count": 16384}, "outOfRegion"),
        ("wrong leading dimension", GOOD_CASE, {"values.ldd": 64}, None),
        ("too little fuel", LOOP_CASE, {"fuel": 3}, "outOfFuel"),
    ]
    for i, (name, base, changes, want) in enumerate(cases):
        path = mutate(base, **changes)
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
    test_emitter()
    test_capture()
    if not a.fast:
        test_end_to_end()
        test_bounds()
        test_barriers()
        test_races()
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
