/-
P0-11: a named barrier is initialised before it is waited on, and no
workgroup leaves one outstanding.

gfx12 added named barriers. A workgroup sets one up with
`s_barrier_init <id>, <count>`, announces arrival with
`s_barrier_signal <id>`, and blocks on it with `s_barrier_wait <id>`. Several
barriers can be in flight at once, each with its own member count, which is
what makes producer and consumer roles inside one workgroup possible.

It is also what makes a hang possible. A wait on a barrier that was never
initialised does not return, and a workgroup that signals and then ends
leaves every other member blocked. Neither shows up as a wrong answer: the
kernel stops.

Measured, not assumed: `s_barrier_signal` and `s_barrier_wait` compile for
gfx1200 and gfx1250, and are rejected for gfx906 and gfx1100 with
"needs target feature". See `docs/specs.md`.

This spec is a path property, so it runs over the control-flow graph, and a
join takes the weaker of two states: a wait is safe only if it is safe on
every path that reaches it.
-/

namespace RKV.NamedBarrier

/-- What is known about one barrier on one path. -/
inductive BStatus where
  /-- Not initialised, or two paths disagree. A wait here may hang. -/
  | unknown
  /-- Initialised, with nothing outstanding. -/
  | ready
  /-- This workgroup signalled and has not waited yet. -/
  | pending
  deriving Repr, DecidableEq, Inhabited

/-- One instruction that touches a named barrier. -/
inductive BStep where
  | binit   (id count : Nat) (site : Nat)
  | bsignal (id : Nat) (site : Nat)
  | bwait   (id : Nat) (site : Nat)
  | bend    (site : Nat)
  deriving Repr, Inhabited

structure BBlock where
  steps : Array BStep
  succs : Array Nat
  preds : Array Nat
  deriving Repr, Inhabited

structure BWir where
  nbar   : Nat
  entry  : Nat
  blocks : Array BBlock
  sites  : Array String
  deriving Repr, Inhabited

/-- One status per barrier id. -/
abbrev BState := Array BStatus

def BState.init (n : Nat) : BState := Array.replicate n BStatus.unknown

/-- The join. Two paths that disagree establish nothing, so the result is
`unknown`: that makes a wait harder to justify, never easier. -/
def bMerge (a b : BState) : BState :=
  Array.zipWith (fun x y => if x == y then x else BStatus.unknown) a b

def statusOf (s : BState) (id : Nat) : BStatus :=
  if h : id < s.size then s[id] else BStatus.unknown

def setStatus (s : BState) (id : Nat) (v : BStatus) : BState :=
  if h : id < s.size then s.set id v h else s

/-- What this spec can report. -/
inductive BFinding where
  /-- A wait on a barrier that is not established on every path. -/
  | waitUninit (id site : Nat)
  /-- A signal on one. As much a hang as a wait, and a different
  instruction, so the report says which. -/
  | signalUninit (id site : Nat)
  /-- A second signal with no wait between: the count is already spent. -/
  | signalTwice (id site : Nat)
  /-- The program ends with a barrier this workgroup still owes a wait. -/
  | endPending (id site : Nat)
  /-- A barrier set up twice while in use. -/
  | initInUse (id site : Nat)
  /-- Set up for no members at all. Nothing can ever release it. -/
  | countZero (id site : Nat)
  deriving Repr, Inhabited

def BFinding.brief : BFinding → String
  | .waitUninit id s =>
      s!"a wait on barrier {id} that is not initialised on every path (site {s})"
  | .signalUninit id s =>
      s!"a signal on barrier {id} that is not initialised on every path (site {s})"
  | .signalTwice id s =>
      s!"barrier {id} is signalled twice with no wait between (site {s})"
  | .endPending id s =>
      s!"the program ends with barrier {id} still owed a wait (site {s})"
  | .initInUse id s =>
      s!"barrier {id} is initialised again while in use (site {s})"
  | .countZero id s =>
      s!"barrier {id} is set up for no members, so nothing can release it (site {s})"

def barrierBriefOf : Option BFinding → String
  | none => "ok"
  | some f => f.brief

/-- Run one block, reporting the first finding. -/
def bRunBlock (b : BBlock) (st : BState) : BState × Option BFinding :=
  b.steps.foldl (init := (st, none)) fun (s, found) step =>
    match found with
    | some _ => (s, found)
    | none =>
      match step with
      | .binit id count site =>
        if count == 0 then (s, some (.countZero id site))
        else
          match statusOf s id with
          | .unknown => (setStatus s id .ready, none)
          | _ => (s, some (.initInUse id site))
      | .bsignal id site =>
        match statusOf s id with
        | .unknown => (s, some (.signalUninit id site))
        | .pending => (s, some (.signalTwice id site))
        | .ready => (setStatus s id .pending, none)
      | .bwait id site =>
        match statusOf s id with
        | .unknown => (s, some (.waitUninit id site))
        | _ => (setStatus s id .ready, none)
      | .bend site =>
        match (List.range s.size).find?
                (fun i => statusOf s i == BStatus.pending) with
        | some id => (s, some (.endPending id site))
        | none => (s, none)

/-- The state each block is entered with, as a fixpoint over the graph. -/
def bEntryStates (w : BWir) (fuel : Nat) : Option (Array BState) :=
  let n := w.blocks.size
  let start : Array BState :=
    (Array.range n).map fun i =>
      if i == w.entry then BState.init w.nbar else BState.init w.nbar
  let step (cur : Array BState) : Array BState :=
    (Array.range n).map fun i =>
      if i == w.entry then BState.init w.nbar
      else
        let preds := if h : i < w.blocks.size then w.blocks[i].preds else #[]
        preds.foldl (init := BState.init w.nbar) fun acc p =>
          if hp : p < cur.size then
            if hb : p < w.blocks.size then
              bMerge acc (bRunBlock w.blocks[p] cur[p]).1
            else acc
          else acc
  let rec go (k : Nat) (cur : Array BState) : Option (Array BState) :=
    match k with
    | 0 => none
    | k + 1 =>
      let nxt := step cur
      if nxt == cur then some cur else go k nxt
  go fuel start

/-- The verdict: the first finding on any block, or none. -/
def namedBarriersOk? (w : BWir) (fuel : Nat) : Option BFinding :=
  match bEntryStates w fuel with
  | none => some (.waitUninit 0 0)
  | some states =>
    (Array.range w.blocks.size).foldl (init := none) fun found i =>
      match found with
      | some _ => found
      | none =>
        if hb : i < w.blocks.size then
          if hs : i < states.size then
            (bRunBlock w.blocks[i] states[i]).2
          else none
        else none

def namedBarriersSafe (w : BWir) (fuel : Nat) : Bool :=
  (namedBarriersOk? w fuel).isNone

def barrierSteps (w : BWir) : Nat :=
  w.blocks.foldl (init := 0) fun n b => n + b.steps.size

/-! ## What the join means -/

theorem bMerge_idem (a : BState) : bMerge a a = a := by
  simp only [bMerge]
  apply Array.ext
  · simp
  · intro i h1 h2
    simp

theorem bMerge_comm (a b : BState) (h : a.size = b.size) :
    bMerge a b = bMerge b a := by
  simp only [bMerge]
  apply Array.ext
  · simp [h]
  · intro i h1 h2
    have hs : i < min a.size b.size := by
      simpa only [bMerge, Array.size_zipWith] using h1
    have hsa : i < a.size := by omega
    have hsb : i < b.size := by omega
    simp only [Array.getElem_zipWith]
    by_cases hc : a[i] = b[i]
    · simp [hc]
    · have : ¬ b[i] = a[i] := fun hx => hc hx.symm
      simp [hc, this]

/-- A disagreement establishes nothing. -/
theorem bMerge_disagree {a b : BState} (i : Nat) (ha : i < a.size)
    (hb : i < b.size) (h : a[i] ≠ b[i]) :
    statusOf (bMerge a b) i = BStatus.unknown := by
  have hsz : i < (bMerge a b).size := by
    simp only [bMerge, Array.size_zipWith]
    omega
  simp only [statusOf, bMerge, Array.getElem_zipWith]
  simp [h]

/-- Nothing is established before the first block. -/
theorem statusOf_init (n id : Nat) :
    statusOf (BState.init n) id = BStatus.unknown := by
  by_cases h : id < (BState.init n).size
  · simp [statusOf, BState.init]
  · simp [statusOf, h]

/-! ## What a verdict rests on -/

/-- Reading a status back after setting it gives what was set. -/
theorem statusOf_setStatus {s : BState} {id : Nat} {v : BStatus}
    (h : id < s.size) : statusOf (setStatus s id v) id = v := by
  have hsz : id < (setStatus s id v).size := by
    simp [setStatus, h]
  simp [statusOf, setStatus, h]

/-- A barrier left `unknown` cannot be waited on without a finding. -/
theorem wait_on_unknown (s : BState) (id site : Nat)
    (h : statusOf s id = BStatus.unknown) :
    (bRunBlock { steps := #[BStep.bwait id site], succs := #[], preds := #[] }
      s).2 = some (.waitUninit id site) := by
  simp [bRunBlock, h]

/-- And signalling it is a finding too: a signal before a setup is as much a
hang as a wait before one. -/
theorem signal_on_unknown (s : BState) (id site : Nat)
    (h : statusOf s id = BStatus.unknown) :
    (bRunBlock { steps := #[BStep.bsignal id site], succs := #[],
                 preds := #[] } s).2 = some (.signalUninit id site) := by
  simp [bRunBlock, h]

/-- A barrier set up for no members is a finding, whatever else is true of
the path. Nothing can ever release it, so a wait on it does not return. -/
theorem init_zero_is_a_finding (s : BState) (id site : Nat) :
    (bRunBlock { steps := #[BStep.binit id 0 site], succs := #[],
                 preds := #[] } s).2 = some (.countZero id site) := by
  simp [bRunBlock]

/-- A clean verdict means no finding anywhere. -/
theorem safe_iff_no_finding (w : BWir) (fuel : Nat) :
    namedBarriersSafe w fuel = true ↔ namedBarriersOk? w fuel = none := by
  simp [namedBarriersSafe, Option.isNone_iff_eq_none]

/-- Out of fuel is never a pass. A fixpoint that did not settle leaves the
graph undecided, and this spec reports that as a finding rather than
assuming the last state was the answer. -/
theorem no_fuel_is_not_safe (w : BWir) :
    namedBarriersSafe w 0 = false := by
  simp [namedBarriersSafe, namedBarriersOk?, bEntryStates, bEntryStates.go]

end RKV.NamedBarrier
