/-
  RKV.Spec.Coverage -- spec P0-3, "output coverage exactly once".

  For one launch and one output region, every element of the region must be
  written by exactly one (work item, store site) pair, and no store may land
  outside the region.

  This is a per-input check. It covers only the launch and the argument values
  of the case file. It is not a proof for all shapes.

  Lean 4 core only. No Mathlib. No `sorry`.
-/
import RKV.Expr

namespace RKV

/-- One global store site, as the frontend sliced it. -/
structure Site where
  id    : String
  bytes : Nat
  addr  : Expr
  pred  : Expr
  deriving Repr, Inhabited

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
  base      : Nat
  elemBytes : Nat
  count     : Nat
  deriving Repr, Inhabited

inductive Finding where
  /-- A store landed outside the intended region. -/
  | outOfRegion (site : String) (c : Ctx) (addr : Nat)
  /-- A store was not a whole number of elements from the region base. -/
  | misaligned (site : String) (c : Ctx) (addr : Nat)
  /-- A store wrote an element that another store had already written. -/
  | doubleWrite (site : String) (c : Ctx) (idx : Nat)
  /-- A store wrote a different number of bytes than the region element. -/
  | widthMismatch (site : String) (bytes : Nat)
  /-- No store wrote this element. -/
  | notWritten (idx : Nat)
  deriving Repr, Inhabited

/-- Run every work item of the launch. Return the first finding, if any. -/
def coverage (l : Launch) (r : Region) (sites : List Site) : Option Finding :=
  Id.run do
    for s in sites do
      if s.bytes != r.elemBytes then
        return some (.widthMismatch s.id s.bytes)
    let mut seen : Array Bool := Array.replicate r.count false
    for gz in [0:l.gridZ] do
      for gy in [0:l.gridY] do
        for gx in [0:l.gridX] do
          for lz in [0:l.blockZ] do
            for ly in [0:l.blockY] do
              for lx in [0:l.blockX] do
                let c : Ctx :=
                  { gx := gx, gy := gy, gz := gz, lx := lx, ly := ly, lz := lz }
                for s in sites do
                  if evalBool c s.pred then
                    let a := (eval c s.addr).toNat
                    if a < r.base then
                      return some (.outOfRegion s.id c a)
                    let off := a - r.base
                    if off % r.elemBytes != 0 then
                      return some (.misaligned s.id c a)
                    let idx := off / r.elemBytes
                    if idx ≥ r.count then
                      return some (.outOfRegion s.id c a)
                    if seen[idx]! then
                      return some (.doubleWrite s.id c idx)
                    seen := seen.set! idx true
    for idx in [0:r.count] do
      if !seen[idx]! then
        return some (.notWritten idx)
    return none

/-- PASS when the launch covers the region exactly once. -/
def coversExactlyOnce (l : Launch) (r : Region) (sites : List Site) : Bool :=
  (coverage l r sites).isNone

/-- How many stores the launch issues. Useful in a report. -/
def storeCount (l : Launch) (sites : List Site) : Nat :=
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
                for s in sites do
                  if evalBool c s.pred then
                    n := n + 1
    return n

end RKV
