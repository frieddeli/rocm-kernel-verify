/-
How far a loop-carried address gets, and the one step that is left.

The kernel below is split-K's inner loop, cut to the part that matters. A
counter enters a block from two places at once: from outside with its
starting value, and from the block's own back edge with whatever the last
pass produced. The counter runs 0, 256, 512, ... while `counter < 1792`
holds, so it reaches 2047, and the address takes `counter >>> 5` times
four bytes, which is 252. A 256-byte buffer holds it.

The checker used to read every phi arm in the block's own environment,
whichever edge it arrived on, so the back arm was `counter + 256` against
a claim for `counter` and no certificate could ever satisfy it. That is
fixed: `edgeEnv` names what each edge delivers, `checkPhiAt` reads each
arm in its own edge's environment, and the back edge here now carries the
guard it passed. The examples below evaluate it: on the back edge the
counter is 1791 rather than 2047.

One step is left. The refinement bounds the register the guard names, and
nothing else. The back edge carries `counter + 256`, which is still
claimed 2303, because the step that computes it ran before the branch was
taken and is not re-read afterwards. Re-deriving a block's steps under
its own outgoing guard is what would close this, and it needs a side
condition the checker does not yet ask for: that no later step overwrites
an operand an earlier one read. `provesGuard` already asks exactly that
question of a guard's own registers, through `leaves`, so the machinery
to ask it of every step exists.

Three other pieces are in place and proved, in `Spec/Range.lean`: a right
shift by a pinned amount divides the bound (`ivLshr_sound`), a bitwise or
of two `k`-bit values stays under `2 ^ k` (`ivOr_sound`), and a limit held
in a register needs only an upper bound (`guard_bound_le`). Together they
are what turns 2047 into 252 rather than leaving it at 2047, and what
lets split-K's `smin K _` serve as a limit.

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

example : checkInit kLoop (esLoop.at kLoop.entry) bLoop = true := by
  native_decide

/-- The back edge now carries the guard. The counter is 1791 on it, not
    the 2047 the block as a whole has to allow. -/
example : (edgeEnv kLoop esLoop gtLoop kLoop.nregs 7 1 1).at 1
    = some (0, 1791) := by native_decide

/-- The next counter is not re-derived from it, so it keeps the block's
    own claim. This is the step that is left. -/
example : (edgeEnv kLoop esLoop gtLoop kLoop.nregs 7 1 1).at 5
    = some (0, 2303) := by native_decide

/-- 1791 plus 256 is 2047, which is what the counter's claim allows. So
    the one missing derivation is the whole distance. -/
example : (1791 : Nat) + 256 = 2047 := by native_decide

/-- Until it is there, the claim that is true of the kernel is refused. -/
example : checkKernelAt kLoop sbLoop esLoop gtLoop bLoop szLoop 7
    = false := by native_decide

/-- The arm is what fails, and only the arm. -/
example : checkPhiAt kLoop esLoop gtLoop kLoop.nregs 7 1
    { dst := 1, arms := #[(0, .imm 0), (1, .reg 5)] } = false := by
  native_decide

/-- Claiming the next counter no larger than the counter satisfies the
    arm, and is false of the step that produces it, so the whole check
    still refuses. A gap in what the checker can express is never a way
    to get a certificate past it. -/
example : checkKernelAt kLoop sbLoop
    #[l0, #[some (0,0), some (0,2047), some (0,63), some (0,63),
            some (0,252), some (0,2047), some (0,1)], l2]
    gtLoop bLoop szLoop 7 = false := by native_decide

/-- Without any guard the edge carries nothing, and the counter keeps the
    block's claim. -/
example : (edgeEnv kLoop esLoop #[[], [], []] kLoop.nregs 7 1 1).at 1
    = some (0, 2047) := by native_decide

end Examples
end RKV
