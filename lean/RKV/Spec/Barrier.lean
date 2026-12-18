/-
  RKV.Spec.Barrier -- spec P0-2, "barriers agree across a workgroup".

  `s_barrier` is a workgroup-wide rendezvous. Every work item of a workgroup
  must reach the same barriers, in the same order. If one work item skips a
  barrier that another waits at, the workgroup hangs, and the whole dispatch
  hangs with it.

  This replaces LKV's P0-2 (role trip-count agreement) and P0-6 (named
  barriers convergent). AMD has one workgroup barrier, not named barriers and
  roles, so one spec covers both questions.

  This is a per-input check. It covers only the launch and the argument values
  of the case file.

  Lean 4 core only. No Mathlib. No `sorry`.
-/
import RKV.Kir
import RKV.Spec.Coverage

namespace RKV

inductive BarrierFinding where
  /-- The interpreter could not finish this work item. -/
  | runtime (c : Ctx) (e : Err)
  /-- Two work items of one workgroup ran a different number of barriers. -/
  | countDiffers (wg : Ctx) (a : Ctx) (na : Nat) (b : Ctx) (nb : Nat)
  /-- Same count, but not the same barriers in the same order. -/
  | orderDiffers (wg : Ctx) (a : Ctx) (b : Ctx) (step : Nat)
      (sa : String) (sb : String)
  deriving Repr, Inhabited

def BarrierFinding.brief : BarrierFinding → String
  | .runtime c e => s!"runtime {errBrief e} {ctxBrief c}"
  | .countDiffers wg a na b nb =>
      s!"barrierCountDiffers wg=({wg.gx},{wg.gy},{wg.gz}) " ++
      s!"wi=({a.lx},{a.ly},{a.lz}) ran {na}, " ++
      s!"wi=({b.lx},{b.ly},{b.lz}) ran {nb}"
  | .orderDiffers wg a b i sa sb =>
      s!"barrierOrderDiffers wg=({wg.gx},{wg.gy},{wg.gz}) barrier={i} " ++
      s!"wi=({a.lx},{a.ly},{a.lz}) at {sa}, " ++
      s!"wi=({b.lx},{b.ly},{b.lz}) at {sb}"

def barrierBriefOf : Option BarrierFinding → String
  | none => "ok"
  | some f => f.brief

/-- The barrier sites one work item ran, in order. -/
def barrierTrace (ev : Array Event) : Array Nat :=
  ev.foldl (init := #[]) fun acc e =>
    if e.kind == .barrier then acc.push e.site else acc

/-- Compare one work item's barrier trace against the workgroup's first. -/
def compareTrace (k : Kernel) (wg first cur : Ctx)
    (ref got : Array Nat) : Option BarrierFinding :=
  if ref.size != got.size then
    some (.countDiffers wg first ref.size cur got.size)
  else
    Id.run do
      for i in [0:ref.size] do
        if ref[i]! != got[i]! then
          return some (.orderDiffers wg first cur i
            (siteName k ref[i]!) (siteName k got[i]!))
      return none

/-- Run every work item. Return the first disagreement, if any. -/
def barriers (k : Kernel) (l : Launch) (fuel : Nat) :
    Option BarrierFinding :=
  Id.run do
    for gz in [0:l.gridZ] do
      for gy in [0:l.gridY] do
        for gx in [0:l.gridX] do
          let wg : Ctx := { gx := gx, gy := gy, gz := gz,
                            lx := 0, ly := 0, lz := 0 }
          let mut refTrace : Option (Ctx × Array Nat) := none
          for lz in [0:l.blockZ] do
            for ly in [0:l.blockY] do
              for lx in [0:l.blockX] do
                let c : Ctx :=
                  { gx := gx, gy := gy, gz := gz, lx := lx, ly := ly, lz := lz }
                match run k c fuel with
                | .error e => return some (.runtime c e)
                | .ok ev =>
                  let t := barrierTrace ev
                  match refTrace with
                  | none => refTrace := some (c, t)
                  | some (first, ref) =>
                    match compareTrace k wg first c ref t with
                    | some f => return some f
                    | none => pure ()
    return none

/-- PASS when every workgroup's work items agree on their barriers. -/
def barriersAgree (k : Kernel) (l : Launch) (fuel : Nat) : Bool :=
  (barriers k l fuel).isNone

/-- How many barriers one work item of the first workgroup runs. For a
    report, so a reader can see the spec had something to check. -/
def barrierCount (k : Kernel) (fuel : Nat) : Nat :=
  match run k { gx := 0, gy := 0, gz := 0, lx := 0, ly := 0, lz := 0 } fuel with
  | .error _ => 0
  | .ok ev => (barrierTrace ev).size

end RKV
