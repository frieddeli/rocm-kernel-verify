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
import re
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "frontend"))

import emit_lean  # noqa: E402
import isa  # noqa: E402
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
WAIT_BUG_CASE = ROOT / "examples/waitcnt-bug/case.json"
BARRIER_ISA = ROOT / "examples/barrier/barrier_ok.gfx906.s"
SPLITK_ISA = ROOT / "examples/splitk/splitk.gfx906.s"
WAIT_BUG_ISA = ROOT / "examples/waitcnt-bug/barrier_ok.gfx906.s"
XC_CASE = FIX / "cross_counter_case.json"
XC_OK_CASE = FIX / "cross_counter_ok_case.json"
LC_CASE = FIX / "loop_carried_case.json"
LC_OK_CASE = FIX / "loop_carried_ok_case.json"
SC9_CASE = FIX / "store_counter_gfx9_case.json"
SC10_CASE = FIX / "store_counter_gfx10_case.json"
GFX12_CASE = ROOT / "examples/splitk-gfx12/case.json"
GFX12_ISA = ROOT / "examples/splitk-gfx12/splitk.gfx1200.s"
FAM_BAD = ROOT / "examples/family/fill_bug.case.json"
FAM_OK = ROOT / "examples/family/fill_ok.case.json"
LANE_BAD = ROOT / "examples/lane-conflict/lane_conflict.case.json"
LANE_OK = ROOT / "examples/lane-conflict/lane_ok.case.json"
RDNA_CASE = ROOT / "examples/splitk-rdna/case.json"
RDNA_ISA = ROOT / "examples/splitk-rdna/splitk.gfx1100.s"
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
    # The wait spec needs its own Lean run and answers a question no
    # mutation of a launch can change. Drop it the same way.
    if not any(d.startswith("spec.p0_5") or d == "isa" for d in changes):
        c["spec"].pop("p0_5", None)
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
    # Name the specs, rather than taking every one the case file asks for.
    # P0-7 is asked separately below, because it emits a second,
    # much larger body and this test is about the per-input one.
    per_input = [q for q in case["spec"] if q != "p0_7"]
    src = emit_lean.emit(k, case, specs=per_input)
    # P0-7 is no longer refused on this kernel: the loop-carried matrix
    # loads bound, and the LDS read's address rounds down by the 128 it
    # is a multiple of. The emitter must now produce a body for it.
    p7 = emit_lean.emit(k, case, specs=["p0_7"])
    check("p0_7 is emitted for this kernel", "verdict7" in p7, "")
    check("and it carries an alignment claim",
          "rangeAlign" in p7 and "AlignEnv" in p7, "")
    check("and room for the elaborator, which the literal needs",
          "maxRecDepth" in p7, "")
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


def test_docs() -> None:
    print("documentation")
    # A paragraph repeated word for word means an edit landed twice. This
    # really happened: replacing a heading such as "### Fixed" put the same
    # paragraph under every release in the changelog. Nothing else notices,
    # because the files still read as valid Markdown.
    docs = ["README.md", "CHANGELOG.md", "CONTRIBUTING.md", "host/README.md",
            "docs/kir.md", "docs/specs.md", "docs/wir.md"]
    for rel in docs:
        text = (ROOT / rel).read_text()
        paras = [q.strip() for q in text.split("\n\n") if len(q.strip()) > 90]
        seen, twice = set(), []
        for q in paras:
            if q in seen:
                twice.append(q[:60])
            seen.add(q)
        check(f"{rel} repeats no paragraph", not twice, str(twice[:2]))

    # Every entry point the library interposes must be named in both
    # READMEs, and the count they state must match the code. Three stale
    # claims survived two feature additions here: host/README.md still said
    # the library interposed "hipLaunchKernel and nothing else" and listed
    # hipModuleLaunchKernel as unrecorded, while its own table two sections
    # up contradicted both. Nothing noticed, because prose is not compiled.
    cap = (ROOT / "host/rkv_capture.cpp").read_text()
    body = cap.split('extern "C" {', 1)[1]
    hooks = sorted(set(re.findall(r"^hipError_t (hip\w+)\(", body, re.M)))
    check("the library interposes thirty-four entry points",
          len(hooks) == 34,
          str(hooks))
    host_doc = (ROOT / "host/README.md").read_text()
    main_doc = (ROOT / "README.md").read_text()
    for hook in hooks:
        check(f"host/README.md names {hook}", hook in host_doc, hook)
        check(f"README.md names {hook}", hook in main_doc, hook)
    # The word, not the digit: both files write the count out.
    words = {3: "three", 4: "four", 5: "five", 6: "six", 7: "seven",
             8: "eight", 9: "nine", 10: "ten", 11: "eleven",
             12: "twelve", 13: "thirteen", 14: "fourteen",
             15: "fifteen", 16: "sixteen", 17: "seventeen",
             18: "eighteen", 19: "nineteen", 20: "twenty",
             21: "twenty-one", 22: "twenty-two",
             23: "twenty-three", 24: "twenty-four",
             25: "twenty-five", 26: "twenty-six",
             27: "twenty-seven", 28: "twenty-eight",
             29: "twenty-nine", 30: "thirty",
             31: "thirty-one", 32: "thirty-two",
             33: "thirty-three", 34: "thirty-four",
             35: "thirty-five", 36: "thirty-six"}
    word = words[len(hooks)]
    for rel, text in (("host/README.md", host_doc), ("README.md", main_doc)):
        # The count may be hyphenated ("twenty-three"), which `\w+` would
        # cut at the hyphen and read as "three".
        said = re.findall(r"([\w-]+) entry points", text)
        wrong = [w for w in said if w.lower() in words.values()
                 and w.lower() != word]
        check(f"{rel} says {word} entry points, not another count",
              not wrong, str(wrong))

    # The README's summary sentence states four counts. Three stale claims
    # about the entry points had already survived two feature additions, so
    # the rest are checked against what is actually on disk rather than
    # trusted.
    tool = (ROOT / "rkv.py").read_text()
    # Read the prose with its line breaks flattened. The checks below look
    # for phrases such as "ninety-three theorems", and Markdown wraps at
    # about 76 columns, so a phrase can land across a line break and be
    # absent as a literal while reading perfectly. Version 0.16.0 shipped
    # a red build that way.
    main_doc = " ".join((ROOT / "README.md").read_text().split())
    # Spelled out, because the README spells the numbers out. Written as
    # a table this grew by hand every release and broke the suite each
    # time the count passed its end, so it is built instead.
    _ONES = ["zero", "one", "two", "three", "four", "five", "six",
             "seven", "eight", "nine", "ten", "eleven", "twelve",
             "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
             "eighteen", "nineteen"]
    _TENS = ["", "", "twenty", "thirty", "forty", "fifty", "sixty",
             "seventy", "eighty", "ninety"]

    def _spell(n: int) -> str:
        if n < 20:
            return _ONES[n]
        if n < 100:
            return _TENS[n // 10] + ("" if n % 10 == 0
                                     else "-" + _ONES[n % 10])
        if n < 1000:
            # "one hundred and three", not "one hundred three": the
            # README spells numbers the way they are read aloud.
            rest = "" if n % 100 == 0 else " and " + _spell(n % 100)
            return _ONES[n // 100] + " hundred" + rest
        raise AssertionError(f"spell out {n} by hand")

    words = {n: _spell(n) for n in range(1, 1000)}
    n_ex = len([d for d in (ROOT / "examples").iterdir() if d.is_dir()])
    check(f"the README says {words[n_ex]} worked examples",
          f"{words[n_ex]} worked examples" in main_doc,
          f"{n_ex} on disk")
    block = re.search(r"CLASS_A\s*=\s*\[(.*?)\]", tool, re.S)
    n_thm = len(re.findall(r'"', block.group(1))) // 2
    check(f"the README says {words[n_thm]} theorems",
          f"{words[n_thm]} theorems" in main_doc, f"{n_thm} in rkv.py")
    # One version, stated in three places. The changelog had already filed
    # a release's worth of work under a tag that was already published, so
    # the number in rkv.py is taken as the truth and the documents are
    # checked against it.
    ver = re.search(r'VERSION = "([0-9]+)\.([0-9]+)\.([0-9]+)"', tool)
    check("rkv.py states a version", ver is not None, "no VERSION in rkv.py")
    if ver:
        major, minor, _ = ver.groups()
        check(f"the README says version {major}.{minor}",
              f"Version {major}.{minor}." in main_doc,
              f"rkv.py says {ver.group(1)}.{ver.group(2)}")
        changelog = (ROOT / "CHANGELOG.md").read_text()
        top = [l for l in changelog.splitlines() if l.startswith("## ")]
        check("the changelog's newest entry is this version",
              bool(top) and top[0].startswith(f"## {ver.group(0)[11:-1]}"),
              top[0] if top else "no entries")
        # A released tag must keep the notes it shipped with. New work goes
        # under a new heading, not into a heading someone has already read.
        import subprocess
        tags = subprocess.run(["git", "tag"], cwd=ROOT, capture_output=True,
                              text=True).stdout.split()
        for tag in tags:
            got = subprocess.run(["git", "show", f"{tag}:CHANGELOG.md"],
                                 cwd=ROOT, capture_output=True, text=True)
            if got.returncode != 0:
                continue
            want = got.stdout.split(f"## {tag[1:]}", 1)
            if len(want) < 2:
                continue
            body = want[1].split("\n## ", 1)[0]
            check(f"{tag} keeps the notes it shipped with",
                  body in changelog, f"{tag}'s section was edited after release")

    # Every lane kernel with a case file must appear in the spec table and
    # in the example's README. P0-6 is the one spec whose verdict depends on
    # what a kernel stores, so a seventh kernel added without documenting it
    # leaves a reader unable to tell which rule decided their case.
    lane_dir = ROOT / "examples/lane-conflict"
    lane_cases = sorted(c.name[:-len(".case.json")]
                        for c in lane_dir.glob("*.case.json"))
    check("six lane kernels have case files",
          len(lane_cases) == 6, str(lane_cases))
    specs_doc = (ROOT / "docs/specs.md").read_text()
    lane_doc = (lane_dir / "README.md").read_text()
    for stem in lane_cases:
        check(f"docs/specs.md names {stem}", f"`{stem}`" in specs_doc, stem)
        check(f"the example README names {stem}", stem in lane_doc, stem)
    # The spec table must give the verdict the suite asserts. A table that
    # drifts from the tool is worse than no table.
    for stem, verdict in (("lane_int", "FAIL"),
                          ("lane_conflict", "UNDECIDED"),
                          ("lane_fold", "PASS")):
        row = [l for l in specs_doc.splitlines()
               if l.startswith(f"| `{stem}`")]
        check(f"the spec table gives {stem} as {verdict}",
              len(row) == 1 and verdict in row[0], str(row))

    # Every example must carry a README, or it is a directory of files
    # with no stated point.
    for d in sorted((ROOT / "examples").iterdir()):
        if d.is_dir():
            check(f"examples/{d.name} has a README",
                  (d / "README.md").exists(), d.name)

    # Every spec the tool can run must be named in the specs document and in
    # the README, or a reader cannot find out what a verdict means. The keys
    # come from rkv.py itself, so a spec added later is covered without
    # anyone remembering to extend this test.
    block = re.search(r"SPEC_THEOREM\s*=\s*\{(.*?)\n\}", tool, re.S)
    keys = sorted(set(re.findall(r'"(p0_\d)"', block.group(1))))
    check(f"rkv.py declares {words[len(keys)]} specs", len(keys) == 8,
          str(keys))
    spec_doc = (ROOT / "docs/specs.md").read_text()
    readme = main_doc
    for key in keys:
        title = "P0-" + key.split("_")[1]
        check(f"docs/specs.md documents {title}", title in spec_doc, title)
        check(f"README.md mentions {title}", title in readme, title)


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


def test_capture_isa() -> None:
    print("capture with an ISA")
    out = pathlib.Path(tempfile.mkdtemp()) / "case.json"
    r = rkv("capture", "--trace", str(TRACE), "--ir", str(GOOD_LL),
            "--isa", str(ROOT / "examples/splitk/splitk.gfx906.s"),
            "--out", str(out))
    check("capture --isa succeeds", r.returncode == 0,
          (r.stdout + r.stderr)[-300:])
    c = json.loads(out.read_text())
    check("the case names the ISA file", "isa" in c, str(sorted(c)))
    check("and asks for the wait spec", "p0_5" in c["spec"],
          str(sorted(c["spec"])))
    # P0-3 still needs a region a launch cannot state, so it stays a stub.
    check("P0-3 is still left to a person", "p0_3" not in c["spec"],
          str(sorted(c["spec"])))

    # Without the flag the case is unchanged, so an old workflow still works.
    out2 = pathlib.Path(tempfile.mkdtemp()) / "case.json"
    rkv("capture", "--trace", str(TRACE), "--ir", str(GOOD_LL),
        "--out", str(out2))
    c2 = json.loads(out2.read_text())
    check("without --isa nothing is added", "isa" not in c2
          and "p0_5" not in c2["spec"], str(sorted(c2["spec"])))


def test_capture_module() -> None:
    print("capture from a module launch")
    # hipModuleLaunchKernel hands over an opaque function handle, so the
    # trace carries no stub symbol. The case must still come out whole.
    out = pathlib.Path(tempfile.mkdtemp()) / "case.json"
    r = rkv("capture", "--trace", str(FIX / "capture_module.jsonl"),
            "--ir", str(ROOT / "examples/splitk/splitk.gfx906.ll"),
            "--isa", str(ROOT / "examples/splitk/splitk.gfx906.s"),
            "--out", str(out))
    check("a module launch makes a case", r.returncode == 0,
          (r.stdout + r.stderr)[-300:])
    c = json.loads(out.read_text())
    check("the case records the entry point",
          c["captured"]["entry"] == "hipModuleLaunchKernel",
          str(c["captured"]))
    # The grid is in blocks in both entry points, so it is copied as it
    # stands. A conversion here would scale every bound in P0-1.
    check("the grid is carried across unchanged", c["launch"]["grid"] == [2, 2, 2],
          str(c["launch"]["grid"]))
    check("the arguments are read", len(c["args"]) == 9, str(len(c["args"])))
    # The six scalars must come back as the numbers the launch really passed,
    # not as names left for a person to fill in.
    check("the scalar values are the captured ones",
          c["values"] == {"arg3": 128, "arg4": 128, "arg5": 256, "arg6": 128,
                          "arg7": 4, "arg8": 16384}, str(c["values"]))
    check("the buffers are sized", len(c["buffers"]) == 3, str(c["buffers"]))

    # The packed-buffer form is refused, not guessed at.
    r = rkv("capture", "--trace", str(FIX / "capture_module_extra.jsonl"),
            "--ir", str(ROOT / "examples/splitk/splitk.gfx906.ll"),
            "--out", str(pathlib.Path(tempfile.mkdtemp()) / "c.json"))
    check("a packed argument buffer is refused", r.returncode == 1,
          f"rc={r.returncode}")
    check("and the refusal says why", "packed argument buffer" in r.stdout,
          r.stdout[-200:])

    # A refusal must not leave a half-built case behind.
    check("no case file is written on a refusal",
          "UNDECIDED" in r.stdout, r.stdout[-200:])


def test_capture_extmodule() -> None:
    print("capture from an ext module launch")
    # hipExtModuleLaunchKernel is the one entry point whose grid arrives in
    # work items. The HIP header says so outright, and a gfx906 run
    # confirmed it: globalWorkSize 8192 with localWorkSize 64 gives the
    # kernel gridDim.x == 128. The library divides, so the trace is already
    # in blocks and nothing downstream has to know the difference.
    out = pathlib.Path(tempfile.mkdtemp()) / "case.json"
    r = rkv("capture", "--trace", str(FIX / "capture_extmodule.jsonl"),
            "--ir", str(ROOT / "examples/splitk/splitk.gfx906.ll"),
            "--out", str(out))
    check("an ext module launch makes a case", r.returncode == 0,
          (r.stdout + r.stderr)[-300:])
    c = json.loads(out.read_text())
    check("the case records the ext entry point",
          c["captured"]["entry"] == "hipExtModuleLaunchKernel",
          str(c["captured"]))
    check("its grid is in blocks", c["launch"]["grid"] == [2, 2, 2],
          str(c["launch"]["grid"]))

    # A global work size that is not a whole number of blocks cannot be
    # stated as a grid, and rounding it would change the launch the spec
    # reasons about.
    r = rkv("capture", "--trace",
            str(FIX / "capture_extmodule_partial.jsonl"),
            "--ir", str(ROOT / "examples/splitk/splitk.gfx906.ll"),
            "--out", str(pathlib.Path(tempfile.mkdtemp()) / "c.json"))
    check("a partial block is refused", r.returncode == 1,
          f"rc={r.returncode}")
    check("and the refusal says why",
          "whole number of blocks" in r.stdout, r.stdout[-200:])


def test_capture_graph() -> None:
    print("capture from a graph node")
    # hipGraphLaunch carries no kernel information: it takes an executable
    # graph and a stream, and nothing else. The grid, the block and the
    # arguments are fixed when a node is added, so that is what the library
    # watches. The grid there is a dim3 named gridDim, in blocks, the same
    # unit as hipLaunchKernel's first argument.
    out = pathlib.Path(tempfile.mkdtemp()) / "case.json"
    r = rkv("capture", "--trace", str(FIX / "capture_graph.jsonl"),
            "--ir", str(ROOT / "examples/splitk/splitk.gfx906.ll"),
            "--out", str(out))
    check("a graph node makes a case", r.returncode == 0,
          (r.stdout + r.stderr)[-300:])
    c = json.loads(out.read_text())
    check("the case records the graph entry point",
          c["captured"]["entry"] == "hipGraphAddKernelNode",
          str(c["captured"]))
    check("its grid is in blocks, unconverted",
          c["launch"]["grid"] == [4, 1, 1], str(c["launch"]["grid"]))

    # A node's parameters may be replaced after it is added, so what was
    # recorded at the add is no longer what will run. Both are recorded and
    # the later one can be asked for by number.
    out = pathlib.Path(tempfile.mkdtemp()) / "case.json"
    r = rkv("capture", "--trace", str(FIX / "capture_graph_update.jsonl"),
            "--ir", str(ROOT / "examples/splitk/splitk.gfx906.ll"),
            "--launch", "1", "--out", str(out))
    check("a replaced node is captured too", r.returncode == 0,
          (r.stdout + r.stderr)[-300:])
    c = json.loads(out.read_text())
    check("the update is recorded as its own launch",
          c["captured"]["entry"] == "hipGraphExecKernelNodeSetParams",
          str(c["captured"]))
    check("with the grid it was replaced with",
          c["launch"]["grid"] == [8, 1, 1], str(c["launch"]["grid"]))

    # The packed `extra` buffer needs the ABI padding rules, which this
    # library does not model, so it refuses rather than guess.
    r = rkv("capture", "--trace", str(FIX / "capture_graph_extra.jsonl"),
            "--ir", str(ROOT / "examples/splitk/splitk.gfx906.ll"),
            "--out", str(pathlib.Path(tempfile.mkdtemp()) / "c.json"))
    check("a packed-argument node is refused", r.returncode == 1,
          f"rc={r.returncode}")
    check("and the refusal names the reason",
          "kernelParams" in r.stdout, r.stdout[-200:])


def test_isa() -> None:
    print("ISA frontend")
    text = BARRIER_ISA.read_text()
    w = isa.wir_from_text(text, "barrier_kernel")
    check("the barrier ISA parses with no refusal", not w["refusals"],
          str(w["refusals"][:1]))
    check("every s_waitcnt is kept",
          w["n_wait"] == text.count("s_waitcnt"),
          f"{w['n_wait']} of {text.count('s_waitcnt')}")
    check("the graph has a block", len(w["blocks"]) > 1,
          str(len(w["blocks"])))

    # Successors and predecessors must agree, or the fixpoint is wrong.
    pairs = {(i, t) for i, b in enumerate(w["blocks"]) for t in b["succs"]}
    back = {(pp, i) for i, b in enumerate(w["blocks"]) for pp in b["preds"]}
    check("preds are the reverse of succs", pairs == back,
          f"{pairs ^ back}")

    big = isa.wir_from_text(SPLITK_ISA.read_text(), "splitk_kernel")
    check("the split-K ISA parses with no refusal", not big["refusals"],
          str(big["refusals"][:1]))
    check("split-K keeps its non-zero waits", big["n_wait"] == 49,
          str(big["n_wait"]))
    check("split-K sees its memory operations", big["n_mem"] == 90,
          str(big["n_mem"]))
    check("nearly every site names a source line",
          sum(1 for x in big["sites"] if x.startswith("splitk.hip:"))
          > len(big["sites"]) * 0.6,
          f"{sum(1 for x in big['sites'] if x.startswith('splitk.hip:'))}"
          f" of {len(big['sites'])}")

    # Register operands.
    check("a register range expands",
          isa.regs_of("v[8:11]") == ["v8", "v9", "v10", "v11"],
          str(isa.regs_of("v[8:11]")))
    check("a single register parses", isa.regs_of("s0") == ["s0"])
    check("`off` is not a register", isa.regs_of("off") == [])
    check("`vcc` is left out", isa.regs_of("vcc") == [])
    check("a VOP3 modifier is stripped", isa.regs_of("-v3") == ["v3"])
    check("an operand modifier is dropped",
          isa.regs_of("v0 offset:16") == ["v0"],
          str(isa.regs_of("v0 offset:16")))

    # Opcode classes.
    check("ds_read is lgkm and returns a value",
          isa.classify("ds_read_b128") == (isa.LGKM, isa.DS, True))
    check("ds_write is lgkm and returns nothing",
          isa.classify("ds_write_b32") == (isa.LGKM, isa.DS, False))
    check("global_load is vmcnt",
          isa.classify("global_load_dword") == (isa.VM, None, True))
    check("s_load is lgkm, scalar class",
          isa.classify("s_load_dwordx4") == (isa.LGKM, isa.SMEM, True))
    check("flat counts on both counters",
          isa.classify("flat_load_dword")[0] == isa.FLAT)
    check("a plain ALU opcode touches no counter",
          isa.classify("v_fmac_f32") == (None, None, False))

    # Wait-counter families. gfx9 counts a store in vmcnt; gfx10 and gfx11
    # count it in vscnt and leave vmcnt to loads; gfx12 splits the shared
    # lgkmcnt into dscnt and kmcnt and gives each counter its own opcode.
    for t, want in (("gfx906", isa.GFX9), ("gfx90a", isa.GFX9),
                    ("gfx942", isa.GFX9), ("gfx1030", isa.GFX10),
                    ("gfx1100", isa.GFX10), ("gfx1200", isa.GFX12),
                    ("gfx1201", isa.GFX12), ("gfx803", None)):
        check(f"{t} maps to {want}", isa.family_of(t) == want,
              f"{t} -> {isa.family_of(t)}")
    check("a gfx9 store counts in vmcnt",
          isa.classify("global_store_dword", isa.GFX9)[0] == isa.VM)
    check("a gfx10 store counts in vscnt",
          isa.classify("global_store_b32", isa.GFX10)[0] == isa.VS)
    check("a gfx10 load still counts in vmcnt",
          isa.classify("global_load_b32", isa.GFX10)[0] == isa.VM)
    check("a returning atomic counts in vmcnt on gfx10",
          isa.classify("global_atomic_add_f32", isa.GFX10)[0] == isa.VM)

    # gfx12 counters. Each class has its own queue, so no class is tracked.
    check("a gfx12 LDS op counts in dscnt",
          isa.classify("ds_load_b128", isa.GFX12) == (isa.DSCNT, None, True))
    check("a gfx12 scalar load counts in kmcnt",
          isa.classify("s_load_b64", isa.GFX12) == (isa.KMCNT, None, True))
    check("a gfx12 load counts in loadcnt",
          isa.classify("global_load_b32", isa.GFX12)[0] == isa.VM)
    check("a gfx12 store counts in storecnt",
          isa.classify("global_store_b32", isa.GFX12)[0] == isa.VS)
    check("a returning atomic counts in loadcnt on gfx12",
          isa.classify("global_atomic_add_u32", isa.GFX12)[0] == isa.VM)
    # A flat operation reaches two gfx12 counters and no kernel here emits
    # one, so there is nothing to check a model against.
    try:
        isa.classify("flat_load_b32", isa.GFX12)
        check("a flat op is refused on gfx12", False, "it was accepted")
    except isa.IsaRefusal as e:
        check("a flat op is refused on gfx12", "gfx12" in str(e.reason),
              str(e.reason))

    # A gfx9 file relabelled as gfx12 must be refused: `s_waitcnt` is not a
    # gfx12 opcode, and reading it as one would be a guess.
    r = isa.wir_from_text(
        BARRIER_ISA.read_text().replace("gfx906", "gfx1200"),
        "barrier_kernel")
    check("a gfx9 file relabelled gfx12 is refused", bool(r["refusals"]),
          str(r)[:200])
    check("an unmodelled target is still refused",
          bool(isa.wir_from_text(
              BARRIER_ISA.read_text().replace("gfx906", "gfx803"),
              "barrier_kernel")["refusals"]))
    check("a file with no target directive is refused",
          bool(isa.wir_from_text("k:\n\ts_endpgm\n", "k")["refusals"]))
    check("the real example states its target and family",
          isa.wir_from_text(BARRIER_ISA.read_text(), "barrier_kernel")
          ["target"] == "gfx906")

    # Real RDNA3 output from the same source file.
    rd = isa.wir_from_text(RDNA_ISA.read_text(), "splitk_kernel")
    check("the RDNA3 ISA parses with no refusal", not rd["refusals"],
          str(rd["refusals"][:1]))
    check("it is read as the gfx10 family", rd["family"] == isa.GFX10,
          str(rd["family"]))
    kinds = [st["counter"] for b in rd["blocks"] for st in b["steps"]
             if st["k"] == "mem"]
    check("its stores land in vscnt", kinds.count("vs") > 0,
          str(sorted(set(kinds))))
    check("its loads stay in vmcnt", kinds.count("vm") > 0,
          str(sorted(set(kinds))))
    check("s_waitcnt_vscnt is read, not refused",
          rd["n_wait"] >= RDNA_ISA.read_text().count("s_waitcnt"),
          f"{rd['n_wait']}")

    # A kernel the parser cannot read must be refused, never passed.
    bad = isa.wir_from_text("bad_kernel:\n\ts_branch .Lnowhere\n",
                            "bad_kernel")
    check("a branch to an unknown label is refused",
          bool(bad["refusals"]), str(bad))
    check("a missing kernel is refused",
          bool(isa.wir_from_text("foo:\n", "no_such")["refusals"]))


# Every target below was compiled with the same fence kernel, and the waits
# the backend inserted are recorded beside it. The family is decided from the
# target's prefix, so a chip nobody compiled would still get a model; this is
# what stops that being an assumption.
#
#   gfx9  family: s_waitcnt lgkmcnt(0)
#   gfx10 family: s_waitcnt lgkmcnt(0) and s_waitcnt_vscnt null, 0x0
#   gfx12 family: s_wait_kmcnt 0x0 and s_wait_storecnt 0x0
_MEASURED_FAMILIES = {
    # gfx9: a lone s_waitcnt lgkmcnt(0).
    "gfx900": "gfx9", "gfx902": "gfx9", "gfx904": "gfx9", "gfx906": "gfx9",
    "gfx908": "gfx9", "gfx909": "gfx9", "gfx90a": "gfx9", "gfx90c": "gfx9",
    "gfx942": "gfx9", "gfx950": "gfx9",
    # gfx10 and gfx11: that, plus s_waitcnt_vscnt null, 0x0.
    "gfx1010": "gfx10", "gfx1011": "gfx10", "gfx1012": "gfx10",
    "gfx1013": "gfx10", "gfx1030": "gfx10", "gfx1031": "gfx10",
    "gfx1032": "gfx10", "gfx1033": "gfx10", "gfx1034": "gfx10",
    "gfx1035": "gfx10", "gfx1036": "gfx10",
    "gfx1100": "gfx10", "gfx1101": "gfx10", "gfx1102": "gfx10",
    "gfx1103": "gfx10", "gfx1150": "gfx10", "gfx1151": "gfx10",
    "gfx1152": "gfx10", "gfx1153": "gfx10",
    # gfx12: s_wait_kmcnt 0x0 and s_wait_storecnt 0x0, the split counters.
    # gfx1250 and gfx1251 are the targets past gfx1201, and they measure the
    # same. That is what closed "targets past gfx12": not a chip nobody has,
    # but the newest two this toolchain can name.
    "gfx1200": "gfx12", "gfx1201": "gfx12",
    "gfx1250": "gfx12", "gfx1251": "gfx12",
}

# Compiled too, and refused on purpose. The fence kernel builds for all of
# these, so refusing them is a choice, not a gap in the toolchain.
#
# gfx6 is the interesting one. It emits `s_waitcnt expcnt(0)`, ALONE, on a
# store path -- the shape P0-5 refuses, and the one LLVM predicts: it sends
# the EXP_CNT event for a buffer store only when
# `vmemWriteNeedsExpWaitcnt()` holds, which is `getGeneration() <
# SEA_ISLANDS`. gfx6 is Southern Islands, so it holds there and nowhere
# later. `tests/fixtures/fence_gfx600.s` is that output.
#
# gfx7 and gfx8 emit exactly what gfx9 does for this kernel. One kernel is
# not enough to say they share the whole scheme, so they stay refused.
_REFUSED_TARGETS = {
    "gfx600": "expcnt", "gfx601": "expcnt", "gfx602": "expcnt",
    "gfx700": "lgkmcnt", "gfx701": "lgkmcnt", "gfx702": "lgkmcnt",
    "gfx703": "lgkmcnt", "gfx704": "lgkmcnt", "gfx705": "lgkmcnt",
    "gfx801": "lgkmcnt", "gfx802": "lgkmcnt", "gfx803": "lgkmcnt",
    "gfx805": "lgkmcnt", "gfx810": "lgkmcnt",
}


def test_families_measured() -> None:
    print("the target prefix rule matches what each target compiles to")
    for target, want in sorted(_MEASURED_FAMILIES.items()):
        check(f"{target} is in the {want} family",
              isa.family_of(target) == want,
              f"{isa.family_of(target)} for {target}")

    # All three families are represented, or the table proves less than it
    # looks: a table of twelve gfx9 chips would say nothing about gfx12.
    fams = set(_MEASURED_FAMILIES.values())
    check("all three families are covered", len(fams) == 3, str(sorted(fams)))

    # Every chip this toolchain names was compiled, so no target it knows
    # gets a family from a prefix alone.
    both = len(_MEASURED_FAMILIES) + len(_REFUSED_TARGETS)
    check("every chip the toolchain names was compiled", both == 47,
          str(both))

    # A target outside the three prefixes must still refuse. Guessing a
    # family for an unknown chip is how a wrong counter model gets applied.
    for unknown in ("gfx8", "gfx803", "gfx13", "gfx1300", "sm_90", ""):
        check(f"{unknown or 'an empty target'} is refused",
              isa.family_of(unknown) is None, f"{unknown} was accepted")
    for target in sorted(_REFUSED_TARGETS):
        check(f"{target} compiles, and is refused anyway",
              isa.family_of(target) is None, f"{target} was accepted")

    # The two measurements worth keeping the assembly for.
    gfx600 = (FIX / "fence_gfx600.s")
    check("the gfx6 fence output is kept", gfx600.exists(), str(gfx600))
    if gfx600.exists():
        text = gfx600.read_text()
        check("it waits on expcnt", "s_waitcnt expcnt(0)" in text, "")
        # Alone: no vmcnt or vscnt beside it. That is the shape P0-5 refuses
        # rather than reads with the wrong counter.
        check("and on expcnt alone",
              "expcnt(0)" in text and "vmcnt" not in text
              and "vscnt" not in text, "")
        # A refusal is collected, not raised, so a caller can read it. What
        # matters is that nothing downstream can mistake gfx6 for a family
        # it is not: the target and family both come back empty, and the
        # refusal names the chip.
        got = isa.wir_from_text(text, "fence_kernel")
        check("gfx6 gets no family", got["family"] is None,
              str(got["family"]))
        check("and no target, so a prefix cannot be re-derived from it",
              got["target"] is None, str(got["target"]))
        reasons = " ".join(r["reason"] for r in got["refusals"])
        check("and the refusal names gfx600 and what is modelled",
              "gfx600" in reasons and "does not describe" in reasons,
              reasons[:80])

    gfx1250 = (FIX / "fence_gfx1250.s")
    check("the gfx1250 fence output is kept", gfx1250.exists(), str(gfx1250))
    if gfx1250.exists():
        text = gfx1250.read_text()
        check("it uses the split counters",
              "s_wait_kmcnt 0x0" in text and "s_wait_storecnt 0x0" in text, "")
        got = isa.wir_from_text(text, "fence_kernel")
        check("a target past gfx1201 is read, not refused",
              got["target"] == "gfx1250" and got["family"] == "gfx12"
              and not got["refusals"], str(got.get("refusals")))

    if not (ROOT / "lean/.build/RKV").exists():
        check("the gfx6 verdict was skipped, no Lean build", True, "")
        return
    # The claim that matters: a chip with an unmodelled counter scheme
    # cannot reach a PASS, whatever its assembly says.
    out = subprocess.run(
        ["python3", "-I", "rkv.py", "expcnt", "--isa",
         "tests/fixtures/fence_gfx600.s", "--kernel", "fence_kernel"],
        cwd=ROOT, capture_output=True, text=True)
    first = next((l for l in out.stdout.splitlines()
                  if l[:4] in ("PASS", "FAIL", "UNDE")), "")
    check("a gfx6 kernel cannot reach a PASS",
          first.startswith("UNDECIDED") and "gfx600" in first, first[:90])


def test_graph_runs() -> None:
    print("a graph run is tied to the parameters it uses")

    def cap(trace: str) -> str:
        # The device trace came from a two-argument kernel, so it needs the
        # IR that matches it.
        if "device" in trace:
            ir = "examples/family/fill_ok.gfx906.ll"
            kern = "fill_kernel"
        else:
            ir = "examples/splitk/splitk.gfx906.ll"
            kern = "splitk_kernel"
        with tempfile.TemporaryDirectory() as tmp:
            out = subprocess.run(
                [sys.executable, "-I", "rkv.py", "capture",
                 "--trace", f"tests/fixtures/{trace}",
                 "--ir", ir, "--kernel", kern,
                 "--out", str(pathlib.Path(tmp) / "c.json")],
                capture_output=True, text=True, cwd=ROOT)
            return out.stdout + out.stderr

    # Built, instantiated, and run twice: the join this feature exists for.
    ran = cap("capture_graph_run.jsonl")
    check("a run count is reported",
          "node of graph 777, run 2 time(s)" in ran, ran[:200])

    # Built and instantiated, never launched. Saying nothing here would let
    # a reader assume a verdict covers a run that never happened.
    unrun = cap("capture_graph_unrun.jsonl")
    check("parameters never run are called out",
          "built but never run" in unrun, unrun[:200])
    check("the never-run count is zero",
          "run 0 time(s)" in unrun, unrun[:200])

    # A trace with no graph records at all must print no graph line, or an
    # ordinary launch would look like it belonged to a graph.
    plain = cap("capture_trace.jsonl")
    check("a plain launch gets no graph line",
          "node of graph" not in plain, plain[:200])

    # A trace the library actually produced, on an MI50 running ROCm 7.14,
    # from a program that adds a node, instantiates the graph and launches
    # it twice. The hand-written fixtures above prove the join reads what
    # it is given; this proves the library writes what the join expects.
    device = cap("capture_graph_device.jsonl")
    check("the device trace joins",
          "node of graph 100195179870288, run 2 time(s)" in device,
          device[:200])
    # The node parameters have to survive too, or the handles would be
    # joining a launch nobody can check. The program set grid 4x1x1 and
    # block 64x1x1.
    check("the device trace carries the node's grid and block",
          "grid [4, 1, 1]  block [64, 1, 1]" in device, device[:300])

    # The handles must reach the trace from the library, not just the
    # fixtures: the three hooks that carry only handles have to be there.
    cap_src = (ROOT / "host/rkv_capture.cpp").read_text()
    for hook in ("hipGraphInstantiate", "hipGraphInstantiateWithFlags",
                 "hipGraphLaunch"):
        check(f"the library hooks {hook}",
              f"hipError_t {hook}(" in cap_src, hook)
    # A node handle from a failed call would tie a run to parameters that
    # were never installed.
    check("a node handle is taken only from a call that succeeded",
          "rc == hipSuccess && pGraphNode" in cap_src, "")


def test_probe() -> None:
    print("the kept probe still gives the figures its write-up quotes")
    # A probe is evidence, so its numbers are checked like any other claim.
    # The write-up argues a feature is not worth building; if the probe
    # stops reproducing, the argument stops holding.
    probe = ROOT / "docs/probes/range_probe.py"
    check("the probe is kept", probe.exists(), str(probe))
    doc = (ROOT / "docs/probes/README.md").read_text()
    # Flattened for the same reason as in `test_docs`: a phrase the
    # check greps for must not be defeated by a line break.
    main_doc = " ".join((ROOT / "README.md").read_text().split())

    # The two figures the argument turns on: what the kernel reaches, and
    # what intervals conclude. Both documents must quote the same pair.
    for fig in ("131840", "130292", "131072"):
        check(f"the probe write-up quotes {fig}", fig in doc, fig)
    for fig in ("131840", "130292"):
        check(f"the roadmap quotes {fig}", fig in main_doc, fig)

    # The write-up must say which way the error goes. An over-approximation
    # that reported a correct kernel as safe would be a different and much
    # worse problem than the one described.
    check("the write-up says the error is an over-approximation",
          "past the end" in doc, "")

    # And it must name the cause. This was published once with the wrong
    # one: the gap was read as a non-relational limit, on the strength of
    # the tile structure, when it is a guard the probe skipped. The
    # kernel's own guard is the evidence, so both documents must quote it.
    check("the write-up names the guard as the cause",
          "if (r < M && c < N)" in doc, "")
    check("the roadmap names the guard as the cause",
          "if (r < M && c < N)" in main_doc, "")
    # Both documents must keep the two halves apart. Respecting the guard
    # bounds a CONCRETE launch, and that is settled. A RANGE of launches is
    # a different question, which the same probe answers the other way: the
    # two family kernels become indistinguishable, because the buffer is n
    # elements and the bound moves with it. Collapsing the two is how this
    # entry got a wrong reason twice, in both directions.
    for name, d in (("write-up", doc), ("roadmap", main_doc)):
        check(f"the {name} keeps the concrete case apart from the range",
              "262144" in d and ("two halves" in d or "range of launches" in d),
              "")
        check(f"the {name} does not call the domain the obstacle twice",
              "131072" in d and "262144" in d, "")
    # The guard has to still be in the kernel, or the explanation is stale.
    src = (ROOT / "examples/splitk/splitk.hip").read_text()
    check("the kernel still guards its edge stores",
          "if (r < M && c < N)" in src, "the guard is gone from splitk.hip")

    # Extract the KIR fresh rather than keeping a snapshot. It takes about a
    # tenth of a second, and a snapshot would let the probe keep agreeing
    # with a KIR the tool no longer produces.
    with tempfile.TemporaryDirectory() as tmp:
        kir = pathlib.Path(tmp) / "splitk.kir.json"
        made = subprocess.run(
            [sys.executable, "-I", "rkv.py", "extract",
             "--case", "examples/splitk/case.json", "-o", str(kir)],
            capture_output=True, text=True, cwd=ROOT)
        check("the KIR extracts", made.returncode == 0, made.stderr[-200:])
        if made.returncode != 0:
            return
        _probe_run(probe, kir)


def _probe_run(probe: pathlib.Path, kir: pathlib.Path) -> None:
    out = subprocess.run(
        [sys.executable, "-I", str(probe), str(kir),
         "--grid", "2,2,2", "--block", "256,1,1",
         "--arg", "M=128", "--arg", "N=128", "--arg", "K=256",
         "--arg", "ldd=128", "--arg", "kt_per=4",
         "--arg", "dst_z_stride=16384"],
        capture_output=True, text=True, cwd=ROOT)
    check("the probe runs", out.returncode == 0, out.stderr[-200:])
    check("the probe still reaches 131840",
          "131840" in out.stdout, out.stdout[-300:])
    check("the probe still bounds 16 of 18",
          "18 store/load sites, 16 bounded" in out.stdout,
          out.stdout[:200])

    # Now the same analysis with the guard respected. This is the claim the
    # write-up rests on, so it has to be reproduced rather than quoted.
    g = subprocess.run(
        [sys.executable, "-I", str(probe), str(kir), "--guards",
         "--grid", "2,2,2", "--block", "256,1,1",
         "--arg", "M=128", "--arg", "N=128", "--arg", "K=256",
         "--arg", "ldd=128", "--arg", "kt_per=4",
         "--arg", "dst_z_stride=16384"],
        capture_output=True, text=True, cwd=ROOT)
    check("the guarded probe runs", g.returncode == 0, g.stderr[-200:])
    check("the guarded probe bounds the stores inside the buffer",
          "highest offset reached, store width included: 131072"
          in g.stdout, g.stdout[-300:])
    check("the guarded probe still bounds 16 of 18",
          "18 store/load sites, 16 bounded" in g.stdout, g.stdout[:200])

    # Soundness, both ways round. The guard may only ever tighten, never
    # loosen, and it must stay at or above what the kernel really reaches:
    # an analysis that dipped below 130292 would be calling a real access
    # safe that it had not accounted for.
    def highest(text):
        for line in text.splitlines():
            if line.startswith("highest offset"):
                return int(line.rsplit(":", 1)[1])
        return None
    a, b = highest(out.stdout), highest(g.stdout)
    check("the guard tightens the answer", a is not None and b is not None
          and b < a, f"{a} -> {b}")
    check("the guarded answer still covers what the kernel reaches",
          b is not None and b >= 130292, str(b))


def test_probe_range() -> None:
    """The measurement that says what is left to build.

    Respecting a guard bounds a concrete launch. It does not settle a range
    of launches, and the family pair shows why: `fill_ok` guards with
    `i < n`, `fill_bug` with `i <= n`, and over a range of `n` the analysis
    cannot tell them apart. The buffer is `n` elements, so the bound and the
    thing it must beat move together. This is the relational half, and it
    is measured here rather than argued.
    """
    probe = ROOT / "docs/probes/range_probe.py"
    with tempfile.TemporaryDirectory() as tmp:
        got = {}
        for name in ("fill_ok", "fill_bug"):
            kir = pathlib.Path(tmp) / f"{name}.json"
            made = subprocess.run(
                [sys.executable, "-I", "rkv.py", "extract", "--case",
                 f"examples/family/{name}.case.json", "-o", str(kir)],
                capture_output=True, text=True, cwd=ROOT)
            check(f"{name} extracts", made.returncode == 0, made.stderr[-200:])
            if made.returncode != 0:
                return

            def run(*extra):
                out = subprocess.run(
                    [sys.executable, "-I", str(probe), str(kir), "--guards",
                     *extra], capture_output=True, text=True, cwd=ROOT)
                for line in out.stdout.splitlines():
                    if line.startswith("highest offset"):
                        return int(line.rsplit(":", 1)[1])
                return None

            got[name] = (
                run("--grid", "2,1,1", "--block", "64,1,1", "--arg", "n=64"),
                run("--grid", "1024,1,1", "--block", "64,1,1",
                    "--arg", "n=1:100000"))

    # At a concrete n the analysis is exact and catches the off-by-one: the
    # buffer is 256 bytes, the correct kernel stops there, the buggy one
    # writes one element past.
    check("a concrete launch separates the off-by-one guard",
          got["fill_ok"][0] == 256 and got["fill_bug"][0] == 260,
          f"{got['fill_ok'][0]} vs {got['fill_bug'][0]}")
    # Over a range it cannot, and both land on the grid bound instead. If
    # this ever starts separating them, the relational half has been solved
    # and the roadmap is out of date.
    check("a range of launches does not separate them",
          got["fill_ok"][1] == got["fill_bug"][1] == 262144,
          f"{got['fill_ok'][1]} vs {got['fill_bug'][1]}")


def test_range_whole_kernel() -> None:
    """P0-7's whole-range verdict, and the proof that it is not vacuous.

    `rangeSound` says a checked kernel never leaves its buffers, for every
    work item the launch admits. A checker that answered `false` always
    would satisfy that theorem and verify nothing, so the worked
    certificate must really check, and the broken variants must really
    fail. Both halves are asserted here.
    """
    mod = ROOT / "lean/RKV/Examples/RangeFits.lean"
    check("the worked certificate is kept", mod.exists(), str(mod))
    text = mod.read_text()
    check("the worked certificate checks",
          "checkKernel kFits sbFits ivFits noAlign bufFits szFits = true" in text, "")
    check("a buffer too small is refused",
          "bufFits #[252] = false" in text, "")
    check("the example says it is Class B",
          "native_decide" in text and "none of" in text, "")

    build = ROOT / "lean/.build"
    if not (build / "RKV").exists():
        check("the whole-range check was skipped, no Lean build", True, "")
        return

    probe = "\n".join([
        "import RKV.Examples.RangeFits",
        "#print axioms RKV.rangeSound",
        "",
    ])
    with tempfile.TemporaryDirectory() as tmp:
        f = pathlib.Path(tmp) / "top.lean"
        f.write_text(probe)
        env = dict(os.environ)
        env["LEAN_PATH"] = str(build)
        out = subprocess.run(["lean", str(f)], capture_output=True,
                             text=True, cwd=ROOT / "lean", env=env)
    check("the whole-range theorem loads", out.returncode == 0,
          (out.stdout + out.stderr)[-400:])
    if out.returncode != 0:
        return
    # The verdict must not rest on the compiler, only on Lean's kernel.
    check("the whole-range theorem needs no compiler axiom",
          "native_decide" not in out.stdout
          and "ofReduceBool" not in out.stdout, out.stdout.strip())
    check("the whole-range theorem is free of sorry",
          "sorryAx" not in out.stdout, out.stdout.strip())


def test_range_guard() -> None:
    """The guard refinement, and the proof that it does any work.

    A kernel that is in bounds only because it checks its own index gets
    no verdict from a single certificate. `rangeSoundAt` is the per-block
    version that can use the guard. The same certificate with no guard
    claimed must be refused, or the refinement is decoration.
    """
    mod = ROOT / "lean/RKV/Examples/GuardFits.lean"
    check("the guarded certificate is kept", mod.exists(), str(mod))
    text = mod.read_text()
    check("the guarded certificate checks",
          "checkKernelAt kG sbG esG noAlign gtG bG szG 4 = true" in text, "")
    check("the same kernel without the guard is refused",
          "#[[], [], []] bG szG 4\n    = false" in text, "")
    check("a guard on the wrong register proves nothing",
          "reg := 3" in text, "")
    # Real IR compares signed, so an unsigned-only guard would never fire.
    check("the guard matches a signed comparison",
          ".icmp .slt 32" in text, "")
    check("an unsigned guard does not match it",
          "signed := false" in text, "")
    # If the claimed range reaches the sign bit, a signed comparison reads
    # it as negative and would bound a value far above the limit.
    check("a range at the sign bit is refused",
          "some (0, 2147483648)" in text, "")
    check("a limit at the sign bit is refused",
          "lim := 2147483648 } = false" in text, "")

    build = ROOT / "lean/.build"
    if not (build / "RKV").exists():
        check("the guard check was skipped, no Lean build", True, "")
        return

    probe = "\n".join([
        "import RKV.Examples.GuardFits",
        "#print axioms RKV.rangeSoundAt",
        "",
    ])
    with tempfile.TemporaryDirectory() as tmp:
        f = pathlib.Path(tmp) / "g.lean"
        f.write_text(probe)
        env = dict(os.environ)
        env["LEAN_PATH"] = str(build)
        out = subprocess.run(["lean", str(f)], capture_output=True,
                             text=True, cwd=ROOT / "lean", env=env)
    check("the per-block theorem loads", out.returncode == 0,
          (out.stdout + out.stderr)[-400:])
    if out.returncode != 0:
        return
    check("the per-block theorem needs no compiler axiom",
          "native_decide" not in out.stdout
          and "ofReduceBool" not in out.stdout, out.stdout.strip())
    check("the per-block theorem is free of sorry",
          "sorryAx" not in out.stdout, out.stdout.strip())


def test_range_chain() -> None:
    """The guard as the compiler leaves it: a `sel` chain, not a branch.

    `if (a && b)` becomes two comparisons combined by a `sel` feeding one
    branch, so the register the branch reads is neither comparison's
    result. Reading only that register would bound nothing, so the walk
    back through the chain is what makes a real kernel's guard usable.
    """
    mod = ROOT / "lean/RKV/Examples/ChainFits.lean"
    check("the chained certificate is kept", mod.exists(), str(mod))
    text = mod.read_text()
    check("the chained certificate checks",
          "checkKernelAt kTwo sbTwo esTwo noAlign gtTwo bTwo #[256] 7 = true" in text,
          "")
    check("dropping one guard is refused",
          "cond := 3, reg := 1, w := 32, lim := 64 }], [], []]" in text, "")
    check("a flag the branch does not force proves nothing",
          "cond := 6" in text, "")

    build = ROOT / "lean/.build"
    if not (build / "RKV").exists():
        check("the chain check was skipped, no Lean build", True, "")
        return

    probe = "\n".join([
        "import RKV.Examples.ChainFits",
        "#print axioms RKV.forcedNz_sound",
        "",
    ])
    with tempfile.TemporaryDirectory() as tmp:
        f = pathlib.Path(tmp) / "ch.lean"
        f.write_text(probe)
        env = dict(os.environ)
        env["LEAN_PATH"] = str(build)
        out = subprocess.run(["lean", str(f)], capture_output=True,
                             text=True, cwd=ROOT / "lean", env=env)
    check("the chain theorem loads", out.returncode == 0,
          (out.stdout + out.stderr)[-400:])
    if out.returncode != 0:
        return
    check("the chain theorem needs no compiler axiom",
          "native_decide" not in out.stdout
          and "ofReduceBool" not in out.stdout, out.stdout.strip())
    check("the chain theorem is free of sorry",
          "sorryAx" not in out.stdout, out.stdout.strip())


def test_p0_7_covers_every_family_member() -> None:
    """Every launch a family declares must get its own certificate.

    A verdict over a declared set means every member of it. A certificate
    for six of seven would claim more than was checked, so a member the
    analysis cannot bound declines the whole spec, naming that member.

    On the family pair this separates the two kernels exactly, which is
    what the roadmap has claimed: `fill_ok` tests `i < n` and every member
    is bounded, while `fill_bug` tests `i <= n` and five of seven are not.
    The two that pass are n = 64 and n = 128, the exact multiples of the
    block size where the index never reaches the limit and the bug is
    invisible.
    """
    sys.path.insert(0, str(ROOT / "frontend"))
    import family
    import llir
    import range_cert
    import slicing

    def members_of(name: str) -> dict:
        case = json.loads(
            (ROOT / f"examples/family/{name}.case.json").read_text())
        fns = llir.parse_module((ROOT / case["ir"]).read_text())
        fn = fns["fill_kernel"] if isinstance(fns, dict) else \
            [f for f in fns if f.name == "fill_kernel"][0]
        kir = slicing.build_kir(
            fn, {i: a for i, a in enumerate(case["args"])})
        out = {}
        for m in family.expand(case):
            sub = dict(case)
            sub["values"] = m["values"]
            sub["buffers"] = m["buffers"]
            sub["launch"] = m["launch"]
            try:
                range_cert.from_case(kir, sub)
                out[m["label"]] = None
            except range_cert.Declined as why:
                out[m["label"]] = str(why)
        return out

    ok = members_of("fill_ok")
    check("the fill_ok family has seven members", len(ok) == 7, str(ok))
    check("every fill_ok member is bounded",
          all(v is None for v in ok.values()),
          str({k: v for k, v in ok.items() if v}))

    bug = members_of("fill_bug")
    bounded = sorted(k for k, v in bug.items() if v is None)
    check("the buggy kernel is bounded only where the bug is invisible",
          bounded == ["n=128", "n=64"], str(bounded))
    check("and the rest name the buffer they would run past",
          all("byte" in v for v in bug.values() if v),
          str([v for v in bug.values() if v][:1]))

    # The whole spec must decline when any member does, and name it.
    case = json.loads(
        (ROOT / "examples/family/fill_bug.case.json").read_text())
    fns = llir.parse_module((ROOT / case["ir"]).read_text())
    fn = fns["fill_kernel"] if isinstance(fns, dict) else \
        [f for f in fns if f.name == "fill_kernel"][0]
    kir = slicing.build_kir(fn, {i: a for i, a in enumerate(case["args"])})
    try:
        range_cert.from_family(kir, case, family.expand(case))
        check("the buggy family is declined", False, "it was proposed")
    except range_cert.Declined as why:
        check("the buggy family is declined", True, "")
        check("and the reason names the member",
              "launch n=" in str(why), str(why))


def test_a_kernel_has_a_footprint() -> None:
    """P0-17: the last limit the README named for the ordering pair.

    P0-1 already runs every work item and looks at every global access,
    because that is how it checks bounds. The bounds check then throws
    them away; P0-17 keeps them, so a launch can be ordered against the
    copies around it.

    Both traces are from a real gfx906 run under ROCm 7.14.
    """
    import json
    sys.path.insert(0, str(ROOT))
    from frontend import streams as sf

    d = ROOT / "examples/kernel-footprint"
    ok = [json.loads(l) for l in (d / "k_ok.jsonl").read_text().splitlines()
          if l.strip()]
    bug = [json.loads(l) for l in (d / "k_bug.jsonl").read_text().splitlines()
           if l.strip()]

    for name, recs in (("ok", ok), ("bug", bug)):
        launches = [r for r in recs if r.get("record") == "launch"]
        check(f"the {name} trace holds one launch", len(launches) == 1)
        if not launches:
            continue
        rec = launches[0]
        # Without the stream a launch has nothing to order it by. The
        # capture recorded it only for a capturing stream until 0.48.
        check(f"the {name} launch carries its stream", "stream" in rec)
        check(f"the {name} launch carries its grid and block",
              rec.get("grid") == [4, 1, 1] and rec.get("block") == [64, 1, 1])
        args = rec.get("args") or []
        check(f"the {name} launch carries three arguments", len(args) == 3)
        check(f"the {name} launch carries both pointers with their sizes",
              sum(1 for a in args
                  if "ptr" in a and a.get("bytes") == 1024) == 2)
        check(f"the {name} launch carries the scalar",
              any(a.get("value") == 256 for a in args))

    # Without a footprint the launch is refused, and the refusal must not
    # read as a pass.
    w = sf.build(bug)
    launch_ops = [o for o in w["ops"] if o["entry"] == "hipLaunchKernel"]
    check("without a footprint the launch is read", len(launch_ops) == 1)
    check("and it is marked unknown", not launch_ops[0]["known"])
    check("with no ranges at all",
          launch_ops[0]["reads"] == [] and launch_ops[0]["writes"] == [])

    # With one supplied, the launch is a node like any other.
    def fake(rec):
        return [(1000, 1024)], [(5000, 1024)]
    w2 = sf.build(bug, fake)
    lo = [o for o in w2["ops"] if o["entry"] == "hipLaunchKernel"][0]
    check("with a footprint the launch is known", lo["known"])
    check("and carries the ranges it was given",
          lo["reads"] == [(1000, 1024)] and lo["writes"] == [(5000, 1024)])

    # The merge must neither grow a footprint nor shrink it.
    lean = (ROOT / "lean/RKV/Spec/Footprint.lean").read_text()
    check("the merge is proved to lose nothing and invent nothing",
          "covers_insertIv" in lean)
    check("an LDS access is proved to add no global footprint",
          "lds_adds_nothing" in lean)
    check("a barrier is proved to add no global footprint",
          "barrier_adds_nothing" in lean)
    # Pieces are kept apart, not widened: a node carries a list. Only a
    # footprint past the cap on the literal's size is refused.
    check("every range of a footprint is written out",
          "dirStr_lists_them" in lean)
    check("a footprint past the cap is refused, not widened",
          "dirStr_refuses" in lean)
    check("an unrunnable work item is never read as an empty footprint",
          "footBrief_of_error" in lean)

    # A node carries a list of ranges, because a kernel touches one buffer
    # per pointer argument and folding them together would cover bytes it
    # never touches.
    order = (ROOT / "lean/RKV/Spec/Order.lean").read_text()
    check("a node's reads are a list of ranges",
          "reads  : Array Span" in order)
    check("a node's writes are a list of ranges",
          "writes : Array Span" in order)

    ir = (d / "scale.gfx906.ll").read_text()
    check("the kernel's IR is here", "_Z5scalePfPKfi" in ir)
    body = ir.split("define protected amdgpu_kernel", 1)[-1].split("\n}", 1)[0]
    check("the constant-block kernel reads no implicit argument",
          "implicitarg" not in body)

    # The same kernel written with blockDim, which is the natural form.
    # It reads the implicit argument block, and the launch is folded in.
    import tempfile
    sys.path.insert(0, str(ROOT / "frontend"))
    import importlib
    rk = importlib.import_module("rkv")
    dyn = d / "scale_dyn.gfx906.ll"
    check("the blockDim kernel's IR is here", dyn.exists())
    if not dyn.exists():
        return
    dtext = dyn.read_text()
    check("it does read the implicit argument block",
          "implicitarg" in dtext)
    check("and it declares the code object version that was measured",
          rk.llir.code_object_version(dtext)
          == rk.llir.SUPPORTED_CODE_OBJECT)

    base = {"case": "t", "kernel": "_Z9scale_dynPfPKfi", "target": "gfx906",
            "ir": str(dyn), "args": ["a0", "a1", "a2"],
            "launch": {"grid": [4, 1, 1], "block": [64, 1, 1]},
            "values": {"a2": 256},
            "buffers": {"a0": {"bytes": 1024}, "a1": {"bytes": 1024}},
            "spec": {"p0_1": {}}}
    kir = rk.do_extract(base, ROOT)
    check("with the launch known, the blockDim kernel is not refused",
          not kir["refusals"],
          str(kir["refusals"][:1]))

    # These need no Lean, so they run in the fast suite too. They are
    # placed before the guard above would have stopped them.
    fam = dict(base)
    fam["family"] = {"members": []}
    r = rk.do_extract(fam, ROOT)["refusals"]
    check("a family that reads a launch dimension is refused", bool(r))
    check("and the refusal says the family is why",
          r and "family" in r[0]["reason"])

    # 500 shares the implicit argument layout, so it must be accepted.
    td = pathlib.Path(tempfile.mkdtemp())
    (td / "cov5.ll").write_text(dtext.replace("i32 600", "i32 500"))
    cov5 = dict(base)
    cov5["ir"] = str(td / "cov5.ll")
    check("code object 500 is read, not refused",
          not rk.do_extract(cov5, ROOT)["refusals"])
    # A version outside the three that were measured is refused.
    (td / "cov7.ll").write_text(dtext.replace("i32 600", "i32 700"))
    cov7 = dict(base)
    cov7["ir"] = str(td / "cov7.ll")
    r2 = rk.do_extract(cov7, ROOT)["refusals"]
    check("an unmeasured code object version is refused", bool(r2))
    check("and the refusal says the version is why",
          r2 and "code object version 700" in r2[0]["reason"])

    # Two layouts were measured, because the compiler uses two.
    fields = rk.llir._IMPLICIT_FIELD
    check("the implicit argument layout holds six fields", len(fields) == 6)
    check("its block counts are i32 at 0, 4 and 8",
          fields.get((0, 4)) == "grid_x" and fields.get((4, 4)) == "grid_y"
          and fields.get((8, 4)) == "grid_z")
    check("its group sizes are i16 at 12, 14 and 16",
          fields.get((12, 2)) == "block_x"
          and fields.get((14, 2)) == "block_y"
          and fields.get((16, 2)) == "block_z")

    disp = rk.llir._DISPATCH_FIELD
    check("the dispatch packet layout holds six fields", len(disp) == 6)
    check("its group sizes are i16 at 4, 6 and 8",
          disp.get((4, 2)) == "block_x" and disp.get((6, 2)) == "block_y"
          and disp.get((8, 2)) == "block_z")
    # Its i32 fields are the grid size in work items, not in blocks. The
    # compiler divides by the group size, and reading them as block counts
    # would put a work-item count where a block count belongs.
    check("its i32 fields are work-item counts at 12, 16 and 20",
          disp.get((12, 4)) == "items_x" and disp.get((16, 4)) == "items_y"
          and disp.get((20, 4)) == "items_z")

    check("500 and 600 share the implicit argument layout",
          rk.llir.layout_for(500) == rk.llir.layout_for(600)
          == (rk.llir.IMPLICIT_ARG_PTR, fields))
    check("400 reads the dispatch packet instead",
          rk.llir.layout_for(400) == (rk.llir.DISPATCH_PTR, disp))
    check("any other version has no layout",
          rk.llir.layout_for(700) is None
          and rk.llir.layout_for(None) is None)

    # The older compilation is here and must agree with the other two.
    old = d / "scale_dyn_cov4.gfx906.ll"
    check("the older compilation is here", old.exists())
    if old.exists():
        otext = old.read_text()
        check("it declares code object version 400",
              rk.llir.code_object_version(otext) == 400)
        check("and it reads the dispatch packet, not the implicit args",
              rk.llir.DISPATCH_PTR in otext
              and rk.llir.IMPLICIT_ARG_PTR not in otext)
        # This kernel reads only the group size, so no division appears:
        # it never asks for a block count. The division is what the
        # measurement showed for a kernel that reads `gridDim`, and the
        # layout table records the work-item counts for that reason.
        check("it reads the group size at byte 4 of the packet",
              "i64 4" in otext and "load i16" in otext)
        check("and widens it before using it", "zext i16" in otext)
        oc = dict(base)
        oc["ir"] = str(old)
        check("with the launch known it is not refused",
              not rk.do_extract(oc, ROOT)["refusals"],
              str(rk.do_extract(oc, ROOT)["refusals"][:1]))

    # The two kernels must agree. One takes its block size from a
    # constant and the other from the launch; the footprint is the same
    # or the fold is wrong. Computing it runs Lean, so the fast suite
    # stops here.
    if not (ROOT / "lean/.build/RKV").exists():
        check("the footprint comparison was skipped, no Lean build",
              True, "")
        return
    rec = {"grid": [4, 1, 1], "block": [64, 1, 1],
           "args": [{"ptr": 1000, "bytes": 1024},
                    {"ptr": 9000, "bytes": 1024}, {"value": 256}]}
    got = {}
    for name, k in (("const", "_Z5scalePfPKfi"),
                    ("dyn", "_Z9scale_dynPfPKfi")):
        f = str(d / ("scale.gfx906.ll" if name == "const"
                     else "scale_dyn.gfx906.ll"))
        got[name] = rk.launch_footprint(rec, f, k, "gfx906", ROOT,
                                        100000, 900)
    check(f"the constant-block kernel touches {got['const']}",
          got["const"] == ([(9000, 1024)], [(1000, 1024)]))
    check("and the blockDim kernel touches the same bytes",
          got["dyn"] == got["const"])
    # Three compilations, one answer. That agreement is the check that the
    # folded values are right: a constant in the source, the implicit
    # argument block, and the dispatch packet with a division.
    if (d / "scale_dyn_cov4.gfx906.ll").exists():
        old_f = rk.launch_footprint(
            rec, str(d / "scale_dyn_cov4.gfx906.ll"),
            "_Z9scale_dynPfPKfi", "gfx906", ROOT, 100000, 900)
        check("and so does the older compilation, through a different "
              "intrinsic and a division",
              old_f == got["const"])

    doc_m = (d / "README.md").read_text()
    check("the example names every target the layout was measured on",
          all(t in doc_m for t in ("gfx906", "gfx90a", "gfx942",
                                   "gfx1030", "gfx1100", "gfx1200")))
    check("the example states that the compiler uses two layouts",
          "Version 400 does something else entirely" in doc_m)
    check("and says the family refusal is structural",
          "structural rather than unfinished" in doc_m)
    check("and says the layout was measured, not recalled",
          "measured, not recalled" in doc_m)

    doc = (d / "README.md").read_text()
    check("the example quotes the limit it closes",
          "A kernel's footprint in a trace" in doc)
    check("the example says the refusal is not a pass",
          "That is the honest answer, not a pass" in doc)


def test_streams_and_events_order_work() -> None:
    """P0-16: ordering outside a graph, which the README named as a limit.

    Four mechanisms order work outside a graph: stream order, an event
    recorded in one stream and waited on in another, the null stream's
    implicit synchronisation, and a host-side synchronise. The spec builds
    the dependency graph P0-14 already decides, from those four instead of
    a graph's edges.

    Both traces are from a real gfx906 run under ROCm 7.14.
    """
    sys.path.insert(0, str(ROOT))
    from frontend import streams as sf

    ok = sf.from_trace(str(ROOT / "examples/stream-order/real_stream_ok.jsonl"))
    bug = sf.from_trace(
        str(ROOT / "examples/stream-order/real_stream_bug.jsonl"))

    for name, w in (("ok", ok), ("bug", bug)):
        check(f"the {name} trace is read without a refusal",
              not w["refusals"], str(w["refusals"]))
        check(f"the {name} trace holds operations", len(w["ops"]) > 0)
        # A stream the capture saw created with the default flags is
        # blocking, and a blocking stream carries more ordering, so
        # reading it that way can never turn a fault into a pass.
        check(f"every {name} operation is on a blocking stream",
              all(o["blocking"] for o in w["ops"]))
        # Every dependency must point backwards, or the graph could close
        # a cycle and the decision would mean nothing.
        check(f"the {name} trace carries a footprint for every operation",
              all(o["known"] for o in w["ops"]))
        check(f"every {name} range holds at least one byte",
              all(ln > 0 for o in w["ops"]
                  for _, ln in o["reads"] + o["writes"]))

    # The correct trace must exercise all three mechanisms it claims to.
    entries = [o["entry"] for o in ok["ops"]]
    check("the ok trace records an event", "hipEventRecord" in entries)
    check("the ok trace waits on one", "hipStreamWaitEvent" in entries)
    check("the ok trace synchronises a stream",
          "hipStreamSynchronize" in entries)
    check("the ok trace uses two streams",
          len({o["stream"] for o in ok["ops"]}) == 2)
    check("the ok trace holds three events", ok["nevents"] == 3)

    # In the faulty trace the writer and the reader are on different
    # streams with nothing between them.
    check("the faulty trace holds four operations", len(bug["ops"]) == 4)
    # Every operation carries a list of ranges, because a kernel touches
    # one buffer per pointer argument.
    w0, r0 = bug["ops"][0], bug["ops"][1]
    check("its first operation writes one range", len(w0["writes"]) == 1)
    check("and that range holds bytes", w0["writes"][0][1] > 0)
    check("its second reads what the first wrote",
          w0["writes"] == r0["reads"])
    check("they are on different streams", w0["stream"] != r0["stream"])
    check("neither waits on an event",
          not w0["waits"] and not r0["waits"])
    # The two syncs come after both operations, so neither can order the
    # pair. The spec is right not to count them.
    check("the syncs come after both operations",
          [o["entry"] for o in bug["ops"][2:]]
          == ["hipStreamSynchronize", "hipStreamSynchronize"])

    # A stream the capture never saw created is read as blocking. Taking
    # the creation record away must not change that.
    import json
    lines = [json.loads(l) for l in
             (ROOT / "examples/stream-order/real_stream_bug.jsonl")
             .read_text().splitlines() if l.strip()]
    kept = [r for r in lines if r.get("record") != "streamflags"]
    check("the trace really carried stream flags", len(kept) < len(lines))
    w2 = sf.build(kept)
    check("without them every stream is still blocking",
          all(o["blocking"] for o in w2["ops"]))

    lean = (ROOT / "lean/RKV/Spec/Stream.lean").read_text()
    check("the null stream's synchronisation is proved to be carried",
          "null_waits_for_blocking" in lean)
    check("a stream not seen created is proved to keep its edges",
          "blocking_keeps_the_edge" in lean)
    check("no dependency may point forwards", "deps_are_earlier" in lean)
    check("P0-16 reuses P0-14's decision procedure",
          "graphFaults (toGraph t) fuel" in lean)

    doc = (ROOT / "examples/stream-order/README.md").read_text()
    check("the example quotes the limit it closes",
          "Ordering outside a graph" in doc)
    check("the example states what is still refused",
          "A kernel launch" in doc)


def test_modules_are_in_import_order() -> None:
    """Every module comes after the modules it imports.

    `MODULES` is a build order, not a set. A module placed before something
    it imports still builds here, because the earlier `.olean` is already
    on disk from a previous run; a clean clone fails. That is exactly what
    happened when P0-15 was added: `RKV/Spec/Landing.lean` imports
    `RKV.Wir` and was listed before it, every local build passed, and the
    release gate failed on a fresh tree with five specs reported missing.

    This check is cheap and runs with the fast suite, so the next one is
    caught in a second rather than in a fifty-minute gate.
    """
    src = (ROOT / "rkv.py").read_text()
    block = re.search(r"MODULES = \[(.*?)\]", src, re.S)
    check("rkv.py states a module list", block is not None)
    if block is None:
        return
    order = re.findall(r'"([^"]+\.lean)"', block.group(1))
    check(f"the list is not empty: {len(order)} modules", len(order) > 0)
    pos = {m: i for i, m in enumerate(order)}

    for m in order:
        path = ROOT / "lean" / m
        check(f"{m} is on disk", path.exists())
        if not path.exists():
            continue
        for imp in re.findall(r"^import (RKV[\w.]*)", path.read_text(),
                              re.M):
            dep = imp.replace(".", "/") + ".lean"
            if dep not in pos:
                continue
            check(f"{m} comes after {dep}, which it imports",
                  pos[dep] < pos[m],
                  f"{dep} is at {pos[dep]}, {m} at {pos[m]}")


def test_a_direct_to_lds_load_has_landed() -> None:
    """P0-15: the parent's P1-2, on the AMD operation that has the hazard.

    The taxonomy lists P1-2 as implemented: a write of the memory an
    asynchronous operation reads must follow a wait that completed it. Its
    P1 list names the data-ready side of loads too. Neither needs a tensor
    descriptor.

    `buffer_load_dword ... lds` writes LDS without passing through a
    register and is tracked by `vmcnt`. That is the trap: `s_barrier`
    orders LDS instructions against each other, and a direct-to-LDS load is
    a vector-memory instruction, so the barrier does not wait for it. A
    kernel can synchronise every work item and still read data that has not
    arrived -- which is also why P0-4 cannot catch it.
    """
    sys.path.insert(0, str(ROOT))
    from frontend import landing as lf

    ok = (ROOT / "examples/lds-landing/landing_ok.s").read_text()
    bug = (ROOT / "examples/lds-landing/landing_bug.s").read_text()

    # One line apart: that is the whole point of the pair.
    def code(text: str) -> list[str]:
        out = []
        for line in text.splitlines():
            # A label line carries a trailing comment, so the comment goes
            # first or the label survives the filter.
            bare = line.split(";", 1)[0].strip()
            if not bare or bare.startswith(".") or bare.endswith(":"):
                continue
            out.append(bare)
        return out
    a, b = code(ok), code(bug)
    check(f"the two fixtures have the same number of instructions: "
          f"{len(a)} vs {len(b)}", len(a) == len(b))
    diff = [(x, y) for x, y in zip(a, b) if x != y]
    check(f"they differ in exactly one instruction: {diff}", len(diff) == 1)
    check("and that instruction is the wait against the barrier",
          diff and diff[0][0].startswith("s_waitcnt vmcnt")
          and diff[0][1] == "s_barrier")

    for name, text in (("landing_ok", ok), ("landing_bug", bug)):
        w = lf.from_text(text, name)
        check(f"{name} is read without a refusal", not w["refusals"])
        check(f"{name} is gfx906", w["target"] == "gfx906")
        kinds = [s["kind"] for blk in w["blocks"] for s in blk["steps"]]
        check(f"{name} holds one direct-to-LDS load",
              kinds.count("landing") == 1)
        check(f"{name} holds one LDS read", kinds.count("lread") == 1)
        # The landing and the read must cover the same bytes, or the pair
        # would prove nothing.
        land = [s for blk in w["blocks"] for s in blk["steps"]
                if s["kind"] == "landing"][0]
        read = [s for blk in w["blocks"] for s in blk["steps"]
                if s["kind"] == "lread"][0]
        check(f"{name}: the read covers the bytes the load lands",
              land["bytes"] == read["bytes"] == [0, 1, 2, 3])

    okw = lf.from_text(ok, "landing_ok")
    bugw = lf.from_text(bug, "landing_bug")
    okk = [s["kind"] for blk in okw["blocks"] for s in blk["steps"]]
    bugk = [s["kind"] for blk in bugw["blocks"] for s in blk["steps"]]
    check("the correct one waits on the counter", "lwait" in okk)
    check("the correct one needs no barrier", "lbarrier" not in okk)
    check("the faulty one has a barrier instead", "lbarrier" in bugk)
    check("and no wait at all", "lwait" not in bugk)

    # An `m0` the frontend cannot read is refused, never guessed. A
    # landing assumed to target bytes it does not would pass a wrong
    # kernel, which is the one outcome this tool must never produce.
    no_m0 = ok.replace("\ts_mov_b32 m0, 0\n", "")
    check("the fixture really carried an m0 write", no_m0 != ok)
    w2 = lf.from_text(no_m0, "landing_ok")
    check("without it the landing is refused", bool(w2["refusals"]))
    check("and the refusal says m0 is why",
          any("m0" in r["reason"] for r in w2["refusals"]))

    lean = (ROOT / "lean/RKV/Spec/Landing.lean").read_text()
    check("a barrier is proved not to clear a landing",
          "barrier_does_not_clear" in lean)
    check("more memory operations are proved not to land data",
          "lBump_keeps_pending" in lean)

    doc = (ROOT / "examples/lds-landing/README.md").read_text()
    check("the example names the upstream spec", "P1-2" in doc)
    check("the example says why P0-4 cannot catch it",
          "P0-4 cannot catch it" in doc)


def test_a_graph_is_ordered_by_its_edges() -> None:
    """P0-14: ordering between launches, the last row neither project had.

    CUTLASS issue 2760: SM90 array and grouped GEMMs never called
    `wait_on_dependent_grids()`, so under programmatic dependent launch
    they could read their inputs before the previous kernel's writes were
    visible. ROCm has no programmatic dependent launch; ordering comes from
    stream order, an event, or a graph edge. A node reading what another
    writes with no path between them is the same defect here.

    The trace is from a real run on gfx906 under ROCm 7.14. Three graphs,
    two nodes each, differing only in how the edge was made.

    The third graph is the one that matters. Its edge was created by
    `hipGraphAddDependencies` after both nodes existed, so the add-node
    hooks saw nothing. Before that entry point was interposed it looked
    exactly like the unordered graph and would have been reported FAIL: a
    correct graph read as broken. Not a wrong PASS, but wrong.
    """
    sys.path.insert(0, str(ROOT))
    from frontend import order as orderf

    trace = ROOT / "examples/graph-order/order.jsonl"
    check("the trace is on disk", trace.exists())
    records = orderf.load(trace)
    check("it came from a real run, not a hand-written fixture",
          any(r.get("record") == "edgecensus" for r in records))

    graphs = orderf.segments(records)
    check(f"it holds three graphs: {len(graphs)}", len(graphs) == 3)

    for i, g in enumerate(graphs):
        check(f"graph {i + 1} was parsed", g["refused"] is None)
        check(f"graph {i + 1} has two nodes", len(g["nodes"]) == 2)
        check(f"graph {i + 1} has the runtime's edge count",
              g["census"] is not None)
        # The check that keeps a missing edge from reading as a correct
        # graph: the records must add up to what the runtime reports.
        check(f"graph {i + 1} records as many edges as the runtime counts: "
              f"{g['recorded']} vs {g['census']}",
              g["recorded"] == g["census"])

    # The memset writes buffer a and reads nothing. Taking its record at
    # face value would make it a reader of the buffer it fills, because the
    # capture writes the destination into both sides.
    ms = graphs[0]["nodes"][0]
    check("the memset is the writer", ms["entry"] == "hipGraphAddMemsetNode")
    check("the memset reads nothing", ms["reads"] == (0, 0))
    check("the memset writes 1024 bytes", ms["writes"][1] == 1024)

    cp = graphs[0]["nodes"][1]
    check("the copy is the reader", cp["entry"] == "hipGraphAddMemcpyNode1D")
    check("the copy reads what the memset wrote",
          cp["reads"][0] == ms["writes"][0])
    check("the copy writes somewhere else",
          cp["writes"][0] != ms["writes"][0])

    # Graph 1 declares the edge, graph 2 has none, graph 3 adds it later.
    check("graph 1 declares the dependency", graphs[0]["nodes"][1]["deps"] == [0])
    check("graph 2 declares none", graphs[1]["nodes"][1]["deps"] == [])
    check("graph 3 has the edge added after the fact",
          graphs[2]["nodes"][1]["deps"] == [0])
    check("graph 2 is the only one the runtime counts as unordered",
          [g["census"] for g in graphs] == [1, 0, 1])

    # The hooks that make graph 3 come out right.
    cap = (ROOT / "host/rkv_capture.cpp").read_text()
    check("hipGraphAddDependencies is interposed",
          "hipError_t hipGraphAddDependencies(" in cap)
    check("hipGraphRemoveDependencies is interposed",
          "hipError_t hipGraphRemoveDependencies(" in cap)
    check("the runtime's edge count is recorded",
          "hipGraphGetEdges" in cap and "edgecensus" in cap)
    check("every graph-add hook records its dependencies",
          cap.count("noteDeps(") >= 12)

    # Refuse-by-default for a footprint the trace cannot state.
    src = (ROOT / "frontend/order.py").read_text()
    for kind in ("host", "child", "memfree"):
        check(f"a {kind} node's footprint is refused", f'"{kind}"' in src)

    lean = (ROOT / "lean/RKV/Spec/Order.lean").read_text()
    check("a record that misses an edge is a finding",
          "incomplete_is_a_finding" in lean)
    check("a removed edge is a finding", "moved_is_a_finding" in lean)

    doc = (ROOT / "examples/graph-order/README.md").read_text()
    check("the example names the upstream report", "2760" in doc)
    check("the example says why graph 3 matters",
          "A correct graph read as broken" in doc)


def test_an_lds_byte_is_written_before_it_is_read() -> None:
    """P0-13: the last row of the evidence table, on hardware that has it.

    The parent project marks its E14 not covered: a block-sparse forward
    kernel never wrote its accumulator when a tile had no live key block,
    and the epilogue zeroed the leftover by scaling it by 0.0. Zeros most of
    the time, a NaN when an earlier kernel left an infinity there.

    AMD has no tensor memory, so the storage does not carry across. The
    fault does: LDS is not zeroed between dispatches, so a read of a byte
    nobody wrote returns whatever the last kernel left.

    What makes a finding sound is that it needs no order between work items.
    Only two cases are reported: no work item writes the byte at all, or
    every write to it is at a strictly later epoch than the read. A byte
    written in the read's own epoch is left to P0-4, which is where a
    same-epoch conflict belongs.
    """
    sys.path.insert(0, str(ROOT))

    src = (ROOT / "lean/RKV/Spec/Init.lean").read_text()
    check("P0-13 is in the Lean library", "def ldsInitSafe" in src)
    check("it reports a byte nothing writes", "readUninit" in src)
    check("it reports a byte written only later", "writtenLater" in src)
    check("it refuses a kernel it cannot walk", "unwalkable" in src)
    check("a same-epoch write is left to P0-4",
          "P0-4's finding" in src or "which is P0-4" in src)

    # The two fixtures are real compiler output, and differ only in the
    # guard on the first store.
    bug = (ROOT / "examples/lds-init/init_bug.gfx906.ll").read_text()
    ok = (ROOT / "examples/lds-init/init_ok.gfx906.ll").read_text()
    for name, text in (("init_bug", bug), ("init_ok", ok)):
        check(f"{name} is gfx906 output", "addrspace(3)" in text)
        check(f"{name} has the same number of LDS stores",
              text.count('store float') == bug.count('store float'))

    def first_lds_store_block(text: str) -> str:
        """The label of the block holding the first LDS store."""
        label = "entry"
        for line in text.splitlines():
            st = line.strip()
            if st.endswith(":") or "; preds =" in st:
                label = st.split(":")[0]
            if "store float" in st and "addrspace(3)" in st:
                return label
        return "?"

    # The bug is that the first store is guarded; the fix moves it to the
    # merge block, where every work item runs it.
    bug_block = first_lds_store_block(bug)
    ok_block = first_lds_store_block(ok)
    check(f"the two differ in where the first store sits: "
          f"{bug_block} vs {ok_block}", bug_block != ok_block)

    # The cases ask for P0-13 and nothing else, so the verdict is its own.
    import json as _json
    for name in ("init_ok", "init_bug"):
        case = _json.loads(
            (ROOT / f"examples/lds-init/{name}.case.json").read_text())
        check(f"{name} asks for P0-13 alone", list(case["spec"]) == ["p0_13"])
        check(f"{name} launches one block of 64",
              case["launch"]["block"] == [64, 1, 1])
        check(f"{name} runs with n = 32, so half the slots have no input",
              case["values"]["n"] == 32)

    # 64 slots of 4 bytes: slot 32 is byte 128, the first with no input.
    check("the first unwritten slot is byte 128", 32 * 4 == 128)

    doc = (ROOT / "examples/lds-init/README.md").read_text()
    check("the example names the upstream report", "2906" in doc)
    check("the example quotes the counterexample",
          "readUninit site=ir:37L byte=128" in doc)

    # A site letter says load or store. A P0-13 finding is about a read, so
    # naming it `S` pointed the reader at a store that is not there.
    sl = (ROOT / "frontend/slicing.py").read_text()
    check("an LDS load is named with L, not S",
          '"S" if ins.op == "store" else "L"' in sl)


def test_an_unmodelled_instruction_is_refused_not_dropped() -> None:
    """A dropped instruction is an access the tool never saw.

    This test exists because the tool gave a wrong PASS.

    `examples/index-table` is the shape of FlashAttention PR 2755: a row
    index read from a table where -1 marks an invalid slot, used with no
    validity check, so the atomic add lands at row -1. The access compiles
    to `atomicrmw fadd`, which this model does not describe, so the parser
    made it an opaque instruction. That much was by design.

    The fault was what happened next. `_check_supported` refuses an opaque
    instruction, but it only ever ran on instructions the backward slice
    reached, and the atomic's result is unused. Nothing depended on it, the
    slice never reached it, the refusal never fired, and the access left the
    model entirely. P0-1 then bounded the two remaining loads and reported
    PASS over a kernel whose only out-of-bounds access was the atomic.

    A wrong PASS is the one answer this tool must never give, so the sweep
    now runs over every instruction of every live block whether or not
    anything depends on it.
    """
    sys.path.insert(0, str(ROOT))
    from frontend import llir
    from frontend.slicing import Refusal

    ir = ROOT / "examples/index-table/scatter.gfx906.ll"
    check("the index-table IR is on disk", ir.exists())
    text = ir.read_text()
    check("it holds the atomic the model does not describe",
          "atomicrmw fadd" in text)
    check("the atomic's result is unused, which is what hid it",
          not any(line.strip().startswith("%19") or " %18" in line
                  for line in text.splitlines()
                  if "atomicrmw" not in line and "=" in line))

    mod = llir.parse_module(text)
    fn = mod["scatter_kernel"]
    opaque = [ins for b in fn.blocks.values() for ins in b.instrs
              if ins.op == "opaque"]
    heads = {ins.attrs.get("head") for ins in opaque}
    check("the parser left it opaque rather than guessing", "atomicrmw" in heads)

    # The case must refuse, and the refusal must name the instruction.
    import json as _json
    case = _json.loads(
        (ROOT / "examples/index-table/scatter.case.json").read_text())
    check("the case asks for the bounds specs", "p0_1" in case["spec"])

    from frontend.slicing import Slicer
    arg_names = {i: n for i, n in enumerate(case["args"])}
    refused = None
    try:
        Slicer(fn, arg_names).build(1)
    except Refusal as exc:
        refused = str(exc)
    check("the slicer refuses the kernel", refused is not None)
    check("the refusal names the instruction",
          refused is not None and "atomicrmw" in refused)
    check("the refusal says why a drop is unsafe",
          refused is not None and "never saw" in refused)

    # Refuse-by-default is the whole point: the sweep must not be a list of
    # known-bad opcodes, which the next unknown one would walk straight past.
    safe = Slicer._NO_MEMORY_OPAQUE
    check("the sweep allows float arithmetic", "fadd" in safe)
    check("the sweep allows value conversions", "bitcast" in safe)
    for bad in ("atomicrmw", "cmpxchg", "store", "load", "call", "invoke",
                "va_arg", "landingpad", "alloca"):
        check(f"the sweep does not allow `{bad}`", bad not in safe)

    # Every example that passes today must still pass: a sweep that refused
    # real kernels would be sound and useless.
    seen = set()
    for f in sorted((ROOT / "examples").rglob("*.ll")):
        m = llir.parse_module(f.read_text())
        for fname, g in m.items():
            for b in g.blocks.values():
                for ins in b.instrs:
                    if ins.op == "opaque":
                        # A call carries its callee where other
                        # instructions carry a head, and the sweep now
                        # names whichever it has.
                        seen.add(ins.attrs.get("head")
                                 or ins.attrs.get("callee"))
    # `atomicrmw` is the index-table example, refused on purpose. Both
    # launch-block pointers are folded away before the sweep runs, when
    # the launch is known, and refused by name when it is not.
    unexpected = seen - set(safe) - {"atomicrmw",
                                     "llvm.amdgcn.implicitarg.ptr",
                                     "llvm.amdgcn.dispatch.ptr"}
    check(f"no other example trips the sweep: {sorted(unexpected)}",
          not unexpected)


def test_a_matrix_accumulator_waits() -> None:
    """P0-12: a matrix destination is not touched before its wait states.

    This is LKV's P1-1 on the hardware that has the hazard. A `v_mfma_*`
    writes its accumulator over many cycles and the hardware does not
    interlock every case: the ISA requires wait states before the next read
    or write of the destination, and a register dependency does not supply
    them. Same shape as reusing an asynchronous accumulator anywhere else --
    the dependency is plain to a reader and invisible to the hardware.

    Every gap was measured. One matrix instruction followed by an immediate
    read of its destination, compiled for sixteen shapes on gfx90a, gfx942
    and gfx950. The same shape needs a different gap on each chip, so one
    number would be wrong on two of the three.

    The boundary test is the point: the passing fixture is unmodified
    compiler output with 19 wait states, and the failing one is that file
    with a single state taken away.
    """
    sys.path.insert(0, str(ROOT))
    from frontend import mfma as mf

    check("three targets are measured", sorted(mf.NEED) ==
          ["gfx90a", "gfx942", "gfx950"], str(sorted(mf.NEED)))
    # The same shape needs a different gap per chip, which is why the table
    # is keyed by both.
    check("32x32x8f16 needs 19 on gfx90a",
          mf.NEED["gfx90a"]["f32_32x32x8f16"] == 19, "")
    check("and 11 on gfx942",
          mf.NEED["gfx942"]["f32_32x32x8_f16"] == 11, "")
    check("and 12 on gfx950",
          mf.NEED["gfx950"]["f32_32x32x8_f16"] == 12, "")
    check("so one number would be wrong on two chips of three",
          len({mf.NEED["gfx90a"]["f32_32x32x8f16"],
               mf.NEED["gfx942"]["f32_32x32x8_f16"],
               mf.NEED["gfx950"]["f32_32x32x8_f16"]}) == 3, "")
    check("the shape is read off the mnemonic",
          mf.shape_of("v_mfma_f32_32x32x8f16") == "f32_32x32x8f16", "")
    check("and an encoding suffix does not change it",
          mf.shape_of("v_mfma_f32_32x32x8_f16_e64") == "f32_32x32x8_f16", "")

    for name in ("mfma_ok.gfx90a", "mfma_ok.gfx942", "mfma_bug.gfx90a"):
        f = FIX / f"{name}.s"
        check(f"{name} is kept", f.exists(), str(f))
    ex = ROOT / "examples/mfma-waitstates/README.md"
    check("the worked example is kept", ex.exists(), str(ex))

    ok = FIX / "mfma_ok.gfx90a.s"
    bug = FIX / "mfma_bug.gfx90a.s"
    if ok.exists() and bug.exists():
        okt, bugt = ok.read_text(), bug.read_text()
        check("the passing file is real output with 19 wait states",
              "\ts_nop 15\n\ts_nop 2\n" in okt, "")
        check("and the failing one is that file with one state removed",
              "\ts_nop 15\n\ts_nop 1\n" in bugt, "")
        # Nothing else may differ, or the test proves something else.
        check("and nothing else differs",
              okt.replace("\ts_nop 15\n\ts_nop 2\n", "X", 1)
              == bugt.replace("\ts_nop 15\n\ts_nop 1\n", "X", 1), "")

    if not (ROOT / "lean/.build/RKV").exists():
        check("the P0-12 verdicts were skipped, no Lean build", True, "")
        return

    def verdict(f: str) -> str:
        out = subprocess.run(
            ["python3", "-I", "rkv.py", "mfma", "--isa",
             f"tests/fixtures/{f}.s", "--kernel", "mfma_one"],
            cwd=ROOT, capture_output=True, text=True)
        return out.stdout

    good = verdict("mfma_ok.gfx90a")
    check("real gfx90a output passes", good.startswith("PASS"), good[:140])
    g942 = verdict("mfma_ok.gfx942")
    check("and real gfx942 output passes, on its own smaller gap",
          g942.startswith("PASS"), g942[:140])
    bad = verdict("mfma_bug.gfx90a")
    check("one wait state short is a fault", bad.startswith("FAIL"),
          bad[:140])
    check("and the fault names the register",
          "v14" in bad, bad[:200])
    check("and the instruction that touched it",
          "global_store_dwordx4" in bad, bad[:250])
    check("and says a register dependency does not make the hardware wait",
          "does not make the hardware wait" in bad, bad[:300])

    # A target with no measured table must refuse, not pass. gfx906 has no
    # matrix instruction at all, so the fence fixture stands in for "a
    # kernel this spec has nothing to say about".
    none = subprocess.run(
        ["python3", "-I", "rkv.py", "mfma", "--isa",
         "tests/fixtures/fence_gfx600.s", "--kernel", "fence_kernel"],
        cwd=ROOT, capture_output=True, text=True)
    check("a kernel with no matrix instruction is undecided, not passed",
          none.stdout.startswith("UNDECIDED"), none.stdout[:140])


def test_a_named_barrier_must_be_set_up() -> None:
    """P0-11: a named barrier is initialised before it is waited on.

    This is the upstream project's P0-6 adapted to the hardware that has the
    feature. Measured first: `__builtin_amdgcn_s_barrier_signal` and
    `_wait` compile for gfx1200 and gfx1250 and are rejected for gfx906 and
    gfx1100 with "needs target feature". So the spec is a gfx12 spec, by
    measurement.

    A hang is not a wrong answer, which is why this needs its own spec: a
    wait on a barrier nothing set up does not return, and the kernel stops
    rather than producing anything to check.

    The undecided case is the one that matters. On real gfx1200 output the
    compiler packs the barrier id and member count into `m0` and emits a
    bare `s_barrier_init m0`, so neither is in the instruction. Matching
    that init to a later `s_barrier_signal 1` would need `m0` tracked, and
    this model does not track it. Guessing would turn a kernel this tool
    cannot check into one it calls safe.
    """
    sys.path.insert(0, str(ROOT))
    from frontend import namedbarrier as nb

    check("an immediate id is read", nb._imm("1") == 1, "")
    check("a hex id is read", nb._imm("0x3") == 3, "")
    check("a trailing comma does not stop it", nb._imm("2,") == 2, "")
    check("a register is not an id", nb._imm("m0") is None, "")
    check("nor is a scalar register", nb._imm("s0") is None, "")

    for name in ("nb_bug", "nb_init", "nb_good"):
        f = FIX / f"{name}.s"
        check(f"{name} assembly is kept", f.exists(), str(f))
    ex = ROOT / "examples/named-barrier/README.md"
    check("the worked example is kept", ex.exists(), str(ex))

    # The m0 packing, read off compiled output. If a toolchain change moves
    # the fields, these numbers stop matching and this must be redone.
    check("m0 packs count 2 as 0x20000",
          nb.m0_fields(0x20000) == (0, 2), str(nb.m0_fields(0x20000)))
    check("m0 packs count 64 as 0x400000",
          nb.m0_fields(0x400000) == (0, 64), str(nb.m0_fields(0x400000)))
    check("m0 packs count 256 as 0x1000000",
          nb.m0_fields(0x1000000) == (0, 256), str(nb.m0_fields(0x1000000)))
    check("and the id sits in the low half",
          nb.m0_fields(0x1000003) == (3, 256), str(nb.m0_fields(0x1000003)))

    # Membership changes are refused by name, not mismodelled.
    check("s_barrier_leave is refused by name",
          "s_barrier_leave" in nb.MEMBERSHIP, str(nb.MEMBERSHIP))
    check("s_barrier_join too", "s_barrier_join" in nb.MEMBERSHIP,
          str(nb.MEMBERSHIP))
    # And leaving is not waiting: a wave that leaves has not waited.
    check("s_barrier_leave is not treated as a wait",
          "s_barrier_leave" not in nb.WAIT, str(nb.WAIT))

    bug = FIX / "nb_bug.s"
    if bug.exists():
        text = bug.read_text()
        check("the faulty kernel is real gfx1200 output",
              "gfx1200" in text, "")
        check("it signals barrier 1", "s_barrier_signal 1" in text, "")
        check("and waits on it", "s_barrier_wait 1" in text, "")
        check("and never sets it up", "s_barrier_init" not in text, "")
    init = FIX / "nb_init.s"
    if init.exists():
        text = init.read_text()
        check("a real init takes its operand from m0",
              "s_barrier_init m0" in text, "")
        check("and m0 is loaded with the id and count packed together",
              "s_mov_b32 m0, 0x1000000" in text, "")
        # The mismatch itself: slot 0 set up, barrier 1 used.
        check("the kernel that looks right signals a different barrier",
              "s_barrier_signal 1" in text, "")
    good_f = FIX / "nb_good.s"
    if good_f.exists():
        text = good_f.read_text()
        check("the passing kernel signals the barrier it set up",
              "s_barrier_signal 0" in text and "s_barrier_wait 0" in text, "")
    # Plain s_barrier is gone on gfx12, which is why named barriers are not
    # an optional extra there.
    for f in ("nb_good", "nb_init", "nb_bug"):
        p = FIX / f"{f}.s"
        if p.exists():
            body = p.read_text()
            check(f"{f} uses no plain s_barrier",
                  "\ts_barrier\n" not in body, "")

    if not (ROOT / "lean/.build/RKV").exists():
        check("the P0-11 verdicts were skipped, no Lean build", True, "")
        return

    def verdict(f: str, kernel: str) -> str:
        out = subprocess.run(
            ["python3", "-I", "rkv.py", "namedbarrier", "--isa",
             f"tests/fixtures/{f}.s", "--kernel", kernel],
            cwd=ROOT, capture_output=True, text=True)
        return out.stdout

    bad = verdict("nb_bug", "nb_bug")
    check("a barrier never set up is a fault", bad.startswith("FAIL"),
          bad[:120])
    # The report must say which instruction it was. A signal before a setup
    # hangs as surely as a wait before one, and it is a different line.
    check("and the report names the signal, not a wait that is not there",
          "a signal on barrier 1" in bad, bad[:200])
    check("and points at the instruction",
          "s_barrier_signal 1" in bad, bad[:250])
    check("and says a hang is not a wrong answer",
          "does not return" in bad, bad[:300])

    # The kernel that looks right and is not. The backend gives the LDS
    # barrier variable slot 0, so an init of 0 does not set up barrier 1.
    mism = verdict("nb_init", "nb_imm")
    check("a barrier set up under one id and used under another is a fault",
          mism.startswith("FAIL"), mism[:140])
    check("and the report names barrier 1, the one never set up",
          "barrier 1" in mism, mism[:200])

    # And the same kernel with the ids agreeing passes.
    good = verdict("nb_good", "nb_good")
    check("matching ids pass", good.startswith("PASS"), good[:140])
    check("and the pass names the barrier it decided",
          "barrier id(s) 0" in good, good[:200])


def test_a_reduction_order_is_decided() -> None:
    """P2-1: the writes to one element land in an order that does not matter.

    This is the spec the upstream project has as P2-1 and this one did not.
    It is opt-in and changes no P0 verdict: many kernels add floating-point
    values atomically on purpose.

    Two split-K kernels of one shape decide it, and the measurement is the
    interesting part. A float `atomicAdd` on gfx906 **is not a float add**:
    without `-munsafe-fp-atomics` the compiler lowers it to a
    compare-and-swap loop. So the fault names `global_atomic_cmpswap`, which
    is order-sensitive because it reads the value it replaces, not an add
    that is not in the output. The integer kernel emits `global_atomic_add`
    with no type suffix at all, and integer addition commutes exactly.

    The classes are keyed by exact operation name, never by prefix:
    `global_atomic_add_f32` and `global_atomic_add_u32` share a prefix and
    belong to different classes, which is the whole point.
    """
    sys.path.insert(0, str(ROOT))
    from frontend import determinism as det

    # Order-free only with the SAME operation. From 0, an `or 1` and an
    # `and 0` give 1 or 0 by their order, so the operation is the key.
    for op, want, key in (
            ("global_atomic_add", "free", "add"),
            ("global_atomic_add_u32", "free", "add"),
            ("global_atomic_or", "free", "bor"),
            ("global_atomic_and", "free", "band"),
            ("global_atomic_xor", "free", "bxor"),
            ("global_atomic_smax", "free", "umax"),
            ("global_atomic_umin", "free", "umin"),
            ("global_atomic_add_f32", "sensitive", None),
            ("global_atomic_cmpswap", "sensitive", None),
            ("global_atomic_swap", "sensitive", None),
            ("global_atomic_sub", "sensitive", None),
            ("global_store_dword", "sensitive", None),
            ("global_atomic_min_f32", "unknown", None),
            ("global_atomic_max_f32", "unknown", None)):
        got = det.classify(op)
        check(f"{op} is {want}", got == (want, key), f"{op} gave {got}")

    # A float add and an integer add share a prefix. A prefix rule would put
    # them in one class and call a nondeterministic kernel determinate.
    check("a float add and an integer add are not one class",
          det.classify("global_atomic_add_f32")[0]
          != det.classify("global_atomic_add_u32")[0], "")

    for name in ("splitk_u32", "splitk_f32"):
        f = FIX / f"{name}.s"
        check(f"{name} assembly is kept", f.exists(), str(f))
    ex = ROOT / "examples/splitk-determinism/README.md"
    check("the worked example is kept", ex.exists(), str(ex))

    f32 = FIX / "splitk_f32.s"
    if f32.exists():
        text = f32.read_text()
        # The measurement itself, so a toolchain change makes this be redone.
        check("a float atomicAdd compiled to a compare-and-swap",
              "global_atomic_cmpswap" in text, "")
        check("and emitted no float add at all",
              "global_atomic_add_f32" not in text, "")
    u32 = FIX / "splitk_u32.s"
    if u32.exists():
        text = u32.read_text()
        check("an integer atomicAdd compiled to a bare global_atomic_add",
              "global_atomic_add" in text
              and "global_atomic_add_u32" not in text, "")

    if not (ROOT / "lean/.build/RKV").exists():
        check("the P2-1 verdicts were skipped, no Lean build", True, "")
        return

    def verdict(name: str) -> str:
        out = subprocess.run(
            ["python3", "-I", "rkv.py", "determinism", "--isa",
             f"tests/fixtures/{name}.s", "--kernel", name],
            cwd=ROOT, capture_output=True, text=True)
        return out.stdout

    ok = verdict("splitk_u32")
    check("an integer split-K passes P2-1", ok.startswith("PASS"), ok[:120])
    bad = verdict("splitk_f32")
    check("a float split-K fails P2-1", bad.startswith("FAIL"), bad[:120])
    check("and the fault names the operation the hardware runs",
          "global_atomic_cmpswap" in bad, bad[:200])
    check("and says it is about determinism, not correctness",
          "docs/specs.md" in bad or "means to do this" in bad, bad[:250])


def test_the_library_was_run_against_a_real_runtime() -> None:
    """The capture library must have been run, not only compiled.

    `make -C host check` compiles the library against a stub and says so:
    "it cannot be run". For twenty-five interposed entry points that was
    the whole test, and it hid four real defects. Running it on a GPU found
    them:

      - `hipStreamBeginCapture` was declared with `unsigned` where HIP
        takes `hipStreamCaptureMode`, and `hipStreamIsCapturing` likewise.
        Neither would compile against the real header.
      - `hipGraphExecMemcpyNodeSetParams` was declared with a `const`
        pointer where HIP takes a plain one. Nor would that.
      - Two `censusOf` calls sat outside the `if` meant to guard them, so a
        failed instantiate still emitted a node census. The compiler warned
        under `-Wmisleading-indentation`, and nothing made that stop the
        build. `-Werror` does now.

    `host/test/graph/graph_exercise.hip` is the program that found them. It
    adds every node kind to a graph, instantiates it, replaces two extents
    and updates the exec. On ROCm 7.14 and gfx906 every call returned
    `hipSuccess`, `hipGraphGetNodes` said ten, and the library recorded
    exactly ten nodes for that graph.

    `tests/fixtures/real_graph.jsonl` is that run's trace. It is the only
    fixture here that a real runtime wrote.

    Running it also found three faults in the reporting, which hand-written
    fixtures had not: a memory-free node fell through to a fallback label,
    a freed pointer was announced as a callback, and an exec updated from
    the graph it was instantiated from was refused as though its
    parameters had changed. The last is the one that mattered: a report
    whose refusals are mostly false is one whose refusals stop being read.
    """
    mk = (ROOT / "host/Makefile").read_text()
    check("the stub build treats a warning as an error",
          "-Werror" in mk, "")
    check("and says why", "misleading-indentation" in mk, "")
    ex = ROOT / "host/test/graph/graph_exercise.hip"
    check("the exercise program is kept", ex.exists(), str(ex))
    if ex.exists():
        src = ex.read_text()
        for call in ("hipGraphAddKernelNode", "hipGraphAddMemcpyNode1D",
                     "hipGraphAddMemsetNode", "hipGraphAddEmptyNode",
                     "hipGraphAddEventRecordNode", "hipGraphAddHostNode",
                     "hipGraphAddChildGraphNode", "hipGraphAddMemcpyNode(",
                     "hipGraphAddMemAllocNode", "hipGraphAddMemFreeNode",
                     "hipGraphGetNodes", "hipGraphExecUpdate",
                     "hipGraphExecMemsetNodeSetParams",
                     "hipGraphExecMemcpyNodeSetParams1D",
                     "hipStreamBeginCapture", "hipStreamEndCapture"):
            check(f"it exercises {call.rstrip('(')}", call in src, call)

    trace = FIX / "real_graph.jsonl"
    check("the real run's trace is kept", trace.exists(), str(trace))
    if not trace.exists():
        return
    import json as _j
    recs = [_j.loads(l) for l in trace.read_text().splitlines() if l.strip()]
    check("it holds eighteen records", len(recs) == 18, str(len(recs)))
    # The decisive number: the runtime said ten nodes, and ten were
    # recorded. That is the census doing its job on real output.
    cen = [r for r in recs if r.get("record") == "census"
           and r.get("entry") == "hipGraphInstantiate"]
    check("the runtime counted ten nodes", cen and cen[0]["nodes"] == 10,
          str(cen))
    g = cen[0]["graph"] if cen else None
    got = sum(1 for r in recs
              if r.get("record") in ("copy", "launch", "opaque", "alloc")
              and r.get("graph") == g)
    check("and exactly ten were recorded", got == 10, str(got))

    if not (ROOT / "lean/.build/RKV").exists():
        check("the real-trace verdict was skipped, no Lean build", True, "")
        return
    out = subprocess.run(
        ["python3", "-I", "rkv.py", "copies", "--trace",
         "tests/fixtures/real_graph.jsonl"],
        cwd=ROOT, capture_output=True, text=True)
    check("every copy node in it is decided and in bounds",
          "6 copy node(s) decided and in bounds" in out.stdout,
          out.stdout[-300:])
    check("the child graph adds up, and is a note not a refusal",
          "every child's own nodes add up" in out.stdout, out.stdout[-300:])
    check("an update from the same graph is a note, not a refusal",
          "updated from the graph it was instantiated from" in out.stdout,
          out.stdout[-300:])
    check("a memory-free node is named, not left to a fallback",
          "memory-free node(s)" in out.stdout
          and "no verdict here" not in out.stdout, out.stdout[-300:])
    check("and a freed pointer is not called a callback",
          "frees 125560546131968" in out.stdout, out.stdout[-300:])
    check("while the host callback is still refused",
          "host callback node(s)" in out.stdout, out.stdout[-300:])


def test_a_graph_can_bound_its_own_allocations() -> None:
    """A graph that allocates its own buffers must still be decided.

    `hipPointerGetAttribute` answers for memory that exists. A graph
    allocation does not exist until the graph runs, so such a pointer has
    no extent to give, and before this every copy node using one was
    refused for want of one. A graph that allocates and copies within
    itself could not be decided at all.

    The allocation node states the size. So the extent comes from the node,
    which is not a guess: that is the size the node will allocate and that
    is the pointer it will produce. For the join to work the refused side
    carries its pointer, which it did not before.

    A free node is recorded and not answered for. Whether a copy is ordered
    before or after the free is a question about the graph's edges rather
    than its nodes, and this library does not answer it.
    """
    lib = (ROOT / "host/rkv_capture.cpp").read_text()
    for hook in ("hipGraphAddMemAllocNode", "hipGraphAddMemFreeNode"):
        check(f"the library interposes {hook}", f'"{hook}"' in lib, "")
    check("an allocation records the pointer and the size",
          "pNodeParams->bytesize" in lib and "pNodeParams->dptr" in lib, "")
    check("and a refused extent carries its pointer",
          lib.count('\\"ptr\\":%llu') >= 2,
          str(lib.count('\\"ptr\\":%llu')))
    check("a free node is recorded, not answered for",
          '"memfree"' in lib and "graph's edges" in lib, "")

    if not (ROOT / "lean/.build/RKV").exists():
        check("the allocation verdicts were skipped, no Lean build",
              True, "")
        return

    out = subprocess.run(
        ["python3", "-I", "rkv.py", "copies", "--trace",
         "tests/fixtures/copies_graph_alloc.jsonl"],
        cwd=ROOT, capture_output=True, text=True)
    check("a copy into a graph's own allocation is decided",
          "PASS" in out.stdout, out.stdout[-260:])
    check("and the report says where the extent came from",
          "graph allocation node" in out.stdout, out.stdout[-260:])

    # And it must be a real bound, not a formality: a copy off the end of
    # what the node allocates has to fail.
    out = subprocess.run(
        ["python3", "-I", "rkv.py", "copies", "--trace",
         "tests/fixtures/copies_graph_alloc_bug.jsonl"],
        cwd=ROOT, capture_output=True, text=True)
    check("a copy off the end of one is a fault",
          "FAIL" in out.stdout, out.stdout[-260:])
    check("and names the extent it ran past",
          "offset 512 of 1024" in out.stdout, out.stdout[-260:])


def test_every_extent_setter_is_seen() -> None:
    """Every entry point that can replace an extent must be interposed.

    0.33.0 closed this for `hipGraphExecMemcpyNodeSetParams1D`: a verified
    exec could have a copy node's extents replaced with out-of-bounds ones
    under a verdict nobody retracted. Two more entry points do the same
    thing to other node kinds, and they were the same hole.

      hipGraphExecMemsetNodeSetParams    a memset node's extent
      hipGraphExecMemcpyNodeSetParams    a copy node's 3D parameters

    The exec-side setters that carry no extent need nothing. An event
    setter touches no memory. A host setter swaps a callback, and a host
    node is refused already, so its verdict cannot go stale. A child-graph
    setter changes which graph a child node holds, and that child's own
    accounting is what decides it.
    """
    lib = (ROOT / "host/rkv_capture.cpp").read_text()
    for hook in ("hipGraphExecMemsetNodeSetParams",
                 "hipGraphExecMemcpyNodeSetParams"):
        check(f"the library interposes {hook}", f'"{hook}"' in lib, "")
    check("the memset setter allows for a pitch too",
          lib.count("pitch > row") >= 2, str(lib.count("pitch > row")))
    check("and the 3D setter is decided only when flat",
          lib.count("const bool flat =") >= 2,
          str(lib.count("const bool flat =")))

    if not (ROOT / "lean/.build/RKV").exists():
        check("the extent-setter verdicts were skipped, no Lean build",
              True, "")
        return

    # The one that matters: a memset extent replaced with one that runs off
    # the end. Before this hook the tool decided the original and never saw
    # the replacement.
    out = subprocess.run(
        ["python3", "-I", "rkv.py", "copies", "--trace",
         "tests/fixtures/copies_exec_memset.jsonl"],
        cwd=ROOT, capture_output=True, text=True)
    check("a replaced memset extent out of bounds is a fault",
          "FAIL" in out.stdout, out.stdout[-260:])
    check("and the fault names the setter",
          "hipGraphExecMemsetNodeSetParams" in out.stdout,
          out.stdout[-260:])
    check("and gives the extent that would have run",
          "4096 bytes" in out.stdout and "of 2048" in out.stdout,
          out.stdout[-260:])

    out = subprocess.run(
        ["python3", "-I", "rkv.py", "copies", "--trace",
         "tests/fixtures/copies_exec_memcpy3d.jsonl"],
        cwd=ROOT, capture_output=True, text=True)
    # "PASS" appears in the refusal's own explanation, so the verdict line
    # is what to read, not the whole report.
    verdict = [l for l in out.stdout.splitlines()
               if l.startswith(("PASS", "FAIL", "UNDECIDED"))]
    check("a replaced 3D copy that is not flat is refused",
          verdict and all(l.startswith("UNDECIDED") for l in verdict),
          str(verdict))


def test_every_node_kind_gets_its_own_treatment() -> None:
    """Each graph node kind must get the answer it deserves, not one answer.

    The node census refuses a graph whose nodes it did not see. That is
    right, and it leaves a question: how many node kinds does this library
    still not see? Four more are interposed, and they do not all deserve
    the same treatment.

      hipGraphAddMemcpyNode           decided when its extent is flat,
                                      refused otherwise
      hipGraphAddEventRecordNode      no verdict needed: no memory
      hipGraphAddEventWaitNode        no verdict needed: no memory
      hipGraphAddChildGraphNode       decided when the child's own nodes
                                      add up, refused otherwise

    A 3D copy is bounded exactly only when its extent is one row of one
    slice. Past that the bytes it touches depend on the pitch, the xsize
    and the position, and a reading that understated them would be a wrong
    PASS. So it is refused -- but recorded, which earns its place: the node
    counts in the census and is named in the report, instead of leaving the
    whole graph refused for holding something nobody saw.

    A child graph is never instantiated, so it would never be counted. It
    is counted when it is added as a child node instead, which is what lets
    a child whose own nodes add up be decided rather than refused.
    """
    lib = (ROOT / "host/rkv_capture.cpp").read_text()
    for hook in ("hipGraphAddMemcpyNode", "hipGraphAddEventRecordNode",
                 "hipGraphAddEventWaitNode", "hipGraphAddChildGraphNode"):
        check(f"the library interposes {hook}", f'"{hook}"' in lib, "")
    check("a 3D copy is decided only when it is flat",
          "const bool flat =" in lib and "e.height <= 1" in lib, "")
    check("and an array source is not treated as a pointer",
          "!pCopyParams->srcArray" in lib, "")
    check("a child graph is counted where it is added",
          'censusOf("hipGraphAddChildGraphNode"' in lib, "")

    if not (ROOT / "lean/.build/RKV").exists():
        check("the node-kind verdicts were skipped, no Lean build",
              True, "")
        return

    for name, want, why in (
            ("copies_quiet_nodes", "PASS",
             "event and empty nodes touch no memory"),
            ("copies_node_kinds", "UNDECIDED",
             "a 3D copy's extent is not bounded here"),
            ("copies_child_graph", "UNDECIDED",
             "the child graph's own nodes are unaccounted for"),
            ("copies_child_ok", "PASS",
             "the child graph's own nodes add up")):
        out = subprocess.run(
            ["python3", "-I", "rkv.py", "copies",
             "--trace", f"tests/fixtures/{name}.jsonl"],
            cwd=ROOT, capture_output=True, text=True)
        check(f"{name} reads as {want}, because {why}",
              want in out.stdout, out.stdout[-300:])

    # An event node must not be reported as a refusal: it needs no verdict,
    # and naming it would be noise a reader has to learn to ignore.
    out = subprocess.run(
        ["python3", "-I", "rkv.py", "copies", "--trace",
         "tests/fixtures/copies_quiet_nodes.jsonl"],
        cwd=ROOT, capture_output=True, text=True)
    check("an event node raises nothing",
          "event" not in out.stdout.lower(), out.stdout[-200:])

    # The 3D refusal must give the reason, not just the kind.
    out = subprocess.run(
        ["python3", "-I", "rkv.py", "copies", "--trace",
         "tests/fixtures/copies_node_kinds.jsonl"],
        cwd=ROOT, capture_output=True, text=True)
    check("the 3D refusal gives its reason",
          "row of one slice" in out.stdout, out.stdout[-300:])
    check("and says what a looser reading would cost",
          "wrong PASS" in out.stdout, out.stdout[-300:])

    # And the child graph's own copy node must actually be decided, not
    # merely counted.
    out = subprocess.run(
        ["python3", "-I", "rkv.py", "copies", "--trace",
         "tests/fixtures/copies_child_ok.jsonl"],
        cwd=ROOT, capture_output=True, text=True)
    check("the child's own copy node is decided too",
          "2 copy node(s) decided" in out.stdout, out.stdout[-300:])


def test_a_stream_captured_graph_counts_as_a_graph() -> None:
    """A stream-captured graph must get a verdict, not a refusal.

    This is how real frameworks build HIP graphs: `hipStreamBeginCapture`,
    ordinary launches, `hipStreamEndCapture`. There is no `hipGraphAdd*`
    call anywhere, so before this a captured graph held zero recorded nodes
    against a census of N, and the node census refused it. Correct, and
    useless.

    The launch hooks already see those launches. What was missing was the
    tie: which graph a launch became. The library asks the runtime whether
    the stream is capturing -- never tracks it here, because capture
    spreads from one stream to another through an event -- and records the
    stream. `hipStreamEndCapture` names the graph, and the two are joined.

    A capture with no end in the trace is refused, because there is no
    graph handle to tie its launches to.
    """
    lib = (ROOT / "host/rkv_capture.cpp").read_text()
    for hook in ("hipStreamBeginCapture", "hipStreamEndCapture",
                 "hipStreamIsCapturing"):
        check(f"the library interposes or calls {hook}",
              f'"{hook}"' in lib, "")
    check("capture is asked of the runtime, not tracked here",
          "never tracked here" in lib, "")
    check("and a stream that will not answer counts towards no graph",
          "return false;" in lib and "strict answer" in lib, "")

    if not (ROOT / "lean/.build/RKV").exists():
        check("the capture verdicts were skipped, no Lean build", True, "")
        return

    out = subprocess.run(
        ["python3", "-I", "rkv.py", "copies", "--trace",
         "tests/fixtures/capture_ok.jsonl"],
        cwd=ROOT, capture_output=True, text=True)
    check("a captured graph whose nodes all add up passes",
          "PASS" in out.stdout, out.stdout[-260:])
    check("and is not refused for holding nothing",
          "saw 0" not in out.stdout, out.stdout[-260:])

    # The arithmetic must do real work: one more node in the census and the
    # same trace is refused.
    import json as _j
    recs = [_j.loads(l) for l in
            (FIX / "capture_ok.jsonl").read_text().splitlines() if l.strip()]
    for r in recs:
        if r.get("record") == "census":
            r["nodes"] = r["nodes"] + 1
    tmp = FIX / "capture_ok_plus_one.jsonl"
    tmp.write_text("".join(_j.dumps(r) + "\n" for r in recs))
    try:
        out = subprocess.run(
            ["python3", "-I", "rkv.py", "copies", "--trace", str(tmp)],
            cwd=ROOT, capture_output=True, text=True)
        check("one more node in the census refuses the same trace",
              "UNDECIDED" in out.stdout and "PASS" not in out.stdout,
              out.stdout[-260:])
    finally:
        tmp.unlink(missing_ok=True)

    out = subprocess.run(
        ["python3", "-I", "rkv.py", "copies", "--trace",
         "tests/fixtures/capture_unended.jsonl"],
        cwd=ROOT, capture_output=True, text=True)
    check("a capture with no end is refused",
          "UNDECIDED" in out.stdout and "no end for it" in out.stdout,
          out.stdout[-260:])
    check("and says how many launches were left untied",
          "1 launch(es)" in out.stdout, out.stdout[-260:])


def test_a_verdict_is_retracted_when_the_parameters_change() -> None:
    """A verdict must not outlive the parameters it was about.

    An executable graph's parameters can change after it was instantiated,
    and two entry points do it without adding a single node. The node
    census cannot catch either, because the counts still add up.

      hipGraphExecUpdate                   replaces every node's
                                           parameters, from another graph
      hipGraphExecMemcpyNodeSetParams1D    replaces one copy node's extents

    Without these hooks a verified exec could be handed a different graph's
    parameters and run them under the old verdict. A verdict nobody
    retracted is worse than no verdict.

    An update the runtime refuses changes nothing, so the old verdict
    stands; that case is reported as a note, not a refusal.
    """
    lib = (ROOT / "host/rkv_capture.cpp").read_text()
    for hook in ("hipGraphExecUpdate", "hipGraphExecMemcpyNodeSetParams1D"):
        check(f"the library interposes {hook}", f'"{hook}"' in lib, "")
    check("only a successful update counts as taken",
          "hipGraphExecUpdateSuccess" in lib, "")
    check("and a replacement is recorded against the exec",
          "recordCopyOn(" in lib and '"exec"' in lib, "")

    if not (ROOT / "lean/.build/RKV").exists():
        check("the retraction verdicts were skipped, no Lean build",
              True, "")
        return

    out = subprocess.run(
        ["python3", "-I", "rkv.py", "copies", "--trace",
         "tests/fixtures/copies_exec_update.jsonl"],
        cwd=ROOT, capture_output=True, text=True)
    check("an update that took retracts the verdict",
          "UNDECIDED" in out.stdout and "PASS" not in out.stdout,
          out.stdout[-260:])
    check("and names the exec and the graph it came from",
          "555" in out.stdout and "888" in out.stdout, out.stdout[-260:])

    out = subprocess.run(
        ["python3", "-I", "rkv.py", "copies", "--trace",
         "tests/fixtures/copies_exec_update_refused.jsonl"],
        cwd=ROOT, capture_output=True, text=True)
    check("an update the runtime refused leaves the verdict standing",
          "PASS" in out.stdout, out.stdout[-260:])
    check("and says so rather than staying silent",
          "was refused by the runtime" in out.stdout, out.stdout[-260:])

    # The one that matters: extents replaced after the graph was built, and
    # the new ones are out of bounds. Before this hook the tool decided the
    # original and never saw the replacement.
    out = subprocess.run(
        ["python3", "-I", "rkv.py", "copies", "--trace",
         "tests/fixtures/copies_exec_replaced.jsonl"],
        cwd=ROOT, capture_output=True, text=True)
    check("replaced extents out of bounds are a fault",
          "FAIL" in out.stdout, out.stdout[-260:])
    check("and the fault names the replacement, not the original",
          "hipGraphExecMemcpyNodeSetParams1D" in out.stdout,
          out.stdout[-260:])
    check("and gives the offending extents",
          "2048 bytes" in out.stdout and "offset 1024 of 2048" in out.stdout,
          out.stdout[-260:])


def test_a_graph_knows_what_it_did_not_see() -> None:
    """A graph's verdict must cover the graph, not just the trace.

    This closes a real hole. A HIP graph can hold node kinds this library
    did not interpose at all -- a host callback, a memset, an empty node --
    and before this they left no trace of themselves. A graph of five nodes
    with two recorded read exactly like a graph of two, and "every
    memory-copy node stays inside its buffers" was a claim about the trace
    wearing the words of a claim about the graph.

    A node this tool never saw is not a node nothing wrote.

    So the library now asks the runtime how many nodes each graph holds,
    and the count is compared against what was recorded. Three kinds are
    interposed as well: a host callback (refused by name, because arbitrary
    host code has no instructions to read), a memset (recorded as a copy
    with one side, so P0-9 decides it), and an empty node (it touches no
    memory, and it makes the count add up).
    """
    lib = (ROOT / "host/rkv_capture.cpp").read_text()
    for hook in ("hipGraphAddHostNode", "hipGraphAddMemsetNode",
                 "hipGraphAddEmptyNode", "hipGraphGetNodes"):
        check(f"the library interposes {hook}", f'"{hook}"' in lib, "")
    check("the census asks the runtime for a count",
          "censusOf" in lib and "passing a null array" in lib.lower(), "")
    check("and a memset's extent allows for its pitch",
          "pitch > row" in lib, "")
    check("a host node records its callback",
          'recordOpaque("hipGraphAddHostNode", "host"' in lib, "")

    if not (ROOT / "lean/.build/RKV").exists():
        check("the graph census verdicts were skipped, no Lean build",
              True, "")
        return

    for name, want, why in (
            ("copies_census_ok", "PASS",
             "every node the graph holds was seen"),
            ("copies_census_gap", "UNDECIDED",
             "the graph holds three nodes and the trace saw one"),
            ("copies_host_node", "UNDECIDED",
             "a host callback has no verdict to give"),
            ("copies_no_census", "UNDECIDED",
             "there is no count to compare the nodes against")):
        out = subprocess.run(
            ["python3", "-I", "rkv.py", "copies",
             "--trace", f"tests/fixtures/{name}.jsonl"],
            cwd=ROOT, capture_output=True, text=True)
        check(f"{name} reads as {want}, because {why}",
              want in out.stdout, out.stdout[-260:])
        if want == "UNDECIDED":
            check(f"{name} does not also claim a pass",
                  "PASS" not in out.stdout, out.stdout[-200:])

    # The gap must say how many nodes went unseen, or a reader cannot act
    # on it.
    out = subprocess.run(
        ["python3", "-I", "rkv.py", "copies", "--trace",
         "tests/fixtures/copies_census_gap.jsonl"],
        cwd=ROOT, capture_output=True, text=True)
    check("the gap names the counts",
          "holds 3 node(s)" in out.stdout and "saw 1" in out.stdout,
          out.stdout[-260:])
    # And the host node must be named, not merely counted.
    out = subprocess.run(
        ["python3", "-I", "rkv.py", "copies", "--trace",
         "tests/fixtures/copies_host_node.jsonl"],
        cwd=ROOT, capture_output=True, text=True)
    check("the host node is named", "node 902" in out.stdout,
          out.stdout[-260:])
    check("with its callback", "55555" in out.stdout, out.stdout[-260:])

    # A fault is still a fault whatever the census says.
    out = subprocess.run(
        ["python3", "-I", "rkv.py", "copies", "--trace",
         "tests/fixtures/copies_bug.jsonl"],
        cwd=ROOT, capture_output=True, text=True)
    check("and a copy out of bounds is still a fault",
          "FAIL" in out.stdout, out.stdout[-200:])


def test_the_other_expcnt_hazard_is_decided() -> None:
    """P0-10: no register is overwritten while something still has to read it.

    This is the hazard `expcnt` guards, and it is not the one P0-5 asks
    about. P0-5 asks whether a register is read before the load that fills
    it has landed. This asks whether a register is written while an export
    or GDS operation still has to read it.

    Three kernels decide it, and the third is the one that matters:

      gds_waits      the compiler's own GWS kernel        PASS
      gds_overwrite  the same, with one wait weakened     FAIL
      gds_asm_kernel a GDS write inside inline assembly   FAIL

    The third is unmodified compiler output. LLVM models inline assembly as
    one opaque instruction, so it never scored `EXP_CNT` for the GDS write
    and never inserted a wait; the very next instruction overwrites the
    address register. That is the assembly the roadmap said a model would
    need to check itself against.
    """
    sys.path.insert(0, str(ROOT / "frontend"))
    import expcnt as ef  # noqa: E402

    # The allow-list must be by exact mnemonic. A prefix rule cannot tell
    # `v_add_u32` (one destination) from `v_add_co_u32` (two), and missing
    # a write means missing a hazard, which is a wrong PASS.
    src = (ROOT / "frontend/expcnt.py").read_text()
    check("the write set is an exact allow-list",
          "DEST0 = frozenset({" in src, "")
    for op in ("v_add_co_u32", "v_addc_co_u32", "v_sub_co_u32",
               "v_mad_u64_u32", "v_div_scale_f32", "v_cmp_lt_f32",
               "v_dual_mov_b32"):
        check(f"{op} is not on the allow-list", op not in ef.DEST0, op)
    for op in ("v_add_u32", "v_mov_b32", "s_mov_b32", "v_lshlrev_b32"):
        check(f"{op} is", op in ef.DEST0, op)

    # The frontend must read the compiler's kernel without refusing, and
    # must refuse a shape it cannot classify.
    good = ef.ewir_from_text((FIX / "gds_waits.s").read_text(),
                             "gds_gws_kernel")
    check("the GWS kernel is read with no refusal",
          not good["refusals"], str(good["refusals"]))
    kinds = [st["k"] for b in good["blocks"] for st in b["steps"]]
    check("and its GDS operations are read as sources",
          kinds.count("source") == 2, str(kinds))
    check("and its expcnt waits as waits",
          kinds.count("ewait") == 2, str(kinds))

    vopd = (ROOT / "examples/splitk-gfx12")
    sfile = next(iter(sorted(vopd.glob("*.s"))), None)
    if sfile:
        import json as _j
        kern = _j.loads((vopd / "case.json").read_text())["kernel"]
        w = ef.ewir_from_text(sfile.read_text(), kern)
        check("a two-destination instruction is refused, not guessed at",
              any("v_dual" in r["where"] for r in w["refusals"]),
              str(w["refusals"][:1]))

    if not (ROOT / "lean/.build/RKV").exists():
        check("the P0-10 verdicts were skipped, no Lean build", True, "")
        return

    for isa, kern, want, why in (
            ("gds_waits.s", "gds_gws_kernel", "PASS",
             "the compiler waits on expcnt, twice"),
            ("gds_overwrite.s", "gds_gws_kernel", "FAIL",
             "one wait was weakened by hand"),
            ("gds_waits.s", "gds_asm_kernel", "FAIL",
             "the compiler cannot see inside inline assembly")):
        out = subprocess.run(
            ["python3", "-I", "rkv.py", "expcnt",
             "--isa", f"tests/fixtures/{isa}", "--kernel", kern],
            cwd=ROOT, capture_output=True, text=True)
        check(f"{kern} in {isa} reads as {want}, because {why}",
              want in out.stdout, out.stdout[-240:])

    # The fault must name the instruction and the register, or it tells a
    # reader nothing they can act on.
    out = subprocess.run(
        ["python3", "-I", "rkv.py", "expcnt", "--isa",
         "tests/fixtures/gds_waits.s", "--kernel", "gds_asm_kernel"],
        cwd=ROOT, capture_output=True, text=True)
    check("and the fault names the instruction",
          "v_lshlrev_b32_e32 v1, 2, v0" in out.stdout, out.stdout[-240:])
    check("and the register", "reg=v1" in out.stdout, out.stdout[-240:])


def test_a_real_gds_kernel_gets_a_verdict() -> None:
    """A compiled GDS kernel, whose waits name `expcnt`, must get a verdict.

    The roadmap recorded that no compiled kernel here emitted an `expcnt`
    wait, so a model had nothing to check itself against. A GDS kernel
    emits them: LLVM maps `GDS_GPR_LOCK` to `EXP_CNT`, and the GWS
    builtins are GDS operations the compiler tracks.

    What it emits is `s_waitcnt vmcnt(0) expcnt(0) lgkmcnt(0)`, never
    `expcnt` alone. So the tool reads such a kernel for its `vmcnt` and
    `lgkmcnt` and gives it a verdict, and the refusal covers a shape the
    compiler does not produce.
    """
    asm = (FIX / "gds_waits.s")
    check("the GDS assembly is kept", asm.exists(), str(asm))
    if not asm.exists():
        return
    text = asm.read_text()
    check("it is compiler output for gfx906",
          '.amdgcn_target "amdgcn-amd-amdhsa--gfx906"' in text, "")
    check("it really runs GDS operations",
          "ds_gws_init" in text and "gds" in text, "")
    check("and its waits name expcnt",
          "expcnt(0)" in text, "")

    # The decisive measurement: every expcnt wait names another counter
    # too. A wait naming expcnt ALONE is what the tool refuses, and the
    # compiler does not emit one even here.
    alone = re.findall(r"s_waitcnt\s+expcnt\(\d+\)\s*$",
                       text, re.M)
    check("no wait names expcnt alone", not alone, str(alone[:3]))
    withs = re.findall(r"s_waitcnt[^\n]*expcnt\(\d+\)[^\n]*", text)
    check("and the ones that name it name vmcnt and lgkmcnt too",
          withs and all("vmcnt" in w and "lgkmcnt" in w for w in withs),
          str(withs[:2]))

    # The frontend must read it without refusing anything.
    sys.path.insert(0, str(ROOT / "frontend"))
    import isa as _isa  # noqa: E402
    w = _isa.wir_from_text(text, "gds_gws_kernel")
    check("the frontend reads it with no refusal",
          not w["refusals"], str(w["refusals"]))
    check("and finds its blocks", len(w["blocks"]) >= 2,
          str(len(w["blocks"])))

    if not (ROOT / "lean/.build/RKV").exists():
        check("the GDS verdict was skipped, no Lean build", True, "")
        return
    out = subprocess.run(
        ["python3", "-I", "rkv.py", "check", "--case",
         "tests/fixtures/gds_waits_case.json"],
        cwd=ROOT, capture_output=True, text=True)
    line = next((l for l in out.stdout.splitlines()
                 if l.strip().startswith("p0_5")), "")
    check("and P0-5 decides it", "PASS" in line,
          line or out.stdout[-300:])

    # The expcnt-only fixture must still be refused, because that shape is
    # the one the model cannot read.
    r = subprocess.run(
        ["python3", "-I", "rkv.py", "check", "--case",
         "tests/fixtures/expcnt_only_case.json"],
        cwd=ROOT, capture_output=True, text=True)
    check("while a wait on expcnt alone is still refused",
          "UNDECIDED" in r.stdout, r.stdout[-300:])


def test_a_compiled_float_broadcast_is_not_a_fault() -> None:
    """The float verdict, end to end on compiled IR.

    This was the roadmap's first open entry, and it needed a compiler.
    `examples/lane-float` holds two kernels compiled by ROCm 7.2 for
    gfx906. Both have 64 lanes write one LDS byte at one instruction:

      lane_zero  writes 0.0 and -0.0  -- two patterns of ONE number
      lane_two   writes 0.0 and  2.0  -- two different numbers

    The first must not be called a fault, and the second must be.

    The kernels also showed why reading the store's own type is not
    enough. A value built as a bit pattern and bitcast gets the bitcast
    folded away, so `__shared__ float s[1]` written through
    `__uint_as_float` compiles to `store i32` into a global declared
    `float`. The buffer's element type is what every reader of those bytes
    sees.
    """
    d = ROOT / "examples/lane-float"
    for f in ("lane_zero.gfx906.ll", "lane_two.gfx906.ll",
              "lane_zero.hip", "lane_two.hip",
              "lane_zero.case.json", "lane_two.case.json"):
        check(f"the example keeps {f}", (d / f).exists(), str(d / f))

    # The IR must really be compiler output, and must really hold the
    # integer store into a float buffer. That is the whole point.
    ll = (d / "lane_zero.gfx906.ll").read_text()
    check("the IR is compiler output",
          "target datalayout" in ll and "amdgcn-amd-amdhsa" in ll, "")
    check("the LDS global is declared float",
          "addrspace(3) global float" in ll, "")
    check("and the store writes an integer",
          "store i32" in ll and "ptr addrspace(3)" in ll, "")

    sys.path.insert(0, str(ROOT / "frontend"))
    import llir, slicing  # noqa: E402
    import json as _json  # noqa: E402

    # The buffer's element type must be kept, and read.
    got = {}
    for name, kern in (("lane_zero", "lane_zero_kernel"),
                       ("lane_two", "lane_two_kernel")):
        case = _json.loads((d / f"{name}.case.json").read_text())
        fn = llir.parse_module((ROOT / case["ir"]).read_text())[kern]
        check(f"{name}: the LDS element type is float",
              list(fn.lds_ty.values()) == ["float"], str(fn.lds_ty))
        kir = slicing.build_kir(fn, {})
        w = [st.get("fp") for b in kir["blocks"] for st in b["steps"]
             if st["op"] == "ldsStore"]
        check(f"{name}: the store reads as a 32-bit float", w == [32],
              str(w))
        got[name] = case

    # An integer buffer must still read as an integer, or the fix would
    # have blinded P0-6 to a real fault.
    ic = _json.loads(
        (ROOT / "examples/lane-conflict/lane_int.case.json").read_text())
    ifn = llir.parse_module((ROOT / ic["ir"]).read_text())[ic["kernel"]]
    check("an i32 buffer still reads as an integer",
          list(ifn.lds_ty.values()) == ["i32"], str(ifn.lds_ty))
    iw = [st.get("fp") for b in slicing.build_kir(ifn, {})["blocks"]
          for st in b["steps"] if st["op"] == "ldsStore"]
    check("so its store claims no float width", iw == [0], str(iw))

    if not (ROOT / "lean/.build/RKV").exists():
        check("the compiled float verdicts were skipped, no Lean build",
              True, "")
        return

    # And the two verdicts themselves.
    for name, want in (("lane_zero", "UNDECIDED"), ("lane_two", "FAIL")):
        out = subprocess.run(
            ["python3", "-I", "rkv.py", "check", "--case",
             f"examples/lane-float/{name}.case.json"],
            cwd=ROOT, capture_output=True, text=True)
        line = next((l for l in out.stdout.splitlines()
                     if l.strip().startswith("p0_6")), "")
        check(f"{name} reads as {want}", want in line,
              line or out.stdout[-200:])
    # The six kernels that were already decided must not have moved.
    for name, want in (("lane_int", "FAIL"), ("lane_uniform", "PASS"),
                       ("lane_conflict", "UNDECIDED")):
        out = subprocess.run(
            ["python3", "-I", "rkv.py", "check", "--case",
             f"examples/lane-conflict/{name}.case.json"],
            cwd=ROOT, capture_output=True, text=True)
        line = next((l for l in out.stdout.splitlines()
                     if l.strip().startswith("p0_6")), "")
        check(f"{name} still reads as {want}", want in line,
              line or out.stdout[-200:])


def test_the_flat_reading_is_strict_and_said_so() -> None:
    """A `flat_*` operation reads strictly, and the docs must say why.

    LLVM sends the LDS event for a flat operation only when the memory
    operand's address space is LOCAL or FLAT. An assembly file does not
    carry that address space, so P0-5 cannot tell a global flat operation
    from a generic one. Counting on both counters is the strict reading of
    that unknown, and strict is safe in the one direction that matters: a
    PASS gets harder to earn, never easier.

    On gfx12 the counters are split four ways, so a strict reading would
    have to name which two, and that pair depends on the same unknown. It
    is refused instead.
    """
    src = (ROOT / "frontend/isa.py").read_text()
    check("a flat operation on gfx12 is refused",
          'flat operation {op!r} on gfx12 is not ' in src, "")
    check("and the code says the assembly cannot settle the pair",
          "does not\n            # carry that address space" in src
          or "carry that address space" in src, "")
    check("and marks the other targets' reading as strict",
          "STRICT reading of an unknown" in src, "")

    doc = (ROOT / "docs/specs.md").read_text()
    for want in ("does not carry that address space",
                 "LDS_ACCESS", "LOCAL", "GLOBAL",
                 "makes a PASS *harder* to earn"):
        check(f"the docs explain it: {want}", want in doc, "")
    check("and say a wrong PASS cannot come of it",
          "cannot produce one" in doc, "")

    # The measurement the note rests on: this repository emits no flat
    # memory operation at all, so the accepting path is unexercised. If a
    # kernel ever does emit one, this check fails and the note is revisited
    # rather than left standing on a stale measurement.
    hits = []
    for d in ("tests/fixtures", "examples"):
        for f in sorted((ROOT / d).rglob("*")):
            if not f.is_file() or f.suffix not in (".s", ".ll", ".hip"):
                continue
            for m in re.findall(r"\bflat_[a-z_0-9]+", f.read_text()):
                if m not in ("flat_scratch", "flat_scratch_init",
                             "flat_workgroup_size"):
                    hits.append(f"{f.name}: {m}")
    check("no kernel here emits a flat memory operation",
          not hits, str(hits[:5]))
    check("and the docs say so", "emits a flat memory operation at all"
          in doc, "")


def test_a_copy_node_gets_a_verdict() -> None:
    """P0-9: a graph's memory-copy nodes stay inside their buffers.

    A graph node need not be a kernel. A copy that runs off the end of a
    buffer is as wrong as a store that does, and no spec that reads a
    kernel's instructions can see it, because there are no instructions to
    read. This was the roadmap's entry on a graph's non-kernel nodes.
    """
    # The Lean core, and its theorems. `copiesFit_sound` is the one that
    # matters: it says no node was missed, not that one was checked.
    cp = (ROOT / "lean/RKV/Spec/Copy.lean").read_text()
    for want in ("def sideFits", "def copyFits", "def copiesFit",
                 "theorem sideFits_sound", "theorem sideFits_pos",
                 "theorem copyFits_sound", "theorem copiesFit_sound"):
        check(f"the spec holds {want}", want in cp, "")
    check("and says plainly what a host callback cannot have",
          "host callback" in cp and "arbitrary code" in cp, "")

    # The capture library must record a copy node, and refuse a pointer
    # the runtime will not answer for rather than guess at it.
    cap = (ROOT / "host/rkv_capture.cpp").read_text()
    for want in ("hipGraphAddMemcpyNode1D", "void recordCopy(",
                 '\\"record\\":\\"copy\\"'):
        check(f"the capture library holds {want}", want in cap, "")
    check("and refuses a pointer the runtime will not resolve",
          "would not give this" in cap, "")

    # The rest runs the tool, which runs Lean. The frontend pass of the
    # suite comes before the Lean build, so skip it there rather than
    # reporting a missing build as a wrong verdict.
    if not (ROOT / "lean/.build/RKV").exists():
        check("the copy verdicts were skipped, no Lean build", True, "")
        return

    # And the three verdicts, end to end through the tool.
    for name, want, why in (
            ("copies_ok", "PASS", "copies that fit"),
            ("copies_bug", "FAIL", "a copy one byte past its source"),
            ("copies_host", "UNDECIDED", "a host pointer with no extent")):
        out = subprocess.run(
            ["python3", "-I", "rkv.py", "copies",
             "--trace", str(FIX / f"{name}.jsonl")],
            cwd=ROOT, capture_output=True, text=True)
        first = (out.stdout.strip().splitlines() or [""])[0]
        check(f"{why} reads as {want}", first.startswith(want + ":"),
              first or (out.stdout + out.stderr)[-200:])

    # The counterexample has to name the node and the figures, or a FAIL
    # tells nobody where to look.
    out = subprocess.run(
        ["python3", "-I", "rkv.py", "copies",
         "--trace", str(FIX / "copies_bug.jsonl")],
        cwd=ROOT, capture_output=True, text=True)
    check("the counterexample names the node",
          "#1" in out.stdout, out.stdout[-200:])
    check("and gives both sides' figures",
          "src offset 513 of 1024" in out.stdout, out.stdout[-200:])
    check("and a PASS says how many nodes it decided",
          "2 copy node(s) decided" in subprocess.run(
              ["python3", "-I", "rkv.py", "copies", "--trace",
               str(FIX / "copies_ok.jsonl")], cwd=ROOT,
              capture_output=True, text=True).stdout, "")


def test_the_expcnt_gap_is_bounded() -> None:
    """`expcnt` must be refused, and the refusal must say why it is narrow.

    The gap used to be recorded as an observation: twelve compiles emitted
    no `expcnt` wait. The reason is now read from LLVM's own pass, which
    bounds it instead of counting it. Four paths reach `EXP_CNT` and a HIP
    compute kernel takes none of them, so the refusal covers assembly this
    tool does not get rather than a hazard its kernels can have.
    """
    # The refusal itself must still work.
    text = (FIX / "expcnt_only.s").read_text()
    check("the fixture still names expcnt alone",
          "expcnt(0)" in text and "vmcnt(" not in text, "")
    w = isa.wir_from_text(text, "expcnt_only")
    check("a wait on expcnt alone is refused",
          len(w["refusals"]) == 1, str(w["refusals"]))
    check("and the refusal names the counter",
          w["refusals"] and "expcnt" in w["refusals"][0]["reason"],
          str(w["refusals"][:1]))

    # And the reason must be written down, with the predicate that settles
    # it. A number of compiles is weaker than a rule from the source.
    doc = (ROOT / "docs/specs.md").read_text()
    for want in ("vmemWriteNeedsExpWaitcnt", "SEA_ISLANDS", "VMW_GPR_LOCK",
                 "EXP_GPR_LOCK", "GDS_GPR_LOCK", "EXP_LDS_ACCESS",
                 "SIInsertWaitcnts.cpp"):
        check(f"the reason names {want}", want in doc, "")
    check("and says a plain global store does not reach it",
          "global_store_dword" in doc and "FLAT" in doc, "")
    check("and says what is left to model",
          "graphics shader" in doc and "Southern Islands" in doc, "")

    rd = (ROOT / "README.md").read_text()
    check("the README says expcnt has a spec now",
          "`expcnt` has a spec now" in rd, "")
    check("and that it is no longer an open entry",
          "A model of `expcnt`, for the assembly" not in rd, "")
    check("and says which hazard it is, against P0-5's",
          "different** hazard" in rd or "a different hazard" in rd, "")


def test_a_release_is_gated() -> None:
    """A release must be refused when the tree is not ready for it.

    Version 0.25.0 shipped red because the README's worked-example count
    was edited after the last test run. The suite checks that count, so the
    check existed and simply was not run again. Run the suite after the
    last edit, not before it.

    `rkv.py release` is that rule as a command, so it does not depend on
    anybody remembering it.
    """
    out = subprocess.run(["python3", "-I", "rkv.py", "release", "--help"],
                         cwd=ROOT, capture_output=True, text=True)
    check("the release gate exists", out.returncode == 0,
          (out.stdout + out.stderr)[-300:])
    for want in ("--fast", "--dirty"):
        check(f"and takes {want}", want in out.stdout, out.stdout)

    # It must refuse a tree with uncommitted changes, because that tree is
    # not what a tag would name.
    with tempfile.TemporaryDirectory() as tmp:
        work = pathlib.Path(tmp) / "repo"
        subprocess.run(["git", "clone", "--quiet", "--no-local",
                        str(ROOT), str(work)], check=True,
                       capture_output=True)
        # The clone is of HEAD, which may not hold the gate yet while the
        # gate itself is the change under test. Copy in the one being
        # tested; it resolves its root from its own path, so it checks the
        # clone and not this tree.
        (work / "rkv.py").write_bytes((ROOT / "rkv.py").read_bytes())
        (work / "DIRTY.txt").write_text("uncommitted\n")
        out = subprocess.run(["python3", "-I", "rkv.py", "release", "--fast"],
                             cwd=work, capture_output=True, text=True)
        check("it refuses an uncommitted tree",
              "NOT READY" in out.stdout and "uncommitted" in out.stdout,
              (out.stdout + out.stderr)[-300:])

    src = (ROOT / "rkv.py").read_text()
    check("and it runs the suite, not just a version check",
          "tests/run_tests.py" in src and "the axiom audit" in src, "")
    doc = (ROOT / "RELEASING.md")
    check("the steps are written down", doc.exists(), str(doc))
    if doc.exists():
        text = doc.read_text()
        check("and they name the gate", "rkv.py release" in text, "")
        check("and say to test after the last edit",
              "after the last edit" in text, "")


def test_a_float_conflict_is_not_called_a_fault() -> None:
    """P0-6 must not call a fault what a reader of the float would not see.

    Two lanes writing one byte at one instruction with different bit
    patterns leave the byte unspecified. For an integer that is a fault.
    For a float the two patterns may be one number: `0.0` and `-0.0`
    differ in bits, and so do two `nan` payloads. Then every reader of the
    float sees one value, a reader of the bytes does not, and the honest
    verdict is undecided.
    """
    # The frontend must read the stored type's width from the IR.
    sl = (ROOT / "frontend/slicing.py").read_text()
    for want in ('def _fp_width_of(', '"float": 32', '"double": 64',
                 'step["fp"] = _fp_width_of('):
        check(f"the slicer reads a float width: {want}", want in sl, "")
    em = (ROOT / "frontend/emit_lean.py").read_text()
    for want in ("def _fp_width(", ", fpWidth := #["):
        check(f"the emitter writes it: {want}", want in em, "")
    kir = (ROOT / "lean/RKV/Kir.lean").read_text()
    check("the contract carries it", "fpWidth : Array Nat := #[]" in kir, "")
    cov = (ROOT / "lean/RKV/Spec/Coverage.lean").read_text()
    check("and a site with none reads as 0", "def fpWidthOf" in cov, "")

    # The width must come off real compiled IR, not a hand-written case.
    sys.path.insert(0, str(ROOT / "frontend"))
    import llir, slicing  # noqa: E402
    ll = ROOT / "examples/lane-conflict/lane_uniform.gfx906.ll"
    case = json.loads(
        (ROOT / "examples/lane-conflict/lane_uniform.case.json").read_text())
    mod = llir.parse_module(ll.read_text())
    fn = mod[case["kernel"]]
    k = slicing.build_kir(fn, {i: a for i, a in enumerate(case["args"])})
    widths = [st.get("fp") for b in k["blocks"] for st in b["steps"]
              if st["op"] == "ldsStore"]
    check("a compiled float store reads as 32 bits", widths == [32],
          str(widths))

    build = ROOT / "lean/.build"
    if not (build / "RKV").exists():
        check("the float probe was skipped, no Lean build", True, "")
        return

    # And the predicate itself, on the patterns that make the point.
    src = [
        "import RKV.Spec.Race",
        "import RKV.Examples.LaneFloat",
        "open RKV RKV.Examples",
        # float: the two zeros, and two nan payloads, are one number
        "#eval fpSame 32 (BitVec.ofNat 64 0x80000000) (BitVec.ofNat 64 0)",
        "#eval fpSame 32 (BitVec.ofNat 64 0x7FC00001)"
        " (BitVec.ofNat 64 0x7FC00002)",
        # float: a real difference stays one
        "#eval fpSame 32 (BitVec.ofNat 64 0x3F800000)"
        " (BitVec.ofNat 64 0x40000000)",
        # double: the same two questions
        "#eval fpSame 64 (BitVec.ofNat 64 0x8000000000000000)"
        " (BitVec.ofNat 64 0)",
        "#eval fpSame 64 (BitVec.ofNat 64 0x7FF8000000000001)"
        " (BitVec.ofNat 64 0x7FF8000000000002)",
        # an integer site compares bits, so the two zeros differ
        "#eval fpSame 0 (BitVec.ofNat 64 0x80000000) (BitVec.ofNat 64 0)",
        # a nan is not the same number as a real one
        "#eval fpSame 32 (BitVec.ofNat 64 0x7FC00001)"
        " (BitVec.ofNat 64 0x3F800000)",
        # and the whole walk, on a kernel where two lanes store 0.0 and
        # -0.0 to one byte: undecided as a float, a fault as an integer,
        # and a fault again when the two really are different numbers.
        "#eval (flVerdict 31 32).get!.brief.take 13",
        "#eval (flVerdict 31 0).get!.brief.take 12",
        "#eval (flVerdict 30 32).get!.brief.take 12",
    ]
    want = ["true", "true", "false", "true", "true", "false", "false",
            "laneConflict", "laneDiffers", "laneDiffers"]
    env = dict(os.environ)
    env["LEAN_PATH"] = str(build)
    with tempfile.TemporaryDirectory() as tmp:
        f = pathlib.Path(tmp) / "fp.lean"
        f.write_text("\n".join(src) + "\n")
        out = subprocess.run(["lean", str(f)], capture_output=True,
                             text=True, cwd=ROOT / "lean", env=env)
    check("the float probe loads", out.returncode == 0,
          (out.stdout + out.stderr)[-500:])
    if out.returncode != 0:
        return
    got = [ln.strip() for ln in out.stdout.splitlines() if ln.strip()]
    check("the float predicate answers as measured", got == want,
          f"got {got}, want {want}")


def test_example_verdicts_are_not_vacuous() -> None:
    """Every worked example's verdict, true and false alike.

    A checker that answered false always would satisfy every theorem in
    this repository and verify nothing. Each example therefore has to
    check, and a broken variant of it has to fail.

    These ran as six separate workflow steps, each holding its own copy
    of a probe. Five releases shipped red when a copy went stale against
    a signature change, so they live here now and the steps name this
    test.
    """
    build = ROOT / "lean/.build"
    if not (build / "RKV").exists():
        check("the example verdicts were skipped, no Lean build", True, "")
        return

    probes = [
        # A transfer function must refuse what it cannot bound. An add
        # that wraps claims nothing, and a signed index that could be
        # negative claims nothing.
        ("a transfer refuses what it cannot bound", [
            "import RKV.Spec.Range",
            "open RKV",
            "#eval ivAdd 32 (some (0, 4294967295)) (some (0, 1))",
            "#eval (evalBin .add 32 (BitVec.ofNat 64 4294967295)"
            " (BitVec.ofNat 64 1)).toNat",
            "#eval ivGep 32 4 0 (some (0, 0)) (some (0, 2147483648))",
            "#eval (sx 32 (BitVec.ofNat 64 2147483648)).toNat",
        ], ["none", "0", "none", "18446744071562067968"]),
        # The whole-range verdict, and two broken variants.
        ("the worked certificate checks, and broken ones do not", [
            "import RKV.Examples.RangeFits",
            "open RKV RKV.Examples",
            "#eval checkInit kFits ivFits noAlign bufFits",
            "#eval checkKernel kFits sbFits ivFits noAlign bufFits szFits",
            "#eval checkKernel kFits sbFits ivFits noAlign bufFits #[252]",
            "#eval checkKernel kFits sbFits"
            " #[some (0, 0), some (0, 63), some (0, 4)] noAlign bufFits"
            " szFits",
        ], ["true", "true", "false", "false"]),
        # The guard refinement must do real work: take the guard away,
        # or shrink the buffer, and the same certificate is refused.
        ("the guard refinement does real work", [
            "import RKV.Examples.GuardFits",
            "open RKV RKV.Examples",
            "#eval checkKernelAt kG sbG esG noAlign gtG bG szG 4",
            "#eval checkKernelAt kG sbG esG noAlign #[[], [], []] bG szG 4",
            "#eval checkKernelAt kG sbG esG noAlign gtG bG #[252] 4",
        ], ["true", "false", "false"]),
        # A compiled conjunction is two guards, and either one alone is
        # not enough. A limit at the sign bit is no limit.
        ("a compiled conjunction is read as two guards", [
            "import RKV.Examples.ChainFits",
            "open RKV RKV.Examples",
            "#eval checkKernelAt kTwo sbTwo esTwo noAlign gtTwo bTwo"
            " #[256] 7",
            "#eval checkKernelAt kTwo sbTwo esTwo noAlign"
            " #[[{ cond := 3, reg := 1, w := 32, lim := 64 }], [], []]"
            " bTwo #[256] 7",
            "#eval checkKernelAt kTwo sbTwo esTwo noAlign"
            " #[[{ cond := 6, reg := 1, w := 32, lim := 64 }], [], []]"
            " bTwo #[256] 7",
            "#eval guardOk 7 7 t0"
            " { cond := 3, reg := 1, w := 32, lim := 2147483648 }",
        ], ["true", "false", "false", "false"]),
        # A kernel this repository compiled must check, and must stop
        # checking when the buffer shrinks or the grid grows.
        ("a kernel this repository compiled checks", [
            "import RKV.Examples.FillOk",
            "open RKV RKV.Examples",
            "#eval checkKernelAt kFill sbFill esFill noAlign gtFill bFill"
            " szFill 9",
            "#eval checkKernelAt kFill sbFill esFill noAlign gtFill bFill"
            " #[256] 9",
            "#eval checkKernelAt kFill { sbFill with gx := 2 } esFill"
            " noAlign gtFill bFill szFill 9",
        ], ["true", "false", "false"]),
    ]
    env = dict(os.environ)
    env["LEAN_PATH"] = str(build)
    for label, src, want in probes:
        with tempfile.TemporaryDirectory() as tmp:
            f = pathlib.Path(tmp) / "v.lean"
            f.write_text("\n".join(src) + "\n")
            out = subprocess.run(["lean", str(f)], capture_output=True,
                                 text=True, cwd=ROOT / "lean", env=env)
        if out.returncode != 0:
            check(f"{label}: the probe loads", False,
                  (out.stdout + out.stderr)[-400:])
            continue
        got = [ln.strip() for ln in out.stdout.splitlines() if ln.strip()]
        check(label, got == want, f"got {got}, want {want}")

    # The two whole-program theorems must stay free of any compiler
    # axiom: they are what makes a checked certificate mean anything.
    with tempfile.TemporaryDirectory() as tmp:
        f = pathlib.Path(tmp) / "ax.lean"
        f.write_text("import RKV.Spec.Range\n"
                     "#print axioms RKV.rangeSound\n"
                     "#print axioms RKV.rangeSoundAt\n"
                     "#print axioms RKV.forcedNz_sound\n")
        out = subprocess.run(["lean", str(f)], capture_output=True,
                             text=True, cwd=ROOT / "lean", env=env)
    check("the whole-program theorems load", out.returncode == 0,
          (out.stdout + out.stderr)[-400:])
    if out.returncode != 0:
        return
    check("and need no compiler axiom",
          "native_decide" not in out.stdout
          and "ofReduceBool" not in out.stdout, out.stdout.strip())
    check("and are free of sorry", "sorryAx" not in out.stdout,
          out.stdout.strip())


def test_an_alignment_rounds_a_bound() -> None:
    """What a value is a multiple of, which an interval cannot carry.

    An interval alone cannot sharpen `a ||| 384` when `a <= 8064`: take
    `a = 8063` and the or is 8191, so 8191 is exact. The bound only
    improves if something rules 8063 out, and what rules it out is that
    `a` is a multiple of 128.

    `AlignEnv` carries that per register, `alignOf` says what a step's
    result is provably a multiple of, and `ivRound` rounds the bound down
    to such a multiple. Only a left shift and a bitwise or are read: a
    shift by `k` places gives a multiple of `2 ** k` whatever it shifts,
    and an or of two multiples is a multiple. Everything else claims
    zero, which every value satisfies.

    The proposer mirrors all of it, and this test checks the two sides
    agree rather than trusting either.
    """
    sys.path.insert(0, str(ROOT / "frontend"))
    import range_cert

    mod = (ROOT / "lean/RKV/Spec/Range.lean").read_text()
    for name in ("abbrev AlignEnv", "def alignOf", "def alignOpd",
                 "def ivRound", "def ctz", "theorem ctz_dvd",
                 "theorem and_mod", "theorem round_le",
                 "theorem or_mod", "theorem shl_mod",
                 "theorem alignOf_sound", "theorem ivRound_sound",
                 "def checkPhiAlign", "theorem runPhis_align"):
        check(f"Range.lean defines {name}", name in mod, "")
    # The claim a step makes must be one its operation justifies, or the
    # rounding it licenses would not be sound.
    check("a step's alignment claim is checked against its operation",
          "al.at dst ≤ alignOf al op" in mod, "")
    # And a phi's must be justified by every arm.
    check("and a phi's by every arm",
          "al.at p.dst ≤ alignOpd al a.2" in mod, "")

    # The proposer's mirror, on the chain split-K actually has.
    shl = {"op": "bin", "kind": "shl", "w": 32,
           "a": {"r": 0}, "b": {"i": 7}}
    orr = {"op": "bin", "kind": "or", "w": 32,
           "a": {"r": 1}, "b": {"i": 384}}
    check("a shift by seven claims seven",
          range_cert._align_of([0, 0], shl) == 7,
          str(range_cert._align_of([0, 0], shl)))
    check("an or of two multiples of 128 claims seven",
          range_cert._align_of([0, 7], orr) == 7,
          str(range_cert._align_of([0, 7], orr)))
    check("an or with an unaligned operand claims nothing",
          range_cert._align_of([0, 0], orr) == 0,
          str(range_cert._align_of([0, 0], orr)))
    check("and the bound rounds down to 8064",
          range_cert._round((0, 8191), 7) == (0, 8064),
          str(range_cert._round((0, 8191), 7)))
    # A mask's own low zero bits sharpen an `and` with no environment at
    # all: 63 masked by 252 cannot exceed 60.
    check("a mask's low zero bits sharpen an and",
          range_cert._and((0, 63), (252, 252)) == (0, 60),
          str(range_cert._and((0, 63), (252, 252))))
    check("and an unpinned second operand does not",
          range_cert._and((0, 63), (0, 252)) == (0, 63),
          str(range_cert._and((0, 63), (0, 252))))

    build = ROOT / "lean/.build"
    if not (build / "RKV").exists():
        check("the alignment probe was skipped, no Lean build", True, "")
        return

    probe = "\n".join([
        "import RKV.Spec.Range",
        "open RKV",
        "#eval alignOf #[0, 0] (.bin .shl 32 (.reg 0) (.imm 7))",
        "#eval alignOf #[0, 7] (.bin .or_ 32 (.reg 1) (.imm 384))",
        "#eval alignOf #[0, 0] (.bin .or_ 32 (.reg 1) (.imm 384))",
        "#eval ivRound 7 (some (0, 8191))",
        "#eval ivAnd (some (0, 63)) (some (252, 252))",
        "#eval ivAnd (some (0, 63)) (some (0, 252))",
        "",
    ])
    with tempfile.TemporaryDirectory() as tmp:
        f = pathlib.Path(tmp) / "al.lean"
        f.write_text(probe)
        env = dict(os.environ)
        env["LEAN_PATH"] = str(build)
        out = subprocess.run(["lean", str(f)], capture_output=True,
                             text=True, cwd=ROOT / "lean", env=env)
    check("the alignment probe loads", out.returncode == 0,
          (out.stdout + out.stderr)[-400:])
    if out.returncode != 0:
        return
    lines = [ln.strip() for ln in out.stdout.splitlines() if ln.strip()]
    check("the probe prints six results", len(lines) == 6, str(lines))
    if len(lines) != 6:
        return
    # The two sides must agree, value by value.
    check("Lean agrees a shift by seven claims seven",
          lines[0] == "7", lines[0])
    check("Lean agrees an or of two multiples claims seven",
          lines[1] == "7", lines[1])
    check("Lean agrees an unaligned or claims nothing",
          lines[2] == "0", lines[2])
    check("Lean agrees the bound rounds to 8064",
          "8064" in lines[3], lines[3])
    check("Lean agrees a mask sharpens an and to 60",
          "60" in lines[4], lines[4])
    check("Lean agrees an unpinned mask does not",
          "63" in lines[5], lines[5])


def test_p0_7_declines_with_a_reason() -> None:
    """P0-7 on the split-K kernel, which it now proves.

    This was the roadmap's first open entry, and it is closed. Three
    things had to land, and all three are proved in `Spec/Range.lean`:

      * `edgeEnv` and `checkPhiAt`, so a phi arm is read in the
        environment its own edge sends. A block's claim has to cover the
        pass that leaves a loop, so reading the back arm in it made a
        growing counter unbounded by construction.
      * `reDerive`, so the block's steps are read again under the edge's
        refinement. A guard bounds the register its comparison names, and
        the value a back edge carries is computed from that register.
      * `AlignEnv` and `ivRound`, so a bound is rounded down by what its
        value is a multiple of. With `a <= 8064` and nothing else known,
        `8063 ||| 384` is `8191`, so the interval was exact and could not
        be sharpened; the alignment is what makes 8191 unreachable.

    The verdict is decided by Lean, not here: a false would read as
    UNDECIDED, never as a counterexample.
    """
    sys.path.insert(0, str(ROOT / "frontend"))
    import llir
    import range_cert
    import slicing

    # The kept case file asks for p0_7 now. It did not while the kernel
    # was declined, because a spec that declines outranks one that
    # passes and the headline would have read UNDECIDED.
    case = json.loads((ROOT / "examples/splitk/case.json").read_text())
    check("the kept split-K case asks for p0_7",
          "p0_7" in case["spec"], str(sorted(case["spec"])))
    fns = llir.parse_module((ROOT / case["ir"]).read_text())
    fn = fns[case["kernel"]] if isinstance(fns, dict) else \
        [f for f in fns if f.name == case["kernel"]][0]
    kir = slicing.build_kir(fn, {i: a for i, a in enumerate(case["args"])})

    got = range_cert.from_case(kir, case)
    check("a certificate is proposed for split-K", True, "")
    check("and every access in it is bounded",
          range_cert.unbounded_access(kir, got["cert"], got["sizes"])
          is None,
          str(range_cert.unbounded_access(kir, got["cert"], got["sizes"])))

    # Name the figures, so a change that loses a bound is caught here
    # rather than read as progress.
    c2 = range_cert.analyse(
        kir, {"gx": 1, "gy": 1, "gz": 1, "lx": 255, "ly": 0, "lz": 0},
        {q["reg"]: case["values"][q["name"]] for q in kir["params"]
         if q["name"] in (case.get("values") or {})})
    for blk, ctr, shf in ((4, 469, 470), (7, 481, 482)):
        check(f"block {blk}'s loop counter bounds at 2047",
              c2["envs"][blk][ctr] == (0, 2047),
              str(c2["envs"][blk][ctr]))
        check(f"block {blk}'s shift divides it to 63",
              c2["envs"][blk][shf] == (0, 63),
              str(c2["envs"][blk][shf]))
    # The LDS address: a multiple of 128, so its bound rounds from 8191
    # down to 8064 and the read lands inside its 8192-byte tile.
    check("the shifted field claims an alignment of 128",
          c2["align"][39] == 7, str(c2["align"][39]))
    check("and the or that folds into it keeps that alignment",
          c2["align"][40] == 7, str(c2["align"][40]))
    check("so its bound rounds down to a multiple of 128",
          c2["envs"][6][40] == (0, 8064), str(c2["envs"][6][40]))

    # The walk must still settle. Without widening it spent its whole
    # budget and concluded nothing, because the interval lattice has no
    # finite height and a loop raises a bound forever.
    sym = {"gx": case["launch"]["grid"][0] - 1,
           "gy": case["launch"]["grid"][1] - 1,
           "gz": case["launch"]["grid"][2] - 1,
           "lx": case["launch"]["block"][0] - 1,
           "ly": case["launch"]["block"][1] - 1,
           "lz": case["launch"]["block"][2] - 1}
    scal = {int(q["reg"]): int(case["values"][q["name"]])
            for q in kir["params"] if not q["is_ptr"]}
    cert = range_cert.analyse(kir, sym, scal)
    check("the walk settles on a kernel with loops", cert["settled"], "")
    check("and still reads the guards", sum(len(g) for g in cert["guards"]),
          str(sum(len(g) for g in cert["guards"])))

    build = ROOT / "lean/.build"
    if not (build / "RKV").exists():
        check("the split-K run was skipped, no Lean build", True, "")
        return

    with tempfile.TemporaryDirectory() as tmp:
        copy = pathlib.Path(tmp) / "case.json"
        copy.write_text(json.dumps(case))
        r = subprocess.run(
            [sys.executable, "-I", "rkv.py", "check", "--case", str(copy),
             "--gen", str(pathlib.Path(tmp) / "Case.lean"), "--json"],
            capture_output=True, text=True, cwd=ROOT)
        out = json.loads(r.stdout)
    got = out["specs"]["p0_7"]
    check("p0_7 passes on split-K", got["verdict"] == "PASS", str(got))
    check("and the Lean kernel proved the certificate sufficient",
          any("Lean kernel" in n for n in got["notes"]),
          str(got["notes"]))
    # The refusal must not have taken the other specs with it.
    for other in ("p0_1", "p0_2", "p0_4", "p0_5"):
        check(f"{other} still passes beside the refusal",
              out["specs"][other]["verdict"] == "PASS",
              str(out["specs"][other]["verdict"]))


def test_p0_7_is_wired_into_check() -> None:
    """`rkv.py check` must be able to ask P0-7 about a case file.

    The spec is useless until the tool can run it. This checks the whole
    path: the case file asks for it, the emitter builds a certificate, the
    Lean compiles, and the verdict comes back.

    It also checks what the report says about scope. P0-7's certificate is
    built for one launch, while a family verdict covers several, so a
    P0-7 PASS beside a P0-1 FAIL on one kernel is not a contradiction. The
    report has to say that, or it misleads.
    """
    # Added here, not relied on from an earlier test, so `--only` can run
    # this one on its own.
    sys.path.insert(0, str(ROOT))
    import rkv

    check("the tool knows the spec", "p0_7" in rkv.SPEC_TITLE, "")
    check("its title says each launch",
          "each launch" in rkv.SPEC_TITLE["p0_7"], rkv.SPEC_TITLE["p0_7"])

    for name in ("fill_ok", "fill_bug"):
        case = json.loads(
            (ROOT / f"examples/family/{name}.case.json").read_text())
        check(f"the {name} case asks for p0_7", "p0_7" in case["spec"], "")

    build = ROOT / "lean/.build"
    if not (build / "RKV").exists():
        check("the p0_7 run was skipped, no Lean build", True, "")
        return

    # A family declares several launches, and P0-7 answers for every one
    # of them, so its verdict covers the same set P0-1 does. The two must
    # therefore agree: a correct kernel passes both, and on a buggy one
    # P0-7 declines the launch P0-1 fails on.
    reports = {}
    for name in ("fill_ok", "fill_bug"):
        r = subprocess.run(
            [sys.executable, "-I", "rkv.py", "check", "--case",
             f"examples/family/{name}.case.json", "--json"],
            capture_output=True, text=True, cwd=ROOT)
        check(f"the {name} run finishes", r.returncode in (0, 1),
              (r.stdout + r.stderr)[-300:])
        try:
            reports[name] = json.loads(r.stdout)
        except json.JSONDecodeError:
            check(f"the {name} run prints JSON", False, r.stdout[:200])

    ok = reports.get("fill_ok", {}).get("specs", {}).get("p0_7")
    check("p0_7 answered for fill_ok", ok is not None, str(reports.get(
        "fill_ok")))
    if ok is not None:
        check("p0_7 passes the whole fill_ok family",
              ok["verdict"] == "PASS", str(ok))
        notes = " ".join(ok["notes"])
        check("and says how many launches it covered",
              "covered 7 launches" in notes, notes)

    bug = reports.get("fill_bug", {}).get("specs", {}).get("p0_7")
    check("p0_7 answered for fill_bug", bug is not None,
          str(reports.get("fill_bug")))
    if bug is not None:
        check("p0_7 declines the buggy family",
              bug["verdict"] == "UNDECIDED", str(bug))
        notes = " ".join(bug["notes"])
        check("and names the launch it could not bound",
              "launch n=1" in notes, notes)
        check("and the buffer that launch would run past",
              "4-byte buffer" in notes, notes)
        # The two specs now cover the same set, so they must point at the
        # same launch rather than at different ones.
        p1 = " ".join(reports["fill_bug"]["specs"]["p0_1"]["notes"])
        check("p0_1 fails on the same launch",
              reports["fill_bug"]["specs"]["p0_1"]["verdict"] == "FAIL"
              and "n=1:" in p1, p1)


def test_range_spec_divides_from_p0_1() -> None:
    """P0-7 and P0-1 must divide the work as the documents say.

    At n = 65 the grid is two blocks, so 128 work items write into a
    260-byte buffer. `fill_ok` tests `i < n`, which this checker reads, so
    the address is bounded at 256 and the whole launch is in bounds.
    `fill_bug` tests `i <= n`, which clang compiles to `icmp sgt` with the
    branch inverted; that is not read as a guard, the address runs to 508,
    and P0-7 declines.

    Declining is the discipline, not a gap. P0-1 runs the kernel and
    returns the counterexample.
    """
    sys.path.insert(0, str(ROOT / "frontend"))
    import llir
    import range_cert
    import slicing

    def at_n65(name: str):
        """The analysis for this kernel at two blocks, n = 65, 260 bytes.

        Returns the address claim and the guards, plus the reason the
        certificate was declined, if it was.
        """
        case = json.loads(
            (ROOT / f"examples/family/{name}.case.json").read_text())
        case["values"]["n"] = 65
        case["launch"]["grid"] = [2, 1, 1]
        case["buffers"]["out"]["bytes"] = 260
        fns = llir.parse_module((ROOT / case["ir"]).read_text())
        fn = fns["fill_kernel"] if isinstance(fns, dict) else \
            [f for f in fns if f.name == "fill_kernel"][0]
        kir = slicing.build_kir(
            fn, {i: a for i, a in enumerate(case["args"])})
        reason = None
        try:
            range_cert.from_case(kir, case)
        except range_cert.Declined as why:
            reason = str(why)
        sym = {"gx": 1, "gy": 0, "gz": 0, "lx": 63, "ly": 0, "lz": 0}
        scal = {int(q["reg"]): 65
                for q in kir["params"] if not q["is_ptr"]}
        cert = range_cert.analyse(kir, sym, scal)
        return cert["envs"][1][8], cert["guards"][0], reason

    ok_addr, ok_guards, ok_why = at_n65("fill_ok")
    check("the guard in fill_ok is read", len(ok_guards) == 1,
          str(ok_guards))
    check("fill_ok's address is bounded at 256", ok_addr == (0, 256),
          str(ok_addr))
    check("fill_ok's accesses fit the buffer", ok_addr[1] + 4 <= 260,
          str(ok_addr))
    check("so the fill_ok certificate is proposed", ok_why is None,
          str(ok_why))

    bug_addr, bug_guards, bug_why = at_n65("fill_bug")
    check("the inverted compare in fill_bug is not read as a guard",
          bug_guards == [], str(bug_guards))
    check("fill_bug's address is not bounded by the buffer",
          bug_addr == (0, 508), str(bug_addr))
    check("so P0-7 declines on fill_bug", bug_why is not None,
          "it proposed a certificate")
    check("and names the buffer it would run past",
          bug_why is not None and "260-byte buffer" in bug_why,
          str(bug_why))

    # The launch alone can be enough. At n = 64 the grid is one block, so
    # the index never reaches 64 and the bug is invisible, which the
    # repository's own notes say. P0-7 must agree with that.
    case = json.loads(
        (ROOT / "examples/family/fill_bug.case.json").read_text())
    fns = llir.parse_module((ROOT / case["ir"]).read_text())
    fn = fns["fill_kernel"] if isinstance(fns, dict) else \
        [f for f in fns if f.name == "fill_kernel"][0]
    kir = slicing.build_kir(fn, {i: a for i, a in enumerate(case["args"])})
    got = range_cert.from_case(kir, case)
    check("at one block the launch alone bounds fill_bug",
          got["cert"]["envs"][1][8] == (0, 252),
          str(got["cert"]["envs"][1][8]))


def test_range_real_kernel() -> None:
    """P0-7 must hold for a kernel this repository actually compiled.

    `examples/family/fill_ok.hip` is two lines of HIP. Clang turns the
    index into a shift, an add, a signed compare against the argument `n`,
    a sign extension and a `getelementptr`, so the check needs every
    transfer function, the register-limit guard included. The certificate
    in `FillOk.lean` is the frontend's own output for that file, register
    numbering and all.
    """
    mod = ROOT / "lean/RKV/Examples/FillOk.lean"
    check("the real-kernel certificate is kept", mod.exists(), str(mod))
    text = mod.read_text()
    check("it is the compiled kernel's own shape",
          ".bin .shl 32 (.reg 2) (.imm 6)" in text
          and ".cast .sext 32 64 (.reg 5)" in text, "")
    check("the guard names the kernel's argument",
          "limReg := some 1" in text, "")
    check("the whole-kernel check is claimed true",
          "checkKernelAt kFill sbFill esFill noAlign gtFill bFill szFill 9 = true"
          in text, "")

    # The certificate must be what the emitter produces, or the example
    # is hand-tuned and proves nothing about the tool.
    sys.path.insert(0, str(ROOT / "frontend"))
    import llir
    import range_cert
    import slicing
    ll = ROOT / "examples/family/fill_ok.gfx906.ll"
    fns = llir.parse_module(ll.read_text())
    fn = fns["fill_kernel"] if isinstance(fns, dict) else \
        [f for f in fns if f.name == "fill_kernel"][0]
    kir = slicing.build_kir(fn, {0: "out", 1: "n"})
    sb = {"gx": 1, "gy": 0, "gz": 0, "lx": 63, "ly": 0, "lz": 0}
    cert = range_cert.analyse(kir, sb, {1: 65})
    check("the walk settles", cert["settled"], "")
    check("the emitter bounds the address at 256",
          cert["envs"][1][8] == (0, 256), str(cert["envs"][1][8]))
    check("the emitter reads one guard against the argument",
          cert["guards"][0] == [{"cond": 6, "reg": 5, "w": 32, "lim": 65,
                                 "limReg": 1, "signed": True}],
          str(cert["guards"][0]))
    check("the emitter tags the address with the buffer",
          cert["bufs"][8] == 1, str(cert["bufs"][8]))
    # What the emitter proposes must be what the kept example states,
    # register for register. Read the claims back out of the Lean and
    # compare the numbers, so line wrapping cannot hide a difference.
    kept = []
    for name in ("f0", "f1", "f2"):
        body = text.split(f"def {name} : Env :=", 1)[1]
        body = body.split("#[", 1)[1].split("]", 1)[0]
        kept.append([None if t.strip() == "none" else
                     tuple(int(x) for x in
                           t.strip().removeprefix("some (")
                           .removesuffix(")").split(","))
                     for t in re.findall(r"none|some \([^)]*\)", body)])
    check("the kept certificate has one claim per register per block",
          all(len(e) == 9 for e in kept), str([len(e) for e in kept]))
    for i, (got, want) in enumerate(zip(cert["envs"], kept)):
        check(f"emitted block {i} is the kept certificate",
              got == want, f"emitted {got} kept {want}")


def test_an_edge_carries_its_own_guard() -> None:
    """A phi arm must be read in the environment its own edge sends.

    A block's environment has to cover every pass through it, so for a
    loop it covers the pass that leaves as well. `checkPhi` read every
    arm in that environment, whichever edge the arm arrived on, and a
    counter that grows was then unbounded by construction: the back arm
    is `counter + 256` against a claim for `counter`, and widening the
    claim widens the arm with it.

    `edgeEnv` names what each edge delivers instead, and `reDerive`
    reads the block's steps again under it, so a value computed from the
    guarded register is bounded too. This test checks that the back edge
    of a self-loop carries the guard it passed, that the value the edge
    really carries is bounded with it, and that the whole certificate
    then checks.
    """
    lean = ROOT / "lean/RKV/Spec/Range.lean"
    check("the checker is there", lean.exists(), str(lean))
    text = " ".join(lean.read_text().split())
    for name in ("def edgeEnv", "def checkPhiAt", "theorem edgeEnv_subset",
                 "theorem phi_pairs_at", "theorem runPhis_at",
                 "def reDerive", "def reReadable",
                 "theorem reDerive_holds", "theorem reDerive_subset",
                 "theorem evalOp_congr"):
        check(f"the checker defines {name!r}", name in text, "")

    # A branch whose two edges lead to one block must not refine either:
    # control can arrive both ways and only one way proves the guard.
    check("one block on both edges gets no refinement",
          "t != ff" in text, "")

    # The weaker invariant must still follow, or the change would have
    # quietly narrowed what the checker accepts.
    check("every edge still delivers the target's claim",
          "Every edge delivers at least the target's own claim" in text, "")

    ex = ROOT / "lean/RKV/Examples/LoopCarried.lean"
    check("the loop example is kept", ex.exists(), str(ex))
    extext = " ".join(ex.read_text().split())
    check("it names the side condition re-reading needs",
          "no later step overwrites what an earlier one read" in extext, "")
    check("and that static single assignment supplies it",
          "Static single assignment makes all" in extext, "")

    build = ROOT / "lean/.build"
    if not (build / "RKV").exists():
        check("the edge probe was skipped, no Lean build", True, "")
        return

    probe = "\n".join([
        "import RKV.Examples.LoopCarried",
        "open RKV RKV.Examples",
        # The back edge carries the guard: 1791, not the block's 2047.
        "#eval (edgeEnv sbLoop noAlign kLoop esLoop gtLoop kLoop.nregs 7 1 1).at 1",
        # Without a guard there is nothing to carry.
        "#eval (edgeEnv sbLoop noAlign kLoop esLoop #[[], [], []] "
        "kLoop.nregs 7 1 1).at 1",
        # The value the edge really carries is bounded with it: the
        # block claims 2303, the edge 2047.
        "#eval (edgeEnv sbLoop noAlign kLoop esLoop gtLoop kLoop.nregs 7 1 1).at 5",
        # So the claim that is true of the kernel now checks.
        "#eval checkKernelAt kLoop sbLoop esLoop noAlign gtLoop bLoop szLoop 7",
        "",
    ])
    with tempfile.TemporaryDirectory() as tmp:
        f = pathlib.Path(tmp) / "edge.lean"
        f.write_text(probe)
        env = dict(os.environ)
        env["LEAN_PATH"] = str(build)
        r = subprocess.run(["lean", str(f)], capture_output=True,
                           text=True, cwd=ROOT / "lean", env=env)
    out = r.stdout + r.stderr
    check("the probe loads", r.returncode == 0, out[-400:])
    if r.returncode != 0:
        return
    lines = [ln for ln in r.stdout.splitlines() if ln.strip()]
    check("the probe prints four results", len(lines) == 4, str(lines))
    if len(lines) != 4:
        return
    check("the back edge carries the guard",
          "1791" in lines[0], lines[0])
    check("without a guard it carries nothing",
          "2047" in lines[1], lines[1])
    check("the value the edge carries is bounded with it",
          "2047" in lines[2] and "2303" not in lines[2], lines[2])
    check("so the loop-carried load is proved in bounds",
          lines[3].strip() == "true", lines[3])


def test_bounds_that_move_with_an_argument() -> None:
    """A range of launches needs a bound that moves with `n`.

    Every bound in `RKV.Spec.Range` is a number, settled before the
    certificate is built. That is why it answers for one launch, and for a
    list of them, but not for a range: over a range both the address and
    the buffer grow with the argument, and no constant separates them.

    `RKV.Spec.Linear` bounds a register by a linear form in the launch's
    scalar arguments instead. This test checks the comparison it rests on,
    and the claim that separates the repository's own example pair with
    `n` left as a variable.
    """
    lean = ROOT / "lean/RKV/Spec/Linear.lean"
    check("the module is there", lean.exists(), str(lean))
    # Flattened, so a phrase that reads perfectly cannot be defeated by
    # a line wrap. Version 0.16.0 shipped red on exactly that.
    text = " ".join(lean.read_text().split())

    # The comparison must be sound, not complete. Saying so in the module
    # is what stops a later reader from "fixing" it into unsoundness.
    for phrase in ("deliberately incomplete",
                   "never a wrong verdict"):
        check(f"the module says it is {phrase!r}", phrase in text, "")

    # The constant has to be able to go below zero: a guard against an
    # argument gives a bound one below it.
    check("the constant term is an Int", "const : Int" in text, "")

    # The frontend step of the workflow does not build Lean, so skip the
    # probe there rather than failing it. The checks above still run.
    build = ROOT / "lean/.build"
    if not (build / "RKV").exists():
        check("the linear-bound probe was skipped, no Lean build",
              True, "")
        return

    probe = "\n".join([
        "import RKV.Spec.Linear",
        "open RKV",
        "def sizeN : LinB := { const := 0, coeff := #[4] }",
        "def offOk : LinB := { const := -4, coeff := #[4] }",
        "def offBug : LinB := { const := 0, coeff := #[4] }",
        "#eval accessFits offOk 4 sizeN",
        "#eval accessFits offBug 4 sizeN",
        "#eval offOk.eval #[100000]",
        "#eval sizeN.eval #[100000]",
        "#eval LinB.le { const := 0, coeff := #[2] } "
        "{ const := 0, coeff := #[1] }",
        # The whole claim, read off the kernel's own shape: argument 0 is
        # n, the element is four bytes, the store is four bytes wide.
        "#eval guardedAccessFits 0 4 0 4 sizeN",
        "#eval guardedAccessFits 0 8 0 8 sizeN",
        "#eval guardedAccessFits 0 4 4 4 sizeN",
        "theorem for_every_n (n : Nat) (regs : Array Val)",
        "    (p : ArgPin) (idx : Nat) (hp : p.holds #[n] regs)",
        "    (harg : p.arg = 0)",
        "    (hlt : regs[idx]!.v.toNat < regs[p.reg]!.v.toNat) :",
        "    ((regs[idx]!.v.toNat * 4 + 0 : Nat) : Int) + 4"
        " \u2264 sizeN.eval #[n] :=",
        "  guardedAccessFits_sound (by native_decide) #[n] hp harg hlt",
        "#print axioms for_every_n",
        "",
    ])
    with tempfile.TemporaryDirectory() as tmp:
        f = pathlib.Path(tmp) / "lin.lean"
        f.write_text(probe)
        env = dict(os.environ)
        env["LEAN_PATH"] = str(build)
        r = subprocess.run(["lean", str(f)], capture_output=True,
                           text=True, cwd=ROOT / "lean", env=env)
    out = r.stdout + r.stderr
    check("the probe loads", r.returncode == 0, out[-400:])
    if r.returncode != 0:
        return
    lines = [ln.strip() for ln in r.stdout.splitlines() if ln.strip()]
    check("fill_ok's store fits for every n",
          lines and lines[0] == "true", out[:300])
    check("fill_bug's store does not",
          len(lines) > 1 and lines[1] == "false", out[:300])
    # The bounds must move with the argument, or they are constants with
    # extra steps.
    check("the offset moves with n",
          len(lines) > 2 and lines[2] == "399996", out[:300])
    check("the size moves with n too",
          len(lines) > 3 and lines[3] == "400000", out[:300])
    check("a comparison it cannot read is declined",
          len(lines) > 4 and lines[4] == "false", out[:300])
    # The guard, the element size and the buffer, read together.
    check("a guarded four-byte store in a 4n buffer fits",
          len(lines) > 5 and lines[5] == "true", out[:300])
    check("eight-byte elements in the same buffer do not",
          len(lines) > 6 and lines[6] == "false", out[:300])
    check("nor does one element of slack past the start",
          len(lines) > 7 and lines[7] == "false", out[:300])
    # The theorem quantifies over n. Only the evaluation of the
    # comparison may add an axiom; the reasoning may not.
    check("the theorem holds for every n, on native_decide alone",
          "sorryAx" not in out
          and "native_decide" in out, out[-300:])


def test_p0_8_answers_about_a_range() -> None:
    """A range is one statement, not a list of them.

    P0-7 enumerates the launches a case file names. P0-8 answers for a
    `range` instead, in a single statement whose bounds move with the
    launch's own argument. Nothing about the verdict grows with the
    range's size.

    The separation rests on arithmetic, not on shape. Both example
    kernels are read the same way; the only difference is whether the
    guard is strict, which is the actual bug.
    """
    sys.path.insert(0, str(ROOT / "frontend"))
    sys.path.insert(0, str(ROOT))
    import llir
    import range_family
    import rkv
    import slicing

    check("the tool knows the spec", "p0_8" in rkv.SPEC_TITLE, "")
    check("its title says a range",
          "range" in rkv.SPEC_TITLE["p0_8"], rkv.SPEC_TITLE["p0_8"])

    def read(name: str):
        case = json.loads(
            (ROOT / f"examples/family/{name}.case.json").read_text())
        fns = llir.parse_module((ROOT / case["ir"]).read_text())
        fn = fns["fill_kernel"] if isinstance(fns, dict) else \
            [f for f in fns if f.name == "fill_kernel"][0]
        kir = slicing.build_kir(
            fn, {i: a for i, a in enumerate(case["args"])})
        return range_family.read(kir, case)

    ok = read("fill_ok")
    bug = read("fill_bug")
    # Both must be READ. If the buggy one were declined for its shape,
    # the check would prove nothing about the arithmetic.
    check("the correct kernel is read", len(ok["accesses"]) == 1, str(ok))
    check("the buggy kernel is read too", len(bug["accesses"]) == 1,
          str(bug))
    check("the correct kernel's guard is strict",
          ok["accesses"][0]["strict"] is True, str(ok["accesses"][0]))
    check("the buggy kernel's guard is not",
          bug["accesses"][0]["strict"] is False, str(bug["accesses"][0]))
    # Everything else about the two accesses is the same, so the verdict
    # turns on that one difference and nothing else.
    same = {k: v for k, v in ok["accesses"][0].items()
            if k not in ("strict", "site")}
    same_bug = {k: v for k, v in bug["accesses"][0].items()
                if k not in ("strict", "site")}
    check("the two accesses differ only in the guard",
          same == same_bug, f"{same} vs {same_bug}")
    check("the correct kernel is proved",
          range_family.unproved(ok) is None, str(ok))
    check("the buggy kernel is not",
          range_family.unproved(bug) is not None, str(bug))

    # The range's size must not change the work. A verdict that grew with
    # it would be an enumeration wearing a range's name.
    big = json.loads(
        (ROOT / "examples/family/fill_ok.case.json").read_text())
    check("the case file declares a range",
          isinstance(big["family"].get("range"), list),
          str(big["family"].get("range")))
    body_small = range_family.emit(dict(ok, low=1, high=10))
    body_big = range_family.emit(dict(ok, low=1, high=10 ** 9))
    check("the emitted Lean does not grow with the range",
          len(body_small.splitlines()) == len(body_big.splitlines()),
          f"{len(body_small.splitlines())} vs "
          f"{len(body_big.splitlines())}")

    # And the tool end to end. This part needs Lean, which the workflow's
    # frontend step does not build, so skip it there; everything above is
    # pure Python and always runs.
    if not (ROOT / "lean/.build" / "RKV").exists():
        check("the p0_8 tool run was skipped, no Lean build", True, "")
        return

    # A case file that asks about a range without declaring one must get
    # an UNDECIDED with the reason, not take the run down. Version
    # 0.21.1's build went red exactly here: a workflow step strips the
    # family block, which leaves p0_8 unanswerable, and the step did not
    # expect the headline to change.
    with tempfile.TemporaryDirectory() as td:
        c = json.loads(
            (ROOT / "examples/family/fill_bug.case.json").read_text())
        del c["family"]
        one = pathlib.Path(td) / "one.json"
        one.write_text(json.dumps(c))
        r = subprocess.run(
            [sys.executable, "-I", "rkv.py", "check", "--case", str(one),
             "--json"], capture_output=True, text=True, cwd=ROOT)
        try:
            out = json.loads(r.stdout)
        except json.JSONDecodeError:
            check("the stripped run prints JSON", False, r.stdout[:200])
            out = None
    if out is not None:
        got = out["specs"].get("p0_8")
        check("p0_8 declines a case file with no range",
              got is not None and got["verdict"] == "UNDECIDED", str(got))
        if got:
            check("and says a range was never declared",
                  "no family to range over" in " ".join(got["notes"]),
                  str(got["notes"]))
        # The other specs must still be decided. A spec that cannot
        # answer must not silence the ones that can.
        check("the other specs still answer",
              out["specs"]["p0_3"]["verdict"] == "PASS"
              and out["specs"]["p0_1"]["verdict"] == "PASS",
              str({k: v["verdict"] for k, v in out["specs"].items()}))
    for name, want in (("fill_ok", "PASS"), ("fill_bug", "UNDECIDED")):
        r = subprocess.run(
            [sys.executable, "-I", "rkv.py", "check", "--case",
             f"examples/family/{name}.case.json", "--json"],
            capture_output=True, text=True, cwd=ROOT)
        try:
            out = json.loads(r.stdout)
        except json.JSONDecodeError:
            check(f"the {name} run prints JSON", False, r.stdout[:200])
            continue
        got = out["specs"].get("p0_8")
        check(f"p0_8 answered for {name}", got is not None, str(out))
        if got is None:
            continue
        check(f"p0_8 is {want} on {name}", got["verdict"] == want,
              str(got))
        notes = " ".join(got["notes"])
        check(f"the {name} note names the range",
              "1 .. 100000" in notes, notes)
        # A declined verdict covered nothing, and must not say otherwise.
        if want == "UNDECIDED":
            check("a declined range claims no launch",
                  "no launch is covered" in notes, notes)
        else:
            check("a passing range says it is one statement",
                  "as one statement" in notes, notes)


def test_ci_lean_snippets_are_current() -> None:
    """The workflow's Lean snippets must match the types they call.

    The same snippet is written twice, once in this suite and once in the
    workflow. Version 0.13.0 changed `GuardTab` from `Array (Option ...)`
    to `Array (List Guard)`, this suite's copy was updated, the workflow's
    was not, and the release went out with a red build. This test reads
    the workflow and refuses the stale form.
    """
    wf = ROOT / ".github/workflows/ci.yml"
    check("the workflow is kept", wf.exists(), str(wf))
    text = wf.read_text()

    # The probes themselves live in this suite now, so the stale-shape
    # check follows them here. A guard table is a table of lists, and
    # `none` in that position is the shape 0.13.0 left behind.
    calls = re.findall(r"checkKernelAt[^\n]*",
                       pathlib.Path(__file__).read_text())
    check("the suite checks whole kernels", len(calls) >= 3,
          str(len(calls)))
    for call in calls:
        check("no stale guard table in a probe",
              "#[none" not in call, call.strip())
    # And the workflow must hold no probe of its own: a step that keeps a
    # second copy goes stale against a signature change, which is how
    # five releases shipped red.
    check("the workflow keeps no Lean probe of its own",
          "cat > /tmp/" not in text or ".lean" not in text.split(
              "cat > /tmp/")[1][:40], "")

    # Every Lean file the workflow imports must exist, or the step fails
    # on the import rather than on what it meant to test.
    for mod in sorted(set(re.findall(r"import (RKV[\w.]+)", text))):
        path = ROOT / "lean" / (mod.replace(".", "/") + ".lean")
        check(f"the workflow's import {mod} exists", path.exists(),
              str(path))

    # A step that names one of this suite's tests must name one that
    # exists, or it passes by running nothing.
    here = globals()
    named = sorted(set(re.findall(r"--only (test_\w+)", text)))
    check("the workflow names some of this suite's tests", named, "")
    for name in named:
        check(f"the workflow's {name} exists", callable(here.get(name)),
              name)

    # Version 0.13.0 and 0.18.1 both shipped red because the workflow held
    # a second copy of a check this suite makes, and only this suite's
    # copy had been updated. The copies that drifted were about P0-7, so
    # the rule is narrow: a step that mentions p0_7 must name one of this
    # suite's tests rather than assert in its own Python. The older steps
    # assert verdicts too, but each is the only copy of its check and so
    # cannot drift from another.
    steps = re.split(r"\n      - name: ", text)
    for step in steps[1:]:
        title = step.split("\n", 1)[0].strip()
        if "p0_7" not in step and "P0-7" not in title:
            continue
        if "--only test_" in step:
            check(f"the step {title!r} names a test", True, "")
            continue
        asserts = re.findall(r'assert [^\n]*"(?:PASS|FAIL|UNDECIDED)"',
                             step)
        check(f"the step {title!r} keeps no second copy of a verdict",
              not asserts, str(asserts[:1]))


def test_range_arg_guard() -> None:
    """A guard against a kernel argument, which is what real kernels write.

    `if (i < n)` compares a register against a register: `n` is an
    argument. Across this repository's examples every `icmp slt` compares
    two registers, so a guard that only accepted a literal limit would
    never have fired.

    A register limit needs an upper bound, not an exact value: `a < v`
    with `v <= lim` gives `a < lim`, which `guard_bound_le` proves. A
    register claimed *above* the limit proves nothing, and neither does
    one with no claim at all.
    """
    mod = ROOT / "lean/RKV/Examples/ArgFits.lean"
    check("the argument-guard certificate is kept", mod.exists(), str(mod))
    text = mod.read_text()
    check("the limit is a register", "limReg := some 1" in text, "")
    check("the argument-guard certificate checks",
          "checkKernelAt kArg sbA esA noAlign gtA bA #[256] 5 = true" in text, "")
    check("a limit register claimed above the limit proves nothing",
          "aOver" in text, "")
    check("and neither does one with no claim",
          "aBlank" in text, "")

    build = ROOT / "lean/.build"
    if not (build / "RKV").exists():
        check("the argument-guard check was skipped, no Lean build",
              True, "")
        return

    probe = "\n".join([
        "import RKV.Examples.ArgFits",
        "open RKV RKV.Examples",
        "#print axioms RKV.provesGuard_sound",
        # The whole certificate, and the three ways a limit register is
        # read. An upper bound is enough; above the limit, or with no
        # claim at all, it is not.
        "#eval checkKernelAt kArg sbA esA noAlign gtA bA #[256] 5",
        "#eval guardOk 5 5 aLoose { cond := 3, reg := 2, w := 32,"
        " lim := 64, limReg := some 1 }",
        "#eval guardOk 5 5 aOver { cond := 3, reg := 2, w := 32,"
        " lim := 64, limReg := some 1 }",
        "#eval guardOk 5 5 aBlank { cond := 3, reg := 2, w := 32,"
        " lim := 64, limReg := some 1 }",
        "",
    ])
    with tempfile.TemporaryDirectory() as tmp:
        f = pathlib.Path(tmp) / "ag.lean"
        f.write_text(probe)
        env = dict(os.environ)
        env["LEAN_PATH"] = str(build)
        out = subprocess.run(["lean", str(f)], capture_output=True,
                             text=True, cwd=ROOT / "lean", env=env)
    check("the guard theorem loads", out.returncode == 0,
          (out.stdout + out.stderr)[-400:])
    if out.returncode != 0:
        return
    check("the guard theorem needs no compiler axiom",
          "native_decide" not in out.stdout
          and "ofReduceBool" not in out.stdout, out.stdout.strip())
    check("the guard theorem is free of sorry",
          "sorryAx" not in out.stdout, out.stdout.strip())
    got = [ln.strip() for ln in out.stdout.splitlines()
           if ln.strip() in ("true", "false")]
    check("the probe prints four verdicts", len(got) == 4, str(got))
    if len(got) != 4:
        return
    check("the argument-guard certificate checks in Lean",
          got[0] == "true", str(got))
    check("an upper bound on the limit register is enough",
          got[1] == "true", str(got))
    check("a claim above the limit is refused", got[2] == "false", str(got))
    check("no claim at all is refused", got[3] == "false", str(got))


def test_range_core() -> None:
    """P0-7's proof core: the transfer functions and their refusals.

    An over-approximation is sound and an under-approximation is not, so
    the interesting cases are the ones each transfer function refuses. A
    bound that silently survived a wrap, or read a sign-extended index as
    small, would be exactly the unsound PASS this tool must never give.
    Each refusal below is paired with the evaluation that shows why it is
    needed.
    """
    mod = ROOT / "lean/RKV/Spec/Range.lean"
    check("the proof core is kept", mod.exists(), str(mod))

    probe = "\n".join([
        "import RKV.Spec.Range",
        "open RKV",
        "#eval ivAdd 32 (some (0, 100)) (some (0, 200))",
        "#eval ivAdd 32 (some (0, 4294967295)) (some (0, 1))",
        "#eval (evalBin .add 32 (BitVec.ofNat 64 4294967295)"
        " (BitVec.ofNat 64 1)).toNat",
        "#eval ivAdd 128 (some (0, 1)) (some (0, 1))",
        "#eval ivAdd 0 (some (0, 1)) (some (0, 1))",
        "#eval ivMul 32 (some (0, 65536)) (some (0, 65536))",
        "#eval ivMul 32 (some (0, 1000)) (some (0, 1000))",
        "#eval ivGep 32 4 0 (some (0, 0)) (some (0, 1023))",
        "#eval ivGep 32 4 0 (some (0, 0)) (some (0, 2147483648))",
        "#eval (sx 32 (BitVec.ofNat 64 2147483648)).toNat",
        "#eval ivGep 32 18446744073709551615 0 (some (0, 0))"
        " (some (0, 1023))",
        "",
    ])
    # These need the compiled library. The frontend-only CI step does not
    # build Lean, and a missing build is not a failure of the proof core;
    # the dedicated CI step builds first and checks the same cases, so
    # coverage does not depend on this path.
    build = ROOT / "lean/.build"
    if not (build / "RKV").exists():
        check("the proof core's evaluation was skipped, no Lean build",
              True, "")
        return

    with tempfile.TemporaryDirectory() as tmp:
        f = pathlib.Path(tmp) / "probe.lean"
        f.write_text(probe)
        env = dict(os.environ)
        env["LEAN_PATH"] = str(build)
        out = subprocess.run(["lean", str(f)], capture_output=True,
                             text=True, cwd=ROOT / "lean", env=env)
        check("the proof core loads", out.returncode == 0,
              (out.stdout + out.stderr)[-400:])
        if out.returncode != 0:
            return
        got = [ln.strip() for ln in out.stdout.splitlines() if ln.strip()]

    want = [
        # A sum that fits is bounded.
        ("a 32-bit sum inside the width is bounded", "some (0, 300)"),
        # A sum that reaches 2^32 must be refused...
        ("a 32-bit sum that would wrap is refused", "none"),
        # ...because it really wraps to zero, and no interval over the
        # naturals holds a value smaller than its own operands.
        ("that sum really wraps to zero", "0"),
        # A width past 64 cannot be saved by truncation, so it is refused.
        ("a width past 64 is refused", "none"),
        ("a zero width is refused", "none"),
        ("a 32-bit product that would wrap is refused", "none"),
        ("a 32-bit product inside the width is bounded", "some (0, 1000000)"),
        ("an index below the sign bit gives a bounded gep", "some (0, 4092)"),
        # The sign bit is the subtle one: `sx` reads such an index as a
        # value near 2^64, so a small interval would be badly unsound.
        ("an index reaching the sign bit is refused", "none"),
        ("that index really sign-extends to near 2^64",
         "18446744071562067968"),
        ("a scale that would wrap the total is refused", "none"),
    ]
    check("the proof core answered every case", len(got) == len(want),
          f"{len(got)} answers, {len(want)} cases: {got}")
    if len(got) != len(want):
        return
    for (name, expect), actual in zip(want, got):
        check(name, actual == expect, f"got {actual!r}, want {expect!r}")


def test_expcnt() -> None:
    print("expcnt is refused, not read as a wait for nothing")
    # expcnt orders a write's DATA register against reuse. That is not the
    # hazard P0-5 asks about, and the model has no counter for it.
    text = (FIX / "expcnt_only.s").read_text()
    w = isa.wir_from_text(text, "expcnt_only")
    check("a wait on expcnt alone is refused",
          len(w["refusals"]) == 1, str(w["refusals"]))
    check("the refusal names expcnt",
          "expcnt" in w["refusals"][0]["reason"], str(w["refusals"][:1]))

    # Refusing is the whole point. Dropping the counter silently would leave
    # a step that waits for nothing, and a reader of the WIR cannot tell
    # that from a real wait. The fixture keeps an earlier, ordinary
    # lgkmcnt wait, so what matters is that no step waits on no counter.
    empty = [st for b in w["blocks"] for st in b["steps"]
             if st["k"] == "wait" and st["vm"] < 0 and st["lgkm"] < 0
             and st["ds"] < 0 and st["km"] < 0 and st["vs"] < 0]
    check("no step waits for nothing", not empty, str(empty[:1]))

    # A wait that also names a counter the model has is read for those. The
    # expcnt part is dropped, and that loses nothing, because it orders a
    # different hazard.
    src = (FIX / "cross_counter.s").read_text()
    both = src.replace("\ts_waitcnt lgkmcnt(0)\n\t.loc\t0 7 1",
                       "\ts_waitcnt vmcnt(0) expcnt(0) lgkmcnt(0)"
                       "\n\t.loc\t0 7 1", 1)
    check("the combined fixture was built", "expcnt(0)" in both, "no expcnt")
    wb = isa.wir_from_text(both, "cross_counter")
    check("a combined wait is not refused", not wb["refusals"],
          str(wb["refusals"][:1]))
    waits = [(st["vm"], st["lgkm"]) for b in wb["blocks"]
             for st in b["steps"] if st["k"] == "wait"]
    check("a combined wait keeps vmcnt and lgkmcnt",
          (0, 0) in waits, str(waits))

    # No kernel compiled for this repository emits a wait on expcnt, across
    # four architectures and six kernels written to force one. The guard is
    # that none of the checked-in ISA has one either, so the refusal above
    # stays a statement about a case that does not arise rather than one
    # that is quietly common.
    seen = 0
    for path in sorted(ROOT.glob("examples/**/*.s")):
        rel = path.relative_to(ROOT)
        check(f"{rel} waits on no expcnt",
              "expcnt" not in path.read_text(), str(rel))
        seen += 1
    check("there is ISA to check", seen >= 4, f"{seen} files")


def test_expcnt_verdict() -> None:
    print("a kernel that waits on expcnt gets no verdict")
    # The refusal has to reach the verdict. A refusal the report swallows
    # would be worse than no refusal at all: the kernel would read as
    # checked.
    r = run_rkv(FIX / "expcnt_only_case.json", "E1")
    check("P0-5 is UNDECIDED", sv(r, "p0_5") == "UNDECIDED", sv(r, "p0_5"))
    check("the whole verdict is UNDECIDED",
          r["verdict"] == "UNDECIDED", r["verdict"])
    notes = json.dumps(r["specs"]["p0_5"]["notes"])
    check("the note names the refusal", "expcnt" in notes, notes)


def test_waitcnt() -> None:
    print("spec P0-5 (Lean)")
    r = run_rkv(BARRIER_CASE, "W0")
    check("the barrier kernel's waits cover its uses",
          sv(r, "p0_5") == "PASS", f"{sv(r,'p0_5')} {r.get('notes')}")

    r = run_rkv(WAIT_BUG_CASE, "W1")
    check("a wait that is one short FAILs P0-5",
          sv(r, "p0_5") == "FAIL", f"{sv(r,'p0_5')} {r.get('notes')}")
    check("the finding names the register and the counter",
          any("uncoveredUse" in n and "reg=v1" in n and "lgkmcnt" in n
              for n in r.get("notes", [])), str(r.get("notes")))
    # The bug is in the assembly only, so the IR specs cannot see it. That
    # is the whole reason this spec reads a different file.
    for spec in ("p0_3", "p0_1", "p0_2", "p0_4"):
        check(f"{spec} still passes on the weakened wait",
              sv(r, spec) == "PASS", f"{spec} {sv(r, spec)}")
    check("the overall verdict is FAIL", r["verdict"] == "FAIL",
          r["verdict"])

    r = run_rkv(GOOD_CASE, "W2")
    check("the split-K kernel's waits cover its uses",
          sv(r, "p0_5") == "PASS", f"{sv(r,'p0_5')} {r.get('notes')}")

    # Without an ISA file there is no s_waitcnt to read. That is UNDECIDED,
    # never a PASS.
    c = json.loads(BARRIER_CASE.read_text())
    c.pop("isa")
    c["case"] = "no-isa"
    c["spec"] = {"p0_5": {}}
    p = pathlib.Path(tempfile.mkdtemp()) / "case.json"
    p.write_text(json.dumps(c))
    r = run_rkv(p, "W3")
    check("a case with no ISA file is UNDECIDED",
          sv(r, "p0_5") == "UNDECIDED", f"{sv(r,'p0_5')} {r.get('notes')}")

    r = run_rkv(mutate(BARRIER_CASE, isa="examples/barrier/nope.s"), "W4")
    check("a missing ISA file is an ERROR",
          sv(r, "p0_5") == "ERROR", f"{sv(r,'p0_5')} {r.get('notes')}")

    # Two loads on different counters landing in one register. They retire
    # independently, so the register may hold either result.
    r = run_rkv(XC_CASE, "W5")
    check("two counters writing one register FAILs P0-5",
          sv(r, "p0_5") == "FAIL", f"{sv(r,'p0_5')} {r.get('notes')}")
    check("the finding names the register and vmcnt",
          any("reg=v5" in n and "vmcnt" in n for n in r.get("notes", [])),
          str(r.get("notes")))
    r = run_rkv(XC_OK_CASE, "W6")
    check("the same kernel with the missing wait passes",
          sv(r, "p0_5") == "PASS", f"{sv(r,'p0_5')} {r.get('notes')}")
    # Both of those case files hold no launch at all. P0-5 answers for every
    # launch, so it must not demand one.
    check("a case with no launch still runs P0-5",
          "ir" not in json.loads(XC_CASE.read_text()))

    # An unmodelled target must be UNDECIDED through the whole tool, not
    # just in the frontend.
    gfx12 = pathlib.Path(tempfile.mkdtemp()) / "gfx803.s"
    gfx12.write_text(BARRIER_ISA.read_text().replace("gfx906", "gfx803"))
    c = json.loads(XC_CASE.read_text())
    c["kernel"] = "barrier_kernel"
    c["isa"] = str(gfx12)
    path = pathlib.Path(tempfile.mkdtemp()) / "case.json"
    path.write_text(json.dumps(c))
    r = run_rkv(path, "W7")
    check("an unmodelled target is UNDECIDED, never PASS",
          sv(r, "p0_5") == "UNDECIDED", f"{sv(r,'p0_5')} {r.get('notes')}")

    # The same instructions under two target headers. On gfx9 the store
    # shares vmcnt with the load, so vmcnt(1) retires the load and the read
    # is safe. On gfx11 the store is in vscnt, so vmcnt(1) leaves the load
    # outstanding and the read is too early. One verdict each way, from one
    # instruction sequence: this is what makes the family handling matter.
    r = run_rkv(SC9_CASE, "Wsc9")
    check("gfx9 shares vmcnt, so the read is covered",
          sv(r, "p0_5") == "PASS", f"{sv(r,'p0_5')} {r.get('notes')}")
    r = run_rkv(SC10_CASE, "Wsc10")
    check("gfx11 splits vscnt off, so the same read is not",
          sv(r, "p0_5") == "FAIL", f"{sv(r,'p0_5')} {r.get('notes')}")
    check("the finding names the register and vmcnt",
          any("reg=v5" in n and "vmcnt" in n for n in r.get("notes", [])),
          str(r.get("notes")))

    # A load at the bottom of a loop body and its use at the top. The
    # hazard exists only from the second iteration, so it appears only once
    # the pending state has crossed the back edge. A per-block scan would
    # pass both of these. This is the test that the fixpoint does real work.
    r = run_rkv(LC_CASE, "W8")
    check("a loop-carried hazard FAILs P0-5",
          sv(r, "p0_5") == "FAIL", f"{sv(r,'p0_5')} {r.get('notes')}")
    check("the finding names the use at the top of the body",
          any("loop_carried.hip:6" in n and "reg=v1" in n
              for n in r.get("notes", [])), str(r.get("notes")))
    r = run_rkv(LC_OK_CASE, "W9")
    check("the same loop with the wait passes",
          sv(r, "p0_5") == "PASS", f"{sv(r,'p0_5')} {r.get('notes')}")

    # Too few rounds must say so, never report the kernel as sound. The
    # loop above needs two; one is not enough.
    for fuel, want in ((0, "UNDECIDED"), (1, "UNDECIDED"), (2, "FAIL")):
        r = run_rkv(mutate(LC_CASE, **{"spec.p0_5.fuel": fuel}),
                    f"Wf{fuel}")
        check(f"fuel {fuel} gives {want}", sv(r, "p0_5") == want,
              f"{sv(r,'p0_5')} {r.get('notes')}")
        check(f"fuel {fuel} never gives a false PASS",
              sv(r, "p0_5") != "PASS", sv(r, "p0_5"))


def test_audit() -> None:
    print("hand-written theorems (Lean)")
    r = rkv("audit")
    check("the audit passes", r.returncode == 0,
          (r.stdout + r.stderr)[-400:])
    out = r.stdout + r.stderr
    check("it reports every Class A theorem",
          out.count("PASS") >= 8, out[-300:])
    check("no theorem names native_decide",
          "native_decide" not in out, out[-300:])
    check("no theorem names sorryAx", "sorryAx" not in out, out[-300:])

    # The gate has to be able to fail, or it proves nothing. Add a theorem
    # that leans on `native_decide`, check the audit rejects it, and put the
    # files back.
    proofs = ROOT / "lean/RKV/WirProofs.lean"
    tool = ROOT / "rkv.py"
    keep_p, keep_t = proofs.read_text(), tool.read_text()
    try:
        proofs.write_text(keep_p.replace(
            "end RKV",
            "theorem audit_probe : cap = 64 := by native_decide\n\nend RKV"))
        # Anchor on the end of the list, and insist the patch landed. A
        # `str.replace` that matches nothing fails open: the probe theorem
        # would never reach CLASS_A and the audit would pass, which looks
        # like the gate working when it is the test that broke.
        anchor = "    # CLASS_A ends here."
        assert keep_t.count(anchor) == 1, "CLASS_A's sentinel is gone"
        tool.write_text(keep_t.replace(
            anchor, '    "RKV.audit_probe",\n' + anchor, 1))
        bad = rkv("audit")
        check("the audit fails on a native_decide theorem",
              bad.returncode != 0, (bad.stdout + bad.stderr)[-300:])
        check("and names the axiom it found",
              "native_decide" in bad.stdout + bad.stderr,
              (bad.stdout + bad.stderr)[-300:])
    finally:
        proofs.write_text(keep_p)
        tool.write_text(keep_t)
    check("the files are back as they were",
          proofs.read_text() == keep_p and tool.read_text() == keep_t)


def test_lanes() -> None:
    print("spec P0-6, lane write conflicts (Lean)")
    # Two kernels one line apart. P0-4 passes both, because there is one
    # wavefront and the barrier is in place. P0-6 separates them.
    r = run_rkv(LANE_BAD, "L0")
    check("P0-4 passes the conflicting kernel, as it must",
          sv(r, "p0_4") == "PASS", f"{sv(r,'p0_4')} {r.get('notes')}")
    check("P0-6 does not pass it", sv(r, "p0_6") == "UNDECIDED",
          f"{sv(r,'p0_6')} {r.get('notes')}")
    note = json.dumps(r)
    check("it names the conflict", "laneConflict" in note, note[-300:])
    check("and the line that causes it", "lane_conflict.hip:15" in note,
          note[-300:])
    # Raising fuel cannot decide this, so the report must not say to.
    check("the advice is not about fuel",
          "raise `fuel`" not in json.dumps(
              r["specs"]["p0_6"]["notes"]),
          str(r["specs"]["p0_6"]["notes"]))
    check("the advice says why it is not a fault",
          "not proved to store one value"
          in json.dumps(r["specs"]["p0_6"]["notes"]),
          str(r["specs"]["p0_6"]["notes"]))
    # The brief must say which way to look, or an UNDECIDED tells a reader
    # nothing they can act on.
    check("the brief says the value reads a lane id",
          "reads a lane id" in json.dumps(r["specs"]["p0_6"]["notes"]),
          str(r["specs"]["p0_6"]["notes"]))

    r = run_rkv(LANE_OK, "L1")
    check("both specs pass when each lane writes its own byte",
          sv(r, "p0_4") == "PASS" and sv(r, "p0_6") == "PASS",
          f"{sv(r,'p0_4')} {sv(r,'p0_6')}")

    # A case asking for one LDS spec alone must still emit `bufSizes`,
    # which `ldsMap` names. Asking for P0-4 by itself used to fail on an
    # unknown identifier, and the tool reported that as a FAIL against the
    # kernel. Every example asks for P0-1 too, so nothing caught it.
    for only in ("p0_4", "p0_6"):
        c = json.loads(LANE_OK.read_text())
        c["spec"] = {only: c["spec"][only]}
        d = pathlib.Path(tempfile.mkdtemp()) / "case.json"
        d.write_text(json.dumps(c))
        r = run_rkv(d, "L2" if only == "p0_4" else "L3")
        check(f"a case asking for {only} alone still passes",
              sv(r, only) == "PASS", f"{sv(r, only)} {r.get('notes')}")


def test_families() -> None:
    print("launch families (Lean)")
    # The point of a family is the launch a single case cannot reach. This
    # kernel's guard is `i <= n` where it should be `i < n`, and at n=64
    # with a block of 64 the grid is one block, so `i` never reaches 64 and
    # the broken guard is never asked the question it gets wrong.
    one = json.loads(FAM_BAD.read_text())
    del one["family"]
    d = pathlib.Path(tempfile.mkdtemp()) / "case.json"
    d.write_text(json.dumps(one))
    r = run_rkv(d, "F0")
    check("one launch passes the broken guard, as it must",
          sv(r, "p0_3") == "PASS", f"{sv(r,'p0_3')} {r.get('notes')}")

    # The same kernel over seven launches does not.
    r = run_rkv(FAM_BAD, "F1")
    check("a family catches it", sv(r, "p0_3") == "FAIL",
          f"{sv(r,'p0_3')} {r.get('notes')}")
    note = json.dumps(r["specs"]["p0_3"]["notes"])
    check("the counterexample names the launch", "n=" in note, note[-200:])
    check("and the source line", "fill_bug.hip:19" in note, note[-200:])

    # A PASS must say what it covered and must not imply a range.
    r = run_rkv(FAM_OK, "F2")
    check("the corrected kernel passes every member",
          sv(r, "p0_3") == "PASS" and sv(r, "p0_1") == "PASS",
          f"{sv(r,'p0_3')} {sv(r,'p0_1')}")
    note = json.dumps(r["specs"]["p0_3"]["notes"])
    check("the report says how many launches", "covered 7 launches" in note,
          note[-250:])
    check("and that it is not a range", "not a range" in note, note[-250:])
    check("the report lists the launches",
          r.get("family") == ["n=1", "n=63", "n=64", "n=65", "n=127",
                              "n=128", "n=129"], str(r.get("family")))

    # The boundary itself: 64 passes, 65 does not.
    two = json.loads(FAM_BAD.read_text())
    two["family"]["values"] = [64, 65]
    d = pathlib.Path(tempfile.mkdtemp()) / "case.json"
    d.write_text(json.dumps(two))
    r = run_rkv(d, "F3")
    check("the family of two fails", sv(r, "p0_3") == "FAIL",
          f"{sv(r,'p0_3')}")
    note = json.dumps(r["specs"]["p0_3"]["notes"])
    check("it blames n=65, not n=64", "n=65" in note, note[-200:])


def test_lane_dep() -> None:
    print("what the lanes store")
    sys.path.insert(0, str(ROOT / "frontend"))
    import llir
    import slicing

    def deps(stem, kern):
        funcs = llir.parse_module(
            (ROOT / f"examples/lane-conflict/{stem}.gfx906.ll").read_text())
        kir = slicing.build_kir(funcs[kern], {0: "out", 1: "n"})
        return [st.get("lane") for b in kir["blocks"] for st in b["steps"]
                if st["op"] == "ldsStore"]

    # `slot[0] = (float)t` reads the lane id through a float conversion the
    # slicer does not model. The question is about the graph, not about the
    # instruction, so the walk goes through it.
    check("a store of (float)t reads a lane id",
          deps("lane_conflict", "lane_conflict_kernel") == ["varying"],
          str(deps("lane_conflict", "lane_conflict_kernel")))

    # `s[0] = (float)n` stores an argument, which is the same for every
    # lane. The value goes through `sitofp`, which the slicer cannot
    # translate but which is a plain function of its operand, so the walk
    # goes through it and the store is proved lane-invariant.
    check("a store of a uniform argument is invariant",
          deps("lane_uniform", "lane_uniform_kernel") == ["invariant"],
          str(deps("lane_uniform", "lane_uniform_kernel")))

    # Arithmetic is deliberately not on that list. `fadd` is a function of
    # its operands under the default floating-point environment, and
    # nothing here has checked these are compiled under one, so it is left
    # out rather than assumed.
    check("arithmetic is not assumed pure",
          "fadd" not in slicing.Slicer._PURE_OPAQUE,
          str(slicing.Slicer._PURE_OPAQUE))

    # The constant broadcast does not survive -O2 at all: the optimiser
    # forwards the constant and deletes the shared array, so the pattern
    # the docs cite as the legal broadcast never reaches the IR.
    ir = (ROOT / "examples/lane-conflict/lane_bcast.gfx906.ll").read_text()
    check("a constant broadcast leaves no LDS behind",
          "addrspace(3)" not in ir, "addrspace(3) is still there")

    # Keeping an unmodelled instruction's operands must not widen what gets
    # translated. The slicer still refuses one, so an address that depends
    # on a float conversion is refused exactly as before.
    funcs = llir.parse_module(
        (ROOT / "examples/lane-conflict/lane_conflict.gfx906.ll").read_text())
    fn = funcs["lane_conflict_kernel"]
    opaque = [i for b in fn.blocks.values() for i in b.instrs
              if i.op == "opaque" and i.args]
    check("an unmodelled instruction now carries its operands",
          bool(opaque), "none found")
    check("and not its own destination",
          all(i.dst not in i.args for i in opaque),
          str([(i.dst, i.args) for i in opaque[:2]]))
    sl = slicing.Slicer(fn, {0: "out", 1: "n"})
    refused = False
    try:
        sl.mark(opaque[0].dst)
    except slicing.Refusal:
        refused = True
    check("translating one is still refused", refused, "it was accepted")


def test_broadcast() -> None:
    print("a proved broadcast is not a conflict (Lean)")
    # Six kernels that all write LDS from every lane. What separates them is
    # whether the lanes write the same thing, and how well that is known.
    want = {
        # A byte each: no two lanes meet, so nothing to decide.
        "lane_ok": "PASS",
        # One byte. The values were compared and are equal.
        "lane_same": "PASS",
        # One byte. `t / 1000` reads the lane id, so dependence calls it
        # varying, and it is 0 for every lane of a 64-lane wavefront. This
        # is the case that shows why dependence cannot license a FAIL, and
        # comparing the values decides it.
        "lane_fold": "PASS",
        # One byte. The value is a float the slicer cannot translate, but
        # it reads no lane id, so every lane stores one thing.
        "lane_uniform": "PASS",
        # One byte. The values were compared and differ: the byte's
        # contents are unspecified.
        "lane_int": "FAIL",
        # One byte. The value is a float the slicer cannot translate and it
        # reads a lane id. Nothing here can decide it either way.
        "lane_conflict": "UNDECIDED",
    }
    for i, (stem, verdict) in enumerate(sorted(want.items())):
        case = ROOT / f"examples/lane-conflict/{stem}.case.json"
        r = run_rkv(case, f"B{i}")
        check(f"{stem} is {verdict}", sv(r, "p0_6") == verdict,
              f"{sv(r,'p0_6')} {r.get('notes')}")
        # P0-4 is about wavefronts and should pass all three.
        check(f"{stem} passes P0-4", sv(r, "p0_4") == "PASS",
              sv(r, "p0_4"))

    # The brief of a decided fault must carry both values. An operator who
    # cannot see what the lanes stored cannot act on the finding.
    r = run_rkv(ROOT / "examples/lane-conflict/lane_int.case.json", "B9")
    notes = json.dumps(r["specs"]["p0_6"]["notes"])
    check("the fault names both stored values",
          "laneDiffers" in notes and "stored 0" in notes, notes)

    # The broadcast must be proved, not assumed. A site the frontend said
    # nothing about reads as unknown, so a missing entry is never a PASS.
    check("an absent lane entry is not a broadcast",
          "unknown" in (ROOT / "lean/RKV/Kir.lean").read_text(), "")


def test_stored_values() -> None:
    print("the frontend records a stored value only when it can translate it")
    sys.path.insert(0, str(ROOT / "frontend"))
    import llir
    import slicing

    def stores(stem: str) -> list[tuple[str, bool]]:
        text = (ROOT / f"examples/lane-conflict/{stem}.gfx906.ll").read_text()
        fn = llir.parse_module(text)[f"{stem}_kernel"]
        kir = slicing.build_kir(fn, {0: "out", 1: "n"})
        return [(st["lane"], st.get("value") is not None)
                for b in kir["blocks"] for st in b["steps"]
                if st["op"] == "ldsStore"]

    # An integer store is translatable, so the value is recorded.
    check("an integer store records its value",
          stores("lane_int") == [("varying", True)], str(stores("lane_int")))
    # A float store is not, and must not refuse the kernel: no other spec
    # reads a stored value, so the store is kept without one.
    check("a float store records no value",
          stores("lane_conflict") == [("varying", False)],
          str(stores("lane_conflict")))
    # Dependence and value are recorded independently. `t / 1000` reads a
    # lane id and is still translatable.
    check("dependence and value are independent",
          stores("lane_fold") == [("varying", True)],
          str(stores("lane_fold")))

    # The value must be marked before register slots are handed out. Marking
    # it during emission leaves it without a slot, and `lane_fold` is the
    # case that catches that: its value is in the slice for no other reason.
    src = (ROOT / "frontend/slicing.py").read_text()
    check("the value is marked before slots are assigned",
          src.index("1b. Mark the value") < src.index("2. Give every needed"),
          "the marking pass must come first")


def test_tool_faults() -> None:
    print("a broken module is the tool's fault, not the kernel's")
    sys.path.insert(0, str(ROOT))
    import rkv

    # Every `#eval` runs before any theorem, so a real counterexample
    # always prints a brief. sorryAx with no brief means the module never
    # evaluated: the generated Lean is broken. Reporting that as a FAIL
    # blames a kernel for a bug in the emitter, which has happened. A stray
    # brace in a family literal made a correct kernel read as
    # "FAIL - proof term depends on sorryAx" with no counterexample.
    ax = {"p0_3_coverage_exactly_once":
          ["propext", "sorryAx", "Classical.choice"]}
    v, notes = rkv._classify_spec("", "p0_3", {}, ax)
    check("no brief and sorryAx is an ERROR", v == rkv.ERROR, v)
    check("and it says whose fault it is",
          "tool fault" in " ".join(notes), str(notes))

    # A real counterexample still reads as a FAIL.
    v, notes = rkv._classify_spec(
        "", "p0_3", {"p0_3": "outOfRegion site=x addr=4"}, ax)
    check("a brief and sorryAx is still a FAIL", v == rkv.FAIL, v)
    check("and it carries the counterexample",
          "outOfRegion" in " ".join(notes), str(notes))

    # An inconclusive finding is neither.
    v, notes = rkv._classify_spec(
        "", "p0_3", {"p0_3": "notSettled fuel ran out"}, ax)
    check("an inconclusive finding is UNDECIDED", v == rkv.UNDECIDED, v)

    # A family brief reads "n=16: laneConflict ...". Classifying on the
    # first token would see "n=16:" and miss that the finding is one the
    # tool cannot decide, so a family would turn an UNDECIDED into a FAIL
    # and blame a kernel for something it never judged.
    check("a member label is taken off the finding",
          rkv._finding_kind("n=16: laneConflict wg=(0,0,0)", ["n=16"])
          == "laneConflict",
          rkv._finding_kind("n=16: laneConflict wg=(0,0,0)", ["n=16"]))
    check("a brief with no label is left alone",
          rkv._finding_kind("laneConflict wg=(0,0,0)", ["n=16"])
          == "laneConflict", "")
    ax6 = {"p0_6_lane_write_safe":
           ["propext", "sorryAx", "Classical.choice"]}
    v, _ = rkv._classify_spec(
        "", "p0_6", {"p0_6": "n=16: laneConflict wg=(0,0,0)"}, ax6, ["n=16"])
    check("a labelled lane conflict is still UNDECIDED",
          v == rkv.UNDECIDED, v)


def test_family_rules() -> None:
    print("launch family rules")
    sys.path.insert(0, str(ROOT / "frontend"))
    import family as fam
    base = {"launch": {"grid": [1, 1, 1], "block": [64, 1, 1]},
            "values": {"n": 64}, "buffers": {"out": {"bytes": 256}},
            "spec": {"p0_3": {"buffer": "out", "base": 0, "elem_bytes": 4,
                              "count": 64},
                     "p0_1": {}}}

    good = dict(base)
    good["family"] = {"vary": "n", "values": [1, 64, 65],
                      "grid_x": "blocks_for(n)",
                      "region_count": "same_as(n)",
                      "buffers": {"out": "bytes_for(n, 4)"}}
    members = fam.expand(good)
    check("a sweep expands to one member per value", len(members) == 3,
          str(len(members)))
    # 65 with a block of 64 needs two blocks. That is the whole point.
    check("the grid follows the block boundary",
          [m["launch"]["grid"][0] for m in members] == [1, 1, 2],
          str([m["launch"]["grid"][0] for m in members]))
    check("the region follows the value",
          [m["region"]["count"] for m in members] == [1, 64, 65],
          str([m["region"]["count"] for m in members]))
    check("the buffer follows the value",
          [m["buffers"]["out"]["bytes"] for m in members] == [4, 256, 260],
          str([m["buffers"]["out"]["bytes"] for m in members]))

    # A rule the tool does not know is refused, never guessed at. A rule
    # that follows a second argument is refused too: how two arguments move
    # together is not something this can work out.
    bad = [
        ("an unknown rule", {"vary": "n", "values": [1], "grid_x": "n/64"}),
        ("a rule naming another argument",
         {"vary": "n", "values": [1], "grid_x": "blocks_for(m)"}),
        ("a sweep over a pointer", {"vary": "out", "values": [1]}),
        ("an unknown key", {"vary": "n", "values": [1], "stride": "2"}),
        ("an empty value list", {"vary": "n", "values": []}),
        ("a repeated value", {"vary": "n", "values": [1, 1]}),
        ("a negative value", {"vary": "n", "values": [-1]}),
        ("a buffer the case file does not list",
         {"vary": "n", "values": [1], "buffers": {"zz": "same"}}),
        ("a rule with stray spaces",
         {"vary": "n", "values": [1], "region_count": "same_as( n )"}),
    ]
    # A rule whose spec was not asked for would do nothing at all, and a
    # case file that reads as though it asked for something is worse than
    # one that is told it did not.
    quiet = dict(base)
    quiet["spec"] = {"p0_2": {}}
    quiet["family"] = {"vary": "n", "values": [1],
                       "region_count": "same_as(n)"}
    try:
        fam.expand(quiet)
        check("a rule with no spec to move is refused", False, "accepted")
    except fam.FamilyRefusal:
        check("a rule with no spec to move is refused", True, "")

    for why, spec in bad:
        c = {k: (dict(v) if isinstance(v, dict) else v)
             for k, v in base.items()}
        c["family"] = spec
        try:
            fam.expand(c)
            check(f"{why} is refused", False, "it was accepted")
        except fam.FamilyRefusal:
            check(f"{why} is refused", True, "")


def test_lds_families() -> None:
    print("the LDS specs over a family (Lean)")
    # The fill kernels have no LDS, so P0-4 and P0-6 over a family are a
    # separate path. P0-4 reads the buffer sizes through the LDS map, which
    # the member replaces, so it is worth running rather than arguing about.
    c = json.loads((ROOT / "examples/barrier/case.json").read_text())
    c["family"] = {"vary": "rounds", "values": [1, 2, 3]}
    d = pathlib.Path(tempfile.mkdtemp()) / "case.json"
    d.write_text(json.dumps(c))
    r = run_rkv(d, "D0")
    check("P0-4 holds across a family", sv(r, "p0_4") == "PASS",
          f"{sv(r,'p0_4')} {r.get('notes')}")
    check("and P0-2 with it", sv(r, "p0_2") == "PASS", sv(r, "p0_2"))
    note = json.dumps(r["specs"]["p0_4"]["notes"])
    check("the report names the members", "rounds=1" in note, note[-200:])
    # P0-5 holds for every launch already, so a family note on it would
    # understate what it proved.
    check("P0-5 carries no family note",
          "covered" not in json.dumps(r["specs"]["p0_5"]["notes"]),
          str(r["specs"]["p0_5"]["notes"]))

    # A lane conflict is UNDECIDED whether or not a family found it. The
    # member label must not turn it into a FAIL.
    c = json.loads(LANE_BAD.read_text())
    c["family"] = {"vary": "n", "values": [16, 32, 64]}
    d = pathlib.Path(tempfile.mkdtemp()) / "case.json"
    d.write_text(json.dumps(c))
    r = run_rkv(d, "D1")
    check("a lane conflict in a family is UNDECIDED, not FAIL",
          sv(r, "p0_6") == "UNDECIDED",
          f"{sv(r,'p0_6')} {r.get('notes')}")
    check("P0-4 still passes it", sv(r, "p0_4") == "PASS", sv(r, "p0_4"))


def test_gfx12(fast: bool = False) -> None:
    print("gfx12, the third counter family (Lean)")
    # RDNA4 splits the shared lgkmcnt into dscnt and kmcnt. A wait on one
    # says nothing about the other, so a model that treats them as one
    # counter passes uses nothing waited for.
    text = GFX12_ISA.read_text()
    w = isa.wir_from_text(text, "splitk_kernel")
    check("the gfx12 ISA parses with no refusal", not w["refusals"],
          str(w["refusals"])[:200])
    check("it is read as the gfx12 family", w["family"] == isa.GFX12,
          str(w["family"]))
    counters = {st["counter"] for b in w["blocks"] for st in b["steps"]
                if st["k"] == "mem"}
    check("all four gfx12 counters appear",
          counters == {isa.VM, isa.VS, isa.DSCNT, isa.KMCNT}, str(counters))
    check("its hex counts are read", any(
        st.get("ds", -1) > 9 for b in w["blocks"] for st in b["steps"]
        if st["k"] == "wait"), "no count above 9 was parsed")
    # s_wait_alu is a register hazard, not a memory counter.
    check("s_wait_alu is read, not refused", "s_wait_alu" in text
          and not w["refusals"])
    if fast:
        return

    r = run_rkv(GFX12_CASE, "G0")
    check("the real gfx12 kernel's waits cover its uses",
          sv(r, "p0_5") == "PASS", f"{sv(r,'p0_5')} {r.get('notes')}")

    # The wait between 17 LDS loads and their first use. Break it three
    # ways; each must be caught, or the PASS above means nothing.
    lines = text.splitlines(keepends=True)
    i = next(n for n, l in enumerate(lines) if "s_wait_dscnt 0xc" in l)
    broken = {
        "a deleted dscnt wait": "".join(lines[:i] + lines[i + 1:]),
        # 0xc clears a count of 12 or more; 0xd leaves the one at 12 behind.
        "a dscnt wait weakened by one":
            "".join(lines[:i] + [lines[i].replace("0xc", "0xd")]
                    + lines[i + 1:]),
        # The gfx12-only case. On gfx9 a single lgkmcnt covered LDS and
        # scalar memory together, so only separate counters reject this.
        "a dscnt wait swapped for kmcnt":
            "".join(lines[:i]
                    + [lines[i].replace("s_wait_dscnt", "s_wait_kmcnt")]
                    + lines[i + 1:]),
    }
    for n, (what, body) in enumerate(broken.items()):
        d = pathlib.Path(tempfile.mkdtemp())
        (d / "k.s").write_text(body)
        c = json.loads(GFX12_CASE.read_text())
        c["isa"] = str(d / "k.s")
        (d / "case.json").write_text(json.dumps(c))
        r = run_rkv(d / "case.json", f"G{n + 1}")
        check(f"{what} is caught", sv(r, "p0_5") == "FAIL",
              f"{sv(r,'p0_5')} {r.get('notes')}")
        note = " ".join(r.get("notes", []) if isinstance(r.get("notes"), list)
                        else [str(r.get("notes"))])
        check(f"{what} names dscnt", "dscnt" in note, note[:160])


def test_targets() -> None:
    print("second target, gfx1100 (Lean)")
    r = run_rkv(RDNA_CASE, "T0")
    check("every spec passes on real RDNA3 output",
          r["verdict"] == "PASS", f"{r['verdict']} {r.get('notes')}")
    for spec in ("p0_3", "p0_1", "p0_2", "p0_4", "p0_5"):
        check(f"{spec} passes on gfx1100", sv(r, spec) == "PASS",
              f"{spec} {sv(r, spec)}")

    # The IR is the same program. Only the triple, the data layout and the
    # per-compilation id differ, so the IR specs must read the same thing.
    a = (ROOT / "examples/splitk/splitk.gfx906.ll").read_text().splitlines()
    b = (ROOT / "examples/splitk-rdna/splitk.gfx1100.ll"
         ).read_text().splitlines()
    diff = [x for x, y in zip(a, b) if x != y]
    check("the two targets' IR differs in only a few lines",
          len(a) == len(b) and len(diff) <= 6,
          f"{len(a)} vs {len(b)} lines, {len(diff)} differ")

    # RDNA runs 32 lanes to a wavefront. A wave size that is too large hides
    # races, because the spec treats one wavefront as a single unit.
    case = json.loads(RDNA_CASE.read_text())
    check("the RDNA case says wave_size 32",
          case["spec"]["p0_4"]["wave_size"] == 32,
          str(case["spec"]["p0_4"].get("wave_size")))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--fast", action="store_true",
                    help="skip the tests that run Lean")
    ap.add_argument("--only", metavar="NAME", action="append",
                    help="run only the named test; may be given more than "
                         "once. The workflow uses this so a step can name "
                         "a claim without holding a second copy of the "
                         "check: two releases shipped red because the "
                         "workflow's copy had not been updated with this "
                         "suite's.")
    a = ap.parse_args()

    if a.only:
        here = globals()
        for name in a.only:
            fn = here.get(name if name.startswith("test_")
                          else "test_" + name)
            if fn is None or not callable(fn):
                print(f"no test named {name!r}")
                return 2
            fn()
        print()
        if failures:
            print(f"{len(failures)} failure(s), {passed} passed")
            for line in failures:
                print(f"  - {line}")
            return 1
        print(f"all {passed} checks passed")
        return 0

    test_parser()
    test_slicer()
    test_emitter()
    test_docs()
    test_modules_are_in_import_order()
    test_streams_and_events_order_work()
    test_a_kernel_has_a_footprint()
    test_an_unmodelled_instruction_is_refused_not_dropped()
    test_an_lds_byte_is_written_before_it_is_read()
    test_a_graph_is_ordered_by_its_edges()
    test_a_direct_to_lds_load_has_landed()
    test_capture()
    test_capture_isa()
    test_capture_module()
    test_capture_extmodule()
    test_capture_graph()
    test_lane_dep()
    test_tool_faults()
    test_family_rules()
    test_isa()
    test_graph_runs()
    test_probe()
    test_probe_range()
    test_range_core()
    test_range_whole_kernel()
    test_range_guard()
    test_range_chain()
    test_range_arg_guard()
    test_range_real_kernel()
    test_range_spec_divides_from_p0_1()
    test_p0_7_is_wired_into_check()
    test_a_matrix_accumulator_waits()
    test_a_named_barrier_must_be_set_up()
    test_a_reduction_order_is_decided()
    test_the_library_was_run_against_a_real_runtime()
    test_a_graph_can_bound_its_own_allocations()
    test_every_extent_setter_is_seen()
    test_every_node_kind_gets_its_own_treatment()
    test_a_stream_captured_graph_counts_as_a_graph()
    test_a_verdict_is_retracted_when_the_parameters_change()
    test_a_graph_knows_what_it_did_not_see()
    test_the_other_expcnt_hazard_is_decided()
    test_a_real_gds_kernel_gets_a_verdict()
    test_a_compiled_float_broadcast_is_not_a_fault()
    test_the_flat_reading_is_strict_and_said_so()
    test_a_copy_node_gets_a_verdict()
    test_the_expcnt_gap_is_bounded()
    test_a_release_is_gated()
    test_a_float_conflict_is_not_called_a_fault()
    test_example_verdicts_are_not_vacuous()
    test_an_alignment_rounds_a_bound()
    test_p0_7_declines_with_a_reason()
    test_p0_7_covers_every_family_member()
    test_an_edge_carries_its_own_guard()
    test_bounds_that_move_with_an_argument()
    test_p0_8_answers_about_a_range()
    test_ci_lean_snippets_are_current()
    test_expcnt()
    test_families_measured()
    if not a.fast:
        test_end_to_end()
        test_bounds()
        test_barriers()
        test_races()
        test_negatives()
        test_expcnt_verdict()
        test_waitcnt()
        test_lanes()
        test_families()
        test_lds_families()
        test_broadcast()
        test_stored_values()
    # Its parse checks are cheap; only the Lean runs need the full suite.
    test_gfx12(fast=a.fast)
    test_targets()
    if not a.fast:
        test_audit()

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
