/-
The whole range check, on a kernel this repository compiled.

`examples/family/fill_ok.hip` is four lines of HIP:

    int i = blockIdx.x * BS + threadIdx.x;
    if (i < n) out[i] = 1.0f;

and clang turns it into a shift, an add, a signed compare against the
argument `n`, a sign extension and a `getelementptr`. The kernel below is
the frontend's own output for that file, register numbering and all, not a
kernel written to suit the checker.

The launch is two blocks of 64, `n = 65`, and `out` is 65 floats, so 260
bytes. The certificate claims an interval per register per block, a buffer
per pointer register, and one guard. `checkKernelAt` then says that every
access the kernel can perform, for every work item the launch admits, is
inside `out`.

`fill_bug.hip` is the same kernel with `i <= n`. Clang compiles that to
`icmp sgt` with the branch inverted, which this checker does not read as a
guard, so it refuses rather than answering. That refusal is the point: a
`false` here is the analysis declining, never a counterexample. Finding
the off-by-one is P0-1's job, which runs the kernel.

These are evaluations, not proofs: each uses `native_decide`. That is the
Class B half of the split, and none of them is counted among the
hand-written theorems the audit reports.
-/
import RKV.Spec.Range

namespace RKV
namespace Examples

/-- The frontend's KIR for `examples/family/fill_ok.gfx906.ll`.

    0 `out`, 1 `n`, 2 `blockIdx.x`, 3 `<< 6`, 4 `threadIdx.x`, 5 the sum,
    6 the compare, 7 its sign extension, 8 the address. -/
def kFill : Kernel :=
  { nregs := 9
    init := #[(0, ⟨1, 0⟩), (1, ⟨0, 65⟩)]
    entry := 0
    blocks := #[
      { phis := #[]
        steps := #[ .assign 2 (.sym .gx)
                  , .assign 3 (.bin .shl 32 (.reg 2) (.imm 6))
                  , .assign 4 (.sym .lx)
                  , .assign 5 (.bin .add 32 (.reg 3) (.reg 4))
                  , .assign 6 (.icmp .slt 32 (.reg 5) (.reg 1)) ]
        term := .br (.reg 6) 1 2 },
      { phis := #[]
        steps := #[ .assign 7 (.cast .sext 32 64 (.reg 5))
                  , .assign 8 (.gep (.reg 0) (.reg 7) 64 4 0)
                  , .store 0 (.reg 8) 4 ]
        term := .jmp 2 },
      { phis := #[], steps := #[], term := .ret } ]
    sites := #["fill_ok.hip:12#0"] }

/-- Two blocks of 64 work items. -/
def sbFill : SymBounds :=
  { gx := 1, gy := 0, gz := 0, lx := 63, ly := 0, lz := 0 }

/-- Before the branch. A register the kernel has not written yet still
    holds the plain integer zero, which is why the unwritten ones are
    claimed `some (0, 0)` rather than left unknown. -/
def f0 : Env :=
  #[some (0,0), some (65,65), some (0,1), some (0,64), some (0,63),
    some (0,127), some (0,1), some (0,0), some (0,0)]

/-- Inside the guard, where `i ≤ 64` and the address is at most 256. -/
def f1 : Env :=
  #[some (0,0), some (65,65), some (0,1), some (0,64), some (0,63),
    some (0,64), some (0,1), some (0,64), some (0,256)]

/-- Where the two edges meet. -/
def f2 : Env :=
  #[some (0,0), some (65,65), some (0,1), some (0,64), some (0,63),
    some (0,127), some (0,1), some (0,64), some (0,256)]

def esFill : Envs := #[f0, f1, f2]

/-- `out` and the address derived from it point into buffer 0. -/
def bFill : BufEnv :=
  #[some 1, some 0, some 0, some 0, some 0, some 0, some 0, some 0,
    some 1]

/-- The one guard: `i < n`, with `n` the kernel's own argument. -/
def gtFill : GuardTab :=
  #[[{ cond := 6, reg := 5, w := 32, lim := 65, limReg := some 1 }],
    [], []]

/-- 65 floats. -/
def szFill : BufSizes := #[260]

example : checkInit kFill (esFill.at kFill.entry) noAlign bFill = true := by
  native_decide

/-- The whole claim: every access this compiled kernel can perform, for
    every work item two blocks of 64 admit, is inside `out`. -/
example : checkKernelAt kFill sbFill esFill noAlign gtFill bFill szFill 9 = true := by
  native_decide

/-- One float short, and the check refuses. -/
example : checkKernelAt kFill sbFill esFill noAlign gtFill bFill #[256] 9 = false := by
  native_decide

/-- Without the guard there is nothing to bound `i` by, and the address
    could run to 508. -/
example : checkKernelAt kFill sbFill esFill noAlign #[[], [], []] bFill szFill 9
    = false := by native_decide

/-- A third block of work items would reach past the buffer, and the
    certificate stops being true of the kernel. -/
example : checkKernelAt kFill { sbFill with gx := 2 } esFill noAlign gtFill bFill
    szFill 9 = false := by native_decide

end Examples
end RKV
