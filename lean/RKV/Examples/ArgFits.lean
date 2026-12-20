/-
A worked certificate for a guard against a kernel argument.

`if (i < n)` compares a register against a register, not against a
literal: `n` is an argument. Across this repository's examples every
`icmp slt` compares two registers, so a guard that only accepted a literal
limit would never have fired.

A register limit is only a limit if the certificate pins that register to
exactly one value, which `guardOk` requires and the loose case below
shows.

These are evaluations, not proofs: each uses `native_decide`. That is the
Class B half of the split, and none of them is counted among the
hand-written theorems the audit reports.
-/
import RKV.Spec.Range

namespace RKV
namespace Examples

-- `if (i < n) out[i] = ...`, with `n` a kernel argument. This is the shape
-- every real kernel guards with: a register, not a literal.
-- regs: 0 base, 1 n, 2 lx, 3 cond, 4 addr
def kArg : Kernel :=
  { nregs := 5
    init := #[(0, ⟨1, 0⟩), (1, ⟨0, 64⟩)]
    entry := 0
    blocks := #[
      { phis := #[]
        steps := #[ .assign 2 (.sym .lx)
                  , .assign 3 (.icmp .slt 32 (.reg 2) (.reg 1)) ]
        term := .br (.reg 3) 1 2 },
      { phis := #[]
        steps := #[ .assign 4 (.gep (.reg 0) (.reg 2) 32 4 0)
                  , .store 0 (.reg 4) 4 ]
        term := .ret },
      { phis := #[], steps := #[], term := .ret } ]
    sites := #["arg.hip:1"] }

def sbA : SymBounds :=
  { gx := 0, gy := 0, gz := 0, lx := 255, ly := 0, lz := 0 }
def a0 : Env :=
  #[some (0,0), some (64,64), some (0,255), some (0,1), some (0,0)]
def a1 : Env :=
  #[some (0,0), some (64,64), some (0,63), some (0,1), some (0,252)]
def esA : Envs := #[a0, a1, a0]
def bA : BufEnv := #[some 1, some 0, some 0, some 0, some 1]
def gtA : GuardTab :=
  #[[{ cond := 3, reg := 2, w := 32, lim := 64, limReg := some 1 }], [], []]

/-- The certificate is true of the register file a run starts from. -/
example : checkInit kArg (esA.at kArg.entry) noAlign bA = true := by
  native_decide
/-- And it justifies the kernel. The limit is a register, which is how
    every real kernel guards its indices. -/
example : checkKernelAt kArg sbA esA noAlign gtA bA #[256] 5 = true := by
  native_decide
/-- A limit register claimed above the guard's limit proves nothing: the
    kernel would be comparing against a value the certificate allows to
    exceed what it then relies on. -/
def aOver : Env :=
  #[some (0,0), some (0,65), some (0,255), some (0,1), some (0,0)]

example : guardOk 5 5 aOver
    { cond := 3, reg := 2, w := 32, lim := 64, limReg := some 1 }
    = false := by native_decide

/-- A limit register with no claim at all proves nothing either. -/
def aBlank : Env :=
  #[some (0,0), none, some (0,255), some (0,1), some (0,0)]

example : guardOk 5 5 aBlank
    { cond := 3, reg := 2, w := 32, lim := 64, limReg := some 1 }
    = false := by native_decide

/-- An upper bound is enough, and the lower one is free. `a < v` with
    `v ≤ lim` gives `a < lim`, which `guard_bound_le` proves, so a limit
    the walk bounds without pinning is still usable. Split-K's inner loop
    is that case: its limit is `smin K _`. -/
def aLoose : Env :=
  #[some (0,0), some (0,64), some (0,255), some (0,1), some (0,0)]

example : guardOk 5 5 aLoose
    { cond := 3, reg := 2, w := 32, lim := 64, limReg := some 1 }
    = true := by native_decide

/-- Pinned, the same guard is usable. -/
example : guardOk 5 5 a0
    { cond := 3, reg := 2, w := 32, lim := 64, limReg := some 1 }
    = true := by native_decide

end Examples
end RKV
