/-
  RKV.Spec.Landing -- spec P0-15, "data a direct-to-LDS load will land is
  not touched before its counter wait".

  The parent project's taxonomy lists P1-2, "async store sources reuse
  ordered", as implemented: a write of the shared memory a bulk async store
  reads must follow a wait that completed the store's group. Its P1 list
  also names the other direction, "the data-ready side of loads". Neither
  depends on a tensor descriptor; both are about an asynchronous memory
  operation whose completion a counter tracks.

  AMD has that operation. `buffer_load_dword ... lds` writes LDS directly,
  without passing through a register, and `global_load_lds_dword` does the
  same on gfx942 and gfx950. Both were measured to assemble on gfx906,
  gfx90a, gfx942, gfx950 and gfx1030.

  ## Why a barrier does not help

  This is the trap, and the reason P0-4 cannot catch it.

  `s_barrier` orders LDS instructions against each other. A direct-to-LDS
  load is not an LDS instruction: it is a vector-memory instruction that
  happens to write LDS, and it is tracked by `vmcnt`, not by `lgkmcnt` or
  `dscnt`. A barrier does not wait for it. A kernel that issues one, calls
  `s_barrier`, and then reads that LDS has synchronised its work items
  against each other and still reads data that has not arrived.

  Only `s_waitcnt vmcnt(n)` -- `s_wait_loadcnt` on gfx12 -- orders it, and
  `barrier_does_not_clear` below is the theorem that says so.
-/
import RKV.Wir

namespace RKV.Landing

/-- One step of a kernel, as this spec reads it. -/
inductive LStep where
  /-- A direct-to-LDS load. It will write these LDS bytes some time after
      it is issued, and it raises `vmcnt`. -/
  | landing (bytes : Array Nat) (site : Nat)
  /-- Any other vector-memory operation. It raises `vmcnt` too, so it moves
      every outstanding landing one step further back in the queue. -/
  | vbump (site : Nat)
  /-- An LDS read, `ds_read_*`. -/
  | lread (bytes : Array Nat) (site : Nat)
  /-- An LDS write, `ds_write_*`. -/
  | lwrite (bytes : Array Nat) (site : Nat)
  /-- `s_waitcnt vmcnt(n)`, or `s_wait_loadcnt` on gfx12. `none` when the
      instruction names no vector-memory counter. -/
  | lwait (n : Option Nat) (site : Nat)
  /-- `s_barrier`. It is a step of its own so that the model states, and
      the theorems prove, that it changes nothing here. -/
  | lbarrier (site : Nat)
  deriving Repr, Inhabited

structure LBlock where
  steps : Array LStep
  succs : Array Nat
  preds : Array Nat
  deriving Repr, Inhabited

structure LWir where
  /-- How many LDS bytes the kernel declares. -/
  nbytes : Nat
  entry  : Nat
  blocks : Array LBlock
  sites  : Array String
  /-- True on gfx12, where the counter is spelled `loadcnt`. It changes no
      decision; it picks the name a finding prints. -/
  gfx12  : Bool := false
  deriving Repr, Inhabited

/-- Per LDS byte: how many vector-memory operations were issued after the
    landing that will write it, or `clear` when none is outstanding. -/
abbrev LState := Array Nat

def LState.init (n : Nat) : LState := Array.replicate n clear

/-- A byte is in flight when a landing has not certainly written it yet. -/
def lPending (st : LState) (b : Nat) : Bool :=
  if h : b < st.size then st[b] != clear else false

/-- Merge two paths, keeping the smaller count, which needs the stricter
    wait. -/
def lMerge (a b : LState) : LState := Array.zipWith Nat.min a b

/-- One vector-memory operation is issued: every outstanding count moves a
    step further back, capped. -/
def lBump (st : LState) : LState :=
  st.map (fun p => if p != clear then Nat.min (p + 1) cap else p)

/-- The bytes a landing will write become outstanding. -/
def lMark (st : LState) (bytes : Array Nat) : LState :=
  bytes.foldl (init := st) fun s u =>
    if h : u < s.size then s.set u 0 h else s

/-- A wait clears every count at or behind the waited position: those loads
    have certainly landed. A wait naming no vector counter changes nothing. -/
def lWait (st : LState) (n : Option Nat) : LState :=
  match n with
  | some k => st.map (fun p => if p != clear && p ≥ k then clear else p)
  | none => st

inductive LFinding where
  /-- LDS was read before the load that fills it had landed. -/
  | readTooSoon (site : String) (byte : Nat)
  /-- LDS was written while a landing was still going to write it, so
      which value survives is unspecified. -/
  | clobbered (site : String) (byte : Nat)
  deriving Repr, Inhabited, DecidableEq

def LFinding.brief : LFinding → String
  | .readTooSoon s b =>
      s!"readTooSoon site={s} byte={b} " ++
      "(a direct-to-LDS load had not landed; wait on vmcnt first)"
  | .clobbered s b =>
      s!"clobbered site={s} byte={b} " ++
      "(a direct-to-LDS load will still write this byte)"

def landBriefOf : Option LFinding → String
  | none => "ok"
  | some f => f.brief

/-- Run one block for its effect on the state. -/
def lRunBlock (b : LBlock) (st0 : LState) : LState :=
  b.steps.foldl (init := st0) fun st s =>
    match s with
    | .landing bytes _ => lMark (lBump st) bytes
    | .vbump _         => lBump st
    | .lread _ _       => st
    | .lwrite _ _      => st
    | .lwait n _       => lWait st n
    -- A barrier orders LDS instructions against each other and does not
    -- wait for a vector-memory write into LDS.
    | .lbarrier _      => st

/-- Run one block, stopping at the first byte touched too early. -/
def lCheckBlock (w : LWir) (b : LBlock) (st0 : LState) :
    Option LFinding × LState :=
  Id.run do
    let mut st := st0
    for s in b.steps do
      match s with
      | .lread bytes site =>
        for d in bytes do
          if lPending st d then
            return (some (.readTooSoon (w.sites[site]!) d), st)
      | .lwrite bytes site =>
        for d in bytes do
          if lPending st d then
            return (some (.clobbered (w.sites[site]!) d), st)
      | .landing bytes site =>
        -- A landing into a byte another landing will also write is the
        -- same fault: the order of the two is unspecified.
        for d in bytes do
          if lPending st d then
            return (some (.clobbered (w.sites[site]!) d), st)
        st := lMark (lBump st) bytes
      | .vbump _ => st := lBump st
      | .lwait n _ => st := lWait st n
      | .lbarrier _ => pure ()
    return (none, st)

/-- The state each block is entered with, at the fixpoint. -/
def lEntryStates (w : LWir) (fuel : Nat) : Option (Array LState) :=
  Id.run do
    let n := w.blocks.size
    let mut ins : Array LState := Array.replicate n (LState.init w.nbytes)
    let mut left := fuel
    let mut changed := true
    while changed do
      if left == 0 then return none
      left := left - 1
      changed := false
      for i in [0:n] do
        if i != w.entry then
          let mut acc : Option LState := none
          for p in [0:n] do
            if (w.blocks[p]!).succs.contains i then
              let out := lRunBlock (w.blocks[p]!) (ins[p]!)
              acc := some (match acc with
                           | none => out
                           | some a => lMerge a out)
          match acc with
          | none => pure ()
          | some a =>
            if a != ins[i]! then
              ins := ins.set! i a
              changed := true
    return some ins

/-- The first byte touched before its landing, or `none`. -/
def landingSafe? (w : LWir) (fuel : Nat) : Option LFinding :=
  match lEntryStates w fuel with
  | none => some (.readTooSoon "fuel" 0)
  | some ins =>
    Id.run do
      for i in [0:w.blocks.size] do
        let (f, _) := lCheckBlock w (w.blocks[i]!) (ins[i]!)
        match f with
        | some x => return some x
        | none => pure ()
      return none

/-- PASS when nothing reads or overwrites a byte a landing still owes. -/
def landed (w : LWir) (fuel : Nat) : Bool :=
  (landingSafe? w fuel).isNone

/-! ## Theorems -/

theorem lPending_init {n b : Nat} : lPending (LState.init n) b = false := by
  unfold lPending LState.init
  split
  · rename_i h
    simp [Array.getElem_replicate]
  · rfl

/-- Merging keeps the stricter of two paths, byte by byte. -/
theorem lMerge_keeps_stricter {a b : LState} {i : Nat}
    (ha : i < a.size) (hb : i < b.size) (h : i < (lMerge a b).size) :
    (lMerge a b)[i] = Nat.min a[i] b[i] := by
  simp [lMerge, Array.getElem_zipWith]

/-- A wait on zero clears every outstanding count: every load has landed. -/
theorem lWait_zero {st : LState} {b : Nat} :
    lPending (lWait st (some 0)) b = false := by
  have hw : lWait st (some 0)
      = st.map (fun p => if p != clear && p ≥ 0 then clear else p) := rfl
  rw [hw]
  unfold lPending
  split
  · rename_i h
    have hb : b < st.size := by simpa using h
    simp only [Array.getElem_map]
    cases h2 : (st[b] != clear) <;> simp [h2]
  · rfl

/-- A wait that names no vector counter changes nothing. -/
theorem lWait_none (st : LState) : lWait st none = st := by rfl

/-- **A barrier does not clear a landing.**

    This is the whole reason the spec exists. `s_barrier` orders LDS
    instructions against each other, and a direct-to-LDS load is a
    vector-memory instruction tracked by `vmcnt`. A kernel that issues one,
    calls `s_barrier`, and reads that LDS has synchronised its work items
    and still reads data that has not arrived. -/
theorem barrier_does_not_clear (st : LState) (site : Nat) :
    lRunBlock { steps := #[.lbarrier site], succs := #[], preds := #[] } st
      = st := by
  rfl

/-- A read with no bytes is never reported: there is nothing to check. -/
theorem read_of_no_bytes_ok {w : LWir} {site : Nat} {st : LState} :
    (lCheckBlock w { steps := #[.lread #[] site], succs := #[],
                     preds := #[] } st).1 = none := by
  rfl

/-- **Issuing more memory operations never makes data arrive.**

    A bump moves an outstanding count further back in the queue and caps
    it; it never reaches `clear`, because the cap is below it. So a byte
    that was in flight is still in flight, and a byte that was not stays
    that way. Only a wait clears anything. -/
theorem lBump_keeps_pending (st : LState) (b : Nat) :
    lPending (lBump st) b = lPending st b := by
  unfold lPending lBump
  split
  · rename_i h
    have hb : b < st.size := by simpa using h
    simp only [hb, reduceDIte, Array.getElem_map]
    cases h2 : (st[b] != clear) with
    | false => simp [h2]
    | true =>
      simp only [h2, Bool.true_and, ite_true, bne_iff_ne, ne_eq]
      have hle : Nat.min (st[b] + 1) cap ≤ cap := Nat.min_le_right _ _
      unfold cap clear at *
      omega
  · rename_i h
    have hb : ¬ b < st.size := by simpa using h
    simp [hb]

/-- Nothing is in flight once a wait on zero has run. -/
theorem nothing_pending_after_wait_zero (st : LState) (b : Nat) :
    lPending (lWait st (some 0)) b = false := lWait_zero

theorem landed_iff (w : LWir) (fuel : Nat) :
    landed w fuel = true ↔ landingSafe? w fuel = none := by
  simp [landed, Option.isNone_iff_eq_none]

/-- A kernel with no step at all is safe. -/
theorem landed_of_no_blocks {w : LWir} (h : w.blocks.size = 0)
    (fuel : Nat) (hf : lEntryStates w fuel = some #[]) :
    landingSafe? w fuel = none := by
  simp [landingSafe?, hf, h]

end RKV.Landing
