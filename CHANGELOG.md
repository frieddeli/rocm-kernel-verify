# Changelog

## 0.6.0 — unreleased

A case file can now be captured from a running application.

### Added
- `host/librkv_capture.so`, an `LD_PRELOAD` library that records real
  launches. It hooks `hipLaunchKernel` and nothing else.
- `rkv.py signature`, which prints the argument shape straight from the
  kernel's IR, so the capture never guesses a width and never reads past an
  argument.
- `rkv.py capture`, which turns a trace and an `.ll` into a draft case file.
  It fills in the launch, the values and the buffer sizes, and leaves P0-3
  for a person, because no launch states the region a kernel should cover.
- `host/README.md`, and a fixture holding a real captured trace.
- Checked end to end on a GPU: the captured launch, values and buffer sizes
  match the hand-written split-K case exactly, and all four specs PASS on the
  captured case.
- 82 tests, up from 72.

### Fixed
- A site with no line table of its own now names the last line of the kernel
  before it, marked `~`, and carries the exact IR line with it. Before this,
  about half the LDS sites read `ir:536S` and named no source line at all.

### Changed
- KIR is version `0.3`. The additions since `0.2` are the barrier and LDS
  step kinds, the `lds` buffer list, and the graded refusal lists. All of it
  is additive. The 0.5.0 release should have carried this bump and did not.

### Notes on the design
- Buffer sizes come from `hipPointerGetAttribute`, not from watching
  `hipMalloc`. That is exact, it handles a kernel handed `buf + offset`, and
  it keeps the library stateless.
- **It deliberately does not hook `hipMalloc`.** A cluster that limits GPU
  memory interposes that symbol and calls it by name from inside its own
  hook. A second hook is then re-entered without end and the application dies
  on a stack overflow. This was found the hard way, on a real cluster.
- Symbol lookup goes by version tag, because an application built against HIP
  imports `hipLaunchKernel@hip_4.2` while this library exports a plain one.
  Each candidate is checked against the object it came from, so the library
  can never call itself.

## 0.5.0 — unreleased

A fourth spec, and the frontend now reads LDS.

### Added
- **Spec P0-4, LDS accesses are ordered by a barrier**
  (`lean/RKV/Spec/Race.lean`). No two wavefronts may touch one LDS byte
  between one pair of barriers with a write among them. Wavefront
  granularity, because lanes run in lockstep.
- The frontend reads `addrspace(3)`. LDS globals become extra buffers,
  numbered after the kernel parameters, sized from the IR. Spec P0-1 now
  covers LDS as well.
- `examples/splitk-race`: the split-K GEMM with the trailing
  `__syncthreads()` deleted. It passes P0-3, P0-1 and P0-2, and fails P0-4.
- A fixture pair that shares LDS across two wavefronts, with and without a
  barrier, so both directions are tested in seconds.
- All four specs PASS on the real 2161-line split-K GEMM, in about two
  minutes.

### Fixed
- **Line numbers pointed at the wrong file.** A `!DILocation` inlined from a
  ROCm header carries that header's line, and the frontend printed it against
  the kernel's own file. One finding read `splitk_race.hip:679` for an
  82-line file. Each location is now resolved to its own file, and a foreign
  line is dropped.
- At -O2 the compiler drops the line table on about half the LDS accesses.
  Those sites now fall back to the last line in the same block, marked `~`.

## 0.4.0 — unreleased

A third spec. This one catches a hang.

### Added
- **Spec P0-2, barriers agree across a workgroup**
  (`lean/RKV/Spec/Barrier.lean`). Every work item of a workgroup must reach
  the same barriers, in the same order. A divergent barrier hangs the
  workgroup, and the dispatch with it. This is the AMD form of LKV's P0-2 and
  P0-6 together.
- The interpreter records `s_barrier` as an event. `Event.isStore` became
  `Event.kind`, one of `store`, `load` or `barrier`.
- Two worked examples, both from hipcc: `examples/barrier` passes all three
  specs, and `examples/barrier-bug` differs by one line. The buggy one
  **passes P0-3 and P0-1** and fails P0-2. Two specs cannot see that bug.
- 62 tests, up from 56.

### Fixed
- The parser rejected a cast that carries a flag, such as
  `zext nneg i32 %3 to i64`. Casts now tolerate flags, and six more LLVM
  attributes are recognised as noise.

## 0.3.0 — unreleased

A second spec, and a verdict for each.

### Added
- **Spec P0-1, global accesses in bounds** (`lean/RKV/Spec/Bounds.lean`).
  Every global load and store must lie wholly inside its buffer. Exact in 64
  bits, so a wrapped address is caught. Five findings.
- The interpreter records global loads as well as stores. `Event` gained
  `isStore`, and KIR gained a `load` step.
- A verdict per spec. The overall verdict is the worst of them.
- Findings print as one parseable line, through `Finding.brief` and
  `BoundsFinding.brief`.
- Fixtures: a load that reads its address from another load, which must leave
  P0-3 provable while P0-1 goes UNDECIDED.
- 56 tests, up from 44.

### Fixed
- **Marking is now atomic.** A `mark` that hit an untranslatable dependency
  left part of the graph marked, and the emitter then wrote an instruction
  whose operand had no register. A whole kernel could be refused because of
  one unrelated load.
- `LICENSE` no longer claims a Meta copyright over this project. No Meta code
  is present, so the claim was wrong. The credit lives in `NOTICE`.

### Changed
- A refused load address blocks the bounds spec only, not the coverage spec.
- `buffers` in a case file is required by `p0_1`, with a size for every
  pointer argument.

## 0.2.0 — unreleased

Loops work. The frontend no longer describes an address; the Lean layer
computes it.

### Changed
- **KIR is now blocks, not expressions** (`kir_version` 0.2). The frontend
  emits the kernel's integer and control skeleton, and `lean/RKV/Kir.lean`
  interprets it once per work item. Control flow is kept whole.
- `lean/RKV/Expr.lean` became `lean/RKV/Ops.lean`, the primitive exact-width
  operations. The expression tree and its evaluator are gone.
- A case file may set `fuel`, the number of blocks one work item may run.
  Default 100000.

### Added
- Stores inside loops verify. `tests/fixtures/loop_store` went from
  UNDECIDED to PASS, and a buggy twin FAILs with a double write.
- `Finding.runtime`, for a work item the interpreter could not finish:
  out of fuel, pointer arithmetic, a store through an integer.
- Fixtures for the new refusal boundary: an address that comes from a load.
- 44 tests, up from 34.

### Removed
- The refusals for loops, for `phi`-dependent addresses, and for
  `phi`-dependent predicates. They are no longer needed.
- Post-dominator and control-dependence analysis in the frontend. The
  interpreter follows the real branches instead.

## 0.1.0 — unreleased

First release.

### Added
- Spec **P0-3**, output coverage exactly once, with five findings:
  double write, out of region, misaligned, width mismatch, not written.
- AMDGPU LLVM IR frontend: a strict parser, and a slicer that turns every
  global store into a byte offset and a path predicate.
- Lean 4 evaluator with exact `BitVec` widths, so address wrap is modelled.
- `rkv.py` with four verdicts: PASS, FAIL, UNDECIDED, ERROR.
- Findings carry a source file and line when the IR has line tables.
- Two worked examples on gfx906: one correct split-K epilogue, one with a
  column-index bug.
- 34 tests, including every FAIL and UNDECIDED path.
- CPU-only CI. No GPU is needed to run the checker.

### Known limits
- One spec, one target family, one worked kernel shape.
- A global store inside a loop is refused.
- An address or predicate that depends on a `phi` node or a load is refused.
- A verdict covers only the launch and the argument values of the case file.
- A PASS is decided by `native_decide`, so it trusts the Lean compiler, the
  C compiler and the runtime.
