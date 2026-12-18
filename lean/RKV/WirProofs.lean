/-
  RKV.WirProofs -- hand-written proofs about the wait-counter model.

  Every verdict this tool prints is decided by `native_decide`, which trusts
  the Lean compiler, a C compiler and a runtime. That is a real cost, and the
  report names it. These theorems are the other kind: proved in the Lean
  kernel, depending on nothing but Lean's own logic.

  They do not decide any kernel's verdict. They establish the properties the
  analysis in `RKV.Spec.Waitcnt` rests on, so that a PASS means what the
  documentation says it means:

    * a wait only ever clears a register, never makes one pending;
    * one memory operation leaves every unrelated register alone;
    * merging two paths calls a register clear only when both paths do.

  The third is the load-bearing one. The analysis reports a use as covered
  when it is covered on every path into it, and that reading is only correct
  if the merge keeps a register pending whenever either path has it pending.

  Lean 4 core only. No Mathlib. No `sorry`. No `native_decide`.
-/
import RKV.Wir

namespace RKV

/-- A register state is well formed when neither count runs past `clear`.

    `clear` is the top of the lattice, so a count above it would be a state
    that is neither pending nor clear, and the merge lemma below would not
    hold. Every transition keeps this property; the theorems after it say so.
-/
def RegState.Wf (r : RegState) : Prop := r.pv ≤ clear ∧ r.pl ≤ clear

theorem RegState.wf_clear : RegState.Wf {} := ⟨Nat.le_refl _, Nat.le_refl _⟩

theorem RegState.wf_of_isClear {r : RegState} (h : r.isClear = true) :
    r.Wf := by
  simp [RegState.isClear] at h
  exact ⟨Nat.le_of_eq h.1, Nat.le_of_eq h.2⟩

/-- `cap` is below `clear`, so a bumped count can never reach the top by
    counting. This is why `bump` keeps a pending register pending. -/
theorem cap_lt_clear : cap < clear := by decide

/-! ## The merge keeps a pending register pending -/

theorem mergeReg_wf {a b : RegState} (ha : a.Wf) (hb : b.Wf) :
    (mergeReg a b).Wf := by
  obtain ⟨ha1, ha2⟩ := ha
  obtain ⟨hb1, hb2⟩ := hb
  constructor <;> simp [mergeReg, Nat.min_def] <;> split <;> omega

/-- With both counts inside the lattice, the smaller one reaches the top
    only when both do. -/
private theorem min_eq_clear {x y : Nat} (hx : x ≤ clear) (hy : y ≤ clear)
    (h : Nat.min x y = clear) : x = clear ∧ y = clear := by
  simp only [Nat.min_def] at h
  split at h <;> omega

/-- The load-bearing property. A register the merge calls clear was clear on
    both paths.

    The analysis reports a use as covered when it is covered on every path
    into it. That reading is correct only because of this: were the merge to
    call a register clear that one path leaves pending, a use on that path
    would be passed without a wait. -/
theorem mergeReg_isClear {a b : RegState} (ha : a.Wf) (hb : b.Wf)
    (h : (mergeReg a b).isClear = true) :
    a.isClear = true ∧ b.isClear = true := by
  obtain ⟨ha1, ha2⟩ := ha
  obtain ⟨hb1, hb2⟩ := hb
  simp only [RegState.isClear, mergeReg, Bool.and_eq_true, beq_iff_eq] at h ⊢
  obtain ⟨hv1, hv2⟩ := min_eq_clear ha1 hb1 h.1
  obtain ⟨hl1, hl2⟩ := min_eq_clear ha2 hb2 h.2
  exact ⟨⟨hv1, hl1⟩, ⟨hv2, hl2⟩⟩

/-- The same fact the other way round: a register pending on either path is
    pending after the merge. -/
theorem mergeReg_pending {a b : RegState} (ha : a.Wf) (hb : b.Wf)
    (h : a.pending = true ∨ b.pending = true) :
    (mergeReg a b).pending = true := by
  simp only [RegState.pending] at h ⊢
  cases hc : (mergeReg a b).isClear with
  | false => rfl
  | true =>
    obtain ⟨ha', hb'⟩ := mergeReg_isClear ha hb hc
    rcases h with h | h
    · rw [ha'] at h; exact absurd h (by decide)
    · rw [hb'] at h; exact absurd h (by decide)

/-! ## A wait only ever clears -/

/-- `s_waitcnt` cannot make a register pending. A register that was clear
    stays clear across any wait.

    This rules out the opposite kind of bug from the merge: one where a wait
    turns into a finding rather than away from one. -/
theorem waitReg_isClear (vm lgkm : Option Nat) {r : RegState}
    (h : r.isClear = true) : (waitReg vm lgkm r).isClear = true := by
  simp only [RegState.isClear, Bool.and_eq_true, beq_iff_eq] at h ⊢
  obtain ⟨hv, hl⟩ := h
  simp only [waitReg]
  cases vm <;> cases lgkm <;> simp_all

theorem waitReg_wf (vm lgkm : Option Nat) {r : RegState} (h : r.Wf) :
    (waitReg vm lgkm r).Wf := by
  obtain ⟨h1, h2⟩ := h
  simp only [RegState.Wf, waitReg]
  cases vm <;> cases lgkm <;> repeat' split
  all_goals simp_all

/-! ## One operation leaves an unrelated register alone -/

/-- Issuing a memory operation does not make a clear register pending. Only
    the operation's own destination becomes pending, and that is `markDefs`,
    not this. -/
theorem bumpReg_isClear (c : Counter) (cls : LgkmClass) {r : RegState}
    (h : r.isClear = true) : (bumpReg c cls r).isClear = true := by
  simp only [RegState.isClear, Bool.and_eq_true, beq_iff_eq] at h ⊢
  obtain ⟨hv, hl⟩ := h
  simp only [bumpReg]
  repeat' split
  all_goals simp_all

/-- A bumped count stays inside the lattice, because `cap` is below `clear`.
    Without this the merge lemma would not apply after an operation. -/
theorem bumpReg_wf (c : Counter) (cls : LgkmClass) {r : RegState}
    (h : r.Wf) : (bumpReg c cls r).Wf := by
  obtain ⟨h1, h2⟩ := h
  have hc : cap < clear := cap_lt_clear
  simp only [RegState.Wf, bumpReg, Nat.min_def]
  repeat' split
  all_goals simp_all
  all_goals omega

end RKV
