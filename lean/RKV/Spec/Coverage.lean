/-
  RKV.Spec.Coverage -- spec P0-3, "output coverage exactly once".

  For one launch and one output region, every element of the region must be
  written by exactly one (work item, store site) pair, and no store may land
  outside the region.

  This is a per-input check. It covers only the launch and the argument values
  of the case file. It is not a proof for all shapes.

  Lean 4 core only. No Mathlib. No `sorry`.
-/
import RKV.Kir

namespace RKV

structure Launch where
  gridX  : Nat
  gridY  : Nat
  gridZ  : Nat
  blockX : Nat
  blockY : Nat
  blockZ : Nat
  deriving Repr, Inhabited

/-- The bytes that the launch must cover exactly once. -/
structure Region where
  /-- Which buffer, as a kernel parameter index. -/
  buf       : Nat
  base      : Nat
  elemBytes : Nat
  count     : Nat
  deriving Repr, Inhabited

inductive Finding where
  /-- The interpreter could not finish this work item. -/
  | runtime (c : Ctx) (e : Err)
  /-- A store landed outside the intended region. -/
  | outOfRegion (site : String) (c : Ctx) (addr : Nat)
  /-- A store was not a whole number of elements from the region base. -/
  | misaligned (site : String) (c : Ctx) (addr : Nat)
  /-- A store wrote an element that another store had already written. -/
  | doubleWrite (site : String) (c : Ctx) (idx : Nat)
  /-- A store wrote a different number of bytes than the region element. -/
  | widthMismatch (site : String) (c : Ctx) (bytes : Nat)
  /-- No store wrote this element. -/
  | notWritten (idx : Nat)
  deriving Repr, Inhabited

def ctxBrief (c : Ctx) : String :=
  s!"wg=({c.gx},{c.gy},{c.gz}) wi=({c.lx},{c.ly},{c.lz})"

def errBrief : Err → String
  | .outOfFuel => "outOfFuel"
  | .badBlock b => s!"badBlock {b}"
  | .noPhiArm b p => s!"noPhiArm block={b} from={p}"
  | .pointerArith b => s!"pointerArith block={b}"
  | .storeToInteger s => s!"storeToInteger site={s}"
  | .condIsPointer b => s!"condIsPointer block={b}"

/-- One line per finding, so the report can carry it verbatim. -/
def Finding.brief : Finding → String
  | .runtime c e => s!"runtime {errBrief e} {ctxBrief c}"
  | .outOfRegion s c a => s!"outOfRegion site={s} {ctxBrief c} addr={a}"
  | .misaligned s c a => s!"misaligned site={s} {ctxBrief c} addr={a}"
  | .doubleWrite s c i => s!"doubleWrite site={s} {ctxBrief c} element={i}"
  | .widthMismatch s c b => s!"widthMismatch site={s} {ctxBrief c} bytes={b}"
  | .notWritten i => s!"notWritten element={i}"

def briefOf : Option Finding → String
  | none => "ok"
  | some f => f.brief

@[inline] def siteName (k : Kernel) (i : Nat) : String :=
  if i < k.sites.size then k.sites[i]! else s!"site#{i}"

/-- What the lanes store at a site. A site the frontend said nothing about
    reads as `unknown`, so a missing entry never reads as a broadcast. -/
@[inline] def laneDepOf (k : Kernel) (i : Nat) : LaneDep :=
  if i < k.laneDep.size then k.laneDep[i]! else .unknown

/-- The stored value's float width at one site, 0 if it stores no float.
    A site the frontend said nothing about reads as 0, which is the
    stricter answer: it compares bit patterns. -/
@[inline] def fpWidthOf (k : Kernel) (i : Nat) : Nat :=
  if h : i < k.fpWidth.size then k.fpWidth[i] else 0

/-- Fold one work item's events into the seen-map. -/
def takeEvents (k : Kernel) (r : Region) (c : Ctx)
    (seen : Array Bool) (ev : Array Event) :
    Except Finding (Array Bool) :=
  ev.foldlM (init := seen) fun seen e =>
    if e.kind != .store || e.buf != r.buf then
      .ok seen
    else if e.bytes != r.elemBytes then
      .error (.widthMismatch (siteName k e.site) c e.bytes)
    else
      let a := e.off.toNat
      if a < r.base then
        .error (.outOfRegion (siteName k e.site) c a)
      else
        let off := a - r.base
        if off % r.elemBytes != 0 then
          .error (.misaligned (siteName k e.site) c a)
        else
          let idx := off / r.elemBytes
          if idx ≥ r.count then
            .error (.outOfRegion (siteName k e.site) c a)
          else if seen[idx]! then
            .error (.doubleWrite (siteName k e.site) c idx)
          else
            .ok (seen.set! idx true)

/-- Run every work item of the launch. Return the first finding, if any. -/
def coverage (k : Kernel) (l : Launch) (r : Region) (fuel : Nat) :
    Option Finding :=
  Id.run do
    let mut seen : Array Bool := Array.replicate r.count false
    for gz in [0:l.gridZ] do
      for gy in [0:l.gridY] do
        for gx in [0:l.gridX] do
          for lz in [0:l.blockZ] do
            for ly in [0:l.blockY] do
              for lx in [0:l.blockX] do
                let c : Ctx :=
                  { gx := gx, gy := gy, gz := gz, lx := lx, ly := ly, lz := lz }
                match run k c fuel with
                | .error e => return some (.runtime c e)
                | .ok ev =>
                  match takeEvents k r c seen ev with
                  | .error f => return some f
                  | .ok s => seen := s
    for idx in [0:r.count] do
      if !seen[idx]! then
        return some (.notWritten idx)
    return none

/-- PASS when the launch covers the region exactly once. -/
def coversExactlyOnce (k : Kernel) (l : Launch) (r : Region)
    (fuel : Nat) : Bool :=
  (coverage k l r fuel).isNone

/-- How many stores the launch issues into the region. Useful in a report. -/
def storeCount (k : Kernel) (l : Launch) (r : Region) (fuel : Nat) : Nat :=
  Id.run do
    let mut n := 0
    for gz in [0:l.gridZ] do
      for gy in [0:l.gridY] do
        for gx in [0:l.gridX] do
          for lz in [0:l.blockZ] do
            for ly in [0:l.blockY] do
              for lx in [0:l.blockX] do
                let c : Ctx :=
                  { gx := gx, gy := gy, gz := gz, lx := lx, ly := ly, lz := lz }
                match run k c fuel with
                | .error _ => pure ()
                | .ok ev => for e in ev do
                    if e.kind == .store && e.buf == r.buf then n := n + 1
    return n

end RKV
