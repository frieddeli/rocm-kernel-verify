/-
A worked certificate for a guard as the compiler leaves it.

`if (lx < 64 && ly < 4)` does not survive compilation as two branches. It
becomes two comparisons combined by a `sel`, feeding one branch, so the
register the branch reads is not either comparison's result. `forcedNz`
walks the block backwards from that register and collects what a non-zero
flag forces, which is how both comparisons are read.

These are evaluations, not proofs: each uses `native_decide`. That is the
Class B half of the split, and none of them is counted among the
hand-written theorems the audit reports.
-/
import RKV.Spec.Range

namespace RKV
namespace Examples

-- `if (lx < 64 && ly < 4)`, as the compiler leaves it: two comparisons
-- combined by a sel, feeding one branch.
-- regs: 0 base, 1 lx, 2 ly, 3 c1, 4 c2, 5 pred, 6 addr
def kTwo : Kernel :=
  { nregs := 7
    init := #[(0, ⟨1, 0⟩)]
    entry := 0
    blocks := #[
      { phis := #[]
        steps := #[ .assign 1 (.sym .lx)
                  , .assign 2 (.sym .ly)
                  , .assign 3 (.icmp .slt 32 (.reg 1)
                                (.imm (BitVec.ofNat 64 64)))
                  , .assign 4 (.icmp .slt 32 (.reg 2)
                                (.imm (BitVec.ofNat 64 4)))
                  , .assign 5 (.sel (.reg 3) (.reg 4) (.imm 0)) ]
        term := .br (.reg 5) 1 2 },
      { phis := #[]
        steps := #[ .assign 6 (.gep (.reg 0) (.reg 1) 32 4 0)
                  , .store 0 (.reg 6) 4 ]
        term := .ret },
      { phis := #[], steps := #[], term := .ret } ]
    sites := #["two.hip:1"] }

def sbTwo : SymBounds :=
  { gx := 0, gy := 0, gz := 0, lx := 255, ly := 255, lz := 0 }
def t0 : Env := #[some (0,0), some (0,255), some (0,255),
                  some (0,1), some (0,1), some (0,1), some (0,0)]
def t1 : Env := #[some (0,0), some (0,63), some (0,3),
                  some (0,1), some (0,1), some (0,1), some (0,252)]
def esTwo : Envs := #[t0, t1, t0]
def bTwo : BufEnv := #[some 1, some 0, some 0, some 0, some 0, some 0, some 1]
-- Each guard names its own comparison's register, not the branch's flag.
def gtTwo : GuardTab :=
  #[[{ cond := 3, reg := 1, w := 32, lim := 64 },
     { cond := 4, reg := 2, w := 32, lim := 4 }], [], []]

/-- The certificate is true of the register file a run starts from. -/
example : checkInit kTwo (esTwo.at kTwo.entry) noAlign bTwo = true := by
  native_decide
/-- And it justifies the kernel. Both comparisons are read, through the
    `sel` that combines them. -/
example : checkKernelAt kTwo sbTwo esTwo noAlign gtTwo bTwo #[256] 7 = true := by
  native_decide
/-- Drop the second guard and `ly` is no longer bounded, so the edge
    check fails. -/
example : checkKernelAt kTwo sbTwo esTwo noAlign #[[{ cond := 3, reg := 1, w := 32, lim := 64 }], [], []]
    bTwo #[256] 7 = false := by native_decide
/-- A guard whose flag the branch does not force proves nothing. -/
example : checkKernelAt kTwo sbTwo esTwo noAlign #[[{ cond := 6, reg := 1, w := 32, lim := 64 }], [], []]
    bTwo #[256] 7 = false := by native_decide

end Examples
end RKV
