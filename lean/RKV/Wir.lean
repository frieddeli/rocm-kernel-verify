/-
  RKV.Wir -- the wait-counter contract, and the gfx9 counter model.

  WIR is what the ISA frontend hands to the Lean layer. It keeps only what a
  wait-counter question needs: the registers each instruction reads, the
  registers a memory operation will later write, which counter that operation
  sits on, and every `s_waitcnt`. Control flow is kept whole, as a graph.

  The model, in one paragraph. A memory operation is issued and completes
  later. `s_waitcnt vmcnt(N)` blocks until at most N vector-memory operations
  are still outstanding; because they retire in the order they were issued,
  every operation but the newest N is then complete. So a register written by
  a load is safe to touch once a wait has named a count no larger than the
  number of operations issued after that load. The same holds for `lgkmcnt`,
  with one exception recorded below.

  Lean 4 core only. No Mathlib. No `sorry`.
-/

namespace RKV

/-- Which counter a memory operation sits on. -/
inductive Counter where
  | vm      -- vmcnt: vector memory
  | lgkm    -- lgkmcnt: LDS, scalar memory, messages
  | both    -- a flat operation, which may reach either, and counts on both
  /-- `vscnt` on gfx10 and gfx11: an operation that writes memory and
      returns nothing. It fills no register, so nothing in this model ever
      waits on it. It is kept apart only so that it does not advance
      `vmcnt`, which on those targets counts loads alone. -/
  | vs
  deriving Repr, Inhabited, DecidableEq

/-- The class of an `lgkmcnt` operation. Operations of different classes may
    return out of order, so only `lgkmcnt(0)` orders them against each other.
-/
inductive LgkmClass where
  | ds | smem | flat | none
  deriving Repr, Inhabited, DecidableEq

inductive WStep where
  /-- An instruction that reads registers and touches no counter. -/
  | use  (uses : Array Nat) (site : Nat)
  /-- A memory operation: it reads `uses`, and will later write `defs`. -/
  | mem  (c : Counter) (cls : LgkmClass) (defs uses : Array Nat) (site : Nat)
  /-- `s_waitcnt`. A counter the instruction does not name is `none`. -/
  | wait (vm lgkm : Option Nat) (site : Nat)
  deriving Repr, Inhabited

structure WBlock where
  steps : Array WStep
  succs : Array Nat
  preds : Array Nat
  deriving Repr, Inhabited

structure Wir where
  nregs  : Nat
  entry  : Nat
  blocks : Array WBlock
  sites  : Array String
  regs   : Array String
  deriving Repr, Inhabited

/-- `clear` means no load is outstanding for this register. It is the top of
    the lattice, so merging two paths with `min` keeps the stricter one. -/
def clear : Nat := 255

/-- How many operations after a load are counted before the count stops
    rising. `vmcnt` and `lgkmcnt` never name more than 63, so a register with
    64 operations behind it is cleared by any wait at all. -/
def cap : Nat := 64

/-- What is known about one register on one path.

    `pv` and `pl` hold the number of operations issued after this register's
    pending load, on each counter, or `clear`. `cls` is the class of the
    pending `lgkm` load, and `mix` records that an `lgkm` operation of some
    other class was issued after it, which is what makes a non-zero
    `lgkmcnt` wait say nothing. -/
structure RegState where
  pv  : Nat := clear
  pl  : Nat := clear
  cls : LgkmClass := .none
  mix : Bool := false
  deriving Repr, Inhabited, DecidableEq

def RegState.isClear (r : RegState) : Bool :=
  r.pv == clear && r.pl == clear

/-- A register is pending when some load may still land in it. -/
def RegState.pending (r : RegState) : Bool := !r.isClear

abbrev State := Array RegState

def State.init (n : Nat) : State := Array.replicate n {}

/-- Merge two paths. A register is pending if it is pending on either, with
    the smaller count, because the smaller count needs the stricter wait. -/
def mergeReg (a b : RegState) : RegState :=
  { pv := Nat.min a.pv b.pv
    pl := Nat.min a.pl b.pl
    cls := if a.pl == clear then b.cls else a.cls
    -- Two paths that disagree on the class are treated as mixed, because
    -- neither class can be relied on at a non-zero wait.
    mix := a.mix || b.mix ||
           (a.pl != clear && b.pl != clear && a.cls != b.cls) }

def mergeState (a b : State) : State :=
  Array.zipWith mergeReg a b

/-- What one issued memory operation does to one register: a register
    already pending on the same counter moves one step further back in the
    queue. A register that is not pending is untouched. -/
def bumpReg (c : Counter) (cls : LgkmClass) (r0 : RegState) : RegState :=
  let r := if (c == .vm || c == .both) && r0.pv != clear
           then { r0 with pv := Nat.min (r0.pv + 1) cap } else r0
  if (c == .lgkm || c == .both) && r.pl != clear then
    { r with pl := Nat.min (r.pl + 1) cap,
             mix := r.mix || r.cls != cls }
  else r

/-- One memory operation is issued. -/
def bump (st : State) (c : Counter) (cls : LgkmClass) : State :=
  -- A store sits in its own counter on gfx10 and gfx11, and nothing waits
  -- on it, so it must not move anything along `vmcnt`.
  if c == .vs then st else st.map (bumpReg c cls)

/-- The registers a memory operation will write become pending. -/
def markDefs (st : State) (c : Counter) (cls : LgkmClass)
    (defs : Array Nat) : State :=
  defs.foldl (init := st) fun s d =>
    if h : d < s.size then
      let fresh : RegState :=
        match c with
        | .vm   => { pv := 0, pl := clear, cls := .none, mix := false }
        | .lgkm => { pv := clear, pl := 0, cls := cls, mix := false }
        | .both => { pv := 0, pl := 0, cls := .flat, mix := false }
        -- A store fills no register, so this case cannot arise from the
        -- frontend. Leaving the register clear is the safe reading.
        | .vs   => { }
      s.set d fresh h
    else s

/-- Writing a register that an outstanding load will land in is safe only
    when the two retire in a known order, which means they sit in the same
    queue. Two loads on different counters, or on `lgkmcnt` in different
    classes, may land in either order, so the register may end up holding
    either result. That needs a wait, exactly as reading it early does. -/
def defHazard (c : Counter) (cls : LgkmClass) (r : RegState) : Bool :=
  match c with
  | .vm   => r.pl != clear
  | .lgkm => r.pv != clear || (r.pl != clear && r.cls != cls)
  -- A flat operation counts on both queues, so it is ordered against a
  -- pending load on either one.
  | .both => false
  -- A store writes no register, so it has no destination to collide.
  | .vs   => false

/-- `s_waitcnt` clears every register it is known to cover.

    `s_waitcnt_vscnt` reaches here with both counters absent, so it clears
    nothing, which is right: no register is ever filled by a store. -/
def waitReg (vm lgkm : Option Nat) (r0 : RegState) : RegState :=
  let r := match vm with
    | some n => if r0.pv != clear && r0.pv ≥ n then { r0 with pv := clear }
                else r0
    | none => r0
  match lgkm with
  | some n =>
      -- A non-zero wait orders only operations of one class. With a mixed
      -- queue, nothing short of `lgkmcnt(0)` is known to have landed.
      if r.pl != clear && r.pl ≥ n && (n == 0 || !r.mix) then
        { r with pl := clear, cls := .none, mix := false }
      else r
  | none => r

def applyWait (st : State) (vm lgkm : Option Nat) : State :=
  st.map (waitReg vm lgkm)

end RKV
