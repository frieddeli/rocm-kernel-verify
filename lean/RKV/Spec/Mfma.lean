/-
P0-12: a matrix instruction's destination is not touched before its wait
states have passed.

A `v_mfma_*` writes its accumulator over many cycles, and the hardware does
**not** interlock every case. The ISA requires a number of wait states
between the instruction and the next read or write of those registers, and a
register dependency does not supply them. That is the same shape as reusing
an asynchronous accumulator anywhere else: the dependency is visible to a
reader of the code and invisible to the hardware.

The required count is per target and per shape, and it was measured rather
than assumed. Compiling one matrix instruction followed by an immediate read
of its destination, for sixteen shapes on gfx90a, gfx942 and gfx950, gives
the gap the compiler inserts. For example, on gfx942 a `32x32x8f16` is
followed by `s_nop 10`, eleven wait states, while the same shape on gfx950
is followed by `s_nop 11`. See `docs/specs.md` for the table.

`s_nop n` supplies `n + 1` wait states. Any other instruction supplies one.

A destination still counting down when its block ends is **undecided**, not
a fault: a later block may supply the gap, and this model does not follow
the path. Reporting a fault there would be a fault that is not one.
-/

namespace RKV.Mfma

/-- One instruction, as this spec sees it. -/
inductive MStep where
  /-- A matrix instruction: what it writes, what it reads, and the wait
  states its destination then needs. -/
  | mfma (defs uses : Array Nat) (need : Nat) (site : Nat)
  /-- `s_nop n`, which supplies `n + 1` wait states. -/
  | gap (n : Nat) (site : Nat)
  /-- Anything else. It supplies one wait state, and touching a register
  that is still counting down is the fault this spec reports. -/
  | other (defs uses : Array Nat) (site : Nat)
  /-- The block ends. -/
  | leave (site : Nat)
  deriving Repr, Inhabited

structure MBlock where
  steps : Array MStep
  deriving Repr, Inhabited

structure MWir where
  nregs : Nat
  blocks : Array MBlock
  sites : Array String
  regs : Array String
  deriving Repr, Inhabited

/-- How many wait states each register still needs. Zero means free. -/
abbrev MState := Array Nat

def MState.init (n : Nat) : MState := Array.replicate n 0

def hot (ms : MState) (r : Nat) : Bool :=
  if h : r < ms.size then ms[r] != 0 else false

/-- Supply `k` wait states to every register. -/
def mGap (ms : MState) (k : Nat) : MState := ms.map (fun c => c - k)

/-- Start a countdown on each register written. -/
def mArm (ms : MState) (defs : Array Nat) (need : Nat) : MState :=
  defs.foldl (init := ms) fun s d =>
    if h : d < s.size then s.set d need h else s

/-- The first register in `rs` that is still counting down. -/
def firstHot (ms : MState) (rs : Array Nat) : Option Nat :=
  rs.find? (fun r => hot ms r)

inductive MFinding where
  /-- A register touched while its countdown still runs. -/
  | tooSoon (reg site left : Nat)
  /-- A countdown still running when the block ended. -/
  | stillHot (reg site : Nat)
  deriving Repr, Inhabited

def MFinding.brief : MFinding → String
  | .tooSoon r s left =>
      s!"register {r} is touched {left} wait state(s) too soon (site {s})"
  | .stillHot r s =>
      s!"register {r} is still counting down when the block ends (site {s})"

def mfmaBriefOf : Option MFinding → String
  | none => "ok"
  | some f => f.brief

def leftOf (ms : MState) (r : Nat) : Nat :=
  if h : r < ms.size then ms[r] else 0

/-- Run one block, reporting the first finding. -/
def mRunBlock (b : MBlock) (st : MState) : MState × Option MFinding :=
  b.steps.foldl (init := (st, none)) fun (s, found) step =>
    match found with
    | some _ => (s, found)
    | none =>
      match step with
      | .gap n _ => (mGap s (n + 1), none)
      | .mfma _ uses _ site =>
        -- A matrix instruction reads its own accumulator, so the same gap
        -- applies to it as to anything else.
        match firstHot s uses with
        | some r => (s, some (.tooSoon r site (leftOf s r)))
        | none =>
          match step with
          | .mfma d _ need _ => (mArm (mGap s 1) d need, none)
          | _ => (s, none)
      | .other defs uses site =>
        match firstHot s (defs ++ uses) with
        | some r => (s, some (.tooSoon r site (leftOf s r)))
        | none => (mGap s 1, none)
      | .leave site =>
        match firstHot s (Array.range s.size) with
        | some r => (s, some (.stillHot r site))
        | none => (s, none)

/-- The verdict over every block. Each block starts clean: a countdown that
crosses a block edge is reported by `leave`, so nothing is carried. -/
def mfmaOk? (w : MWir) : Option MFinding :=
  w.blocks.foldl (init := none) fun found b =>
    match found with
    | some _ => found
    | none => (mRunBlock b (MState.init w.nregs)).2

def mfmaSafe (w : MWir) : Bool := (mfmaOk? w).isNone

def mfmaCount (w : MWir) : Nat :=
  w.blocks.foldl (init := 0) fun n b =>
    n + b.steps.foldl (init := 0) fun m s =>
      match s with
      | .mfma _ _ _ _ => m + 1
      | _ => m

/-! ## What a countdown means -/

/-- Nothing is counting down before the first instruction. -/
theorem hot_init (n r : Nat) : hot (MState.init n) r = false := by
  by_cases h : r < (MState.init n).size
  · simp [hot, MState.init]
  · simp [hot, h]

/-- A gap never takes a countdown below zero, so a register that is free
stays free however many wait states follow. -/
theorem mGap_of_zero {ms : MState} {r : Nat} (h : r < ms.size)
    (hz : ms[r] = 0) (k : Nat) : leftOf (mGap ms k) r = 0 := by
  have hs : r < (mGap ms k).size := by simpa [mGap] using h
  simp [leftOf, mGap, hz, h]

/-- A gap of at least the whole countdown clears it. -/
theorem mGap_enough {ms : MState} {r : Nat} (h : r < ms.size) {k : Nat}
    (hk : ms[r] ≤ k) : leftOf (mGap ms k) r = 0 := by
  have hs : r < (mGap ms k).size := by simpa [mGap] using h
  have hv : leftOf (mGap ms k) r = ms[r] - k := by
    simp [leftOf, mGap, h]
  omega

/-- And then it is not hot. -/
theorem not_hot_of_left_zero {ms : MState} {r : Nat}
    (h : leftOf ms r = 0) : hot ms r = false := by
  by_cases hr : r < ms.size
  · simp only [leftOf, hr, reduceDIte] at h
    simp [hot, hr, h]
  · simp [hot, hr]

/-- Arming a register sets its countdown to exactly what the shape needs. -/
theorem leftOf_mArm {ms : MState} {d need : Nat} (h : d < ms.size) :
    leftOf (mArm ms #[d] need) d = need := by
  have hs : d < (mArm ms #[d] need).size := by
    simp [mArm, h]
  simp [leftOf, mArm, h]

/-- A shape that needs no wait states leaves its destination free at once. -/
theorem need_zero_is_free {ms : MState} {d : Nat} (h : d < ms.size) :
    hot (mArm ms #[d] 0) d = false :=
  not_hot_of_left_zero (leftOf_mArm h)

/-! ## What a verdict rests on -/

/-- `firstHot` names a register that really is counting down. -/
theorem firstHot_is_hot {ms : MState} {rs : Array Nat} {r : Nat}
    (h : firstHot ms rs = some r) : hot ms r = true := by
  simpa using Array.find?_eq_some_iff_getElem.mp h |>.1

/-- Touching a register that is counting down is a finding. -/
theorem touch_hot_is_a_finding (ms : MState) (r site : Nat)
    (h : hot ms r = true) :
    (mRunBlock { steps := #[MStep.other #[r] #[] site] } ms).2
      = some (.tooSoon r site (leftOf ms r)) := by
  simp [mRunBlock, firstHot, h]

/-- A clean verdict means no finding on any block. -/
theorem safe_iff_no_finding (w : MWir) :
    mfmaSafe w = true ↔ mfmaOk? w = none := by
  simp [mfmaSafe, Option.isNone_iff_eq_none]

end RKV.Mfma
