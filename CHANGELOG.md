# Changelog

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
