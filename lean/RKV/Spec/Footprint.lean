import RKV.Spec.Bounds

/-!
# P0-17: a kernel's footprint, so its ordering can be decided

P0-14 and P0-16 order the operations whose footprint the capture can
state: copies, memsets, events, and operations that touch no memory. A
kernel is refused, because a trace does not carry what a kernel touches.
That was the last limit the README named for the pair.

P0-1 already knows. It runs every work item and checks every global access
against the buffer's size, so the accesses are there; only the bounds
check throws them away. This module keeps them instead, as a set of
half-open byte ranges per buffer, merged.

The merge is where the care is. A footprint that is too large invents a
conflict and reports a correct program as unordered; one that is too small
hides a real conflict and passes a wrong one. `covers_insertIv` states
that the merge does neither: a byte is covered afterwards exactly when it
was covered before or lies in the range just added.

An LDS access is not part of this. LDS is private to a work group and no
other operation in a trace can see it, so `lds_adds_nothing` says it
contributes no global footprint.
-/

namespace RKV.Footprint

open RKV

/-- A half-open range of bytes, `[lo, hi)`. -/
structure Iv where
  lo : Nat
  hi : Nat
  deriving Repr, Inhabited, DecidableEq

/-- A range that holds no byte. -/
def Iv.isEmpty (x : Iv) : Bool := x.hi ≤ x.lo

/-- The range holds this byte. -/
def coversIv (x : Iv) (b : Nat) : Bool := x.lo ≤ b && b < x.hi

/-- Some range of the list holds this byte. -/
def covers (l : List Iv) (b : Nat) : Bool := l.any (fun x => coversIv x b)

/-- Add a range to a list, merging it with every range it touches.

    Ranges that only meet end to end are merged too: `[0,4)` and `[4,8)`
    cover the same bytes as `[0,8)`, and keeping them apart would only
    make the list longer. -/
def insertIv : List Iv → Iv → List Iv
  | [],      x => if x.isEmpty then [] else [x]
  | y :: ys, x =>
    if x.isEmpty then y :: ys
    else if x.hi < y.lo then x :: y :: ys
    else if y.hi < x.lo then y :: insertIv ys x
    else insertIv ys { lo := if x.lo ≤ y.lo then x.lo else y.lo,
                       hi := if x.hi ≤ y.hi then y.hi else x.hi }

/-- What one launch touches in one buffer. -/
structure BufFoot where
  reads  : List Iv
  writes : List Iv
  deriving Repr, Inhabited

/-- Fold one access into the footprint.

    A barrier touches no global memory, and an LDS access is private to a
    work group, so neither contributes. -/
def noteEvent (fs : Array BufFoot) (e : Event) : Array BufFoot :=
  if h : e.buf < fs.size then
    let iv : Iv := { lo := e.off.toNat, hi := e.off.toNat + e.bytes }
    let cur := fs[e.buf]
    match e.kind with
    | .load  => fs.set e.buf { cur with reads := insertIv cur.reads iv } h
    | .store => fs.set e.buf { cur with writes := insertIv cur.writes iv } h
    | _      => fs
  else fs

/-- Every work item's global accesses, merged per buffer.

    This is P0-1's own walk. A work item the model cannot run is an error,
    not an empty footprint, because an unknown access is not the same as
    no access. -/
def footprintOf (k : Kernel) (l : Launch) (nbuf fuel : Nat) :
    Except Err (Array BufFoot) :=
  Id.run do
    let mut fs : Array BufFoot :=
      Array.replicate nbuf { reads := [], writes := [] }
    for gz in [0:l.gridZ] do
      for gy in [0:l.gridY] do
        for gx in [0:l.gridX] do
          for lz in [0:l.blockZ] do
            for ly in [0:l.blockY] do
              for lx in [0:l.blockX] do
                let c : Ctx :=
                  { gx := gx, gy := gy, gz := gz,
                    lx := lx, ly := ly, lz := lz }
                match run k c fuel with
                | .error e => return .error e
                | .ok ev =>
                  for e in ev do
                    fs := noteEvent fs e
    return .ok fs

/-- One contiguous range, or none at all.

    `none` means the list held more than one range. P0-14 and P0-16 carry
    one span per direction, so a footprint in pieces is refused rather
    than widened to the range that spans them: widening it would invent
    bytes the kernel never touches, and a conflict with an invented byte
    is a correct program reported as broken. -/
def oneRange (l : List Iv) : Option (Option Iv) :=
  match l with
  | []  => some none
  | [x] => some (some x)
  | _   => none

/-- How many separate ranges a direction holds, for the refusal to say. -/
def pieces (l : List Iv) : Nat := l.length

/-- One direction of one buffer, as the driver reads it.

    `none` when nothing is touched, `lo-hi` for one range, and
    `pieces:n` when the footprint is in `n` separate ranges, which the
    ordering specs refuse rather than widen. -/
def dirStr (l : List Iv) : String :=
  match oneRange l with
  | some none     => "none"
  | some (some x) => s!"{x.lo}-{x.hi}"
  | none          => s!"pieces:{pieces l}"

/-- The whole footprint, one buffer per field, for the driver to read. -/
def footBrief : Except Err (Array BufFoot) → String
  | .error _  => "unrunnable"
  | .ok fs =>
    String.intercalate ";"
      (fs.toList.map (fun f => s!"r={dirStr f.reads},w={dirStr f.writes}"))

/-! ## Theorems -/

theorem insertIv_nil_empty {x : Iv} (h : x.isEmpty = true) :
    insertIv [] x = [] := by
  simp [insertIv, h]

theorem insertIv_nil {x : Iv} (h : x.isEmpty = false) :
    insertIv [] x = [x] := by
  simp [insertIv, h]

/-- Adding a range that holds no byte changes nothing. -/
theorem insertIv_of_empty {l : List Iv} {x : Iv} (h : x.isEmpty = true) :
    insertIv l x = l := by
  cases l with
  | nil => simp [insertIv, h]
  | cons y ys => simp [insertIv, h]

theorem covers_nil (b : Nat) : covers [] b = false := rfl

/-- An empty range holds no byte. -/
theorem coversIv_of_empty {x : Iv} {b : Nat} (h : x.isEmpty = true) :
    coversIv x b = false := by
  unfold Iv.isEmpty at h
  unfold coversIv
  simp only [Bool.and_eq_false_iff, decide_eq_false_iff_not]
  have : x.hi ≤ x.lo := by simpa using h
  omega

/-- Merging two ranges that touch holds exactly the bytes either held. -/
theorem covers_merge {a c : Iv} {b : Nat}
    (hac : ¬ (a.hi < c.lo)) (hca : ¬ (c.hi < a.lo)) :
    coversIv ⟨if a.lo ≤ c.lo then a.lo else c.lo,
              if a.hi ≤ c.hi then c.hi else a.hi⟩ b
      = (coversIv a b || coversIv c b) := by
  unfold coversIv
  rw [Bool.eq_iff_iff]
  simp only [Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq]
  split <;> split <;> omega

/-- The merge loses nothing and invents nothing.

    This is the statement the whole module rests on. A footprint that grew
    would report a correct program as unordered; one that shrank would
    pass a wrong one. -/
theorem covers_insertIv (l : List Iv) (x : Iv) (b : Nat) :
    covers (insertIv l x) b = (covers l b || coversIv x b) := by
  induction l generalizing x with
  | nil =>
    by_cases h : x.isEmpty = true
    · rw [insertIv_nil_empty h, coversIv_of_empty h]; rfl
    · rw [insertIv_nil (by simpa using h)]
      simp [covers]
  | cons y ys ih =>
    unfold insertIv
    split
    · -- Nothing to add.
      rename_i hx
      rw [coversIv_of_empty hx]; simp
    · split
      · -- The new range sits before the first, so it goes in front.
        simp [covers, Bool.or_comm, Bool.or_left_comm]
      · split
        · -- The first range sits before the new one; recurse past it.
          simp only [covers, List.any_cons] at *
          rw [ih, Bool.or_assoc]
        · -- They touch, so they merge into one.
          rename_i hx h1 h2
          rw [ih, covers_merge (by omega) (by omega)]
          simp only [covers, List.any_cons]
          simp [Bool.or_assoc, Bool.or_comm, Bool.or_left_comm]

/-- Adding a range never drops a byte the list already held. -/
theorem covers_insertIv_old {l : List Iv} {x : Iv} {b : Nat}
    (h : covers l b = true) : covers (insertIv l x) b = true := by
  rw [covers_insertIv]; simp [h]

/-- Adding a range covers every byte it holds. -/
theorem covers_insertIv_new {l : List Iv} {x : Iv} {b : Nat}
    (h : coversIv x b = true) : covers (insertIv l x) b = true := by
  rw [covers_insertIv]; simp [h]

theorem noteEvent_size (fs : Array BufFoot) (e : Event) :
    (noteEvent fs e).size = fs.size := by
  unfold noteEvent
  split
  · split <;> simp
  · rfl

/-- A barrier contributes no global footprint. -/
theorem barrier_adds_nothing (fs : Array BufFoot) (e : Event)
    (h : e.kind = .barrier) : noteEvent fs e = fs := by
  unfold noteEvent
  split
  · rw [h]
  · rfl

/-- An LDS access contributes no global footprint. LDS is private to a
    work group, and no other operation in a trace can see it. -/
theorem lds_adds_nothing (fs : Array BufFoot) (e : Event)
    (h : e.kind.isLds = true) : noteEvent fs e = fs := by
  unfold noteEvent
  split
  · cases hk : e.kind <;> rw [hk] at h <;> simp_all [EvKind.isLds]
  · rfl

theorem oneRange_nil : oneRange [] = some none := rfl

theorem oneRange_single (x : Iv) : oneRange [x] = some (some x) := rfl

/-- A footprint in more than one piece is refused, not widened. -/
theorem oneRange_refuses {l : List Iv} (h : 2 ≤ l.length) :
    oneRange l = none := by
  match l with
  | [] => simp at h
  | [_] => simp at h
  | _ :: _ :: _ => rfl

theorem pieces_nil : pieces [] = 0 := rfl

theorem dirStr_nil : dirStr [] = "none" := rfl

/-- A footprint in pieces says so, and says how many. -/
theorem dirStr_refuses {l : List Iv} (h : 2 ≤ l.length) :
    dirStr l = s!"pieces:{pieces l}" := by
  unfold dirStr
  rw [oneRange_refuses h]

/-- A footprint this model could not compute is never read as empty. -/
theorem footBrief_of_error (e : Err) :
    footBrief (.error e) = "unrunnable" := rfl

end RKV.Footprint
