/-
A loop-carried address, bounded by the loop's own guard.

The kernel below is split-K's inner loop, cut to the part that matters. A
counter enters a block from two places at once: from outside with its
starting value, and from the block's own back edge with whatever the last
pass produced. The counter runs 0, 256, 512, ... while `counter < 1792`
holds, so it reaches 2047, and the address takes `counter >>> 5` times
four bytes, which is 252. A 256-byte buffer holds it, and the check below
says so.

Four pieces make that work, and all four are proved in `Spec/Range.lean`:

  * `edgeEnv` names what each edge delivers, and `checkPhiAt` reads each
    phi arm in the environment its own edge sends rather than in the
    block's. A block's environment has to cover the pass that leaves the
    loop, so reading the back arm in it made a growing counter unbounded
    by construction.
  * `reDerive` reads the block's steps again under the edge's refinement,
    so a value computed from the guarded register is bounded too. Here
    that takes `counter + 256` from 2303 to 2047.
  * `reReadable` is the side condition that makes re-reading sound: no
    later step overwrites what an earlier one read or wrote, and no step
    reads the register it writes. Static single assignment makes all
    three true, and the check asks rather than assuming.
  * `ivLshr` divides the bound by a pinned shift amount, which is what
    turns a counter of 2047 into an index of 63.

Take the guard away and nothing bounds the counter: the same certificate
is then refused. Take four bytes off the buffer and it is refused too. A
bound that survived either would be a bound the kernel never earned.

These are evaluations, not proofs: each uses `native_decide`. That is the
Class B half of the split, and none of them is counted among the
hand-written theorems the audit reports.
-/
import RKV.Spec.Range

namespace RKV
namespace Examples

/-- Split-K's inner loop, cut to the carried address.

    0 the base pointer, 1 the carried counter, 2 its shift, 3 the sign
    extension, 4 the address, 5 the next counter, 6 the compare. -/
def kLoop : Kernel :=
  { nregs := 7
    init := #[(0, ⟨1, 0⟩)]
    entry := 0
    blocks := #[
      { phis := #[], steps := #[], term := .jmp 1 },
      { phis := #[{ dst := 1, arms := #[(0, .imm 0), (1, .reg 5)] }]
        steps := #[ .assign 2 (.bin .lshr 32 (.reg 1) (.imm 5))
                  , .assign 3 (.cast .zext 32 64 (.reg 2))
                  , .assign 4 (.gep (.reg 0) (.reg 3) 64 4 0)
                  , .load 0 (.reg 4) 4
                  , .assign 5 (.bin .add 32 (.reg 1) (.imm 256))
                  , .assign 6 (.icmp .ult 32 (.reg 1) (.imm 1792)) ]
        term := .br (.reg 6) 1 2 },
      { phis := #[], steps := #[], term := .ret } ]
    sites := #["splitk.hip:31#0"] }

/-- One block of one work item. The loop, not the launch, is the point. -/
def sbLoop : SymBounds :=
  { gx := 0, gy := 0, gz := 0, lx := 0, ly := 0, lz := 0 }

/-- Before the loop. -/
def l0 : Env :=
  #[some (0,0), some (0,0), some (0,0), some (0,0), some (0,0),
    some (0,0), some (0,0)]

/-- Inside the loop. The counter reaches 2047, because the last pass
    enters with 1791 at most and adds 256. The next counter is claimed up
    to 2303: the block's claim must hold of every step for every pass,
    and the pass that leaves the loop computes it without the guard. The
    shift divides by 32, so the index is 63 and the address 252. -/
def l1 : Env :=
  #[some (0,0), some (0,2047), some (0,63), some (0,63), some (0,252),
    some (0,2303), some (0,1)]

/-- After it. -/
def l2 : Env :=
  #[some (0,0), some (0,2047), some (0,63), some (0,63), some (0,252),
    some (0,2303), some (0,1)]

def esLoop : Envs := #[l0, l1, l2]

/-- The base pointer and the address derived from it point into the one
    buffer. -/
def bLoop : BufEnv :=
  #[some 1, some 0, some 0, some 0, some 1, some 0, some 0]

/-- 64 floats. -/
def szLoop : BufSizes := #[256]

/-- The loop's own guard, on the edge that returns to the loop. -/
def gLoop : Guard :=
  { cond := 6, reg := 1, w := 32, lim := 1792, limReg := none,
    signed := false }

def gtLoop : GuardTab := #[[], [gLoop], []]

example : checkInit kLoop (esLoop.at kLoop.entry) noAlign bLoop = true := by
  native_decide

/-- The back edge carries the guard: the counter is 1791 on it, not the
    2047 the block as a whole has to allow. -/
example : (edgeEnv sbLoop noAlign kLoop esLoop gtLoop kLoop.nregs 7 1 1).at 1
    = some (0, 1791) := by native_decide

/-- And the next counter is re-derived from it, so the value the edge
    really carries is bounded too. The block's own claim is 2303. -/
example : (edgeEnv sbLoop noAlign kLoop esLoop gtLoop kLoop.nregs 7 1 1).at 5
    = some (256, 2047) := by native_decide

/-- **The claim: the loop-carried load is inside the buffer, on every
    pass the guard admits.** -/
example : checkKernelAt kLoop sbLoop esLoop noAlign gtLoop bLoop szLoop 7
    = true := by native_decide

/-- Four bytes short and the check refuses: the load reaches 256. -/
example : checkKernelAt kLoop sbLoop esLoop noAlign gtLoop bLoop #[252] 7
    = false := by native_decide

/-- Without the guard nothing bounds the counter, and the edge carries
    the block's own claim. -/
example : (edgeEnv sbLoop noAlign kLoop esLoop #[[], [], []] kLoop.nregs 7 1 1).at 1
    = some (0, 2047) := by native_decide

/-- So the same certificate is refused. -/
example : checkKernelAt kLoop sbLoop esLoop noAlign #[[], [], []] bLoop szLoop 7
    = false := by native_decide

/-- The shift is what makes the address fit. Claim the index at the
    counter's own bound, as a walk that kept the bound through the shift
    would, and the certificate stops being true of the kernel. -/
example : checkKernelAt kLoop sbLoop
    #[l0, #[some (0,0), some (0,2047), some (0,2047), some (0,2047),
            some (0,8188), some (0,2303), some (0,1)], l2]
    noAlign gtLoop bLoop szLoop 7 = false := by native_decide

/-- A block whose steps cannot be read again is not re-derived. Reading
    the register a step writes is one way to fail that condition. -/
example : reReadable
    [ .assign 1 (.bin .add 32 (.reg 1) (.imm 1)) ] = false := by
  native_decide

/-- And so is a later step overwriting what an earlier one read. -/
example : reReadable
    [ .assign 2 (.bin .add 32 (.reg 1) (.imm 1))
    , .assign 1 (.const 0) ] = false := by native_decide

/-- The loop's own steps pass it, because clang emits static single
    assignment. -/
example : reReadable (kLoop.blocks[1]!).steps.toList = true := by
  native_decide

end Examples
end RKV
