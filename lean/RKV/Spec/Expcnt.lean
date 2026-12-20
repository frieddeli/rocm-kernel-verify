/-
  P0-10: no register is overwritten while an export or GDS operation still
  has to read it.

  This is the hazard `expcnt` guards, and it is **not** the one P0-5 asks
  about. P0-5 asks whether a register is read before the load that fills it
  has landed: read-after-write. This asks whether a register is written
  while something still has to read it: write-after-read.

  AMD's ISA guide puts it plainly. `EXP_CNT` counts exports and GDS
  operations, and it says when the data has been read out of the register,
  "at which time it is safe to overwrite the contents of that VGPR". LLVM
  inserts a wait on it to avoid exactly this.

  Four events reach `EXP_CNT` in LLVM: a buffer or image store
  (`VMW_GPR_LOCK`, and only before Sea Islands), an export
  (`EXP_GPR_LOCK`), a GDS operation (`GDS_GPR_LOCK`), and `LDSDIR`
  (`EXP_LDS_ACCESS`). A GDS operation is the one a compute kernel can
  reach, and `tests/fixtures/gds_waits.s` is such a kernel.

  This spec keeps its own state beside P0-5's rather than inside it, for
  the same reason `BufEnv` and `AlignEnv` sit beside `Env`: no theorem
  about the other model changes meaning.

  What it refuses: assembly whose instruction shapes the frontend cannot
  classify exactly. Deciding this hazard needs to know which register each
  instruction *writes*, and a guess there reports a fault that is not one.
  Translate exactly or refuse.
-/
import RKV.Wir

namespace RKV

/-- One step, as this spec sees it. -/
inductive EStep where
  /-- An operation that will read these registers some time after it is
      issued, and raises `expcnt` until it has: an export or a GDS
      operation. -/
  | source (uses : Array Nat) (site : Nat)
  /-- An instruction that writes these registers. -/
  | write  (defs : Array Nat) (site : Nat)
  /-- `s_waitcnt` naming `expcnt`. `none` when the wait does not name it,
      which leaves every count alone. -/
  | ewait  (n : Option Nat) (site : Nat)
  deriving Repr, Inhabited

structure EBlock where
  steps : Array EStep
  succs : Array Nat
  preds : Array Nat
  deriving Repr, Inhabited

structure EWir where
  nregs  : Nat
  entry  : Nat
  blocks : Array EBlock
  sites  : Array String
  regs   : Array String
  deriving Repr, Inhabited

/-- Per register: how many `expcnt` operations were issued after the one
    that must still read it, or `clear` when none must.

    `clear` is the top of the lattice, so merging two paths with `min`
    keeps the stricter one, exactly as P0-5 does. -/
abbrev EState := Array Nat

def EState.init (n : Nat) : EState := Array.replicate n clear

/-- A register is export-pending when something may still have to read it. -/
def ePending (es : EState) (r : Nat) : Bool :=
  if h : r < es.size then es[r] != clear else false

/-- Merge two paths, keeping the smaller count: the smaller one needs the
    stricter wait. -/
def eMerge (a b : EState) : EState := Array.zipWith Nat.min a b

/-- One `expcnt` operation is issued: every pending count moves one step
    further back in the queue, capped. A count that is not pending is
    untouched. -/
def eBump (es : EState) : EState :=
  es.map (fun p => if p != clear then Nat.min (p + 1) cap else p)

/-- The registers an export or GDS operation will read become pending. -/
def eMark (es : EState) (uses : Array Nat) : EState :=
  uses.foldl (init := es) fun s u =>
    if h : u < s.size then s.set u 0 h else s

/-- A wait clears every count at or behind the waited position: those
    operations have certainly read their registers. A wait that does not
    name `expcnt` leaves every count alone. -/
def eWait (es : EState) (n : Option Nat) : EState :=
  match n with
  | some k => es.map (fun p => if p != clear && p ≥ k then clear else p)
  | none => es

/-- What this spec reports. -/
inductive ExpFinding where
  /-- A register was written while an export or GDS operation still had to
      read it. Which value that operation sends is then unspecified. -/
  | overwritten (site : String) (reg : String)
  deriving Repr, Inhabited

def ExpFinding.brief : ExpFinding → String
  | .overwritten s r =>
      s!"overwritten site={s} reg={r} (an export or GDS operation had " ++
      s!"still to read it; wait on expcnt first)"

def expBriefOf : Option ExpFinding → String
  | none => "ok"
  | some f => f.brief

/-- Run one block's steps for their effect on the state. -/
def eRunBlock (b : EBlock) (st0 : EState) : EState :=
  b.steps.foldl (init := st0) fun st s =>
    match s with
    | .source uses _ => eMark (eBump st) uses
    | .write _ _     => st
    | .ewait n _     => eWait st n

/-- Run one block's steps, and stop at the first register overwritten too
    early. -/
def eCheckBlock (w : EWir) (b : EBlock) (st0 : EState) :
    Option ExpFinding × EState :=
  Id.run do
    let mut st := st0
    for s in b.steps do
      match s with
      | .write defs site =>
        for d in defs do
          if ePending st d then
            return (some (.overwritten (w.sites[site]!) (w.regs[d]!)), st)
      | .source uses site =>
        -- An export that rewrites a register another export still has to
        -- read is the same fault, so its own sources are checked first.
        for u in uses do
          if ePending st u then
            return (some (.overwritten (w.sites[site]!) (w.regs[u]!)), st)
        st := eMark (eBump st) uses
      | .ewait n _ => st := eWait st n
    return (none, st)

/-- The state each block is entered with, at the fixpoint. Entry starts
    clear, and every other block is narrowed by merging what its
    predecessors leave until nothing changes. The lattice is finite, so
    this settles; `none` means the fuel ran out first. -/
def eEntryStates (w : EWir) (fuel : Nat) : Option (Array EState) :=
  Id.run do
    let n := w.blocks.size
    let mut ins : Array EState := Array.replicate n (EState.init w.nregs)
    let mut left := fuel
    let mut changed := true
    while changed && left > 0 do
      left := left - 1
      changed := false
      let mut outs : Array EState :=
        Array.replicate n (EState.init w.nregs)
      for i in [0:n] do
        outs := outs.set! i (eRunBlock w.blocks[i]! ins[i]!)
      for i in [0:n] do
        if i != w.entry then
          let preds := w.blocks[i]!.preds
          if preds.size != 0 then
            let mut acc : Option EState := none
            for p in preds do
              let o := outs[p]!
              acc := some (match acc with
                           | none => o
                           | some a => eMerge a o)
            match acc with
            | some a =>
              if a != ins[i]! then
                ins := ins.set! i a
                changed := true
            | none => pure ()
    if changed then
      return none
    return some ins

/-- Walk every block from its settled entry state. Return the first
    register overwritten too early, if any. -/
def expcntSafe? (w : EWir) (fuel : Nat) : Option ExpFinding :=
  Id.run do
    match eEntryStates w fuel with
    | none => return none          -- not settled: the caller asks again
    | some ins =>
      for i in [0:w.blocks.size] do
        let (f, _) := eCheckBlock w w.blocks[i]! ins[i]!
        match f with
        | some x => return some x
        | none => pure ()
      return none

/-- Whether the fixpoint settled. A walk on an unsettled fixpoint says
    nothing, so a verdict has to ask this too. -/
def eSettled (w : EWir) (fuel : Nat) : Bool :=
  (eEntryStates w fuel).isSome

/-- The verdict: the fixpoint settled, and no register was overwritten
    while something still had to read it. -/
def noEarlyOverwrite (w : EWir) (fuel : Nat) : Bool :=
  eSettled w fuel && (expcntSafe? w fuel).isNone

/-- How many writes this spec checked. A spec that checked none would
    satisfy its own theorem and verify nothing, so a report says the
    count. -/
def writeCount (w : EWir) : Nat :=
  w.blocks.foldl (init := 0) fun n b =>
    b.steps.foldl (init := n) fun m s =>
      match s with
      | .write defs _ => m + defs.size
      | _ => m

/-- A wait on `expcnt(0)` clears every count: after it, nothing is left to
    read any register. -/
theorem eWait_zero (es : EState) (i : Nat)
    (h : i < (eWait es (some 0)).size) :
    (eWait es (some 0))[i] = clear := by
  have hi : i < es.size := by simpa only [eWait, Array.size_map] using h
  simp only [eWait, Array.getElem_map]
  -- Either the count is already clear, in which case the `if` takes the
  -- else branch and gives it back, or it is not, in which case `0` is
  -- behind it and the wait clears it. Both ways: clear.
  by_cases hc : es[i] = clear
  · simp [hc]
  · simp [hc]

/-- And so no register is export-pending after it. -/
theorem ePending_after_zero (es : EState) (r : Nat) :
    ePending (eWait es (some 0)) r = false := by
  simp only [ePending]
  split
  · rename_i h
    simp only [eWait_zero es r h, bne_self_eq_false]
  · rfl

/-- A wait that does not name `expcnt` changes nothing. -/
theorem eWait_none (es : EState) : eWait es none = es := rfl

/-- The merge keeps the stricter of two counts: the merged count is at most
    each input's. -/
theorem eMerge_le (a b : EState) (r : Nat) (ha : r < a.size)
    (hb : r < b.size) (h : r < (eMerge a b).size) :
    (eMerge a b)[r] ≤ a[r] ∧ (eMerge a b)[r] ≤ b[r] := by
  simp only [eMerge, Array.getElem_zipWith]
  exact ⟨Nat.min_le_left _ _, Nat.min_le_right _ _⟩

/-- `eBump` leaves every count it keeps pending at or below `cap`, because
    that is what it caps them at. -/
theorem eBump_le_cap (es : EState) (i : Nat) (h : i < (eBump es).size)
    (hp : (eBump es)[i] != clear) : (eBump es)[i] ≤ cap := by
  have hi : i < es.size := by simpa only [eBump, Array.size_map] using h
  simp only [eBump, Array.getElem_map] at *
  by_cases hc : es[i] != clear
  · simp only [hc, ite_true]
    exact Nat.min_le_right _ _
  · -- The count was already clear, so `hp` says it is not. Contradiction.
    simp only [hc, Bool.false_eq_true, ite_false] at *

/-- So a register whose count is a real one is still pending after a merge:
    a wait on one arm of a branch does not excuse the other.

    `cap` is 64 and `clear` is 255, and every count the walk builds is
    either `clear` or at most `cap`, so this covers them all. -/
theorem eMerge_pending {a b : EState} (r : Nat) (ha : r < a.size)
    (hb : r < b.size) (hbound : a[r] ≤ cap) :
    ePending (eMerge a b) r = true := by
  have hcap : (cap : Nat) = 64 := rfl
  have hm : Nat.min a[r] b[r] ≤ a[r] := Nat.min_le_left _ _
  have hle : Nat.min a[r] b[r] ≤ 64 := by omega
  simp only [ePending]
  split
  · simp only [eMerge, Array.getElem_zipWith, bne_iff_ne, ne_eq, clear]
    omega
  · -- The index is in range, because the merge keeps both sizes.
    exfalso
    rename_i h
    simp only [eMerge, Array.size_zipWith, Nat.not_lt] at h
    omega

/-- A register no operation has to read is not pending. -/
theorem ePending_init (n r : Nat) : ePending (EState.init n) r = false := by
  by_cases h : r < (EState.init n).size
  · simp [ePending, EState.init]
  · simp [ePending, h]

/-- What the verdict means: it holds only when the fixpoint settled, so a
    walk that said nothing because it never ran cannot pass for a verdict. -/
theorem noEarlyOverwrite_settled {w : EWir} {fuel : Nat}
    (h : noEarlyOverwrite w fuel = true) : eSettled w fuel = true := by
  simp only [noEarlyOverwrite, Bool.and_eq_true] at h
  exact h.1

/-- And that the walk found nothing. -/
theorem noEarlyOverwrite_clean {w : EWir} {fuel : Nat}
    (h : noEarlyOverwrite w fuel = true) : expcntSafe? w fuel = none := by
  simp only [noEarlyOverwrite, Bool.and_eq_true, Option.isNone_iff_eq_none]
    at h
  exact h.2

end RKV
