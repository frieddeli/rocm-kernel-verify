# Contributing

## Ground rules

1. The frontend translates exactly or refuses. A new construct must either be
   modelled exactly, or raise `Refusal`. Never approximate.
2. Every new spec gets a negative test. A verifier that can only say PASS is
   worthless.
3. Keep the Lean layer dependency-free: core Lean 4 only, no Mathlib, no Lake.
4. Keep the Python layer dependency-free: standard library only.
5. State the trust base of anything new. If it uses `native_decide`, say so.

## Before you open a pull request

```bash
python3 tests/run_tests.py          # everything, about 12 minutes
python3 tests/run_tests.py --fast   # skips Lean, a few seconds
make -C host check                  # the capture library, no ROCm needed
```

All checks must pass, including the FAIL and UNDECIDED ones. The full run is
slow because the race spec walks every work item of every workgroup; that is
the work, not waste.

## Adding a spec

1. Write the Lean spec in `lean/RKV/Spec/`, with a `Finding` case per way it
   can be violated.
2. Extend KIR only if the spec needs more than the current sites. Keep the
   change additive and bump `kir_version`. If the question cannot be answered
   from the LLVM IR at all, say so in the spec document and read the stage
   that does hold the evidence, as P0-5 reads the ISA through
   `frontend/isa.py` and WIR. Do not answer a question the input cannot
   support.
3. Add one worked example that passes and one that fails, each with a real
   `.ll` file from a real compiler.
4. Document the spec in `docs/specs.md`, including what a PASS does not mean.

## Adding IR support

Extend `frontend/llir.py` to parse the instruction, then
`frontend/slicing.py` to translate it. Add a fixture under `tests/fixtures/`.
If the instruction can appear in an address but cannot be modelled exactly,
add it to the refusal list in `README.md` instead.

## Proving something by hand

`lean/RKV/WirProofs.lean` holds the theorems that carry no axiom beyond
Lean's own three. Add to it when a spec's correctness rests on a property
that is currently only a comment, and list the theorem in `CLASS_A` in
`rkv.py` so `rkv.py audit` checks it.

Two rules:

- No `native_decide` and no `sorry` in that file. The audit fails on either,
  and that is the whole point of keeping the file separate.
- State the property about a named function. If the step you want to talk
  about is inline in a larger definition, pull it out first, as `bumpReg`
  and `waitReg` were pulled out of `bump` and `applyWait`.

## Adding ISA support

Extend `frontend/isa.py`. An opcode needs three answers: which registers it
names, whether it is a memory operation and on which counter, and, for an
`s_waitcnt`, the counts. Add the opcode to `classify` if it touches a
counter. An opcode the parser cannot read exactly must raise `IsaRefusal`,
which becomes `UNDECIDED`. It must never be ignored, because an ignored
memory operation makes a wait look sufficient when it is not.

## Versions

- `lean-toolchain` pins Lean. Changing it is a deliberate change, because
  `native_decide` names its axiom differently across Lean versions, and the
  report checks that name.
- CI pins the elan release. Bump it on purpose, not by accident.
