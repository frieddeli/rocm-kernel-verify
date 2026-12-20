/-
A worked certificate for P0-7, kept so the whole-range result cannot
quietly become vacuous.

`rangeSound` says that a kernel whose certificate checks never reads or
writes outside its buffers. That statement is worth nothing if no
certificate ever checks, and a checker that always answered `false` would
satisfy the theorem perfectly. The kernel and the certificate below check,
and the four variants below them do not, which is the only evidence that
the check separates the two cases.

These are evaluations, not proofs: each uses `native_decide`, so each
rests on the compiler. That is the Class B half of the split, and none of
them is counted among the hand-written theorems the audit reports. The
theorem they protect, `rangeSound`, is Class A and uses no such axiom.
-/
import RKV.Spec.Range

namespace RKV
namespace Examples

/-- Store 4 bytes at `base + lx * 4`. One workgroup of 64 work items
    writes a 256-byte buffer exactly, so the kernel needs no guard. -/
def kFits : Kernel :=
  { nregs := 3
    init := #[(0, ⟨1, 0⟩)]
    entry := 0
    blocks := #[ { phis := #[]
                   steps := #[ .assign 1 (.sym .lx)
                             , .assign 2 (.gep (.reg 0) (.reg 1) 32 4 0)
                             , .store 0 (.reg 2) 4 ]
                   term := .ret } ]
    sites := #["fits.hip:1"] }

/-- The launch: 1 workgroup, 64 work items. -/
def sbFits : SymBounds :=
  { gx := 0, gy := 0, gz := 0, lx := 63, ly := 0, lz := 0 }

/-- The certificate: `lx` is 0..63, so the address is 0..252. -/
def ivFits : Env := #[some (0, 0), some (0, 63), some (0, 252)]
def bufFits : BufEnv := #[some 1, some 0, some 1]
def szFits : BufSizes := #[256]

/-- The certificate is true of the register file a run starts from. -/
example : checkInit kFits ivFits noAlign bufFits = true := by native_decide

/-- And it justifies the kernel. This is the one that matters: it is what
    stops `rangeSound` from being a statement about nothing. -/
example : checkKernel kFits sbFits ivFits noAlign bufFits szFits = true := by
  native_decide

/-- A buffer one element too small is refused. -/
example : checkKernel kFits sbFits ivFits noAlign bufFits #[252] = false := by
  native_decide

/-- A larger grid changes nothing here, because the kernel never reads the
    workgroup id. -/
example : checkKernel kFits { sbFits with gx := 63 } ivFits noAlign bufFits szFits
    = true := by native_decide

/-- A certificate that understates the range is refused, because the step
    check compares it against what the transfer function gives. -/
example : checkKernel kFits sbFits #[some (0, 0), some (0, 63), some (0, 4)] noAlign
    bufFits szFits = false := by native_decide

/-- A wider launch needs a wider claim, and that claim no longer fits the
    buffer, so the kernel is refused rather than passed. -/
example : checkKernel kFits { sbFits with lx := 64 }
    #[some (0, 0), some (0, 64), some (0, 256)] noAlign bufFits szFits
    = false := by
  native_decide

end Examples
end RKV
