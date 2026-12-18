/-
  RKV.Spec.Bounds -- spec P0-1, "global accesses in bounds".

  Every global load and every global store must lie wholly inside the buffer
  it addresses. The check is exact in 64-bit arithmetic, so an address that
  wraps is caught rather than hidden.

  This is a per-input check. It covers only the launch and the argument values
  of the case file.

  A note on AMD hardware. `buffer_load` and `buffer_store` clamp against
  `num_records` in the buffer resource descriptor, so some out-of-range
  accesses return zero instead of faulting. `global_*` and `flat_*` do not
  clamp. This spec works on LLVM IR, above the point where the compiler picks
  between them, so it reports both. A clamped out-of-range read is still a
  bug: it silently returns the wrong data.

  Lean 4 core only. No Mathlib. No `sorry`.
-/
import RKV.Kir
import RKV.Spec.Coverage

namespace RKV

/-- Size in bytes of each buffer, indexed by kernel parameter position. -/
abbrev BufSizes := Array Nat

inductive BoundsFinding where
  /-- The interpreter could not finish this work item. -/
  | runtime (c : Ctx) (e : Err)
  /-- The access starts inside the buffer but runs off its end. -/
  | pastEnd (site : String) (c : Ctx) (buf off bytes size : Nat)
  /-- The access starts outside the buffer. -/
  | outside (site : String) (c : Ctx) (buf off size : Nat)
  /-- The address arithmetic wrapped around 2^64. -/
  | wrapped (site : String) (c : Ctx) (buf off bytes : Nat)
  /-- The kernel touched a buffer the case file did not size. -/
  | unsizedBuffer (site : String) (c : Ctx) (buf : Nat)
  deriving Repr, Inhabited

/-- One line per finding, so the report can carry it verbatim. -/
def BoundsFinding.brief : BoundsFinding → String
  | .runtime c e => s!"runtime {errBrief e} {ctxBrief c}"
  | .pastEnd s c bu o by_ sz =>
      s!"pastEnd site={s} {ctxBrief c} buf={bu} off={o} bytes={by_} size={sz}"
  | .outside s c bu o sz =>
      s!"outside site={s} {ctxBrief c} buf={bu} off={o} size={sz}"
  | .wrapped s c bu o by_ =>
      s!"wrapped site={s} {ctxBrief c} buf={bu} off={o} bytes={by_}"
  | .unsizedBuffer s c bu =>
      s!"unsizedBuffer site={s} {ctxBrief c} buf={bu}"

def boundsBriefOf : Option BoundsFinding → String
  | none => "ok"
  | some f => f.brief

def checkEvent (k : Kernel) (sizes : BufSizes) (c : Ctx) (e : Event) :
    Except BoundsFinding Unit :=
  let name := siteName k e.site
  if e.kind == .barrier then
    .ok ()
  else if e.buf ≥ sizes.size then
    .error (.unsizedBuffer name c e.buf)
  else
    let size := sizes[e.buf]!
    let off := e.off.toNat
    -- The offset is the low 64 bits of the computed address. An access whose
    -- end does not fit in 64 bits wrapped, and is never in bounds.
    if off + e.bytes ≥ 18446744073709551616 then
      .error (.wrapped name c e.buf off e.bytes)
    else if off ≥ size then
      .error (.outside name c e.buf off size)
    else if off + e.bytes > size then
      .error (.pastEnd name c e.buf off e.bytes size)
    else
      .ok ()

/-- Run every work item. Return the first out-of-bounds access, if any. -/
def bounds (k : Kernel) (l : Launch) (sizes : BufSizes) (fuel : Nat) :
    Option BoundsFinding :=
  Id.run do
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
                  for e in ev do
                    match checkEvent k sizes c e with
                    | .error f => return some f
                    | .ok _ => pure ()
    return none

/-- PASS when every global access of the launch is in bounds. -/
def allAccessesInBounds (k : Kernel) (l : Launch) (sizes : BufSizes)
    (fuel : Nat) : Bool :=
  (bounds k l sizes fuel).isNone

end RKV
