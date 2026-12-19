import RKV.Kir
import RKV.Spec.Range

/-!
# Bounds that depend on the launch's own arguments

`RKV.Spec.Range` bounds a register by a number. That settles one launch:
the grid, the block and the argument values are all fixed before the
certificate is built, so every bound is a constant.

It cannot settle a **range** of launches. The example the roadmap names
is `fill_ok`, which writes `n` elements into a buffer of `n` elements.
Over a range of `n` the address and the buffer both grow, and a constant
bound on either is either wrong for large `n` or useless for small `n`.
The claim that holds is relational: the address stays under `4 * n`,
whatever `n` is.

This module bounds a register by a **linear form** in the launch's scalar
arguments instead. `4 * n - 4` is such a form, and so is the buffer size
`4 * n`, so the two can be compared without knowing `n`.

The comparison is deliberately incomplete. `LinB.le` says yes only when
it can see the inequality term by term, which misses true inequalities
that need arithmetic between terms. Missing one costs a verdict, never a
wrong verdict: the whole module only ever concludes that an access is in
bounds, so a comparison that declines leaves the access unproved.
-/

namespace RKV

/-- A bound of the form `const + Σ coeff[i] * param[i]`.

    The constant is an `Int` because a guard against an argument gives a
    bound one below it: `i < n` yields `i ≤ n - 1`, which is `n` with a
    constant of `-1`. The coefficients are `Nat` because a parameter's
    value is a `Nat` and nothing here needs to subtract one parameter
    from another. -/
structure LinB where
  const : Int
  coeff : Array Nat := #[]
  deriving Repr, Inhabited, DecidableEq

namespace LinB

/-- The bound's value, once the arguments are known. -/
def eval (b : LinB) (vals : Array Nat) : Int :=
  b.coeff.size.fold (init := b.const) fun i _ acc =>
    acc + (b.coeff.getD i 0 : Int) * (vals.getD i 0 : Int)

/-- A constant bound, which is what `Range` already handles. -/
def ofNat (n : Nat) : LinB := { const := (n : Int) }

@[simp] theorem eval_ofNat (n : Nat) (vals : Array Nat) :
    (ofNat n).eval vals = (n : Int) := rfl

/-- Term by term, which is sufficient but not necessary.

    Every parameter is a `Nat`, so a larger coefficient can only make a
    bound larger. That is the whole argument, and it is why this needs to
    know nothing about the arguments' values. -/
def le (a b : LinB) : Bool :=
  a.const ≤ b.const
    && (List.range (max a.coeff.size b.coeff.size)).all fun i =>
        (a.coeff.getD i 0).ble (b.coeff.getD i 0)

/-- A bound with no parameters in it is just its constant, so a constant
    bound never needs the arguments. -/
theorem eval_const_of_empty {b : LinB} (h : b.coeff.size = 0)
    (vals : Array Nat) : b.eval vals = b.const := by
  simp only [eval]
  rw [h]
  rfl

/-- Reading past a bound's coefficients gives zero, which is what makes
    comparing two bounds of different lengths sound: the shorter one is
    treated as having zero coefficients beyond its end, and that is
    exactly what its value does. -/
theorem eval_step (b : LinB) (vals : Array Nat) (k : Nat) :
    (k + 1).fold (init := b.const)
        (fun i _ acc => acc + (b.coeff.getD i 0 : Int) * (vals.getD i 0 : Int))
      = k.fold (init := b.const)
        (fun i _ acc => acc + (b.coeff.getD i 0 : Int) * (vals.getD i 0 : Int))
        + (b.coeff.getD k 0 : Int) * (vals.getD k 0 : Int) := by
  simp [Nat.fold_succ]

/-- The fold may be taken to any length past the coefficients without
    changing the value, because the extra terms are all zero. This is the
    step that lets two bounds be compared at a common length. -/
theorem eval_pad (b : LinB) (vals : Array Nat) :
    ∀ k, b.coeff.size ≤ k →
      k.fold (init := b.const)
        (fun i _ acc => acc + (b.coeff.getD i 0 : Int) * (vals.getD i 0 : Int))
      = b.eval vals := by
  intro k hk
  induction k with
  | zero =>
      have hz : b.coeff.size = 0 := Nat.le_zero.mp hk
      simp only [eval]
      rw [hz]
  | succ n ih =>
      rcases Nat.lt_or_ge n b.coeff.size with hn | hn
      · -- the only way to reach n+1 from below is n+1 = size
        have he : b.coeff.size = n + 1 := Nat.le_antisymm hk hn
        simp only [eval]
        rw [he]
      · rw [eval_step, ih hn]
        have hz : b.coeff.getD n 0 = 0 := by
          simp [Array.getD, Nat.not_lt.mpr hn]
        simp [hz]

/-- A bound whose coefficients are zero but for one is that one
    argument, plus the constant. This is the shape a guard yields: the
    index is bounded by one argument, not by a combination of them. -/
theorem eval_single (b : LinB) (vals : Array Nat) (arg : Nat)
    (hone : b.coeff.getD arg 0 = 1)
    (hzero : ∀ i, i ≠ arg → b.coeff.getD i 0 = 0)
    (hsz : arg < b.coeff.size) :
    b.eval vals = b.const + (vals.getD arg 0 : Int) := by
  simp only [eval]
  -- Walk the fold. Every term but the one at `arg` is zero.
  have key : ∀ k, k.fold (init := b.const)
      (fun i _ acc => acc + (b.coeff.getD i 0 : Int)
        * (vals.getD i 0 : Int))
      = b.const + (if arg < k then (vals.getD arg 0 : Int) else 0) := by
    intro k
    induction k with
    | zero => simp
    | succ n ih =>
        rw [Nat.fold_succ, ih]
        by_cases hn : n = arg
        · subst hn
          simp [hone, Nat.lt_irrefl]
        · rw [hzero n hn]
          by_cases hlt : arg < n
          · have : arg < n + 1 := Nat.lt_succ_of_lt hlt
            simp [hlt, this]
          · have hne : ¬ arg < n + 1 := by omega
            simp [hlt, hne]
  rw [key b.coeff.size]
  simp [hsz]

/-- What `le` proves. Every parameter is a natural number, so a bound
    with coefficients no smaller, and a constant no smaller, can only be
    larger. -/
theorem le_sound {a b : LinB} (h : a.le b = true) (vals : Array Nat) :
    a.eval vals ≤ b.eval vals := by
  simp only [le, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true] at h
  obtain ⟨hc, hco⟩ := h
  -- `set` is not in core, so the common length is named with a `have`.
  have ha : a.coeff.size ≤ max a.coeff.size b.coeff.size :=
    Nat.le_max_left _ _
  have hb : b.coeff.size ≤ max a.coeff.size b.coeff.size :=
    Nat.le_max_right _ _
  generalize hm : max a.coeff.size b.coeff.size = m at ha hb hco
  rw [← eval_pad a vals m ha, ← eval_pad b vals m hb]
  -- Term by term, from the constant up.
  have key : ∀ k, k ≤ m →
      k.fold (init := a.const)
        (fun i _ acc => acc + (a.coeff.getD i 0 : Int) * (vals.getD i 0 : Int))
      ≤ k.fold (init := b.const)
        (fun i _ acc =>
          acc + (b.coeff.getD i 0 : Int) * (vals.getD i 0 : Int)) := by
    intro k hk
    induction k with
    | zero => simpa using hc
    | succ n ih =>
        have hn : n ≤ m := Nat.le_of_succ_le hk
        have hlt : n < m := hk
        have := hco n (List.mem_range.mpr hlt)
        have hle : a.coeff.getD n 0 ≤ b.coeff.getD n 0 := Nat.ble_eq.mp this
        rw [eval_step, eval_step]
        have : (a.coeff.getD n 0 : Int) * (vals.getD n 0 : Int)
            ≤ (b.coeff.getD n 0 : Int) * (vals.getD n 0 : Int) :=
          Int.mul_le_mul_of_nonneg_right
            (Int.ofNat_le.mpr hle) (Int.natCast_nonneg _)
        exact Int.add_le_add (ih hn) this
  exact key m (Nat.le_refl m)

/-- Add two bounds. Both grow, so the sum's terms are the sums. -/
def add (a b : LinB) : LinB :=
  { const := a.const + b.const
    coeff := Array.ofFn (n := max a.coeff.size b.coeff.size)
      fun i => a.coeff.getD i.val 0 + b.coeff.getD i.val 0 }

/-- Scale a bound by a constant. -/
def scale (k : Nat) (a : LinB) : LinB :=
  { const := (k : Int) * a.const
    coeff := a.coeff.map (k * ·) }

theorem eval_add (a b : LinB) (vals : Array Nat) :
    (add a b).eval vals = a.eval vals + b.eval vals := by
  have ha : a.coeff.size ≤ max a.coeff.size b.coeff.size :=
    Nat.le_max_left _ _
  have hb : b.coeff.size ≤ max a.coeff.size b.coeff.size :=
    Nat.le_max_right _ _
  rw [← eval_pad a vals _ ha, ← eval_pad b vals _ hb]
  have hsz : (add a b).coeff.size = max a.coeff.size b.coeff.size := by
    simp [add]
  simp only [eval]
  rw [hsz]
  -- Both sides fold to the same length, so compare them term by term.
  induction (max a.coeff.size b.coeff.size) with
  | zero => simp [add]
  | succ n ih =>
      rw [Nat.fold_succ, Nat.fold_succ, Nat.fold_succ, ih]
      have hc : (add a b).coeff.getD n 0
          = a.coeff.getD n 0 + b.coeff.getD n 0 := by
        by_cases hn : n < max a.coeff.size b.coeff.size
        · simp [add, Array.getD, hn]
        · have hna : ¬ n < a.coeff.size :=
            fun h => hn (Nat.lt_of_lt_of_le h ha)
          have hnb : ¬ n < b.coeff.size :=
            fun h => hn (Nat.lt_of_lt_of_le h hb)
          have h1 : a.coeff.getD n 0 = 0 := by simp [Array.getD, hna]
          have h2 : b.coeff.getD n 0 = 0 := by simp [Array.getD, hnb]
          have h3 : (add a b).coeff.getD n 0 = 0 := by
            simp only [Array.getD, hsz]
            simp [hn]
          rw [h1, h2, h3]
      rw [hc, Int.natCast_add, Int.add_mul]
      omega

theorem eval_scale (k : Nat) (a : LinB) (vals : Array Nat) :
    (scale k a).eval vals = (k : Int) * a.eval vals := by
  have hsz : (scale k a).coeff.size = a.coeff.size := by simp [scale]
  simp only [eval]
  rw [hsz]
  induction a.coeff.size with
  | zero => simp [scale]
  | succ n ih =>
      rw [Nat.fold_succ, Nat.fold_succ, ih]
      have hc : (scale k a).coeff.getD n 0 = k * a.coeff.getD n 0 := by
        by_cases hn : n < a.coeff.size
        · simp [scale, Array.getD, hn]
        · have h1 : a.coeff.getD n 0 = 0 := by simp [Array.getD, hn]
          have h2 : (scale k a).coeff.getD n 0 = 0 := by
            simp only [Array.getD, hsz]
            simp [hn]
          rw [h1, h2]; simp
      rw [hc, Int.natCast_mul, Int.mul_add, Int.mul_assoc]

end LinB

/-! ## Deciding an access against a symbolic buffer size

This is the point of the module. `Range` asks whether an offset's
constant bound fits in a buffer's constant size. Here both are linear
forms, so the question is answered without knowing the arguments. -/

/-- A buffer's size, as a linear form in the launch's arguments.
    `fill_ok` allocates `4 * n` bytes, which is `{const := 0,
    coeff := #[4]}` when `n` is the launch's first scalar argument. -/
abbrev LinSizes := Array LinB

/-- An access of `bytes` bytes at an offset bounded by `off` fits a
    buffer of size `size` when `off + bytes ≤ size`.

    The offset's bound is an upper bound, so proving the largest offset
    fits proves every offset fits. -/
def accessFits (off : LinB) (bytes : Nat) (size : LinB) : Bool :=
  0 < bytes && (LinB.add off (LinB.ofNat bytes)).le size

/-- What `accessFits` proves, for any arguments at all.

    This is the statement `Range` cannot make: it holds for every launch
    whose arguments are `vals`, and `vals` is universally quantified. -/
theorem accessFits_sound {off : LinB} {bytes : Nat} {size : LinB}
    (h : accessFits off bytes size = true) (vals : Array Nat)
    (o : Nat) (ho : (o : Int) ≤ off.eval vals) :
    (o : Int) + (bytes : Int) ≤ size.eval vals := by
  simp only [accessFits, Bool.and_eq_true, decide_eq_true_eq] at h
  obtain ⟨_, hle⟩ := h
  have := LinB.le_sound hle vals
  rw [LinB.eval_add, LinB.eval_ofNat] at this
  omega

/-- And the positive-width condition, which `Range` also checks: a
    zero-byte access is not an access, and admitting one would let a
    certificate claim an empty read was in bounds. -/
theorem accessFits_pos {off : LinB} {bytes : Nat} {size : LinB}
    (h : accessFits off bytes size = true) : 0 < bytes := by
  simp only [accessFits, Bool.and_eq_true, decide_eq_true_eq] at h
  exact h.1

/-- The same conclusion in the form the bounds checker wants: the last
    byte touched is inside the buffer. -/
theorem accessFits_last {off : LinB} {bytes : Nat} {size : LinB}
    (h : accessFits off bytes size = true) (vals : Array Nat)
    (o : Nat) (ho : (o : Int) ≤ off.eval vals) :
    (o : Int) + (bytes : Int) - 1 < size.eval vals := by
  have := accessFits_sound h vals o ho
  have hp : 0 < bytes := accessFits_pos h
  omega

/-! ## A claim per register, with bounds that move

The walk below is deliberately small. `RKV.Spec.Range` handles every KIR
operation, because a certificate for one launch can bound anything. Here
most operations give up, and that is sound: a register with no claim
proves nothing, and an access whose offset has no claim is simply not
proved in bounds.

What is kept is what a bounded indexing kernel uses: a constant, a left
shift by a constant, an addition, a sign extension, and the pointer
arithmetic that turns an index into a byte offset. The guard is what
supplies the bound in the first place. -/

/-- A claim about one register: `lo ≤ v ≤ hi`, where `hi` may mention
    the launch's arguments. -/
abbrev LinIv := Option (Nat × LinB)

/-- What a claim says about a value, once the arguments are known. -/
def LinIv.holds (vals : Array Nat) (i : LinIv) (v : BitVec 64) : Prop :=
  match i with
  | none => True
  | some (lo, hi) => lo ≤ v.toNat ∧ (v.toNat : Int) ≤ hi.eval vals

theorem LinIv.holds_none (vals : Array Nat) (v : BitVec 64) :
    LinIv.holds vals none v := trivial

/-- A claim per register. -/
abbrev LinEnv := Array LinIv

def LinEnv.at (e : LinEnv) (i : Nat) : LinIv :=
  if h : i < e.size then e[i] else none

def LinEnv.holds (vals : Array Nat) (e : LinEnv) (regs : Array Val) :
    Prop :=
  ∀ i, LinIv.holds vals (e.at i) regs[i]!.v

/-- Reading past the environment gives no claim, so an environment may be
    shorter than the register file without being wrong. -/
theorem LinEnv.at_past {e : LinEnv} {i : Nat} (h : ¬ i < e.size) :
    e.at i = none := by
  simp [LinEnv.at, h]

/-! ## The transfer, which gives up readily -/

/-- An operand's claim. An immediate is its own bound. -/
def linOpd (e : LinEnv) : Opd → LinIv
  | .reg i => e.at i
  | .imm v => some (v.toNat, LinB.ofNat v.toNat)

theorem linOpd_sound {vals : Array Nat} {e : LinEnv} {regs : Array Val}
    (h : LinEnv.holds vals e regs) (a : Opd) :
    LinIv.holds vals (linOpd e a) (rd regs a).v := by
  cases a with
  | reg i => simpa [linOpd, rd] using h i
  | imm v =>
      exact ⟨Nat.le_refl _, by simp [LinB.eval_ofNat, rd]⟩

/-- Truncation to `w` bits never raises a value, so a claim survives it.
    This is why most of the walk needs no width reasoning. -/
theorem linIv_zx {vals : Array Nat} {i : LinIv} {v : BitVec 64} (w : Nat)
    (h : LinIv.holds vals i v) (hlo : ∀ lo hi, i = some (lo, hi) → lo = 0) :
    LinIv.holds vals i (zx w v) := by
  cases i with
  | none => trivial
  | some p =>
      obtain ⟨lo, hi⟩ := p
      obtain ⟨_, hhi⟩ := h
      have hz : (zx w v).toNat ≤ v.toNat := zx_le w v
      have h0 : lo = 0 := hlo lo hi rfl
      subst h0
      exact ⟨Nat.zero_le _, by omega⟩

/-- A claim whose lower bound is zero, which is every claim this walk
    makes. Keeping the lower bound at zero is what lets truncation be
    ignored, and nothing here needs a lower bound to be useful. -/
def LinIv.lowZero (i : LinIv) : Bool :=
  match i with
  | none => true
  | some (lo, _) => lo == 0

/-! ## The guard, which is where a range's bound comes from

A kernel that indexes safely compares its index against its own argument.
`RKV.Spec.Range` can read such a guard, but only once the argument's
value is known: its `Guard` pins the limit register to a number.

Here the limit register is pinned to an **argument** instead. The
refinement it yields, `i ≤ n - 1`, is a linear form, and that is the one
fact a range proof needs. -/

/-- A register that holds the launch's `arg`-th scalar argument.

    The frontend states this; it is not derived. Stating it wrongly
    cannot make an access look in bounds that is not, because the walk
    then has to carry the claim through the same checks, but it is what
    ties the symbol to the register file. -/
structure ArgPin where
  reg : Nat
  arg : Nat
  deriving Repr, Inhabited, DecidableEq

/-- What a pin claims: the register really holds that argument. -/
def ArgPin.holds (vals : Array Nat) (p : ArgPin) (regs : Array Val) :
    Prop :=
  regs[p.reg]!.v.toNat = vals.getD p.arg 0

/-- The claim a guard yields about the index it bounds.

    `i <? n` taken means `i < n`, so `i ≤ n - 1`: the bound is the
    argument's linear form with a constant of `-1`. -/
def guardBoundC (arg : Nat) (c : Int) : LinB :=
  { const := c, coeff := Array.ofFn (n := arg + 1)
      fun i => if i.val = arg then 1 else 0 }

/-- A strict guard, `i < n`, which bounds the index at `n - 1`. -/
def guardBound (arg : Nat) : LinB := guardBoundC arg (-1)

/-- A guard that is not strict, `i ≤ n`, which bounds the index at `n`.

    A kernel written with `<=` compiles to this, and the constant it
    leaves behind is what makes such a kernel fail the comparison: one
    element of the buffer is not there. -/
def guardBoundLe (arg : Nat) : LinB := guardBoundC arg 0

/-- A guard's bound reads back as the argument plus the constant. -/
theorem guardBoundC_eval (arg : Nat) (c : Int) (vals : Array Nat) :
    (guardBoundC arg c).eval vals = (vals.getD arg 0 : Int) + c := by
  have h := LinB.eval_single (guardBoundC arg c) vals arg
    (by simp [guardBoundC, Array.getD])
    (by
      intro i hi
      by_cases hlt : i < arg + 1
      · simp [guardBoundC, Array.getD, hlt, hi]
      · simp [guardBoundC, Array.getD, hlt])
    (by simp [guardBoundC])
  rw [h]
  simp [guardBoundC]
  omega

/-- A strict guard bounds the index at the argument less one. -/
theorem guardBound_eval (arg : Nat) (vals : Array Nat) :
    (guardBound arg).eval vals = (vals.getD arg 0 : Int) - 1 := by
  rw [guardBound, guardBoundC_eval]
  omega

/-- A guard that is not strict bounds it at the argument itself. -/
theorem guardBoundLe_eval (arg : Nat) (vals : Array Nat) :
    (guardBoundLe arg).eval vals = (vals.getD arg 0 : Int) := by
  rw [guardBoundLe, guardBoundC_eval]
  omega

/-- The refinement a taken guard yields.

    The kernel compared register `idx` against register `p.reg`, which
    holds argument `p.arg`, and the branch was taken. So `idx` is below
    the argument, which is the claim `guardBound` states. -/
theorem guard_refines {vals : Array Nat} {regs : Array Val}
    {p : ArgPin} (hp : p.holds vals regs) {idx : Nat}
    (hlt : regs[idx]!.v.toNat < regs[p.reg]!.v.toNat) :
    LinIv.holds vals (some (0, guardBound p.arg)) regs[idx]!.v := by
  refine ⟨Nat.zero_le _, ?_⟩
  rw [guardBound_eval]
  rw [ArgPin.holds] at hp
  omega

/-- The refinement a guard that is not strict yields.

    The kernel compared with `<=`, so the index reaches the argument
    itself. The bound is one larger than a strict guard's, and that one
    is what a buffer sized by the argument does not have. -/
theorem guard_refines_le {vals : Array Nat} {regs : Array Val}
    {p : ArgPin} (hp : p.holds vals regs) {idx : Nat}
    (hle : regs[idx]!.v.toNat ≤ regs[p.reg]!.v.toNat) :
    LinIv.holds vals (some (0, guardBoundLe p.arg)) regs[idx]!.v := by
  refine ⟨Nat.zero_le _, ?_⟩
  rw [guardBoundLe_eval]
  rw [ArgPin.holds] at hp
  omega

/-! ## Turning an index claim into a byte-offset claim

A kernel indexes in elements and addresses in bytes. The step between
them is a multiplication by the element size, which `LinB.scale` does
exactly, so the offset's bound stays linear. -/

/-- The byte offset a `gep` reaches, given a bound on its index.
    `base + idx * scale + off` with `idx` bounded by `hi` is bounded by
    `hi * scale + off`. -/
def gepBound (hi : LinB) (scale off : Nat) : LinB :=
  LinB.add (LinB.scale scale hi) (LinB.ofNat off)

theorem gepBound_eval (hi : LinB) (scale off : Nat) (vals : Array Nat) :
    (gepBound hi scale off).eval vals
      = (scale : Int) * hi.eval vals + (off : Int) := by
  simp [gepBound, LinB.eval_add, LinB.eval_scale, LinB.eval_ofNat]

/-- Scaling a bound keeps it a bound. -/
theorem gepBound_sound {vals : Array Nat} {hi : LinB} {i : Nat}
    (hi' : (i : Int) ≤ hi.eval vals) (scale off : Nat) :
    ((i * scale + off : Nat) : Int)
      ≤ (gepBound hi scale off).eval vals := by
  rw [gepBound_eval]
  have hm : (scale : Int) * (i : Int) ≤ (scale : Int) * hi.eval vals :=
    Int.mul_le_mul_of_nonneg_left hi' (Int.natCast_nonneg _)
  -- Put both products in the same order, or omega sees two atoms.
  rw [Int.natCast_add, Int.natCast_mul, Int.mul_comm (i : Int)]
  omega

/-! ## The whole claim, for every launch at once

This is what the module is for. Put the three pieces together: an index
guarded against an argument, scaled to a byte offset, accessed at some
width, against a buffer whose size is a linear form in the same argument.

The conclusion is quantified over the argument values, so one proof
covers every launch rather than a list of them. -/

/-- Whether a guarded, scaled access is certainly in bounds.

    `arg` is the argument the guard compares against, `scale` the element
    size, `off` a constant byte offset, `bytes` the access width, and
    `size` the buffer's size as a linear form. -/
def guardedAccessFits (arg scale off bytes : Nat) (size : LinB) : Bool :=
  accessFits (gepBound (guardBound arg) scale off) bytes size

/-- What it proves, for every launch at once.

    Read the hypotheses as the kernel's own structure: the pin says a
    register holds the argument, the guard says the index is below it,
    and the address is the index scaled by the element size. The
    conclusion is that the access stays inside the buffer, whatever the
    argument is. -/
theorem guardedAccessFits_sound {arg scale off bytes : Nat} {size : LinB}
    (h : guardedAccessFits arg scale off bytes size = true)
    (vals : Array Nat) {regs : Array Val} {p : ArgPin} {idx : Nat}
    (hp : p.holds vals regs) (harg : p.arg = arg)
    (hlt : regs[idx]!.v.toNat < regs[p.reg]!.v.toNat) :
    ((regs[idx]!.v.toNat * scale + off : Nat) : Int) + (bytes : Int)
      ≤ size.eval vals := by
  have hg := guard_refines hp hlt
  obtain ⟨_, hhi⟩ := hg
  rw [harg] at hhi
  exact accessFits_sound h vals _
    (gepBound_sound hhi scale off)

/-- Whether a guarded, scaled access is certainly in bounds when the
    guard is not strict. -/
def guardedAccessFitsLe (arg scale off bytes : Nat) (size : LinB) :
    Bool :=
  accessFits (gepBound (guardBoundLe arg) scale off) bytes size

/-- The same conclusion for a guard that is not strict.

    A kernel written with `<=` has to reach this, and a buffer sized by
    the argument does not let it: the comparison leaves a positive
    constant, which `LinB.le` refuses. -/
theorem guardedAccessFitsLe_sound {arg scale off bytes : Nat}
    {size : LinB} (h : guardedAccessFitsLe arg scale off bytes size
      = true)
    (vals : Array Nat) {regs : Array Val} {p : ArgPin} {idx : Nat}
    (hp : p.holds vals regs) (harg : p.arg = arg)
    (hle : regs[idx]!.v.toNat ≤ regs[p.reg]!.v.toNat) :
    ((regs[idx]!.v.toNat * scale + off : Nat) : Int) + (bytes : Int)
      ≤ size.eval vals := by
  have hg := guard_refines_le hp hle
  obtain ⟨_, hhi⟩ := hg
  rw [harg] at hhi
  exact accessFits_sound h vals _ (gepBound_sound hhi scale off)

/-- And the same conclusion stated as the bounds checker wants it: the
    last byte touched is inside the buffer. -/
theorem guardedAccessFits_last {arg scale off bytes : Nat} {size : LinB}
    (h : guardedAccessFits arg scale off bytes size = true)
    (vals : Array Nat) {regs : Array Val} {p : ArgPin} {idx : Nat}
    (hp : p.holds vals regs) (harg : p.arg = arg)
    (hlt : regs[idx]!.v.toNat < regs[p.reg]!.v.toNat) :
    ((regs[idx]!.v.toNat * scale + off : Nat) : Int) + (bytes : Int) - 1
      < size.eval vals := by
  have := guardedAccessFits_sound h vals hp harg hlt
  have hp' : 0 < bytes := accessFits_pos h
  omega

end RKV
