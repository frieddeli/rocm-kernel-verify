# Actions log

## 0.1.0 — released 2026-12-18
Expression slicing. Each global store became a closed address expression and a
path predicate. Simple and fast, but it refused every store inside a loop.

## 0.2.0 — in progress: KIR blocks and a Lean interpreter

Why: the v0.1 slicer cannot express a loop-carried address, so it refused
stores inside loops and every `phi`-dependent address. Stream-K epilogues are
exactly that shape. Patching the expression slicer cannot fix this. The
address has to be computed, not described.

Plan, in order:

1. `lean/RKV/Ops.lean`  -- primitive exact-width operations (was Expr.lean).
2. `lean/RKV/Kir.lean`  -- KIR data types and a fuel-bounded interpreter that
   runs the kernel's integer and control skeleton for one work item.
3. `frontend/slicing.py` -- emit a backward program slice as KIR blocks:
   keep every instruction that feeds a global store address, a store
   predicate or a branch condition; drop the rest.
4. `frontend/emit_lean.py` -- emit the KIR structure instead of expressions.
5. `lean/RKV/Spec/Coverage.lean` -- run the interpreter per work item and
   check coverage over the store events it reports.
6. Examples: a loop-carried store that must PASS, and a buggy twin that must
   FAIL. Flip `tests/fixtures/loop_store` from UNDECIDED to PASS.

Status: step 1 started.

Status: done. All six steps complete.

Result: 44 tests pass. The worked example still PASSes. The loop fixture
went from UNDECIDED to PASS, and its buggy twin FAILs with a double write.
The slice is 117 steps and 40 blocks, from 2,161 lines of IR.

New refusal boundary: a load-derived address. Loops, phis and arbitrary
control flow are no longer refused.
