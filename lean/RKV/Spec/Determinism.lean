/-
P2-1: the writes to one element land in an order that does not matter.

A kernel may add floating-point values atomically on purpose, so this is not
a fault by itself. What this spec says is narrower: for each element of each
buffer, either at most one write reaches it, or every write that reaches it
is a reduction that commutes with the others. Then the result does not depend
on which workgroup got there first.

This is not a claim of bitwise reproducibility. This model holds no data, so
a race on data the kernel *reads*, and the order of floating-point work
inside one work item, are outside it. See `docs/specs.md`.

The classes come from the hardware's own operations:

  * order-free -- `and`, `or`, `xor`, and integer `add`, `min`, `max`. Two of
    these commute **only with the same operation**: starting from 0, an `or 1`
    and an `and 0` give 1 or 0 depending on which lands last, so an
    order-free write whose operation differs from the element's first counts
    as order-sensitive.
  * order-sensitive -- floating-point `add`, where the rounding depends on
    the order, and `cmpswap`, `swap`, `inc`, `dec`.
  * unknown -- anything else, including floating-point `min` and `max`, where
    a signed zero can depend on the order.

`applyOp_comm` is what makes "order-free" more than a label: for each of the
six operations, two writes applied in either order give the same value.
-/

namespace RKV.Determinism

/-- The order-free operations, each commuting only with itself. -/
inductive DOp where
  | bor | band | bxor | add | umin | umax
  deriving Repr, DecidableEq, Inhabited

/-- Unsigned maximum. Lean core carries no `BitVec.umax`. -/
def bvUmax {w : Nat} (a b : BitVec w) : BitVec w :=
  if a.toNat < b.toNat then b else a

/-- Unsigned minimum. -/
def bvUmin {w : Nat} (a b : BitVec w) : BitVec w :=
  if a.toNat < b.toNat then a else b

/-- Apply one reduction to an accumulator. -/
def applyOp (op : DOp) (acc v : BitVec 32) : BitVec 32 :=
  match op with
  | .bor  => acc ||| v
  | .band => acc &&& v
  | .bxor => acc ^^^ v
  | .add  => acc + v
  | .umin => bvUmin acc v
  | .umax => bvUmax acc v

/-- How a write behaves when another write hits the same element. -/
inductive DClass where
  /-- A reduction that commutes with others of the same operation. -/
  | free (op : DOp)
  /-- The order changes the result. -/
  | sensitive
  /-- This model cannot tell. -/
  | unknown
  deriving Repr, DecidableEq, Inhabited

/-- One write to one element, and the workgroup it came from. -/
structure DWrite where
  elem : Nat
  wg   : Nat
  cls  : DClass
  site : Nat
  deriving Repr, Inhabited

/-- The operation of the first write, if it is order-free. -/
def freeOp? (ws : Array DWrite) : Option DOp :=
  match ws[0]? with
  | some w => match w.cls with
              | .free op => some op
              | _ => none
  | none => none

/-- Every write is order-free, and they all name one operation. -/
def allFreeOneOp (ws : Array DWrite) : Bool :=
  match freeOp? ws with
  | none => false
  | some op => ws.all (fun w => w.cls == DClass.free op)

/-- Two or more writes that do not all commute. -/
def hasConflict (ws : Array DWrite) : Bool :=
  ws.size ≥ 2 && !allFreeOneOp ws

/-- Some write came from another workgroup. -/
def crossGroup (ws : Array DWrite) : Bool :=
  match ws[0]? with
  | none => false
  | some w0 => ws.any (fun w => w.wg != w0.wg)

/-- No write has a class this model could not read. -/
def allKnown (ws : Array DWrite) : Bool :=
  ws.all (fun w => w.cls != DClass.unknown)

inductive DVerdict where
  | ok | undecided | fault
  deriving Repr, DecidableEq, Inhabited

/-- The verdict for one element.

A conflict between workgroups is a fault: nothing in this model orders two
workgroups, so both orders are possible. A conflict inside one workgroup is
undecided, because a barrier this model does not carry may order it. A
conflict involving a class this model could not read is undecided too. -/
def elemVerdict (ws : Array DWrite) : DVerdict :=
  if !hasConflict ws then .ok
  else if crossGroup ws && allKnown ws then .fault
  else .undecided

/-! ## What "order-free" means

The content behind the label: for each of the six operations, two writes
applied in either order leave the accumulator the same. -/

theorem bvUmax_comm {w : Nat} (a b : BitVec w) : bvUmax a b = bvUmax b a := by
  simp only [bvUmax]
  by_cases h : a.toNat < b.toNat
  · have : ¬ b.toNat < a.toNat := by omega
    simp [h, this]
  · by_cases h2 : b.toNat < a.toNat
    · simp [h, h2]
    · have : a.toNat = b.toNat := by omega
      simp [BitVec.eq_of_toNat_eq this]

theorem bvUmin_comm {w : Nat} (a b : BitVec w) : bvUmin a b = bvUmin b a := by
  simp only [bvUmin]
  by_cases h : a.toNat < b.toNat
  · have : ¬ b.toNat < a.toNat := by omega
    simp [h, this]
  · by_cases h2 : b.toNat < a.toNat
    · simp [h, h2]
    · have : a.toNat = b.toNat := by omega
      simp [BitVec.eq_of_toNat_eq this]

theorem bvUmax_assoc {w : Nat} (a b c : BitVec w) :
    bvUmax (bvUmax a b) c = bvUmax a (bvUmax b c) := by
  simp only [bvUmax]
  by_cases h1 : a.toNat < b.toNat <;> by_cases h2 : b.toNat < c.toNat <;>
    by_cases h3 : a.toNat < c.toNat <;> simp [h1, h2, h3] <;> omega

theorem bvUmin_assoc {w : Nat} (a b c : BitVec w) :
    bvUmin (bvUmin a b) c = bvUmin a (bvUmin b c) := by
  simp only [bvUmin]
  by_cases h1 : a.toNat < b.toNat <;> by_cases h2 : b.toNat < c.toNat <;>
    by_cases h3 : a.toNat < c.toNat <;> simp [h1, h2, h3] <;> omega

/-- **Two order-free writes of one operation commute.**

This is the whole justification for calling a class order-free: whichever
workgroup lands first, the element ends up the same. -/
theorem applyOp_comm (op : DOp) (acc a b : BitVec 32) :
    applyOp op (applyOp op acc a) b = applyOp op (applyOp op acc b) a := by
  cases op
  · simp only [applyOp, BitVec.or_assoc]; rw [BitVec.or_comm a b]
  · simp only [applyOp, BitVec.and_assoc]; rw [BitVec.and_comm a b]
  · simp only [applyOp, BitVec.xor_assoc]; rw [BitVec.xor_comm a b]
  · simp only [applyOp, BitVec.add_assoc]; rw [BitVec.add_comm a b]
  · simp only [applyOp, bvUmin_assoc]; rw [bvUmin_comm a b]
  · simp only [applyOp, bvUmax_assoc]; rw [bvUmax_comm a b]

/-! ## The decision procedure

These say the verdict cannot be reached by accident: a fault needs a real
conflict, between workgroups, with every class read. -/

/-- One write, or none, is never a conflict. -/
theorem no_conflict_of_small {ws : Array DWrite} (h : ws.size ≤ 1) :
    hasConflict ws = false := by
  simp only [hasConflict, Bool.and_eq_false_iff]
  left
  simp only [decide_eq_false_iff_not, Nat.not_le]
  omega

/-- So an element written once is never a fault. -/
theorem ok_of_small {ws : Array DWrite} (h : ws.size ≤ 1) :
    elemVerdict ws = .ok := by
  simp [elemVerdict, no_conflict_of_small h]

/-- A conflict needs two writes. -/
theorem conflict_needs_two {ws : Array DWrite} (h : hasConflict ws = true) :
    2 ≤ ws.size := by
  simp only [hasConflict, Bool.and_eq_true, decide_eq_true_eq] at h
  exact h.1

/-- Writes that all name one order-free operation never conflict. -/
theorem no_conflict_of_all_free {ws : Array DWrite}
    (h : allFreeOneOp ws = true) : hasConflict ws = false := by
  simp [hasConflict, h]

/-- And so they pass. -/
theorem ok_of_all_free {ws : Array DWrite} (h : allFreeOneOp ws = true) :
    elemVerdict ws = .ok := by
  simp [elemVerdict, no_conflict_of_all_free h]

/-- A fault needs a conflict. -/
theorem fault_needs_conflict {ws : Array DWrite}
    (h : elemVerdict ws = .fault) : hasConflict ws = true := by
  by_cases hc : hasConflict ws
  · exact hc
  · simp [elemVerdict, hc] at h

/-- A fault needs two workgroups. A conflict inside one workgroup may be
ordered by a barrier this model does not carry, so it is undecided. -/
theorem fault_needs_cross_group {ws : Array DWrite}
    (h : elemVerdict ws = .fault) : crossGroup ws = true := by
  by_cases hc : hasConflict ws
  · simp only [elemVerdict, hc, Bool.not_true, Bool.false_eq_true,
      ite_false] at h
    by_cases hx : crossGroup ws
    · exact hx
    · simp [hx] at h
  · simp [elemVerdict, hc] at h

/-- A fault needs every class to have been read. An operation this model
could not classify leaves the element undecided, never at fault. -/
theorem fault_needs_known {ws : Array DWrite}
    (h : elemVerdict ws = .fault) : allKnown ws = true := by
  by_cases hc : hasConflict ws
  · simp only [elemVerdict, hc, Bool.not_true, Bool.false_eq_true,
      ite_false] at h
    by_cases hk : allKnown ws
    · exact hk
    · simp [hk] at h
  · simp [elemVerdict, hc] at h

/-- Writes that all come from one workgroup are not cross-group. -/
theorem crossGroup_false_of_one_wg {ws : Array DWrite} {g : Nat}
    (h : ws.all (fun w => w.wg == g) = true) :
    crossGroup ws = false := by
  simp only [Array.all_eq_true, beq_iff_eq] at h
  simp only [crossGroup]
  match hz : ws[0]? with
  | none => rfl
  | some w0 =>
    simp only [Array.any_eq_false]
    intro i hi
    have h0 : (0 : Nat) < ws.size := by omega
    have hw0 : ws[0] = w0 := by
      rw [Array.getElem?_eq_getElem h0] at hz
      exact Option.some.inj hz
    simp only [bne_iff_ne, ne_eq, Decidable.not_not]
    rw [h i hi, ← hw0, h 0 h0]

/-- A whole kernel: the worst verdict over its elements. -/
def rollUp (vs : Array DVerdict) : DVerdict :=
  if vs.any (fun v => v == DVerdict.fault) then .fault
  else if vs.any (fun v => v == DVerdict.undecided) then .undecided
  else .ok

/-- A kernel passes only when every element does. -/
theorem rollUp_ok_iff {vs : Array DVerdict} :
    rollUp vs = .ok ↔ (vs.all (fun v => v == DVerdict.ok) = true) := by
  constructor
  · intro h
    simp only [rollUp] at h
    by_cases hf : vs.any (fun v => v == DVerdict.fault)
    · simp [hf] at h
    · by_cases hu : vs.any (fun v => v == DVerdict.undecided)
      · simp [hf, hu] at h
      · simp only [Bool.not_eq_true, Array.any_eq_false] at hf hu
        simp only [Array.all_eq_true]
        intro i hi
        have h1 := hf i hi
        have h2 := hu i hi
        simp only [beq_eq_false_iff_ne, ne_eq] at h1 h2
        cases hv : vs[i] with
        | ok => rfl
        | undecided => exact absurd hv h2
        | fault => exact absurd hv h1
  · intro h
    simp only [Array.all_eq_true, beq_iff_eq] at h
    simp only [rollUp]
    have hf : vs.any (fun v => v == DVerdict.fault) = false := by
      simp only [Array.any_eq_false]
      intro i hi
      simp [h i hi]
    have hu : vs.any (fun v => v == DVerdict.undecided) = false := by
      simp only [Array.any_eq_false]
      intro i hi
      simp [h i hi]
    simp [hf, hu]

/-! ## Evaluation

What the tool runs per case. These are definitions, not theorems: a verdict
reached by `#eval` is never counted in the axiom audit. -/

def verdictName : DVerdict → String
  | .ok => "ok"
  | .undecided => "undecided"
  | .fault => "fault"

def className : DClass → String
  | .free _ => "free"
  | .sensitive => "sensitive"
  | .unknown => "unknown"

/-- The verdict for a whole kernel: the worst over its elements. -/
def kernelVerdict (elems : Array (Array DWrite)) : DVerdict :=
  rollUp (elems.map elemVerdict)

def brief (elems : Array (Array DWrite)) : String :=
  verdictName (kernelVerdict elems)

/-- The first element at fault, so the report can name it. -/
def firstFault (elems : Array (Array DWrite)) : Option Nat :=
  elems.findIdx? (fun ws => elemVerdict ws == DVerdict.fault)

/-- The first undecided element. -/
def firstUndecided (elems : Array (Array DWrite)) : Option Nat :=
  elems.findIdx? (fun ws => elemVerdict ws == DVerdict.undecided)

/-- How many elements got more than one write. -/
def conflictCount (elems : Array (Array DWrite)) : Nat :=
  elems.foldl (init := 0) fun n ws => if hasConflict ws then n + 1 else n

end RKV.Determinism
