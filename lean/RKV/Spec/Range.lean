import RKV.Kir
import RKV.Spec.Bounds

/-! # P0-7, whole-range bounds from a checked certificate

The frontend's range analysis is not trusted. It hands in a **certificate**:
an interval for every register, at every block. This file checks the
certificate against the kernel and proves that an accepted certificate
really does bound the registers.

That split is the point. Verifying an abstract interpreter means proving a
fixpoint computation correct. Checking its output means one local test per
step, and the proof obligation per operation is small enough to discharge.

Nothing here is specific to a launch: an accepted certificate bounds every
execution the kernel admits, which is what the roadmap entry asks for and
what a per-input `native_decide` cannot give.
-/

namespace RKV

/-- An inclusive bound on a register's value, read as a natural number.
    `none` is "anything", which is always sound and never useful. -/
abbrev Iv := Option (Nat × Nat)

/-- What an interval claims about a concrete value. -/
def Iv.holds (i : Iv) (v : BitVec 64) : Prop :=
  match i with
  | none => True
  | some (lo, hi) => lo ≤ v.toNat ∧ v.toNat ≤ hi

instance : DecidablePred (fun v => Iv.holds none v) := fun _ =>
  .isTrue trivial

/-- Every value is in `none`, so a certificate may always give up on a
    register. It then proves nothing about it, which is the honest
    outcome rather than a wrong one. -/
theorem Iv.holds_none (v : BitVec 64) : Iv.holds none v := trivial

/-- The width every KIR value lives in. -/
def W : Nat := 2 ^ 64

theorem toNat_lt (v : BitVec 64) : v.toNat < W := by
  simpa [W] using v.isLt

/-! ## Width, and the masking lemma every bound rests on

`evalBin` truncates its result to `w` bits with `zx`. A bound proved against
2^64 therefore says nothing: a 32-bit add can wrap at 2^32 while staying far
below 2^64. Every transfer function here is indexed by the same `w` the
kernel's own step carries, and must prove its bound below 2^w.
-/

theorem wmask_toNat (w : Nat) (h0 : 0 < w) (h1 : w < 64) :
    (wmask w).toNat = 2 ^ w - 1 := by
  have e0 : (w == 0) = false := by simp; omega
  have e1 : ¬ (w ≥ 64) := by omega
  unfold wmask
  simp only [e0, Bool.false_eq_true, ite_false, e1, ite_false]
  rw [BitVec.toNat_ushiftRight, BitVec.toNat_allOnes,
      Nat.shiftRight_eq_div_pow]
  have hA : 0 < 2 ^ (64 - w) := Nat.two_pow_pos _
  have hB : 0 < 2 ^ w := Nat.two_pow_pos _
  have hp : 2 ^ (64 - w) * 2 ^ w = 2 ^ 64 := by
    rw [← Nat.pow_add]; congr 1; omega
  refine Nat.div_eq_of_lt_le ?_ ?_
  · have : (2 ^ w - 1) * 2 ^ (64 - w) = 2 ^ 64 - 2 ^ (64 - w) := by
      rw [Nat.sub_mul, Nat.one_mul, Nat.mul_comm]; omega
    omega
  · have : (2 ^ w - 1 + 1) * 2 ^ (64 - w) = 2 ^ 64 := by
      have h : 2 ^ w - 1 + 1 = 2 ^ w := by omega
      rw [h, Nat.mul_comm]; omega
    omega

/-- Masking to `w` bits leaves a value that already fits below 2^w alone.
    This is what lets a transfer function conclude anything at all: it
    proves the bound before truncation, and this says truncation then
    changes nothing. -/
theorem zx_id (w : Nat) (h0 : 0 < w) (x : BitVec 64)
    (h : x.toNat < 2 ^ w) : (zx w x).toNat = x.toNat := by
  by_cases h1 : w < 64
  · unfold zx
    rw [BitVec.toNat_and, wmask_toNat w h0 h1,
        Nat.and_two_pow_sub_one_eq_mod]
    exact Nat.mod_eq_of_lt h
  · have e0 : (w == 0) = false := by simp; omega
    have e1 : w ≥ 64 := by omega
    unfold zx wmask
    simp only [e0, Bool.false_eq_true, ite_false, e1, ite_true]
    rw [BitVec.toNat_and, BitVec.toNat_allOnes]
    have : x.toNat < 2 ^ 64 := x.isLt
    rw [Nat.and_two_pow_sub_one_eq_mod]
    exact Nat.mod_eq_of_lt this

/-- Sign extension is the identity exactly when the sign bit is clear, and
    a certificate has to prove that before it can read an index as a plain
    natural number. An index whose interval reaches the sign bit is read by
    `sx` as a value near 2^64, which no small interval contains. -/
theorem sx_id (w : Nat) (h0 : 0 < w) (x : BitVec 64)
    (h : x.toNat < 2 ^ (w - 1)) : sx w x = x := by
  unfold sx
  by_cases hge : w ≥ 64
  · simp [hge]
  · have e0 : (w == 0) = false := by simp; omega
    have hlt : x.toNat < 2 ^ w := by
      have : (2:Nat) ^ (w - 1) ≤ 2 ^ w :=
        Nat.pow_le_pow_right (by omega) (by omega)
      omega
    have hz : zx w x = x := by
      apply BitVec.eq_of_toNat_eq
      exact zx_id w h0 x hlt
    simp only [e0, hge, hz]
    have hbit : x.getLsbD (w - 1) = false := by
      simp only [BitVec.getLsbD]
      exact Nat.testBit_lt_two_pow h
    simp [hbit]

/-! ## Transfer functions, each with the lemma that makes it sound

Each one returns `none` the moment it cannot justify a bound. An
over-approximation is sound and an under-approximation is not, so every
case that cannot prove its bound widens to `none` rather than guess.
-/

/-- Add at width `w`. Refuses when the sum could wrap, because a wrapped
    sum is smaller than its operands and no interval over the naturals
    says so. -/
def ivAdd (w : Nat) : Iv → Iv → Iv
  | some (la, ha), some (lb, hb) =>
      -- `w > 64` must be refused too. `zx` is the identity there, so the
      -- result still wraps at 2^64 and a bound below 2^w says nothing.
      if 0 < w ∧ w ≤ 64 ∧ ha + hb < 2 ^ w then
        some (la + lb, ha + hb)
      else none
  | _, _ => none

theorem ivAdd_sound {w : Nat} {ia ib : Iv} {a b : BitVec 64}
    (ha : ia.holds a) (hb : ib.holds b) :
    (ivAdd w ia ib).holds (evalBin .add w a b) := by
  match ia, ib with
  | none, _ => exact trivial
  | some _, none => exact trivial
  | some (la, hA), some (lb, hB) =>
    simp only [ivAdd]
    split
    · next hc =>
      obtain ⟨hw, hle, hlt⟩ := hc
      obtain ⟨hal, hah⟩ := ha
      obtain ⟨hbl, hbh⟩ := hb
      have h64 : a.toNat + b.toNat < 2 ^ 64 := by
        have : (2 : Nat) ^ w ≤ 2 ^ 64 := Nat.pow_le_pow_right (by omega) hle
        omega
      have hsum : (a + b).toNat = a.toNat + b.toNat := by
        rw [BitVec.toNat_add]; exact Nat.mod_eq_of_lt h64
      have : (evalBin .add w a b).toNat = a.toNat + b.toNat := by
        show (zx w (a + b)).toNat = _
        rw [zx_id w hw (a + b) (by omega)]; exact hsum
      exact ⟨by omega, by omega⟩
    · exact trivial

/-- Multiply at width `w`. Same refusal, for the same reason. -/
def ivMul (w : Nat) : Iv → Iv → Iv
  | some (la, ha), some (lb, hb) =>
      -- `w > 64` must be refused too. `zx` is the identity there, so the
      -- result still wraps at 2^64 and a bound below 2^w says nothing.
      if 0 < w ∧ w ≤ 64 ∧ ha * hb < 2 ^ w then
        some (la * lb, ha * hb)
      else none
  | _, _ => none

theorem ivMul_sound {w : Nat} {ia ib : Iv} {a b : BitVec 64}
    (ha : ia.holds a) (hb : ib.holds b) :
    (ivMul w ia ib).holds (evalBin .mul w a b) := by
  match ia, ib with
  | none, _ => exact trivial
  | some _, none => exact trivial
  | some (la, hA), some (lb, hB) =>
    simp only [ivMul]
    split
    · next hc =>
      obtain ⟨hw, hle, hlt⟩ := hc
      obtain ⟨hal, hah⟩ := ha
      obtain ⟨hbl, hbh⟩ := hb
      have hup : a.toNat * b.toNat ≤ hA * hB := Nat.mul_le_mul hah hbh
      have hlo : la * lb ≤ a.toNat * b.toNat := Nat.mul_le_mul hal hbl
      have h64 : a.toNat * b.toNat < 2 ^ 64 := by
        have : (2 : Nat) ^ w ≤ 2 ^ 64 := Nat.pow_le_pow_right (by omega) hle
        omega
      have hsum : (a * b).toNat = a.toNat * b.toNat := by
        rw [BitVec.toNat_mul]; exact Nat.mod_eq_of_lt h64
      have : (evalBin .mul w a b).toNat = a.toNat * b.toNat := by
        show (zx w (a * b)).toNat = _
        rw [zx_id w hw (a * b) (by omega)]; exact hsum
      exact ⟨by omega, by omega⟩
    · exact trivial

/-- A constant is its own bound. -/
def ivConst (v : BitVec 64) : Iv := some (v.toNat, v.toNat)

theorem ivConst_sound (v : BitVec 64) : (ivConst v).holds v :=
  ⟨Nat.le_refl _, Nat.le_refl _⟩

/-- The meet of two intervals, used where a guard refines what is known.
    Refining only shrinks the set a register may hold, so the result must
    still contain any value both sides contained. -/
def ivMeet : Iv → Iv → Iv
  | none, b => b
  | a, none => a
  | some (la, ha), some (lb, hb) => some (max la lb, min ha hb)

theorem ivMeet_sound {ia ib : Iv} {v : BitVec 64}
    (ha : ia.holds v) (hb : ib.holds v) : (ivMeet ia ib).holds v := by
  match ia, ib with
  | none, _ => exact hb
  | some _, none => exact ha
  | some (la, hA), some (lb, hB) =>
    obtain ⟨h1, h2⟩ := ha
    obtain ⟨h3, h4⟩ := hb
    exact ⟨by omega, by omega⟩

/-- The join, used where control flow merges. A value arriving down either
    edge must be contained, so the join has to cover both. -/
def ivJoin : Iv → Iv → Iv
  | some (la, ha), some (lb, hb) => some (min la lb, max ha hb)
  | _, _ => none

theorem ivJoin_sound_left {ia ib : Iv} {v : BitVec 64}
    (h : ia.holds v) : (ivJoin ia ib).holds v := by
  match ia, ib with
  | none, _ => exact trivial
  | some _, none => exact trivial
  | some (la, hA), some (lb, hB) =>
    obtain ⟨h1, h2⟩ := h
    exact ⟨by omega, by omega⟩

theorem ivJoin_sound_right {ia ib : Iv} {v : BitVec 64}
    (h : ib.holds v) : (ivJoin ia ib).holds v := by
  match ia, ib with
  | none, _ => exact trivial
  | some _, none => exact trivial
  | some (la, hA), some (lb, hB) =>
    obtain ⟨h1, h2⟩ := h
    exact ⟨by omega, by omega⟩

/-- `a < b` on the true side of a branch bounds `a` by `b`'s largest
    value. It says nothing about `b`, and nothing at all when `b` is
    unbounded. -/
def ivLtRefine (ia ib : Iv) : Iv :=
  match ib with
  | some (_, hb) => ivMeet ia (some (0, hb - 1))
  | none => ia

theorem ivLtRefine_sound {ia ib : Iv} {a b : BitVec 64}
    (ha : ia.holds a) (hb : ib.holds b) (hlt : a.toNat < b.toNat) :
    (ivLtRefine ia ib).holds a := by
  match ib with
  | none => exact ha
  | some (lb, hB) =>
    obtain ⟨_, hbh⟩ := hb
    exact ivMeet_sound ha ⟨Nat.zero_le _, by omega⟩

/-- A `gep`'s offset, at full 64-bit width: `base + idx * scale + off`.

    Three things have to be proved before this says anything. The index
    must have its sign bit clear, or `sx` reads it as a huge value. The
    scale and offset must fit in 64 bits, since the kernel builds them
    with `BitVec.ofNat`. And the total must not wrap, because `gep` is not
    truncated to a narrower width the way `evalBin` is. -/
def ivGep (idxw scale off : Nat) : Iv → Iv → Iv
  | some (lb, hb), some (_, hi) =>
      if 0 < idxw ∧ hi < 2 ^ (idxw - 1) ∧ scale < 2 ^ 64 ∧ off < 2 ^ 64
          ∧ hb + hi * scale + off < 2 ^ 64 then
        some (lb, hb + hi * scale + off)
      else none
  | _, _ => none

theorem ivGep_sound {idxw scale off : Nat} {ib ii : Iv} {b i : BitVec 64}
    (hb : ib.holds b) (hi : ii.holds i) :
    (ivGep idxw scale off ib ii).holds
      (b + (if idxw ≥ 64 then i else sx idxw i) * BitVec.ofNat 64 scale
         + BitVec.ofNat 64 off) := by
  match ib, ii with
  | none, _ => exact trivial
  | some _, none => exact trivial
  | some (lb, hB), some (li, hI) =>
    simp only [ivGep]
    split
    · next hc =>
      obtain ⟨hw, hsign, hsc, hof, htot⟩ := hc
      obtain ⟨hbl, hbh⟩ := hb
      obtain ⟨_, hih⟩ := hi
      -- The index's sign bit is clear, so `sx` leaves it alone. `idxw`
      -- cannot be 64 or more here, since that case needs no `sx` at all
      -- and is handled the same way.
      have hiv : (if idxw ≥ 64 then i else sx idxw i) = i := by
        by_cases hge : idxw ≥ 64
        · simp [hge]
        · simp only [hge, ite_false]
          exact sx_id idxw hw i (by omega)
      rw [hiv]
      have hsn : (BitVec.ofNat 64 scale).toNat = scale := by
        simp [BitVec.toNat_ofNat, Nat.mod_eq_of_lt hsc]
      have hon : (BitVec.ofNat 64 off).toNat = off := by
        simp [BitVec.toNat_ofNat, Nat.mod_eq_of_lt hof]
      have hmul : (i * BitVec.ofNat 64 scale).toNat = i.toNat * scale := by
        rw [BitVec.toNat_mul, hsn]
        exact Nat.mod_eq_of_lt (by
          have : i.toNat * scale ≤ hI * scale := Nat.mul_le_mul_right _ hih
          omega)
      have h1 : (b + i * BitVec.ofNat 64 scale).toNat
          = b.toNat + i.toNat * scale := by
        rw [BitVec.toNat_add, hmul]
        exact Nat.mod_eq_of_lt (by
          have : i.toNat * scale ≤ hI * scale := Nat.mul_le_mul_right _ hih
          omega)
      have h2 : (b + i * BitVec.ofNat 64 scale + BitVec.ofNat 64 off).toNat
          = b.toNat + i.toNat * scale + off := by
        rw [BitVec.toNat_add, h1, hon]
        exact Nat.mod_eq_of_lt (by
          have : i.toNat * scale ≤ hI * scale := Nat.mul_le_mul_right _ hih
          omega)
      refine ⟨?_, ?_⟩
      · omega
      · have : i.toNat * scale ≤ hI * scale := Nat.mul_le_mul_right _ hih
        omega
    · exact trivial

/-! ## An environment, and what it claims about a register file

A certificate names an interval per register. The claim it makes is that
every register the kernel reads holds a value its interval contains. A
register the certificate says nothing about gets `none`, which claims
nothing and is always true.
-/

/-- A certificate's claim about one block: an interval per register. -/
abbrev Env := Array Iv

/-- Reading past the end claims nothing, so a short certificate is sound
    and merely useless. That matters: it means a certificate can never
    become unsound by being incomplete. -/
def Env.at (e : Env) (i : Nat) : Iv :=
  if h : i < e.size then e[i] else none

/-- The environment holds for a register file when every register it
    names is contained.

    This quantifies over every index, not just those in range. `rd` reads
    an out-of-range register as the default value, so a certificate that
    claimed a non-zero lower bound there would be wrong, and a checker
    carrying "every read is in range" as a side condition would have to
    thread it through every proof below. Demanding it here costs the
    certificate nothing: `none` satisfies it. -/
def Env.holds (e : Env) (regs : Array Val) : Prop :=
  ∀ i, (e.at i).holds regs[i]!.v

theorem Env.holds_at {e : Env} {regs : Array Val} (h : e.holds regs)
    (i : Nat) : (e.at i).holds regs[i]!.v := h i

/-- What an operand is claimed to hold. An immediate is its own bound;
    a register is whatever the certificate gave it. -/
def ivOpd (e : Env) : Opd → Iv
  | .reg i => e.at i
  | .imm v => ivConst v

theorem ivOpd_sound {e : Env} {regs : Array Val} (h : e.holds regs)
    (o : Opd) : (ivOpd e o).holds (rd regs o).v := by
  cases o with
  | imm v => exact ivConst_sound v
  | reg i => simpa [ivOpd, rd] using Env.holds_at h i

/-! ## Containment, and the transfer function for a whole operation

The certificate claims an interval per register. The checker's job is to
confirm that what the operation can produce, read through the operands'
own claims, fits inside the claim made for the result. That is one local
test per step, and it is the whole reason checking a certificate is
cheaper than verifying the analysis that produced it.
-/

/-- `a` is contained in `b` when every value `a` admits, `b` admits too. -/
def Iv.subset : Iv → Iv → Bool
  | _, none => true
  | none, some _ => false
  | some (la, ha), some (lb, hb) => lb ≤ la && ha ≤ hb

theorem Iv.subset_sound {a b : Iv} {v : BitVec 64}
    (hs : a.subset b = true) (hv : a.holds v) : b.holds v := by
  match a, b with
  | _, none => exact trivial
  | none, some _ => simp [Iv.subset] at hs
  | some (la, hA), some (lb, hB) =>
    simp only [Iv.subset, Bool.and_eq_true, decide_eq_true_eq] at hs
    obtain ⟨h1, h2⟩ := hs
    obtain ⟨h3, h4⟩ := hv
    exact ⟨by omega, by omega⟩

/-! ## The rest of the address arithmetic

The four operations above cover a textbook index. Real addresses do not
use them: across this repository's examples the split-K kernel's addresses
are built from 13 shifts, 11 ors, 3 right shifts, 3 ands and 24 sign
extensions, and only 5 adds. A transfer function that stopped at add and
multiply claimed nothing about any of them.

Every function here leans on one fact: truncation only ever shrinks, so an
upper bound on the untruncated value is an upper bound on the result. That
is why most of them need no width guard. The exceptions are the two that
can wrap before truncation, a left shift and a subtraction, and both are
refused where they would.
-/

/-- Truncating never raises a value. -/
theorem zx_le (w : Nat) (x : BitVec 64) : (zx w x).toNat ≤ x.toNat := by
  simp only [zx, BitVec.toNat_and]
  exact Nat.and_le_left

/-- The power of two that divides `m`, searched to `fuel` halvings.

    A mask's low zero bits are bits the result of an and cannot carry,
    so this is how much of a bound such a mask makes unreachable. The
    fuel is what makes it terminate; 64 covers every width this checker
    models. -/
def ctz : Nat → Nat → Nat
  | 0, _ => 0
  | fuel + 1, m => if m % 2 == 0 && 0 < m then ctz fuel (m / 2) + 1 else 0

/-- The power of two really does divide. -/
theorem ctz_dvd : ∀ (fuel m : Nat), 2 ^ ctz fuel m ∣ m
  | 0, m => by simp only [ctz, Nat.pow_zero]; exact Nat.one_dvd m
  | fuel + 1, m => by
      simp only [ctz]
      by_cases h : (m % 2 == 0 && 0 < m) = true
      · rw [ite_eq_left_of_eq_true _ _ (eq_true h)]
        simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at h
        have hd : (2:Nat) ∣ m := Nat.dvd_iff_mod_eq_zero.mpr h.1
        have ih := ctz_dvd fuel (m / 2)
        have hp : (2:Nat) ^ (ctz fuel (m / 2) + 1)
            = 2 * 2 ^ ctz fuel (m / 2) := by rw [Nat.pow_succ]; omega
        rw [hp]
        have h2 : 2 * 2 ^ ctz fuel (m / 2) ∣ 2 * (m / 2) :=
          Nat.mul_dvd_mul_left 2 ih
        rwa [Nat.mul_div_cancel' hd] at h2
      · rw [ite_eq_right_of_eq_false _ _ (eq_false h), Nat.pow_zero]
        exact Nat.one_dvd m

/-- A value a mask has cleared the low bits of is a multiple of the
    power of two those bits make up. -/
theorem and_mod (a m k : Nat) (h : m % 2 ^ k = 0) :
    (a &&& m) % 2 ^ k = 0 := by
  rw [← Nat.and_two_pow_sub_one_eq_mod, Nat.and_assoc,
      Nat.and_two_pow_sub_one_eq_mod, h, Nat.and_zero]

/-- So a bound on a multiple may be rounded down to a multiple. -/
theorem round_le (x b m : Nat) (h : x ≤ b) (hz : x % m = 0) :
    x ≤ b - b % m := by
  have hx : m * (x / m) = x := by have := Nat.div_add_mod x m; omega
  have hb : m * (b / m) + b % m = b := Nat.div_add_mod b m
  have : m * (x / m) ≤ m * (b / m) :=
    Nat.mul_le_mul_left m (Nat.div_le_div_right h)
  omega

/-- A bitwise and is at most either operand, so one bounded operand is
    enough.

    When the second operand is one value it is a mask, and the bits it
    clears are bits the result cannot carry. The result is then a
    multiple of the power of two those low zero bits make up, and the
    bound may be rounded down to such a multiple.

    `lx >>> 2 &&& 252` is the case this was written for: the shift
    leaves 63, the mask clears the low two bits, and the bound is 60
    rather than 63. Shifted up seven places that is 384 bytes, which is
    the difference between reading inside a tile and reading past it. -/
def ivAnd : Iv → Iv → Iv
  | some (_, ha), some (lb, hb) =>
      if lb == hb then
        let h := min ha hb
        some (0, h - h % 2 ^ ctz 64 hb)
      else some (0, min ha hb)
  | some (_, ha), none => some (0, ha)
  | none, some (_, hb) => some (0, hb)
  | none, none => none

/-- Two bounds on a bitwise or, and the tighter of them.

    The sum is how a compiler's disjoint `or` for an add is bounded
    without knowing the bits are disjoint.

    A sum always holds, because an or never exceeds one. When both
    operands fit in `k` bits so does the or, which gives `2^k - 1`. That
    second bound is the useful one where a small field is folded into a
    large one: `255 ||| 31` is 255, not 286, and the split-K kernel's
    addresses are built that way. -/
def ivOr : Iv → Iv → Iv
  | some (_, ha), some (_, hb) =>
      some (0, min (ha + hb) (2 ^ ((max ha hb).log2 + 1) - 1))
  | _, _ => none

/-- A left shift multiplies, and it wraps before truncation, so the
    product must fit 64 bits. The shift amount is only bounded above,
    which is enough: a smaller shift multiplies by less. -/
def ivShl : Iv → Iv → Iv
  | some (_, ha), some (_, hb) =>
      if ha * 2 ^ hb < 18446744073709551616 then some (0, ha * 2 ^ hb)
      else none
  | _, _ => none

/-- A right shift never raises a value, so the operand's bound stands.

    An earlier version divided the bound by a constant shift amount. That
    was wrong: the shift amount is itself truncated to the operation's
    width, so a claim of "shift by `k`" does not mean the hardware shifts
    by `k`, and a smaller shift divides by less. -/
def ivLshr (w : Nat) : Iv → Iv → Iv
  | some (_, ha), some (lb, hb) =>
      -- A shift amount pinned to one value that its own truncation
      -- leaves alone really is the amount the hardware shifts by, so
      -- the bound divides. Anything else leaves the bound standing,
      -- because a smaller real shift divides by less.
      if lb == hb && hb < 64 && 0 < w && w < 64 && hb < 2 ^ w then
        some (0, ha >>> hb)
      else some (0, ha)
  | some (_, ha), none => some (0, ha)
  | none, _ => none

/-- A subtraction wraps when it would go below zero, and truncation then
    makes the wrapped value small rather than large, so it is refused
    unless the result cannot be negative. -/
def ivSub : Iv → Iv → Iv
  | some (la, ha), some (_, hb) =>
      if hb ≤ la then some (0, ha) else none
  | _, _ => none

/-- A minimum or maximum is one operand or the other. -/
def ivMinMax : Iv → Iv → Iv
  | some (_, ha), some (_, hb) => some (0, max ha hb)
  | _, _ => none

/-- Widening and narrowing. A zero extension and a truncation never raise
    the value. A sign extension does, unless the value is below the sign
    bit, so it is refused otherwise. -/
def ivCast (op : CastOp) (frm : Nat) : Iv → Iv
  | some (_, ha) =>
      match op with
      | .zext => some (0, ha)
      | .trunc => some (0, ha)
      | .sext => if 0 < frm ∧ ha < 2 ^ (frm - 1) then some (0, ha) else none
  | none => none

theorem ivAnd_sound {w : Nat} {ia ib : Iv} {a b : BitVec 64}
    (ha : ia.holds a) (hb : ib.holds b) :
    (ivAnd ia ib).holds (evalBin .and_ w a b) := by
  have hle : (evalBin .and_ w a b).toNat ≤ min a.toNat b.toNat := by
    simp only [evalBin]
    refine Nat.le_trans (zx_le w _) ?_
    rw [BitVec.toNat_and]
    exact Nat.le_min.mpr ⟨Nat.and_le_left, Nat.and_le_right⟩
  cases ia with
  | none =>
    cases ib with
    | none => exact trivial
    | some r =>
      obtain ⟨lb, hb'⟩ := r
      simp only [Iv.holds] at hb
      exact ⟨Nat.zero_le _, by omega⟩
  | some q =>
    obtain ⟨la, ha'⟩ := q
    simp only [Iv.holds] at ha
    cases ib with
    | none => exact ⟨Nat.zero_le _, by omega⟩
    | some r =>
      obtain ⟨lb, hb'⟩ := r
      simp only [Iv.holds] at hb
      simp only [ivAnd]
      by_cases hp : (lb == hb') = true
      · -- The second operand is one value, so it is a mask. The result
        -- is a multiple of the power of two its low zero bits make up,
        -- and the bound rounds down to such a multiple.
        rw [ite_eq_left_of_eq_true _ _ (eq_true hp)]
        simp only [beq_iff_eq] at hp
        refine ⟨Nat.zero_le _, ?_⟩
        have hbe : b.toNat = hb' := by omega
        have hz : b.toNat % 2 ^ ctz 64 hb' = 0 := by
          rw [hbe]; exact Nat.mod_eq_zero_of_dvd (ctz_dvd 64 hb')
        have hzr : (evalBin .and_ w a b).toNat % 2 ^ ctz 64 hb' = 0 := by
          simp only [evalBin, zx, BitVec.toNat_and]
          rw [Nat.and_assoc, Nat.and_comm b.toNat, ← Nat.and_assoc]
          exact and_mod _ _ _ hz
        exact round_le _ _ _ (by omega) hzr
      · rw [ite_eq_right_of_eq_false _ _ (eq_false hp)]
        exact ⟨Nat.zero_le _, by omega⟩

theorem ivOr_sound {w : Nat} {ia ib : Iv} {a b : BitVec 64}
    (ha : ia.holds a) (hb : ib.holds b) :
    (ivOr ia ib).holds (evalBin .or_ w a b) := by
  cases ia with
  | none => exact trivial
  | some q =>
    cases ib with
    | none => exact trivial
    | some r =>
      obtain ⟨la, ha'⟩ := q
      obtain ⟨lb, hb'⟩ := r
      simp only [Iv.holds] at ha hb
      refine ⟨Nat.zero_le _, ?_⟩
      simp only [evalBin]
      refine Nat.le_trans (zx_le w _) ?_
      rw [BitVec.toNat_or]
      -- Both bounds hold, so the smaller one does.
      refine Nat.le_min.mpr ⟨Nat.le_trans Nat.or_le_add (by omega), ?_⟩
      obtain ⟨_, ha2⟩ := ha
      obtain ⟨_, hb2⟩ := hb
      by_cases hm : max ha' hb' = 0
      · -- Both bounds are zero, so both values are, and so is the or.
        have hz : a.toNat = 0 := by
          have : ha' = 0 := by omega
          omega
        have hz2 : b.toNat = 0 := by
          have : hb' = 0 := by omega
          omega
        simp [hz, hz2]
      · -- Both fit in `log2 + 1` bits, so the or does too.
        have hpow : max ha' hb' < 2 ^ ((max ha' hb').log2 + 1) :=
          (Nat.log2_lt hm).mp (Nat.lt_succ_self _)
        have hA : a.toNat < 2 ^ ((max ha' hb').log2 + 1) := by
          have : a.toNat ≤ max ha' hb' :=
            Nat.le_trans ha2 (Nat.le_max_left _ _)
          omega
        have hB : b.toNat < 2 ^ ((max ha' hb').log2 + 1) := by
          have : b.toNat ≤ max ha' hb' :=
            Nat.le_trans hb2 (Nat.le_max_right _ _)
          omega
        have := Nat.or_lt_two_pow hA hB
        omega

theorem ivShl_sound {w : Nat} {ia ib : Iv} {a b : BitVec 64}
    (ha : ia.holds a) (hb : ib.holds b) :
    (ivShl ia ib).holds (evalBin .shl w a b) := by
  cases ia with
  | none => exact trivial
  | some q =>
    cases ib with
    | none => exact trivial
    | some r =>
      obtain ⟨la, ha'⟩ := q
      obtain ⟨lb, hb'⟩ := r
      simp only [Iv.holds] at ha hb
      simp only [ivShl]
      split
      · next hfit =>
        -- The shift amount is at most `hb'`, so the product is at most
        -- `ha' * 2 ^ hb'`, which the guard keeps inside 64 bits.
        have hsa : (zx w a).toNat ≤ ha' := Nat.le_trans (zx_le w a) ha.2
        have hsb : (zx w b).toNat ≤ hb' := Nat.le_trans (zx_le w b) hb.2
        have hpow : (2 : Nat) ^ (zx w b).toNat ≤ 2 ^ hb' :=
          Nat.pow_le_pow_right (by omega) hsb
        have hprod : (zx w a).toNat * 2 ^ (zx w b).toNat ≤ ha' * 2 ^ hb' :=
          Nat.mul_le_mul hsa hpow
        refine ⟨Nat.zero_le _, ?_⟩
        simp only [evalBin]
        refine Nat.le_trans (zx_le w _) ?_
        rw [BitVec.toNat_shiftLeft, Nat.shiftLeft_eq,
            Nat.mod_eq_of_lt (by omega)]
        exact hprod
      · exact trivial

theorem ivLshr_sound {w : Nat} {ia ib : Iv} {a b : BitVec 64}
    (ha : ia.holds a) (hb : ib.holds b) :
    (ivLshr w ia ib).holds (evalBin .lshr w a b) := by
  cases ia with
  | none => exact trivial
  | some q =>
    obtain ⟨la, ha'⟩ := q
    simp only [Iv.holds] at ha
    -- The bound that always holds: a right shift never raises a value.
    have hbase : (evalBin .lshr w a b).toNat ≤ ha' := by
      have : (evalBin .lshr w a b).toNat ≤ (zx w a).toNat := by
        simp only [evalBin]
        refine Nat.le_trans (zx_le w _) ?_
        rw [BitVec.toNat_ushiftRight]
        exact Nat.shiftRight_le _ _
      exact Nat.le_trans this (Nat.le_trans (zx_le w a) ha.2)
    cases ib with
    | none => exact ⟨Nat.zero_le _, hbase⟩
    | some r =>
      obtain ⟨lb, hb'⟩ := r
      simp only [ivLshr]
      split
      · next hc =>
        -- The amount is pinned, so the real shift is exactly `hb'`.
        simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hc
        obtain ⟨⟨⟨⟨heq, hlt⟩, hw0⟩, hw64⟩, hmod⟩ := hc
        obtain ⟨hbl, hbh⟩ := hb
        have hbv : b.toNat = hb' := by omega
        refine ⟨Nat.zero_le _, ?_⟩
        simp only [evalBin]
        refine Nat.le_trans (zx_le w _) ?_
        rw [BitVec.toNat_ushiftRight]
        -- `(zx w b).toNat` is `b.toNat % 2 ^ w`, which the guard pins.
        have hz : (zx w b).toNat = hb' := by
          simp only [zx, BitVec.toNat_and, wmask_toNat w hw0 hw64, hbv]
          rw [Nat.and_two_pow_sub_one_eq_mod]
          exact Nat.mod_eq_of_lt hmod
        rw [hz]
        -- Shifting a larger value right by the same amount gives more.
        simp only [Nat.shiftRight_eq_div_pow]
        exact Nat.div_le_div_right (Nat.le_trans (zx_le w a) ha.2)
      · exact ⟨Nat.zero_le _, hbase⟩

theorem ivSub_sound {w : Nat} {ia ib : Iv} {a b : BitVec 64}
    (ha : ia.holds a) (hb : ib.holds b) :
    (ivSub ia ib).holds (evalBin .sub w a b) := by
  cases ia with
  | none => exact trivial
  | some q =>
    cases ib with
    | none => exact trivial
    | some r =>
      obtain ⟨la, ha'⟩ := q
      obtain ⟨lb, hb'⟩ := r
      simp only [Iv.holds] at ha hb
      simp only [ivSub]
      split
      · -- The result cannot be negative, so the subtraction does not
        -- wrap, and truncation only shrinks what is left.
        next hge =>
        have hble : b.toNat ≤ a.toNat := by omega
        refine ⟨Nat.zero_le _, ?_⟩
        have : (evalBin .sub w a b).toNat ≤ (a - b).toNat := zx_le w _
        rw [BitVec.toNat_sub_of_le hble] at this
        omega
      · exact trivial

theorem ivMinMax_sound {w : Nat} {ia ib : Iv} {v a b : BitVec 64}
    (ha : ia.holds a) (hb : ib.holds b)
    (hv : v = zx w a ∨ v = zx w b) :
    (ivMinMax ia ib).holds v := by
  cases ia with
  | none => exact trivial
  | some q =>
    cases ib with
    | none => exact trivial
    | some r =>
      obtain ⟨la, ha'⟩ := q
      obtain ⟨lb, hb'⟩ := r
      simp only [Iv.holds] at ha hb
      have hza := zx_le w a
      have hzb := zx_le w b
      refine ⟨Nat.zero_le _, ?_⟩
      rcases hv with h | h <;> subst h <;> omega

theorem ivCast_sound {w frm : Nat} {op : CastOp} {ia : Iv} {a : BitVec 64}
    (ha : ia.holds a) :
    (ivCast op frm ia).holds (evalCast op frm w a) := by
  cases ia with
  | none => exact trivial
  | some q =>
    obtain ⟨la, ha'⟩ := q
    simp only [Iv.holds] at ha
    cases op with
    | zext =>
      refine ⟨Nat.zero_le _, ?_⟩
      simp only [evalCast]
      exact Nat.le_trans (zx_le w _) (Nat.le_trans (zx_le frm a) ha.2)
    | trunc =>
      refine ⟨Nat.zero_le _, ?_⟩
      simp only [evalCast]
      exact Nat.le_trans (zx_le w a) ha.2
    | sext =>
      simp only [ivCast]
      split
      · next hok =>
        -- Below the sign bit a sign extension changes nothing.
        obtain ⟨hfrm, hlt⟩ := hok
        have hid : sx frm a = a := sx_id frm hfrm a (by omega)
        refine ⟨Nat.zero_le _, ?_⟩
        simp only [evalCast, hid]
        exact Nat.le_trans (zx_le w a) ha.2
      · exact trivial

/-! ## What the launch says about a symbol

A work-item id is bounded by the launch that started it, and by nothing
else. The analysis therefore carries one bound per symbol, and the final
theorem is quantified over the work items the launch admits rather than
over every context the type allows.

Without this the result would be true and useless: a kernel indexed by
`lx` has no bound at all if `lx` may be any 32-bit number, so no
certificate could ever check.
-/

/-- An upper bound for each symbol, from the launch geometry. The default
    is what `evalOp` guarantees on its own, since it truncates to 32 bits. -/
structure SymBounds where
  gx : Nat := 4294967295
  gy : Nat := 4294967295
  gz : Nat := 4294967295
  lx : Nat := 4294967295
  ly : Nat := 4294967295
  lz : Nat := 4294967295
  deriving Repr, Inhabited

def SymBounds.get (sb : SymBounds) : Sym → Nat
  | .gx => sb.gx
  | .gy => sb.gy
  | .gz => sb.gz
  | .lx => sb.lx
  | .ly => sb.ly
  | .lz => sb.lz

/-- The work items a launch admits. Stated on the truncated value, which
    is what `evalOp` actually reads. -/
def Ctx.within (c : Ctx) (sb : SymBounds) : Prop :=
  ∀ s, (zx 32 (c.get s)).toNat ≤ sb.get s

/-- Every context is within the default bounds, because `evalOp`
    truncates to 32 bits. This is what makes the default honest. -/
theorem Ctx.within_default (c : Ctx) : c.within {} := by
  intro s
  have h : (zx 32 (c.get s)).toNat ≤ 4294967295 := by
    simp only [zx, BitVec.toNat_and]
    have := Nat.and_le_right (n := (c.get s).toNat) (m := (wmask 32).toNat)
    have hm : (wmask 32).toNat = 4294967295 := by
      have := wmask_toNat 32 (by omega) (by omega)
      simpa using this
    omega
  simpa [SymBounds.get] using (by cases s <;> exact h)

/-- How far a register is known to be a multiple of a power of two.

    `al.at i = k` claims that the register's value is a multiple of
    `2 ^ k`. An interval carries no such fact, and without one a bound
    cannot be rounded down: `a <= 8064` alone permits `a = 8063`, and
    `8063 ||| 384` is `8191`.

    It is kept as a separate array rather than folded into `Iv`, so that
    every theorem about an interval stays about exactly what it was
    about. `BufEnv` is kept beside `Env` for the same reason. -/
abbrev AlignEnv := Array Nat

/-- A register no claim mentions is a multiple of `2 ^ 0`, which every
    number is. -/
def AlignEnv.at (al : AlignEnv) (i : Nat) : Nat :=
  if h : i < al.size then al[i] else 0

/-- Out of range `regs[i]!` is `0`, and zero is a multiple of anything,
    so this needs no size condition. -/
def AlignEnv.holds (al : AlignEnv) (regs : Array Val) : Prop :=
  ∀ i, regs[i]!.v.toNat % 2 ^ al.at i = 0

theorem AlignEnv.holds_at {al : AlignEnv} {regs : Array Val}
    (h : al.holds regs) (i : Nat) :
    regs[i]!.v.toNat % 2 ^ al.at i = 0 := h i

/-- The claim that says nothing: every register is a multiple of one.

    A kernel whose bounds do not turn on alignment carries this, and
    every alignment check then passes without constraining anything. -/
def noAlign : AlignEnv := #[]

/-- An operand's alignment. An immediate carries its own. -/
def alignOpd (al : AlignEnv) : Opd → Nat
  | .reg r => al.at r
  | .imm c => ctz 64 c.toNat

/-- What a step's result is provably a multiple of.

    Only a left shift and a bitwise or are read. A shift by `k` places
    makes its result a multiple of `2 ^ k` whatever it shifts, and an or
    of two multiples is a multiple. That pair is what a compiler emits
    when it folds a small field into a larger aligned one, and it is the
    one shape where a bound cannot be rounded from the interval alone.

    Every other operation claims `0`, which every value satisfies. The
    claim is capped at 64 because a wider one is about bits no 64-bit
    value has. -/
def alignOf (al : AlignEnv) : Op → Nat
  | .bin .shl w _ (.imm c) => min (zx w c).toNat 64
  | .bin .or_ _ a b => min (min (alignOpd al a) (alignOpd al b)) 64
  | _ => 0

/-- Round a bound down to a multiple of `2 ^ k`. -/
def ivRound (k : Nat) : Iv → Iv
  | some (lo, hi) => some (lo, hi - hi % 2 ^ k)
  | none => none

/-- Masking to a width keeps a multiple a multiple. `zx` is an and, and
    an and cannot set a bit its operand has clear. -/
theorem zx_mod {k w : Nat} {x : BitVec 64} (h : x.toNat % 2 ^ k = 0) :
    (zx w x).toNat % 2 ^ k = 0 := by
  simp only [zx, BitVec.toNat_and]
  rw [Nat.and_comm]
  exact and_mod _ _ _ h

/-- An or of two multiples is a multiple. -/
theorem or_mod {a b k : Nat} (ha : a % 2 ^ k = 0) (hb : b % 2 ^ k = 0) :
    (a ||| b) % 2 ^ k = 0 := by
  rw [← Nat.and_two_pow_sub_one_eq_mod] at *
  rw [Nat.and_or_distrib_right, ha, hb]
  rfl

/-- A weaker alignment follows from a stronger one. -/
theorem mod_of_le {x k k' : Nat} (h : k ≤ k') (hz : x % 2 ^ k' = 0) :
    x % 2 ^ k = 0 :=
  Nat.mod_eq_zero_of_dvd
    (Nat.dvd_trans (Nat.pow_dvd_pow 2 h) (Nat.dvd_iff_mod_eq_zero.mpr hz))

/-- An operand's claim holds of the value it reads. -/
theorem alignOpd_sound {al : AlignEnv} {regs : Array Val}
    (hal : al.holds regs) (o : Opd) :
    (rd regs o).v.toNat % 2 ^ alignOpd al o = 0 := by
  cases o with
  | reg r => exact hal r
  | imm c => exact Nat.mod_eq_zero_of_dvd (ctz_dvd 64 c.toNat)

/-- A left shift by `k` places leaves a multiple of `2 ^ k`. -/
theorem shl_mod {w : Nat} {x k : BitVec 64} :
    (evalBin .shl w x k).toNat % 2 ^ min (zx w k).toNat 64 = 0 := by
  refine zx_mod ?_
  rw [BitVec.toNat_shiftLeft]
  refine Nat.mod_eq_zero_of_dvd ?_
  refine (Nat.dvd_mod_iff (Nat.pow_dvd_pow 2 (Nat.min_le_right _ 64))).mpr ?_
  rw [Nat.shiftLeft_eq]
  exact Nat.dvd_trans (Nat.pow_dvd_pow 2 (Nat.min_le_left _ 64))
    (Nat.dvd_mul_left _ _)

/-- A binary step's result is the operation applied to what its operands
    read, once the pointer check has passed. -/
theorem evalOp_bin {c : Ctx} {blk : Nat} {regs : Array Val}
    {op : BinOp} {w : Nat} {a b : Opd} {v : Val}
    (hev : evalOp c blk regs (.bin op w a b) = .ok v) :
    v.v = evalBin op w (rd regs a).v (rd regs b).v := by
  simp only [evalOp] at hev
  split at hev
  · simp_all
  · injection hev with hv; subst hv; rfl

/-- The alignment a step claims really holds of its result.

    Every case but the two named claims `2 ^ 0`, and every number is a
    multiple of one. -/
theorem alignOf_sound {c : Ctx} {al : AlignEnv} {blk : Nat}
    {regs : Array Val} {op : Op} {v : Val}
    (hal : al.holds regs) (hev : evalOp c blk regs op = .ok v) :
    v.v.toNat % 2 ^ alignOf al op = 0 := by
  match op with
  | .bin .shl w a (.imm k) =>
      rw [evalOp_bin hev]
      simpa only [alignOf, rd] using (shl_mod (w := w) (k := k)
        (x := (rd regs a).v))
  | .bin .or_ w a b =>
      rw [evalOp_bin hev]
      simp only [alignOf, evalBin]
      refine zx_mod ?_
      rw [BitVec.toNat_or]
      exact or_mod
        (mod_of_le (Nat.le_trans (Nat.min_le_left _ 64)
          (Nat.min_le_left _ _)) (alignOpd_sound hal a))
        (mod_of_le (Nat.le_trans (Nat.min_le_left _ 64)
          (Nat.min_le_right _ _)) (alignOpd_sound hal b))
  | .sym _ | .const _ | .cast _ _ _ _ | .icmp _ _ _ _ | .sel _ _ _
  | .gep _ _ _ _ _
  | .bin .add _ _ _ | .bin .sub _ _ _ | .bin .mul _ _ _
  | .bin .and_ _ _ _ | .bin .xor_ _ _ _ | .bin .lshr _ _ _
  | .bin .ashr _ _ _ | .bin .udiv _ _ _ | .bin .urem _ _ _
  | .bin .sdiv _ _ _ | .bin .srem _ _ _ | .bin .smin _ _ _
  | .bin .smax _ _ _ | .bin .umin _ _ _ | .bin .umax _ _ _
  | .bin .shl _ _ (.reg _) =>
      simp only [alignOf, Nat.pow_zero, Nat.mod_one]

/-- What an operation can produce, read through the operands' claims and
    the launch bounds.

    Anything this does not model returns `none`, which claims nothing. The
    list is deliberately short: it covers the address arithmetic a bounds
    question turns on, and refuses the rest rather than guessing. -/
def transferRaw (sb : SymBounds) (e : Env) : Op → Iv
  | .sym s => some (0, sb.get s)
  | .const v => ivConst v
  | .bin .add w a b => ivAdd w (ivOpd e a) (ivOpd e b)
  | .bin .mul w a b => ivMul w (ivOpd e a) (ivOpd e b)
  | .bin .sub _ a b => ivSub (ivOpd e a) (ivOpd e b)
  | .bin .and_ _ a b => ivAnd (ivOpd e a) (ivOpd e b)
  | .bin .or_ _ a b => ivOr (ivOpd e a) (ivOpd e b)
  | .bin .shl _ a b => ivShl (ivOpd e a) (ivOpd e b)
  | .bin .lshr w a b => ivLshr w (ivOpd e a) (ivOpd e b)
  | .bin .smin _ a b => ivMinMax (ivOpd e a) (ivOpd e b)
  | .bin .smax _ a b => ivMinMax (ivOpd e a) (ivOpd e b)
  | .bin .umin _ a b => ivMinMax (ivOpd e a) (ivOpd e b)
  | .bin .umax _ a b => ivMinMax (ivOpd e a) (ivOpd e b)
  | .cast op frm _ a => ivCast op frm (ivOpd e a)
  | .gep base idx idxw scale off =>
      ivGep idxw scale off (ivOpd e base) (ivOpd e idx)
  -- A comparison is a flag, so it is 0 or 1 whatever it compares.
  | .icmp _ _ _ _ => some (0, 1)
  -- A select yields one of its arms, so the join covers it.
  | .sel _ a b => ivJoin (ivOpd e a) (ivOpd e b)
  | _ => none

/-- What a step's result must satisfy: what the operation can produce,
    rounded down by what it is a multiple of.

    Rounding is the whole of what an alignment buys, and `ivOr` cannot
    be sharpened without one. With `a <= 8064` and nothing else known,
    `8063 ||| 384` is `8191`, so 8191 is exact. Knowing `a` is a
    multiple of 128 is what makes 8191 unreachable and 8064 the bound,
    and that is the difference between reading inside a tile and
    reading past it. -/
def transfer (sb : SymBounds) (e : Env) (al : AlignEnv) (op : Op) : Iv :=
  ivRound (alignOf al op) (transferRaw sb e op)

theorem transfer_icmp (sb : SymBounds) (e : Env) (al : AlignEnv)
    (op : CmpOp) (w : Nat) (a b : Opd) :
    transfer sb e al (.icmp op w a b) = some (0, 1) := by
  simp only [transfer, transferRaw, alignOf, ivRound]

/-- Rounding a bound down keeps it sound, as long as the value really is
    a multiple. -/
theorem ivRound_sound {k : Nat} {iv : Iv} {x : BitVec 64}
    (hm : x.toNat % 2 ^ k = 0) (h : iv.holds x) :
    (ivRound k iv).holds x := by
  cases iv with
  | none => exact trivial
  | some q =>
    obtain ⟨lo, hi⟩ := q
    simp only [Iv.holds, ivRound] at h ⊢
    exact ⟨h.1, round_le _ _ _ h.2 hm⟩

/-- A comparison really is 0 or 1, so the flag's interval is sound without
    knowing anything about what was compared. -/
theorem ofBool_holds (b : Bool) : Iv.holds (some (0, 1)) (ofBool b) := by
  cases b <;> simp [ofBool, Iv.holds]

theorem evalCmp_holds (op : CmpOp) (w : Nat) (a b : BitVec 64) :
    Iv.holds (some (0, 1)) (evalCmp op w a b) := by
  unfold evalCmp
  exact ofBool_holds _

/-! ## The composition theorem

Each transfer function is sound for its own operation. This puts them
together: whatever `evalOp` produces, the certificate's claim for that
operation contains it. An operation the transfer function does not model
claims `none`, which contains everything, so the theorem holds there
without the operation being understood at all.
-/

theorem transferRaw_sound {sb : SymBounds} {e : Env} {regs : Array Val}
    {c : Ctx} {blk : Nat}
    (h : e.holds regs) (hc : c.within sb) (op : Op) {v : Val}
    (hev : evalOp c blk regs op = .ok v) :
    (transferRaw sb e op).holds v.v := by
  cases op with
  | sym s =>
    -- The launch bounds the symbol, and `evalOp` truncates it.
    simp only [evalOp, Except.ok.injEq] at hev
    subst hev
    exact ⟨Nat.zero_le _, hc s⟩
  | const w =>
    simp only [evalOp, Except.ok.injEq] at hev
    subst hev
    exact ivConst_sound w
  | bin bop w a b =>
    -- `evalOp` refuses pointer arithmetic, so reaching `.ok` means both
    -- operands were plain integers and the result is `evalBin`.
    simp only [evalOp] at hev
    split at hev
    · exact absurd hev (by simp)
    · simp only [Except.ok.injEq] at hev
      subst hev
      cases bop with
      | add => exact ivAdd_sound (ivOpd_sound h a) (ivOpd_sound h b)
      | mul => exact ivMul_sound (ivOpd_sound h a) (ivOpd_sound h b)
      | sub => exact ivSub_sound (ivOpd_sound h a) (ivOpd_sound h b)
      | and_ => exact ivAnd_sound (ivOpd_sound h a) (ivOpd_sound h b)
      | or_ => exact ivOr_sound (ivOpd_sound h a) (ivOpd_sound h b)
      | shl => exact ivShl_sound (ivOpd_sound h a) (ivOpd_sound h b)
      | lshr => exact ivLshr_sound (ivOpd_sound h a) (ivOpd_sound h b)
      | smin =>
        -- A minimum or maximum is one operand or the other,
        -- each truncated to the operation's width.
        refine ivMinMax_sound (w := w) (ivOpd_sound h a)
          (ivOpd_sound h b) ?_
        simp only [evalBin]
        split
        · exact Or.inl rfl
        · exact Or.inr rfl
      | smax =>
        refine ivMinMax_sound (w := w) (ivOpd_sound h a)
          (ivOpd_sound h b) ?_
        simp only [evalBin]
        split
        · exact Or.inr rfl
        · exact Or.inl rfl
      | umin =>
        refine ivMinMax_sound (w := w) (ivOpd_sound h a)
          (ivOpd_sound h b) ?_
        simp only [evalBin]
        split
        · exact Or.inl rfl
        · exact Or.inr rfl
      | umax =>
        refine ivMinMax_sound (w := w) (ivOpd_sound h a)
          (ivOpd_sound h b) ?_
        simp only [evalBin]
        split
        · exact Or.inr rfl
        · exact Or.inl rfl
      | _ => exact trivial
  | cast cop f w a =>
    simp only [evalOp] at hev
    split at hev
    · exact absurd hev (by simp)
    · simp only [Except.ok.injEq] at hev
      subst hev
      exact ivCast_sound (ivOpd_sound h a)
  | icmp cop w a b =>
    simp only [evalOp] at hev
    split at hev
    · exact absurd hev (by simp)
    · simp only [Except.ok.injEq] at hev
      subst hev
      exact evalCmp_holds cop w _ _
  | sel cnd a b =>
    simp only [evalOp] at hev
    split at hev
    · exact absurd hev (by simp)
    · simp only [Except.ok.injEq] at hev
      subst hev
      -- The result is one arm or the other, and the join covers both.
      split
      · exact ivJoin_sound_right (ivOpd_sound h b)
      · exact ivJoin_sound_left (ivOpd_sound h a)
  | gep base idx idxw scale off =>
    simp only [evalOp] at hev
    split at hev
    · exact absurd hev (by simp)
    · simp only [Except.ok.injEq] at hev
      subst hev
      exact ivGep_sound (ivOpd_sound h base) (ivOpd_sound h idx)

/-! ## One step, which is the induction's step case

`runStep` writes one register. A certificate survives that write when its
claim for the written register contains what the operation produced, and
every other register is untouched. This is the case the eventual whole-
program induction repeats, so proving it here is proving the hard part
once.
-/

/-- Whether the certificate's claim for a step's result is justified. A
    step that writes nothing is accepted without a condition, since it
    cannot invalidate a claim about registers. -/
def checkStep (sb : SymBounds) (e : Env) (al : AlignEnv) : Step → Bool
  | .assign dst op =>
      (transfer sb e al op).subset (e.at dst)
        -- The alignment claim must be one the operation justifies, or
        -- the rounding it licenses would not be sound.
        && al.at dst ≤ alignOf al op
  | _ => true

/-- An alignment claim survives a write it justifies.

    Every other register keeps its value, so its claim keeps holding; out
    of range the write is dropped. A register the claim does not mention
    is a multiple of one, which every value is. -/
theorem AlignEnv.holds_set {al : AlignEnv} {regs : Array Val}
    {dst : Nat} {v : Val}
    (h : al.holds regs) (hv : v.v.toNat % 2 ^ al.at dst = 0) :
    al.holds (regs.set! dst v) := by
  intro i
  by_cases hi : dst = i
  · subst hi
    by_cases hd : dst < regs.size
    · rw [Array.getElem!_set!_self _ _ _ hd]; exact hv
    · have : regs.set! dst v = regs := by
        simp [Array.set!_eq_setIfInBounds, Array.setIfInBounds, hd]
      rw [this]; exact h dst
  · rw [Array.getElem!_set!_ne _ _ _ _ hi]; exact h i

/-- A step's claim holds of what it produced: the operation's own bound,
    rounded by what the result is a multiple of. -/
theorem transfer_sound {sb : SymBounds} {e : Env} {al : AlignEnv}
    {regs : Array Val} {c : Ctx} {blk : Nat}
    (h : e.holds regs) (hal : al.holds regs) (hc : c.within sb) (op : Op)
    {v : Val} (hev : evalOp c blk regs op = .ok v) :
    (transfer sb e al op).holds v.v :=
  ivRound_sound (alignOf_sound hal hev) (transferRaw_sound h hc op hev)

/-- Writing one register preserves the certificate when the value written
    satisfies that register's claim. Every other register keeps its value,
    and out of range the write is dropped and the old value stands.

    Both the steps and the phis write registers, so this is proved once
    and used by each. -/
theorem Env.holds_set {e : Env} {regs : Array Val} {dst : Nat} {v : Val}
    (h : e.holds regs) (hv : (e.at dst).holds v.v) :
    e.holds (regs.set! dst v) := by
  intro i
  by_cases hi : dst = i
  · subst hi
    by_cases hd : dst < regs.size
    · rw [Array.getElem!_set!_self _ _ _ hd]; exact hv
    · have : regs.set! dst v = regs := by
        simp [Array.set!_eq_setIfInBounds, Array.setIfInBounds, hd]
      rw [this]; exact h dst
  · rw [Array.getElem!_set!_ne _ _ _ _ hi]; exact h i

/-- The step case. A checked step preserves the certificate's claim.

    The write lands in `dst`, where `checkStep` has verified the claim
    contains what `evalOp` produced. Every other register keeps its value,
    and with it the claim it already satisfied. Out of range the write is
    dropped entirely, and the old value stands. -/
theorem checkStep_sound {sb : SymBounds} {e : Env} {al : AlignEnv}
    {c : Ctx} {blk : Nat} {st st' : St}
    (h : e.holds st.regs) (hal : al.holds st.regs) (hc : c.within sb)
    (dst : Nat) (op : Op)
    (hchk : checkStep sb e al (.assign dst op) = true)
    (hrun : runStep c blk st (.assign dst op) = .ok st') :
    e.holds st'.regs ∧ al.holds st'.regs := by
  simp only [runStep, bind, Except.bind] at hrun
  split at hrun
  · exact absurd hrun (by simp)
  · next v hev =>
    simp only [Except.ok.injEq] at hrun
    subst hrun
    simp only [checkStep, Bool.and_eq_true, decide_eq_true_eq] at hchk
    -- The alignment claim is one the operation justifies, so the
    -- rounding the claim licenses is sound.
    have halv : v.v.toNat % 2 ^ al.at dst = 0 :=
      mod_of_le hchk.2 (alignOf_sound hal hev)
    refine ⟨Env.holds_set h ?_, AlignEnv.holds_set hal halv⟩
    exact Iv.subset_sound hchk.1 (transfer_sound h hal hc op hev)

/-- Every step but an assignment leaves the registers alone: they push an
    event and nothing else. A claim about registers therefore survives
    them without any condition. -/
theorem runStep_regs_of_not_assign {c : Ctx} {blk : Nat} {st st' : St}
    {stp : Step} (hrun : runStep c blk st stp = .ok st')
    (hne : ∀ dst op, stp ≠ .assign dst op) : st'.regs = st.regs := by
  cases stp with
  | assign dst op => exact absurd rfl (hne dst op)
  | store site ptr bytes =>
    simp only [runStep] at hrun
    split at hrun
    · exact absurd hrun (by simp)
    · simp only [Except.ok.injEq] at hrun; subst hrun; rfl
  | load site ptr bytes =>
    simp only [runStep] at hrun
    split at hrun
    · exact absurd hrun (by simp)
    · simp only [Except.ok.injEq] at hrun; subst hrun; rfl
  | barrier site =>
    simp only [runStep, Except.ok.injEq] at hrun; subst hrun; rfl
  | ldsStore site ptr bytes val =>
    simp only [runStep] at hrun
    split at hrun
    · exact absurd hrun (by simp)
    · simp only [Except.ok.injEq] at hrun; subst hrun; rfl
  | ldsLoad site ptr bytes =>
    simp only [runStep] at hrun
    split at hrun
    · exact absurd hrun (by simp)
    · simp only [Except.ok.injEq] at hrun; subst hrun; rfl

/-- The step case for any step at all, which is what a fold needs. -/
theorem runStep_sound {sb : SymBounds} {e : Env} {al : AlignEnv}
    {c : Ctx} {blk : Nat} {st st' : St}
    (h : e.holds st.regs) (hal : al.holds st.regs) (hc : c.within sb)
    {stp : Step}
    (hchk : checkStep sb e al stp = true)
    (hrun : runStep c blk st stp = .ok st') :
    e.holds st'.regs ∧ al.holds st'.regs := by
  by_cases ha : ∃ dst op, stp = .assign dst op
  · obtain ⟨dst, op, rfl⟩ := ha
    exact checkStep_sound h hal hc dst op hchk hrun
  · have hne : ∀ dst op, stp ≠ .assign dst op := by
      intro dst op heq
      exact ha ⟨dst, op, heq⟩
    rw [runStep_regs_of_not_assign hrun hne]
    exact ⟨h, hal⟩

/-! ## The fold over a block's steps

`runBlock` folds `runStep` over the block's steps. With the step case in
hand the fold is an induction, and the result is that a certificate every
step of which checks survives the whole block.
-/

/-- Whether every step of a list is justified by the certificate. -/
def checkSteps (sb : SymBounds) (e : Env) (al : AlignEnv) :
    List Step → Bool
  | [] => true
  | s :: rest => checkStep sb e al s && checkSteps sb e al rest

/-- Running a list of steps, which is what the array fold unfolds to. -/
def runStepList (c : Ctx) (blk : Nat) : St → List Step → Except Err St
  | st, [] => .ok st
  | st, s :: rest => do
      let st' ← runStep c blk st s
      runStepList c blk st' rest

/-- A certificate that checks every step survives them all.

    This is the induction the whole-program proof needs over a block. Each
    step either writes a register whose claim was verified, or writes no
    register at all. -/
theorem runStepList_sound {sb : SymBounds} {e : Env} {al : AlignEnv}
    {c : Ctx} {blk : Nat} (hc : c.within sb) :
    ∀ (steps : List Step) {st st' : St},
      e.holds st.regs → al.holds st.regs →
      checkSteps sb e al steps = true →
      runStepList c blk st steps = .ok st' →
      e.holds st'.regs ∧ al.holds st'.regs
  | [], st, st', h, hal, _, hrun => by
      simp only [runStepList, Except.ok.injEq] at hrun
      subst hrun; exact ⟨h, hal⟩
  | s :: rest, st, st', h, hal, hchk, hrun => by
      simp only [checkSteps, Bool.and_eq_true] at hchk
      obtain ⟨h1, h2⟩ := hchk
      simp only [runStepList, bind, Except.bind] at hrun
      split at hrun
      · exact absurd hrun (by simp)
      · next mid hmid =>
        have hm := runStep_sound h hal hc h1 hmid
        exact runStepList_sound hc rest hm.1 hm.2 h2 hrun

/-- `runBlock` folds over an `Array`, and the theorem above is about a
    `List`. Without this bridge the result would be about a function this
    file defined rather than the one the tool runs. -/
theorem foldlM_eq_runStepList (c : Ctx) (blk : Nat) :
    ∀ (l : List Step) (st : St),
      List.foldlM (fun s step => runStep c blk s step) st l
        = runStepList c blk st l
  | [], st => by simp [runStepList, pure, Except.pure]
  | a :: rest, st => by
    simp only [List.foldlM_cons, runStepList, bind, Except.bind]
    cases h : runStep c blk st a with
    | error e => simp
    | ok st' => simp [foldlM_eq_runStepList c blk rest st']

theorem array_fold_eq (c : Ctx) (blk : Nat) (steps : Array Step) (st : St) :
    steps.foldlM (init := st) (fun s step => runStep c blk s step)
      = runStepList c blk st steps.toList := by
  rw [← Array.foldlM_toList, foldlM_eq_runStepList]

/-- The block case, stated against the fold `runBlock` actually performs.

    A certificate that justifies every step of a block survives running
    that block's steps. What is still missing above this is the phis, the
    terminator's refinement, and the induction across blocks. The full
    version below, `block_full`, adds all three. -/
theorem block_steps_sound {sb : SymBounds} {e : Env} {al : AlignEnv}
    {c : Ctx} {blk : Nat} (hc : c.within sb)
    (steps : Array Step) {st st' : St} (h : e.holds st.regs)
    (hal : al.holds st.regs)
    (hchk : checkSteps sb e al steps.toList = true)
    (hrun : steps.foldlM (init := st)
              (fun s step => runStep c blk s step) = .ok st') :
    e.holds st'.regs ∧ al.holds st'.regs := by
  rw [array_fold_eq] at hrun
  exact runStepList_sound hc steps.toList h hal hchk hrun

/-! ## The phis

`runPhis` reads one arm per phi, chosen by the predecessor, and commits
them together through `writeBack`. The certificate cannot know which
predecessor an execution came from, so the check demands that *every*
arm's claim fits the destination's. Whichever arm is taken, the value is
then contained.
-/

/-- `Array.all` is stated over indices; membership is what a `find?`
    result gives. This bridges them. -/
theorem all_of_mem {α : Type} {f : α → Bool} {xs : Array α}
    (h : xs.all f = true) {a : α} (ha : a ∈ xs) : f a = true := by
  obtain ⟨i, hi, rfl⟩ := Array.getElem_of_mem ha
  exact Array.all_eq_true.mp h i hi

/-- Every arm of a phi must fit the claim made for its destination. -/
def checkPhi (e : Env) (p : Phi) : Bool :=
  p.arms.all (fun a => (ivOpd e a.2).subset (e.at p.dst))

def checkPhis (e : Env) (phis : Array Phi) : Bool :=
  phis.all (checkPhi e)

/-- Committing a list of writes preserves the certificate when each value
    written satisfies its register's claim. -/
theorem writeBack_sound {e : Env} :
    ∀ (regs : Array Val) (pairs : List (Nat × Val)), e.holds regs →
      (∀ d v, (d, v) ∈ pairs → (e.at d).holds v.v) →
      e.holds (writeBack regs pairs)
  | regs, [], h, _ => h
  | regs, (d, v) :: rest, h, hp => by
      simp only [writeBack]
      refine writeBack_sound _ rest ?_ ?_
      · exact Env.holds_set h (hp d v (by simp))
      · intro d' v' hm
        exact hp d' v' (by simp [hm])

/-- The pairs `runPhis` collects all satisfy their destinations' claims,
    when every phi checks. The fold builds the list, so this is an
    induction over it. -/
theorem phi_pairs_sound {e : Env} {regs : Array Val} {blk prev : Nat}
    (h : e.holds regs) :
    ∀ (ps : List Phi) (acc : List (Nat × Val)),
      (∀ p, p ∈ ps → checkPhi e p = true) →
      (∀ d v, (d, v) ∈ acc → (e.at d).holds v.v) →
      ∀ {out : List (Nat × Val)},
        List.foldlM (m := Except Err) (fun acc p =>
          match p.arms.find? (fun a => a.1 == prev) with
          | none => .error (.noPhiArm blk prev)
          | some a => .ok ((p.dst, rd regs a.2) :: acc)) acc ps = .ok out →
        ∀ d v, (d, v) ∈ out → (e.at d).holds v.v
  | [], acc, _, hacc, out, hf => by
      simp only [List.foldlM_nil, pure, Except.pure, Except.ok.injEq] at hf
      subst hf; exact hacc
  | p :: rest, acc, hps, hacc, out, hf => by
      simp only [List.foldlM_cons, bind, Except.bind] at hf
      -- The first split reaches the bind, not the arm: it names the
      -- accumulator the step produced. A second split opens the `find?`
      -- that produced it.
      split at hf
      · exact absurd hf (by simp)
      · rename_i mid hstep
        split at hstep
        · exact absurd hstep (by simp)
        · rename_i arm hfind
          simp only [Except.ok.injEq] at hstep
          subst hstep
          have hnew : ∀ d v, (d, v) ∈ (p.dst, rd regs arm.2) :: acc →
              (e.at d).holds v.v := by
            intro d v hm
            cases hm with
            | head =>
              -- `find?` chose one of this phi's own arms, so a check
              -- covering every arm covers it.
              have harm : arm ∈ p.arms := Array.mem_of_find?_eq_some hfind
              have hp : p.arms.all
                  (fun a => (ivOpd e a.2).subset (e.at p.dst)) = true := by
                simpa [checkPhi] using hps p (by simp)
              have hall : (ivOpd e arm.2).subset (e.at p.dst) = true :=
                all_of_mem hp harm
              exact Iv.subset_sound hall (ivOpd_sound h arm.2)
            | tail _ hrest => exact hacc d v hrest
          exact phi_pairs_sound h rest _
            (fun q hq => hps q (by simp [hq])) hnew hf

/-- The same, with one environment per incoming edge.

    `E q` is what the edge from `q` delivers. The phis read the arm whose
    predecessor is `prev`, so only `E prev` need hold of the registers,
    and each arm is checked against the environment its own edge sends.
    That is what lets a loop's back edge carry the guard it passed. -/
theorem phi_pairs_at {E : Nat → Env} {e : Env} {regs : Array Val}
    {blk prev : Nat} (h : (E prev).holds regs) :
    ∀ (ps : List Phi) (acc : List (Nat × Val)),
      (∀ p ∈ ps, ∀ a ∈ p.arms,
        (ivOpd (E a.1) a.2).subset (e.at p.dst) = true) →
      (∀ d v, (d, v) ∈ acc → (e.at d).holds v.v) →
      ∀ {out : List (Nat × Val)},
        List.foldlM (m := Except Err) (fun acc p =>
          match p.arms.find? (fun a => a.1 == prev) with
          | none => .error (.noPhiArm blk prev)
          | some a => .ok ((p.dst, rd regs a.2) :: acc)) acc ps = .ok out →
        ∀ d v, (d, v) ∈ out → (e.at d).holds v.v
  | [], acc, _, hacc, out, hf => by
      simp only [List.foldlM_nil, pure, Except.pure, Except.ok.injEq] at hf
      subst hf; exact hacc
  | p :: rest, acc, hps, hacc, out, hf => by
      simp only [List.foldlM_cons, bind, Except.bind] at hf
      split at hf
      · exact absurd hf (by simp)
      · rename_i mid hstep
        split at hstep
        · exact absurd hstep (by simp)
        · rename_i arm hfind
          simp only [Except.ok.injEq] at hstep
          subst hstep
          have hnew : ∀ d v, (d, v) ∈ (p.dst, rd regs arm.2) :: acc →
              (e.at d).holds v.v := by
            intro d v hm
            cases hm with
            | head =>
              have harm : arm ∈ p.arms := Array.mem_of_find?_eq_some hfind
              -- `find?` chose the arm whose predecessor is `prev`, so the
              -- environment that arm's edge sends is the one that holds.
              have hpv : arm.1 = prev := by
                have := Array.find?_eq_some_iff_getElem.mp hfind
                simpa using this.1
              have hsub : (ivOpd (E arm.1) arm.2).subset (e.at p.dst) = true :=
                hps p (by simp) arm harm
              rw [hpv] at hsub
              exact Iv.subset_sound hsub (ivOpd_sound h arm.2)
            | tail _ hrest => exact hacc d v hrest
          exact phi_pairs_at h rest _
            (fun q hq => hps q (by simp [hq])) hnew hf

/-- The phi case, stated against `runPhis` itself.

    A certificate whose claim for each phi's destination covers every one
    of that phi's arms survives the phis, whichever predecessor the
    execution arrived from. -/
theorem runPhis_sound {e : Env} {regs regs' : Array Val} {blk prev : Nat}
    (phis : Array Phi) (h : e.holds regs)
    (hchk : checkPhis e phis = true)
    (hrun : runPhis blk prev regs phis = .ok regs') :
    e.holds regs' := by
  simp only [runPhis, bind, Except.bind] at hrun
  split at hrun
  · exact absurd hrun (by simp)
  · rename_i pairs hpairs
    simp only [Except.ok.injEq] at hrun
    subst hrun
    refine writeBack_sound _ pairs h ?_
    rw [← Array.foldlM_toList] at hpairs
    refine phi_pairs_sound h phis.toList [] ?_ (by simp) hpairs
    intro q hq
    exact all_of_mem hchk (by simpa using hq)

/-- The per-edge phi case, stated against `runPhis` itself. -/
theorem runPhis_at {E : Nat → Env} {e : Env} {regs regs' : Array Val}
    {blk prev : Nat} (phis : Array Phi)
    (hbase : e.holds regs) (h : (E prev).holds regs)
    (hchk : ∀ p ∈ phis, ∀ a ∈ p.arms,
      (ivOpd (E a.1) a.2).subset (e.at p.dst) = true)
    (hrun : runPhis blk prev regs phis = .ok regs') :
    e.holds regs' := by
  simp only [runPhis, bind, Except.bind] at hrun
  split at hrun
  · exact absurd hrun (by simp)
  · rename_i pairs hpairs
    simp only [Except.ok.injEq] at hrun
    subst hrun
    -- A register the phis do not write keeps the target's claim; one
    -- they do write gets its arm's, read on that arm's own edge.
    refine writeBack_sound _ pairs hbase ?_
    rw [← Array.foldlM_toList] at hpairs
    refine phi_pairs_at (e := e) h phis.toList [] ?_ (by simp) hpairs
    intro q hq a ha
    exact hchk q (by simpa using hq) a ha

/-! ## Which buffer, which is the other half of a claim

`Iv` bounds a `Val`'s offset and says nothing about the buffer it points
into, while an access is in bounds only relative to one buffer's size. So
a certificate claims two things per register, and this is the second.

It is kept as a separate array rather than folded into `Iv` so that every
theorem above stays about exactly what it was about. A claim about buffers
and a claim about offsets are proved apart and used together.
-/

/-- Which buffer a register points into, if the certificate says. `none`
    claims nothing, as everywhere else. Numbering follows `Val.buf`: 0 is
    a plain integer and `k+1` points into buffer `k`. -/
abbrev BufEnv := Array (Option Nat)

def BufEnv.at (b : BufEnv) (i : Nat) : Option Nat :=
  if h : i < b.size then b[i] else none

/-- A buffer claim says where a register points *when it points at all*.

    Every register starts at `⟨0, 0⟩`, a plain integer, and only later
    becomes a pointer. Demanding exact equality at every state would make
    a claim about any such register false before its first assignment, and
    no useful certificate could be written. Allowing 0 costs nothing,
    because an access through a plain integer is refused by `runStep`
    before any event is pushed: the caller that needs the exact buffer
    always knows the value is not an integer. -/
def BufEnv.holds (b : BufEnv) (regs : Array Val) : Prop :=
  ∀ i t, b.at i = some t → regs[i]!.buf = t ∨ regs[i]!.buf = 0

theorem BufEnv.holds_at {b : BufEnv} {regs : Array Val} (h : b.holds regs)
    (i t : Nat) (ht : b.at i = some t) :
    regs[i]!.buf = t ∨ regs[i]!.buf = 0 := h i t ht

/-- What an operand's buffer is claimed to be. An immediate is always a
    plain integer, which is a fact rather than a claim. -/
def bufOpd (b : BufEnv) : Opd → Option Nat
  | .reg i => b.at i
  | .imm _ => some 0

theorem bufOpd_sound {b : BufEnv} {regs : Array Val} (h : b.holds regs)
    (o : Opd) (t : Nat) (ht : bufOpd b o = some t) :
    (rd regs o).buf = t ∨ (rd regs o).buf = 0 := by
  cases o with
  | imm v =>
    simp only [bufOpd, Option.some.injEq] at ht
    subst ht; exact Or.inl rfl
  | reg i => simpa [rd] using BufEnv.holds_at h i t ht

/-- When the value is known not to be a plain integer, the claim pins it
    down exactly. -/
theorem bufOpd_exact {b : BufEnv} {regs : Array Val} (h : b.holds regs)
    (o : Opd) (t : Nat) (ht : bufOpd b o = some t)
    (hnz : (rd regs o).buf ≠ 0) : (rd regs o).buf = t := by
  rcases bufOpd_sound h o t ht with h1 | h2
  · exact h1
  · exact absurd h2 hnz

/-- The buffer an operation's result points into.

    Most operations produce a plain integer: `evalOp` builds `⟨0, _⟩` for
    every arithmetic and comparison case, and refuses pointer arithmetic
    outright. Only `gep` carries a buffer through, and `sel` passes one of
    its arms along. -/
def bufTransfer (b : BufEnv) : Op → Option Nat
  | .const _ => some 0
  | .bin _ _ _ _ => some 0
  | .cast _ _ _ _ => some 0
  | .icmp _ _ _ _ => some 0
  | .sym _ => some 0
  | .gep base _ _ _ _ => bufOpd b base
  -- A select yields one arm or the other, so a claim is only safe when
  -- both arms agree.
  | .sel _ x y =>
      match bufOpd b x, bufOpd b y with
      | some p, some q => if p == q then some p else none
      | _, _ => none

theorem bufTransfer_sound {b : BufEnv} {regs : Array Val} {c : Ctx}
    {blk : Nat} (h : b.holds regs) (op : Op) {v : Val} {t : Nat}
    (ht : bufTransfer b op = some t)
    (hev : evalOp c blk regs op = .ok v) : v.buf = t ∨ v.buf = 0 := by
  cases op with
  | sym s =>
    simp only [bufTransfer, Option.some.injEq] at ht
    simp only [evalOp, Except.ok.injEq] at hev
    subst ht; subst hev; exact Or.inr rfl
  | const w =>
    simp only [bufTransfer, Option.some.injEq] at ht
    simp only [evalOp, Except.ok.injEq] at hev
    subst ht; subst hev; exact Or.inr rfl
  | bin bop w x y =>
    simp only [bufTransfer, Option.some.injEq] at ht
    simp only [evalOp] at hev
    split at hev
    · exact absurd hev (by simp)
    · simp only [Except.ok.injEq] at hev
      subst ht; subst hev; exact Or.inr rfl
  | cast cop f w x =>
    simp only [bufTransfer, Option.some.injEq] at ht
    simp only [evalOp] at hev
    split at hev
    · exact absurd hev (by simp)
    · simp only [Except.ok.injEq] at hev
      subst ht; subst hev; exact Or.inr rfl
  | icmp cop w x y =>
    simp only [bufTransfer, Option.some.injEq] at ht
    simp only [evalOp] at hev
    split at hev
    · exact absurd hev (by simp)
    · simp only [Except.ok.injEq] at hev
      subst ht; subst hev; exact Or.inr rfl
  | sel cnd x y =>
    simp only [bufTransfer] at ht
    simp only [evalOp] at hev
    split at hev
    · exact absurd hev (by simp)
    · simp only [Except.ok.injEq] at hev
      subst hev
      -- Both arms had to agree for a claim to be made, so whichever the
      -- condition selects carries the same buffer.
      split at ht
      · next q r hx hy =>
        split at ht
        · next heq =>
          simp only [Option.some.injEq] at ht
          subst ht
          have hqr : q = r := by simpa using heq
          split
          · rcases bufOpd_sound h y r hy with h1 | h2
            · exact Or.inl (by rw [h1, hqr])
            · exact Or.inr h2
          · exact bufOpd_sound h x q hx
        · exact absurd ht (by simp)
      · exact absurd ht (by simp)
  | gep base idx idxw scale off =>
    simp only [bufTransfer] at ht
    simp only [evalOp] at hev
    split at hev
    · exact absurd hev (by simp)
    · simp only [Except.ok.injEq] at hev
      subst hev
      exact bufOpd_sound h base t ht

/-! ## The access check, which is the point of all of it

An access is in bounds when its offset plus its width fits the buffer it
reaches. The certificate claims a buffer and an interval for the pointer,
and those two together decide it without running anything.

This is stated against `checkEvent` from the bounds spec, so a checked
access is in bounds by the same definition P0-1 already uses rather than
a second one that might differ.
-/

/-- Whether the certificate justifies one access.

    Both halves of the claim are needed: an interval alone does not say
    which buffer, and a buffer alone does not say where in it. Two further
    conditions come from the bounds spec rather than from the analysis. An
    access whose end does not fit in 64 bits wrapped, so the total is
    required to fit. And a zero-width access would be allowed to sit
    exactly at the end of a buffer, which `checkEvent` rejects, so the
    width is required to be positive. -/
def checkAccess (e : Env) (b : BufEnv) (sizes : BufSizes)
    (ptr : Opd) (bytes : Nat) : Bool :=
  match bufOpd b ptr, ivOpd e ptr with
  | some (t + 1), some (_, hi) =>
      -- `t + 1` because `Val.buf` reserves 0 for a plain integer, and an
      -- integer is never a legal access.
      t < sizes.size && 0 < bytes && hi + bytes ≤ sizes[t]!
        && hi + bytes < 18446744073709551616
  | _, _ => false

/-- A checked access really is in bounds, by the bounds spec's own
    definition rather than a second one that might differ from it. -/
theorem checkAccess_sound {e : Env} {b : BufEnv} {regs : Array Val}
    {sizes : BufSizes} {k : Kernel} {c : Ctx} {site bytes : Nat} {ptr : Opd}
    {kind : EvKind}
    (hiv : e.holds regs) (hbuf : b.holds regs)
    (hchk : checkAccess e b sizes ptr bytes = true)
    -- `runStep` refuses an access through a plain integer before pushing
    -- any event, so a caller always has this.
    (hnz : (rd regs ptr).buf ≠ 0)
    (hkind : kind ≠ .barrier) :
    checkEvent k sizes c ⟨kind, site, (rd regs ptr).buf - 1,
                          (rd regs ptr).v, bytes, none⟩ = .ok () := by
  unfold checkAccess at hchk
  -- Both halves of the claim have to be present, or the check is false.
  cases hb : bufOpd b ptr with
  | none => rw [hb] at hchk; exact absurd hchk (by simp)
  | some tv =>
    cases tv with
    | zero => rw [hb] at hchk; exact absurd hchk (by simp)
    | succ t =>
      cases hi : ivOpd e ptr with
      | none => rw [hb, hi] at hchk; exact absurd hchk (by simp)
      | some pr =>
        obtain ⟨lo, hhi⟩ := pr
        rw [hb, hi] at hchk
        simp only [Bool.and_eq_true, decide_eq_true_eq] at hchk
        obtain ⟨⟨⟨hsz, hpos⟩, hfit⟩, hnw⟩ := hchk
        have hbv : (rd regs ptr).buf = t + 1 :=
          bufOpd_exact hbuf ptr _ hb hnz
        have hov : (rd regs ptr).v.toNat ≤ hhi := by
          have hc := ivOpd_sound hiv ptr
          rw [hi] at hc
          exact hc.2
        have hsize : sizes[t]! = sizes[t] := by simp [hsz]
        rw [hsize] at hfit
        have hkb : (kind == EvKind.barrier) = false := by simpa using hkind
        simp only [checkEvent, hbv, Nat.add_sub_cancel, hkb,
                   Bool.false_eq_true, ite_false]
        have hge : ¬ (t ≥ sizes.size) := by omega
        simp only [hge, ite_false, hsize]
        -- No wrap, then inside the buffer, then not past its end. The
        -- width being positive is what separates the first two.
        have h1 : ¬ ((rd regs ptr).v.toNat + bytes
            ≥ 18446744073709551616) := by omega
        simp only [h1, ite_false]
        have h2 : ¬ ((rd regs ptr).v.toNat ≥ sizes[t]) := by omega
        simp only [h2, ite_false]
        have h3 : ¬ ((rd regs ptr).v.toNat + bytes > sizes[t]) := by omega
        simp only [h3, ite_false]

/-! ## Every access a checked step performs is in bounds

The register claims and the access claims come together here. A step is
fully checked when the certificate justifies both the register it writes
and the memory it touches, and the result is that the events a run
accumulates all pass the bounds spec.
-/

/-- Every event accumulated so far is in bounds. -/
def EventsOk (k : Kernel) (sizes : BufSizes) (c : Ctx)
    (ev : Array Event) : Prop :=
  ∀ i, i < ev.size → checkEvent k sizes c ev[i]! = .ok ()

theorem EventsOk_push {k : Kernel} {sizes : BufSizes} {c : Ctx}
    {ev : Array Event} {x : Event} (h : EventsOk k sizes c ev)
    (hx : checkEvent k sizes c x = .ok ()) :
    EventsOk k sizes c (ev.push x) := by
  intro i hi
  rw [Array.size_push] at hi
  by_cases hlast : i = ev.size
  · subst hlast
    simpa [Array.getElem!_eq_getD, Array.getD, Array.getElem_push] using hx
  · have hlt : i < ev.size := by omega
    have hkeep : (ev.push x)[i]! = ev[i]! := by
      rw [Array.getElem!_eq_getD, Array.getElem!_eq_getD,
          Array.getD, Array.getD]
      simp only [Array.size_push]
      rw [dite_eq_left_of_eq_true (by simp; omega),
          dite_eq_left_of_eq_true (by simp [hlt])]
      exact Array.getElem_push_lt hlt
    rw [hkeep]
    exact h i hlt

/-- Whether the buffer claimed for a register is justified by the
    operation that writes it. A register the certificate says nothing
    about needs no justification. -/
def bufOk (b : BufEnv) (dst : Nat) (op : Op) : Bool :=
  match b.at dst with
  | none => true
  | some t => bufTransfer b op == some t

/-- A step is fully checked when the certificate justifies the register it
    writes and the memory it touches. -/
def checkStepFull (sb : SymBounds) (e : Env) (al : AlignEnv) (b : BufEnv)
    (sizes : BufSizes) : Step → Bool
  | .assign dst op =>
      (transfer sb e al op).subset (e.at dst) && bufOk b dst op
        && al.at dst ≤ alignOf al op
  | .store _ ptr bytes => checkAccess e b sizes ptr bytes
  | .load _ ptr bytes => checkAccess e b sizes ptr bytes
  | .ldsStore _ ptr bytes _ => checkAccess e b sizes ptr bytes
  | .ldsLoad _ ptr bytes => checkAccess e b sizes ptr bytes
  | .barrier _ => true

theorem checkStepFull_imp_checkStep {sb : SymBounds} {e : Env} {al : AlignEnv} {b : BufEnv}
    {sizes : BufSizes} {stp : Step}
    (h : checkStepFull sb e al b sizes stp = true) :
    checkStep sb e al stp = true := by
  cases stp <;> simp_all [checkStepFull, checkStep]

/-- A fully checked step leaves every accumulated access in bounds.

    An assignment pushes no event. A barrier pushes one the bounds spec
    accepts outright. Every other step pushes exactly the access the
    certificate justified. -/
theorem checkStepFull_events {sb : SymBounds} {e : Env} {al : AlignEnv} {b : BufEnv}
    {sizes : BufSizes}
    {k : Kernel} {c : Ctx} {blk : Nat} {st st' : St} {stp : Step}
    (hiv : e.holds st.regs) (hbuf : b.holds st.regs)
    (hev : EventsOk k sizes c st.ev)
    (hchk : checkStepFull sb e al b sizes stp = true)
    (hrun : runStep c blk st stp = .ok st') :
    EventsOk k sizes c st'.ev := by
  cases stp with
  | assign dst op =>
    -- No event is pushed, so the old ones are still the only ones.
    simp only [runStep, bind, Except.bind] at hrun
    split at hrun
    · exact absurd hrun (by simp)
    · simp only [Except.ok.injEq] at hrun; subst hrun; exact hev
  | barrier site =>
    simp only [runStep, Except.ok.injEq] at hrun
    subst hrun
    refine EventsOk_push hev ?_
    simp [checkEvent]
  | store site ptr bytes =>
    simp only [runStep] at hrun
    split at hrun
    · exact absurd hrun (by simp)
    · rename_i hz
      simp only [Except.ok.injEq] at hrun
      subst hrun
      exact EventsOk_push hev
        (checkAccess_sound hiv hbuf (by simpa [checkStepFull] using hchk)
          (by simpa using hz) (by simp))
  | load site ptr bytes =>
    simp only [runStep] at hrun
    split at hrun
    · exact absurd hrun (by simp)
    · rename_i hz
      simp only [Except.ok.injEq] at hrun
      subst hrun
      exact EventsOk_push hev
        (checkAccess_sound hiv hbuf (by simpa [checkStepFull] using hchk)
          (by simpa using hz) (by simp))
  | ldsStore site ptr bytes val =>
    simp only [runStep] at hrun
    split at hrun
    · exact absurd hrun (by simp)
    · rename_i hz
      simp only [Except.ok.injEq] at hrun
      subst hrun
      exact EventsOk_push hev
        (checkAccess_sound hiv hbuf (by simpa [checkStepFull] using hchk)
          (by simpa using hz) (by simp))
  | ldsLoad site ptr bytes =>
    simp only [runStep] at hrun
    split at hrun
    · exact absurd hrun (by simp)
    · rename_i hz
      simp only [Except.ok.injEq] at hrun
      subst hrun
      exact EventsOk_push hev
        (checkAccess_sound hiv hbuf (by simpa [checkStepFull] using hchk)
          (by simpa using hz) (by simp))

/-- The buffer claim's write lemma, matching `Env.holds_set`. -/
theorem BufEnv.holds_set {b : BufEnv} {regs : Array Val} {dst : Nat}
    {v : Val} (h : b.holds regs)
    (hv : ∀ t, b.at dst = some t → v.buf = t ∨ v.buf = 0) :
    b.holds (regs.set! dst v) := by
  intro i t ht
  by_cases hi : dst = i
  · subst hi
    by_cases hd : dst < regs.size
    · rw [Array.getElem!_set!_self _ _ _ hd]; exact hv t ht
    · have hsame : regs.set! dst v = regs := by
        simp [Array.set!_eq_setIfInBounds, Array.setIfInBounds, hd]
      rw [hsame]; exact h dst t ht
  · rw [Array.getElem!_set!_ne _ _ _ _ hi]; exact h i t ht

/-- A fully checked step preserves the buffer half of the certificate. -/
theorem checkStepFull_buf {sb : SymBounds} {e : Env} {al : AlignEnv} {b : BufEnv}
    {sizes : BufSizes}
    {c : Ctx} {blk : Nat} {st st' : St} {stp : Step}
    (hbuf : b.holds st.regs)
    (hchk : checkStepFull sb e al b sizes stp = true)
    (hrun : runStep c blk st stp = .ok st') :
    b.holds st'.regs := by
  by_cases ha : ∃ dst op, stp = .assign dst op
  · obtain ⟨dst, op, rfl⟩ := ha
    simp only [runStep, bind, Except.bind] at hrun
    split at hrun
    · exact absurd hrun (by simp)
    · next v hev =>
      simp only [Except.ok.injEq] at hrun
      subst hrun
      refine BufEnv.holds_set hbuf ?_
      intro t ht
      have hb : bufOk b dst op = true :=
        (by simpa [checkStepFull] using hchk :
          ((transfer sb e al op).subset (e.at dst) = true ∧
            bufOk b dst op = true) ∧ al.at dst ≤ alignOf al op).1.2
      simp only [bufOk, ht, beq_iff_eq] at hb
      exact bufTransfer_sound hbuf op hb hev
  · have hne : ∀ dst op, stp ≠ .assign dst op := by
      intro dst op heq; exact ha ⟨dst, op, heq⟩
    rw [runStep_regs_of_not_assign hrun hne]
    exact hbuf

/-! ## The block, carrying all three invariants

A block preserves three things at once: the interval claims, the buffer
claims, and the fact that every access so far was in bounds. The first two
are what make the third provable, so they travel together.
-/

def checkStepsFull (sb : SymBounds) (e : Env) (al : AlignEnv)
    (b : BufEnv) (sizes : BufSizes) : List Step → Bool
  | [] => true
  | s :: rest =>
      checkStepFull sb e al b sizes s && checkStepsFull sb e al b sizes rest

/-- Running a fully checked list of steps keeps the certificate true and
    every access in bounds. -/
theorem runStepList_full {sb : SymBounds} {e : Env} {al : AlignEnv} {b : BufEnv}
    {sizes : BufSizes}
    {k : Kernel} {c : Ctx} {blk : Nat} (hc : c.within sb) :
    ∀ (steps : List Step) {st st' : St},
      e.holds st.regs → al.holds st.regs → b.holds st.regs →
      EventsOk k sizes c st.ev →
      checkStepsFull sb e al b sizes steps = true →
      runStepList c blk st steps = .ok st' →
      e.holds st'.regs ∧ al.holds st'.regs ∧ b.holds st'.regs
        ∧ EventsOk k sizes c st'.ev
  | [], st, st', hiv, hal, hbuf, hev, _, hrun => by
      simp only [runStepList, Except.ok.injEq] at hrun
      subst hrun; exact ⟨hiv, hal, hbuf, hev⟩
  | s :: rest, st, st', hiv, hal, hbuf, hev, hchk, hrun => by
      simp only [checkStepsFull, Bool.and_eq_true] at hchk
      obtain ⟨h1, h2⟩ := hchk
      simp only [runStepList, bind, Except.bind] at hrun
      split at hrun
      · exact absurd hrun (by simp)
      · next mid hmid =>
        have hm := runStep_sound hiv hal hc
          (checkStepFull_imp_checkStep h1) hmid
        exact runStepList_full hc rest hm.1 hm.2
          (checkStepFull_buf hbuf h1 hmid)
          (checkStepFull_events hiv hbuf hev h1 hmid) h2 hrun

/-- The same, stated against the `Array.foldlM` that `runBlock` performs. -/
theorem block_full {sb : SymBounds} {e : Env} {al : AlignEnv} {b : BufEnv}
    {sizes : BufSizes}
    {k : Kernel} {c : Ctx} {blk : Nat} (hc : c.within sb)
    (steps : Array Step) {st st' : St}
    (hiv : e.holds st.regs) (hal : al.holds st.regs)
    (hbuf : b.holds st.regs)
    (hev : EventsOk k sizes c st.ev)
    (hchk : checkStepsFull sb e al b sizes steps.toList = true)
    (hrun : steps.foldlM (init := st)
              (fun s step => runStep c blk s step) = .ok st') :
    e.holds st'.regs ∧ al.holds st'.regs ∧ b.holds st'.regs
      ∧ EventsOk k sizes c st'.ev := by
  rw [array_fold_eq] at hrun
  exact runStepList_full hc steps.toList hiv hal hbuf hev hchk hrun

/-! ## The phis, buffer half

`runPhis` moves values between registers, so a buffer claim has to survive
it exactly as an interval claim does. The check is the same shape: every
arm's claimed buffer must match the destination's.
-/

/-- Every arm of a phi must carry the buffer claimed for its destination. -/
def checkPhiBuf (b : BufEnv) (p : Phi) : Bool :=
  match b.at p.dst with
  | none => true
  | some t => p.arms.all (fun a => bufOpd b a.2 == some t)

def checkPhisBuf (b : BufEnv) (phis : Array Phi) : Bool :=
  phis.all (checkPhiBuf b)

theorem writeBack_buf {b : BufEnv} :
    ∀ (regs : Array Val) (pairs : List (Nat × Val)), b.holds regs →
      (∀ d v, (d, v) ∈ pairs → ∀ t, b.at d = some t →
        v.buf = t ∨ v.buf = 0) →
      b.holds (writeBack regs pairs)
  | regs, [], h, _ => h
  | regs, (d, v) :: rest, h, hp => by
      simp only [writeBack]
      refine writeBack_buf _ rest ?_ ?_
      · exact BufEnv.holds_set h (hp d v (by simp))
      · intro d' v' hm
        exact hp d' v' (by simp [hm])

theorem phi_pairs_buf {b : BufEnv} {regs : Array Val} {blk prev : Nat}
    (h : b.holds regs) :
    ∀ (ps : List Phi) (acc : List (Nat × Val)),
      (∀ p, p ∈ ps → checkPhiBuf b p = true) →
      (∀ d v, (d, v) ∈ acc → ∀ t, b.at d = some t →
        v.buf = t ∨ v.buf = 0) →
      ∀ {out : List (Nat × Val)},
        List.foldlM (m := Except Err) (fun acc p =>
          match p.arms.find? (fun a => a.1 == prev) with
          | none => .error (.noPhiArm blk prev)
          | some a => .ok ((p.dst, rd regs a.2) :: acc)) acc ps = .ok out →
        ∀ d v, (d, v) ∈ out → ∀ t, b.at d = some t →
          v.buf = t ∨ v.buf = 0
  | [], acc, _, hacc, out, hf => by
      simp only [List.foldlM_nil, pure, Except.pure, Except.ok.injEq] at hf
      subst hf; exact hacc
  | p :: rest, acc, hps, hacc, out, hf => by
      simp only [List.foldlM_cons, bind, Except.bind] at hf
      split at hf
      · exact absurd hf (by simp)
      · rename_i mid hstep
        split at hstep
        · exact absurd hstep (by simp)
        · rename_i arm hfind
          simp only [Except.ok.injEq] at hstep
          subst hstep
          have hnew : ∀ d v, (d, v) ∈ (p.dst, rd regs arm.2) :: acc →
              ∀ t, b.at d = some t → v.buf = t ∨ v.buf = 0 := by
            intro d v hm
            cases hm with
            | head =>
              intro t ht
              have harm : arm ∈ p.arms := Array.mem_of_find?_eq_some hfind
              have hp : p.arms.all
                  (fun a => bufOpd b a.2 == some t) = true := by
                have hc := hps p (by simp)
                simpa [checkPhiBuf, ht] using hc
              have : bufOpd b arm.2 = some t := by
                simpa using all_of_mem hp harm
              exact bufOpd_sound h arm.2 t this
            | tail _ hrest => exact hacc d v hrest
          exact phi_pairs_buf h rest _
            (fun q hq => hps q (by simp [hq])) hnew hf

/-- The phi case for the buffer half, stated against `runPhis`. -/
theorem runPhis_buf {b : BufEnv} {regs regs' : Array Val} {blk prev : Nat}
    (phis : Array Phi) (h : b.holds regs)
    (hchk : checkPhisBuf b phis = true)
    (hrun : runPhis blk prev regs phis = .ok regs') :
    b.holds regs' := by
  simp only [runPhis, bind, Except.bind] at hrun
  split at hrun
  · exact absurd hrun (by simp)
  · rename_i pairs hpairs
    simp only [Except.ok.injEq] at hrun
    subst hrun
    refine writeBack_buf _ pairs h ?_
    rw [← Array.foldlM_toList] at hpairs
    refine phi_pairs_buf h phis.toList [] ?_ (by simp) hpairs
    intro q hq
    exact all_of_mem hchk (by simpa using hq)

/-! ## The phis, alignment half

A phi moves a value between registers, so an alignment claim has to
survive it exactly as an interval claim does. Every arm must be at least
as aligned as the destination claims to be.
-/

def checkPhiAlign (al : AlignEnv) (p : Phi) : Bool :=
  p.arms.all (fun a => al.at p.dst ≤ alignOpd al a.2)

def checkPhisAlign (al : AlignEnv) (phis : Array Phi) : Bool :=
  phis.all (checkPhiAlign al)

theorem writeBack_align {al : AlignEnv} :
    ∀ (regs : Array Val) (pairs : List (Nat × Val)), al.holds regs →
      (∀ d v, (d, v) ∈ pairs → v.v.toNat % 2 ^ al.at d = 0) →
      al.holds (writeBack regs pairs)
  | regs, [], h, _ => h
  | regs, (d, v) :: rest, h, hp => by
      simp only [writeBack]
      refine writeBack_align _ rest ?_ ?_
      · exact AlignEnv.holds_set h (hp d v (by simp))
      · intro d' v' hm
        exact hp d' v' (by simp [hm])

theorem phi_pairs_align {al : AlignEnv} {regs : Array Val} {blk prev : Nat}
    (h : al.holds regs) :
    ∀ (ps : List Phi) (acc : List (Nat × Val)),
      (∀ p, p ∈ ps → checkPhiAlign al p = true) →
      (∀ d v, (d, v) ∈ acc → v.v.toNat % 2 ^ al.at d = 0) →
      ∀ {out : List (Nat × Val)},
        List.foldlM (m := Except Err) (fun acc p =>
          match p.arms.find? (fun a => a.1 == prev) with
          | none => .error (.noPhiArm blk prev)
          | some a => .ok ((p.dst, rd regs a.2) :: acc)) acc ps = .ok out →
        ∀ d v, (d, v) ∈ out → v.v.toNat % 2 ^ al.at d = 0
  | [], acc, _, hacc, out, hf => by
      simp only [List.foldlM_nil, pure, Except.pure, Except.ok.injEq] at hf
      subst hf; exact hacc
  | p :: rest, acc, hps, hacc, out, hf => by
      simp only [List.foldlM_cons, bind, Except.bind] at hf
      split at hf
      · exact absurd hf (by simp)
      · rename_i mid hstep
        split at hstep
        · exact absurd hstep (by simp)
        · rename_i arm hfind
          simp only [Except.ok.injEq] at hstep
          subst hstep
          have hnew : ∀ d v, (d, v) ∈ (p.dst, rd regs arm.2) :: acc →
              v.v.toNat % 2 ^ al.at d = 0 := by
            intro d v hm
            cases hm with
            | head =>
              have harm : arm ∈ p.arms := Array.mem_of_find?_eq_some hfind
              have hp : p.arms.all
                  (fun a => al.at p.dst ≤ alignOpd al a.2) = true := by
                simpa [checkPhiAlign] using hps p (by simp)
              have hle : al.at p.dst ≤ alignOpd al arm.2 := by
                simpa using all_of_mem hp harm
              exact mod_of_le hle (alignOpd_sound h arm.2)
            | tail _ hrest => exact hacc d v hrest
          exact phi_pairs_align h rest _
            (fun q hq => hps q (by simp [hq])) hnew hf

/-- The phi case for the alignment half, stated against `runPhis`. -/
theorem runPhis_align {al : AlignEnv} {regs regs' : Array Val}
    {blk prev : Nat}
    (phis : Array Phi) (h : al.holds regs)
    (hchk : checkPhisAlign al phis = true)
    (hrun : runPhis blk prev regs phis = .ok regs') :
    al.holds regs' := by
  simp only [runPhis, bind, Except.bind] at hrun
  split at hrun
  · exact absurd hrun (by simp)
  · rename_i pairs hpairs
    simp only [Except.ok.injEq] at hrun
    subst hrun
    refine writeBack_align _ pairs h ?_
    rw [← Array.foldlM_toList] at hpairs
    refine phi_pairs_align h phis.toList [] ?_ (by simp) hpairs
    intro q hq
    exact all_of_mem hchk (by simpa using hq)

/-! ## One block of the kernel, then all of them

With a single certificate for the whole kernel, rather than one per block,
the cross-block step is the phis plus the block case, and an induction over
`runFuel` carries it to the end.

A single certificate cannot express a guard, so this proves the kernels
whose accesses bound without one and refuses the rest. That is the tool's
usual bargain. The per-block refinement that would lift it is a precision
improvement, not a correctness prerequisite.
-/

/-- Whether the certificate justifies every block of a kernel. -/
def checkKernel (k : Kernel) (sb : SymBounds) (e : Env) (al : AlignEnv)
    (b : BufEnv) (sizes : BufSizes) : Bool :=
  k.blocks.all fun blk =>
    checkPhis e blk.phis && checkPhisBuf b blk.phis
      && checkPhisAlign al blk.phis
      && checkStepsFull sb e al b sizes blk.steps.toList

/-- Running one block preserves all three invariants, whether it hands on
    a state or returns the events. -/
theorem runBlock_full {sb : SymBounds} {e : Env} {al : AlignEnv}
    {b : BufEnv} {sizes : BufSizes}
    {k : Kernel} {c : Ctx} {st : St} {r : Sum St (Array Event)}
    (hc : c.within sb)
    (hiv : e.holds st.regs) (hal : al.holds st.regs)
    (hbuf : b.holds st.regs)
    (hev : EventsOk k sizes c st.ev)
    (hchk : checkKernel k sb e al b sizes = true)
    (hrun : runBlock k c st = .ok r) :
    (∀ st', r = .inl st' →
        e.holds st'.regs ∧ al.holds st'.regs ∧ b.holds st'.regs
          ∧ EventsOk k sizes c st'.ev)
      ∧ (∀ evs, r = .inr evs → EventsOk k sizes c evs) := by
  simp only [runBlock] at hrun
  split at hrun
  · next hcur =>
    simp only [bind, Except.bind] at hrun
    split at hrun
    · exact absurd hrun (by simp)
    · next regs hphis =>
      have hall := all_of_mem hchk (Array.getElem_mem hcur)
      -- Destructured by hand: `simp` normalises `Array.all` into an
      -- `anyM` the `obtain` cannot then eliminate.
      simp only [Bool.and_eq_true] at hall
      obtain ⟨⟨⟨hp1, hp2⟩, hp3⟩, hs⟩ := hall
      have hiv' : e.holds regs := runPhis_sound _ hiv hp1 hphis
      have hbuf' : b.holds regs := runPhis_buf _ hbuf hp2 hphis
      have hal' : al.holds regs := runPhis_align _ hal hp3 hphis
      split at hrun
      · exact absurd hrun (by simp)
      · next mid hsteps =>
        obtain ⟨hivm, halm, hbufm, hevm⟩ :=
          block_full hc (st := { st with regs := regs }) _ hiv' hal' hbuf'
            hev hs hsteps
        -- The terminator moves to another block or returns. Neither
        -- touches the registers or the events.
        split at hrun
        · simp only [Except.ok.injEq] at hrun
          subst hrun
          exact ⟨by simp, fun evs h => by
            have heq := Sum.inr.inj h
            subst heq
            exact hevm⟩
        · simp only [Except.ok.injEq] at hrun
          subst hrun
          exact ⟨fun st' h => by
            have heq := Sum.inl.inj h
            subst heq
            exact ⟨hivm, halm, hbufm, hevm⟩, by simp⟩
        · split at hrun
          · exact absurd hrun (by simp)
          · simp only [Except.ok.injEq] at hrun
            subst hrun
            exact ⟨fun st' h => by
              have heq := Sum.inl.inj h
              subst heq
              exact ⟨hivm, halm, hbufm, hevm⟩, by simp⟩
  · exact absurd hrun (by simp)

/-- The induction over `runFuel`. Every access a checked kernel performs
    is in bounds, however many blocks it runs. -/
theorem runFuel_full {sb : SymBounds} {e : Env} {al : AlignEnv}
    {b : BufEnv} {sizes : BufSizes}
    {k : Kernel} {c : Ctx} (hc : c.within sb)
    (hchk : checkKernel k sb e al b sizes = true) :
    ∀ (fuel : Nat) {st : St} {evs : Array Event},
      e.holds st.regs → al.holds st.regs → b.holds st.regs →
      EventsOk k sizes c st.ev →
      runFuel k c fuel st = .ok evs →
      EventsOk k sizes c evs
  | 0, st, evs, _, _, _, _, hrun => by
      simp only [runFuel] at hrun; exact absurd hrun (by simp)
  | n + 1, st, evs, hiv, hal, hbuf, hev, hrun => by
      simp only [runFuel, bind, Except.bind] at hrun
      split at hrun
      · exact absurd hrun (by simp)
      · next r hblk =>
        obtain ⟨hinl, hinr⟩ := runBlock_full hc hiv hal hbuf hev hchk hblk
        -- Either the block returned the events, or it handed on a state
        -- that still satisfies the certificate.
        cases r with
        | inr evs' =>
          simp only [Except.ok.injEq] at hrun
          subst hrun
          exact hinr evs' rfl
        | inl st' =>
          obtain ⟨h1, h2, h3, h4⟩ := hinl st' rfl
          exact runFuel_full hc hchk n h1 h2 h3 h4 hrun

/-! ## The whole kernel

The initial register file is the kernel's own `init` list written over
zeros, so the certificate has to be true of that before anything runs.
Both halves are checked the same way: a register `init` sets must satisfy
its claim, and a register it does not set holds zero.
-/

/-- Whether the certificate is true of the register file a run starts
    from. A claim of `none` passes, as always. -/
def checkInit (k : Kernel) (e : Env) (al : AlignEnv) (b : BufEnv) : Bool :=
  let regs := writeBack (Array.replicate k.nregs ⟨0, 0⟩) k.init.toList
  (List.range (max (max e.size b.size) al.size)).all fun i =>
    Iv.subset (ivConst regs[i]!.v) (e.at i)
      && (match b.at i with
          | none => true
          -- The integer start is allowed, matching `BufEnv.holds`.
          | some t => regs[i]!.buf == t || regs[i]!.buf == 0)
      -- An alignment claim about a starting value has to hold of it too.
      && regs[i]!.v.toNat % 2 ^ al.at i == 0

theorem checkInit_sound {k : Kernel} {e : Env} {al : AlignEnv}
    {b : BufEnv}
    (h : checkInit k e al b = true) :
    e.holds (writeBack (Array.replicate k.nregs ⟨0, 0⟩) k.init.toList)
      ∧ b.holds
          (writeBack (Array.replicate k.nregs ⟨0, 0⟩) k.init.toList)
      ∧ al.holds
          (writeBack (Array.replicate k.nregs ⟨0, 0⟩) k.init.toList) := by
  simp only [checkInit, List.all_eq_true] at h
  generalize hregs :
    writeBack (Array.replicate k.nregs ⟨0, 0⟩) k.init.toList = regs at h ⊢
  refine ⟨?_, ?_, ?_⟩
  · intro i
    by_cases hi : i < max (max e.size b.size) al.size
    · have hm : i ∈ List.range (max (max e.size b.size) al.size) := by
        simpa using hi
      have := h i hm
      simp only [Bool.and_eq_true] at this
      exact Iv.subset_sound this.1.1 (ivConst_sound regs[i]!.v)
    · -- Past both arrays the certificate claims nothing.
      have : e.at i = none := by
        simp only [Env.at]
        split
        · omega
        · rfl
      rw [this]; exact trivial
  · intro i t ht
    by_cases hi : i < max (max e.size b.size) al.size
    · have hm : i ∈ List.range (max (max e.size b.size) al.size) := by
        simpa using hi
      have hb := h i hm
      simp only [Bool.and_eq_true, ht] at hb
      simpa using hb.1.2
    · exfalso
      have : b.at i = none := by
        simp only [BufEnv.at]
        split
        · omega
        · rfl
      rw [this] at ht; simp at ht
  · intro i
    by_cases hi : i < max (max e.size b.size) al.size
    · have hm : i ∈ List.range (max (max e.size b.size) al.size) := by
        simpa using hi
      have hb := h i hm
      simp only [Bool.and_eq_true, beq_iff_eq] at hb
      exact hb.2
    · -- Past the claim array every register is a multiple of one.
      have : al.at i = 0 := by
        simp only [AlignEnv.at]
        split
        · omega
        · rfl
      rw [this]; simpa using (Nat.mod_one _)

/-- **P0-7.** A kernel whose certificate checks performs no access
    outside its buffers, for any work item and any amount of fuel.

    This is the whole point. It is quantified over the context, so it is
    not a statement about the launches somebody listed: it holds for every
    work item the kernel admits. That is what a per-input `native_decide`
    cannot give, and what the roadmap entry asked for.

    What it does not cover is a kernel that needs its own guard read to
    stay in bounds. One certificate for the whole kernel cannot say "and
    here `r` is below `M`", so such a kernel fails the check and gets no
    verdict rather than a wrong one. -/
theorem rangeSound {k : Kernel} {sb : SymBounds} {e : Env}
    {al : AlignEnv} {b : BufEnv} {sizes : BufSizes}
    (hinit : checkInit k e al b = true)
    (hchk : checkKernel k sb e al b sizes = true) :
    ∀ (c : Ctx), c.within sb → ∀ (fuel : Nat) (evs : Array Event),
      run k c fuel = .ok evs →
      ∀ i, i < evs.size → checkEvent k sizes c evs[i]! = .ok () := by
  intro c hc fuel evs hrun
  obtain ⟨hiv, hbuf, hal⟩ := checkInit_sound hinit
  simp only [run] at hrun
  exact runFuel_full hc hchk fuel hiv hal hbuf
    (by intro i hi; simp at hi) hrun

/-! ## Reading a guard back out of a branch

A branch tests a flag, and a flag bounds nothing on its own. To use a
guard, the certificate has to connect the flag back to the comparison that
set it, and connect that comparison's operand to the register the guard is
about. Both links are facts about one execution, so both have to be
proved, not assumed.

The first link is that nothing between the comparison and the branch wrote
either register. That is a syntactic property of the block, and it is what
the lemmas here establish.
-/

/-- Which register a step writes, if it writes one. -/
def Step.writes : Step → Option Nat
  | .assign dst _ => some dst
  | _ => none

/-- Whether a list of steps leaves a register alone. -/
def leaves (j : Nat) (steps : List Step) : Bool :=
  steps.all fun s => match s.writes with
    | none => true
    | some d => d != j

/-! ### Reading a block's steps again, at the end of the block

A guard on an edge bounds the register the comparison names, and nothing
else. The value the edge really carries is often computed *from* that
register, so to use the guard the block's steps have to be read a second
time, under the refinement.

That is sound only when each step's result can still be read at the end
of the block: the registers it read must hold the same values then as
when it ran, and so must the register it wrote. `leaves` already decides
that question, and `provesGuard` already asks it of a guard's own
registers. These ask it of every step.
-/

/-- The registers an operand reads. -/
def Opd.regs : Opd → List Nat
  | .reg r => [r]
  | .imm _ => []

/-- The registers an operation reads. -/
def Op.regs : Op → List Nat
  | .sym _ => []
  | .const _ => []
  | .bin _ _ a b => a.regs ++ b.regs
  | .cast _ _ _ a => a.regs
  | .icmp _ _ a b => a.regs ++ b.regs
  | .sel cnd a b => cnd.regs ++ a.regs ++ b.regs
  | .gep base idx _ _ _ => base.regs ++ idx.regs

/-- Whether every step's result can be read again at the end of the
    block: nothing later overwrites what it read or what it wrote, and it
    does not read the register it writes. Static single assignment makes
    all three true, and the check asks rather than assuming. -/
def reReadable : List Step → Bool
  | [] => true
  | s :: rest =>
      (match s with
       | .assign d op =>
           leaves d rest && (Op.regs op).all (fun r => leaves r rest)
             && !(Op.regs op).contains d
       | _ => true)
      && reReadable rest

/-- Reading an operand depends only on the registers it names. -/
theorem rd_congr {regs1 regs2 : Array Val} {a : Opd}
    (h : ∀ r ∈ a.regs, regs1[r]! = regs2[r]!) :
    rd regs1 a = rd regs2 a := by
  cases a with
  | reg i => exact h i (by simp [Opd.regs])
  | imm v => rfl

/-- And so does evaluating an operation. -/
theorem evalOp_congr {c : Ctx} {blk : Nat} {regs1 regs2 : Array Val}
    {op : Op} (h : ∀ r ∈ op.regs, regs1[r]! = regs2[r]!) :
    evalOp c blk regs1 op = evalOp c blk regs2 op := by
  cases op with
  | sym s => rfl
  | const v => rfl
  | bin o w a b =>
      have ha : rd regs1 a = rd regs2 a :=
        rd_congr fun r hr => h r (by simp [Op.regs, hr])
      have hb : rd regs1 b = rd regs2 b :=
        rd_congr fun r hr => h r (by simp [Op.regs, hr])
      simp only [evalOp, ha, hb]
  | cast o f w a =>
      have ha : rd regs1 a = rd regs2 a :=
        rd_congr fun r hr => h r (by simp [Op.regs, hr])
      simp only [evalOp, ha]
  | icmp o w a b =>
      have ha : rd regs1 a = rd regs2 a :=
        rd_congr fun r hr => h r (by simp [Op.regs, hr])
      have hb : rd regs1 b = rd regs2 b :=
        rd_congr fun r hr => h r (by simp [Op.regs, hr])
      simp only [evalOp, ha, hb]
  | sel cnd a b =>
      have hc : rd regs1 cnd = rd regs2 cnd :=
        rd_congr fun r hr => h r (by simp [Op.regs, hr])
      have ha : rd regs1 a = rd regs2 a :=
        rd_congr fun r hr => h r (by simp [Op.regs, hr])
      have hb : rd regs1 b = rd regs2 b :=
        rd_congr fun r hr => h r (by simp [Op.regs, hr])
      simp only [evalOp, hc, ha, hb]
  | gep base idx iw sc off =>
      have hbs : rd regs1 base = rd regs2 base :=
        rd_congr fun r hr => h r (by simp [Op.regs, hr])
      have hix : rd regs1 idx = rd regs2 idx :=
        rd_congr fun r hr => h r (by simp [Op.regs, hr])
      simp only [evalOp, hbs, hix]

/-- Running steps that never write a register leaves its value alone.

    This is what lets a comparison's result still be the flag the branch
    reads, and its operand still be the value that was compared. -/
theorem runStepList_untouched {c : Ctx} {blk j : Nat} :
    ∀ (steps : List Step) {st st' : St},
      leaves j steps = true →
      runStepList c blk st steps = .ok st' →
      st'.regs[j]! = st.regs[j]!
  | [], st, st', _, hrun => by
      simp only [runStepList, Except.ok.injEq] at hrun
      subst hrun; rfl
  | s :: rest, st, st', hkeep, hrun => by
      simp only [leaves, List.all_cons, Bool.and_eq_true] at hkeep
      obtain ⟨h1, h2⟩ := hkeep
      simp only [runStepList, bind, Except.bind] at hrun
      split at hrun
      · exact absurd hrun (by simp)
      · next mid hmid =>
        have hrest : mid.regs[j]! = st.regs[j]! := by
          by_cases ha : ∃ dst op, s = .assign dst op
          · obtain ⟨dst, op, rfl⟩ := ha
            simp only [Step.writes, bne_iff_ne, ne_eq] at h1
            simp only [runStep, bind, Except.bind] at hmid
            split at hmid
            · exact absurd hmid (by simp)
            · simp only [Except.ok.injEq] at hmid
              subst hmid
              exact Array.getElem!_set!_ne _ _ _ _ (by omega)
          · have hne : ∀ dst op, s ≠ .assign dst op := by
              intro dst op heq; exact ha ⟨dst, op, heq⟩
            rw [runStep_regs_of_not_assign hmid hne]
        rw [runStepList_untouched rest (by simpa [leaves] using h2) hrun,
            hrest]


/-- The register file never changes size: every write is a `set!`.

    This matters because a write past the end is dropped and the read
    comes back as the default, so a guard about a register outside the
    file would be a claim about a zero that nothing wrote. -/
theorem runStep_size {c : Ctx} {blk : Nat} {st st' : St} {stp : Step}
    (hrun : runStep c blk st stp = .ok st') :
    st'.regs.size = st.regs.size := by
  by_cases ha : ∃ dst op, stp = .assign dst op
  · obtain ⟨dst, op, rfl⟩ := ha
    simp only [runStep, bind, Except.bind] at hrun
    split at hrun
    · exact absurd hrun (by simp)
    · simp only [Except.ok.injEq] at hrun
      subst hrun
      simp [Array.set!_eq_setIfInBounds]
  · have hne : ∀ dst op, stp ≠ .assign dst op := by
      intro dst op heq; exact ha ⟨dst, op, heq⟩
    rw [runStep_regs_of_not_assign hrun hne]

theorem runStepList_size {c : Ctx} {blk : Nat} :
    ∀ (steps : List Step) {st st' : St},
      runStepList c blk st steps = .ok st' →
      st'.regs.size = st.regs.size
  | [], st, st', hrun => by
      simp only [runStepList, Except.ok.injEq] at hrun
      subst hrun; rfl
  | s :: rest, st, st', hrun => by
      simp only [runStepList, bind, Except.bind] at hrun
      split at hrun
      · exact absurd hrun (by simp)
      · next mid hmid =>
        rw [runStepList_size rest hrun, runStep_size hmid]

/-- The block's own steps, read again from a given environment.

    Each step narrows its destination's claim to the transfer function of
    its operands, read in the environment built so far. Over a refined
    environment that is what carries a guard from the register it names
    to the values computed from it. -/
def reDerive (sb : SymBounds) (al : AlignEnv) (nregs : Nat) (e : Env) :
    List Step → Env
  | [] => e
  | .assign d op :: rest =>
      -- The claim is met with the one already there, so an edge can only
      -- narrow what the block claims, never widen it. A destination the
      -- register file does not hold is left alone: out of range a write
      -- is dropped, so there is nothing to narrow.
      reDerive sb al nregs
        (if d < nregs then e.set! d (ivMeet (e.at d) (transfer sb e al op))
         else e) rest
  | _ :: rest => reDerive sb al nregs e rest

/-- Out of range an environment claims nothing. -/
theorem Env.at_ge {e : Env} {i : Nat} (h : e.size ≤ i) : e.at i = none := by
  simp only [Env.at]
  exact dite_eq_right_of_eq_false (eq_false (by omega))

/-- `Env.at` is the total read, so it agrees with `getElem!` in range and
    claims nothing out of it. -/
theorem Env.at_eq_get {e : Env} {i : Nat} (h : i < e.size) :
    e.at i = e[i]! := by
  simp only [Env.at, dite_eq_left_of_eq_true (eq_true h)]
  exact (getElem!_pos e i h).symm

/-- Setting one register's claim leaves the others alone. -/
theorem Env.at_set_ne {e : Env} {d i : Nat} {v : Iv} (h : d ≠ i) :
    Env.at (e.set! d v) i = e.at i := by
  by_cases hi : i < e.size
  · rw [Env.at_eq_get (by simpa using hi), Env.at_eq_get hi,
        Array.getElem!_set!_ne e d i v h]
  · simp only [Env.at]
    rw [dite_eq_right_of_eq_false (eq_false (by simpa using hi)),
        dite_eq_right_of_eq_false (eq_false hi)]

/-- And sets the one it names, when it is in range. -/
theorem Env.at_set_self {e : Env} {d : Nat} {v : Iv} (h : d < e.size) :
    Env.at (e.set! d v) d = v := by
  rw [Env.at_eq_get (by simpa using h),
      Array.getElem!_set!_self e d v h]

/-- Narrowing one register's claim to something the file satisfies keeps
    the environment true of the file. -/
theorem Env.holds_set_claim {e : Env} {regs : Array Val} {d : Nat} {v : Iv}
    (h : e.holds regs) (hv : v.holds regs[d]!.v) :
    Env.holds (e.set! d v) regs := by
  intro i
  by_cases hd : d = i
  · subst hd
    by_cases hs : d < e.size
    · rw [Env.at_set_self hs]; exact hv
    · -- Out of range the write is dropped, and the old claim stands.
      simp only [Env.at]
      rw [dite_eq_right_of_eq_false (eq_false (by simpa using hs))]
      exact trivial
  · rw [Env.at_set_ne hd]; exact h i

/-- **Re-reading a block's steps is sound.**

    If an environment is true of the registers at the end of a block, so
    is the environment its steps re-derive. Each step's result can still
    be read there, which `reReadable` decides, so narrowing a
    destination's claim to the transfer of its operands' claims stays
    true of the value the register actually holds. -/
theorem reDerive_holds {sb : SymBounds} {al : AlignEnv} {c : Ctx}
    {blk nregs : Nat}
    (hc : c.within sb) :
    ∀ (steps : List Step) {st mid : St} {e : Env},
      st.regs.size = nregs →
      reReadable steps = true →
      runStepList c blk st steps = .ok mid →
      -- The alignment claim holds at the end, which is where the
      -- re-read operations are evaluated.
      al.holds mid.regs →
      e.holds mid.regs →
      (reDerive sb al nregs e steps).holds mid.regs
  | [], st, mid, e, _, _, _, _, h => h
  | s :: rest, st, mid, e, hsz, hre, hrun, hal, h => by
      simp only [runStepList, bind, Except.bind] at hrun
      split at hrun
      · exact absurd hrun (by simp)
      · next s1 hs1 =>
        simp only [reReadable, Bool.and_eq_true] at hre
        obtain ⟨hhead, htail⟩ := hre
        have hsz1 : s1.regs.size = nregs := by
          rw [runStep_size hs1]; exact hsz
        cases s with
        | assign d op =>
          simp only [Bool.and_eq_true, Bool.not_eq_true',
                     List.all_eq_true] at hhead
          obtain ⟨⟨hleavesD, hleavesR⟩, hnotself⟩ := hhead
          simp only [reDerive]
          refine reDerive_holds hc rest hsz1 htail hrun hal ?_
          split
          · next hdr =>
            refine Env.holds_set_claim h ?_
            -- The step's own result is still in `d` at the end.
            have hd : mid.regs[d]! = s1.regs[d]! :=
              runStepList_untouched rest hleavesD hrun
            simp only [runStep, bind, Except.bind] at hs1
            split at hs1
            · exact absurd hs1 (by simp)
            · next v hv =>
              simp only [Except.ok.injEq] at hs1
              subst hs1
              -- Every register the step read is unchanged, so the
              -- operation may be evaluated at the end instead.
              have hsame : ∀ r ∈ Op.regs op, st.regs[r]! = mid.regs[r]! := by
                intro r hr
                have hdne : d ≠ r := by
                  intro hh
                  subst hh
                  simp only [List.contains, List.elem_eq_mem,
                             decide_eq_false_iff_not] at hnotself
                  exact hnotself hr
                have h1 : (st.regs.set! d v)[r]! = st.regs[r]! :=
                  Array.getElem!_set!_ne st.regs d r v hdne
                have h2 : mid.regs[r]! = (st.regs.set! d v)[r]! :=
                  runStepList_untouched rest (hleavesR r hr) hrun
                rw [h2, h1]
              have hcong : evalOp c blk mid.regs op = .ok v := by
                rw [← evalOp_congr hsame]; exact hv
              rw [hd, Array.getElem!_set!_self st.regs d v (by omega)]
              -- Both halves of the meet hold: the claim already there,
              -- and the transfer of the operands' claims.
              refine ivMeet_sound ?_ (transfer_sound h hal hc op hcong)
              have := h d
              rw [hd, Array.getElem!_set!_self st.regs d v (by omega)] at this
              exact this
          · exact h
        | store site ptr bytes =>
          simp only [reDerive]
          exact reDerive_holds hc rest hsz1 htail hrun hal h
        | load site ptr bytes =>
          simp only [reDerive]
          exact reDerive_holds hc rest hsz1 htail hrun hal h
        | barrier site =>
          simp only [reDerive]
          exact reDerive_holds hc rest hsz1 htail hrun hal h
        | ldsStore site ptr bytes val =>
          simp only [reDerive]
          exact reDerive_holds hc rest hsz1 htail hrun hal h
        | ldsLoad site ptr bytes =>
          simp only [reDerive]
          exact reDerive_holds hc rest hsz1 htail hrun hal h

/-- A step never moves the block pointer.

    The per-edge invariant names the block control arrived from, and the
    successor's `prev` is the block the steps ran in, so the two have to
    be the same block. -/
theorem runStep_cur {c : Ctx} {blk : Nat} {st st' : St} {stp : Step}
    (hrun : runStep c blk st stp = .ok st') : st'.cur = st.cur := by
  cases stp with
  | assign dst op =>
      simp only [runStep, bind, Except.bind] at hrun
      split at hrun
      · exact absurd hrun (by simp)
      · simp only [Except.ok.injEq] at hrun; subst hrun; rfl
  | barrier site =>
      simp only [runStep, Except.ok.injEq] at hrun
      subst hrun; rfl
  | store site ptr bytes =>
      simp only [runStep] at hrun
      split at hrun
      · exact absurd hrun (by simp)
      · simp only [Except.ok.injEq] at hrun; subst hrun; rfl
  | load site ptr bytes =>
      simp only [runStep] at hrun
      split at hrun
      · exact absurd hrun (by simp)
      · simp only [Except.ok.injEq] at hrun; subst hrun; rfl
  | ldsStore site ptr bytes val =>
      simp only [runStep] at hrun
      split at hrun
      · exact absurd hrun (by simp)
      · simp only [Except.ok.injEq] at hrun; subst hrun; rfl
  | ldsLoad site ptr bytes =>
      simp only [runStep] at hrun
      split at hrun
      · exact absurd hrun (by simp)
      · simp only [Except.ok.injEq] at hrun; subst hrun; rfl

theorem runStepList_cur {c : Ctx} {blk : Nat} :
    ∀ (steps : List Step) {st st' : St},
      runStepList c blk st steps = .ok st' → st'.cur = st.cur
  | [], st, st', hrun => by
      simp only [runStepList, Except.ok.injEq] at hrun
      subst hrun; rfl
  | s :: rest, st, st', hrun => by
      simp only [runStepList, bind, Except.bind] at hrun
      split at hrun
      · exact absurd hrun (by simp)
      · next mid hmid =>
        rw [runStepList_cur rest hrun, runStep_cur hmid]

/-- Running a list of steps splits where the list splits. -/
theorem runStepList_append {c : Ctx} {blk : Nat} :
    ∀ (l1 l2 : List Step) {st st' : St},
      runStepList c blk st (l1 ++ l2) = .ok st' →
      ∃ m, runStepList c blk st l1 = .ok m
        ∧ runStepList c blk m l2 = .ok st'
  | [], l2, st, st', hrun => ⟨st, rfl, by simpa using hrun⟩
  | s :: rest, l2, st, st', hrun => by
      simp only [List.cons_append, runStepList, bind, Except.bind] at hrun
      split at hrun
      · exact absurd hrun (by simp)
      · next mid hmid =>
        obtain ⟨m, h1, h2⟩ := runStepList_append rest l2 hrun
        refine ⟨m, ?_, h2⟩
        simp only [runStepList, bind, Except.bind, hmid]
        exact h1

/-- A guard a block proves about one register: that the branch at its end
    tests `reg < lim`, unsigned, at width `w`. -/
structure Guard where
  cond : Nat
  reg  : Nat
  w    : Nat
  lim  : Nat
  /-- Where the limit comes from. `none` means the kernel compared
      against a literal. `some m` means it compared against register `m`,
      whose claim must pin it to exactly `lim`: a kernel guards its
      indices against its own arguments, not against constants, so this is
      the case that matters. -/
  limReg : Option Nat := none
  /-- Whether the kernel compared signed. Clang emits `icmp slt` for a
      plain `int` index, which is what kernels are written with, so an
      unsigned-only guard would never fire on real IR. -/
  signed : Bool := true
  deriving Repr, Inhabited, DecidableEq

/-- The comparison a guard expects to find. -/
def Guard.cmpOp (g : Guard) : CmpOp := if g.signed then .slt else .ult

/-- The value the comparison's right side really held. -/
def Guard.limOperand (g : Guard) (regs : Array Val) : BitVec 64 :=
  match g.limReg with
  | none => BitVec.ofNat 64 g.lim
  | some m => regs[m]!.v

/-- Every register the guard reads, so the block can be checked for
    writing any of them after the comparison. -/
def Guard.regs (g : Guard) : List Nat :=
  match g.limReg with
  | none => [g.cond, g.reg]
  | some m => [g.cond, g.reg, m]

/-- The comparison writes its flag, so the flag must not be one of the
    registers it reads. -/
def Guard.distinct (g : Guard) : Bool :=
  match g.limReg with
  | none => g.cond != g.reg
  | some m => g.cond != g.reg && g.cond != m

/-- Whether a step is the comparison a guard names. Written as a match on
    the shape rather than an equality, because `Step` carries no
    `DecidableEq`. -/
def isGuardStep (g : Guard) : Step → Bool
  | .assign d (.icmp op w (.reg r) b) =>
      op == g.cmpOp && d == g.cond && r == g.reg && w == g.w
        && (match g.limReg, b with
            | none, .imm v => v == BitVec.ofNat 64 g.lim
            | some m, .reg r2 => r2 == m
            | _, _ => false)
  | _ => false

/-- Whether a block's steps really prove the guard: the comparison occurs,
    and nothing after it writes either register. The two registers must
    differ, or the comparison would clobber its own operand. -/
def provesGuard (g : Guard) : List Step → Bool
  | [] => false
  | s :: rest =>
      (isGuardStep g s && g.distinct
        && g.regs.all (fun r => leaves r rest))
        || provesGuard g rest

/-- At the branch, the flag is the comparison's result and the operand is
    what was compared. The flag is a plain integer, because `evalOp`
    refuses to compare a pointer. -/
theorem provesGuard_sound {c : Ctx} {blk : Nat} {g : Guard} :
    ∀ (steps : List Step) {st st' : St},
      g.cond < st.regs.size →
      provesGuard g steps = true →
      runStepList c blk st steps = .ok st' →
      st'.regs[g.cond]!.buf = 0
        ∧ st'.regs[g.cond]!.v
            = evalCmp g.cmpOp g.w st'.regs[g.reg]!.v
                (g.limOperand st'.regs)
  | [], st, st', _, hg, _ => by simp [provesGuard] at hg
  | s :: rest, st, st', hsz, hg, hrun => by
      simp only [runStepList, bind, Except.bind] at hrun
      split at hrun
      · exact absurd hrun (by simp)
      · next mid hmid =>
        simp only [provesGuard, Bool.or_eq_true, Bool.and_eq_true] at hg
        rcases hg with ⟨⟨hs, hdist⟩, hkeep⟩ | hlater
        · -- This step is the comparison. Read its shape back out.
          match s, hs with
          | .assign d (.icmp op w (.reg r) b), hs =>
            simp only [isGuardStep, Bool.and_eq_true, beq_iff_eq] at hs
            obtain ⟨⟨⟨⟨hop, hd⟩, hr⟩, hw⟩, hb⟩ := hs
            subst hop; subst hd; subst hr; subst hw
            simp only [runStep, bind, Except.bind] at hmid
            split at hmid
            · exact absurd hmid (by simp)
            · next val hev =>
              simp only [Except.ok.injEq] at hmid
              subst hmid
              simp only [evalOp] at hev
              split at hev
              · exact absurd hev (by simp)
              · simp only [Except.ok.injEq] at hev
                subst hev
                -- Every register the guard reads survives to the branch.
                have hkeepAll : ∀ x ∈ g.regs, leaves x rest = true := by
                  simpa using hkeep
                have hmemc : g.cond ∈ g.regs := by
                  simp only [Guard.regs]; cases g.limReg <;> simp
                have hmemr : g.reg ∈ g.regs := by
                  simp only [Guard.regs]; cases g.limReg <;> simp
                have hkc := hkeepAll g.cond hmemc
                have hkr := hkeepAll g.reg hmemr
                -- The flag is not a register the comparison reads, so the
                -- write does not disturb them.
                have hdr : g.cond ≠ g.reg := by
                  cases hl : g.limReg with
                  | none =>
                    simp only [Guard.distinct, hl, bne_iff_ne,
                               ne_eq] at hdist
                    exact hdist
                  | some m =>
                    simp only [Guard.distinct, hl, Bool.and_eq_true,
                               bne_iff_ne, ne_eq] at hdist
                    exact hdist.1
                have hcv := Array.getElem!_set!_self st.regs g.cond
                  (⟨0, evalCmp g.cmpOp g.w (rd st.regs (Opd.reg g.reg)).v
                    (rd st.regs b).v⟩ : Val) hsz
                have hrv := Array.getElem!_set!_ne st.regs g.cond g.reg
                  (⟨0, evalCmp g.cmpOp g.w (rd st.regs (Opd.reg g.reg)).v
                    (rd st.regs b).v⟩ : Val) hdr
                -- The right operand, whichever kind the kernel wrote.
                have hlim : g.limOperand st'.regs = (rd st.regs b).v := by
                  cases hl : g.limReg with
                  | none =>
                    simp only [hl] at hb
                    cases b with
                    | imm vv =>
                      simp only [beq_iff_eq] at hb
                      subst hb
                      simp [Guard.limOperand, hl, rd]
                    | reg r2 => exact absurd hb (by simp)
                  | some m =>
                    simp only [hl] at hb
                    cases b with
                    | imm vv => exact absurd hb (by simp)
                    | reg r2 =>
                      simp only [beq_iff_eq] at hb
                      subst hb
                      have hdm : g.cond ≠ r2 := by
                        simp only [Guard.distinct, hl, Bool.and_eq_true,
                                   bne_iff_ne, ne_eq] at hdist
                        exact hdist.2
                      have hkm : leaves r2 rest = true :=
                        hkeepAll r2 (by simp [Guard.regs, hl])
                      simp only [Guard.limOperand, hl, rd]
                      rw [runStepList_untouched rest hkm hrun]
                      exact congrArg Val.v
                        (Array.getElem!_set!_ne _ _ _ _ hdm)
                rw [runStepList_untouched rest hkc hrun,
                    runStepList_untouched rest hkr hrun, hcv, hrv, hlim]
                exact ⟨rfl, rfl⟩
        · refine provesGuard_sound rest ?_ hlater hrun
          rw [runStep_size hmid]; exact hsz

/-- The third link: a flag the comparison set, taken as true, really
    bounds the register.

    Both width conditions are needed, and both are stated against the sign
    bit rather than the width. A value at or above `2 ^ (w - 1)` is
    negative to a signed comparison and would compare below the limit
    while being far above it, which is exactly the unsound bound this tool
    must never give. The unsigned case does not need the stricter
    condition, but it costs nothing: real IR compares signed. -/
theorem guard_bound {g : Guard} {a : BitVec 64}
    (hw : 0 < g.w) (hw64 : g.w ≤ 64)
    (hfit : a.toNat < 2 ^ (g.w - 1)) (hlim : g.lim < 2 ^ (g.w - 1))
    (htrue : evalCmp g.cmpOp g.w a (BitVec.ofNat 64 g.lim) ≠ 0) :
    a.toNat < g.lim := by
  have hhalf : 2 ^ (g.w - 1) ≤ 2 ^ 63 :=
    Nat.pow_le_pow_right (by omega) (by omega)
  have hlim64 : g.lim < 2 ^ 64 := by
    have h2 : (2 : Nat) ^ 63 < 2 ^ 64 :=
      Nat.pow_lt_pow_right (by omega) (by omega)
    omega
  have hlv : (BitVec.ofNat 64 g.lim).toNat = g.lim := by
    simp [BitVec.toNat_ofNat, Nat.mod_eq_of_lt hlim64]
  -- Neither side is truncated, whichever way the kernel compared.
  have hfitw : a.toNat < 2 ^ g.w := by
    have : (2 : Nat) ^ (g.w - 1) ≤ 2 ^ g.w :=
      Nat.pow_le_pow_right (by omega) (by omega)
    omega
  have hlimw : g.lim < 2 ^ g.w := by
    have : (2 : Nat) ^ (g.w - 1) ≤ 2 ^ g.w :=
      Nat.pow_le_pow_right (by omega) (by omega)
    omega
  unfold Guard.cmpOp at htrue
  split at htrue
  · -- Signed, which is what clang emits for a plain `int` index.
    simp only [evalCmp, ofBool] at htrue
    have hslt : BitVec.slt (sx g.w a) (sx g.w (BitVec.ofNat 64 g.lim))
        = true := by
      cases hb : BitVec.slt (sx g.w a) (sx g.w (BitVec.ofNat 64 g.lim)) with
      | false => rw [hb] at htrue; simp at htrue
      | true => rfl
    rw [sx_id g.w hw a hfit,
        sx_id g.w hw _ (by rw [hlv]; exact hlim)] at hslt
    -- Both values are below the sign bit, so signed and natural order
    -- agree.
    rw [BitVec.slt_iff_toInt_lt] at hslt
    rw [BitVec.toInt_eq_toNat_of_lt (by omega),
        BitVec.toInt_eq_toNat_of_lt (by rw [hlv]; omega)] at hslt
    rw [hlv] at hslt
    exact_mod_cast hslt
  · -- Unsigned.
    simp only [evalCmp, ofBool] at htrue
    have hult : BitVec.ult (zx g.w a) (zx g.w (BitVec.ofNat 64 g.lim))
        = true := by
      cases hb : BitVec.ult (zx g.w a) (zx g.w (BitVec.ofNat 64 g.lim)) with
      | false => rw [hb] at htrue; simp at htrue
      | true => rfl
    have hlt : (zx g.w a).toNat
        < (zx g.w (BitVec.ofNat 64 g.lim)).toNat :=
      BitVec.ult_iff_toNat_lt.mp hult
    rw [zx_id g.w hw a hfitw] at hlt
    rw [zx_id g.w hw _ (by rw [hlv]; exact hlimw)] at hlt
    rw [hlv] at hlt
    exact hlt

/-- The same conclusion when the limit is only bounded above.

    A kernel compares its index against a register, and the certificate
    need not pin that register to one value: an upper bound is enough,
    because `a < v` and `v ≤ lim` give `a < lim`. Split-K's inner loop is
    the case that needs this. Its limit is `smin K _`, which the walk
    bounds at `K` without knowing which operand wins. -/
theorem guard_bound_le {g : Guard} {a v : BitVec 64}
    (hw : 0 < g.w) (hw64 : g.w ≤ 64)
    (hfit : a.toNat < 2 ^ (g.w - 1)) (hlim : g.lim < 2 ^ (g.w - 1))
    (hv : v.toNat ≤ g.lim)
    (htrue : evalCmp g.cmpOp g.w a v ≠ 0) :
    a.toNat < g.lim := by
  have hhalf : 2 ^ (g.w - 1) ≤ 2 ^ 63 :=
    Nat.pow_le_pow_right (by omega) (by omega)
  have hvfit : v.toNat < 2 ^ (g.w - 1) := by omega
  have hlimw : g.lim < 2 ^ g.w := by
    have : (2 : Nat) ^ (g.w - 1) ≤ 2 ^ g.w :=
      Nat.pow_le_pow_right (by omega) (by omega)
    omega
  have hfitw : a.toNat < 2 ^ g.w := by
    have : (2 : Nat) ^ (g.w - 1) ≤ 2 ^ g.w :=
      Nat.pow_le_pow_right (by omega) (by omega)
    omega
  have hvw : v.toNat < 2 ^ g.w := by omega
  -- The comparison puts `a` below `v`, and `v` is at most the limit.
  have hav : a.toNat < v.toNat := by
    unfold Guard.cmpOp at htrue
    split at htrue
    · simp only [evalCmp, ofBool] at htrue
      have hslt : BitVec.slt (sx g.w a) (sx g.w v) = true := by
        cases hb : BitVec.slt (sx g.w a) (sx g.w v) with
        | false => rw [hb] at htrue; simp at htrue
        | true => rfl
      rw [sx_id g.w hw a hfit, sx_id g.w hw v hvfit] at hslt
      rw [BitVec.slt_iff_toInt_lt] at hslt
      rw [BitVec.toInt_eq_toNat_of_lt (by omega),
          BitVec.toInt_eq_toNat_of_lt (by omega)] at hslt
      exact_mod_cast hslt
    · simp only [evalCmp, ofBool] at htrue
      have hult : BitVec.ult (zx g.w a) (zx g.w v) = true := by
        cases hb : BitVec.ult (zx g.w a) (zx g.w v) with
        | false => rw [hb] at htrue; simp at htrue
        | true => rfl
      have hlt : (zx g.w a).toNat < (zx g.w v).toNat :=
        BitVec.ult_iff_toNat_lt.mp hult
      rw [zx_id g.w hw a hfitw, zx_id g.w hw v hvw] at hlt
      exact hlt
  omega

/-! ## One certificate per block, and the guard on an edge

A single certificate for the whole kernel cannot say "and here `r` is
below `M`", so a kernel that needs its own guard read to stay in bounds
got no verdict. The fix is one environment per block, with the guard
applied on the edge out of the branch that proves it.

Refining on the edge, rather than inside the block, is what makes this
work without computing dominance: a block reached from two predecessors
gets whatever both edges deliver, and the check demands that each edge's
outgoing claim fit the successor's incoming claim.
-/

abbrev Envs := Array Env

def Envs.at (es : Envs) (i : Nat) : Env :=
  if h : i < es.size then es[i] else #[]

/-- What to report about a range verdict.

    A false is the analysis declining, never a counterexample: a kernel
    this check cannot bound may still be correct, and P0-1 is the spec
    that runs it. -/
def rangeBriefOf (v : Bool) : String :=
  if v then "ok" else "theRangeAnalysisCouldNotBound"

/-- Whether every stored environment fits the width.

    `rangeSoundAt` needs this as a statement about every index, which is
    not decidable as written. Checking the stored ones is, and a table
    says nothing past its end. -/
def envsWidthOk (es : Envs) (width : Nat) : Bool :=
  (List.range es.size).all fun i => (es.at i).size ≤ width

theorem envsWidthOk_sound {es : Envs} {width : Nat}
    (h : envsWidthOk es width = true) :
    ∀ j, (es.at j).size ≤ width := by
  intro j
  by_cases hj : j < es.size
  · have : ∀ x ∈ List.range es.size, ((es.at x).size ≤ width) = true := by
      simpa [envsWidthOk] using h
    have := this j (List.mem_range.mpr hj)
    simpa using this
  · simp [Envs.at, hj]

/-- Whether one environment's claims all fit another's, register by
    register. `width` is how far to look; past it both claim nothing. -/
def Env.subset (a b : Env) (width : Nat) : Bool :=
  (List.range width).all fun i => (a.at i).subset (b.at i)

theorem Iv.subset_trans {a b c : Iv} (hab : a.subset b = true)
    (hbc : b.subset c = true) : a.subset c = true := by
  match a, b, c with
  | _, _, none => rfl
  | none, none, some _ => exact hbc
  | none, some _, some _ => exact absurd hab (by simp [Iv.subset])
  | some _, none, some _ => exact absurd hbc (by simp [Iv.subset])
  | some (la, ha), some (lb, hb), some (lc, hc) =>
      simp only [Iv.subset, Bool.and_eq_true, decide_eq_true_eq] at *
      omega

theorem Iv.subset_refl (a : Iv) : a.subset a = true := by
  match a with
  | none => rfl
  | some (la, ha) => simp [Iv.subset]

theorem Env.subset_refl (a : Env) (width : Nat) :
    a.subset a width = true := by
  simp only [Env.subset, List.all_eq_true]
  intro i _
  exact Iv.subset_refl _

theorem Env.subset_trans {a b c : Env} {width : Nat}
    (hab : a.subset b width = true) (hbc : b.subset c width = true) :
    a.subset c width = true := by
  simp only [Env.subset, List.all_eq_true] at *
  intro i hi
  exact Iv.subset_trans (hab i hi) (hbc i hi)

/-- Meeting narrows: a met claim sits inside each half. -/
theorem Iv.subset_meet_left (a b : Iv) : (ivMeet a b).subset a = true := by
  match a, b with
  | none, b => match b with
    | none => rfl
    | some (lb, hb) => rfl
  | some (la, ha), none => exact Iv.subset_refl _
  | some (la, ha), some (lb, hb) =>
      simp only [ivMeet, Iv.subset, Bool.and_eq_true, decide_eq_true_eq]
      omega

/-- So re-reading a block's steps can only narrow an environment. An edge
    never claims more than the block it leaves. -/
theorem reDerive_subset {sb : SymBounds} {nregs width : Nat} :
    ∀ (steps : List Step) (e : Env),
      Env.subset (reDerive sb al nregs e steps) e width = true
  | [], e => Env.subset_refl _ _
  | s :: rest, e => by
      cases s with
      | assign d op =>
        simp only [reDerive]
        split
        · next hd =>
          refine Env.subset_trans (reDerive_subset rest _) ?_
          -- Only `d` moved, and it moved to a claim inside the old one.
          simp only [Env.subset, List.all_eq_true]
          intro i _
          by_cases hdi : d = i
          · subst hdi
            by_cases hes : d < e.size
            · rw [Env.at_set_self hes]
              exact Iv.subset_meet_left _ _
            · -- Out of the environment's range the write is dropped, so
              -- the claim is the one that was there.
              have h1 : Env.at (e.set! d (ivMeet (e.at d)
                  (transfer sb e al op))) d = none :=
                Env.at_ge (by simpa using Nat.le_of_not_lt hes)
              have h2 : e.at d = none :=
                Env.at_ge (Nat.le_of_not_lt hes)
              rw [h1, h2]
              exact Iv.subset_refl _
          · rw [Env.at_set_ne hdi]
            exact Iv.subset_refl _
        · exact reDerive_subset rest e
      | store site ptr bytes =>
        simp only [reDerive]; exact reDerive_subset rest e
      | load site ptr bytes =>
        simp only [reDerive]; exact reDerive_subset rest e
      | barrier site =>
        simp only [reDerive]; exact reDerive_subset rest e
      | ldsStore site ptr bytes val =>
        simp only [reDerive]; exact reDerive_subset rest e
      | ldsLoad site ptr bytes =>
        simp only [reDerive]; exact reDerive_subset rest e


theorem Env.subset_sound {a b : Env} {width : Nat} {regs : Array Val}
    (hw : b.size ≤ width)
    (hs : a.subset b width = true) (h : a.holds regs) : b.holds regs := by
  intro i
  by_cases hi : i < width
  · have hm : i ∈ List.range width := by simpa using hi
    simp only [Env.subset, List.all_eq_true] at hs
    exact Iv.subset_sound (hs i hm) (h i)
  · -- Past the arrays nothing is claimed, so there is nothing to carry.
    have : b.at i = none := by
      simp only [Env.at]
      split
      · omega
      · rfl
    rw [this]; exact trivial

/-- Tighten one register's claim to below the guard's limit. -/
def refineEnv (e : Env) (g : Guard) : Env :=
  (List.range (max e.size (g.reg + 1))).toArray.map fun i =>
    if i == g.reg then ivMeet (e.at i) (some (0, g.lim - 1)) else e.at i

theorem refineEnv_size (e : Env) (g : Guard) :
    (refineEnv e g).size = max e.size (g.reg + 1) := by
  simp [refineEnv]

theorem refineEnv_at (e : Env) (g : Guard) (i : Nat)
    (hi : i < max e.size (g.reg + 1)) :
    (refineEnv e g).at i
      = if i == g.reg then ivMeet (e.at i) (some (0, g.lim - 1))
        else e.at i := by
  rw [Env.at, dite_eq_left_of_eq_true
        (by simp [refineEnv_size e g]; omega)]
  simp [refineEnv]

theorem refineEnv_holds {e : Env} {g : Guard} {regs : Array Val}
    (h : e.holds regs) (hb : regs[g.reg]!.v.toNat < g.lim) :
    (refineEnv e g).holds regs := by
  intro i
  by_cases hi : i < max e.size (g.reg + 1)
  · rw [refineEnv_at e g i hi]
    by_cases hr : i = g.reg
    · subst hr
      simp only [beq_self_eq_true, ite_true]
      exact ivMeet_sound (h g.reg) ⟨Nat.zero_le _, by omega⟩
    · simp only [beq_iff_eq, hr, ite_false]
      exact h i
  · have hnone : (refineEnv e g).at i = none := by
      rw [Env.at, dite_eq_right_iff.mpr]
      intro hlt
      rw [refineEnv_size e g] at hlt
      omega
    rw [hnone]; exact trivial

/-- Tighten every register a list of guards names.

    A block proves more than one guard when the kernel wrote more than one
    condition: `if (r < M && c < N)` becomes a `sel` chain feeding a single
    branch, so taking the branch proves both halves. -/
def refineEnvs (e : Env) : List Guard → Env
  | [] => e
  | g :: rest => refineEnvs (refineEnv e g) rest

theorem refineEnvs_holds {regs : Array Val} :
    ∀ (gs : List Guard) (e : Env), e.holds regs →
      (∀ g ∈ gs, regs[g.reg]!.v.toNat < g.lim) →
      (refineEnvs e gs).holds regs
  | [], e, h, _ => h
  | g :: rest, e, h, hb => by
      simp only [refineEnvs]
      exact refineEnvs_holds rest _ (refineEnv_holds h (hb g (by simp)))
        (fun q hq => hb q (by simp [hq]))

/-! ## The register file's size

A guard names a register, and a read past the end of the file comes back
as the default rather than as anything the kernel wrote. The check
therefore has to know the register is in the file, which means carrying
its size. Nothing ever changes it: every write is a `set!`.
-/

theorem writeBack_size :
    ∀ (regs : Array Val) (pairs : List (Nat × Val)),
      (writeBack regs pairs).size = regs.size
  | _, [] => rfl
  | regs, (d, v) :: rest => by
      simp only [writeBack]
      rw [writeBack_size _ rest]
      simp [Array.set!_eq_setIfInBounds]

theorem runPhis_size {blk prev : Nat} {regs regs' : Array Val}
    (phis : Array Phi) (hrun : runPhis blk prev regs phis = .ok regs') :
    regs'.size = regs.size := by
  simp only [runPhis, bind, Except.bind] at hrun
  split at hrun
  · exact absurd hrun (by simp)
  · simp only [Except.ok.injEq] at hrun
    subst hrun
    exact writeBack_size _ _

theorem runBlock_size {k : Kernel} {c : Ctx} {st : St}
    {r : Sum St (Array Event)} (hrun : runBlock k c st = .ok r) :
    ∀ st', r = .inl st' → st'.regs.size = st.regs.size := by
  intro st' heq
  simp only [runBlock] at hrun
  split at hrun
  · simp only [bind, Except.bind] at hrun
    split at hrun
    · exact absurd hrun (by simp)
    · next regs hphis =>
      split at hrun
      · exact absurd hrun (by simp)
      · next mid hsteps =>
        have hmid : mid.regs.size = st.regs.size := by
          rw [array_fold_eq] at hsteps
          rw [runStepList_size _ hsteps, runPhis_size _ hphis]
        -- A terminator never writes a register.
        split at hrun
        · simp only [Except.ok.injEq] at hrun
          subst hrun
          exact absurd heq (by simp)
        · simp only [Except.ok.injEq] at hrun
          subst hrun
          rw [← Sum.inl.inj heq]; exact hmid
        · split at hrun
          · exact absurd hrun (by simp)
          · simp only [Except.ok.injEq] at hrun
            subst hrun
            rw [← Sum.inl.inj heq]; exact hmid
  · exact absurd hrun (by simp)

/-! ## The `sel` chain a conjunction compiles to

`if (r < M && c < N)` does not survive compilation as two branches. It
becomes `sel(a, b, 0)` feeding one branch, so taking that branch says both
comparisons held, not only the register the branch reads.

The walk below starts at the branch's flag and collects what a non-zero
flag forces to be non-zero. It runs backwards through the block, because a
`sel` is written after the comparisons it combines, and backwards is the
order in which each fact becomes available.
-/

/-- Whether a step is a `sel` that forces both its arms, and whether the
    registers involved survive to the end of the block. -/
def selForces (nregs : Nat) (acc : List Nat) (later : List Step) :
    Step → Option (Nat × Nat)
  | .assign d (.sel (.reg cc) (.reg aa) (.imm z)) =>
      if acc.contains d && z == 0 && d != cc && d != aa && d < nregs
          && leaves d later && leaves cc later && leaves aa later then
        some (cc, aa)
      else none
  | _ => none

/-- Grow the set of registers a non-zero flag forces. `rev` is the block's
    steps in reverse; `later` is what has already been passed, which is
    what the `leaves` conditions are checked against. -/
def growForced (nregs : Nat) : List Nat → List Step → List Step → List Nat
  | acc, _, [] => acc
  | acc, later, s :: rev =>
      let acc' := match selForces nregs acc later s with
        | some (cc, aa) => cc :: aa :: acc
        | none => acc
      growForced nregs acc' (s :: later) rev

/-- What the branch's flag forces, for a whole block. -/
def forcedNz (nregs flag : Nat) (steps : List Step) : List Nat :=
  growForced nregs [flag] [] steps.reverse

/-- One step of the walk is sound, and so is the whole of it.

    The invariant is about the end state throughout: a register in the
    accumulator is forced non-zero there, given the flag is non-zero
    there. Both sides being about the end is what lets the walk run
    backwards while the block runs forwards. -/
theorem growForced_sound {c : Ctx} {blk flag nregs : Nat} {st0 st' : St}
    (hsz : st0.regs.size = nregs) :
    ∀ (rev later : List Step) (acc : List Nat),
      runStepList c blk st0 (rev.reverse ++ later) = .ok st' →
      (∀ q ∈ acc, st'.regs[flag]!.v ≠ 0 → st'.regs[q]!.v ≠ 0) →
      ∀ q ∈ growForced nregs acc later rev,
        st'.regs[flag]!.v ≠ 0 → st'.regs[q]!.v ≠ 0
  | [], later, acc, _, hacc => by simpa [growForced] using hacc
  | s :: rev, later, acc, hrun, hacc => by
      simp only [List.reverse_cons, List.append_assoc,
                 List.singleton_append] at hrun
      simp only [growForced]
      refine growForced_sound hsz rev (s :: later) _ hrun ?_
      cases hsel : selForces nregs acc later s with
      | none => simpa [hsel] using hacc
      | some pr =>
        obtain ⟨cc, aa⟩ := pr
        match s, hsel with
        | .assign d (.sel (.reg c1) (.reg a1) (.imm z)), hsel =>
          simp only [selForces] at hsel
          split at hsel
          · next hok =>
            simp only [Option.some.injEq, Prod.mk.injEq] at hsel
            obtain ⟨hc1, ha1⟩ := hsel
            subst hc1; subst ha1
            simp only [Bool.and_eq_true, bne_iff_ne, ne_eq,
                       decide_eq_true_eq, List.contains_iff_mem] at hok
            obtain ⟨⟨⟨⟨⟨⟨⟨hd, hz⟩, hdc⟩, hda⟩, hdn⟩, hkd⟩, hkc⟩, hka⟩ := hok
            have hz0 : z = 0 := by simpa using hz
            subst hz0
            obtain ⟨pre, hpre, hrest⟩ :=
              runStepList_append rev.reverse _ hrun
            simp only [runStepList, bind, Except.bind] at hrest
            split at hrest
            · exact absurd hrest (by simp)
            · next mid hmid =>
              simp only [runStep, bind, Except.bind] at hmid
              split at hmid
              · exact absurd hmid (by simp)
              · next v hev =>
                simp only [Except.ok.injEq] at hmid
                subst hmid
                -- The register file has not changed size, so the write
                -- to `d` really lands.
                have hpsz : pre.regs.size = nregs := by
                  rw [runStepList_size _ hpre]; exact hsz
                have hdlt : d < pre.regs.size := by rw [hpsz]; exact hdn
                intro q hq hnz
                have hdnz : st'.regs[d]!.v ≠ 0 := hacc d hd hnz
                have hdv : st'.regs[d]! = v := by
                  rw [runStepList_untouched later hkd hrest]
                  exact Array.getElem!_set!_self _ _ _ hdlt
                -- Read the select apart.
                simp only [evalOp] at hev
                split at hev
                · exact absurd hev (by simp)
                · simp only [Except.ok.injEq] at hev
                  subst hev
                  -- `c1` first: a zero condition would give a zero
                  -- result, and the result is not zero.
                  have hccnz : pre.regs[c1]!.v ≠ 0 := by
                    intro h0
                    apply hdnz
                    rw [hdv]
                    simp [rd, h0]
                  have hcf : ((rd pre.regs (Opd.reg c1)).v == 0) = false := by
                    simpa [rd] using hccnz
                  -- `a1` next: the result is its value.
                  have hav : (if ((rd pre.regs (Opd.reg c1)).v == 0) = true
                        then rd pre.regs (Opd.imm 0)
                      else rd pre.regs (Opd.reg a1)) = pre.regs[a1]! := by
                    rw [hcf]
                    simp only [Bool.false_eq_true, ite_false]
                    rfl
                  -- Both survive the write and the rest of the block.
                  have hccend : st'.regs[c1]! = pre.regs[c1]! := by
                    rw [runStepList_untouched later hkc hrest]
                    exact Array.getElem!_set!_ne _ _ _ _ hdc
                  have haend : st'.regs[a1]! = pre.regs[a1]! := by
                    rw [runStepList_untouched later hka hrest]
                    exact Array.getElem!_set!_ne _ _ _ _ hda
                  simp only [List.mem_cons] at hq
                  rcases hq with h | h | h
                  · subst h; rw [hccend]; exact hccnz
                  · subst h
                    rw [haend, ← hav, ← hdv]
                    exact hdnz
                  · exact hacc q h hnz
          · exact absurd hsel (by simp)

/-- The chain, for a whole block: a non-zero flag at the branch forces
    every register the walk collected. -/
theorem forcedNz_sound {c : Ctx} {blk nregs flag : Nat} {st st' : St}
    (hsz : st.regs.size = nregs) (steps : List Step)
    (hrun : runStepList c blk st steps = .ok st')
    {q : Nat} (hq : q ∈ forcedNz nregs flag steps)
    (hnz : st'.regs[flag]!.v ≠ 0) : st'.regs[q]!.v ≠ 0 := by
  refine growForced_sound (c := c) (blk := blk) hsz steps.reverse []
    [flag] ?_ ?_ q hq hnz
  · rw [List.reverse_reverse, List.append_nil]; exact hrun
  · intro r hr
    simp only [List.mem_singleton] at hr
    subst hr
    exact fun h => h

/-! ## The per-block certificate

Everything above comes together here. Each block has its own environment;
each edge must deliver its block's claims to the successor's; and the
`then` edge of a branch whose block proves a guard may deliver a tightened
claim.
-/

/-- The guard each block proves, if any, indexed by block. -/
abbrev GuardTab := Array (List Guard)

def GuardTab.at (gt : GuardTab) (i : Nat) : List Guard :=
  if h : i < gt.size then gt[i] else []

/-- Whether a guard is usable at all: the comparison's width must be
    positive, the limit must fit it, and the register's existing claim
    must already fit it too, or `zx` would compare something other than
    the value the certificate bounds. -/
def guardOk (nregs width : Nat) (e : Env) (g : Guard) : Bool :=
  match e.at g.reg with
  | some (_, hi) =>
      g.cond < nregs && g.reg < width && 0 < g.w && g.w ≤ 64 && 0 < g.lim
        && hi < 2 ^ (g.w - 1) && g.lim < 2 ^ (g.w - 1)
        -- A limit held in a register is only a limit if the certificate
        -- pins that register to exactly one value.
        -- A limit held in a register needs only an upper bound: the
        -- kernel compares against the register's value, and `a < v`
        -- with `v ≤ lim` gives `a < lim`. Pinning it to one value would
        -- refuse split-K's `smin K _`, which the walk bounds at `K`
        -- without knowing which operand wins.
        && (match g.limReg with
            | none => true
            | some m =>
                match e.at m with
                | some (_, hm) => hm == g.lim
                | none => false)
  | none => false

theorem guardOk_parts {nregs width : Nat} {e : Env} {g : Guard}
    (h : guardOk nregs width e g = true) :
    ∃ lo hi, e.at g.reg = some (lo, hi) ∧ g.cond < nregs ∧ g.reg < width
      ∧ 0 < g.w ∧ g.w ≤ 64 ∧ 0 < g.lim ∧ hi < 2 ^ (g.w - 1)
      ∧ g.lim < 2 ^ (g.w - 1)
      ∧ ∀ m, g.limReg = some m → ∃ lm, e.at m = some (lm, g.lim) := by
  unfold guardOk at h
  split at h
  · next lo hi hat =>
    refine ⟨lo, hi, hat, ?_⟩
    simp only [Bool.and_eq_true, decide_eq_true_eq] at h
    obtain ⟨hrest, hpin⟩ := h
    refine ⟨by omega, by omega, by omega, by omega, by omega, by omega,
            by omega, ?_⟩
    intro m hm
    -- `simp only` reduces the outer match on `limReg`; `rw` leaves it.
    simp only [hm] at hpin
    -- The match on the limit register's claim now yields only its upper
    -- bound, so the lower one comes back as a witness.
    cases hatm : e.at m with
    | none => rw [hatm] at hpin; exact absurd hpin (by simp)
    | some pr =>
      obtain ⟨lm, hub⟩ := pr
      rw [hatm] at hpin
      simp only [beq_iff_eq] at hpin
      exact ⟨lm, by simp [hpin]⟩
  · exact absurd h (by simp)

def guardsOk (nregs width : Nat) (e : Env) (gs : List Guard) : Bool :=
  gs.all (guardOk nregs width e)

def provesGuards (gs : List Guard) (steps : List Step) : Bool :=
  gs.all (fun g => provesGuard g steps)

/-- Whether taking the branch forces every guard's flag.

    The branch reads one register. A guard's comparison may sit behind a
    `sel` chain, so the test is whether a non-zero value in the register
    the branch reads forces a non-zero value in the guard's flag, which
    `forcedNz` decides. -/
def guardsForced (nregs cr : Nat) (steps : List Step)
    (gs : List Guard) : Bool :=
  gs.all (fun g => (forcedNz nregs cr steps).contains g.cond)

/-- Whether every edge out of a block delivers its claims. -/
def checkTerm (sb : SymBounds) (al : AlignEnv) (es : Envs)
    (gt : GuardTab) (nregs width i : Nat)
    (blk : Block) : Bool :=
  match blk.term with
  | .ret => true
  | .jmp n => (es.at i).subset (es.at n) width
  | .br cnd t f =>
      let plain :=
        (es.at i).subset (es.at t) width && (es.at i).subset (es.at f) width
      match cnd with
      | .reg cr =>
          let gs := gt.at i
          if !gs.isEmpty
              && guardsForced nregs cr blk.steps.toList gs
              && guardsOk nregs width (es.at i) gs
              && provesGuards gs blk.steps.toList
              && reReadable blk.steps.toList then
            -- The guards hold on the `then` edge only, and the edge
            -- re-reads the block's steps under them. This has to be the
            -- same question `edgeEnv` answers, or a certificate tight
            -- enough for what the edge delivers would be refused here.
            (reDerive sb al nregs (refineEnvs (es.at i) gs)
                blk.steps.toList).subset (es.at t) width
              && (es.at i).subset (es.at f) width
          else plain
      | _ => plain

/-- The environment one block sends along one edge.

    A block's own environment has to cover every pass through it, so for
    a loop it covers the pass that leaves as well as the passes that go
    round again. The edge out of a proved guard carries more than that:
    any value taking it passed the test. `checkTerm` already computes the
    refinement for the successor's claim; this names it, so a phi can be
    read in the environment its own edge sends rather than in the block's.

    Everything else gives the target's own environment, which is what
    `checkTerm` guarantees every edge delivers. A branch whose two edges
    lead to the same block gives it too: control can arrive either way,
    and only one way proves the guard. -/
def edgeEnv (sb : SymBounds) (al : AlignEnv) (k : Kernel) (es : Envs)
    (gt : GuardTab) (nregs width q t : Nat) : Env :=
  if h : q < k.blocks.size then
    let blk := k.blocks[q]'h
    match blk.term with
    | .br (.reg cr) tt ff =>
        let gs := gt.at q
        if t == tt && t != ff && !gs.isEmpty
            && guardsForced nregs cr blk.steps.toList gs
            && guardsOk nregs width (es.at q) gs
            && provesGuards gs blk.steps.toList
            && reReadable blk.steps.toList then
          -- The guard bounds the register the comparison names. Reading
          -- the block's steps again under it carries that bound to the
          -- values computed from it, which is what a loop's back edge
          -- really delivers.
          reDerive sb al nregs (refineEnvs (es.at q) gs) blk.steps.toList
        else es.at t
    | _ => es.at t
  else es.at t

/-- Every arm of a phi must fit its destination's claim, read in the
    environment that arm's own edge sends. -/
def checkPhiAt (sb : SymBounds) (al : AlignEnv) (k : Kernel) (es : Envs)
    (gt : GuardTab) (nregs width t : Nat) (p : Phi) : Bool :=
  p.arms.all fun a =>
    (ivOpd (edgeEnv sb al k es gt nregs width a.1 t) a.2).subset
      ((es.at t).at p.dst)

def checkPhisAt (sb : SymBounds) (al : AlignEnv) (k : Kernel) (es : Envs)
    (gt : GuardTab) (nregs width t : Nat) (phis : Array Phi) : Bool :=
  phis.all (checkPhiAt sb al k es gt nregs width t)

/-- Whether the per-block certificate justifies the whole kernel. -/
def checkKernelAt (k : Kernel) (sb : SymBounds) (es : Envs)
    (al : AlignEnv) (gt : GuardTab)
    (b : BufEnv) (sizes : BufSizes) (width : Nat) : Bool :=
  (List.range k.blocks.size).all fun i =>
    let blk := k.blocks[i]!
    checkPhisAt sb al k es gt k.nregs width i blk.phis
      && checkPhisBuf b blk.phis
      && checkPhisAlign al blk.phis
      && checkStepsFull sb (es.at i) al b sizes blk.steps.toList
      && checkTerm sb al es gt k.nregs width i blk

/-- Every edge delivers at least the target's own claim.

    On a plain edge `edgeEnv` is that claim. On the edge out of a proved
    guard it is the refinement, which `checkTerm` has checked sits inside
    it. So the stronger invariant always implies the weaker one. -/
theorem edgeEnv_subset {k : Kernel} {es : Envs} {gt : GuardTab}
    {sb : SymBounds} {b : BufEnv} {sizes : BufSizes} {width : Nat}
    (hchk : checkKernelAt k sb es al gt b sizes width = true)
    (q t : Nat) (_ht : t < k.blocks.size) :
    (edgeEnv sb al k es gt k.nregs width q t).subset (es.at t) width = true := by
  simp only [edgeEnv]
  split
  · next hq =>
    split
    · next cr tt ff hterm =>
      split
      · next hcond =>
        -- The refined environment is what `checkTerm` compared against
        -- the `then` edge's claim.
        simp only [Bool.and_eq_true, bne_iff_ne, beq_iff_eq] at hcond
        obtain ⟨⟨⟨⟨⟨⟨hteq, hne⟩, hgs⟩, hforced⟩, hok⟩, hpv⟩, hrr⟩ := hcond
        simp only [checkKernelAt] at hchk
        have hm : q ∈ List.range k.blocks.size := by simpa using hq
        have hb := List.all_eq_true.mp hchk q hm
        simp only [Bool.and_eq_true] at hb
        have hterm' := hb.2
        have hbq : k.blocks[q]! = (k.blocks[q]'hq) := by simp [hq]
        rw [hbq] at hterm'
        simp only [checkTerm, hterm] at hterm'
        rw [ite_eq_left_of_eq_true _ _ (eq_true (by
          simp only [Bool.and_eq_true]
          exact ⟨⟨⟨⟨hgs, hforced⟩, hok⟩, hpv⟩, hrr⟩))] at hterm'
        simp only [Bool.and_eq_true] at hterm'
        rw [hteq]
        -- `checkTerm` asks exactly what this edge delivers, so the
        -- then-edge conjunct is the claim.
        exact hterm'.1
      · exact Env.subset_refl _ _
    · exact Env.subset_refl _ _
  · exact Env.subset_refl _ _

/-- Running one block under the per-block certificate.

    The interval claim moves from this block's environment to the
    successor's, and on the `then` edge of a proved guard it may tighten
    on the way. Everything else is as before. -/
theorem runBlock_at {sb : SymBounds} {es : Envs} {al : AlignEnv}
    {gt : GuardTab}
    {b : BufEnv} {sizes : BufSizes} {width : Nat}
    {k : Kernel} {c : Ctx} {st : St} {r : Sum St (Array Event)}
    (hc : c.within sb)
    (hwid : ∀ j, (es.at j).size ≤ width)
    (hsize : st.regs.size = k.nregs)
    (hal : al.holds st.regs)
    (hedge : (edgeEnv sb al k es gt k.nregs width st.prev st.cur).holds st.regs)
    (hbuf : b.holds st.regs)
    (hev : EventsOk k sizes c st.ev)
    (hchk : checkKernelAt k sb es al gt b sizes width = true)
    (hrun : runBlock k c st = .ok r) :
    (∀ st', r = .inl st' →
        (edgeEnv sb al k es gt k.nregs width st'.prev st'.cur).holds st'.regs
          ∧ al.holds st'.regs
          ∧ b.holds st'.regs
          ∧ EventsOk k sizes c st'.ev ∧ st'.regs.size = k.nregs)
      ∧ (∀ evs, r = .inr evs → EventsOk k sizes c evs) := by
  simp only [runBlock] at hrun
  split at hrun
  · next hcur =>
    -- Every edge delivers at least the target's own claim, so the
    -- stronger invariant gives the weaker one this proof already uses.
    have hiv : (es.at st.cur).holds st.regs :=
      Env.subset_sound (hwid _) (edgeEnv_subset hchk _ _ hcur) hedge
    simp only [bind, Except.bind] at hrun
    split at hrun
    · exact absurd hrun (by simp)
    · next regs hphis =>
      -- The checks for this block.
      have hall : checkPhisAt sb al k es gt k.nregs width st.cur
            (k.blocks[st.cur]'hcur).phis = true
          ∧ checkPhisBuf b (k.blocks[st.cur]'hcur).phis = true
          ∧ checkPhisAlign al (k.blocks[st.cur]'hcur).phis = true
          ∧ checkStepsFull sb (es.at st.cur) al b sizes
              (k.blocks[st.cur]'hcur).steps.toList = true
          ∧ checkTerm sb al es gt k.nregs width st.cur
              (k.blocks[st.cur]'hcur) = true := by
        simp only [checkKernelAt] at hchk
        have hm : st.cur ∈ List.range k.blocks.size := by simpa using hcur
        have hb : k.blocks[st.cur]! = (k.blocks[st.cur]'hcur) := by
          simp [hcur]
        have := List.all_eq_true.mp hchk st.cur hm
        rw [hb] at this
        simp only [Bool.and_eq_true] at this
        exact ⟨this.1.1.1.1, this.1.1.1.2, this.1.1.2, this.1.2, this.2⟩
      -- The phis read the arm whose predecessor control arrived from,
      -- and the certificate checks each arm in the environment its own
      -- edge sends. That is what carries a loop's guard onto its back
      -- edge, where the counter that took it has passed the test.
      have hiv' : (es.at st.cur).holds regs := by
        refine runPhis_at
          (E := fun q => edgeEnv sb al k es gt k.nregs width q st.cur)
          _ hiv hedge ?_ hphis
        intro pp hpp a ha
        have h2 := all_of_mem hall.1 hpp
        simp only [checkPhiAt] at h2
        exact all_of_mem h2 ha
      have hbuf' : b.holds regs := runPhis_buf _ hbuf hall.2.1 hphis
      have hal' : al.holds regs := runPhis_align _ hal hall.2.2.1 hphis
      have hsz' : regs.size = k.nregs := by
        rw [runPhis_size _ hphis]; exact hsize
      split at hrun
      · exact absurd hrun (by simp)
      · next mid hfold =>
        obtain ⟨hivm, halm, hbufm, hevm⟩ :=
          block_full hc (st := { st with regs := regs }) _ hiv' hal' hbuf'
            hev hall.2.2.2.1 hfold
        have hszm : mid.regs.size = k.nregs := by
          rw [array_fold_eq] at hfold
          rw [runStepList_size _ hfold]; exact hsz'
        have hstepsL : runStepList c st.cur { st with regs := regs }
            (k.blocks[st.cur]'hcur).steps.toList = .ok mid := by
          rw [← array_fold_eq]; exact hfold
        -- The steps do not move the block pointer, so the successor's
        -- `prev` is the block whose terminator chose it.
        have hmidcur : mid.cur = st.cur := by
          have := runStepList_cur
            (k.blocks[st.cur]'hcur).steps.toList hstepsL
          simpa using this
        have hterm := hall.2.2.2.2
        -- The terminator decides which environment must receive the claim.
        split at hrun
        · -- Return: no successor.
          simp only [Except.ok.injEq] at hrun
          subst hrun
          refine ⟨by simp, fun evs h => ?_⟩
          have heq := Sum.inr.inj h
          subst heq; exact hevm
        · -- An unconditional jump carries the claim unrefined.
          next n hjmp =>
            simp only [Except.ok.injEq] at hrun
            subst hrun
            refine ⟨fun st' h => ?_, by simp⟩
            have heq := Sum.inl.inj h
            subst heq
            simp only [checkTerm, hjmp] at hterm
            refine ⟨?_, halm, hbufm, hevm, hszm⟩
            -- A jump carries no guard, so its edge delivers the target's
            -- own claim.
            simp only [edgeEnv, hmidcur, dite_eq_left_of_eq_true (eq_true hcur), hjmp]
            exact Env.subset_sound (hwid n) hterm hivm
        · -- A branch. The `then` edge may tighten; the `else` edge may not.
          next cnd t f hbr =>
            split at hrun
            · exact absurd hrun (by simp)
            · next hptr =>
              simp only [Except.ok.injEq] at hrun
              subst hrun
              refine ⟨fun st' h => ?_, by simp⟩
              have heq := Sum.inl.inj h
              subst heq
              refine ⟨?_, halm, hbufm, hevm, hszm⟩
              simp only [checkTerm, hbr] at hterm
              split at hterm
              · rename_i cr
                split at hterm
                · -- The certificate claims guards, and the block proves
                  -- every one of them.
                  next hgood =>
                    simp only [Bool.and_eq_true,
                               Bool.not_eq_true'] at hgood
                    obtain ⟨⟨⟨⟨hne, hcond⟩, hoks⟩, hpgs⟩, hrr⟩ := hgood
                    simp only [Bool.and_eq_true] at hterm
                    by_cases hz : (rd mid.regs (Opd.reg cr)).v = 0
                    · -- The guards are false, so the `else` edge is taken
                      -- and no refinement is claimed on it.
                      simp only [hz, beq_self_eq_true, ite_true]
                      simp only [edgeEnv, hmidcur, dite_eq_left_of_eq_true (eq_true hcur), hbr,
                                 bne_self_eq_false, Bool.and_false,
                                 Bool.false_and]
                      exact Env.subset_sound (hwid f) hterm.2 hivm
                    · -- The guards are true. This is the whole point: the
                      -- edge keeps the refinement rather than handing the
                      -- successor the weaker claim.
                      have hnz : ((rd mid.regs (Opd.reg cr)).v == 0)
                          = false := by simpa using hz
                      simp only [hnz, Bool.false_eq_true, ite_false]
                      by_cases htf : t = f
                      · -- Both edges lead to one block, so control can
                        -- arrive without the guard and no refinement is
                        -- available.
                        subst htf
                        simp only [edgeEnv, hmidcur, dite_eq_left_of_eq_true (eq_true hcur), hbr,
                                   bne_self_eq_false, Bool.and_false,
                                   Bool.false_and]
                        exact Env.subset_sound (hwid t) hterm.2 hivm
                      have hbneq : (t != f) = true := by simpa using htf
                      simp only [edgeEnv, hmidcur,
                                 dite_eq_left_of_eq_true (eq_true hcur), hbr,
                                 beq_self_eq_true, hbneq, hne, hcond,
                                 hoks, hpgs, hrr, Bool.and_true,
                                 Bool.not_false, ite_true]
                      -- The guard holds on this edge, and the block's
                      -- steps may be read again under it.
                      refine reDerive_holds
                        (st := { st with regs := regs }) hc _ hsz' hrr
                        hstepsL halm ?_
                      refine refineEnvs_holds _ _ hivm ?_
                      -- Each guard separately: the flag it set is the one
                      -- the branch read, so each really bounds.
                      intro g hg
                      have hcg : g.cond ∈ forcedNz k.nregs cr
                          (k.blocks[st.cur]'hcur).steps.toList := by
                        have hc' : ∀ x ∈ gt.at st.cur,
                            (forcedNz k.nregs cr
                              (k.blocks[st.cur]'hcur).steps.toList).contains
                              x.cond = true := by
                          simpa [guardsForced] using hcond
                        simpa using hc' g hg
                      have hok : guardOk k.nregs width (es.at st.cur) g
                          = true := by
                        have ho' : ∀ x ∈ gt.at st.cur,
                            guardOk k.nregs width (es.at st.cur) x = true := by
                          simpa [guardsOk] using hoks
                        exact ho' g hg
                      have hpg : provesGuard g
                          (k.blocks[st.cur]'hcur).steps.toList = true := by
                        have hp' : ∀ x ∈ gt.at st.cur, provesGuard x
                            (k.blocks[st.cur]'hcur).steps.toList = true := by
                          simpa [provesGuards] using hpgs
                        exact hp' g hg
                      obtain ⟨lo, hi, hat, hcn, hrw, hw, hw64, hlimpos,
                              hhi, hlimw, hpin⟩ := guardOk_parts hok
                      obtain ⟨_, heqf⟩ := provesGuard_sound
                        (st := { regs := regs, ev := st.ev, cur := st.cur,
                                 prev := st.prev })
                        (k.blocks[st.cur]'hcur).steps.toList
                        (by simpa [hsz'] using hcn) hpg hstepsL
                      -- The branch's flag forces this guard's flag,
                      -- through whatever `sel` chain lies between them.
                      have hfnz : mid.regs[g.cond]!.v ≠ 0 :=
                        forcedNz_sound (by simp [hsz']) _
                          hstepsL hcg (by simpa [rd] using hz)
                      -- A limit held in a register is bounded above by
                      -- what the certificate claims, which is all the
                      -- comparison needs.
                      have hlt63 : 2 ^ (g.w - 1) ≤ 2 ^ 63 :=
                        Nat.pow_le_pow_right (by omega) (by omega)
                      have h64 : (2 : Nat) ^ 63 < 2 ^ 64 :=
                        Nat.pow_lt_pow_right (by omega) (by omega)
                      have hlimle : (g.limOperand mid.regs).toNat
                          ≤ g.lim := by
                        cases hl : g.limReg with
                        | none =>
                          simp only [Guard.limOperand, hl]
                          rw [BitVec.toNat_ofNat,
                              Nat.mod_eq_of_lt (by omega)]
                          exact Nat.le_refl _
                        | some m =>
                          obtain ⟨lm, hm⟩ := hpin m hl
                          have hcl := hivm m
                          rw [hm] at hcl
                          obtain ⟨hlb, hub⟩ := hcl
                          simp only [Guard.limOperand, hl]
                          exact hub
                      have hflag : evalCmp g.cmpOp g.w mid.regs[g.reg]!.v
                          (g.limOperand mid.regs) ≠ 0 := by
                        rw [← heqf]; exact hfnz
                      have hfit : mid.regs[g.reg]!.v.toNat
                          < 2 ^ (g.w - 1) := by
                        have hcl := hivm g.reg
                        rw [hat] at hcl
                        obtain ⟨_, hub⟩ := hcl
                        omega
                      exact guard_bound_le hw hw64 hfit hlimw hlimle hflag
                · -- The guards are claimed but not all proved, so neither
                  -- edge may refine. `edgeEnv` asks the same questions as
                  -- `checkTerm`, so it declines here too.
                  next hbad =>
                    simp only [Bool.and_eq_true] at hterm
                    -- `edgeEnv` asks the same questions as `checkTerm`,
                    -- so it declines on both edges here too.
                    simp only [edgeEnv, hmidcur,
                               dite_eq_left_of_eq_true (eq_true hcur), hbr]
                    rw [ite_eq_right_of_eq_false _ _ (eq_false (by
                      intro hp
                      simp only [Bool.and_eq_true] at hp
                      obtain ⟨⟨⟨⟨⟨⟨_, _⟩, hgs⟩, hfc⟩, hok⟩, hpv⟩, hrr⟩ := hp
                      exact hbad (by
                        simp only [Bool.and_eq_true]
                        exact ⟨⟨⟨⟨hgs, hfc⟩, hok⟩, hpv⟩, hrr⟩)))]
                    refine Env.subset_sound (hwid _) ?_ hivm
                    split
                    · exact hterm.2
                    · exact hterm.1
              · -- The branch does not test a register, so no guard of the
                -- certificate's applies to either edge.
                next hnr =>
                  simp only [Bool.and_eq_true] at hterm
                  simp only [edgeEnv, hmidcur, dite_eq_left_of_eq_true (eq_true hcur), hbr]
                  split
                  · next cr _ _ heq => exact absurd heq (by simp_all)
                  · refine Env.subset_sound (hwid _) ?_ hivm
                    split
                    · exact hterm.2
                    · exact hterm.1
  · exact absurd hrun (by simp)

/-- The induction over `runFuel`, per block. -/
theorem runFuel_at {sb : SymBounds} {es : Envs} {al : AlignEnv}
    {gt : GuardTab}
    {b : BufEnv} {sizes : BufSizes} {width : Nat}
    {k : Kernel} {c : Ctx} (hc : c.within sb)
    (hwid : ∀ j, (es.at j).size ≤ width)
    (hchk : checkKernelAt k sb es al gt b sizes width = true) :
    ∀ (fuel : Nat) {st : St} {evs : Array Event},
      st.regs.size = k.nregs →
      (edgeEnv sb al k es gt k.nregs width st.prev st.cur).holds st.regs →
      al.holds st.regs →
      b.holds st.regs →
      EventsOk k sizes c st.ev →
      runFuel k c fuel st = .ok evs →
      EventsOk k sizes c evs
  | 0, st, evs, _, _, _, _, _, hrun => by
      simp only [runFuel] at hrun; exact absurd hrun (by simp)
  | n + 1, st, evs, hsz, hiv, hal, hbuf, hev, hrun => by
      simp only [runFuel, bind, Except.bind] at hrun
      split at hrun
      · exact absurd hrun (by simp)
      · next r hblk =>
        obtain ⟨hinl, hinr⟩ :=
          runBlock_at hc hwid hsz hal hiv hbuf hev hchk hblk
        cases r with
        | inr evs' =>
          simp only [Except.ok.injEq] at hrun
          subst hrun
          exact hinr evs' rfl
        | inl st' =>
          obtain ⟨h1, h2, h3, h4, h5⟩ := hinl st' rfl
          exact runFuel_at hc hwid hchk n h5 h1 h2 h3 h4 hrun

/-- **P0-7, with guards.** The per-block version of `rangeSound`.

    A kernel whose per-block certificate checks performs no access outside
    its buffers, for every work item the launch admits. Unlike the single
    certificate, this one can use a guard the kernel itself tests, so a
    kernel that stays in bounds only because it checks its own index now
    gets a verdict rather than a refusal.

    The guard is applied on the edge out of the branch that proves it, so
    a block reached from two predecessors gets whatever both edges
    deliver. No dominance computation is needed, and none is done. -/
theorem rangeSoundAt {k : Kernel} {sb : SymBounds} {es : Envs}
    {al : AlignEnv} {gt : GuardTab} {b : BufEnv} {sizes : BufSizes}
    {width : Nat}
    (hwid : ∀ j, (es.at j).size ≤ width)
    (hentry : checkInit k (es.at k.entry) al b = true)
    (hchk : checkKernelAt k sb es al gt b sizes width = true) :
    ∀ (c : Ctx), c.within sb → ∀ (fuel : Nat) (evs : Array Event),
      run k c fuel = .ok evs →
      ∀ i, i < evs.size → checkEvent k sizes c evs[i]! = .ok () := by
  intro c hc fuel evs hrun
  obtain ⟨hiv, hbuf, hal⟩ := checkInit_sound hentry
  simp only [run] at hrun
  -- Control reaches the entry from outside, so `prev` names no block and
  -- the edge delivers the entry's own claim.
  have hedge : (edgeEnv sb al k es gt k.nregs width k.blocks.size k.entry).holds
      (writeBack (Array.replicate k.nregs ⟨0, 0⟩) k.init.toList) := by
    have hno : ¬ (k.blocks.size < k.blocks.size) := by omega
    simpa only [edgeEnv,
      dite_eq_right_of_eq_false (eq_false hno)] using hiv
  refine runFuel_at hc hwid hchk fuel ?_ hedge hal hbuf
    (by intro i hi; simp at hi) hrun
  -- The run starts in the entry block with a file of the declared size.
  rw [writeBack_size]
  simp

end RKV
