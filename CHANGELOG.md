# Changelog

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
