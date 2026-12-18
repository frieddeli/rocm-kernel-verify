/-
  RKV.Spec.Race -- spec P0-4, "LDS accesses are ordered by a barrier".

  The classic LDS bug: one work item writes a tile, another reads it, and
  there is no barrier between the two. The kernel then reads whatever was
  there before. It usually still runs, and it usually still gives a plausible
  answer, which is what makes the bug expensive.

  The check. Give every access an epoch: the number of barriers the work item
  ran before it. Two accesses to the same LDS byte, in the same epoch, from
  two different wavefronts, race when at least one of them writes.

  Why wavefronts and not work items. Lanes of one wavefront run in lockstep,
  so a write by one lane is visible to the others at the next instruction
  without a barrier. Kernels rely on that. Counting at wavefront granularity
  therefore matches the hardware, and it does not flood a correct kernel with
  findings.

  The limit that comes with it: this spec says nothing about two lanes of one
  wavefront. If a kernel passes data between lanes, the hardware orders it,
  but the compiler still has to be told not to reorder the accesses itself,
  with `__builtin_amdgcn_wave_barrier()` or a volatile access.

  This is a per-input check. It covers only the launch and the argument
  values of the case file.

  Lean 4 core only. No Mathlib. No `sorry`.
-/
import RKV.Kir
import RKV.Spec.Coverage

namespace RKV

inductive RaceFinding where
  /-- The interpreter could not finish this work item. -/
  | runtime (c : Ctx) (e : Err)
  /-- Two wavefronts touched one LDS byte in one epoch, and one wrote. -/
  | race (wg : Ctx) (site : String) (c : Ctx) (wave other : Nat)
      (epoch : Nat) (buf off : Nat) (isWrite : Bool)
  /-- The kernel ran more barriers than the spec made room for. -/
  | tooManyEpochs (c : Ctx) (epochs : Nat)
  /-- An LDS access landed outside the LDS the compiler declared. -/
  | outsideLds (site : String) (c : Ctx) (buf off bytes : Nat)
  deriving Repr, Inhabited

def RaceFinding.brief : RaceFinding → String
  | .runtime c e => s!"runtime {errBrief e} {ctxBrief c}"
  | .race wg s c w o ep b off wr =>
      s!"ldsRace wg=({wg.gx},{wg.gy},{wg.gz}) site={s} " ++
      s!"wi=({c.lx},{c.ly},{c.lz}) wave={w} other=wave{o} " ++
      s!"epoch={ep} lds={b} byte={off} " ++
      (if wr then "thisAccessWrites" else "theOtherAccessWrote")
  | .tooManyEpochs c n => s!"tooManyEpochs {ctxBrief c} epochs={n}"
  | .outsideLds s c b off by_ =>
      s!"outsideLds site={s} {ctxBrief c} lds={b} off={off} bytes={by_}"

def raceBriefOf : Option RaceFinding → String
  | none => "ok"
  | some f => f.brief

/-- Where each LDS buffer starts in one flat byte space, and how big the
    space is. Buffer `i` of the kernel starts at `starts[i]`. A buffer that
    is not LDS has start `0` and size `0`, and is never touched by an LDS
    event. -/
structure LdsMap where
  starts : Array Nat
  sizes  : Array Nat
  total  : Nat
  deriving Repr, Inhabited

/-- Lanes of one wavefront run in lockstep, so they are one unit here. -/
@[inline] def waveOf (l : Launch) (waveSize : Nat) (c : Ctx) : Nat :=
  let lin := c.lx + c.ly * l.blockX + c.lz * l.blockX * l.blockY
  if waveSize == 0 then lin else lin / waveSize

/-- The state of one workgroup's LDS bytes, one row per epoch.

    `owner` holds the last wavefront to touch a byte in an epoch, plus one;
    `0` means untouched. `wrote` records that some wavefront wrote it in that
    epoch. Together they catch any pair of accesses from two wavefronts where
    one writes, which is exactly the race this spec is about. -/
structure Shadow where
  owner : Array Nat
  wrote : Array Bool
  deriving Inhabited

def Shadow.empty (cells : Nat) : Shadow :=
  { owner := Array.replicate cells 0, wrote := Array.replicate cells false }

/-- Walk one work item's events, and fold them into the shadow.

    Returns the first finding, or the shadow to carry to the next work item.
-/
def scanWorkItem (k : Kernel) (m : LdsMap) (maxEpochs : Nat)
    (wg c : Ctx) (wave : Nat) (ev : Array Event) (sh0 : Shadow) :
    Except RaceFinding Shadow :=
  Id.run do
    let mut sh := sh0
    let mut epoch := 0
    for e in ev do
      if e.kind == .barrier then
        epoch := epoch + 1
        if epoch ≥ maxEpochs then
          return .error (.tooManyEpochs c epoch)
      else if e.kind.isLds then
        if e.buf ≥ m.sizes.size then
          return .error (.outsideLds (siteName k e.site) c e.buf
                          e.off.toNat e.bytes)
        let off := e.off.toNat
        if off + e.bytes > m.sizes[e.buf]! then
          return .error (.outsideLds (siteName k e.site) c e.buf off e.bytes)
        let base := m.starts[e.buf]! + off
        let w := e.kind.writes
        for d in [0:e.bytes] do
          let i := epoch * m.total + base + d
          let o := sh.owner[i]!
          if o != 0 && o != wave + 1 && (w || sh.wrote[i]!) then
            return .error (.race wg (siteName k e.site) c wave (o - 1)
                            epoch e.buf (off + d) w)
          sh := { owner := sh.owner.set! i (wave + 1),
                  wrote := if w then sh.wrote.set! i true else sh.wrote }
    return .ok sh

/-- Run every work item of every workgroup. Return the first race, if any. -/
def races (k : Kernel) (l : Launch) (m : LdsMap) (waveSize : Nat)
    (maxEpochs : Nat) (fuel : Nat) : Option RaceFinding :=
  Id.run do
    let cells := maxEpochs * m.total
    for gz in [0:l.gridZ] do
      for gy in [0:l.gridY] do
        for gx in [0:l.gridX] do
          let wg : Ctx := { gx := gx, gy := gy, gz := gz,
                            lx := 0, ly := 0, lz := 0 }
          let mut sh := Shadow.empty cells
          for lz in [0:l.blockZ] do
            for ly in [0:l.blockY] do
              for lx in [0:l.blockX] do
                let c : Ctx :=
                  { gx := gx, gy := gy, gz := gz, lx := lx, ly := ly, lz := lz }
                match run k c fuel with
                | .error e => return some (.runtime c e)
                | .ok ev =>
                  match scanWorkItem k m maxEpochs wg c
                          (waveOf l waveSize c) ev sh with
                  | .error f => return some f
                  | .ok sh' => sh := sh'
    return none

/-- PASS when no two wavefronts touch one LDS byte in one epoch with a
    write among them. -/
def ldsRaceFree (k : Kernel) (l : Launch) (m : LdsMap) (waveSize : Nat)
    (maxEpochs : Nat) (fuel : Nat) : Bool :=
  (races k l m waveSize maxEpochs fuel).isNone

end RKV
