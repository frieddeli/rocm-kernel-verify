/-
  RKV.Kir -- the kernel IR and its interpreter.

  KIR is the integer and control skeleton of a kernel: every instruction that
  feeds a global store address, a store predicate or a branch condition. The
  frontend drops everything else, because nothing else can move an address.

  The interpreter runs KIR for one work item and reports the stores it issued.
  Loops run. Nothing is unrolled, and nothing needs a closed form, so a
  loop-carried address is ordinary.

  Lean 4 core only. No Mathlib. No `sorry`.
-/
import RKV.Ops

namespace RKV

/-- A runtime value. `buf = 0` is a plain integer. `buf = k+1` is a pointer
    into buffer `k`, and `v` is the byte offset inside it. -/
structure Val where
  buf : Nat
  v   : BitVec 64
  deriving Repr, Inhabited, DecidableEq

inductive Opd where
  | reg (i : Nat)
  | imm (v : BitVec 64)
  deriving Repr, Inhabited

inductive Op where
  | sym   (s : Sym)
  | const (v : BitVec 64)
  | bin   (op : BinOp) (w : Nat) (a b : Opd)
  | cast  (op : CastOp) (frm w : Nat) (a : Opd)
  | icmp  (op : CmpOp) (w : Nat) (a b : Opd)
  | sel   (c a b : Opd)
  /-- `base + idx * scale + off`, with `idx` read as a signed `idxw`-bit value. -/
  | gep   (base idx : Opd) (idxw scale off : Nat)
  deriving Repr, Inhabited

inductive Step where
  | assign  (dst : Nat) (op : Op)
  | store   (site : Nat) (ptr : Opd) (bytes : Nat)
  | load    (site : Nat) (ptr : Opd) (bytes : Nat)
  /-- `s_barrier`: a workgroup-wide rendezvous. -/
  | barrier  (site : Nat)
  /-- `val` is the stored value when the frontend could translate it. P0-6
      compares two lanes' values with it; nothing else reads it, and a
      value the frontend left out is `none` rather than a guess. -/
  | ldsStore (site : Nat) (ptr : Opd) (bytes : Nat) (val : Option Opd)
  | ldsLoad  (site : Nat) (ptr : Opd) (bytes : Nat)
  deriving Repr, Inhabited

/-- Whether every lane of a wavefront stores the same thing at a site.

    `invariant` means the stored value reads no lane id, so many lanes
    writing one byte is a legal broadcast whatever order they land in.

    `varying` means it reads a lane id. That is **not** enough to call the
    store a fault: dependence over-approximates difference, and `t / 1000`
    reads the lane id while being 0 for every lane of a 64-lane wavefront.

    `unknown` means the frontend could not see through an instruction it
    does not model. -/
inductive LaneDep where
  | invariant
  | varying
  | unknown
  deriving Repr, Inhabited, DecidableEq

def LaneDep.brief : LaneDep → String
  | .invariant => "the stored value reads no lane id"
  | .varying   => "the stored value reads a lane id"
  | .unknown   => "the frontend could not tell what the lanes store"

structure Phi where
  dst  : Nat
  arms : Array (Nat × Opd)
  deriving Repr, Inhabited

inductive Term where
  | ret
  | jmp (b : Nat)
  | br  (c : Opd) (t f : Nat)
  deriving Repr, Inhabited

structure Block where
  phis  : Array Phi
  steps : Array Step
  term  : Term
  deriving Repr, Inhabited

structure Kernel where
  nregs  : Nat
  /-- Register values that are set before the entry block runs: the kernel
      arguments, bound to the case file's values. -/
  init   : Array (Nat × Val)
  entry  : Nat
  blocks : Array Block
  /-- Human-readable name of each store site, for the report. -/
  sites  : Array String
  /-- Whether the lanes store the same thing, by site. Only P0-6 reads it,
      and a site the frontend said nothing about reads as `unknown`. -/
  laneDep : Array LaneDep := #[]
  /-- The width in bits of the stored value, by site, when the site stores
      a float, and 0 when it does not. Only P0-6 reads it.

      Two lanes that write one byte with different bit patterns put
      unspecified contents in it either way. When the value is an integer
      that is a fault, because every reader of the byte sees the
      difference as a difference in the number. A float is not so simple:
      `-0.0` and `0.0` have different bits and are the same number, and
      two `nan` payloads have different bits and both read as `nan`. A
      reader of the float sees one value; a reader of the bytes does not.
      That is undecided, not a fault.

      A site the frontend said nothing about reads as 0, which keeps the
      stricter answer. -/
  fpWidth : Array Nat := #[]
  deriving Repr, Inhabited

inductive EvKind where
  | store | load | barrier | ldsStore | ldsLoad
  deriving Repr, Inhabited, DecidableEq

/-- An LDS access, of either direction. -/
@[inline] def EvKind.isLds : EvKind → Bool
  | .ldsStore | .ldsLoad => true
  | _ => false

/-- An access that writes, in either memory space. -/
@[inline] def EvKind.writes : EvKind → Bool
  | .store | .ldsStore => true
  | _ => false

/-- One observable action that actually ran. -/
structure Event where
  kind  : EvKind
  site  : Nat
  buf   : Nat
  off   : BitVec 64
  bytes : Nat
  /-- What was stored, for an LDS store whose value the frontend could
      translate. `none` everywhere else. -/
  val   : Option Val := none
  deriving Repr, Inhabited, DecidableEq

inductive Err where
  | outOfFuel
  | badBlock (b : Nat)
  | noPhiArm (blk prev : Nat)
  | pointerArith (blk : Nat)
  | storeToInteger (site : Nat)
  | condIsPointer (blk : Nat)
  deriving Repr, Inhabited

@[inline] def rd (regs : Array Val) : Opd → Val
  | .reg i => regs[i]!
  | .imm v => ⟨0, v⟩

def evalOp (c : Ctx) (blk : Nat) (regs : Array Val) : Op → Except Err Val
  | .sym s      => .ok ⟨0, zx 32 (c.get s)⟩
  | .const v    => .ok ⟨0, v⟩
  | .bin op w a b =>
      let x := rd regs a
      let y := rd regs b
      if x.buf != 0 || y.buf != 0 then .error (.pointerArith blk)
      else .ok ⟨0, evalBin op w x.v y.v⟩
  | .cast op f w a =>
      let x := rd regs a
      if x.buf != 0 then .error (.pointerArith blk)
      else .ok ⟨0, evalCast op f w x.v⟩
  | .icmp op w a b =>
      let x := rd regs a
      let y := rd regs b
      if x.buf != 0 || y.buf != 0 then .error (.pointerArith blk)
      else .ok ⟨0, evalCmp op w x.v y.v⟩
  | .sel cnd a b =>
      let p := rd regs cnd
      if p.buf != 0 then .error (.condIsPointer blk)
      else .ok (if p.v == 0 then rd regs b else rd regs a)
  | .gep base idx idxw scale off =>
      let b := rd regs base
      let i := rd regs idx
      if i.buf != 0 then .error (.pointerArith blk)
      else
        let iv := if idxw ≥ 64 then i.v else sx idxw i.v
        .ok ⟨b.buf, b.v + iv * (BitVec.ofNat 64 scale) + BitVec.ofNat 64 off⟩

structure St where
  regs : Array Val
  ev   : Array Event
  cur  : Nat
  prev : Nat
  deriving Inhabited

def writeBack : Array Val → List (Nat × Val) → Array Val
  | regs, [] => regs
  | regs, (d, v) :: rest => writeBack (regs.set! d v) rest

/-- Evaluate every phi of a block against the predecessor, then commit them
    together, so a phi never reads another phi's new value. -/
def runPhis (blk prev : Nat) (regs : Array Val) (phis : Array Phi) :
    Except Err (Array Val) := do
  let pairs ← phis.foldlM (init := ([] : List (Nat × Val))) fun acc p =>
    match p.arms.find? (fun a => a.1 == prev) with
    | none => .error (.noPhiArm blk prev)
    | some a => .ok ((p.dst, rd regs a.2) :: acc)
  .ok (writeBack regs pairs)

def runStep (c : Ctx) (blk : Nat) (st : St) : Step → Except Err St
  | .assign dst op => do
      let v ← evalOp c blk st.regs op
      .ok { st with regs := st.regs.set! dst v }
  | .store site ptr bytes =>
      let p := rd st.regs ptr
      if p.buf == 0 then .error (.storeToInteger site)
      else .ok { st with
                 ev := st.ev.push ⟨.store, site, p.buf - 1, p.v, bytes, none⟩ }
  | .load site ptr bytes =>
      let p := rd st.regs ptr
      if p.buf == 0 then .error (.storeToInteger site)
      else .ok { st with
                 ev := st.ev.push ⟨.load, site, p.buf - 1, p.v, bytes, none⟩ }
  | .barrier site =>
      .ok { st with ev := st.ev.push ⟨.barrier, site, 0, 0, 0, none⟩ }
  | .ldsStore site ptr bytes val =>
      let p := rd st.regs ptr
      if p.buf == 0 then .error (.storeToInteger site)
      else .ok { st with
                 ev := st.ev.push ⟨.ldsStore, site, p.buf - 1, p.v, bytes,
                                   val.map (rd st.regs)⟩ }
  | .ldsLoad site ptr bytes =>
      let p := rd st.regs ptr
      if p.buf == 0 then .error (.storeToInteger site)
      else .ok { st with
                 ev := st.ev.push ⟨.ldsLoad, site, p.buf - 1, p.v, bytes, none⟩ }

/-- Run one block. Returns the next state, or the events when the kernel
    returned. -/
def runBlock (k : Kernel) (c : Ctx) (st : St) :
    Except Err (Sum St (Array Event)) := do
  if h : st.cur < k.blocks.size then
    let b := k.blocks[st.cur]
    let regs ← runPhis st.cur st.prev st.regs b.phis
    let st ← b.steps.foldlM (init := { st with regs := regs })
      (fun s step => runStep c st.cur s step)
    match b.term with
    | .ret => .ok (.inr st.ev)
    | .jmp n => .ok (.inl { st with prev := st.cur, cur := n })
    | .br cnd t f =>
        let p := rd st.regs cnd
        if p.buf != 0 then .error (.condIsPointer st.cur)
        else
          let nxt := if p.v == 0 then f else t
          .ok (.inl { st with prev := st.cur, cur := nxt })
  else
    .error (.badBlock st.cur)

def runFuel (k : Kernel) (c : Ctx) : Nat → St → Except Err (Array Event)
  | 0, _ => .error .outOfFuel
  | n + 1, st => do
      match ← runBlock k c st with
      | .inr ev => .ok ev
      | .inl st' => runFuel k c n st'

/-- Run the kernel for one work item. `fuel` bounds how many blocks may run.

    `prev` starts past the last block, because control reaches the entry
    from outside rather than along an edge. Naming the entry itself would
    say the entry is its own predecessor, which is not true of any block
    LLVM emits: an entry block has no predecessors and so no phis. A
    kernel whose entry block does carry a phi now fails with `noPhiArm`
    rather than quietly reading an arm from itself. -/
def run (k : Kernel) (c : Ctx) (fuel : Nat) : Except Err (Array Event) :=
  let regs := writeBack (Array.replicate k.nregs ⟨0, 0⟩) k.init.toList
  runFuel k c fuel
    { regs := regs, ev := #[], cur := k.entry, prev := k.blocks.size }

end RKV
