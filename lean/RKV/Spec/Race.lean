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
  /-- Two lanes of one wavefront wrote one LDS byte in one instruction.
      Which lane wins is unspecified. Whether that matters depends on the
      values written, which this contract does not carry, so this is
      reported as undecided rather than as a fault. -/
  | laneConflict (wg : Ctx) (site : String) (c : Ctx) (other : Nat)
      (epoch : Nat) (buf off : Nat) (dep : LaneDep)
  /-- Two lanes of one wavefront write one byte at one instruction, and the
      values were compared and are different. Which lane wins is
      unspecified, so the byte's contents are unspecified. This one is a
      fault, not an open question. -/
  | laneDiffers (wg : Ctx) (site : String) (c : Ctx) (other : Nat)
      (epoch : Nat) (buf off : Nat) (mine theirs : BitVec 64)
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
  | .laneConflict wg s c o ep b off dep =>
      s!"laneConflict wg=({wg.gx},{wg.gy},{wg.gz}) site={s} " ++
      s!"wi=({c.lx},{c.ly},{c.lz}) other=item{o} " ++
      s!"epoch={ep} lds={b} byte={off} " ++
      s!"({dep.brief})"
  | .laneDiffers wg s c o ep b off mine theirs =>
      s!"laneDiffers wg=({wg.gx},{wg.gy},{wg.gz}) site={s} " ++
      s!"wi=({c.lx},{c.ly},{c.lz}) other=item{o} " ++
      s!"epoch={ep} lds={b} byte={off} " ++
      s!"stores {mine.toNat} where item{o} stored {theirs.toNat}"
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

/-! ## P0-6: two lanes of one wavefront writing one byte at one instruction

    Lanes of one wavefront run in lockstep, so a write by one lane at an
    instruction is visible to the others at the next one. Two lanes touching
    one byte at **different** instructions is therefore ordered by the
    hardware, and kernels rely on it. P0-4 says so and leaves it alone.

    What the hardware does not order is two lanes writing one byte in **one**
    instruction. One lane wins, and which one is unspecified.

    That is not always a fault. Every lane writing the same value to one
    address is a legal broadcast. Telling the two apart needs the value
    written, and the contract does not carry one: `ldsStore` has no value
    operand. So a finding here is reported as undecided, not as a fault. -/

/-- Per epoch and byte: the site of the last write, plus one, and the work
    item that made it, plus one, with its wavefront. -/
structure LaneShadow where
  site : Array Nat
  item : Array Nat
  wave : Array Nat
  /-- What the last lane stored, when the frontend could translate it.
      `none` means nothing was recorded, so a byte no lane has written
      never compares equal to one that has. The whole value is kept, buffer
      tag included: the same number in two different buffers is two
      different things. -/
  val  : Array (Option Val)
  deriving Inhabited

def LaneShadow.empty (cells : Nat) : LaneShadow :=
  { site := Array.replicate cells 0, item := Array.replicate cells 0,
    wave := Array.replicate cells 0,
    val  := Array.replicate cells none }

/-- Whether two stored bit patterns are the same number, read as a float
    of `w` bits. Lean's own `Float` and `Float32` decide it, so there is no
    second model of IEEE 754 here for the first one to disagree with.

    Equality is not the whole question. IEEE 754 says a `nan` is equal to
    nothing, itself included, and that is not what a reader of the byte
    sees: every reader of either payload sees a `nan`. So both-`nan`
    counts as the same number too.

    A width this function does not know falls back to comparing the bits,
    which is the stricter answer.

    Note what this does **not** claim. Two lanes that store `0.0` and
    `-0.0` to one byte leave the byte's contents unspecified, and a reader
    of the bytes rather than the float still sees a difference. That is
    why the verdict here is undecided and not a pass. -/
def fpSame (w : Nat) (a b : BitVec 64) : Bool :=
  if w == 32 then
    let x := Float32.ofBits a.toNat.toUInt32
    let y := Float32.ofBits b.toNat.toUInt32
    x == y || (x.isNaN && y.isNaN)
  else if w == 64 then
    let x := Float.ofBits a.toNat.toUInt64
    let y := Float.ofBits b.toNat.toUInt64
    x == y || (x.isNaN && y.isNaN)
  else a == b

/-- Walk one work item's writes and fold them into the lane shadow. -/
def scanLanes (k : Kernel) (m : LdsMap) (maxEpochs : Nat)
    (wg c : Ctx) (wave item : Nat) (ev : Array Event) (sh0 : LaneShadow) :
    Except RaceFinding LaneShadow :=
  Id.run do
    let mut sh := sh0
    let mut epoch := 0
    for e in ev do
      if e.kind == .barrier then
        epoch := epoch + 1
        if epoch ≥ maxEpochs then
          return .error (.tooManyEpochs c epoch)
      else if e.kind.isLds && e.kind.writes then
        if e.buf ≥ m.sizes.size then
          return .error (.outsideLds (siteName k e.site) c e.buf
                          e.off.toNat e.bytes)
        let off := e.off.toNat
        if off + e.bytes > m.sizes[e.buf]! then
          return .error (.outsideLds (siteName k e.site) c e.buf off e.bytes)
        let base := m.starts[e.buf]! + off
        for d in [0:e.bytes] do
          let i := epoch * m.total + base + d
          -- Same instruction, same wavefront, a different lane: the order
          -- of the two writes is not defined.
          -- Two lanes of one wavefront on one byte at one instruction.
          -- The hardware fixes no order between them, so this matters
          -- only when they store different things. When the frontend has
          -- proved the stored value reads no lane id, every lane stores
          -- the same thing and the byte holds it whichever lane wins: a
          -- legal broadcast, and nothing to report.
          if sh.site[i]! == e.site + 1 && sh.wave[i]! == wave + 1
              && sh.item[i]! != item + 1 then
            -- Two lanes of one wavefront on one byte at one instruction.
            -- Three answers, in order of how much is known.
            match e.val, sh.val[i]! with
            | some mine, some theirs =>
                -- Both values were translated, so they can be compared
                -- rather than guessed at. Equal is a broadcast and fine;
                -- different means the byte's contents are unspecified.
                if mine != theirs then
                  -- A float whose two patterns are the same number is the
                  -- third answer: the byte's contents are unspecified, and
                  -- every reader of the float still sees one value. That
                  -- is undecided, not a fault. The buffer tag has to match
                  -- as well, because the same number in two buffers is two
                  -- different things.
                  let w := fpWidthOf k e.site
                  if w != 0 && mine.buf == theirs.buf
                      && fpSame w mine.v theirs.v then
                    return .error (.laneConflict wg (siteName k e.site) c
                                    (sh.item[i]! - 1) epoch e.buf (off + d)
                                    (laneDepOf k e.site))
                  else
                    return .error (.laneDiffers wg (siteName k e.site) c
                                    (sh.item[i]! - 1) epoch e.buf (off + d)
                                    mine.v theirs.v)
            | _, _ =>
                -- At least one value is unknown. A store proved to read no
                -- lane id is still a broadcast: every lane stores one
                -- thing, whatever it is.
                if laneDepOf k e.site != .invariant then
                  return .error (.laneConflict wg (siteName k e.site) c
                                  (sh.item[i]! - 1) epoch e.buf (off + d)
                                  (laneDepOf k e.site))
          sh := { site := sh.site.set! i (e.site + 1),
                  item := sh.item.set! i (item + 1),
                  wave := sh.wave.set! i (wave + 1),
                  val  := sh.val.set! i e.val }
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

/-- Every work item of every workgroup, looking only for two lanes of one
    wavefront writing one byte at one instruction. -/
def laneConflicts (k : Kernel) (l : Launch) (m : LdsMap) (waveSize : Nat)
    (maxEpochs : Nat) (fuel : Nat) : Option RaceFinding :=
  Id.run do
    let cells := maxEpochs * m.total
    for gz in [0:l.gridZ] do
      for gy in [0:l.gridY] do
        for gx in [0:l.gridX] do
          let wg : Ctx := { gx := gx, gy := gy, gz := gz,
                            lx := 0, ly := 0, lz := 0 }
          let mut sh := LaneShadow.empty cells
          let mut item := 0
          for lz in [0:l.blockZ] do
            for ly in [0:l.blockY] do
              for lx in [0:l.blockX] do
                let c : Ctx :=
                  { gx := gx, gy := gy, gz := gz, lx := lx, ly := ly, lz := lz }
                match run k c fuel with
                | .error e => return some (.runtime c e)
                | .ok ev =>
                  match scanLanes k m maxEpochs wg c
                          (waveOf l waveSize c) item ev sh with
                  | .error f => return some f
                  | .ok sh' => sh := sh'
                item := item + 1
    return none

def laneWriteSafe (k : Kernel) (l : Launch) (m : LdsMap) (waveSize : Nat)
    (maxEpochs : Nat) (fuel : Nat) : Bool :=
  (laneConflicts k l m waveSize maxEpochs fuel).isNone

end RKV
