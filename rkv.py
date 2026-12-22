#!/usr/bin/env python3
"""rocm-kernel-verify -- check AMDGPU kernels against Lean specs.

Commands:
  build      compile the Lean library in lean/RKV
  extract    slice an .ll file into KIR JSON
  emit       turn KIR plus a case file into one Lean file
  audit      check that the hand-written theorems add no axioms
  signature  print a kernel's argument shape, read from its IR
  capture    turn a captured trace into a draft case file
  check      do all of the above, run Lean, and print a verdict

Specs P0-1 to P0-4 read the kernel's LLVM IR and answer for one launch.
Spec P0-5 reads its ISA, because `s_waitcnt` is not in the IR, and answers
for every launch.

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
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT / "frontend"))

import emit_lean  # noqa: E402
import family  # noqa: E402
import isa  # noqa: E402
import llir  # noqa: E402
import slicing as slicer  # noqa: E402

LEAN_DIR = ROOT / "lean"
BUILD_DIR = LEAN_DIR / ".build"
# Build order is import order: a module is compiled after everything it
# imports. `RKV/Spec/Expcnt.lean` imports `RKV.Wir`, so it comes after it.
MODULES = ["RKV/Ops.lean",
           "RKV/Kir.lean",
           "RKV/Spec/Coverage.lean",
           "RKV/Spec/Bounds.lean",
           "RKV/Spec/Footprint.lean",
           "RKV/Spec/Barrier.lean",
           "RKV/Spec/Race.lean",
           "RKV/Spec/Family.lean",
           "RKV/Spec/Range.lean",
           "RKV/Spec/Linear.lean",
           "RKV/Spec/Copy.lean",
           "RKV/Examples/RangeFits.lean",
           "RKV/Examples/GuardFits.lean",
           "RKV/Examples/ChainFits.lean",
           "RKV/Examples/ArgFits.lean",
           "RKV/Examples/FillOk.lean",
           "RKV/Examples/RangeOfLaunches.lean",
           "RKV/Examples/LoopCarried.lean",
           "RKV/Examples/LaneFloat.lean",
           "RKV/Spec/Determinism.lean",
           "RKV/Spec/Mfma.lean",
           "RKV/Spec/NamedBarrier.lean",
           "RKV/Spec/Init.lean",
           "RKV/Spec/Order.lean",
           "RKV/Spec/Stream.lean",
           "RKV/Wir.lean",
           "RKV/Spec/Expcnt.lean",
           "RKV/Spec/Landing.lean",
           "RKV/Spec/Waitcnt.lean",
           "RKV/WirProofs.lean"]

# Theorems proved by hand, in the Lean kernel. They must depend on nothing
# but Lean's own three axioms: no `native_decide`, no `sorryAx`. `rkv.py
# audit` checks that, because the difference is the whole trust argument.
CLASS_A = [
    # P0-17, a kernel's footprint. P0-1 already walks every work item and
    # sees every global access; the bounds check throws them away and this
    # keeps them. `covers_insertIv` is the one that matters: the merge
    # neither grows a footprint nor shrinks it, so it can neither invent a
    # conflict nor hide one.
    "RKV.Footprint.insertIv_nil_empty",
    "RKV.Footprint.insertIv_nil",
    "RKV.Footprint.insertIv_of_empty",
    "RKV.Footprint.covers_nil",
    "RKV.Footprint.coversIv_of_empty",
    "RKV.Footprint.covers_merge",
    "RKV.Footprint.covers_insertIv",
    "RKV.Footprint.covers_insertIv_old",
    "RKV.Footprint.covers_insertIv_new",
    "RKV.Footprint.noteEvent_size",
    "RKV.Footprint.barrier_adds_nothing",
    "RKV.Footprint.lds_adds_nothing",
    "RKV.Footprint.pieces_nil",
    "RKV.Footprint.dirStr_nil",
    "RKV.Footprint.dirStr_single",
    "RKV.Footprint.dirStr_lists_them",
    "RKV.Footprint.dirStr_refuses",
    "RKV.Footprint.footBrief_of_error",
    # P0-16, stream and event ordering. The decision procedure is
    # P0-14's; these theorems are about the construction that turns a
    # stream trace into the graph P0-14 decides. `null_waits_for_blocking`
    # is the one a model is tempted to drop.
    "RKV.Stream.blockingBefore_zero",
    "RKV.Stream.prevOnStream_zero",
    "RKV.Stream.lastRecord_zero",
    "RKV.Stream.depsOf_of_outside",
    "RKV.Stream.mem_blockingBefore_lt",
    "RKV.Stream.mem_prevOnStream_lt",
    "RKV.Stream.mem_lastRecord_lt",
    "RKV.Stream.deps_are_earlier",
    "RKV.Stream.prev_on_stream_is_a_dep",
    "RKV.Stream.null_waits_for_blocking",
    "RKV.Stream.wait_follows_record",
    "RKV.Stream.blocking_keeps_the_edge",
    "RKV.Stream.stream_graph_is_complete",
    "RKV.Stream.toGraph_size",
    "RKV.Stream.empty_is_ordered",
    "RKV.Stream.ordered_iff",
    "RKV.Stream.stream_faults_are_named",
    # P0-15, direct-to-LDS loads. The theorem that matters is
    # `barrier_does_not_clear`: a barrier orders LDS instructions against
    # each other and does not wait for a vector-memory write into LDS.
    "RKV.Landing.lPending_init",
    "RKV.Landing.lMerge_keeps_stricter",
    "RKV.Landing.lWait_zero",
    "RKV.Landing.lWait_none",
    "RKV.Landing.barrier_does_not_clear",
    "RKV.Landing.read_of_no_bytes_ok",
    "RKV.Landing.lBump_keeps_pending",
    "RKV.Landing.nothing_pending_after_wait_zero",
    "RKV.Landing.landed_iff",
    "RKV.Landing.landed_of_no_blocks",
    # P0-14, ordering between launches. The edge census is what makes a
    # verdict possible: a graph whose records do not add up to the
    # runtime's own edge count is refused, not judged.
    "RKV.Order.overlaps_comm",
    "RKV.Order.overlaps_of_empty_left",
    "RKV.Order.overlaps_of_empty_right",
    "RKV.Order.conflict_of_no_write",
    "RKV.Order.dependsOn_zero",
    "RKV.Order.dependsOn_of_outside",
    "RKV.Order.dependsOn_of_dep",
    "RKV.Order.unordered_needs_conflict",
    "RKV.Order.pair_ok_of_no_conflict",
    "RKV.Order.pairFaults_empty",
    "RKV.Order.incomplete_is_a_finding",
    "RKV.Order.moved_is_a_finding",
    "RKV.Order.ordered_iff",
    "RKV.Order.faults_are_named",
    # P0-13, LDS initialisation. The two sound cases are a byte nothing
    # writes and a byte written only later; a byte written in the read's
    # own epoch is left to P0-4.
    "RKV.noteWrite_size",
    "RKV.readIsUninit_of_never",
    "RKV.readIsUninit_false_of_first",
    "RKV.readIsUninit_mono",
    "RKV.readVerdict_ok_of_outside",
    "RKV.fault_iff_uninit",
    "RKV.fault_needs_uninit",
    "RKV.readUninit_means_never",
    "RKV.writtenLater_has_a_write",
    "RKV.readVerdict_ok_of_one",
    "RKV.written_then_read_ok",
    "RKV.scanReads_empty",
    "RKV.safe_iff_no_finding",
    "RKV.empty_is_safe",
    "RKV.ldsInitSafe_iff",
    "RKV.ldsInitSafe_of_empty_grid",
    # P0-12, matrix accumulators. Every wait-state count was
    # measured from compiled output; an unmeasured pair is refused.
    "RKV.Mfma.hot_init",
    "RKV.Mfma.mGap_of_zero",
    "RKV.Mfma.mGap_enough",
    "RKV.Mfma.not_hot_of_left_zero",
    "RKV.Mfma.leftOf_mArm",
    "RKV.Mfma.need_zero_is_free",
    "RKV.Mfma.firstHot_is_hot",
    "RKV.Mfma.touch_hot_is_a_finding",
    "RKV.Mfma.safe_iff_no_finding",
    # P0-11, named barriers. gfx12 only, and measured: the builtins
    # compile for gfx1200 and gfx1250 and are rejected earlier.
    "RKV.NamedBarrier.bMerge_idem",
    "RKV.NamedBarrier.bMerge_comm",
    "RKV.NamedBarrier.bMerge_disagree",
    "RKV.NamedBarrier.statusOf_init",
    "RKV.NamedBarrier.statusOf_setStatus",
    "RKV.NamedBarrier.wait_on_unknown",
    "RKV.NamedBarrier.signal_on_unknown",
    "RKV.NamedBarrier.init_zero_is_a_finding",
    "RKV.NamedBarrier.safe_iff_no_finding",
    "RKV.NamedBarrier.no_fuel_is_not_safe",
    # P2-1, determinism. `applyOp_comm` is the one that carries the
    # weight: it is why an order-free class may be called order-free.
    "RKV.Determinism.bvUmax_comm",
    "RKV.Determinism.bvUmin_comm",
    "RKV.Determinism.bvUmax_assoc",
    "RKV.Determinism.bvUmin_assoc",
    "RKV.Determinism.applyOp_comm",
    "RKV.Determinism.no_conflict_of_small",
    "RKV.Determinism.ok_of_small",
    "RKV.Determinism.conflict_needs_two",
    "RKV.Determinism.no_conflict_of_all_free",
    "RKV.Determinism.ok_of_all_free",
    "RKV.Determinism.fault_needs_conflict",
    "RKV.Determinism.fault_needs_cross_group",
    "RKV.Determinism.fault_needs_known",
    "RKV.Determinism.crossGroup_false_of_one_wg",
    "RKV.Determinism.rollUp_ok_iff",
    "RKV.cap_lt_clear",
    "RKV.mergeReg_wf",
    "RKV.mergeReg_isClear",
    "RKV.mergeReg_pending",
    "RKV.clearIf_clear",
    "RKV.clearIf_le",
    "RKV.waitReg_isClear",
    "RKV.waitReg_wf",
    "RKV.bumpIf_clear",
    "RKV.bumpIf_le",
    "RKV.bumpReg_isClear",
    "RKV.bumpReg_wf",
    # P0-7's proof core: each transfer function with the lemma that makes
    # it sound against the KIR's own wrapping semantics.
    "RKV.wmask_toNat",
    "RKV.zx_id",
    "RKV.sx_id",
    "RKV.ivAdd_sound",
    "RKV.ivMul_sound",
    "RKV.ivConst_sound",
    "RKV.ivMeet_sound",
    "RKV.ivJoin_sound_left",
    "RKV.ivJoin_sound_right",
    "RKV.ivLtRefine_sound",
    "RKV.ivGep_sound",
    "RKV.ivOpd_sound",
    "RKV.Iv.holds_none",
    "RKV.toNat_lt",
    "RKV.Iv.subset_sound",
    "RKV.ofBool_holds",
    "RKV.evalCmp_holds",
    "RKV.transfer_sound",
    "RKV.checkStep_sound",
    "RKV.runStep_regs_of_not_assign",
    "RKV.runStep_sound",
    "RKV.runStepList_sound",
    "RKV.foldlM_eq_runStepList",
    "RKV.array_fold_eq",
    "RKV.block_steps_sound",
    "RKV.Env.holds_set",
    "RKV.all_of_mem",
    "RKV.writeBack_sound",
    "RKV.phi_pairs_sound",
    "RKV.runPhis_sound",
    "RKV.BufEnv.holds_at",
    "RKV.bufOpd_sound",
    "RKV.bufTransfer_sound",
    "RKV.checkAccess_sound",
    "RKV.EventsOk_push",
    "RKV.checkStepFull_imp_checkStep",
    "RKV.checkStepFull_events",
    "RKV.BufEnv.holds_set",
    "RKV.checkStepFull_buf",
    "RKV.Env.holds_at",
    "RKV.transfer_icmp",
    "RKV.Ctx.within_default",
    "RKV.bufOpd_exact",
    "RKV.writeBack_buf",
    "RKV.phi_pairs_buf",
    "RKV.runPhis_buf",
    "RKV.runStepList_full",
    "RKV.block_full",
    "RKV.runBlock_full",
    "RKV.runFuel_full",
    "RKV.checkInit_sound",
    "RKV.rangeSound",
    "RKV.runStepList_untouched",
    "RKV.runStep_size",
    "RKV.runStepList_size",
    "RKV.provesGuard_sound",
    "RKV.guard_bound",
    "RKV.Env.subset_sound",
    "RKV.refineEnv_size",
    "RKV.refineEnv_at",
    "RKV.refineEnv_holds",
    "RKV.writeBack_size",
    "RKV.runPhis_size",
    "RKV.runBlock_size",
    "RKV.guardOk_parts",
    "RKV.runBlock_at",
    "RKV.runFuel_at",
    "RKV.rangeSoundAt",
    # 0.15.0: the rest of the address arithmetic, each bound with its own
    # soundness theorem, plus the width side-condition as a check.
    "RKV.zx_le",
    "RKV.ivAnd_sound",
    "RKV.ivOr_sound",
    "RKV.ivShl_sound",
    "RKV.ivLshr_sound",
    "RKV.ivSub_sound",
    "RKV.ivMinMax_sound",
    "RKV.ivCast_sound",
    "RKV.envsWidthOk_sound",
    # Bounds that move with the launch's arguments, which is what a range
    # of launches needs. RKV/Spec/Linear.lean.
    "RKV.LinB.eval_ofNat",
    "RKV.LinB.eval_const_of_empty",
    "RKV.LinB.eval_step",
    "RKV.LinB.eval_pad",
    "RKV.LinB.le_sound",
    "RKV.LinB.eval_add",
    "RKV.LinB.eval_scale",
    "RKV.accessFits_sound",
    "RKV.accessFits_pos",
    "RKV.accessFits_last",
    # The walk that turns a guard against an argument into a byte offset
    # inside a buffer, for every argument value at once.
    "RKV.LinB.eval_single",
    "RKV.LinIv.holds_none",
    "RKV.LinEnv.at_past",
    "RKV.linOpd_sound",
    "RKV.linIv_zx",
    "RKV.guardBound_eval",
    "RKV.guard_refines",
    "RKV.gepBound_eval",
    "RKV.gepBound_sound",
    "RKV.guardedAccessFits_sound",
    "RKV.guardedAccessFits_last",
    # A guard that is not strict, which is how `i <= n` compiles, and
    # which a buffer sized by the argument does not admit.
    "RKV.guardBoundC_eval",
    "RKV.guardBoundLe_eval",
    "RKV.guard_refines_le",
    "RKV.guardedAccessFitsLe_sound",
    # A limit register needs only an upper bound.
    "RKV.guard_bound_le",
    # One environment per incoming edge, which is what lets a loop's back
    # edge carry the guard it passed.
    "RKV.Iv.subset_refl",
    "RKV.Env.subset_refl",
    "RKV.edgeEnv_subset",
    "RKV.phi_pairs_at",
    "RKV.runPhis_at",
    "RKV.runStep_cur",
    "RKV.runStepList_cur",
    # Reading a block's steps again under its own outgoing guard, which
    # is what bounds a loop-carried address.
    "RKV.rd_congr",
    "RKV.evalOp_congr",
    "RKV.Env.at_ge",
    "RKV.Env.at_eq_get",
    "RKV.Env.at_set_ne",
    "RKV.Env.at_set_self",
    "RKV.Env.holds_set_claim",
    "RKV.Iv.subset_trans",
    "RKV.Env.subset_trans",
    "RKV.Iv.subset_meet_left",
    "RKV.reDerive_subset",
    "RKV.reDerive_holds",
    # Alignment: what a value is a multiple of, which is the one fact an
    # interval cannot carry and a bound sometimes turns on.
    "RKV.ctz_dvd",
    "RKV.and_mod",
    "RKV.round_le",
    "RKV.mod_of_le",
    "RKV.zx_mod",
    "RKV.or_mod",
    "RKV.shl_mod",
    "RKV.evalOp_bin",
    "RKV.alignOpd_sound",
    "RKV.alignOf_sound",
    "RKV.ivRound_sound",
    "RKV.AlignEnv.holds_at",
    "RKV.AlignEnv.holds_set",
    "RKV.writeBack_align",
    "RKV.phi_pairs_align",
    "RKV.runPhis_align",
    "RKV.transferRaw_sound",
    "RKV.runStepList_append",
    "RKV.refineEnvs_holds",
    "RKV.growForced_sound",
    "RKV.forcedNz_sound",
    # P0-9: a graph's memory-copy nodes stay inside their buffers.
    "RKV.sideFits_sound",
    "RKV.sideFits_pos",
    "RKV.copyFits_sound",
    "RKV.copiesFit_sound",
    "RKV.eWait_zero",
    "RKV.ePending_after_zero",
    "RKV.eWait_none",
    "RKV.eMerge_le",
    "RKV.eBump_le_cap",
    "RKV.eMerge_pending",
    "RKV.ePending_init",
    "RKV.noEarlyOverwrite_settled",
    "RKV.noEarlyOverwrite_clean",
    # CLASS_A ends here. The suite patches this list to prove the audit can
    # fail, and anchors on this line: a name would move whenever a theorem
    # is added, and a patch that matches nothing fails open.
]

VERSION = "0.50.0"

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
                print(f"{ERROR}: building {rel} failed", file=sys.stderr)
                return 1
        # Progress goes to stderr. stdout carries the result, so that
        # `check --json` stays parseable when it has to build first.
        print(f"built {rel}", file=sys.stderr)
    return 0


# Every case needs these. The rest describe a launch, which only the
# per-input specs read.
_CASE_KEYS = ("case", "kernel", "spec")
_LAUNCH_KEYS = ("ir", "args", "launch", "values")


def load_case(path: pathlib.Path) -> dict:
    case = json.loads(path.read_text())
    for key in _CASE_KEYS:
        if key not in case:
            raise SystemExit(f"{ERROR}: case file has no {key!r}")
    # P0-5 answers for every launch, so a case that asks for it alone needs
    # no launch at all.
    if any(k in case.get("spec", {}) for k in ("p0_1", "p0_2", "p0_3",
                                               "p0_4", "p0_6",
                                               "p0_7")):
        for key in _LAUNCH_KEYS:
            if key not in case:
                raise SystemExit(f"{ERROR}: case file has no {key!r}")
    return case


def do_extract(case: dict, base: pathlib.Path) -> dict:
    ir_path = (base / case["ir"]) if not os.path.isabs(case["ir"]) \
        else pathlib.Path(case["ir"])
    if not ir_path.exists():
        raise SystemExit(f"{ERROR}: IR file not found: {ir_path}")
    text = ir_path.read_text()
    funcs = llir.parse_module(text)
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

    # A kernel that reads `blockDim` or `gridDim` loads it from the
    # implicit argument block. The six values are the launch's own, so
    # they are folded in here, where the launch is known.
    #
    # Two things stop that. A code object version other than the one whose
    # layout was measured, and a case that declares a family: its members
    # have different launches while the KIR is shared, so a folded
    # constant would be right for one member and wrong for the rest.
    dims = None
    cov = llir.code_object_version(text)
    layout = llir.layout_for(cov)
    launch = case.get("launch") or {}
    grid, block = launch.get("grid"), launch.get("block")
    if case.get("family"):
        dim_note = ("the case declares a family, whose members have "
                    "different launches while the KIR is shared")
    elif layout is None:
        dim_note = (f"the module declares code object version {cov}, and "
                    f"the launch block's layout was measured only for "
                    f"{', '.join(str(v) for v in sorted(llir.MEASURED_CODE_OBJECTS))}")
    elif not grid or not block:
        dim_note = "the case states no launch"
    else:
        dim_note = ""
        # Code object 400 reads the grid size in work items and divides
        # by the group size, so both forms are supplied and whichever
        # the layout names is the one used.
        dims = {"grid_x": grid[0], "grid_y": grid[1], "grid_z": grid[2],
                "block_x": block[0], "block_y": block[1],
                "block_z": block[2],
                "items_x": grid[0] * block[0],
                "items_y": grid[1] * block[1],
                "items_z": grid[2] * block[2]}
    implicit = llir.fold_implicit_args(fn, dims, layout)
    for r in implicit:
        if dim_note and "not available to fold in" in r["reason"]:
            r["reason"] = (f"this kernel reads an implicit argument, and "
                           f"{dim_note}")

    kir = slicer.build_kir(fn, names)
    # The implicit-argument refusal goes first, because it says which
    # value was wanted and why it is not available. The slicer's own sweep
    # refuses the same instruction as an unmodelled call, which is true
    # but says less.
    kir["refusals"] = implicit + list(kir.get("refusals") or [])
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


_AX = re.compile(
    r"'[^']*\.([A-Za-z0-9_]+)' depends on axioms: \[([^\]]*)\]", re.S)
_BRIEF = re.compile(r"^RKV (p0_\d+) (.*)$", re.M)

# The three axioms of Lean's own logic. They are sound and carry no runtime.
_STANDARD_AXIOMS = {"propext", "Classical.choice", "Quot.sound"}

# What `native_decide` adds. Lean 4.34 and earlier name it `Lean.ofReduceBool`.
# Lean 4.35 and later mint one axiom per theorem, named
# `<thm>._native.native_decide.ax_<n>_<n>`.
_NATIVE_AXIOM = re.compile(
    r"(^Lean\.ofReduceBool$|_native\.native_decide\.ax)")

SPEC_THEOREM = {
    "p0_3": "p0_3_coverage_exactly_once",
    "p0_1": "p0_1_accesses_in_bounds",
    "p0_2": "p0_2_barriers_agree",
    "p0_4": "p0_4_lds_race_free",
    "p0_5": "p0_5_waits_cover_uses",
    "p0_6": "p0_6_lane_write_safe",
    "p0_7": "p0_7_accesses_in_bounds_by_range",
    "p0_8": "p0_8_accesses_in_bounds_over_a_range",
    "p0_13": "p0_13_lds_read_after_write",
}
SPEC_TITLE = {
    "p0_3": "P0-3 output coverage exactly once",
    "p0_1": "P0-1 global accesses in bounds",
    "p0_2": "P0-2 barriers agree across a workgroup",
    "p0_4": "P0-4 LDS accesses are ordered by a barrier",
    "p0_13": "P0-13 an LDS byte is written before it is read",
    "p0_14": "P0-14 a graph's nodes are ordered by its edges",
    "p0_15": "P0-15 a direct-to-LDS load has landed before "
             "its data is touched",
    "p0_16": "P0-16 operations are ordered by streams and events",
    "p0_5": "P0-5 every use is covered by an s_waitcnt",
    "p0_6": "P0-6 no two lanes write one LDS byte at one instruction",
    "p0_7": "P0-7 in bounds for every work item of each launch",
    "p0_8": "P0-8 in bounds for every launch in a range",
    "p0_9": "P0-9 every memory-copy node stays inside its buffers",
    "p0_12": "P0-12 a matrix destination is not touched "
             "before its wait states pass",
    "p0_11": "P0-11 a named barrier is initialised before it "
             "is waited on",
    "p2_1": "P2-1 the writes to one element land in an order "
            "that does not matter",
    "p0_10": "P0-10 no register is overwritten while an export or GDS "
               "operation still has to read it",
}
_RANK = {PASS: 0, UNDECIDED: 1, FAIL: 2, ERROR: 3}

# Findings that say the analysis gave up, not that the kernel is wrong. The
# graph and the lattice are both finite, so a fixpoint that does not settle
# needs more rounds, not a bug report. Reporting one as FAIL would blame the
# kernel for the tool's budget.
# Findings the tool cannot turn into a fault. `notSettled` and `badBlock`
# are about the tool's own limits, not the kernel's. `laneConflict` is about
# reported only when the lanes were not proved to store one value. Reading
# a lane id is not the same as writing a different one, so it cannot be
# called a fault either.
_INCONCLUSIVE = ("notSettled", "badBlock", "laneConflict")

# What to do about each. Telling someone to raise `fuel` over a lane
# conflict would send them after the wrong thing: more fuel cannot decide it.
_INCONCLUSIVE_HINT = {
    "notSettled": "raise `fuel` in the case file and run again",
    "badBlock": "the graph names a block it does not hold; this is a tool "
                "fault, not a kernel fault",
    "laneConflict": "two lanes write one byte at one instruction, and the "
                    "lanes were not proved to store one value. Reading a "
                    "lane id is not the same as writing a different one, "
                    "so this is not called a fault. Read the site and "
                    "decide.",
}


def _finding_kind(brief: str, labels: list[str]) -> str:
    """The finding's own name, with any family member label taken off.

    A family brief reads `n=16: laneConflict ...`. Classifying on the first
    token would then see `n=16:` and miss that the finding is one the tool
    cannot decide, so a family would turn an UNDECIDED into a FAIL and blame
    a kernel for something it never judged. The labels are known here, so
    the prefix is removed by name rather than guessed at.
    """
    for label in labels:
        if brief.startswith(label + ": "):
            brief = brief[len(label) + 2:]
            break
    return brief.split(" ")[0]


def _classify_range(thm: str, ax: list[str] | None,
                    brief: str | None,
                    spec: str = "p0_7") -> tuple[str, list[str]]:
    """A range verdict, which is never a FAIL.

    The emitted theorem is conditional on the certificate checking, so the
    module compiles either way and the evaluator carries the verdict. A
    false means the analysis could not bound every access. That is the
    analysis declining, not a counterexample: a kernel this check cannot
    bound may still be correct, and P0-1 is the spec that runs it.
    """
    if ax is None:
        return ERROR, [f"no `#print axioms` line for {thm}"]
    if "sorryAx" in ax:
        return ERROR, ["the range theorem depends on sorryAx; "
                       "this is a tool fault"]
    extra = [a for a in ax if a not in _STANDARD_AXIOMS
             and not _NATIVE_AXIOM.search(a)]
    if extra:
        return ERROR, [f"unexpected axioms: {extra}"]
    if brief is None:
        return ERROR, ["the range certificate was not evaluated"]
    if brief != "ok":
        return UNDECIDED, [
            "the range analysis could not bound every access for the "
            + ("whole range" if spec == "p0_8" else "whole launch"),
            "a false here is the analysis declining, not a "
            "counterexample; P0-1 decides a single input"]
    if spec == "p0_8":
        return PASS, [
            "trust base: the Lean kernel proved the bound sufficient, "
            "and the evaluator read the comparison",
            "every bound moves with the launch's own argument, so this "
            "covers the whole range and not a list of its members"]
    return PASS, [
        "trust base: the evaluator decided the certificate, and the Lean "
        "kernel proved it sufficient",
        "covers every work item each launch admits, not one input"]


def _classify_spec(out: str, spec: str, briefs: dict[str, str],
                   axioms: dict[str, list[str]],
                   labels: list[str] | None = None) -> tuple[str, list[str]]:
    thm = SPEC_THEOREM[spec]
    ax = axioms.get(thm)
    brief = briefs.get(spec)
    notes: list[str] = []

    if spec in ("p0_7", "p0_8"):
        return _classify_range(thm, ax, brief, spec)

    if ax is None:
        return ERROR, [f"no `#print axioms` line for {thm}"]
    if "sorryAx" in ax:
        kind = _finding_kind(brief, labels or []) if brief else ""
        if kind in _INCONCLUSIVE:
            return UNDECIDED, [f"the analysis did not conclude: {brief}",
                               _INCONCLUSIVE_HINT[kind]]
        if brief is None:
            # Every `#eval` runs before any theorem, so a real
            # counterexample always prints a brief. No brief means the
            # module never got that far: the generated Lean is broken, and
            # that is this tool's fault, not the kernel's. Reporting it as
            # a FAIL would blame a kernel for a bug in the emitter, which
            # has happened: a stray brace in a family literal made a correct
            # kernel read as FAIL with no counterexample.
            return ERROR, ["the generated module did not evaluate, so "
                           "nothing was decided; run with --verbose to see "
                           "Lean's output. This is a tool fault."]
        if brief != "ok":
            notes.append(f"counterexample: {brief}")
        return FAIL, notes + ["proof term depends on sorryAx"]

    native = [a for a in ax if _NATIVE_AXIOM.search(a)]
    extra = [a for a in ax if a not in _STANDARD_AXIOMS and a not in native]
    if extra:
        return ERROR, [f"unexpected axioms: {extra}"]
    if brief is None:
        return ERROR, ["the proof passed but nothing was evaluated"]
    if brief != "ok":
        return ERROR, [f"the proof passed but the evaluator reported "
                       f"{brief}; the two disagree"]
    notes.append(f"trust base: native_decide ({native[0]})" if native
                 else "trust base: the Lean kernel only")
    notes.append("eval cross-check: ok")
    return PASS, notes


def _classify(r: subprocess.CompletedProcess,
              specs: list[str],
              labels: list[str] | None = None) -> dict[str, dict]:
    out = r.stdout + r.stderr
    briefs = {m.group(1): m.group(2).strip() for m in _BRIEF.finditer(out)}
    axioms = {}
    for m in _AX.finditer(out):
        axioms[m.group(1)] = [a.strip() for a in
                              m.group(2).replace("\n", " ").split(",")
                              if a.strip()]
    result = {}
    for spec in specs:
        v, notes = _classify_spec(out, spec, briefs, axioms, labels)
        result[spec] = {"verdict": v, "notes": notes,
                        "title": SPEC_TITLE[spec]}
    return result


def _check_ir(case: dict, case_path: pathlib.Path, args,
              report: dict, wanted: list[str]) -> dict[str, dict]:
    """The four per-input specs, read from the kernel's LLVM IR."""
    def all_undecided(note: str) -> dict[str, dict]:
        return {w: {"verdict": UNDECIDED, "title": SPEC_TITLE[w],
                    "notes": [note]} for w in wanted}

    kir = do_extract(case, ROOT)
    report["sites"] = len(kir["sites"])
    report["blocks"] = len(kir["blocks"])
    report["refusals"] = kir["refusals"]

    if kir["refusals"]:
        return all_undecided("the slicer refused this kernel; "
                             "nothing was proved")
    if not kir["sites"]:
        return all_undecided("the kernel has no global store to check")

    # A refused load address blocks the bounds spec only. The coverage spec
    # never looks at a load, so it still runs.
    blocked: dict[str, dict] = {}
    if "p0_13" in wanted and kir.get("lds_refusals"):
        blocked["p0_13"] = {
            "verdict": UNDECIDED, "title": SPEC_TITLE["p0_13"],
            "notes": ["the slicer refused an LDS address; nothing was "
                      "proved"]}
        wanted = [w for w in wanted if w != "p0_13"]
    if "p0_4" in wanted and kir.get("lds_refusals"):
        blocked["p0_4"] = {
            "verdict": UNDECIDED, "title": SPEC_TITLE["p0_4"],
            "notes": [f"the slicer refused "
                      f"{len(kir['lds_refusals'])} LDS address(es): "
                      f"{kir['lds_refusals'][0]['reason']}"]}
        wanted = [w for w in wanted if w != "p0_4"]
    if "p0_1" in wanted and kir.get("load_refusals"):
        blocked["p0_1"] = {
            "verdict": UNDECIDED, "title": SPEC_TITLE["p0_1"],
            "notes": [f"the slicer refused {len(kir['load_refusals'])} "
                      f"load address(es): "
                      f"{kir['load_refusals'][0]['reason']}"]}
        wanted = [w for w in wanted if w != "p0_1"]
    if not wanted:
        return blocked

    gen = pathlib.Path(args.gen or (case_path.parent / "Case.lean"))
    # One spec refusing must not take the others down with it. When the
    # error names the spec it is about, drop that one and emit the rest:
    # before this, a P0-7 refusal reported every spec as UNDECIDED, which
    # hid a P0-1 counterexample behind an analysis that merely declined.
    while True:
        try:
            gen.write_text(emit_lean.emit(kir, case, module=args.module,
                                          specs=wanted))
            break
        except emit_lean.EmitError as e:
            v = UNDECIDED if "refused" in str(e) else ERROR
            named = re.search(r"spec (p0_\d)", str(e))
            if named and named.group(1) in wanted and len(wanted) > 1:
                one = named.group(1)
                blocked[one] = {"verdict": v, "title": SPEC_TITLE[one],
                                "notes": [str(e)]}
                wanted = [w for w in wanted if w != one]
                continue
            out = {w: {"verdict": v, "title": SPEC_TITLE[w],
                       "notes": [str(e)]} for w in wanted}
            out.update(blocked)
            return out
    report["generated"] = str(gen.relative_to(ROOT)) \
        if gen.is_relative_to(ROOT) else str(gen)

    try:
        r = _run_lean(gen.resolve(), None, LEAN_DIR, args.timeout)
    except subprocess.TimeoutExpired:
        out = {w: {"verdict": ERROR, "title": SPEC_TITLE[w],
                   "notes": [f"lean timed out after {args.timeout}s"]}
               for w in wanted}
        out.update(blocked)
        return out

    if args.verbose:
        report["lean_output"] = (r.stdout + r.stderr).strip()
    labels = ([m["label"] for m in family.expand(case)]
              if case.get("family") else [])
    per = _classify(r, wanted, labels)
    per.update(blocked)
    # A family verdict covers the launches it names and no others. Say how
    # many, so a PASS cannot be read as a statement about a range.
    if labels:
        shown = ", ".join(labels[:8])
        if len(labels) > 8:
            shown += f", and {len(labels) - 8} more"
        rng = (case.get("family") or {}).get("range")
        for name, spec in per.items():
            if name == "p0_8" and rng:
                # P0-8's whole point is that it does NOT enumerate. Its
                # bounds move with the argument, so one statement covers
                # the range. Telling it the launch list would contradict
                # the verdict rather than qualify it.
                vary = (case.get("family") or {}).get("vary")
                if spec["verdict"] == PASS:
                    spec["notes"].append(
                        f"covered every launch with {vary} in "
                        f"{rng[0]} .. {rng[1]}, as one statement")
                    spec["notes"].append(
                        "nothing is claimed outside that range, nor for "
                        "any other argument")
                else:
                    # It declined, so it covered nothing. Name the range
                    # it was asked about, not one it answered for.
                    spec["notes"].append(
                        f"asked about every launch with {vary} in "
                        f"{rng[0]} .. {rng[1]}; no launch is covered")
                continue
            spec["notes"].append(
                f"covered {len(labels)} launches: {shown}")
            spec["notes"].append(
                "a declared set, not a range: nothing is claimed for a "
                "launch outside it")
    return per


def _check_isa(case: dict, case_path: pathlib.Path, args,
               report: dict) -> dict[str, dict]:
    """Spec P0-5, read from the kernel's ISA.

    `s_waitcnt` is not in the LLVM IR: the backend inserts it later. So this
    spec reads the assembly the same compiler emits one stage on. Its answer
    does not depend on the launch or the argument values.
    """
    title = SPEC_TITLE["p0_5"]

    def one(verdict: str, note: str) -> dict[str, dict]:
        return {"p0_5": {"verdict": verdict, "title": title,
                         "notes": [note]}}

    rel = case.get("isa")
    if not rel:
        return one(UNDECIDED, "the case names no `isa` file, so there is "
                              "no s_waitcnt to read")
    path = ROOT / rel
    if not path.exists():
        return one(ERROR, f"no such ISA file: {rel}")

    wir = isa.wir_from_text(path.read_text(), case["kernel"])
    report["isa_blocks"] = len(wir["blocks"])
    report["isa_waits"] = wir["n_wait"]
    report["isa_refusals"] = wir["refusals"]
    if wir["refusals"]:
        return one(UNDECIDED, "the ISA parser refused: "
                              f"{wir['refusals'][0]['reason']}")

    opts = case["spec"].get("p0_5") or {}
    fuel = int(opts.get("fuel", 200)) if isinstance(opts, dict) else 200
    gen = case_path.parent / "Wait.lean"
    try:
        gen.write_text(emit_lean.emit_wir(wir, module=args.module + "Wait",
                                          fuel=fuel))
    except emit_lean.EmitError as e:
        return one(UNDECIDED, str(e))
    report["generated_isa"] = str(gen.relative_to(ROOT)) \
        if gen.is_relative_to(ROOT) else str(gen)

    try:
        r = _run_lean(gen.resolve(), None, LEAN_DIR, args.timeout)
    except subprocess.TimeoutExpired:
        return one(ERROR, f"lean timed out after {args.timeout}s")
    if args.verbose:
        report["lean_output_isa"] = (r.stdout + r.stderr).strip()
    return _classify(r, ["p0_5"])


def cmd_check(args) -> int:
    case_path = pathlib.Path(args.case)
    case = load_case(case_path)
    ir_wanted = [k for k in ("p0_3", "p0_1", "p0_2", "p0_4",
                            "p0_6", "p0_7", "p0_8", "p0_13")
                 if k in case["spec"]]
    isa_wanted = "p0_5" in case["spec"]
    if not ir_wanted and not isa_wanted:
        print(f"{ERROR}: the case file requests no known spec",
              file=sys.stderr)
        return 1
    order = ir_wanted + (["p0_5"] if isa_wanted else [])
    report: dict[str, object] = {"case": case["case"],
                                 "kernel": case["kernel"],
                                 "target": case.get("target", ""),
                                 "spec": ", ".join(SPEC_TITLE[w]
                                                   for w in order)}

    if cmd_build(args) != 0:
        report["verdict"] = ERROR
        report["notes"] = ["the Lean library did not build"]
        return _finish(report, args)

    per: dict[str, dict] = {}
    if ir_wanted:
        per.update(_check_ir(case, case_path, args, report, ir_wanted))
    if isa_wanted:
        per.update(_check_isa(case, case_path, args, report))

    # A machine reader needs the launches by name, not only the count.
    if case.get("family"):
        report["family"] = [m["label"] for m in family.expand(case)]
    report["specs"] = {k: per[k] for k in order if k in per}
    report["verdict"] = max((v["verdict"] for v in per.values()),
                            key=lambda x: _RANK[x])
    report["notes"] = [f"{k}: {n}" for k in order if k in per
                       for n in per[k]["notes"]]
    return _finish(report, args)


def cmd_audit(args) -> int:
    """Print the axioms each hand-written theorem depends on.

    Every verdict this tool gives is decided by `native_decide`, which trusts
    a compiler chain outside Lean. The theorems in `RKV/WirProofs.lean` are
    the other kind: they establish the properties the wait analysis rests on,
    and they are proved in the Lean kernel. This command fails if any of them
    has picked up `native_decide` or `sorryAx`.
    """
    if cmd_build(args) != 0:
        print(f"{ERROR}: the Lean library did not build", file=sys.stderr)
        return 1
    lines = ["import RKV.WirProofs", "import RKV.Spec.Range",
             "import RKV.Spec.Linear", "import RKV.Spec.Copy",
             "import RKV.Spec.Expcnt", "import RKV.Spec.Determinism",
             "import RKV.Spec.NamedBarrier",
             "import RKV.Spec.Mfma",
             "import RKV.Spec.Init",
             "import RKV.Spec.Order",
             "import RKV.Spec.Landing",
             "import RKV.Spec.Stream",
             "import RKV.Spec.Footprint"]
    lines += [f"#print axioms {t}" for t in CLASS_A]
    body = "\n".join(lines) + "\n"
    gen = BUILD_DIR / "Audit.lean"
    gen.write_text(body)
    try:
        r = _run_lean(gen.resolve(), None, LEAN_DIR, args.timeout)
    except subprocess.TimeoutExpired:
        print(f"{ERROR}: lean timed out after {args.timeout}s",
              file=sys.stderr)
        return 1
    out = r.stdout + r.stderr
    axioms = {m.group(1): [a.strip() for a in
                           m.group(2).replace("\n", " ").split(",")
                           if a.strip()]
              for m in _AX.finditer(out)}
    failed, broken = 0, 0
    rows = []
    for t in CLASS_A:
        # `_AX` captures a theorem's last name component, not its full path.
        ax = axioms.get(t.split(".")[-1])
        if ax is None:
            # `#print axioms` says nothing of a theorem that needs none.
            if f"'{t}' does not depend on any axioms" in out:
                rows.append((t, PASS, "none"))
                continue
            rows.append((t, ERROR, "no `#print axioms` line"))
            broken += 1
            continue
        extra = [a for a in ax if a not in _STANDARD_AXIOMS]
        if extra:
            rows.append((t, FAIL, ", ".join(extra)))
            failed += 1
        else:
            rows.append((t, PASS, ", ".join(sorted(ax))))
    width = max(len(t) for t, _, _ in rows)
    for t, verdict, note in rows:
        print(f"  {t:{width}}  {verdict:5}  {note}")
    print()
    if broken:
        print(f"{ERROR}: {broken} theorem(s) printed no axiom line; the "
              f"audit could not read them")
        return 1
    if failed:
        print(f"{FAIL}: {failed} hand-written theorem(s) depend on more "
              f"than Lean's own axioms")
        return 1
    print(f"{PASS}: {len(rows)} hand-written theorems, no axiom beyond "
          f"Lean's own")
    return 0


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
        for name, v in (report.get("specs") or {}).items():
            print(f"  {name:5} {v['verdict']:9} {v['title']}")
            for n in v["notes"]:
                print(f"        - {n}")
        if not report.get("specs"):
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


_INT_WIDTH = {"i1": 1, "i8": 1, "i16": 2, "i32": 4, "i64": 8,
              "float": 4, "double": 8, "half": 2}


def _signature_of(fn) -> list[str]:
    """One RKV_SIG term per kernel argument, taken from the IR."""
    out = []
    for prm in fn.params:
        if prm.ty == "ptr":
            out.append("p")
            continue
        w = _INT_WIDTH.get(prm.ty)
        if w is None:
            raise ValueError(
                f"argument {prm.idx} has type {prm.ty!r}, whose width this "
                f"tool does not know; it will not guess")
        out.append(f"i{w}")
    return out


def _load_kernel(ir: str, kernel: str | None):
    sys.path.insert(0, str(ROOT / "frontend"))
    import llir                                            # noqa: E402
    mod = llir.parse_module(pathlib.Path(ir).read_text())
    if kernel is None:
        if len(mod) != 1:
            raise ValueError(
                f"the IR holds {len(mod)} kernels; name one with --kernel: "
                f"{sorted(mod)}")
        kernel = next(iter(mod))
    if kernel not in mod:
        raise ValueError(
            f"the IR holds no kernel named {kernel!r}; it holds {sorted(mod)}")
    return kernel, mod[kernel]


def cmd_signature(args) -> int:
    """Print the RKV_SIG the capture library needs for this kernel."""
    try:
        name, fn = _load_kernel(args.ir, args.kernel)
        sig = _signature_of(fn)
    except ValueError as e:
        print(f"{ERROR}: {e}", file=sys.stderr)
        return 1
    if args.export:
        print(f"RKV_SIG={','.join(sig)}")
    else:
        print(",".join(sig))
    return 0


def cmd_capture(args) -> int:
    """Turn a captured launch into a draft case file."""
    records = []
    with open(args.trace) as f:
        for n, line in enumerate(f, 1):
            line = line.strip()
            if not line:
                continue
            try:
                records.append(json.loads(line))
            except json.JSONDecodeError as e:
                print(f"{ERROR}: trace line {n} is not JSON: {e}")
                return 1

    launches = [r for r in records if r.get("record") == "launch"]
    if not launches:
        print(f"{ERROR}: the trace holds no matching launch")
        return 1
    if args.launch >= len(launches):
        print(f"{ERROR}: the trace holds {len(launches)} matching launch(es); "
              f"--launch {args.launch} is past the end")
        return 1
    rec = launches[args.launch]

    # A graph node's parameters say what MAY run. The handles say what did.
    # A node records the graph it was added to, hipGraphInstantiate records
    # which graph an executable graph came from, and hipGraphLaunch records
    # which executable graph ran, so the three join into a per-run answer.
    links = [r for r in records if r.get("record") == "graph"]
    if links and ("graph" in rec or "exec" in rec):
        from_graph = {r["exec"]: r["graph"] for r in links
                      if r.get("entry", "").startswith("hipGraphInstantiate")
                      and "exec" in r and "graph" in r}
        runs = [r["exec"] for r in links
                if r.get("entry") == "hipGraphLaunch" and "exec" in r]
        if "graph" in rec:
            mine = [e for e in runs if from_graph.get(e) == rec["graph"]]
            print(f"graph    : node of graph {rec['graph']}, "
                  f"run {len(mine)} time(s)")
        else:
            # Set on the executable graph itself, so it needs no instantiate
            # record to be tied to a run.
            mine = [e for e in runs if e == rec["exec"]]
            print(f"graph    : set on executable graph {rec['exec']}, "
                  f"run {len(mine)} time(s)")
        if not mine:
            print("           these parameters were built but never run")

    if "refused" in rec:
        print(f"{UNDECIDED}: the capture refused this launch: "
              f"{rec['refused']}")
        return 1

    try:
        name, fn = _load_kernel(args.ir, args.kernel)
    except ValueError as e:
        print(f"{ERROR}: {e}")
        return 1

    captured = rec.get("args", [])
    if len(captured) != len(fn.params):
        print(f"{ERROR}: the launch passed {len(captured)} argument(s) but "
              f"the IR kernel takes {len(fn.params)}")
        return 1

    names = args.names.split(",") if args.names else \
        [f"arg{i}" for i in range(len(captured))]
    if len(names) != len(captured):
        print(f"{ERROR}: --names gave {len(names)} name(s) for "
              f"{len(captured)} argument(s)")
        return 1

    values: dict[str, int] = {}
    buffers: dict[str, dict] = {}
    notes: list[str] = []
    for nm, p, a in zip(names, fn.params, captured):
        if "refused" in a:
            notes.append(f"argument {nm}: {a['refused']}")
            continue
        if p.ty == "ptr":
            if "bytes" not in a:
                notes.append(f"argument {nm}: {a.get('refused', 'no size')}")
                continue
            buffers[nm] = {"bytes": int(a["bytes"])}
            if a.get("alloc_offset"):
                buffers[nm]["captured_offset"] = int(a["alloc_offset"])
        else:
            values[nm] = int(a["value"])

    case = {
        "case": f"captured-{name}-{args.launch}",
        "kernel": name,
        "target": args.target,
        "ir": args.ir,
        "captured": {"trace": str(args.trace), "launch": args.launch,
                     "entry": rec.get("entry", "hipLaunchKernel"),
                     "symbol": rec.get("symbol"),
                     "shared_bytes": rec.get("shared")},
        "args": names,
        "launch": {"grid": rec["grid"], "block": rec["block"]},
        "values": values,
        "buffers": buffers,
        "spec": {
            "p0_1": {},
            "p0_2": {},
            "p0_4": {"wave_size": args.wave_size, "max_epochs": 16},
        },
    }
    if notes:
        case["capture_notes"] = notes
    if args.isa:
        # P0-5 reads the assembly and uses nothing from the launch, so a
        # captured case can always ask for it.
        case["isa"] = args.isa
        case["spec"]["p0_5"] = {
            "fuel": 200,
            "note": "no register is read before a wait covers the load "
                    "that fills it, on any path"}

    # P0-3 needs the output region, and no launch states it. Leave a stub
    # rather than guess, which is what the whole tool does elsewhere.
    case["spec_todo_p0_3"] = {
        "buffer": names[0], "base": 0, "elem_bytes": 4, "count": 0,
        "note": "fill this in and rename the key to p0_3",
    }

    out = pathlib.Path(args.out)
    out.write_text(json.dumps(case, indent=2) + "\n")
    print(f"wrote {out}")
    print(f"  kernel  : {name}")
    print(f"  launch  : grid {rec['grid']}  block {rec['block']}")
    print(f"  buffers : {len(buffers)} sized, {len(values)} value(s)")
    for n in notes:
        print(f"  note    : {n}")
    print("  P0-3 needs the output region. Fill in `spec_todo_p0_3` and "
          "rename the key to `p0_3`.")
    return 0


def cmd_mfma(args: argparse.Namespace) -> int:
    """P0-12: a matrix destination is not touched before its wait states."""
    root = pathlib.Path(__file__).resolve().parent
    sys.path.insert(0, str(root))
    from frontend import mfma as mf
    from frontend.isa import IsaRefusal

    text = pathlib.Path(args.isa).read_text()
    try:
        w = mf.mwir_from_text(text, args.kernel)
    except IsaRefusal as exc:
        print(f"{UNDECIDED}: {exc.reason}")
        return 0

    if w["refusals"]:
        print(f"{UNDECIDED}: the frontend refused "
              f"{len(w['refusals'])} instruction(s)")
        for r in w["refusals"][:4]:
            print(f"  - {r['reason']}")
            print(f"    at: {r['where'].strip()}")
        print("  Every wait-state count here was measured. A gap nobody "
              "measured is")
        print("  one this spec will not assume.")
        return 0

    def steps_of(b):
        out = []
        for st in b["steps"]:
            if st["k"] == "mfma":
                out.append(".mfma #[%s] #[%s] %d %d"
                           % (", ".join(str(x) for x in st["defs"]),
                              ", ".join(str(x) for x in st["uses"]),
                              st["need"], st["site"]))
            elif st["k"] == "gap":
                out.append(".gap %d %d" % (st["n"], st["site"]))
            elif st["k"] == "other":
                out.append(".other #[%s] #[%s] %d"
                           % (", ".join(str(x) for x in st["defs"]),
                              ", ".join(str(x) for x in st["uses"]),
                              st["site"]))
            else:
                out.append(".leave %d" % st["site"])
        return out

    blocks = ["{ steps := #[%s] }" % ", ".join(steps_of(b))
              for b in w["blocks"]]
    mod = ["import RKV.Spec.Mfma", "open RKV.Mfma", "",
           "def rkvMwir : MWir :=",
           "  { nregs := %d," % w["nregs"],
           "    sites := #[%s],"
           % ", ".join(json.dumps(x) for x in w["sites"]),
           "    regs := #[%s],"
           % ", ".join(json.dumps(x) for x in w["regs"]),
           "    blocks := #[%s] }"
           % ",\n              ".join(blocks), "",
           "-- The verdict, and what it rests on.",
           "#eval mfmaBriefOf (mfmaOk? rkvMwir)",
           "#eval mfmaCount rkvMwir", ""]

    with tempfile.TemporaryDirectory() as td:
        gen = pathlib.Path(td) / "Mf.lean"
        gen.write_text("\n".join(mod))
        env = dict(os.environ)
        env["LEAN_PATH"] = str(BUILD_DIR)
        out = subprocess.run(["lean", str(gen)], cwd=root / "lean",
                             capture_output=True, text=True, env=env)
    if out.returncode != 0:
        print(f"{ERROR}: Lean did not accept the contract")
        print(out.stdout[-900:] or out.stderr[-900:])
        return 1

    lines = [l.strip() for l in out.stdout.splitlines() if l.strip()]
    if len(lines) < 2:
        print(f"{ERROR}: Lean printed no verdict")
        print(out.stdout[-600:])
        return 1
    brief = lines[0].strip('"')
    if brief == "ok":
        print(f"{PASS}: P0-12 over {lines[1]} matrix instruction(s) on "
              f"{w['target']}")
        print("  Every destination had its measured wait states before "
              "anything")
        print("  read or wrote it.")
        return 0
    import re as _re
    m = _re.search(r"register (\d+)", brief)
    reg = (w["regs"][int(m.group(1))]
           if m and int(m.group(1)) < len(w["regs"]) else "?")
    m2 = _re.search(r"site (\d+)", brief)
    where = (w["sites"][int(m2.group(1))]
             if m2 and int(m2.group(1)) < len(w["sites"]) else "?")
    if "still counting" in brief:
        print(f"{UNDECIDED}: P0-12, {reg} is still counting down when its "
              "block ends")
        print(f"  at: {where}")
        print("  A later block may supply the gap, and this model does not "
              "follow")
        print("  the path, so this is undecided rather than a fault.")
        return 0
    print(f"{FAIL}: P0-12, {reg} is touched before its wait states have "
          "passed")
    print(f"  at: {where}")
    print("  A matrix instruction writes its accumulator over many cycles, "
          "and a")
    print("  register dependency does not make the hardware wait.")
    return 0


def cmd_namedbarrier(args: argparse.Namespace) -> int:
    """P0-11: a named barrier is initialised before it is waited on.

    A wait on a barrier nothing set up does not return, and a workgroup that
    signals and then ends leaves the others blocked. Neither shows up as a
    wrong answer: the kernel stops.
    """
    root = pathlib.Path(__file__).resolve().parent
    sys.path.insert(0, str(root))
    from frontend import namedbarrier as nb
    from frontend.isa import IsaRefusal

    text = pathlib.Path(args.isa).read_text()
    try:
        w = nb.bwir_from_text(text, args.kernel)
    except IsaRefusal as exc:
        print(f"{UNDECIDED}: {exc.reason}")
        return 0

    if w["refusals"]:
        print(f"{UNDECIDED}: the frontend refused "
              f"{len(w['refusals'])} instruction(s)")
        for r in w["refusals"][:5]:
            print(f"  - {r['reason']}")
            print(f"    at: {r['where'].strip()}")
        print("  A barrier id this model cannot read is one it cannot "
              "match, so")
        print("  this spec refuses rather than guess which barrier was "
              "meant.")
        return 0

    def steps_of(b):
        out = []
        for st in b["steps"]:
            if st["k"] == "binit":
                out.append(".binit %d %d %d"
                           % (st["id"], st["count"], st["site"]))
            elif st["k"] == "bsignal":
                out.append(".bsignal %d %d" % (st["id"], st["site"]))
            elif st["k"] == "bwait":
                out.append(".bwait %d %d" % (st["id"], st["site"]))
            else:
                out.append(".bend %d" % st["site"])
        return out

    blocks = []
    for b in w["blocks"]:
        blocks.append(
            "{ steps := #[%s], succs := #[%s], preds := #[%s] }"
            % (", ".join(steps_of(b)),
               ", ".join(str(x) for x in b["succs"]),
               ", ".join(str(x) for x in b["preds"])))

    mod = ["import RKV.Spec.NamedBarrier", "open RKV.NamedBarrier", "",
           "def rkvBwir : BWir :=",
           "  { nbar := %d, entry := %d," % (w["nbar"], w["entry"]),
           "    sites := #[%s],"
           % ", ".join(json.dumps(x) for x in w["sites"]),
           "    blocks := #[%s] }"
           % ",\n              ".join(blocks), "",
           "-- The verdict, and what it rests on.",
           f"#eval barrierBriefOf (namedBarriersOk? rkvBwir {args.fuel})",
           "#eval barrierSteps rkvBwir", ""]

    with tempfile.TemporaryDirectory() as td:
        gen = pathlib.Path(td) / "Nb.lean"
        gen.write_text("\n".join(mod))
        env = dict(os.environ)
        env["LEAN_PATH"] = str(BUILD_DIR)
        out = subprocess.run(["lean", str(gen)], cwd=root / "lean",
                             capture_output=True, text=True, env=env)
    if out.returncode != 0:
        print(f"{ERROR}: Lean did not accept the contract")
        print(out.stdout[-900:] or out.stderr[-900:])
        return 1

    lines = [l.strip() for l in out.stdout.splitlines() if l.strip()]
    if len(lines) < 2:
        print(f"{ERROR}: Lean printed no verdict")
        print(out.stdout[-600:])
        return 1
    brief = lines[0].strip('"')
    steps = lines[1]
    if brief == "ok":
        print(f"{PASS}: P0-11 over {steps} barrier step(s), "
              f"barrier id(s) {', '.join(str(i) for i in w['ids'])}")
        print("  Every wait is on a barrier set up first on every path, and")
        print("  no path ends owing one.")
        return 0
    print(f"{FAIL}: P0-11, {brief}")
    # Name the instruction, so the report points at the assembly.
    import re as _re
    m = _re.search(r"site (\d+)", brief)
    if m:
        idx = int(m.group(1))
        if idx < len(w["sites"]):
            print(f"  at: {w['sites'][idx]}")
    print("  A wait that nothing can release does not return. The kernel "
          "stops,")
    print("  so this never shows up as a wrong answer.")
    return 0


def cmd_determinism(args: argparse.Namespace) -> int:
    """P2-1: the writes to one element land in an order that does not matter.

    This is opt-in. A kernel that adds floating-point values atomically does
    so on purpose most of the time, so a fault here is a statement about
    determinism, not about correctness, and it changes no P0 verdict.
    """
    root = pathlib.Path(__file__).resolve().parent
    sys.path.insert(0, str(root))
    from frontend import determinism as det
    from frontend.isa import IsaRefusal

    text = pathlib.Path(args.isa).read_text()
    try:
        w = det.dwir_from_text(text, args.kernel)
    except IsaRefusal as exc:
        print(f"{UNDECIDED}: {exc.reason}")
        return 0

    # No wait-counter family is needed here. Which reductions commute is a
    # property of the operations, not of the chip's counters, so a target
    # P0-5 refuses still gets a P2-1 verdict.

    # Every workgroup runs this code, so an instruction that writes an
    # element is a write from every workgroup. Two is enough to show a
    # conflict between workgroups, and the model needs no more.
    order = sorted(w["elems"])
    elems = []
    for addr in order:
        ws = w["elems"][addr]
        parts = []
        for wg in (0, 1):
            for i, one in enumerate(ws):
                if one["cls"] == "free":
                    cls = f"DClass.free DOp.{one['key']}"
                elif one["cls"] == "sensitive":
                    cls = "DClass.sensitive"
                else:
                    cls = "DClass.unknown"
                parts.append(
                    "{ elem := %d, wg := %d, cls := %s, site := %d }"
                    % (order.index(addr), wg, cls, i))
        elems.append("#[%s]" % ", ".join(parts))

    mod = ["import RKV.Spec.Determinism", "open RKV.Determinism", "",
           "def rkvElems : Array (Array DWrite) :=",
           "  #[%s]" % ",\n    ".join(elems), "",
           "-- The verdict, and what it rests on.",
           "#eval brief rkvElems",
           "#eval firstFault rkvElems",
           "#eval firstUndecided rkvElems",
           "#eval conflictCount rkvElems", ""]

    with tempfile.TemporaryDirectory() as td:
        gen = pathlib.Path(td) / "Det.lean"
        gen.write_text("\n".join(mod))
        env = dict(os.environ)
        env["LEAN_PATH"] = str(BUILD_DIR)
        out = subprocess.run(["lean", str(gen)], cwd=root / "lean",
                             capture_output=True, text=True, env=env)
    if out.returncode != 0:
        print(f"{ERROR}: Lean did not accept the contract")
        print(out.stdout[-900:] or out.stderr[-900:])
        return 1

    lines = [l.strip() for l in out.stdout.splitlines() if l.strip()]
    if len(lines) < 4:
        print(f"{ERROR}: Lean printed no verdict")
        print(out.stdout[-600:])
        return 1
    verdict = lines[0].strip('"')
    fault = lines[1]
    undec = lines[2]
    nconf = lines[3]

    def named(raw: str) -> str:
        # `some 3` names the element; `none` means there was none.
        if raw.startswith("some"):
            idx = int(raw.split()[-1])
            return order[idx] if idx < len(order) else raw
        return ""

    if verdict == "fault":
        addr = named(fault)
        print(f"{FAIL}: P2-1, element {addr} gets writes that do not commute, "
              "from workgroups nothing orders")
        for one in w["elems"].get(addr, []):
            print(f"  - {one['cls']}: {one['text']}")
        print("  Two workgroups share no barrier in this model, so both "
              "orders happen.")
        print("  A kernel that means to do this declares it; see "
              "docs/specs.md.")
        return 0
    if verdict == "undecided":
        addr = named(undec)
        print(f"{UNDECIDED}: P2-1, element {addr} has writes this model "
              "cannot order")
        for one in w["elems"].get(addr, []):
            print(f"  - {one['cls']}: {one['text']}")
        print("  A class this model could not read, or a conflict inside one "
              "workgroup")
        print("  that a barrier may already order, leaves this undecided.")
        return 0
    print(f"{PASS}: P2-1 over {len(order)} element(s), "
          f"{nconf} with writes that do not commute")
    print("  Every write to an element either stands alone or commutes with "
          "the rest.")
    return 0


def cmd_expcnt(args: argparse.Namespace) -> int:
    """P0-10: no register is overwritten while an export or GDS operation
    still has to read it.

    This is the hazard `expcnt` guards, and it is not the one P0-5 asks
    about. P0-5 asks whether a register is read before the load filling it
    has landed. This asks whether a register is written while something
    still has to read it.

    Deciding it needs to know which register each instruction writes, and a
    guess there reports a fault that is not one. So the frontend refuses
    every instruction whose write set it cannot name exactly, and a kernel
    with one refusal gets no verdict.
    """
    root = pathlib.Path(__file__).resolve().parent
    sys.path.insert(0, str(root / "frontend"))
    import expcnt as efront                       # noqa: E402

    text = pathlib.Path(args.isa).read_text()
    try:
        w = efront.ewir_from_text(text, args.kernel)
    except Exception as e:
        print(f"{UNDECIDED}: {e}")
        return 0

    if w["refusals"]:
        print(f"{UNDECIDED}: the frontend refused "
              f"{len(w['refusals'])} instruction(s)")
        for r in w["refusals"][:5]:
            print(f"  - {r['reason']}")
            print(f"    at: {r['where'].strip()}")
        print("  A guess at which register an instruction writes reports a "
              "fault")
        print("  that is not one, so this spec refuses rather than guess.")
        return 0

    def steps_of(b):
        out = []
        for st in b["steps"]:
            if st["k"] == "source":
                out.append(".source #[%s] %d"
                           % (", ".join(str(u) for u in st["uses"]),
                              st["site"]))
            elif st["k"] == "write":
                out.append(".write #[%s] %d"
                           % (", ".join(str(d) for d in st["defs"]),
                              st["site"]))
            else:
                n = ("none" if st["n"] is None else f"(some {st['n']})")
                out.append(f".ewait {n} {st['site']}")
        return out

    blocks = []
    for b in w["blocks"]:
        blocks.append(
            "{ steps := #[%s], succs := #[%s], preds := #[%s] }"
            % (", ".join(steps_of(b)),
               ", ".join(str(x) for x in b["succs"]),
               ", ".join(str(x) for x in b["preds"])))

    mod = ["import RKV.Spec.Expcnt", "open RKV", "",
           "def rkvEwir : EWir :=",
           "  { nregs := %d, entry := %d," % (w["nregs"], w["entry"]),
           "    sites := #[%s],"
           % ", ".join(json.dumps(x) for x in w["sites"]),
           "    regs := #[%s],"
           % ", ".join(json.dumps(x) for x in w["regs"]),
           "    blocks := #[%s] }"
           % ",\n              ".join(blocks), "",
           "-- The verdict, and what it rests on.",
           f"#eval noEarlyOverwrite rkvEwir {args.fuel}",
           f"#eval expBriefOf (expcntSafe? rkvEwir {args.fuel})",
           "#eval writeCount rkvEwir", ""]

    with tempfile.TemporaryDirectory() as td:
        gen = pathlib.Path(td) / "Expcnt.lean"
        gen.write_text("\n".join(mod))
        env = dict(os.environ)
        env["LEAN_PATH"] = str(BUILD_DIR)
        out = subprocess.run(["lean", str(gen)], cwd=root / "lean",
                             capture_output=True, text=True, env=env)
    if out.returncode != 0:
        print(f"{ERROR}: Lean did not accept the contract")
        print(out.stdout[-900:] or out.stderr[-900:])
        return 1

    vals = [l.strip() for l in out.stdout.splitlines() if l.strip()]
    if len(vals) < 3:
        print(f"{ERROR}: Lean printed {len(vals)} value(s), expected 3")
        print(out.stdout[-500:])
        return 1
    ok, brief, nwrites = vals[0], vals[1], vals[2]

    print(f"kernel   : {args.kernel}")
    print(f"spec     : P0-10 no register is overwritten while an export or "
          f"GDS operation still has to read it")
    print(f"writes   : {nwrites}")
    if ok == "true":
        if nwrites == "0":
            print(f"{UNDECIDED}: the kernel writes no register this spec "
                  f"tracks")
            print("  A spec that checked nothing would satisfy its own "
                  "theorem, so")
            print("  a kernel with no write to check gets no verdict.")
            return 0
        print(f"{PASS}: P0-10, over {nwrites} write(s)")
        print("  - trust base: native_decide, plus "
              "RKV.noEarlyOverwrite_settled")
        return 0
    print(f"{FAIL}: P0-10")
    print(f"  {brief.strip(chr(34))}")
    return 1


def cmd_landing(args: argparse.Namespace) -> int:
    """P0-15: a direct-to-LDS load has landed before its data is touched.

    The parent project's taxonomy lists P1-2 as implemented: a write of the
    memory an asynchronous operation reads must follow a wait that
    completed it. Its P1 list names the other direction too, "the
    data-ready side of loads". Neither needs a tensor descriptor; both are
    about an asynchronous memory operation a counter tracks.

    AMD has one. `buffer_load_* ... lds` writes LDS without passing through
    a register, and so does `global_load_lds_*` on gfx942 and gfx950. It is
    tracked by `vmcnt`, which is the trap: `s_barrier` orders LDS
    instructions against each other and does not wait for a vector-memory
    write into LDS. A kernel can synchronise every work item and still read
    data that has not arrived.
    """
    root = pathlib.Path(__file__).resolve().parent
    sys.path.insert(0, str(root))
    from frontend import landing as lf

    text = pathlib.Path(args.isa).read_text()
    w = lf.from_text(text, args.kernel)
    if w["refusals"]:
        print(f"{UNDECIDED}: {SPEC_TITLE['p0_15']}")
        for r in w["refusals"]:
            print(f"  refused : {r['reason']}")
            if r.get("where"):
                print(f"      {r['where'].strip()}")
        return 0

    landings = sum(1 for b in w["blocks"] for s in b["steps"]
                   if s["kind"] == "landing")
    if landings == 0:
        print(f"{UNDECIDED}: {SPEC_TITLE['p0_15']}")
        print("  This kernel has no direct-to-LDS load, so the spec has "
              "nothing to decide.")
        return 0

    def steps_of(b):
        out = []
        for st in b["steps"]:
            k = st["kind"]
            if k in ("landing", "lread", "lwrite"):
                out.append(".%s #[%s] %d"
                           % (k, ", ".join(str(x) for x in st["bytes"]),
                              st["site"]))
            elif k == "lwait":
                n = "none" if st["n"] is None else f"(some {st['n']})"
                out.append(f".lwait {n} {st['site']}")
            else:
                out.append(f".{k} {st['site']}")
        return out

    blocks = []
    for b in w["blocks"]:
        blocks.append(
            "{ steps := #[%s], succs := #[%s], preds := #[%s] }"
            % (", ".join(steps_of(b)),
               ", ".join(str(x) for x in b["succs"]),
               ", ".join(str(x) for x in b["preds"])))

    mod = ["import RKV.Spec.Landing", "open RKV.Landing", "",
           "def rkvLwir : LWir :=",
           "  { nbytes := %d, entry := %d," % (w["nbytes"], w["entry"]),
           "    gfx12 := %s," % ("true" if w["gfx12"] else "false"),
           "    sites := #[%s],"
           % ", ".join(json.dumps(x) for x in w["sites"]),
           "    blocks := #[%s] }"
           % ",\n              ".join(blocks), "",
           f'#eval IO.println ("RKV p0_15 " ++ '
           f'landBriefOf (landingSafe? rkvLwir {args.fuel}))',
           "", "theorem p0_15_data_has_landed :",
           f"    landed rkvLwir {args.fuel} = true := by native_decide",
           "", "#print axioms p0_15_data_has_landed", ""]

    with tempfile.TemporaryDirectory() as td:
        gen = pathlib.Path(td) / "Landing.lean"
        gen.write_text("\n".join(mod))
        env = dict(os.environ)
        env["LEAN_PATH"] = str(BUILD_DIR)
        out = subprocess.run(["lean", str(gen)], cwd=root / "lean",
                             capture_output=True, text=True, env=env,
                             timeout=args.timeout)
    text_out = out.stdout + out.stderr
    line = next((l for l in text_out.splitlines()
                 if l.strip().startswith("RKV p0_15")), None)
    if line is None:
        print(f"{ERROR}: Lean gave no verdict for P0-15")
        print(text_out.strip()[-700:])
        return 1
    tail = line.strip()[len("RKV p0_15 "):]
    counter = "loadcnt" if w["gfx12"] else "vmcnt"
    if tail == "ok":
        print(f"{PASS}: {SPEC_TITLE['p0_15']}")
        print(f"  {landings} direct-to-LDS load(s), each retired by a "
              f"wait on {counter} before its data is touched.")
        return 0
    print(f"{FAIL}: {SPEC_TITLE['p0_15']}")
    print(f"  counterexample: {tail}")
    barriers = sum(1 for b in w["blocks"] for s in b["steps"]
                   if s["kind"] == "lbarrier")
    if barriers:
        print(f"  The kernel has {barriers} barrier(s), and none of them "
              f"helps: `s_barrier`")
        print(f"  orders LDS instructions against each other, while a "
              f"direct-to-LDS load")
        print(f"  is a vector-memory instruction tracked by {counter}.")
    return 0


class FootRefusal(Exception):
    """A launch whose footprint cannot be stated, with the reason."""


def _foot_case(rec: dict, ir: str, kernel: str, target: str) -> dict:
    """A case file for one launch, built from its own trace record.

    The names are positional. A case file's `args` is an ordered list and
    `buffers`/`values` key off it, so what the parameters are called in
    the source does not matter here; only their order does.
    """
    grid = rec.get("grid")
    block = rec.get("block")
    if not grid or not block:
        raise FootRefusal("a launch whose grid or block the trace does "
                          "not carry")
    args, buffers, values = [], {}, {}
    for i, a in enumerate(rec.get("args") or []):
        name = f"a{i}"
        args.append(name)
        if "ptr" in a:
            if "bytes" not in a:
                raise FootRefusal(
                    f"a pointer argument (#{i}) whose allocation size the "
                    f"runtime would not state, so what it may touch is "
                    f"not bounded")
            buffers[name] = {"bytes": int(a["bytes"])}
        elif "value" in a:
            values[name] = int(a["value"])
        else:
            raise FootRefusal(
                f"an argument (#{i}) that is neither a pointer nor a "
                f"value this capture could read")
    if not args:
        raise FootRefusal("a launch with no arguments recorded")
    return {"case": "p0-17", "kernel": kernel, "target": target, "ir": ir,
            "args": args, "launch": {"grid": grid, "block": block},
            "values": values, "buffers": buffers, "spec": {"p0_1": {}}}


def _parse_foot(brief: str) -> list[tuple[str, str]]:
    """`r=lo-hi,w=none;...` into one pair per buffer."""
    if brief == "unrunnable":
        raise FootRefusal(
            "a work item this model could not run, and an access it never "
            "saw is not the same as no access")
    out = []
    for part in brief.split(";"):
        if not part:
            continue
        fields = dict(f.split("=", 1) for f in part.split(",") if "=" in f)
        out.append((fields.get("r", "none"), fields.get("w", "none")))
    return out


def _ranges(text: str, what: str, buf: int) -> list[tuple[int, int]]:
    """Every range of one direction of one buffer.

    A node of P0-14 or P0-16 carries a list, so pieces stay apart. They
    are never widened to the range that spans them: that would cover
    bytes the kernel never touches, and a conflict with a byte a kernel
    never touched is a correct program reported as broken.
    """
    if text == "none":
        return []
    if text.startswith("pieces:"):
        raise FootRefusal(
            f"buffer {buf} is {what} in {text.split(':')[1]} separate "
            f"ranges, past the number this model writes into a literal")
    out = []
    for part in text.split("|"):
        lo, _, hi = part.partition("-")
        out.append((int(lo), int(hi) - int(lo)))
    return out


def launch_footprint(rec: dict, ir: str, kernel: str, target: str,
                     root, fuel: int, timeout: int):
    """What one launch touches, as absolute device ranges.

    P0-1 already walks every work item and sees every global access; the
    bounds check throws them away. This keeps them, and turns each
    buffer-relative range into the device address the trace's other
    operations are written in.
    """
    sys.path.insert(0, str(root))
    from frontend import emit_lean

    case = _foot_case(rec, ir, kernel, target)
    kir = do_extract(case, root)
    if kir["refusals"]:
        raise FootRefusal("the slicer refused this kernel: "
                          + kir["refusals"][0]["reason"])
    text = emit_lean.emit_footprint(kir, case, fuel=fuel)
    with tempfile.TemporaryDirectory() as td:
        gen = pathlib.Path(td) / "Foot.lean"
        gen.write_text(text)
        env = dict(os.environ)
        env["LEAN_PATH"] = str(BUILD_DIR)
        out = subprocess.run(["lean", str(gen)], cwd=root / "lean",
                             capture_output=True, text=True, env=env,
                             timeout=timeout)
    blob = out.stdout + out.stderr
    line = next((l for l in blob.splitlines()
                 if l.strip().startswith("RKV p0_17")), None)
    if line is None:
        raise FootRefusal("the footprint could not be computed: "
                          + blob.strip()[-200:])
    pairs = _parse_foot(line.strip()[len("RKV p0_17 "):])

    # A buffer's ranges are relative to the pointer the launch was given,
    # and every other operation in the trace is written in device
    # addresses, so they are moved into the same frame here.
    base_of: dict[int, int] = {}
    for i, a in enumerate(rec.get("args") or []):
        if "ptr" not in a:
            continue
        idx = emit_lean._buffer_index(kir, f"a{i}")
        base_of[idx] = int(a["ptr"])

    reads, writes = [], []
    for buf, (r, w) in enumerate(pairs):
        rr = _ranges(r, "read", buf)
        ww = _ranges(w, "written", buf)
        if not rr and not ww:
            continue
        if buf not in base_of:
            raise FootRefusal(
                f"buffer {buf} is touched but no pointer argument maps to "
                f"it, so its bytes have no device address")
        p = base_of[buf]
        reads += [(p + lo, ln) for lo, ln in rr]
        writes += [(p + lo, ln) for lo, ln in ww]
    return reads, writes


def _span_lit(base: int, length: int) -> str:
    """One range, or nothing when it holds no byte.

    A node carries a list of ranges, so "touches nothing" is the empty
    list. A zero-length range in the list would say the same thing, but
    only because `overlaps` happens to reject it; the empty list says it
    outright.
    """
    if length <= 0:
        return ""
    return "{ base := %d, len := %d }" % (base, length)


def _spans_lit(spans) -> str:
    """A list of ranges. Accepts one `(base, len)` pair or a list."""
    if spans and isinstance(spans[0], (list, tuple)):
        items = [_span_lit(int(b), int(l)) for b, l in spans]
    else:
        items = [_span_lit(int(spans[0]), int(spans[1]))] if spans else []
    return ", ".join(x for x in items if x)


def cmd_streams(args: argparse.Namespace) -> int:
    """P0-16: operations ordered by streams and events.

    P0-14 decides whether a graph's nodes are ordered by its edges. A
    graph is not the only thing that orders work: stream order, an event
    recorded in one stream and waited on in another, the null stream's
    implicit synchronisation, and a host-side synchronise all do it too.

    The claim and the decision procedure are P0-14's. What is new is the
    construction, and `lean/RKV/Spec/Stream.lean` proves the construction
    carries each of those four.
    """
    root = pathlib.Path(__file__).resolve().parent
    sys.path.insert(0, str(root))
    from frontend import streams as sf

    # P0-17: when the kernel's IR is given, a launch gets a real
    # footprint instead of being refused. The trace carries the launch's
    # grid, block and arguments, and P0-1 turns those into the accesses.
    foot_refusals: list[str] = []
    foot_of = None
    if args.ir:
        if not args.kernel:
            print(f"{ERROR}: --ir needs --kernel")
            return 1
        seen: set[int] = set()

        def foot_of(rec):          # noqa: F811
            stub = rec.get("stub")
            if stub is not None:
                seen.add(stub)
            if len(seen) > 1:
                foot_refusals.append(
                    "the trace launches more than one kernel, and only "
                    "one IR file was given, so they cannot be told apart")
                return None
            try:
                return launch_footprint(rec, args.ir, args.kernel,
                                        args.target, root, args.fuel_ir,
                                        args.timeout)
            except FootRefusal as exc:
                foot_refusals.append(str(exc))
                return None

    try:
        w = sf.from_trace(args.trace, foot_of)
    except sf.StreamRefusal as r:
        print(f"{UNDECIDED}: {SPEC_TITLE['p0_16']}")
        print(f"  refused : {r.reason}")
        return 0

    if w["refusals"]:
        print(f"{UNDECIDED}: {SPEC_TITLE['p0_16']}")
        for r in w["refusals"]:
            print(f"  refused : {r['reason']}")
            if r.get("where"):
                print(f"      {r['where']}")
        return 0

    for r in foot_refusals:
        print(f"  note    : a launch was left without a footprint: {r}")

    ops = w["ops"]
    if not ops:
        print(f"{UNDECIDED}: {SPEC_TITLE['p0_16']}")
        print("  This trace holds no stream operation, so the spec has "
              "nothing to decide.")
        return 0

    # Stream handles are pointers. Number them, so the report names a
    # stream the reader can follow and the Lean literal stays short.
    sids: dict[int, int] = {}
    for o in ops:
        sids.setdefault(o["stream"], 0 if o["stream"] == 0 else len(sids) + 1)

    def lit(o: dict) -> str:
        return ("{ stream := %d, reads := #[%s], writes := #[%s], "
                "known := %s, blocking := %s, records := #[%s], "
                "waits := #[%s] }"
                % (sids[o["stream"]], _spans_lit(o["reads"]),
                   _spans_lit(o["writes"]),
                   "true" if o["known"] else "false",
                   "true" if o["blocking"] else "false",
                   ", ".join(str(x) for x in o["records"]),
                   ", ".join(str(x) for x in o["waits"])))

    body = ",\n    ".join(lit(o) for o in ops)
    # `orderBriefOf` is P0-14's, which is the point: the verdict is
    # reported in the same words.
    mod = ["import RKV.Spec.Stream", "open RKV.Stream", "open RKV.Order",
           "",
           "def rkvTrace : Array SOp := #[",
           "    " + body, "  ]", "",
           f'#eval IO.println ("RKV p0_16 " ++ '
           f'orderBriefOf (streamFaults rkvTrace {args.fuel}))',
           "", "theorem p0_16_streams_are_ordered :",
           f"    streamsOrdered rkvTrace {args.fuel} = true := by "
           f"native_decide",
           "", "#print axioms p0_16_streams_are_ordered", ""]

    with tempfile.TemporaryDirectory() as td:
        gen = pathlib.Path(td) / "Streams.lean"
        gen.write_text("\n".join(mod))
        env = dict(os.environ)
        env["LEAN_PATH"] = str(BUILD_DIR)
        out = subprocess.run(["lean", str(gen)], cwd=root / "lean",
                             capture_output=True, text=True, env=env,
                             timeout=args.timeout)
    text_out = out.stdout + out.stderr
    line = next((l for l in text_out.splitlines()
                 if l.strip().startswith("RKV p0_16")), None)
    if line is None:
        print(f"{ERROR}: Lean gave no verdict for P0-16")
        print(text_out.strip()[-700:])
        return 1
    tail = line.strip()[len("RKV p0_16 "):]

    nstreams = len(set(sids.values()))
    if tail == "ok":
        print(f"{PASS}: {SPEC_TITLE['p0_16']}")
        print(f"  {len(ops)} operations on {nstreams} stream(s), "
              f"{w['nevents']} event(s): every conflicting pair is "
              f"ordered.")
        return 0

    if tail.startswith("footprintUnknown"):
        # Not a fault. The spec could not say what one operation touches,
        # so the pair it belongs to was never judged.
        m = re.search(r"node=(\d+)", tail)
        idx = int(m.group(1)) if m else -1
        print(f"{UNDECIDED}: {SPEC_TITLE['p0_16']}")
        if 0 <= idx < len(ops):
            print(f"  refused : {ops[idx]['entry']} on stream "
                  f"{sids[ops[idx]['stream']]}: the trace does not say "
                  f"what it touches.")
        else:
            print(f"  refused : {tail}")
        print("  Give the kernel's IR with --ir and --kernel, and P0-17 "
              "states it")
        print("  from the kernel's own accesses.")
        return 0

    print(f"{FAIL}: {SPEC_TITLE['p0_16']}")
    print(f"  counterexample: {tail}")
    # Name the two operations the finding points at, so the report says
    # which calls they were rather than only their indices.
    m = re.search(r"writer=(\d+) reader=(\d+)", tail)
    if m:
        for role, idx in (("writer", int(m.group(1))),
                          ("reader", int(m.group(2)))):
            if idx < len(ops):
                o = ops[idx]
                print(f"  {role}: {o['entry']} on stream "
                      f"{sids[o['stream']]}")
    print("  Stream order, an event, the null stream and a host-side")
    print("  synchronise all order work. None of them orders this pair.")
    return 0


def cmd_order(args: argparse.Namespace) -> int:
    """P0-14: every conflicting pair of graph nodes is ordered by an edge.

    The last row of the parent project's evidence table that neither
    project decided. CUTLASS issue 2760: SM90 array and grouped GEMMs never
    called `wait_on_dependent_grids()`, so under programmatic dependent
    launch they could read their inputs before the previous kernel's writes
    were visible.

    ROCm has no programmatic dependent launch, so there is no call to leave
    out. Ordering between launches comes from stream order, from an event,
    or -- in a graph -- from an edge. A node that reads a buffer another
    node writes, with no path between them, is the same defect here.

    What makes the verdict mean anything is the edge census. A graph's
    edges are the whole of its ordering, and two things could hide one:
    `hipGraphAddDependencies` adds edges after the nodes exist, and stream
    capture builds them from stream order with no dependency array at all.
    Either would make a correct graph read as unordered. So the capture
    records the runtime's own edge count, and a graph whose records do not
    add up to it is refused rather than judged.
    """
    root = pathlib.Path(__file__).resolve().parent
    sys.path.insert(0, str(root))
    from frontend import order as orderf

    try:
        records = orderf.load(args.trace)
    except orderf.OrderRefusal as e:
        print(f"{ERROR}: {e.reason}")
        return 1

    graphs = orderf.segments(records)
    if not graphs:
        print(f"{UNDECIDED}: the trace holds no instantiated graph, so "
              f"there is nothing to order")
        print("  P0-14 reads a graph at the point it is instantiated. A "
              "trace that")
        print("  never reaches one carries no ordering to check.")
        return 0

    worst = PASS
    for i, g in enumerate(graphs):
        label = f"graph {i + 1} of {len(graphs)}"
        if g["refused"]:
            print(f"{UNDECIDED}: {label}: {g['refused']}")
            worst = UNDECIDED
            continue
        if g["census"] is None:
            print(f"{UNDECIDED}: {label}: the runtime would not count the "
                  f"graph's edges")
            worst = UNDECIDED
            continue

        lits = []
        for n in g["nodes"]:
            rb, rl = n["reads"]
            wb, wl = n["writes"]
            deps = ", ".join(str(d) for d in n["deps"])
            known = "true" if n["known"] else "false"
            lits.append(
                "{ reads := #[" + _span_lit(rb, rl) + "]"
                + ", writes := #[" + _span_lit(wb, wl) + "]"
                + ", deps := #[" + deps + "]"
                + ", known := " + known + " }")
        fuel = max(1, len(g["nodes"]) + 1)
        # Every line of the literal is indented: a continuation at
        # column 0 ends the definition as far as Lean is concerned.
        body_lines = ["  { nodes := #["]
        body_lines += ["      " + lit + ("," if k + 1 < len(lits) else "")
                       for k, lit in enumerate(lits)]
        body_lines += ["    ]",
                       "  , recordedEdges := " + str(g["recorded"]),
                       "  , censusEdges := " + str(g["census"]),
                       "  , edgesStable := "
                       + ("true" if g["stable"] else "false"),
                       "  }"]
        body = "\n".join(body_lines)
        mod = ["import RKV.Spec.Order", "open RKV.Order", "",
               "def rkvGraph : OGraph :=", body, "",
               f"def rkvFuel : Nat := {fuel}", "",
               "#eval IO.println (\"RKV p0_14 \" ++ "
               "orderBriefOf (graphFaults rkvGraph rkvFuel))",
               "", "theorem p0_14_nodes_are_ordered :",
               "    ordered rkvGraph rkvFuel = true := by native_decide",
               "", "#print axioms p0_14_nodes_are_ordered", ""]
        with tempfile.TemporaryDirectory() as tmp:
            f = pathlib.Path(tmp) / "Order.lean"
            f.write_text("\n".join(mod))
            env = dict(os.environ)
            env["LEAN_PATH"] = str(root / "lean/.build")
            out = subprocess.run(["lean", str(f)], capture_output=True,
                                 text=True, cwd=root / "lean", env=env,
                                 timeout=args.timeout)
        text = out.stdout + out.stderr
        line = next((l for l in text.splitlines()
                     if l.strip().startswith("RKV p0_14")), None)
        if line is None:
            print(f"{ERROR}: Lean gave no verdict for P0-14 on {label}")
            print(text.strip()[-600:])
            return 1
        tail = line.strip()[len("RKV p0_14 "):]
        nodes = len(g["nodes"])
        if tail == "ok":
            print(f"{PASS}: {label}: every conflicting pair is ordered")
            print(f"  {nodes} node(s), {g['recorded']} edge(s), and the "
                  f"runtime agrees on the count.")
        elif tail.startswith("unordered"):
            print(f"{FAIL}: {label}: {tail}")
            w = _order_field(tail, "writer")
            r = _order_field(tail, "reader")
            if w is not None and w < nodes:
                print(f"  writer: {g['nodes'][w]['entry']}")
            if r is not None and r < nodes:
                print(f"  reader: {g['nodes'][r]['entry']}")
            print("  Nothing in the graph says which runs first, so the "
                  "read may land")
            print("  before the write is visible.")
            worst = FAIL
        else:
            print(f"{UNDECIDED}: {label}: {tail}")
            if worst == PASS:
                worst = UNDECIDED
    return 0


def _order_field(brief: str, name: str) -> int | None:
    """Read `name=<number>` out of a P0-14 brief."""
    for part in brief.split():
        if part.startswith(name + "="):
            try:
                return int(part[len(name) + 1:])
            except ValueError:
                return None
    return None

def cmd_copies(args: argparse.Namespace) -> int:
    """P0-9: a graph's memory-copy nodes stay inside their buffers.

    A graph node need not be a kernel. A copy that runs off the end of a
    buffer is as wrong as a store that does, and no spec that reads a
    kernel's instructions can see it: there are no instructions to read.

    Python proposes and Lean decides, as everywhere else here. The trace
    gives each side's base, size and offset, this writes them into a Lean
    module, and `copiesFit` answers. `copiesFit_sound` is what makes the
    answer mean something: it says no node was missed, not merely that one
    was checked.
    """
    root = pathlib.Path(__file__).resolve().parent
    records = []
    with open(args.trace) as f:
        for n, line in enumerate(f, 1):
            line = line.strip()
            if not line:
                continue
            try:
                records.append(json.loads(line))
            except json.JSONDecodeError as e:
                print(f"{ERROR}: trace line {n} is not JSON: {e}")
                return 1

    # Before any verdict: does this trace hold the whole graph?
    #
    # A graph node this library does not interpose is worse than one it
    # refuses, because a refusal is visible and a gap is not. So the
    # library asks the runtime how many nodes each graph really holds, and
    # the count is compared against what was recorded. A graph of five
    # nodes with two recorded must not read like a graph of two.
    census: dict[object, object] = {}
    for r in records:
        if r.get("record") == "census" and "graph" in r:
            census[r["graph"]] = r.get("nodes") if "nodes" in r else None
    # A stream-captured graph has no `hipGraphAdd*` call at all: HIP turns
    # ordinary launches on a capturing stream into nodes. Those launches
    # are recorded with the stream they were made on, and the graph that
    # stream produced is known only at `hipStreamEndCapture`. Join them
    # here, so a captured graph's nodes count towards its own census
    # instead of leaving it refused for holding nothing.
    captured: dict[object, object] = {}
    for r in records:
        if (r.get("record") == "capture"
                and r.get("entry") == "hipStreamEndCapture"
                and "stream" in r and "graph" in r):
            captured[r["stream"]] = r["graph"]

    seen: dict[object, int] = {}
    for r in records:
        g = r.get("graph")
        if g is None and "capturing" in r:
            g = captured.get(r["capturing"])
        if (r.get("record") in ("copy", "launch", "opaque", "alloc")
                and g is not None):
            seen[g] = seen.get(g, 0) + 1

    incomplete = False
    began = {r["stream"] for r in records
             if r.get("record") == "capture"
             and r.get("entry") == "hipStreamBeginCapture"
             and "stream" in r}
    for st in sorted(began - set(captured), key=str):
        orphan = sum(1 for r in records if r.get("capturing") == st)
        incomplete = True
        print(f"{UNDECIDED}: stream {st}: a capture began and this trace "
              f"holds no end for it")
        print(f"  {orphan} launch(es) were recorded on that stream, and "
              f"without an end")
        print("  there is no graph handle to tie them to. The graph they "
              "became is")
        print("  not named in this trace.")

    # A trace with no census at all cannot show a complete graph either. It
    # is reported differently, because the cause is the capture library's
    # age rather than a node kind it skipped.
    for g in sorted({k for k in seen if k not in census},
                    key=lambda k: str(k)):
        incomplete = True
        print(f"{UNDECIDED}: graph {g}: this trace holds no node census")
        print(f"  {seen[g]} node(s) were recorded, and there is no count to "
              f"compare them")
        print("  against, so a node kind that went unseen would leave no "
              "trace of")
        print("  itself. Capture again with a library that records one.")
    for g, n in sorted(census.items(), key=lambda kv: str(kv[0])):
        got = seen.get(g, 0)
        if n is None:
            incomplete = True
            print(f"{UNDECIDED}: graph {g}: the runtime would not count "
                  f"its nodes")
            print("  Without a count there is no way to tell a complete "
                  "trace from")
            print("  one that missed a node kind this library does not "
                  "interpose.")
        elif got < n:
            incomplete = True
            print(f"{UNDECIDED}: graph {g}: it holds {n} node(s) and this "
                  f"trace saw {got}")
            print(f"  The {n - got} this library did not interpose could "
                  f"be any node kind,")
            print("  and a node nothing saw is not a node nothing wrote. "
                  "Hook the")
            print("  remaining kinds, or accept that this graph has no "
                  "verdict.")

    # Each node kind that was seen but cannot be decided, named rather than
    # passed over. An `event` or `empty` node touches no memory, so it
    # needs no verdict and raises nothing here.
    kinds: dict[tuple, list] = {}
    for r in records:
        if r.get("record") == "opaque" and r.get("kind") not in (
                None, "empty", "event"):
            kinds.setdefault((r.get("graph"), r["kind"]), []).append(r)
    why = {
        "host": ("A host callback runs arbitrary host code. There are no "
                 "instructions\n  to read and no buffer extents to bound, "
                 "so it cannot have a verdict\n  from this tool at all. "
                 "That is a fact about the node, not the trace."),
        "memcpy3d": ("A copy stated in 3D is bounded exactly only when its "
                     "extent is one\n  row of one slice. Past that the "
                     "bytes it touches depend on the pitch,\n  the xsize "
                     "and the position, which this library does not model. "
                     "A\n  reading that understated them would be a wrong "
                     "PASS."),
        "memfree": ("After this node the pointer is not valid. Whether a "
                    "copy is ordered\n  before or after the free is a "
                    "question about the graph's edges, and\n  this "
                    "library records nodes. Saying otherwise would claim an "
                    "ordering\n  nothing here established."),
        "child": ("A child graph node is one node of this graph, and what "
                  "it holds is\n  another graph entirely. That graph's own "
                  "nodes are a separate\n  question, and this trace "
                  "answers it only if it holds a census for it."),
    }
    label = {"host": "host callback", "memcpy3d": "3D memory-copy",
             "child": "child graph", "memfree": "memory-free"}
    for (g, kind), rs in sorted(kinds.items(), key=lambda kv: str(kv[0])):
        # A child graph whose own nodes all add up needs no refusal here:
        # the child is counted when it is added as a child node, and its
        # own accounting is checked above like any other graph's.
        if kind == "child":
            unaccounted = [r for r in rs
                           if r.get("fn") is None
                           or r["fn"] not in census
                           or census[r["fn"]] is None
                           or seen.get(r["fn"], 0) < census[r["fn"]]]
            if not unaccounted:
                print(f"note     : graph {g} holds {len(rs)} child graph "
                      f"node(s), and every child's own nodes add up")
                continue
            rs = unaccounted
        incomplete = True
        print(f"{UNDECIDED}: graph {g}: it holds {len(rs)} "
              f"{label.get(kind, kind)} node(s)")
        for r in rs:
            fn = r.get("fn")
            extra = ""
            if fn is not None:
                extra = {"child": f", child graph {fn}",
                         "host": f", callback at {fn}",
                         "memfree": f", frees {fn}"}.get(
                             kind, f", handle {fn}")
            print(f"  - node {r.get('node', '?')}{extra}")
        print("  " + why.get(kind, "This node kind has no verdict here."))

    # An executable graph whose parameters were replaced wholesale. Every
    # verdict about that exec was about the graph it was instantiated from,
    # and it now runs another graph's parameters. A verdict nobody
    # retracted is worse than no verdict.
    # Which graph each exec was instantiated from. An update that names
    # that same graph replaces the parameters with the ones they already
    # were, so the verdict is still about the right graph. Refusing it
    # would be a false refusal, and a report whose refusals are mostly
    # false is one whose refusals stop being read.
    came_from = {r["exec"]: r["graph"] for r in records
                 if r.get("record") == "graph" and "exec" in r
                 and "graph" in r
                 and str(r.get("entry", "")).startswith(
                     "hipGraphInstantiate")}
    took = [r for r in records
            if r.get("record") == "update" and r.get("took")
            and came_from.get(r.get("exec")) != r.get("graph")]
    same = [r for r in records
            if r.get("record") == "update" and r.get("took")
            and came_from.get(r.get("exec")) == r.get("graph")]
    for r in same:
        print(f"note     : executable graph {r.get('exec', '?')} was "
              f"updated from the graph it was instantiated from, so its "
              f"parameters are the ones already decided")
    for r in took:
        incomplete = True
        print(f"{UNDECIDED}: executable graph {r.get('exec', '?')}: its "
              f"parameters were replaced from graph {r.get('graph', '?')}")
        print("  Any verdict here is about the graph this exec was "
              "instantiated from,")
        print("  and the exec no longer runs that graph's parameters. "
              "Verify the")
        print("  graph it was updated from, or capture again after the "
              "update.")
    for r in records:
        if r.get("record") == "update" and not r.get("took"):
            print(f"note     : an update of executable graph "
                  f"{r.get('exec', '?')} was refused by the runtime "
                  f"(result {r.get('result', '?')}), so its parameters "
                  f"still stand")

    # A copy recorded against an exec rather than a graph is a replacement
    # of one node's extents, after the graph was built. It gets a verdict
    # like any other, and it belongs to no graph's node census.
    repl = [r for r in records
            if r.get("record") == "copy" and "exec" in r
            and "graph" not in r]
    if repl:
        print(f"note     : {len(repl)} copy node(s) had their extents "
              f"replaced in an executable graph; these are the extents a "
              f"run will use")

    copies = [r for r in records if r.get("record") == "copy"]
    if not copies:
        if incomplete:
            return 0
        print(f"{UNDECIDED}: the trace holds no memory-copy node")
        print("  P0-9 asks about copy nodes, and this trace holds none.")
        if census:
            print("  Every node each graph holds was seen, so the rest are "
                  "kernel")
            print("  nodes and nodes that touch no memory; the other specs "
                  "answer those.")
        else:
            print("  The trace also holds no node census, so there is no "
                  "way to tell")
            print("  whether a node kind went unseen. Capture with a "
                  "library new")
            print("  enough to record one.")
        return 0

    # A graph can allocate its own buffers. `hipPointerGetAttribute` answers
    # for memory that exists, and a graph allocation does not exist until
    # the graph runs, so such a pointer has no extent to give. The
    # allocation node states the size, so the extent comes from there.
    #
    # This is not a guess: the size is the one the node will allocate, and
    # the pointer is the one it will produce.
    alloc: dict[int, int] = {}
    for r in records:
        if (r.get("record") == "alloc" and "ptr" in r and "bytes" in r):
            alloc[r["ptr"]] = r["bytes"]

    def from_alloc(side: dict) -> dict | None:
        """Resolve a refused side from a graph allocation, if one covers it."""
        p = side.get("ptr")
        if p is None:
            return None
        for base, size in alloc.items():
            if base <= p < base + size:
                return {"base": base, "size": size, "off": p - base}
        return None

    # A pointer the runtime would not answer for is refused, never guessed
    # at. A host pointer in a host-to-device copy is the ordinary case: its
    # extent is not the runtime's to give, so the copy gets no verdict.
    nodes, refused, resolved = [], [], 0
    for i, c in enumerate(copies):
        for side in ("dst", "src"):
            v = c.get(side)
            if isinstance(v, dict) and "refused" in v:
                got = from_alloc(v)
                if got is not None:
                    c[side] = got
                    resolved += 1
        bad = [side for side in ("dst", "src")
               if "refused" in c.get(side, {"refused": "absent"})]
        if bad:
            refused.append((i, c, bad))
            continue
        nodes.append((i, c))
    if resolved:
        print(f"note     : {resolved} pointer(s) had no runtime extent and "
              f"took one from the graph allocation node that produces them")

    for i, c, bad in refused:
        print(f"{UNDECIDED}: copy {i} ({c.get('entry', '?')}): "
              f"the runtime would not give the "
              f"{' and '.join(bad)} pointer's extent")
        print("  A host pointer has no device extent, so a host-to-device "
              "copy")
        print("  cannot be decided from a trace. That is a fact about the "
              "trace,")
        print("  not about the copy.")

    if not nodes:
        return 0

    lits = []
    for i, c in nodes:
        d, sr = c["dst"], c["src"]
        site = json.dumps(f"{c.get('entry', 'copy')}#{i}")
        lits.append(
            "{ dst := { off := %d, size := %d, buf := %d }, "
            "src := { off := %d, size := %d, buf := %d }, "
            "bytes := %d, site := %s }"
            % (d["off"], d["size"], d.get("base", 0) % 1000,
               sr["off"], sr["size"], sr.get("base", 0) % 1000,
               c["bytes"], site))

    mod = ["import RKV.Spec.Copy", "open RKV", "",
           "def rkvCopies : Array CopyNode := #[",
           "  " + ",\n  ".join(lits), "]", "",
           "#eval IO.println (match copiesFit rkvCopies with",
           "  | none => \"RKV p0_9 ok\"",
           "  | some n => \"RKV p0_9 \" ++ n.site)",
           "", "theorem p0_9_copies_in_bounds :",
           "    copiesFit rkvCopies = none := by native_decide", "",
           "#print axioms p0_9_copies_in_bounds", ""]
    with tempfile.TemporaryDirectory() as tmp:
        f = pathlib.Path(tmp) / "Copies.lean"
        f.write_text("\n".join(mod))
        env = dict(os.environ)
        env["LEAN_PATH"] = str(root / "lean/.build")
        out = subprocess.run(["lean", str(f)], capture_output=True,
                             text=True, cwd=root / "lean", env=env,
                             timeout=args.timeout)
    text = out.stdout + out.stderr
    line = next((l for l in text.splitlines()
                 if l.strip().startswith("RKV p0_9")), None)
    if line is None:
        print(f"{ERROR}: Lean gave no verdict for P0-9")
        print(text.strip()[-600:])
        return 1
    tail = line.strip()[len("RKV p0_9 "):]
    if tail == "ok":
        # "Every copy node" means every one in the graph, not every one the
        # trace happened to hold. A graph with a node nothing saw cannot
        # earn that word, so it gets the narrower claim instead.
        if incomplete:
            print(f"{UNDECIDED}: P0-9 over the copy nodes this trace holds, "
                  f"but not over the graph")
            print(f"  {len(nodes)} copy node(s) decided and in bounds, "
                  f"{len(refused)} refused.")
            print("  A node this trace did not see is reported above. The "
                  "copies here")
            print("  are sound; the graph as a whole is not decided.")
            return 0
        print(f"{PASS}: P0-9 every memory-copy node stays inside its "
              f"buffers")
        print(f"  {len(nodes)} copy node(s) decided, "
              f"{len(refused)} refused")
        ax = next((l for l in text.splitlines()
                   if "p0_9_copies_in_bounds' depends" in l), "")
        if ax:
            print(f"  trust base: {'native_decide' if 'ofReduceBool' in ax or 'native' in ax else 'the kernel'}")
        return 0
    print(f"{FAIL}: P0-9 a memory-copy node runs outside its buffer")
    print(f"  counterexample: {tail}")
    bad = next((c for i, c in nodes
                if f"#{i}" in tail), None)
    if bad:
        d, sr = bad["dst"], bad["src"]
        print(f"  copies {bad['bytes']} bytes; "
              f"dst offset {d['off']} of {d['size']}, "
              f"src offset {sr['off']} of {sr['size']}")
    return 1


def cmd_release(args: argparse.Namespace) -> int:
    """Refuse a release the tree is not ready for.

    This exists because of how releases went wrong here, twice over.

    Five of them shipped red because a CI step held its own copy of a check
    that a signature change had made untrue. That is fixed in the workflow
    itself: a step names a suite test now and never repeats one.

    The other way is subtler and this command is the answer to it. The
    README states counts the suite verifies -- how many theorems, how many
    worked examples -- and an edit after the last test run breaks one
    without anybody noticing. Run the suite after the last edit, not before
    it. A tool that enforces it beats remembering it.
    """
    root = pathlib.Path(__file__).resolve().parent
    bad = subprocess.run(["git", "status", "--porcelain"], cwd=root,
                         capture_output=True, text=True).stdout.strip()
    if bad and not args.dirty:
        print("NOT READY: the tree has uncommitted changes. Commit them "
              "first, or pass --dirty to check the tree as it stands.")
        for line in bad.splitlines()[:10]:
            print(f"  {line}")
        return 1

    # Both fast stages run even in a quick look. The second is the one
    # that catches a test which needs Lean but does not say so, and it
    # takes about a minute.
    steps = [("the fast suite", ["python3", "-I", "tests/run_tests.py",
                                 "--fast"]),
             ("the fast suite with no Lean build", None)]
    if not args.fast:
        steps.append(("the axiom audit", ["python3", "-I", "rkv.py",
                                          "audit"]))
        steps.append(("the full suite", ["python3", "-I",
                                         "tests/run_tests.py"]))
    for label, cmd in steps:
        print(f"... {label}")
        if cmd is None:
            # CI runs the frontend pass BEFORE it builds Lean, so a test
            # that shells out to this tool sees no `lean/.build` there and
            # must say it is skipping rather than report a wrong verdict.
            # Locally the build always exists, so the gate would never
            # notice. A clean clone is exactly CI's starting state.
            # Version 0.27.0 shipped red for precisely this.
            with tempfile.TemporaryDirectory() as tmp:
                work = pathlib.Path(tmp) / "clean"
                clone = subprocess.run(
                    ["git", "clone", "--quiet", "--no-local", str(root),
                     str(work)], capture_output=True, text=True)
                if clone.returncode != 0:
                    print("    skipped, the clone failed: "
                          f"{clone.stderr.strip()[:200]}")
                    continue
                out = subprocess.run(
                    ["python3", "-I", "tests/run_tests.py", "--fast"],
                    cwd=work, capture_output=True, text=True)
        else:
            out = subprocess.run(cmd, cwd=root, capture_output=True,
                                 text=True)
        if out.returncode != 0:
            print(f"NOT READY: {label} failed.")
            tail = (out.stdout + out.stderr).strip().splitlines()
            for line in tail[-12:]:
                print(f"  {line}")
            return 1
        print(f"    ok, {label} passed")

    print(f"READY: version {VERSION} may be tagged.")
    print("Tag it with the version this tree states, and nothing else:")
    print(f"  git tag -a v{VERSION} -m '<what changed>'")
    print(f"  git push origin HEAD && git push origin v{VERSION}")
    return 0


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="rkv")
    ap.add_argument("--version", action="version",
                    version=f"rocm-kernel-verify {VERSION}")
    ap.add_argument("--timeout", type=int, default=900,
                    help="seconds allowed for one lean invocation")
    sub = ap.add_subparsers(dest="cmd", required=True)

    b = sub.add_parser("build", help="compile lean/RKV")
    b.set_defaults(func=cmd_build)

    a = sub.add_parser("audit",
                       help="check the hand-written theorems add no axioms")
    a.set_defaults(func=cmd_audit)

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

    p = sub.add_parser("capture",
                       help="captured launch plus .ll -> draft case file")
    p.add_argument("--trace", required=True,
                   help="the JSONL file RKV_TRACE wrote")
    p.add_argument("--ir", required=True, help="the kernel's .ll file")
    p.add_argument("--out", required=True, help="where to write the case")
    p.add_argument("--kernel", default=None,
                   help="the kernel's name in the .ll; needed when it holds "
                        "more than one")
    p.add_argument("--launch", type=int, default=0,
                   help="which matching launch, counting from 0")
    p.add_argument("--isa",
                   help="the kernel's .s file; adds spec p0_5, which needs "
                        "nothing from the launch")
    p.add_argument("--names", default=None,
                   help="comma-separated argument names")
    p.add_argument("--target", default="gfx906")
    p.add_argument("--wave-size", type=int, default=64)
    p.set_defaults(func=cmd_capture)

    g = sub.add_parser("signature",
                       help="print the RKV_SIG the capture library needs")
    g.add_argument("--ir", required=True, help="the kernel's .ll file")
    g.add_argument("--kernel", default=None,
                   help="needed when the IR holds more than one kernel")
    g.add_argument("--export", action="store_true",
                   help="print it as RKV_SIG=... , ready for the shell")
    g.set_defaults(func=cmd_signature)

    cp = sub.add_parser("copies",
                        help="P0-9: a graph's copy nodes stay in bounds")
    cp.add_argument("--trace", required=True,
                    help="a trace from the capture library")
    cp.set_defaults(func=cmd_copies)

    od = sub.add_parser("order",
                        help="P0-14: a graph's nodes are ordered by edges")
    od.add_argument("--trace", required=True,
                    help="a trace from the capture library")
    od.set_defaults(func=cmd_order)

    ld = sub.add_parser("landing",
                        help="P0-15: a direct-to-LDS load has landed "
                             "before its data is touched")
    ld.add_argument("--isa", required=True, help="an assembly file")
    ld.add_argument("--kernel", required=True)
    ld.add_argument("--fuel", type=int, default=64)
    ld.add_argument("--timeout", type=int, default=600)
    ld.set_defaults(func=cmd_landing)

    st = sub.add_parser("streams",
                        help="P0-16: operations are ordered by streams "
                             "and events")
    st.add_argument("--trace", required=True, help="a capture trace")
    st.add_argument("--ir", help="the launched kernel's LLVM IR, so P0-17 "
                                 "can state what it touches")
    st.add_argument("--kernel", help="the kernel's name, with --ir")
    st.add_argument("--target", default="", help="the target, with --ir")
    st.add_argument("--fuel-ir", type=int, default=100000,
                    help="fuel for walking the kernel, with --ir")
    st.add_argument("--fuel", type=int, default=64)
    st.add_argument("--timeout", type=int, default=600)
    st.set_defaults(func=cmd_streams)

    ec = sub.add_parser("expcnt",
                        help="P0-10: nothing is overwritten while an export "
                             "or GDS operation still has to read it")
    ec.add_argument("--isa", required=True, help="an assembly file")
    ec.add_argument("--kernel", required=True, help="the kernel's name")
    ec.add_argument("--fuel", type=int, default=200,
                    help="fixpoint rounds before refusing (default 200)")
    ec.set_defaults(func=cmd_expcnt)

    dt = sub.add_parser("determinism",
                        help="P2-1: the writes to one element land in an "
                             "order that does not matter")
    dt.add_argument("--isa", required=True, help="an assembly file")
    dt.add_argument("--kernel", required=True, help="the kernel's name")
    dt.set_defaults(func=cmd_determinism)

    nb = sub.add_parser("namedbarrier",
                        help="P0-11: a named barrier is initialised before "
                             "it is waited on")
    nb.add_argument("--isa", required=True, help="an assembly file")
    nb.add_argument("--kernel", required=True, help="the kernel's name")
    nb.add_argument("--fuel", type=int, default=200,
                    help="fixpoint rounds before refusing (default 200)")
    nb.set_defaults(func=cmd_namedbarrier)

    mfp = sub.add_parser("mfma",
                         help="P0-12: a matrix destination is not "
                              "touched before its wait states pass")
    mfp.add_argument("--isa", required=True, help="an assembly file")
    mfp.add_argument("--kernel", required=True,
                     help="the kernel name")
    mfp.set_defaults(func=cmd_mfma)

    r = sub.add_parser("release",
                       help="refuse a release the tree is not ready for")
    r.add_argument("--fast", action="store_true",
                   help="the fast suite only, for a quick look")
    r.add_argument("--dirty", action="store_true",
                   help="check the tree as it stands, uncommitted and all")
    r.set_defaults(func=cmd_release)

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
