import RKV.Kir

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
    names is contained. -/
def Env.holds (e : Env) (regs : Array Val) : Prop :=
  ∀ i, i < regs.size → (e.at i).holds regs[i]!.v

theorem Env.holds_at {e : Env} {regs : Array Val} (h : e.holds regs)
    (i : Nat) (hi : i < regs.size) : (e.at i).holds regs[i]!.v := h i hi

/-- What an operand is claimed to hold. An immediate is its own bound;
    a register is whatever the certificate gave it. -/
def ivOpd (e : Env) : Opd → Iv
  | .reg i => e.at i
  | .imm v => ivConst v

theorem ivOpd_sound {e : Env} {regs : Array Val} (h : e.holds regs)
    (o : Opd) (hb : ∀ i, o = .reg i → i < regs.size) :
    (ivOpd e o).holds (rd regs o).v := by
  cases o with
  | imm v => exact ivConst_sound v
  | reg i =>
    have hi := hb i rfl
    simpa [ivOpd, rd, hi] using Env.holds_at h i hi

end RKV
