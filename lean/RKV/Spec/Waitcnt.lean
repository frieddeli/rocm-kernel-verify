/-
  RKV.Spec.Waitcnt -- spec P0-5, "every use is covered by a wait".

  A memory operation on AMD hardware returns long after it issues. Nothing
  stalls the instruction that reads its destination: `s_waitcnt` is the only
  thing that makes the wait happen. Read a register too early and the kernel
  gets whatever was there before, with no fault and no warning.

  This spec reads the ISA, not the LLVM IR, because `s_waitcnt` is not in the
  IR. The backend inserts it in `SIInsertWaitcnts`, long after the point the
  other specs read. The instruction exists in what the same compiler emits
  one stage later, so that is what this reads.

  **This spec is not per-input.** The other four check one launch and one set
  of argument values. This one is a property of the code itself: it holds for
  every launch, every work item and every argument. It is the only result
  here that is not bounded by a case file.

  The analysis is a forward fixpoint over the control-flow graph. A register
  counts as covered only when it is covered on every path that reaches the
  use, so a wait on one arm of a branch does not excuse the other.

  Lean 4 core only. No Mathlib. No `sorry`.
-/
import RKV.Wir

namespace RKV

inductive WaitFinding where
  /-- A register is read while a load may still be on its way to it. -/
  | uncovered (site : String) (reg : String)
              (onVm onLgkm onDs onKm : Bool) (gfx12 : Bool)
  /-- The fixpoint did not settle. The graph is finite, so this means the
      fuel was too small, not that the kernel is wrong. -/
  | notSettled (rounds : Nat)
  /-- A block names a successor the graph does not hold. -/
  | badBlock (b : Nat)
  deriving Repr, Inhabited

/-- The counters a finding is waiting on, named as the target names them. -/
def waitNames (v l d k g : Bool) : List String :=
  (if v then [if g then "loadcnt" else "vmcnt"] else []) ++
  (if l then ["lgkmcnt"] else []) ++
  (if d then ["dscnt"] else []) ++ (if k then ["kmcnt"] else [])

def WaitFinding.brief : WaitFinding → String
  | .uncovered s r v l d k g =>
      s!"uncoveredUse site={s} reg={r} waiting on " ++
      String.intercalate " and " (waitNames v l d k g)
  | .notSettled n => s!"notSettled rounds={n}"
  | .badBlock b => s!"badBlock {b}"

def waitBriefOf : Option WaitFinding → String
  | none => "ok"
  | some f => f.brief

/-- Run one block's steps over a state, ignoring findings. -/
def runBlock (b : WBlock) (st0 : State) : State :=
  b.steps.foldl (init := st0) fun st s =>
    match s with
    | .use _ _ => st
    | .mem c cls defs _ _ => markDefs (bump st c cls) c cls defs
    | .wait vm lgkm ds km _ => applyWait st vm lgkm ds km

/-- Run one block's steps, and stop at the first register read too early. -/
def checkBlock (w : Wir) (b : WBlock) (st0 : State) :
    Option WaitFinding × State :=
  Id.run do
    let mut st := st0
    for s in b.steps do
      match s with
      | .use uses site =>
        for u in uses do
          if h : u < st.size then
            let r := st[u]
            if r.pending then
              return (some (.uncovered (w.sites[site]!) (w.regs[u]!)
                             (r.pv != clear) (r.pl != clear)
                             (r.pd != clear) (r.pk != clear) w.gfx12), st)
      | .mem c cls defs uses site =>
        for u in uses do
          if h : u < st.size then
            let r := st[u]
            if r.pending then
              return (some (.uncovered (w.sites[site]!) (w.regs[u]!)
                             (r.pv != clear) (r.pl != clear)
                             (r.pd != clear) (r.pk != clear) w.gfx12), st)
        -- The destination too: a load landing where another load is still
        -- on its way, from the other queue, leaves either result behind.
        for d in defs do
          if h : d < st.size then
            let r := st[d]
            if defHazard c cls r then
              return (some (.uncovered (w.sites[site]!) (w.regs[d]!)
                             (r.pv != clear) (r.pl != clear)
                             (r.pd != clear) (r.pk != clear) w.gfx12), st)
        st := markDefs (bump st c cls) c cls defs
      | .wait vm lgkm ds km _ => st := applyWait st vm lgkm ds km
    return (none, st)

/-- The state each block is entered with, at the fixpoint.

    Entry starts clear. Every other block starts clear too and is narrowed by
    merging the states its predecessors leave, until nothing changes. The
    lattice is finite, so this settles. -/
def entryStates (w : Wir) (fuel : Nat) : Option (Array State) :=
  Id.run do
    let n := w.blocks.size
    let mut ins : Array State := Array.replicate n (State.init w.nregs)
    let mut left := fuel
    let mut changed := true
    while changed && left > 0 do
      left := left - 1
      changed := false
      -- The state each block leaves, given what it is entered with.
      let mut outs : Array State := Array.replicate n (State.init w.nregs)
      for i in [0:n] do
        outs := outs.set! i (runBlock w.blocks[i]! ins[i]!)
      for i in [0:n] do
        if i != w.entry then
          let preds := w.blocks[i]!.preds
          if preds.size != 0 then
            let mut acc : Option State := none
            for p in preds do
              let o := outs[p]!
              acc := some (match acc with
                           | none => o
                           | some a => mergeState a o)
            match acc with
            | some a =>
              if a != ins[i]! then
                ins := ins.set! i a
                changed := true
            | none => pure ()
    if changed then
      return none          -- the fuel ran out before it settled
    return some ins

/-- Walk every block from its settled entry state. Return the first use that
    no wait covers. -/
def waitcnt (w : Wir) (fuel : Nat) : Option WaitFinding :=
  Id.run do
    for b in w.blocks do
      for s in b.succs do
        if s ≥ w.blocks.size then
          return some (.badBlock s)
    match entryStates w fuel with
    | none => return some (.notSettled fuel)
    | some ins =>
      for i in [0:w.blocks.size] do
        match checkBlock w w.blocks[i]! ins[i]! with
        | (some f, _) => return some f
        | (none, _) => pure ()
      return none

/-- PASS when no register is read before a wait covers the load that fills
    it, on any path. -/
def waitsCoverUses (w : Wir) (fuel : Nat) : Bool :=
  (waitcnt w fuel).isNone

/-- How many uses the spec had to check, for a report. -/
def useCount (w : Wir) : Nat :=
  w.blocks.foldl (init := 0) fun acc b =>
    b.steps.foldl (init := acc) fun a s =>
      match s with
      | .use u _ => a + u.size
      | .mem _ _ _ u _ => a + u.size
      | .wait _ _ _ _ _ => a

end RKV
