import RKV.Spec.Linear

/-!
# A bound that holds for every `n`, not for a list of them

`RKV.Examples.FillOk` settles one launch of `fill_ok`, and the family
path settles seven. This file settles the arithmetic that a **range**
needs: the same claim with `n` left as a variable.

The kernels are the repository's own pair.

* `fill_ok` writes with `i < n`, so the last byte it touches is
  `4 * n - 4`, and the buffer is `4 * n` bytes.
* `fill_bug` writes with `i <= n`, so the last byte it touches is
  `4 * n`, which is one element past the end.

Both bounds move with `n`. No constant separates them, which is why
`RKV.Spec.Range` cannot tell these two apart over a range, and why the
bounds here are linear forms instead.

Everything in this file is an evaluation, so it is Class B and the audit
never counts it. The theorems it leans on are in `RKV.Spec.Linear`.
-/

namespace RKV.Examples.RangeOfLaunches

open RKV

/-- The buffer `fill_ok` is given: `4 * n` bytes, where `n` is the
    launch's first scalar argument. -/
def sizeN : LinB := { const := 0, coeff := #[4] }

/-- The byte offset `fill_ok` reaches. The guard `i < n` holds the index
    at `n - 1`, so the offset stops at `4 * n - 4`. -/
def offOk : LinB := { const := -4, coeff := #[4] }

/-- The byte offset `fill_bug` reaches. The guard `i <= n` lets the index
    reach `n`, so the offset reaches `4 * n`. -/
def offBug : LinB := { const := 0, coeff := #[4] }

/-- A four-byte store at `fill_ok`'s offset fits, whatever `n` is. -/
example : accessFits offOk 4 sizeN = true := by native_decide

/-- The same store at `fill_bug`'s offset does not. -/
example : accessFits offBug 4 sizeN = false := by native_decide

/-- The claim that `Range` cannot make: `n` is a variable, so this one
    theorem covers every launch rather than a list of them. -/
theorem ok_for_every_n (n : Nat) (o : Nat)
    (ho : (o : Int) ≤ offOk.eval #[n]) :
    (o : Int) + 4 ≤ sizeN.eval #[n] :=
  accessFits_sound (by native_decide) #[n] o ho

/-- Read the bounds back at a few sizes, to show they move with `n`.
    These are the family members `FillOk` settles one at a time. -/
example : offOk.eval #[1] = 0 := by native_decide
example : sizeN.eval #[1] = 4 := by native_decide
example : offOk.eval #[100000] = 399996 := by native_decide
example : sizeN.eval #[100000] = 400000 := by native_decide

/-- A bound that mentions no argument is just a constant, which is what
    `Range` works with. The two domains agree there. -/
example : (LinB.ofNat 64).eval #[7] = 64 := by native_decide

/-- The comparison is incomplete on purpose. `2 * n` is below `n * n` for
    every `n` above two, but no term-by-term reading shows it, and this
    domain has no `n * n` to compare against. Declining costs a verdict,
    never a wrong verdict. -/
example : LinB.le { const := 0, coeff := #[2] }
    { const := 0, coeff := #[1] } = false := by native_decide

/-- A larger constant with a smaller coefficient is also declined, for
    the same reason: the answer depends on `n`. -/
example : LinB.le { const := 100, coeff := #[1] }
    { const := 0, coeff := #[2] } = false := by native_decide

/-! ## The whole claim, from the guard to the buffer

The bounds above are written by hand. These read the kernel's own shape
instead: argument 0 is `n`, the element is four bytes, the store is four
bytes wide, and the buffer is `4 * n`. -/

/-- `fill_ok`: `i < n`, four-byte elements, a four-byte store. Fits. -/
example : guardedAccessFits 0 4 0 4 sizeN = true := by native_decide

/-- Eight-byte elements in the same `4 * n` buffer do not fit, because
    the buffer is sized in the smaller element. -/
example : guardedAccessFits 0 8 0 8 sizeN = false := by native_decide

/-- One element of slack past the start does not fit either: the guard
    bounds the index, so a constant offset pushes the last byte out. -/
example : guardedAccessFits 0 4 4 4 sizeN = false := by native_decide

/-- Nor does a wide access at a narrow stride. -/
example : guardedAccessFits 0 4 0 8 sizeN = false := by native_decide

/-- The statement in full, for every launch at once.

    Nothing here is fixed: `n` is a variable, the register file is a
    variable, and so is the index. The hypotheses are the kernel's own
    structure, and the conclusion is that the store stays in the buffer.
    This is the claim `RKV.Spec.Range` cannot make. -/
theorem in_bounds_for_every_n (n : Nat) (regs : Array Val)
    (p : ArgPin) (idx : Nat) (hp : p.holds #[n] regs) (harg : p.arg = 0)
    (hlt : regs[idx]!.v.toNat < regs[p.reg]!.v.toNat) :
    ((regs[idx]!.v.toNat * 4 + 0 : Nat) : Int) + 4 ≤ sizeN.eval #[n] :=
  guardedAccessFits_sound (by native_decide) #[n] hp harg hlt

end RKV.Examples.RangeOfLaunches
