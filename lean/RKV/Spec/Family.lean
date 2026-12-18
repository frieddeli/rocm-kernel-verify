import RKV.Kir
import RKV.Spec.Coverage
import RKV.Spec.Bounds
import RKV.Spec.Barrier
import RKV.Spec.Race

/-!
# Launch families

Lean 4 core only. No Mathlib. No `sorry`.

A verdict over a declared set of launches instead of one.

This is **not** a whole-range proof. A family is finite and declared, and
each member is decided separately. "Holds for `n` in {127, 128, 129}" is not
"holds for every `n`". What it buys is the boundary: a guard that is right
at 128 and wrong at 129 is invisible to a single launch and obvious to a
family of three.

Argument values live in `Kernel.init` rather than in `Launch`, so a member
carries a whole parameter set: the launch shape, the argument values, the
output region and the buffer extents. Each is what that one launch would
have had if it had been written out as its own case file.
-/

namespace RKV

/-- One launch of a family, with the label the report names it by. -/
structure Member where
  /-- What to call this member in a counterexample, such as `n=129`. -/
  label  : String
  launch : Launch
  /-- The argument values for this member, as `Kernel.init` holds them. -/
  init   : Array (Nat × Val)
  /-- P0-3's output region. Ignored by the specs that do not read one. -/
  region : Region
  /-- Buffer extents. Ignored by the specs that do not read them. -/
  sizes  : BufSizes
  deriving Inhabited

/-- The kernel as this member launches it. Only the argument values move;
    the code is the same program in every member. -/
@[inline] def Member.on (m : Member) (k : Kernel) : Kernel :=
  { k with init := m.init }

/-- The first member that fails, with its label, or `none` when every
    member holds. `findSome?` stops at the first failure, so a family whose
    first member is broken costs one launch, not all of them. -/
def scanFamily {α : Type} (k : Kernel) (fam : List Member)
    (check : Kernel → Member → Option α) : Option (String × α) :=
  fam.findSome? fun m => (check (m.on k) m).map fun f => (m.label, f)

/-- A family's brief, built from the brief of whatever finding it holds, so
    each spec keeps its own wording and gains the member label. -/
def familyBriefOf {α : Type} (brief : Option α → String) :
    Option (String × α) → String
  | none => "ok"
  | some (label, f) => label ++ ": " ++ brief (some f)

/-- How many launches a verdict covered. A PASS claims this many and no
    more, so the report can say so rather than imply a range. -/
@[inline] def familySize (fam : List Member) : Nat := fam.length

def familyCoverage (k : Kernel) (fam : List Member) (fuel : Nat) :
    Option (String × Finding) :=
  scanFamily k fam fun k m => coverage k m.launch m.region fuel

def familyBounds (k : Kernel) (fam : List Member) (fuel : Nat) :
    Option (String × BoundsFinding) :=
  scanFamily k fam fun k m => bounds k m.launch m.sizes fuel

def familyBarriers (k : Kernel) (fam : List Member) (fuel : Nat) :
    Option (String × BarrierFinding) :=
  scanFamily k fam fun k m => barriers k m.launch fuel

def familyRaces (k : Kernel) (fam : List Member) (lds : LdsMap)
    (waveSize maxEpochs fuel : Nat) : Option (String × RaceFinding) :=
  scanFamily k fam fun k m =>
    races k m.launch { lds with sizes := m.sizes } waveSize maxEpochs fuel

def familyLanes (k : Kernel) (fam : List Member) (lds : LdsMap)
    (waveSize maxEpochs fuel : Nat) : Option (String × RaceFinding) :=
  scanFamily k fam fun k m =>
    laneConflicts k m.launch { lds with sizes := m.sizes } waveSize
      maxEpochs fuel

/-- Each spec's family predicate, for the generated theorem. -/
def familyCoverageOk (k : Kernel) (fam : List Member) (fuel : Nat) : Bool :=
  (familyCoverage k fam fuel).isNone

def familyBoundsOk (k : Kernel) (fam : List Member) (fuel : Nat) : Bool :=
  (familyBounds k fam fuel).isNone

def familyBarriersOk (k : Kernel) (fam : List Member) (fuel : Nat) : Bool :=
  (familyBarriers k fam fuel).isNone

def familyRacesOk (k : Kernel) (fam : List Member) (lds : LdsMap)
    (waveSize maxEpochs fuel : Nat) : Bool :=
  (familyRaces k fam lds waveSize maxEpochs fuel).isNone

def familyLanesOk (k : Kernel) (fam : List Member) (lds : LdsMap)
    (waveSize maxEpochs fuel : Nat) : Bool :=
  (familyLanes k fam lds waveSize maxEpochs fuel).isNone

end RKV
