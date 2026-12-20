/-
A worked certificate for a kernel that is in bounds only because it checks
its own index.

`rangeSoundAt` is the per-block version of P0-7's verdict, and the whole
point of it is the guard: a kernel like this one gets no verdict from a
single certificate, because one environment cannot say "and here `lx` is
below 64". The certificate below checks, and the same certificate with no
guard claimed does not, which is the only evidence that the refinement
does any work.

These are evaluations, not proofs: each uses `native_decide`, so each
rests on the compiler. That is the Class B half of the split, and none of
them is counted among the hand-written theorems the audit reports. The
theorem they protect, `rangeSoundAt`, is Class A and uses no such axiom.
-/
import RKV.Spec.Range

namespace RKV
namespace Examples

-- 256 work items, a 256-byte buffer, and a guard: `if (lx < 64) out[lx] = x`.
-- Without reading the guard, lx*4 reaches 1020 and the store is out of
-- bounds. With it, the store is exactly in bounds.
def kG : Kernel :=
  { nregs := 4
    init := #[(0, ⟨1, 0⟩)]
    entry := 0
    blocks := #[
      { phis := #[]
        steps := #[ .assign 1 (.sym .lx)
                  , .assign 2 (.icmp .slt 32 (.reg 1)
                      (.imm (BitVec.ofNat 64 64))) ]
        term := .br (.reg 2) 1 2 },
      { phis := #[]
        steps := #[ .assign 3 (.gep (.reg 0) (.reg 1) 32 4 0)
                  , .store 0 (.reg 3) 4 ]
        term := .ret },
      { phis := #[], steps := #[], term := .ret } ]
    sites := #["guard.hip:1"] }

def sbG : SymBounds :=
  { gx := 0, gy := 0, gz := 0, lx := 255, ly := 0, lz := 0 }
def e0 : Env := #[some (0,0), some (0,255), some (0,1), some (0,0)]
def e1 : Env := #[some (0,0), some (0,63),  some (0,1), some (0,252)]
def esG : Envs := #[e0, e1, e0]
def gtG : GuardTab :=
  #[[{ cond := 2, reg := 1, w := 32, lim := 64 }], [], []]
def bG : BufEnv := #[some 1, some 0, some 0, some 1]
def szG : BufSizes := #[256]

/-- The certificate is true of the register file a run starts from. -/
example : checkInit kG (esG.at kG.entry) noAlign bG = true := by native_decide
/-- And it justifies the kernel, guard and all. -/
example : checkKernelAt kG sbG esG noAlign gtG bG szG 4 = true := by native_decide
/-- The same kernel with no guard claimed. The `then` edge cannot narrow,
    so the certificate is refused: this is the evidence that the
    refinement does any work. -/
example : checkKernelAt kG sbG esG noAlign #[[], [], []] bG szG 4
    = false := by native_decide
/-- The guard does not rescue a buffer that is really too small. -/
example : checkKernelAt kG sbG esG noAlign gtG bG #[252] 4 = false := by
  native_decide
/-- A guard naming the wrong register proves nothing. -/
example : checkKernelAt kG sbG esG noAlign #[[{ cond := 2, reg := 3, w := 32, lim := 64 }], [], []]
    bG szG 4 = false := by native_decide

/-- An unsigned guard does not match a signed comparison, so the block
    does not prove it. Clang emits `icmp slt` for a plain `int` index. -/
example : checkKernelAt kG sbG esG noAlign #[[{ cond := 2, reg := 1, w := 32, lim := 64, signed := false }],
      [], []] bG szG 4 = false := by native_decide

/-- The soundness-critical refusal. If the register's claimed range
    reaches the sign bit, a signed comparison reads it as negative: it
    would compare below the limit while being far above it. -/
def eBad : Env :=
  #[some (0, 0), some (0, 2147483648), some (0, 1), some (0, 0)]

example : guardOk 4 4 eBad { cond := 2, reg := 1, w := 32, lim := 64 }
    = false := by native_decide

/-- The same guard is usable when the range stays below the sign bit. -/
example : guardOk 4 4 e0 { cond := 2, reg := 1, w := 32, lim := 64 }
    = true := by native_decide

/-- A limit at the sign bit is refused for the same reason. -/
example : guardOk 4 4 e0
    { cond := 2, reg := 1, w := 32, lim := 2147483648 } = false := by
  native_decide

end Examples
end RKV
