import RKV.Kir
import RKV.Spec.Race

/-! # P0-13: an LDS byte is written before it is read

    This spec exists because of one row in the evidence table of the project
    this one forked from. A block-sparse forward kernel allocated its output
    accumulator in tensor memory, never wrote it when a tile had no live key
    block, and the epilogue zeroed the leftover by scaling it by 0.0. The
    result was zeros most of the time, and a NaN whenever an earlier kernel
    had left an infinity there. That row is marked **not covered**, and it is
    not covered here either -- until this spec.

    AMD has no tensor memory, and the storage does not carry across. The
    fault does. LDS is not zeroed between dispatches: a workgroup that reads
    an LDS byte no work item wrote reads whatever the last kernel left, and
    scaling that by 0.0 gives a NaN just as readily.

    ## What makes a finding sound

    Work items are walked in an order this model chooses, so "written" and
    "read" alone cannot say which came first. Two cases need no order at all:

    * no work item writes the byte, in any epoch; or
    * every write to the byte is at an epoch strictly later than the read's.

    In both the read has no write before it, whatever order the work items
    ran in. A byte written in the read's own epoch is left alone: a write
    earlier in that work item's own program order does precede the read, and
    a write by another work item in the same epoch is a race, which is P0-4's
    finding and not this one's. The split keeps the two specs from reporting
    the same defect twice, and keeps this one from reporting a kernel that is
    correct.
-/

namespace RKV

/-- Per LDS byte: the earliest epoch at which some work item writes it, plus
    one. `0` means no work item ever writes it. -/
abbrev FirstWrite := Array Nat

/-- Record a write of byte `i` in epoch `e`, keeping the earliest. -/
def noteWrite (fw : FirstWrite) (i e : Nat) : FirstWrite :=
  if h : i < fw.size then
    if fw[i] == 0 || e + 1 < fw[i] then fw.set i (e + 1) else fw
  else fw

/-- A read of byte `i` in epoch `e` has no write before it. -/
def readIsUninit (fw : FirstWrite) (i e : Nat) : Bool :=
  if h : i < fw.size then
    fw[i] == 0 || e + 1 < fw[i]
  else
    -- A byte outside the map is P0-4's refusal, not this spec's finding.
    false

inductive UFinding where
  /-- Nothing ever writes this byte. -/
  | readUninit (site : String) (byte epoch : Nat)
  /-- Every write to this byte is at a later epoch than the read. -/
  | writtenLater (site : String) (byte epoch first : Nat)
  /-- The kernel could not be walked: a runtime error, an access outside
      the LDS map, or more barriers than the epoch budget allows. P0-4
      refuses the same kernel for the same reason, and this spec does not
      report PASS over a kernel it could not read. -/
  | unwalkable (site : String)
  deriving Repr, Inhabited, DecidableEq

def UFinding.brief : UFinding → String
  | .readUninit s b ep =>
      s!"readUninit site={s} byte={b} epoch={ep} " ++
      "(no work item writes this byte)"
  | .writtenLater s b ep f =>
      s!"writtenLater site={s} byte={b} epoch={ep} " ++
      s!"firstWriteEpoch={f - 1} (every write to it is later)"
  | .unwalkable s => s!"unwalkable site={s}"

def uBriefOf : Option UFinding → String
  | none => "ok"
  | some f => f.brief

/-- The verdict for one kernel's LDS reads. -/
inductive UVerdict where
  | ok
  | fault (f : UFinding)
  deriving Repr, Inhabited, DecidableEq

/-- Classify one read against the write record.

    The bounds test is the outer one, so a byte outside the map yields `ok`
    here and is left to P0-4, which refuses it. -/
def readVerdict (fw : FirstWrite) (site : String) (i e : Nat) : UVerdict :=
  if h : i < fw.size then
    if fw[i] == 0 then
      .fault (.readUninit site i e)
    else if e + 1 < fw[i] then
      .fault (.writtenLater site i e fw[i])
    else .ok
  else .ok

/-! ## Theorems -/

theorem noteWrite_size (fw : FirstWrite) (i e : Nat) :
    (noteWrite fw i e).size = fw.size := by
  unfold noteWrite
  split
  · split <;> simp
  · rfl

/-- A byte nothing writes is uninitialised at every epoch. -/
theorem readIsUninit_of_never {fw : FirstWrite} {i : Nat} (h : i < fw.size)
    (hz : fw[i] = 0) (e : Nat) : readIsUninit fw i e = true := by
  simp [readIsUninit, h, hz]

/-- A byte written in epoch 0 is initialised for every read. -/
theorem readIsUninit_false_of_first {fw : FirstWrite} {i : Nat}
    (h : i < fw.size) (hz : fw[i] = 1) (e : Nat) :
    readIsUninit fw i e = false := by
  simp [readIsUninit, h, hz]

/-- Initialisation persists: a read that is safe at `e` is safe later. -/
theorem readIsUninit_mono {fw : FirstWrite} {i e : Nat}
    (h : readIsUninit fw i e = false) {e' : Nat} (hle : e ≤ e') :
    readIsUninit fw i e' = false := by
  unfold readIsUninit at h ⊢
  split at h
  · rename_i hi
    simp only [hi, reduceDIte]
    simp only [Bool.or_eq_false_iff, beq_eq_false_iff_ne,
      decide_eq_false_iff_not] at h ⊢
    omega
  · rename_i hi
    simp [hi]

/-- A finding is never reported for a byte outside the map. -/
theorem readVerdict_ok_of_outside {fw : FirstWrite} {site : String}
    {i e : Nat}
    (h : ¬ i < fw.size) : readVerdict fw site i e = .ok := by
  simp [readVerdict, h]

/-- The verdict agrees with the predicate: a fault exactly when a read in
    range has no write before it. -/
theorem fault_iff_uninit {fw : FirstWrite} {site : String} {i e : Nat}
    (hi : i < fw.size) :
    (∃ f, readVerdict fw site i e = .fault f) ↔ readIsUninit fw i e = true := by
  simp only [readVerdict, readIsUninit, hi, reduceDIte, Bool.or_eq_true,
    beq_iff_eq, decide_eq_true_eq]
  constructor
  · rintro ⟨f, hf⟩
    split at hf
    · rename_i hz; exact Or.inl (by simpa using hz)
    · rename_i hnz
      split at hf
      · rename_i hlt; exact Or.inr hlt
      · exact absurd hf (by simp)
  · rintro (hz | hlt)
    · exact ⟨.readUninit site i e, by simp [hz]⟩
    · refine ⟨.writtenLater site i e fw[i], ?_⟩
      have hnz : ¬ (fw[i] = 0) := by omega
      simp [hnz, hlt]

/-- Every fault comes from a read with no write before it. -/
theorem fault_needs_uninit {fw : FirstWrite} {site : String} {i e : Nat}
    {f : UFinding}
    (hi : i < fw.size) (h : readVerdict fw site i e = .fault f) :
    readIsUninit fw i e = true :=
  (fault_iff_uninit hi).mp ⟨f, h⟩

/-- `readUninit` is reported only when nothing writes the byte. -/
theorem readUninit_means_never {fw : FirstWrite} {site : String}
    {i e : Nat} {s : String} {b ep : Nat}
    (h : readVerdict fw site i e = .fault (.readUninit s b ep))
    (hi : i < fw.size) : fw[i] = 0 := by
  simp only [readVerdict, hi, reduceDIte] at h
  split at h
  · rename_i hz; simpa using hz
  · split at h <;> simp at h

/-- `writtenLater` is reported only when a write exists, at a later epoch. -/
theorem writtenLater_has_a_write {fw : FirstWrite} {site : String}
    {i e : Nat} {s : String} {b ep f : Nat}
    (h : readVerdict fw site i e = .fault (.writtenLater s b ep f))
    (hi : i < fw.size) : 0 < fw[i] ∧ e + 1 < fw[i] := by
  simp only [readVerdict, hi, reduceDIte] at h
  split at h
  · exact absurd h (by simp)
  · rename_i hnz
    split at h
    · rename_i hlt
      simp at hnz
      omega
    · exact absurd h (by simp)

/-- A byte recorded as first written in epoch 0 passes every read. -/
theorem readVerdict_ok_of_one {fw : FirstWrite} {i : Nat}
    (hi : i < fw.size) (hv : fw[i] = 1) (site : String) (e : Nat) :
    readVerdict fw site i e = .ok := by
  simp [readVerdict, hi, hv]

/-- A write in epoch 0 makes every later read of that byte safe. -/
theorem written_then_read_ok {fw : FirstWrite} {i : Nat}
    (h : i < fw.size) (site : String) (e : Nat) :
    readVerdict (noteWrite fw i 0) site i e = .ok := by
  simp only [noteWrite, h, reduceDIte]
  split
  · simp [readVerdict, Array.getElem_set_self]
  · rename_i hc
    simp at hc
    have hv : fw[i] = 1 := by omega
    exact readVerdict_ok_of_one h hv site e

/-- The whole verdict for an array of reads: the first fault, or `ok`. -/
def scanReads (fw : FirstWrite) (reads : Array (String × Nat × Nat)) :
    UVerdict :=
  Id.run do
    for r in reads do
      let v := readVerdict fw r.1 r.2.1 r.2.2
      match v with
      | .ok => pure ()
      | .fault f => return .fault f
    return .ok

/-- No reads, no finding. -/
theorem scanReads_empty (fw : FirstWrite) : scanReads fw #[] = .ok := by
  rfl

/-- The spec holds when the scan reports no fault. -/
def initSafe (fw : FirstWrite) (reads : Array (String × Nat × Nat)) :
    Bool :=
  scanReads fw reads == .ok

theorem safe_iff_no_finding (fw : FirstWrite)
    (reads : Array (String × Nat × Nat)) :
    initSafe fw reads = true ↔ scanReads fw reads = .ok := by
  simp [initSafe]

theorem empty_is_safe (fw : FirstWrite) : initSafe fw #[] = true := by
  simp [initSafe, scanReads_empty]

/-! ## Walking a launch

    Two passes over every work item of a workgroup. The first records the
    earliest epoch at which some work item writes each LDS byte; the second
    checks every read against that record. Two passes are needed because a
    write by a later work item still precedes a read across a barrier, and
    one pass in work-item order would call that uninitialised.
-/

/-- The earliest epoch at which some work item writes each LDS byte, plus
    one, for one workgroup. -/
def firstWritesOf (k : Kernel) (l : Launch) (m : LdsMap)
    (maxEpochs fuel : Nat) (gx gy gz : Nat) :
    Except UFinding FirstWrite :=
  Id.run do
    let mut fw : FirstWrite := Array.replicate m.total 0
    for lz in [0:l.blockZ] do
      for ly in [0:l.blockY] do
        for lx in [0:l.blockX] do
          let c : Ctx :=
            { gx := gx, gy := gy, gz := gz, lx := lx, ly := ly, lz := lz }
          match run k c fuel with
          | .error _ => return .error (.unwalkable "runtime")
          | .ok ev =>
            let mut epoch := 0
            for e in ev do
              if e.kind == .barrier then
                epoch := epoch + 1
                if epoch ≥ maxEpochs then
                  return .error (.unwalkable (siteName k e.site))
              else if e.kind == .ldsStore then
                if e.buf ≥ m.sizes.size then
                  return .error (.unwalkable (siteName k e.site))
                let off := e.off.toNat
                if off + e.bytes > m.sizes[e.buf]! then
                  return .error (.unwalkable (siteName k e.site))
                for d in [0:e.bytes] do
                  fw := noteWrite fw (m.starts[e.buf]! + off + d) epoch
    return .ok fw

/-- Check every LDS read of one workgroup against the write record. -/
def checkReadsOf (k : Kernel) (l : Launch) (m : LdsMap)
    (maxEpochs fuel : Nat) (gx gy gz : Nat) (fw : FirstWrite) :
    Option UFinding :=
  Id.run do
    for lz in [0:l.blockZ] do
      for ly in [0:l.blockY] do
        for lx in [0:l.blockX] do
          let c : Ctx :=
            { gx := gx, gy := gy, gz := gz, lx := lx, ly := ly, lz := lz }
          match run k c fuel with
          | .error _ => return some (.unwalkable "runtime")
          | .ok ev =>
            let mut epoch := 0
            for e in ev do
              if e.kind == .barrier then
                epoch := epoch + 1
                if epoch ≥ maxEpochs then
                  return some (.unwalkable (siteName k e.site))
              else if e.kind == .ldsLoad then
                if e.buf ≥ m.sizes.size then
                  return some (.unwalkable (siteName k e.site))
                let off := e.off.toNat
                if off + e.bytes > m.sizes[e.buf]! then
                  return some (.unwalkable (siteName k e.site))
                for d in [0:e.bytes] do
                  match readVerdict fw (siteName k e.site)
                          (m.starts[e.buf]! + off + d)
                          epoch with
                  | .ok => pure ()
                  | .fault f => return some f
    return none

/-- The first byte read with no write before it, over the whole launch. -/
def initFaults (k : Kernel) (l : Launch) (m : LdsMap)
    (maxEpochs : Nat) (fuel : Nat) : Option UFinding :=
  Id.run do
    for gz in [0:l.gridZ] do
      for gy in [0:l.gridY] do
        for gx in [0:l.gridX] do
          match firstWritesOf k l m maxEpochs fuel gx gy gz with
          | .error f => return some f
          | .ok fw =>
            match checkReadsOf k l m maxEpochs fuel gx gy gz fw with
            | some f => return some f
            | none => pure ()
    return none

/-- PASS when every LDS byte the launch reads was written before the read. -/
def ldsInitSafe (k : Kernel) (l : Launch) (m : LdsMap)
    (maxEpochs : Nat) (fuel : Nat) : Bool :=
  (initFaults k l m maxEpochs fuel).isNone

theorem ldsInitSafe_iff (k : Kernel) (l : Launch) (m : LdsMap)
    (maxEpochs fuel : Nat) :
    ldsInitSafe k l m maxEpochs fuel = true ↔
      initFaults k l m maxEpochs fuel = none := by
  simp [ldsInitSafe, Option.isNone_iff_eq_none]

/-- An empty grid reads nothing, so it is safe. -/
theorem ldsInitSafe_of_empty_grid (k : Kernel) (l : Launch) (m : LdsMap)
    (maxEpochs fuel : Nat) (h : l.gridZ = 0) :
    ldsInitSafe k l m maxEpochs fuel = true := by
  simp [ldsInitSafe, initFaults, h]

end RKV
