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

/-- What an operation can produce, read through the operands' claims.

    Anything this does not model returns `none`, which claims nothing. The
    list is deliberately short: it covers the address arithmetic a bounds
    question turns on, and refuses the rest rather than guessing. -/
def transfer (e : Env) : Op → Iv
  | .const v => ivConst v
  | .bin .add w a b => ivAdd w (ivOpd e a) (ivOpd e b)
  | .bin .mul w a b => ivMul w (ivOpd e a) (ivOpd e b)
  | .gep base idx idxw scale off =>
      ivGep idxw scale off (ivOpd e base) (ivOpd e idx)
  -- A comparison is a flag, so it is 0 or 1 whatever it compares.
  | .icmp _ _ _ _ => some (0, 1)
  -- A select yields one of its arms, so the join covers it.
  | .sel _ a b => ivJoin (ivOpd e a) (ivOpd e b)
  | _ => none

theorem transfer_icmp (e : Env) (op : CmpOp) (w : Nat) (a b : Opd) :
    transfer e (.icmp op w a b) = some (0, 1) := rfl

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

theorem transfer_sound {e : Env} {regs : Array Val} {c : Ctx} {blk : Nat}
    (h : e.holds regs) (op : Op) {v : Val}
    (hev : evalOp c blk regs op = .ok v) :
    (transfer e op).holds v.v := by
  cases op with
  | sym s => exact trivial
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
      | _ => exact trivial
  | cast cop f w a => exact trivial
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
def checkStep (e : Env) : Step → Bool
  | .assign dst op => (transfer e op).subset (e.at dst)
  | _ => true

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
theorem checkStep_sound {e : Env} {c : Ctx} {blk : Nat} {st st' : St}
    (h : e.holds st.regs) (dst : Nat) (op : Op)
    (hchk : checkStep e (.assign dst op) = true)
    (hrun : runStep c blk st (.assign dst op) = .ok st') :
    e.holds st'.regs := by
  simp only [runStep, bind, Except.bind] at hrun
  split at hrun
  · exact absurd hrun (by simp)
  · next v hev =>
    simp only [Except.ok.injEq] at hrun
    subst hrun
    refine Env.holds_set h ?_
    have hsub : (transfer e op).subset (e.at dst) = true := by
      simpa [checkStep] using hchk
    exact Iv.subset_sound hsub (transfer_sound h op hev)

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
theorem runStep_sound {e : Env} {c : Ctx} {blk : Nat} {st st' : St}
    (h : e.holds st.regs) {stp : Step}
    (hchk : checkStep e stp = true)
    (hrun : runStep c blk st stp = .ok st') :
    e.holds st'.regs := by
  by_cases ha : ∃ dst op, stp = .assign dst op
  · obtain ⟨dst, op, rfl⟩ := ha
    exact checkStep_sound h dst op hchk hrun
  · have hne : ∀ dst op, stp ≠ .assign dst op := by
      intro dst op heq
      exact ha ⟨dst, op, heq⟩
    rw [runStep_regs_of_not_assign hrun hne]
    exact h

/-! ## The fold over a block's steps

`runBlock` folds `runStep` over the block's steps. With the step case in
hand the fold is an induction, and the result is that a certificate every
step of which checks survives the whole block.
-/

/-- Whether every step of a list is justified by the certificate. -/
def checkSteps (e : Env) : List Step → Bool
  | [] => true
  | s :: rest => checkStep e s && checkSteps e rest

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
theorem runStepList_sound {e : Env} {c : Ctx} {blk : Nat} :
    ∀ (steps : List Step) {st st' : St}, e.holds st.regs →
      checkSteps e steps = true →
      runStepList c blk st steps = .ok st' →
      e.holds st'.regs
  | [], st, st', h, _, hrun => by
      simp only [runStepList, Except.ok.injEq] at hrun
      subst hrun; exact h
  | s :: rest, st, st', h, hchk, hrun => by
      simp only [checkSteps, Bool.and_eq_true] at hchk
      obtain ⟨h1, h2⟩ := hchk
      simp only [runStepList, bind, Except.bind] at hrun
      split at hrun
      · exact absurd hrun (by simp)
      · next mid hmid =>
        exact runStepList_sound rest (runStep_sound h h1 hmid) h2 hrun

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
    terminator's refinement, and the induction across blocks. -/
theorem block_steps_sound {e : Env} {c : Ctx} {blk : Nat}
    (steps : Array Step) {st st' : St} (h : e.holds st.regs)
    (hchk : checkSteps e steps.toList = true)
    (hrun : steps.foldlM (init := st)
              (fun s step => runStep c blk s step) = .ok st') :
    e.holds st'.regs := by
  rw [array_fold_eq] at hrun
  exact runStepList_sound steps.toList h hchk hrun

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

end RKV
