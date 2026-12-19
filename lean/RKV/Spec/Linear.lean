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
    acc + (b.coeff.getD i 0 : Int) * (vals[i]! : Int)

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
        (fun i _ acc => acc + (b.coeff.getD i 0 : Int) * (vals[i]! : Int))
      = k.fold (init := b.const)
        (fun i _ acc => acc + (b.coeff.getD i 0 : Int) * (vals[i]! : Int))
        + (b.coeff.getD k 0 : Int) * (vals[k]! : Int) := by
  simp [Nat.fold_succ]

/-- The fold may be taken to any length past the coefficients without
    changing the value, because the extra terms are all zero. This is the
    step that lets two bounds be compared at a common length. -/
theorem eval_pad (b : LinB) (vals : Array Nat) :
    ∀ k, b.coeff.size ≤ k →
      k.fold (init := b.const)
        (fun i _ acc => acc + (b.coeff.getD i 0 : Int) * (vals[i]! : Int))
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
        (fun i _ acc => acc + (a.coeff.getD i 0 : Int) * (vals[i]! : Int))
      ≤ k.fold (init := b.const)
        (fun i _ acc => acc + (b.coeff.getD i 0 : Int) * (vals[i]! : Int)) := by
    intro k hk
    induction k with
    | zero => simpa using hc
    | succ n ih =>
        have hn : n ≤ m := Nat.le_of_succ_le hk
        have hlt : n < m := hk
        have := hco n (List.mem_range.mpr hlt)
        have hle : a.coeff.getD n 0 ≤ b.coeff.getD n 0 := Nat.ble_eq.mp this
        rw [eval_step, eval_step]
        have : (a.coeff.getD n 0 : Int) * (vals[n]! : Int)
            ≤ (b.coeff.getD n 0 : Int) * (vals[n]! : Int) :=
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

end RKV
