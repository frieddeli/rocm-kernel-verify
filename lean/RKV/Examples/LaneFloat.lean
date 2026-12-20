/-
  Two lanes, one LDS byte, one instruction, and a **float**.

  P0-6 reports a fault when two lanes of one wavefront write one byte at
  one instruction with different values. For an integer that is right:
  every reader of the byte sees the difference as a difference in the
  number.

  A float is not so simple. `0.0` and `-0.0` have different bits and are
  the same number. Two `nan` payloads have different bits and both read
  as `nan`. A reader of the float sees one value; a reader of the bytes
  does not. Calling that a fault says more than is true, and calling it a
  pass says more than is true as well. It is undecided.

  The kernels here are hand-written, and they are not compiler output.
  No kernel in this repository stores two patterns of one float to one
  byte, so there was nothing compiled to measure. The addressing is
  copied from `examples/lane-conflict`, which is compiler output, and
  only the stored value is new.
-/
import RKV.Spec.Bounds
import RKV.Spec.Race
import RKV.Spec.Coverage

namespace RKV.Examples

def flLaunch : Launch :=
  { gridX := 1, gridY := 1, gridZ := 1,
    blockX := 64, blockY := 1, blockZ := 1 }

def flSizes : Array Nat := #[256, 0, 256]

def flMap : LdsMap :=
  { starts := #[0, 0, 0], sizes := flSizes, total := 256 }

/-- One LDS store, at one address, by every lane. The stored value is
    `(lx &&& 1) <<< sh`: lane 0 stores all zero bits, lane 1 stores one
    bit at position `sh`. With `sh = 31` that is `0.0` against `-0.0`.
    With `sh = 30` it is `0.0` against `2.0`. -/
def flKernel (sh : Nat) (fpw : Nat) : Kernel :=
  { nregs := 5
  , init := #[(2, ⟨3, 0⟩)]
  , entry := 0
  , blocks := #[
    { phis := #[]
    , steps := #[
        .assign 3 (.sym .lx),
        .assign 4 (.bin .and_ 32 (.reg 3) (.imm 1)),
        .assign 1 (.bin .shl 32 (.reg 4) (.imm (BitVec.ofNat 64 sh))),
        .ldsStore 0 (.reg 2) 4 (some (.reg 1))]
    , term := .ret }
    ]
  , sites := #["lane_float#0"]
  , laneDep := #[LaneDep.varying]
  , fpWidth := #[fpw] }

def flVerdict (sh fpw : Nat) : Option RaceFinding :=
  laneConflicts (flKernel sh fpw) flLaunch flMap 64 4 100000

/-- `0.0` against `-0.0`, read as a 32-bit float: the same number in two
    patterns. Undecided, because the byte's contents are still
    unspecified and a reader of the bytes would see it. -/
example : (flVerdict 31 32).isSome = true := by native_decide

/-- The same store read as an integer: a fault, as it should be. -/
example : (flVerdict 31 0).isSome = true := by native_decide

-- And the two answers are different findings, not the same one twice.
#eval raceBriefOf (flVerdict 31 32)
#eval raceBriefOf (flVerdict 31 0)

-- `0.0` against `2.0` is a real difference, and stays a fault even when
-- the site is read as a float. The fix does not blind the checker.
#eval raceBriefOf (flVerdict 30 32)

end RKV.Examples
