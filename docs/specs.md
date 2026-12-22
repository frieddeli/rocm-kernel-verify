# Specs

## P0-3: output coverage exactly once

**Claim.** For the launch and the argument values of the case file, every
element of the output region is written by exactly one (work item, store site)
pair, and no store lands outside the region.

**Inputs.** A launch geometry, a region (`buffer`, `base`, `elem_bytes`,
`count`), and the sliced store sites.

**Findings.**

| Finding | Meaning |
|---|---|
| `doubleWrite site ctx idx` | element `idx` was already written |
| `outOfRegion site ctx addr` | `addr` is before the region, or past its end |
| `misaligned site ctx addr` | `addr` is not a whole number of elements from `base` |
| `widthMismatch site bytes` | the store writes a different width than the element |
| `notWritten idx` | no store wrote element `idx` |

The check returns the **first** finding. A kernel with several bugs reports
one of them; fix it and run again.

**What a PASS means.** Only this: for these inputs, over the IR that this
compiler produced, the stores form a bijection onto the region. It says
nothing about other shapes, about numerics, or about the machine code below
the IR.

**Why the bijection matters.** In a split-K or stream-K GEMM, each partial
slice must own a disjoint part of the partial buffer, and the reduction must
see every slot filled. A double write silently loses a partial sum. An
unwritten slot silently reads whatever the allocator left behind. Both
produce wrong numbers with no crash, on some shapes only. Those bugs are
expensive to find by testing and cheap to find here.

## P0-1: global accesses in bounds

**Claim.** For the launch and the argument values of the case file, every
global load and every global store lies wholly inside the buffer it
addresses.

**Inputs.** A launch geometry, and a size in bytes for every pointer
argument, taken from `buffers` in the case file.

**Findings.**

| Finding | Meaning |
|---|---|
| `outside site c buf off size` | the access starts at or past the end of the buffer |
| `pastEnd site c buf off bytes size` | it starts inside but runs off the end |
| `wrapped site c buf off bytes` | the address arithmetic wrapped around 2^64 |
| `unsizedBuffer site c buf` | the kernel touched a buffer the case file did not size |
| `runtime c e` | the interpreter could not finish this work item |

**A note on AMD hardware.** `buffer_load` and `buffer_store` clamp against
`num_records` in the buffer resource descriptor, so some out-of-range
accesses return zero instead of faulting. `global_*` and `flat_*` do not
clamp. This spec works on LLVM IR, above the point where the compiler chooses
between them, so it reports both.

That is the right call. A clamped out-of-range read does not crash; it
silently returns the wrong data. Those are the expensive bugs.

**Loads and refusals.** A load whose address the slicer cannot model does not
block P0-3, which never looks at a load. It blocks P0-1 only, and P0-1 then
reports UNDECIDED while P0-3 still reports its own verdict.

**An unmodelled instruction is refused, never dropped.** Before a slice is
taken, a forward sweep reads every instruction of every live block and
refuses any opaque head not on the list of heads that cannot touch memory.
The sweep runs whether or not anything depends on the instruction.

This is not a precaution. P0-1 once reported PASS over a kernel whose only
out-of-bounds access was an `atomicrmw`: the instruction was opaque, which
the slicer refuses, but the refusal ran only on instructions the backward
slice reached, and the atomic's result was unused. The access left the
model and the remaining two loads were in bounds. A wrong PASS is the one
answer this tool must never give, and the direction of the default is what
prevents it: an opcode this model has never seen is refused, not assumed
harmless. See `examples/index-table`.

## P0-2: barriers agree across a workgroup

**Claim.** For the launch and the argument values of the case file, every
work item of every workgroup reaches the same barriers, in the same order.

**Why it matters.** `s_barrier` is a workgroup-wide rendezvous. If one work
item skips a barrier that another waits at, the workgroup hangs. The whole
dispatch then hangs, and the usual symptom is a watchdog reset with no useful
message.

**Findings.**

| Finding | Meaning |
|---|---|
| `countDiffers wg a na b nb` | two work items ran a different number of barriers |
| `orderDiffers wg a b i sa sb` | same count, but barrier `i` was at a different site |
| `runtime c e` | the interpreter could not finish this work item |

**What it replaces.** This is the AMD form of LKV's P0-2 (role trip-count
agreement) and P0-6 (named barriers convergent). AMD has one workgroup
barrier, not named barriers and producer roles, so one spec answers both
questions.

**Scope.** The spec compares the barrier trace of each work item against the
first work item of its workgroup. It says nothing about barriers across
workgroups, because there is no such rendezvous.

## P0-4: LDS accesses are ordered by a barrier

**Claim.** For the launch and the argument values of the case file, no two
wavefronts touch the same LDS byte between the same pair of barriers with a
write among them.

**The check.** Give every access an epoch: the number of barriers the work
item ran before it. Two accesses to one LDS byte, in one epoch, from two
different wavefronts, race when at least one of them writes.

**Inputs.** A launch geometry, a `wave_size`, and `max_epochs`, which is how
many barriers one work item may run. The LDS sizes come from the IR, because
the compiler states them; a case file never has to.

**Findings.**

| Finding | Meaning |
|---|---|
| `race wg site c wave other epoch buf off isWrite` | two wavefronts, one byte, one epoch, one write |
| `outsideLds site c buf off bytes` | the access left the LDS the compiler declared |
| `tooManyEpochs c epochs` | the kernel ran more barriers than `max_epochs` allows |
| `runtime c e` | the interpreter could not finish this work item |

**Why wavefronts and not work items.** Lanes of one wavefront run in
lockstep, so a write by one lane is visible to the others at the next
instruction, with no barrier. Kernels rely on that. Counting at wavefront
granularity therefore matches the hardware, and it does not bury a correct
kernel in findings.

**The limit that comes with it.** This spec says nothing about two lanes of
one wavefront. The hardware orders those accesses, but the compiler still has
to be told not to reorder them itself, with
`__builtin_amdgcn_wave_barrier()` or a volatile access. Set `wave_size` to 1
to check at work-item granularity instead, and expect findings on code that
is correct on real hardware.

**It leans on P0-2.** An epoch is a count of barriers, so two work items share
an epoch only if they ran the same barriers. If they did not, the workgroup
hangs, and any verdict about its LDS is beside the point. Ask for P0-2
alongside P0-4, as every example here does. A PASS from P0-4 alone, on a
kernel whose barriers diverge, says less than it appears to.

**Cost.** The spec runs every work item of every workgroup and touches every
byte of every LDS access. On the 128x128x256 split-K example, that is about
two minutes.

## P0-5: every use is covered by an `s_waitcnt`

**Claim.** No register is read before a wait covers the memory operation
that fills it, on any path through the kernel.

**Inputs.** The kernel's **ISA**, not its LLVM IR. Nothing else: no launch,
no argument values, no buffer sizes.

**Findings.**

| Finding | Meaning |
|---|---|
| `uncoveredUse site reg counters` | `reg` is read while a load may still be in flight to it |
| `notSettled rounds` | the fixpoint did not settle in `fuel` rounds; `UNDECIDED`, never `FAIL` |
| `badBlock n` | a block names a successor the graph does not hold |

### Why this spec reads a different file

`s_waitcnt` is **not in the LLVM IR**. The backend inserts it, in the
`SIInsertWaitcnts` pass, long after the point the other four specs read. At
`--cuda-device-only -S -emit-llvm` there is nothing to check.

So this spec reads the assembly the same compiler emits one stage later,
from the same command with `-emit-llvm` dropped. The case file names it in
its `isa` field. `examples/waitcnt-bug` shows why this is not optional: a
kernel whose LLVM IR is byte for byte correct, and whose assembly reads a
register one operation too early. The four IR specs all pass it. P0-5 fails
it.

### This is the only spec that is not per-input

The other four answer a question about one launch with one set of argument
values. This one is a property of the code: it holds for every launch, every
work item and every argument, because the wait counters do not depend on
data. It is the strongest result the tool produces, and the cheapest: about
two seconds on the split-K kernel, against two minutes for P0-4.

### The model

A memory operation issues and completes later. Nothing stalls the
instruction that reads its destination; `s_waitcnt` is the only thing that
makes the wait happen. Read too early and the kernel gets whatever was in
the register before, with no fault and no warning.

`s_waitcnt vmcnt(N)` blocks until at most N vector-memory operations are
outstanding. They retire in the order they were issued, so every operation
but the newest N has landed. A register filled by a load is therefore safe
once a wait names a count no larger than the number of operations issued
after that load. The analysis tracks exactly that number per register, and
the same for `lgkmcnt`.

Three points where the model is deliberately strict:

- **Writing a pending register counts as a use.** Overwriting a register
  that an outstanding load will later land in loses the write. It needs the
  same wait, so every register an instruction names is treated as read.
- **Mixed `lgkmcnt` classes make a non-zero wait say nothing.** LDS and
  scalar-memory operations may return out of order with respect to each
  other, so only `lgkmcnt(0)` orders them. If an operation of a different
  class was issued after a pending load, nothing short of `lgkmcnt(0)`
  clears it.
- **A merge takes the stricter path.** A register is covered only if it is
  covered on every path that reaches the use, so a wait on one arm of a
  branch does not excuse the other.
- **Two queues writing one register need a wait.** A load landing where
  another load is still on its way, from the other counter or from a
  different `lgkm` class, leaves either result behind. Two loads in the
  *same* queue are fine, because they retire in order.

`flat_*` operations count on both counters, and need both waited. That
reading is strict for a reason the assembly cannot settle; see below.

### Two counter families

Which counter a store sits in depends on the target, and it decides
verdicts.

| Family | Targets | Loads | Stores | LDS | Scalar |
|---|---|---|---|---|---|
| gfx9 | gfx900 to gfx95x, Vega and CDNA | `vmcnt` | `vmcnt` | `lgkmcnt` | `lgkmcnt` |
| gfx10 | gfx10xx, gfx11xx, RDNA1 to RDNA3 | `vmcnt` | `vscnt` | `lgkmcnt` | `lgkmcnt` |
| gfx12 | gfx12xx, RDNA4 | `s_wait_loadcnt` | `s_wait_storecnt` | `s_wait_dscnt` | `s_wait_kmcnt` |

Settled by compiling one kernel for each target and reading what the
compiler emits. A fence between two stores gives `s_waitcnt vmcnt(0)` on
gfx906, `s_waitcnt_vscnt null, 0x0` on gfx1030 and gfx1100, and
`s_wait_storecnt 0x0` on gfx1200.

**The family is decided from the target's prefix, and that rule is
measured.** A chip nobody compiled would still be given a model, so the rule
was checked against twelve targets with one fence kernel:

| Family | Targets compiled | What they inserted |
|---|---|---|
| gfx9 | gfx906, gfx908, gfx90a, gfx942, gfx950 | `s_waitcnt lgkmcnt(0)` |
| gfx10 | gfx1010, gfx1030, gfx1100, gfx1101, gfx1151 | that, and `s_waitcnt_vscnt null, 0x0` |
| gfx12 | gfx1200, gfx1201 | `s_wait_kmcnt 0x0` and `s_wait_storecnt 0x0` |

Every target inside a family produced identical waits, and no target crossed
a family boundary. So gfx950, the newest CDNA part, and gfx1151 are covered
by evidence rather than by a prefix that happens to match. A target outside
the three prefixes is refused, including gfx8 and anything at gfx13 or
beyond, rather than read with the wrong counter model. The suite holds the
table and asserts both halves: each measured target maps to its family, and
an unknown target still refuses.

Two things change on gfx12, and the second matters more than the first. The
counters are renamed and each gets its own opcode, with its count in hex.
And the shared `lgkmcnt` is **split**: LDS and scalar memory no longer share
a queue. On gfx9 one `lgkmcnt(0)` covered both; on gfx12 `s_wait_dscnt 0x0`
says nothing about a pending `s_load`. Carrying the old shared counter
forward would report a use as covered when nothing had waited for it.

The split also removes a complication. A shared counter needs class
tracking, because two operations of different classes may retire out of
order, so only `lgkmcnt(0)` orders them. Separate counters always retire in
order, so on gfx12 a non-zero wait is exact and no class is tracked.

`s_wait_alu` appears throughout gfx12 output. It waits on a register
dependency inside the ALU, not on a memory counter, so it is accounted for
and otherwise ignored. Any other `s_wait_*` form, such as a combined
`s_wait_loadcnt_dscnt`, is refused rather than read as nothing.

### A `flat_*` operation, and what the assembly does not say

`flat_*` operations count on both counters here, and need both waited.
That reading is **strict**, and it is worth being exact about why.

LLVM does not prove a flat address avoids LDS. It reads the address space
recorded on each memory operand: a `LOCAL` or `FLAT` operand sends
`LDS_ACCESS` as well as the memory event, and a `GLOBAL` one does not. So
a flat operation on a global pointer counts on the memory counter alone,
and a flat operation on a generic pointer counts on two.

**An assembly file does not carry that address space.** The operand's
address space is a fact of the compiler's own data structures, and nothing
in `flat_load_dword v5, v[0:1]` says which it was. P0-5 reads assembly, so
it cannot tell the two apart.

Counting on both is the strict reading of that unknown, and strictness
here is safe in the one direction that matters: more counters pending
makes a PASS *harder* to earn, never easier. A wrong PASS is the one
answer this tool must never give, and this reading cannot produce one. It
could in principle produce a wrong FAIL, on a kernel whose flat operation
was on a global pointer and which therefore waited on one counter only.

**On gfx12 it is refused instead.** There the counters are split four
ways, so the strict reading would have to name which two, and the pair
depends on the same address space the assembly does not carry: a load
takes `loadcnt` plus `dscnt`, a store `storecnt` plus `dscnt`. Refusing
says that plainly rather than picking a pair.

**No kernel in this repository emits a flat memory operation at all.** The
only `flat_` matches in its fixtures and examples are the `flat_scratch`
register and `flat_workgroup_size` metadata. So the accepting path on
gfx9 and gfx10 is strict, sound in the direction that matters, and
unexercised; a compiled kernel that uses one would be the thing to check
it against, and this repository has none.

Nothing in this model ever waits on the store counter, because a store fills
no register. The counter is kept apart only so that a store does not advance
`vmcnt` on a target where it does not.

That is not a detail. `tests/fixtures/store_counter_gfx9.s` and
`store_counter_gfx10.s` hold the same four instructions under two target
headers:

```
global_load_dword  v5, v[0:1], off
global_store_dword v[2:3], v6, off
s_waitcnt vmcnt(1)
v_add_f32_e32      v7, 1.0, v5
```

On gfx9 the store is in `vmcnt` too, so two operations are outstanding and
`vmcnt(1)` retires the older one. The load has landed: **PASS**. On gfx11
the store is in `vscnt`, so the load is alone in `vmcnt` and `vmcnt(1)`
permits it to remain outstanding. The read is too early: **FAIL**.

So the frontend reads the `.amdgcn_target` directive and refuses any target
whose scheme it does not hold, and refuses a file that states no target at
all. The result is `UNDECIDED`. A wrong PASS is the one answer this tool
must never give.

**Not modelled: `expcnt`.** That counter orders a *source* register against
reuse, which is a write-after-read hazard rather than the read-after-write
one this spec asks about.

This is a deliberate exclusion, not an oversight, and what the tool does
about it is settled rather than left open.

**A wait naming `expcnt` alone is refused.** The kernel gets no verdict:

```
verdict  : UNDECIDED
  p0_5  UNDECIDED P0-5 every use is covered by an s_waitcnt
        - the ISA parser refused: s_waitcnt on expcnt alone, which this
          model does not cover
```

**And it cannot arise in a kernel this tool accepts.** That was first an
observation: six kernels written to force such a wait, compiled for four
architectures, emitted none, and no checked-in ISA has one. The reason is
now read from the compiler rather than counted, and it is stronger than
the observation.

LLVM decides the counter in `SIInsertWaitcnts.cpp`. Four paths reach
`EXP_CNT`, and a HIP compute kernel takes none of them:

| Path | Event | Reaches a compute kernel? |
|---|---|---|
| A buffer or image store (`MUBUF`, `MIMG`) | `VMW_GPR_LOCK` | Only before Sea Islands |
| An export | `EXP_GPR_LOCK` | Graphics only |
| A GDS operation, or `ds_*` with the `gds` modifier | `GDS_GPR_LOCK` | Not emitted from HIP |
| `LDSDIR` | `EXP_LDS_ACCESS` | Graphics only, and a read |

The first row is the one that looks like it should apply, and does not.
The store path is guarded by `vmemWriteNeedsExpWaitcnt()`, which is
`getGeneration() < SEA_ISLANDS`: true for Southern Islands alone, and
false for gfx9, gfx10, gfx11 and gfx12. Every target this tool holds a
scheme for answers false.

A plain `global_store_dword` does not reach that path at all. It is a
`FLAT` instruction, and the `FLAT` branch is taken first; it sends
`VMEM_ACCESS` or `VMEM_WRITE_ACCESS`, which are `vmcnt` and `vscnt`. A
plain `ds_write` sends `LDS_ACCESS`, which is `lgkmcnt`.

That leaves GDS, and a GDS kernel was compiled to see what it does. The
GWS builtins are GDS operations the compiler tracks, and it does insert
`expcnt` waits for them:

```
	s_waitcnt vmcnt(0) expcnt(0) lgkmcnt(0)
	ds_gws_init v0 gds
	s_waitcnt vmcnt(0) expcnt(0) lgkmcnt(0)
	ds_gws_barrier v0 gds
```

Every such wait names `vmcnt` and `lgkmcnt` too. **None names `expcnt`
alone**, which is the only shape this frontend refuses. So the frontend
reads a real GDS kernel with no refusal at all, and P0-5 decides it:
`tests/fixtures/gds_waits.s` is that kernel, compiled for gfx906, and it
passes. The same source compiles with the same waits for gfx1030 and
gfx1100. For gfx1200 it does not compile at all — `ds_gws_barrier` needs
target feature `gws`, which gfx12 does not have.

So the model is not missing a wait it cannot read. What is missing is a
model of the hazard `expcnt` guards: a write to a register that a GDS
operation or an export must still read. That is a write-after-read
question rather than the read-after-write one this spec asks, so it would
be a spec of its own, and it would need assembly where the compiler got it
wrong to be worth checking against.

Refusing is the point. The model has no counter for `expcnt`, so reading
such a wait would record a step that waits for nothing, and nothing in the
WIR would distinguish that from a real wait. A wait that *also* names
`vmcnt` or `lgkmcnt` is read for those, and dropping the `expcnt` part loses
nothing, because it orders a hazard this spec does not ask about.

**The case does not arise in compiler output.** Six kernels written to force
such a wait — a store with its data register immediately overwritten, a
store-and-recompute loop, an LDS write with the data register reused, eight
stores in flight under register pressure, volatile stores, and a `float4`
store with its registers overwritten — compiled at `-O2` for gfx906,
gfx1030, gfx1100 and gfx1200, emitted **no `expcnt` wait at all**. Twelve
compiles in all. Neither does any checked-in ISA, which the suite asserts.

The counter matters for exports, which a graphics shader emits and a compute
kernel does not, and for hand-written assembly. With nothing correct to
check a model against, a model here would be a guess, and a guess in this
spec is a wrong verdict in one direction or the other. A refusal is not.

**What a PASS means.** For this assembly, no path reads a register before a
wait covers it. It says nothing about the four questions the IR specs ask,
and nothing about assembly this compiler did not produce.

### What is proved by hand

The analysis itself is decided per kernel by `native_decide`. The properties
it rests on are not: they are proved in the Lean kernel, in
`lean/RKV/WirProofs.lean`, and `rkv.py audit` checks that they add no axiom
beyond Lean's own three.

| Theorem | What it rules out |
|---|---|
| `mergeReg_isClear` | a merge calling a register clear that one path leaves pending |
| `mergeReg_pending` | the same fact stated the other way round |
| `mergeReg_wf` | a merged count outside the lattice, which would void the above |
| `waitReg_isClear` | a wait making a register pending |
| `waitReg_wf` | a waited count outside the lattice |
| `bumpReg_isClear` | an issued operation disturbing an unrelated register |
| `bumpReg_wf` | a bumped count running past `clear` by counting |

`mergeReg_isClear` is the load-bearing one. "Covered on every path" is the
whole reading of the analysis, and it is correct only if the merge keeps a
register pending whenever either path has it pending.

### Fuel

The analysis iterates the block graph until nothing changes. `spec.p0_5.fuel`
caps the rounds, and defaults to 200. A kernel whose hazard crosses a back
edge needs at least two, because the pending state has to travel the back
edge before the use at the top of the body looks wrong.

Running out of rounds is `UNDECIDED`, never `FAIL`. The graph and the
lattice are both finite, so a fixpoint that does not settle needs more
rounds; it does not mean the kernel is wrong. `tests/fixtures/loop_carried.s`
is the case: one round reports `UNDECIDED`, two report the hazard.

### Where the hazard is real

`SIInsertWaitcnts` gets wait counts right, so a compiled kernel normally
passes. The spec earns its keep in three places:

- hand-written assembly;
- inline `asm` in HIP, where the programmer owns the wait;
- a compiler or backend patch under test.

Point `isa` at any `.s` file for the named kernel. The tool does not care
where it came from.

## P0-6: no two lanes write one LDS byte at one instruction

Opt-in. A case file asks for `p0_6`.

### The gap it fills

P0-4 asks whether two **wavefronts** touch one LDS byte in one epoch with a
write among them, and treats a wavefront as one unit. That is right: lanes
of one wavefront run in lockstep, so a write by one lane at an instruction
reaches the others at the next instruction with no barrier, and kernels rely
on it.

What that leaves out is two lanes writing one byte **inside one
instruction**. The hardware fixes no order there. One lane wins and which
one is unspecified.

### The check

Walk every work item's events. Per epoch and LDS byte, remember the site of
the last write and the work item that made it. Report a conflict when a
write finds that byte already written in this epoch, at the same site, by a
different work item of the same wavefront.

| Case | Verdict | Why |
|---|---|---|
| different site | pass | lockstep orders the instructions |
| different wavefront | pass | that is P0-4's question, not this one |
| same work item | pass | one lane writing twice is ordered |
| same site, same wavefront, two lanes | see below | no order is defined |

The last row is the one this spec exists for, and what happens next depends
on what is known about the value each lane stores.

**Findings.**

| Finding | Meaning |
|---|---|
| `laneDiffers ... stores m where itemN stored n` | the two values were compared and differ; the byte's contents are unspecified, and this is a `FAIL` |
| `laneConflict ... (dep)` | the values could not be compared and the store is not known to read no lane id; `UNDECIDED`, never `FAIL` |

### What the report adds

The brief says whether the stored value reads a lane id, which the frontend
answers by walking the same def-use graph it walks to decide what moves an
address. The walk goes through instructions the slicer cannot translate,
because the question is about the graph rather than about the instruction:
`uitofp i32 %tx to float` cannot be translated and carries the lane id
straight through.

P0-6 decides such a site from what is known about the stored value, and it
takes the two in order of strength.

**The values themselves, when the frontend could translate them.** Two lanes
are then compared rather than guessed at. Equal is a broadcast and passes.
Different means the byte's contents are unspecified, and that is a FAIL with
both values in the brief. This is the only place in the tool where a lane
conflict becomes a fault.

**Their dependence otherwise.** A value that reads no lane id is the same in
every lane whatever it is, so the site passes. A value that reads one
settles nothing, and the site stays UNDECIDED with the dependence in its
brief.

The order matters, because dependence over-approximates difference.
`t / 1000` reads the lane id and is 0 for every lane of a 64-lane
wavefront. `examples/lane-conflict/lane_fold.hip` is exactly that kernel,
and the compiler folds it to `icmp ugt` plus `zext`, which the slicer
translates: the values are compared, found equal, and the site passes.
Judging it on its dependence would have called a correct kernel a fault.

So the kernels in `examples/lane-conflict` divide like this:

| Kernel | Stores to one byte | Verdict | Decided by |
|---|---|---|---|
| `lane_ok` | no, a byte each | PASS | no conflict to judge |
| `lane_same` | `n` | PASS | values compared, equal |
| `lane_fold` | `t / 1000` | PASS | values compared, equal |
| `lane_uniform` | `(float)n` | PASS | reads no lane id |
| `lane_int` | `t` | FAIL | values compared, differ |
| `lane_conflict` | `(float)t` | UNDECIDED | neither answer available |

What counts as lane-invariant is narrow on purpose. The walk goes through
conversions, which are plain functions of their operands, and stops at
anything else. Arithmetic is left out: `fadd` is a function of its operands
under the default floating-point environment, and nothing here has checked
these kernels are compiled under one, so it is not assumed.

A stored value the slicer cannot translate is left out rather than refused.
Only P0-6 reads one, and it treats an absent value as unknown, so a float
store does not cost a kernel its other five verdicts.

Two compiles bounded the case:

- A constant broadcast does not survive `-O2`. The optimiser forwards the
  constant and deletes the shared array, so the textbook legal broadcast
  never reaches the IR.
- A uniform write does survive when the read is at a lane-varying index.
  Its value goes through `sitofp`, which the slicer cannot translate and
  which is still a function of its operand, so that one is proved and
  passes.

### Why UNDECIDED and never FAIL

Every lane writing the **same** value to one address is a legal broadcast.
Separating that from a real conflict needs the value written, and the
contract carries none: `ldsStore` has a site, a pointer and a width, and no
value operand, so the event record is `(kind, site, buf, off, bytes)`.

A FAIL would blame correct kernels; a PASS would hide broken ones. So P0-6
says where the conflict is, says it cannot decide, and leaves the judgement
to a person. Extending the contract to carry stored values would make a
verdict possible, and that is the work this spec is waiting on.

### Why it is not folded into P0-4

P0-4 means "no race between wavefronts", and people rely on that reading.
Reporting lane conflicts under it would turn a correct broadcasting kernel
into UNDECIDED and take meaning away from a verdict that already works.

`examples/lane-conflict` holds two kernels one line apart: P0-4 passes both,
and P0-6 separates them.

### A float is not its bits

Two lanes writing one byte at one instruction with different values leave
the byte's contents unspecified. For an integer that is a fault: every
reader of the byte sees the difference as a difference in the number.

A float is not so simple. `0.0` and `-0.0` have different bits and are the
same number. Two `nan` payloads have different bits and both read as
`nan`. A reader of the float sees one value; a reader of the bytes does
not. Calling that a fault says more than is true, and calling it a pass
says more than is true as well.

The contract carries the stored value's float width per site, read off the
IR, and 0 where the site stores no float. P0-6 reports undecided rather
than a fault when two patterns are one number. A site the frontend said
nothing about reads as 0, which keeps the stricter answer.

Lean's own `Float` and `Float32` decide what "one number" means, so there
is no second model of IEEE 754 here for the first one to disagree with.
Equality alone is not the test: IEEE 754 says a `nan` equals nothing,
itself included, which is not what a reader of the byte sees. Both-`nan`
counts as one number too.

The float decision runs in the evaluator, never in the Lean kernel, so it
changes nothing about which theorems are hand-written. A wrong width
cannot turn a fault into a pass: marking a site as a float only moves a
fault to undecided, and undecided is not a pass.

### A store's own type is not enough

A compiled kernel showed why. The value is built as a bit pattern and
bitcast, and the compiler folds the bitcast away:

```cpp
const unsigned bits = ((unsigned)(t & 1)) << 31;
s[0] = __uint_as_float(bits);          // __shared__ float s[1]
```

```llvm
@..s.0 = internal ... addrspace(3) global float undef
  %3 = shl i32 %2, 31
  store i32 %3, ptr addrspace(3) @..s.0, align 4
  %4 = load float, ptr addrspace(3) @..s.0, align 4
```

The store says integer. The buffer, and the load, say float. So the width
is read from the **buffer's element type** when a store writes an integer
of the same width: the bytes hold a float whatever the store called it.

That cannot produce a wrong PASS, for the same reason as above. A program
that deliberately stored integers into a float buffer and read them back
as integers would get undecided where a fault was meant, which is the
honest ask: read the site and decide.
`examples/lane-conflict/lane_int` keeps the other side honest, with a
`[64 x i32]` buffer whose conflict is still a fault.

`examples/lane-float` holds the two compiled kernels this was measured on.

## P0-7: in bounds for every work item of one launch

Opt-in. A case file asks for `p0_7`.

### The gap it fills

P0-1 runs the kernel for one work item at a time and checks each access it
makes. That decides a launch of 64 work items by walking 64 of them. It is
exact, and it is a statement about the work items it walked.

P0-7 does not run the kernel. It checks a **certificate**: an interval per
register per block, a buffer per pointer register, and the guards each
branch proves. `rangeSoundAt` is hand-written and proved, and it turns a
certificate that checks into the claim that **every** work item the launch
admits stays inside a buffer, whether 64 or 64 million.

### The check

`frontend/range_cert.py` walks the blocks forward to a fixpoint and
proposes a certificate. Lean then decides whether it holds, by evaluating
`checkKernelAt`. The division matters: the emitter only proposes, so a
mistake in it cannot become a wrong PASS.

A guard is read out of the IR, not assumed. A branch on `i < n` refines
the claim for `i` on the taken edge only, and a conjunction that clang
turned into `sel(a, b, 0)` is followed back to both comparisons. The limit
may be a register, which is what a kernel really compares against, and
then the certificate must bound that register above by the limit.
Bounding it above is enough: `a < v` with `v ≤ lim` gives `a < lim`, which
`guard_bound_le` proves. Pinning it to one value would refuse a limit like
`smin K _`, which the walk bounds at `K` without knowing which operand
wins.

### One environment per edge

A block's environment has to cover every pass through it. For a loop that
includes the pass that leaves, so a counter's claim must allow its last
value.

The check used to read every phi arm in that environment, whichever edge
the arm arrived on. A counter that grows was then unbounded by
construction: the back arm is `counter + 256` against a claim for
`counter`, and widening the claim widens the arm with it, so no
certificate could satisfy the check however it was written.

`edgeEnv` names what each edge delivers instead:

- the edge out of a branch whose guards the block proves delivers the
  refinement, because any value taking that edge passed the test;
- every other edge delivers the target's own claim;
- a branch whose two edges lead to one block delivers the target's own
  claim as well, because control can arrive either way and only one way
  proves the guard.

`checkPhiAt` reads each arm through it, and `edgeEnv_subset` shows every
edge still delivers at least the target's claim, so nothing the old check
accepted is now refused.

### Reading a block's steps again

A guard bounds the register its comparison names, and nothing else. The
value an edge really carries is often computed *from* that register, so
the refinement alone leaves it at the block's own claim.

`reDerive` reads the block's steps again under the refinement. Each step
narrows its destination to the transfer function of its operands, met
with the claim already there, so an edge can only narrow what the block
claims and never widen it.

`reReadable` is the side condition that makes re-reading sound:

- no later step may overwrite what an earlier one read;
- no later step may overwrite what an earlier one wrote;
- no step may read the register it writes.

Static single assignment makes all three true of compiled IR, and the
check asks rather than assuming. `evalOp_congr` is what the condition
buys: an operation depends only on the registers it names, so one whose
operands are unchanged may be evaluated at the end of the block instead
of where it ran.

On a loop with the counter running 0, 256, ... while `counter < 1792`:

| | claim |
|---|---|
| the block, which must cover the pass that leaves | counter 2047, next 2303 |
| the back edge, which carries the guard | counter 1791, next 2047 |

The address takes `counter >>> 5` times four bytes, which is 252, and the
check says the load is inside a 256-byte buffer. Four bytes short it is
refused, and without the guard it is refused.
`lean/RKV/Examples/LoopCarried.lean` evaluates all of it.

### What a false means

**A `false` is never a counterexample.** It says the analysis could not
bound every access, which is a statement about the analysis. A kernel
P0-7 cannot bound may be perfectly correct. The verdict is UNDECIDED, and
P0-1 is the spec that runs the kernel and returns a real counterexample.

| Case | Verdict | Why |
|---|---|---|
| every access bounded | PASS | holds for every work item the launch admits |
| an address the intervals cannot bound | UNDECIDED | the analysis declined |
| a guard the checker cannot read | UNDECIDED | refused, not assumed |
| a value loaded from memory in an address | UNDECIDED | an interval cannot carry it |
| the case file omits a buffer size or an argument value | UNDECIDED | nothing to check against |

### The scope, which is every launch the case file declares

A certificate is built per launch: that grid, that block, those argument
values. A case file with a `family` block declares several, and each gets
its own certificate, its own guards and its own kernel with that member's
values. A member the analysis cannot bound declines the whole spec and
names it, because a verdict over a declared set means every member of it.

Nothing is claimed for a launch outside the set. That is the same
boundary every other spec has, and the report states it in those words.

Because P0-7 covers the set P0-1 covers, the two agree. On the family
pair:

| | P0-1 | P0-7 |
|---|---|---|
| `fill_ok`, `i < n` | PASS, 7 launches | PASS, 7 launches |
| `fill_bug`, `i <= n` | FAIL at n=1 | UNDECIDED at n=1 |

Both point at the same launch and the same store. `fill_bug` is bounded
only at `n = 64` and `n = 128`, the exact multiples of the block size
where the index never reaches the limit and the bug is invisible.

### What it does not cover

An address built from a value loaded out of memory. An interval claim
cannot carry what a load returned, so those accesses read as UNDECIDED.

A loop-carried address is bounded, as long as the guard that bounds the
counter is one the block proves: see "One environment per edge" and
"Reading a block's steps again" above.

An address whose alignment keeps it in bounds is bounded too: see "What a
value is a multiple of" below.


### What a value is a multiple of

An interval says how large a value can be and nothing about its shape.
For most arithmetic that is enough. For an `or` it is not.

Split-K has one LDS read whose address is
`(lx >>> 2 &&& 252) <<< 7 ||| 384`. Call the left operand `a`, bounded at
8064. Then `8063 ||| 384` is `8191`, so 8191 is the exact bound for an
unconstrained `a <= 8064`, and no sharpening of `ivOr` can do better.
The bound only improves if something rules 8063 out, and what rules it
out is that `a` is a multiple of 128.

`AlignEnv` carries that, one claim per register: `al.at i = k` says the
register holds a multiple of `2 ^ k`. It sits beside `Env` as `BufEnv`
does, so no theorem about an interval changes meaning. `alignOf` says
what a step's result is provably a multiple of, and `ivRound` rounds the
bound down to such a multiple.

Two operations are read, and each is a theorem:

| | claim | proved by |
|---|---|---|
| `a <<< k` | a multiple of `2 ^ k`, whatever `a` is | `shl_mod` |
| `a ||| b` | a multiple of what both are | `or_mod` |

Everything else claims `2 ^ 0`, which every value satisfies, so the
default costs nothing and risks nothing.

A claim has to be earned in three places, and each is a check:

- a step's, by the operation that writes it (`al.at dst ≤ alignOf al op`);
- a phi's, by every arm that reaches it (`checkPhiAlign`);
- a starting value's, before anything runs (`checkInit`).

`AlignEnv.holds` is then an invariant of the whole run, carried beside
`Env.holds` and `BufEnv.holds`.

`ivAnd` is sharpened without any of this. When the second operand is one
value it is a mask, and the bits it clears are bits the result cannot
carry, so the bound rounds down by the mask's own low zero bits.
`lx >>> 2 &&& 252` bounds at 60 rather than 63.

Put together:

| register | claim |
|---|---|
| `lx` | 255 |
| `>>> 2` | 63 |
| `&&& 252` | 60 |
| `<<< 7` | 7680, a multiple of 128 |
| `||| 384` | 8064, still a multiple of 128 |

and the read lands inside its 8192-byte tile.

## Bounds that move with an argument

Every bound in `RKV.Spec.Range` is a number. That is what settles one
launch, and a list of them: the grid, the block and the argument values
are all fixed before the certificate is built.

A **range** of launches is different. `fill_ok` writes `n` elements into
a buffer of `n` elements, so over a range the address and the buffer both
grow and no constant separates them. The claim that holds is relational:
the address stays under `4 * n`, whatever `n` is.

`RKV.Spec.Linear` bounds a register by a linear form in the launch's
scalar arguments. Comparing two such bounds needs no argument values:

```
accessFits (4n - 4) 4 (4n)  =  true     -- fill_ok,  i < n
accessFits (4n)     4 (4n)  =  false    -- fill_bug, i <= n
```

`accessFits_sound` turns the first into a statement about every `n` at
once, which is the statement `Range` cannot make.

The comparison is sound but **not complete**. `LinB.le` says yes only
when it can read the inequality term by term, so it declines `2n ≤ n * n`
and `n + 100 ≤ 2n`, both of which are true for large `n`. Declining costs
a verdict, never a wrong verdict.

### From the guard to the buffer

The reasoning that reaches those bounds is proved as well. Three steps:

1. `guard_refines` reads a guard against an argument. The kernel compared
   the index with a register pinned to argument `n`, and the branch was
   taken, so the index is at most `n - 1`.
2. `gepBound_sound` scales that claim to bytes. An index bounded by `hi`
   at an element size of `scale` reaches at most `hi * scale + off`.
3. `accessFits` compares the result with the buffer.

`guardedAccessFits` runs all three, and `guardedAccessFits_sound`
concludes that the access stays inside the buffer, with the argument, the
register file and the index all left as variables:

```
guardedAccessFits 0 4 0 4 (4n)  =  true   -- i < n, 4-byte store
guardedAccessFits 0 8 0 8 (4n)  =  false  -- 8-byte elements
guardedAccessFits 0 4 4 4 (4n)  =  false  -- one element of slack
guardedAccessFits 0 4 0 8 (4n)  =  false  -- wide access, narrow stride
```

## P0-8: in bounds for every launch in a range

A case file asks for this with a `range` beside its family's `values`:

```json
"family": {
  "vary": "n",
  "values": [1, 63, 64, 65, 127, 128, 129],
  "range": [1, 100000],
  "buffers": { "out": "bytes_for(n, 4)" }
}
```

`values` is what P0-7 enumerates. `range` is what P0-8 answers in **one**
statement. The verdict is not a list of verdicts, so nothing grows with
the range's size: `[1, 100000]` costs what `[1, 10]` costs.

### What it reads

`frontend/range_family.py` reads five things off the kernel:

1. which register holds the varied argument,
2. the guard that compares an index against it,
3. the element size the index is scaled by,
4. the width of the access, and
5. the buffer's size as a linear form, from `bytes_for(n, k)`.

Two guard shapes are read, because a compiler writes both. `icmp slt i,
n` taken is `i < n`. `icmp sgt i, n` **not** taken is `i <= n`, which is
how `if (i <= n)` compiles: the comparison is inverted and the body sits
on the `else` edge. Reading the second matters. Without it a kernel
written with `<=` would be declined for its shape, and the point is to
refuse it on the arithmetic.

### What a verdict means

On the repository's own pair, with `n` from 1 to 100000:

| kernel | guard | P0-8 |
|---|---|---|
| `fill_ok` | `i < n` | PASS |
| `fill_bug` | `i <= n` | UNDECIDED |

The whole difference is one term. A strict guard bounds the index at
`n - 1`, so the access reaches `(n-1) * 4 + 4 = 4n`, which the `4n`
buffer holds. A guard that is not strict bounds it at `n`, so the access
reaches `4n + 4`, which it does not.

A false is the analysis declining, never a counterexample. The emitted
theorem is conditional on the comparison, so the module compiles either
way and a kernel this check cannot bound is reported as undecided.

### What it does not cover

* Only one varied argument. A kernel bounded by two of them is declined.
* Only a guard against an argument. A kernel bounded some other way, such
  as by a loop's trip count, is declined.
* No LDS. A launch sizes LDS, not an argument, so a range says nothing
  about it and a kernel that uses it is declined.
* Nothing outside the range, and nothing about any other argument.

### Where the proof is

`RKV/Spec/Linear.lean`. `guardedAccessFits_sound` and
`guardedAccessFitsLe_sound` are the two conclusions, and the emitted
theorem is one application of them per access. Both are hand-written and
in the axiom audit; the implication needs no compiler axiom at all,
because Lean's own kernel decides the comparison.

## Launch families

Any of P0-1, P0-2, P0-3, P0-4 and P0-6 may be asked about a set of launches
instead of one. P0-5 needs none of this: it already holds for every launch.

### What it is not

**Not a whole-range proof.** A family is finite and declared, and each
member is decided on its own. "Holds for `n` in {127, 128, 129}" is not
"holds for every `n`". The report states the count and says outright that
nothing is claimed outside it, because a verdict that sounded like a range
would be worth less than no verdict at all.

### What it buys

The launch a single case cannot reach. A guard written `i <= n` instead of
`i < n` is correct at `n = 64` with a block of 64: the grid is one block,
`i` never reaches 64, and the broken guard is never asked the question it
gets wrong. At `n = 65` the grid is two blocks and the kernel writes past
the region. One launch cannot see that. Two can.

### Declaring one

```json
"family": {
  "vary": "n",
  "values": [1, 63, 64, 65, 127, 128, 129],
  "grid_x": "blocks_for(n)",
  "region_count": "same_as(n)",
  "buffers": {"out": "bytes_for(n, 4)"}
}
```

Varying an argument usually moves the grid and the output region with it,
and how it moves them is kernel-specific. The case file names a rule from a
fixed set. There is no expression language: a rule the tool does not know is
refused, not guessed.

| Field | Rule | Meaning |
|---|---|---|
| `grid_x` | `blocks_for(<arg>)` | ceil(arg / blockX) |
| `grid_x` | `same` | unchanged across the family |
| `region_count` | `same_as(<arg>)` | the argument's value |
| `region_count` | `same` | unchanged |
| `buffers.<name>` | `bytes_for(<arg>, <bytes>)` | arg times bytes |
| `buffers.<name>` | `same` | unchanged |

A rule may only name the argument the sweep varies. `blocks_for(m)` in a
sweep over `n` is refused, because following a second argument would mean
guessing how the two move together.

### How it is decided

Argument values live in `Kernel.init` rather than in `Launch`, so a member
carries a whole parameter set: the launch shape, the argument values, the
output region and the buffer extents. Each is rendered through the same
functions a single launch goes through, on a case built from that member, so
a member cannot drift from what the same launch would have meant alone.

One `native_decide` covers the family. `List.findSome?` stops at the first
failure, so a family whose first member is broken costs one launch rather
than all of them, and the counterexample carries that member's label:

    n=65: outOfRegion site=fill_bug.hip:19#0 wg=(1,0,0) wi=(1,0,0) addr=260

### Cost

Every member is evaluated. A family over a kernel that runs 8192 work items
a launch costs 8192 times the member count. Pick boundaries, one either side
of each block multiple, rather than a sweep: seven well-chosen values find
more than a hundred consecutive ones.

`examples/family` holds two kernels one character apart that a single launch
cannot tell apart.

## How the specs map onto LKV's

LKV targets NVIDIA. Seven of its specs become four here: two collapse into
one, because AMD has one workgroup barrier and no warp roles, and two have
no AMD counterpart at all. P0-4 is new.

| LKV | Here | Why |
|---|---|---|
| P0-3 output coverage | P0-3, unchanged | the question is the same on any GPU |
| P0-1 bounds | P0-1, unchanged | the same |
| P0-2 role trip counts | P0-2 | AMD has no warp roles |
| P0-6 named barriers | P0-2 | AMD has one workgroup barrier, so one spec answers both |
| mbarrier ordering | P0-5 | AMD orders memory with wait counters, not mbarrier |
| P1-1 TMEM reuse | none | there is no TMEM |
| P1-3 async-proxy fences | none | there is no async proxy |

### A graph's verdict must cover the graph

A HIP graph can hold node kinds this library did not interpose. Before
version 0.32 a host callback, a memset node or an empty node left no trace
of itself, so a graph of five nodes with two recorded read exactly like a
graph of two. "Every memory-copy node stays inside its buffers" was then a
claim about the trace wearing the words of a claim about the graph.

**A node this tool never saw is not a node nothing wrote.**

Two changes close it.

The library asks the runtime how many nodes each graph holds, at
instantiate, when the graph is complete. The count is compared against what
was recorded, and a graph with fewer recorded nodes than it holds gets no
verdict -- it says how many went unseen. A trace with no count at all is
treated the same way, because its completeness is equally unknown.

And three more kinds are interposed:

| Kind | What it gets |
|---|---|
| `hipGraphAddHostNode` | Refused by name. Arbitrary host code has no instructions to read and no extents to bound, so it cannot have a verdict from this tool at all. The node and its callback address are reported. |
| `hipGraphAddMemsetNode` | A verdict. It has an extent, so it is recorded as a copy with one side and P0-9 decides it. A 2D memset's extent allows for its pitch, so the bytes it touches are never understated. |
| `hipGraphAddEmptyNode` | Recorded. It touches no memory, and it makes the count add up. |

A fault is still a fault whatever the census says: a copy out of bounds
fails whether or not the rest of the graph was seen.

## P0-12: a matrix destination is not touched before its wait states pass

A `v_mfma_*` writes its accumulator over many cycles, and the hardware does
**not** interlock every case. The ISA requires wait states between the
instruction and the next read or write of its destination, and a register
dependency does not supply them. The dependency is plain to a reader of the
code and invisible to the hardware.

That is the hazard LKV's P1-1 checks for NVIDIA tensor memory. The storage
does not carry across to AMD; the hazard does.

### The gaps were measured

One matrix instruction followed by an immediate read of its destination,
compiled for sixteen shapes on gfx90a, gfx942 and gfx950. The wait states
the compiler inserts are the gap. `s_nop n` supplies `n + 1`.

| Shape | gfx90a | gfx942 | gfx950 |
|---|---|---|---|
| `32x32x8f16` | 19 | 11 | 12 |
| `16x16x16f16` | 11 | 7 | 8 |
| `32x32x4f16` | 19 | 19 | 20 |
| `16x16x4f16` | 11 | 11 | 12 |
| `4x4x4f16` | 5 | 5 | 5 |
| `32x32x1f32` | 19 | 18 | 18 |
| `16x16x1f32` | 11 | 10 | 10 |
| `16x16x4f32` | 11 | 10 | 10 |
| `32x32x2f32` | 19 | 18 | 18 |
| `4x4x1f32` | 5 | 4 | 4 |

The same shape needs a different gap on each chip, so a single number would
be wrong on two of the three. This is why the table is keyed by both.

### What is refused

- A **target or shape not in the table.** The gap it needs is unknown, and a
  kernel must not pass on a number nobody checked.
- An accumulator that **feeds straight into another matrix instruction.** The
  hardware forwards that with a much smaller gap than a plain read needs: on
  gfx90a the compiler emits `s_nop 1` between two chained `32x32x8f16`,
  against 19 before a store. That gap was not measured, so reporting the
  table's number would be a fault that is not one.
- An `s_nop` whose operand this model cannot read.

A destination still counting down when its block ends is **undecided**, not
a fault: a later block may supply the gap, and this model does not follow
the path.

### The boundary

`examples/mfma-waitstates` holds unmodified gfx90a output with
`s_nop 15` + `s_nop 2`, nineteen wait states, which passes; the same file
with `s_nop 1` in place of `s_nop 2`, eighteen, which fails; and gfx942
output, which passes on its own smaller gap. The check is exact to a single
wait state, and it names the register and the instruction that touched it.

## P0-13: an LDS byte is written before it is read

**Claim.** For the launch and the argument values of the case file, every
LDS byte the launch reads was written before the read.

**Why it exists.** The project this one forked from lists a defect it does
not cover: a block-sparse forward kernel allocated its output accumulator in
tensor memory, never wrote it when a tile had no live key block, and the
epilogue zeroed the leftover by scaling it by 0.0. The result was zeros most
of the time, and a NaN whenever an earlier kernel had left an infinity
there.

AMD has no tensor memory, and the storage does not carry across. The fault
does. LDS is not zeroed between dispatches, so a workgroup that reads an LDS
byte no work item wrote reads whatever the last kernel left, and scaling
that by 0.0 gives a NaN just as readily.

**How it is decided.** Two passes over every work item of a workgroup. The
first records the earliest epoch at which some work item writes each byte.
The second checks every read against that record. Two passes are needed
because a write by a later work item still precedes a read across a barrier,
and one pass in work-item order would call that uninitialised.

**What is reported, and what is not.** Work items are walked in an order
this model chooses, so "written" and "read" alone cannot say which came
first. Only two cases need no order at all, and only those are reported:

| Finding | Meaning |
|---|---|
| `readUninit site byte epoch` | no work item writes this byte, in any epoch |
| `writtenLater site byte epoch firstWriteEpoch` | every write to it is at a later epoch than the read |
| `unwalkable site` | a runtime error, an access outside the LDS map, or more barriers than the epoch budget allows |

A byte written in the read's own epoch is left alone. A write earlier in
that work item's own program order does precede the read, and a write by
another work item in the same epoch is a race, which is P0-4's finding. The
split keeps the two specs from reporting one defect twice, and keeps this
one from failing a kernel that is correct.

`unwalkable` is a finding and not silence on purpose: this spec does not
report PASS over a kernel it could not read.

**Example.** `examples/lds-init`.


## P0-14: a graph's nodes are ordered by its edges

**Claim.** For every pair of nodes in an instantiated graph where one writes
a byte the other touches, some path of edges runs between them.

**Why it exists.** The project this one forked from lists a defect it does
not cover: SM90 array and grouped GEMMs never called
`wait_on_dependent_grids()`, so under programmatic dependent launch they
could read their inputs before the previous kernel's writes were visible.

ROCm has no programmatic dependent launch, so there is no call to leave
out. Ordering between launches comes from stream order, from an event, or
-- in a graph -- from an edge. A node that reads a buffer another node
writes, with no path between them, is the same defect in the form this
hardware has.

**How it is decided.** From a capture, not from source. Each node's
footprint comes from the entry point that created it, and each node's
dependencies from the dependency array it was given, plus any edge added
later by `hipGraphAddDependencies`. A pair conflicts when one node's write
span overlaps the other's read or write span. A conflict with no path in
either direction is a fault.

**The edge census is what makes the verdict possible.** A graph's edges are
the whole of its ordering, and two things could hide one. Edges added after
the nodes exist are invisible to the add-node hooks, and stream capture
builds edges from stream order without passing a dependency array at all.
Either would make a correctly ordered graph read as unordered -- a false
fault rather than a wrong PASS, and still wrong.

So the capture records the runtime's own edge count, from
`hipGraphGetEdges`, beside its node count, and this spec refuses any graph
whose recorded dependencies do not add up to it.

This is the opposite failure direction from the node census. A node nobody
saw makes a verdict incomplete; an edge nobody saw makes a correct graph
look broken.

| Finding | Meaning |
|---|---|
| `unordered writer reader byte` | one writes a byte the other touches, and neither waits for the other |
| `incomplete recorded runtime` | the records do not add up to the runtime's edge count |
| `edgesMoved` | an edge was removed after it was recorded |
| `footprintUnknown node` | the capture could not state what this node touches |

**What is refused.** A kernel node, a host callback, a child graph, and an
allocation or free. An empty node and an event node touch no buffer, so
their footprint is known and empty.

**Example.** `examples/graph-order`.


## P0-15: a direct-to-LDS load has landed before its data is touched

**Claim.** For every direct-to-LDS load, no LDS byte it will write is read
or overwritten before a wait that retires it, on any path.

**Why it exists.** The parent project's taxonomy marks P1-2, "async store
sources reuse ordered", as implemented, and its P1 list names the
data-ready side of loads too. Neither depends on a tensor descriptor; both
are about an asynchronous memory operation whose completion a counter
tracks.

AMD has one. `buffer_load_* ... lds` writes LDS without passing through a
register, and `global_load_lds_*` does the same on gfx942 and gfx950. Both
were measured to assemble for gfx906, gfx90a, gfx942, gfx950 and gfx1030;
gfx11 and gfx12 do not take the `lds` form.

**Why a barrier does not help, and why P0-4 cannot catch it.** The load is
tracked by `vmcnt`, spelled `loadcnt` on gfx12. `s_barrier` orders LDS
instructions against each other, and a direct-to-LDS load is a
vector-memory instruction that happens to write LDS, so a barrier does not
wait for it. A kernel can synchronise every work item in the group and
still read data that has not arrived.

P0-4 orders LDS accesses by barriers. Here the barrier is real, reached by
every work item, and irrelevant. `barrier_does_not_clear` is the theorem
that states it.

| Finding | Meaning |
|---|---|
| `readTooSoon site byte` | LDS was read before the load filling it had landed |
| `clobbered site byte` | LDS was written while a landing was still going to write it, so which value survives is unspecified |

**What is refused.** A direct-to-LDS load writes LDS at the address in
`m0`. An `m0` this frontend cannot read is refused, because tracking it in
general needs a value analysis the ISA frontend does not have. Guessing the
offset would pass a kernel that is wrong, so it is never guessed. An LDS
read or write whose address cannot be read is refused for the same reason,
as is a width the model does not hold.

`lBump_keeps_pending` states the other half of the counter discipline:
issuing more memory operations moves an outstanding count further back in
the queue and never clears it. Only a wait clears anything.

**Example.** `examples/lds-landing`.


## P0-16: operations are ordered by streams and events

**Claim.** For every pair of operations in a trace where one writes a byte
the other touches, a path of dependencies orders them.

That is P0-14's claim word for word, and the decision procedure is
P0-14's: `streamFaults` is `graphFaults` applied to a graph built here.
What is new is the construction.

**Why it exists.** P0-14 reads a graph's edges, and a graph is not the
only thing that orders work. The README named the gap as a limit, and this
spec closes it. Four mechanisms order work outside a graph:

1. two operations on one stream run one after the other;
2. an event recorded in one stream and waited on in another orders them;
3. the null stream synchronises with every blocking stream;
4. `hipStreamSynchronize` and `hipDeviceSynchronize` block the host, so
   everything issued afterwards follows everything issued before.

`lean/RKV/Spec/Stream.lean` proves the construction carries each one:
`prev_on_stream_is_a_dep`, `wait_follows_record`,
`null_waits_for_blocking` and -- for the host-side synchronises, which the
frontend expresses as an event every later operation waits on --
`wait_follows_record` again.

**The null stream.** By default it waits for every blocking stream, and
every blocking stream waits for it. That **adds** ordering. A model that
ignored it would call two operations unordered when the runtime does order
them: a false alarm, not a wrong pass, but still wrong.
`null_waits_for_blocking` is the theorem that says this model does not
ignore it.

A stream the capture never saw created is read as **blocking**, which is
the safe direction, because a blocking stream carries more ordering.
`blocking_keeps_the_edge` states it.

**The graph runs forward only.** `deps_are_earlier` proves every
dependency points at an operation issued before it, so the graph cannot
close a cycle and a path through it always means something.

**Two findings cannot fire.** P0-14 reports `incomplete` when a graph's
edge records do not add up to the runtime's census, and `edgesMoved` when
an edge was removed. A stream trace has no separate census and nothing
removes an edge, so both counts are one number by construction.
`stream_graph_is_complete` says so, which means a finding here is always
about a pair of operations.

**What is refused.** A kernel launch. The trace carries its stream, so
P0-16 knows what orders it, but not what it touches, and a pair cannot be
judged without both footprints. A copy whose source or destination lies
outside any allocation the capture saw is refused for the same reason.

**Example.** `examples/stream-order`.


## P0-17: a kernel's footprint, so its ordering can be decided

**Claim.** The ranges P0-17 reports for a launch hold exactly the global
bytes that launch reads and writes.

**Why it exists.** P0-14 and P0-16 order the operations whose footprint
the capture can state. A kernel was refused, because a trace does not
carry what a kernel touches, and that was the last limit the README named
for the pair.

Nothing new has to be computed. P0-1 already runs every work item and
looks at every global access, because that is how it checks bounds. The
bounds check throws them away; P0-17 keeps them, merged per buffer.

**The merge.** A footprint that is too large invents a conflict and
reports a correct program as broken. One that is too small hides a real
conflict and passes a wrong one. `covers_insertIv` states that the merge
does neither: a byte is covered afterwards exactly when it was covered
before or lies in the range just added.

Ranges that only meet end to end are merged, because `[0,4)` and `[4,8)`
cover the same bytes as `[0,8)`. Ranges that do not meet are kept apart,
and a node carries a list of them. Folding them into the range that spans
them would cover bytes the kernel never touches.

**What does not count.** A barrier touches no global memory, and an LDS
access is private to a work group, so no other operation in a trace can
see it. `barrier_adds_nothing` and `lds_adds_nothing` say so.

**Launch dimensions.** A kernel that reads `blockDim` or `gridDim` does
not get them in a register. The compiler calls
`llvm.amdgcn.implicitarg.ptr` and loads them out of a block the runtime
fills in, and the launch is what fills it, so the six values are folded in
where the launch is known.

The layout was measured, not recalled. The same kernel was compiled for
gfx906, gfx90a, gfx942, gfx1030, gfx1100 and gfx1200, and every one
emitted the same offsets and widths with no arithmetic between the load
and the use:

| Offset | Width | HIP calls it |
|---|---|---|
| 0, 4, 8 | `i32` | `gridDim.x`, `.y`, `.z` -- the block counts |
| 12, 14, 16 | `i16` | `blockDim.x`, `.y`, `.z` -- the group sizes |

All six declared code object version 600.

**Frames.** A buffer's ranges are relative to the pointer the launch was
given, and every other operation in a trace is written in device
addresses. The driver moves them into the same frame using the pointer
the capture recorded for that argument.

**What is refused.**

| Refusal | Why |
|---|---|
| a footprint of more than 64 separate ranges | pieces are kept apart rather than widened to the range that spans them, and the cap is only on the size of the literal the driver writes |
| a module whose code object version is not 600 | the implicit-argument layout was measured only for that version, and earlier ones differ |
| a case that declares a family, when the kernel reads a launch dimension | its members have different launches while the KIR is shared, so a folded constant would be right for one member and wrong for the rest |
| any other use of the implicit-argument pointer | including a read at an offset or width that is not one of the six |
| a work item the model cannot run | an access it never saw is not the same as no access |
| a pointer argument whose allocation size the runtime will not state | what it may touch is not bounded |
| a trace that launches more than one kernel, with one IR file | they cannot be told apart |

**Example.** `examples/kernel-footprint`.


## P2-1: the writes to one element land in an order that does not matter

Opt-in, and it changes no P0 verdict. Many kernels add floating-point values
atomically on purpose. What this says is narrower than reproducibility: for
each element of each buffer, either at most one write reaches it, or every
write that reaches it commutes with the others.

The classes come from the hardware's own operations, keyed by exact name:

| Class | Operations |
|---|---|
| order-free | `and`, `or`, `xor`, and integer `add`, `min`, `max` |
| order-sensitive | floating-point `add`, `cmpswap`, `swap`, `inc`, `dec`, `sub`, and a plain store |
| unknown | anything else, floating-point `min` and `max` included |

Order-free operations commute **only with the same operation**. Starting
from 0, an `or 1` and an `and 0` give 1 or 0 depending on which landed last,
so an order-free write whose operation differs from the element's first
counts as order-sensitive. `applyOp_comm` is the theorem that makes the
label mean something: for each of the six, two writes applied in either
order leave the accumulator the same.

### A float atomic add is not a float add

Two split-K kernels of one shape decide this spec, and the measurement is
the finding. On gfx906, without `-munsafe-fp-atomics`, a float `atomicAdd`
compiles to a **compare-and-swap loop**:

| Kernel | Atomic emitted | P2-1 |
|---|---|---|
| `splitk_u32` | `global_atomic_add` | PASS |
| `splitk_f32` | `global_atomic_cmpswap` | FAIL |

So the fault names `global_atomic_cmpswap`, which is order-sensitive because
it reads the value it replaces, and not a float add that is not in the
output. The integer kernel emits `global_atomic_add` with no type suffix at
all, which is why the classifier keys on the bare name too.

A FAIL here is a statement about determinism, not about correctness. It says
the result of a run depends on which workgroup reached the element first,
and that this model sees nothing ordering them.

## P0-11: a named barrier is initialised before it is waited on

gfx12 added named barriers: `s_barrier_init`, `s_barrier_signal <id>`,
`s_barrier_wait <id>`. Several can be in flight at once, each with its own
member count, which is what lets producer and consumer roles coexist inside
one workgroup.

Measured first: the builtins compile for gfx1200 and gfx1250, and are
rejected for gfx906 and gfx1100 with `needs target feature`. This is a gfx12
spec by measurement.

A hang is not a wrong answer, which is why this needs a spec of its own. A
wait on a barrier nothing set up does not return, and the kernel stops
rather than producing anything to check. A workgroup that signals and then
ends leaves every other member blocked.

The model is a forward dataflow over the control-flow graph, and a join
takes the weaker of two states: a wait is safe only if it is safe on every
path that reaches it. `bMerge_disagree` is the theorem that pins that down.

### Recovering the barrier id from `m0`

The barrier id is not in the init instruction. The compiler packs it with
the member count into `m0`, and the packing was read off compiled output
rather than guessed. Three inits with counts 2, 64 and 256 gave:

| Count written | `m0` emitted |
|---|---|
| 2 | `0x20000` |
| 64 | `0x400000` |
| 256 | `0x1000000` |

So `m0 = (count << 16) | id`. The frontend tracks an `m0` written by an
immediate **in the same block**, and refuses an init whose `m0` came from
anywhere else. A value carried in from another block is not established
here, and guessing one matches a barrier to the wrong init.

### The kernel that looks right and is not

Tracking `m0` found a real fault on unmodified gfx1200 output:

    __builtin_amdgcn_s_barrier_init(&bar, 256);
    __builtin_amdgcn_s_barrier_signal(1);
    __builtin_amdgcn_s_barrier_wait(1);

The backend gives the LDS barrier variable **slot 0**, so the init sets up
barrier 0 while the signal and wait name barrier 1. Nothing sets up barrier
1, and the wait does not return. The literal passed to the builtin is not
the slot the init got. `examples/named-barrier` has this kernel, the same
kernel with `0` in both places, which passes, and one with no init at all.

### The barrier instructions this hardware has

Assembling every candidate mnemonic for gfx1200 gives the complete set:

| Mnemonic | Accepted | Operands |
|---|---|---|
| `s_barrier_init` | yes | `m0`: id and count |
| `s_barrier_join` | yes | `m0`: id |
| `s_barrier_signal` | yes | an immediate or `m0` |
| `s_barrier_signal_isfirst` | yes | an immediate or `m0` |
| `s_barrier_wait` | yes | an immediate |
| `s_barrier_leave` | yes | none |
| `s_get_barrier_state` | yes | a register, and an immediate or `m0` |
| `s_barrier` | **no** | "not supported on this GPU" |

Two things follow. Named barriers are not an optional extra on gfx12: the
plain barrier is gone. And **not one instruction takes a phase or a
parity**. Each names a barrier, and the init also a count. So this spec has
no phase ledger, because the hardware keeps no phase. That is what closes
LKV's P0-2 for the clauses this hardware has, and leaves its phase clauses
without a counterpart rather than unbuilt.

`s_barrier_join` and `s_barrier_leave` are refused by name. Either changes
which waves the barrier waits for, so the member count read from the init is
no longer the count in force, and modelling that needs per-wave membership
this model does not carry.

### Every target the toolchain names, measured

A target's wait-counter family was decided from its prefix, and twelve chips
had been compiled to check that rule. The open question was what happens
past gfx1201, and it had been written down as needing a chip that does not
exist.

It did not. The toolchain names forty-seven real chips, including **gfx1250
and gfx1251** -- past gfx1201, and never compiled here. A target matching a
prefix was getting a family with no evidence behind it, which is the exact
assumption the twelve-chip table existed to prevent.

The same fence kernel was compiled for all forty-seven. The prefix rule
disagrees with none of them.

| Family | Wait the fence produced | Targets |
|---|---|---|
| gfx9 | `s_waitcnt lgkmcnt(0)` | gfx900, 902, 904, 906, 908, 909, 90a, 90c, 942, 950 |
| gfx10, gfx11 | that, plus `s_waitcnt_vscnt null, 0x0` | gfx1010-1013, 1030-1036, 1100-1103, 1150-1153 |
| gfx12 | `s_wait_kmcnt 0x0`, `s_wait_storecnt 0x0` | gfx1200, 1201, **1250, 1251** |
| refused | `s_waitcnt expcnt(0)`, alone | gfx600, 601, 602 |
| refused | `s_waitcnt lgkmcnt(0)` | gfx700-705, gfx801-810 |

The refused rows carry the weight. Every one of them **compiles**, so
refusing them is a choice rather than a gap. gfx7 and gfx8 emit exactly what
gfx9 does for this kernel, and that is still not enough: one kernel does not
establish a whole counter scheme, so they stay refused.

**gfx6 is the one that earns it.** It emits `s_waitcnt expcnt(0)` *alone*,
on a store path -- no `vmcnt` and no `vscnt` beside it. That is the shape
P0-5 refuses, and it is the one LLVM predicts. LLVM sends the `EXP_CNT`
event for a buffer store only when `vmemWriteNeedsExpWaitcnt()` holds, which
is `getGeneration() < SEA_ISLANDS`. gfx6 is Southern Islands, so it holds
there and nowhere later. This repository had recorded that reading from the
LLVM source and noted that no compiled output confirmed it.
`tests/fixtures/fence_gfx600.s` is that output.

A gfx6 kernel returns UNDECIDED naming the chip. A refusal here is
collected rather than raised, so a caller can read it, and both the target
and the family come back empty: a prefix cannot be re-derived from what the
frontend returns.

So the claim is now narrower and true. Every chip this toolchain can name
is either measured into a family or refused by measurement. A chip no
toolchain yet names still refuses, because an unmatched prefix yields no
family at all.

### The library was compiled for a long time, and never run

`make -C host check` compiles the capture library against a stub of the HIP
declarations and says so in its own comment: "it cannot be run". For
twenty-five interposed entry points that was the whole test.

It hid four real defects, and running it on a GPU found all four.

| Defect | Why the stub missed it |
|---|---|
| `hipStreamBeginCapture` declared with `unsigned` where HIP takes `hipStreamCaptureMode` | The stub agreed with the hook. Against the real header it does not compile. |
| `hipStreamIsCapturing` likewise, and `status != 0` counted an **invalidated** capture as active | An invalidated capture produces no graph, so a launch during it belongs to none. |
| `hipGraphExecMemcpyNodeSetParams` declared with a `const` pointer where HIP takes a plain one | Same. |
| Two `censusOf` calls outside the `if` meant to guard them | The compiler warned, under `-Wmisleading-indentation`. Nothing made that stop the build. |

The last was a real bug, not a style complaint: a failed instantiate still
emitted a node census. `check` now passes `-Werror`, and the stub declares
what the real header declares rather than what is convenient.

`host/test/graph/graph_exercise.hip` is the program that found them. It
adds every node kind to one graph, instantiates it, replaces two extents,
updates the exec, and captures a second graph from a stream. On ROCm 7.14
and gfx906 every call returned `hipSuccess`, `hipGraphGetNodes` said **ten
nodes**, and the library recorded **exactly ten** for that graph. The child
graph's own node was recorded under the child's handle, and the child
census said one.

`tests/fixtures/real_graph.jsonl` is that run's trace. It is the only
fixture here a real runtime wrote, and P0-9 decides six copy nodes in it
with none refused.

The run also found three faults in the **reporting** that hand-written
fixtures had not. A memory-free node fell through to a fallback label. A
freed pointer was announced as a callback. And an executable graph updated
from the graph it was instantiated from was refused as though its
parameters had changed, when they were the ones already decided. That last
is the one that mattered: a report whose refusals are mostly false is one
whose refusals stop being read.

One caveat, and it is not this tool's: on ROCm 7.14 the exercise hangs in
`hipStreamSynchronize` after launching a graph that holds a memory-free
node, spinning at full CPU. It hangs identically without the library
preloaded, so it is a runtime behaviour rather than an interposition fault.
The trace is complete up to that point because every record is flushed as
it is written.

### A graph that allocates its own buffers

`hipPointerGetAttribute` answers for memory that exists. A graph allocation
does not exist until the graph runs, so such a pointer has no extent to
give, and every copy node using one was refused for want of one. A graph
that allocates and copies within itself could not be decided at all.

The allocation node states the size. So the extent comes from the node, and
that is not a guess: it is the size the node will allocate, and the pointer
is the one the node will produce. For the join to work a refused extent
carries its pointer, which it did not before.

The bound is a real one, not a formality: a copy that runs off the end of
what the node allocates reads `FAIL`, naming the extent it ran past.

A free node is recorded and not answered for. Whether a copy is ordered
before or after the free is a question about the graph's **edges** rather
than its nodes, and this library records nodes. Saying otherwise would be
claiming an ordering nothing here established.

### Every entry point that can replace an extent

A verdict about an extent is only as good as the extent still being the one
that was decided. Four entry points can replace one after the fact:

| Entry point | What it replaces |
|---|---|
| `hipGraphExecMemcpyNodeSetParams1D` | A copy node's extents. |
| `hipGraphExecMemsetNodeSetParams` | A memset node's extent. |
| `hipGraphExecMemcpyNodeSetParams` | A copy node's 3D parameters. |
| `hipGraphExecUpdate` | Every node's parameters at once. |

The first three are decided like any other extent, recorded against the
exec rather than a graph: they belong to no graph's node census, and they
are what a run will actually copy or write. The fourth retracts the verdict
outright, because the parameters now come from a graph this trace may never
have seen.

The exec-side setters that carry no extent need nothing, and the reason is
worth stating rather than leaving implied. An event setter touches no
memory. A host setter swaps a callback, and a host node is refused already,
so its verdict cannot go stale. A child-graph setter changes which graph a
child node holds, and that child's own accounting is what decides it.

### Each node kind gets the answer it deserves

| Node kind | What it gets |
|---|---|
| Kernel | Every spec that reads a kernel. |
| 1D memory copy | P0-9. |
| Memset | P0-9, with a 2D memset's pitch allowed for. |
| 3D memory copy | P0-9 when its extent is one row of one slice. Refused otherwise. |
| Child graph | Decided when the child's own nodes add up. |
| Event record, event wait, empty | Nothing to decide: they touch no memory. Recorded, so the census adds up. |
| Host callback | No verdict is possible. Refused by name. |

A 3D copy is bounded exactly only when its extent is one row of one slice.
Past that the bytes it touches depend on the pitch, the xsize and the
position in a way this library does not model, and a reading that
understated them would be a wrong PASS. It is refused -- and recorded,
which earns its place: the node then counts in the graph's census and is
named in the report, instead of leaving the whole graph refused for holding
something nobody saw.

A child graph is never instantiated, so `hipGraphInstantiate` would never
count it. It is counted when it is added as a child node instead. That is
what lets a child whose own nodes add up be decided rather than refused,
and the child's own copy nodes are decided too, not merely counted.

An event node raises nothing. Naming a node that needs no verdict would be
noise a reader has to learn to ignore, and a report whose refusals are
mostly noise is one whose refusals stop being read.

### A stream-captured graph is still a graph

Most frameworks build a HIP graph by capture, not by `hipGraphAdd*`:

```cpp
hipStreamBeginCapture(stream, mode);
  ... ordinary launches ...
hipStreamEndCapture(stream, &graph);
```

There is no node-adding call anywhere. HIP turns the launches into nodes.
So a captured graph held zero recorded nodes against a census of N, and the
node census refused it. Correct, and useless.

The launch hooks already saw those launches. What was missing was the tie:
which graph a launch became. Each launch hook asks the runtime, through
`hipStreamIsCapturing`, whether its stream is capturing, and records the
stream when it is. `hipStreamEndCapture` names the graph, and the two are
joined afterwards.

Capture is asked of the runtime rather than tracked here, because a capture
begun on one stream spreads to another through an event. Our own
bookkeeping would be a guess at something the runtime already knows. A
stream the runtime will not answer for counts towards no graph, which is
the strict reading: the graph is refused rather than credited.

A capture with no end in the trace is refused, and it says how many
launches were left untied. There is no graph handle to tie them to.

### A verdict must not outlive the parameters it was about

An executable graph's parameters can change after it was instantiated, and
two entry points do it without adding a single node. The node census cannot
catch either, because the counts still add up.

`hipGraphExecUpdate` replaces every node's parameters, from another graph.
Any verdict about that exec was about the graph it was instantiated from,
so an accepted update retracts it. An update the runtime refused leaves the
old parameters in place and the old verdict standing; that is reported as a
note rather than a refusal, because nothing changed.

`hipGraphExecMemcpyNodeSetParams1D` replaces one copy node's extents. P0-9
decides the new ones, recorded against the exec, because those are what a
run will copy. Before this hook the tool decided the original extents and
never saw the replacement.

**A verdict nobody retracted is worse than no verdict.**

## P0-10: no register is overwritten while an export or GDS operation still has to read it

This is the hazard `expcnt` guards, and it is **not** the one P0-5 asks
about. P0-5 asks whether a register is read before the load that fills it
has landed: read-after-write. This asks whether a register is written while
something still has to read it: write-after-read.

AMD's ISA guide puts it plainly. `EXP_CNT` counts exports and GDS
operations, and it says when the data has been read out of the register,
"at which time it is safe to overwrite the contents of that VGPR".

### The contract

| Step | What it means |
|---|---|
| `source uses` | An export or GDS operation. It will read `uses` some time after it is issued, and raises `expcnt` until it has. |
| `write defs` | An instruction that writes `defs`. |
| `ewait (some n)` | `s_waitcnt expcnt(n)`: every operation at or behind `n` has read its registers. |
| `ewait none` | A wait that does not name `expcnt`. It changes nothing here. |

Per register, the state holds how many `expcnt` operations were issued after
the one that must still read it, or `clear`. Two paths merge with `min`,
which keeps the stricter count: a wait on one arm of a branch does not
excuse the other. `eMerge_pending` is that property, proved.

### What it refuses, and why that is the whole design

Deciding this needs to know which register each instruction **writes**. A
guess there reports a fault that is not one, and a *missed* write is worse:
it is a missed hazard, which is a wrong PASS.

So the allow-list is by **exact mnemonic**, never by prefix. A prefix rule
cannot tell `v_add_u32`, which writes one register, from `v_add_co_u32`,
which writes a carry register too. Nor `v_mov_b32` from `v_dual_mov_b32`,
the gfx11 VOPD form that writes two. Every entry on the list has one
destination, at operand 0, checked against the operand form it takes.
Anything else is refused, and the kernel gets no P0-10 verdict.

`examples/splitk-gfx12` is refused for exactly this reason: it uses
`v_dual_mov_b32`. That is the spec working, not failing.

### Three kernels decide it

| Kernel | Verdict |
|---|---|
| `gds_waits.s`, `gds_gws_kernel` | `PASS` |
| `gds_overwrite.s`, `gds_gws_kernel` | `FAIL` |
| `gds_waits.s`, `gds_asm_kernel` | `FAIL` |

The first is the compiler's own GWS kernel. It waits on `expcnt(0)` before
each reuse, twice, and passes.

The second is the same assembly with one wait weakened by hand, to check
that the spec catches the hazard rather than only agreeing with the
compiler.

**The third is unmodified compiler output, and it fails.** The kernel writes
GDS through inline assembly:

```cpp
asm volatile("ds_write_b32 %0, %1 gds" :: "v"(0), "v"(v) : "memory");
```

```
	v_mov_b32_e32 v1, 0
	;;#ASMSTART
	ds_write_b32 v1, v0 gds
	;;#ASMEND
	v_lshlrev_b32_e32 v1, 2, v0
```

The GDS write raises `expcnt` for `v1` and `v0`. The very next instruction
overwrites `v1`, and no wait on `expcnt` appears anywhere in the kernel.

LLVM did not insert one because it models inline assembly as a single
opaque instruction: it never saw a GDS operation, so it never scored
`EXP_CNT`. The `"memory"` clobber orders the assembly against memory, not
against register reuse. An assembly author who hides a GDS operation this
way has to write the wait themselves, and this one did not.

That is the assembly the roadmap said a model of `expcnt` would need to
check itself against. It is here, and it came from the compiler.

### What it does not cover

`m0` is not tracked. A GWS operation reads the resource id from `m0`, and
`m0` is not a register this frontend names. `expcnt` guards the data
registers an export or GDS operation reads out, which are VGPRs, so this
does not hide the hazard the spec is about. It is stated rather than
implied.

## P0-9: every memory-copy node stays inside its buffers

A graph node need not be a kernel. It may be a memory copy, and a copy that
runs off the end of a buffer is as wrong as a store that does. No spec that
reads a kernel's instructions can see it, because there are no instructions
to read.

This spec reads a trace, not IR. The capture library interposes
`hipGraphAddMemcpyNode1D` and records the byte count, the direction, and
each pointer's base, size and offset, resolved through the runtime by
`hipPointerGetAttribute`. So an interior pointer arrives as a base and an
offset, not a bare address, and a node handed `buf + 1024` is credited with
the room left from the pointer on.

```
rkv.py copies --trace t.jsonl
PASS: P0-9 every memory-copy node stays inside its buffers
  2 copy node(s) decided, 0 refused
```

### Both sides are asked

A copy that reads past the end of its source is a fault even when the
destination is large enough: the bytes it reads are not the program's. So
`copyFits` asks `sideFits` of each side, and the report names the figures
of both.

```
FAIL: P0-9 a memory-copy node runs outside its buffer
  counterexample: hipGraphAddMemcpyNode1D#1
  copies 512 bytes; dst offset 1024 of 2048, src offset 513 of 1024
```

### A zero-byte copy is refused, not passed

It is not an access. Admitting one would let a trace claim an empty copy
was checked when nothing was. The runtime treats a zero-byte copy as a
no-op, so refusing one costs nothing and keeps the check honest.

### What the verdict rests on

Not that some node was checked, but that none was missed.
`copiesFit_sound` says exactly that: when the walk reports nothing, every
node in the array fits.

```lean
theorem copiesFit_sound {ns : Array CopyNode} (h : copiesFit ns = none)
    (i : Nat) (hi : i < ns.size) : copyFits ns[i] = true
```

### A host pointer has no device extent

A host-to-device copy reads as `UNDECIDED`, because the runtime will not
give the host side's extent and this library does not guess one. That is a
fact about the trace, not about the copy.

### A host callback node cannot have a verdict

It runs arbitrary code on the processor, and nothing in a trace says what
it touches. A graph holding one gets no verdict for that node. Saying so
is the only honest answer, and it is a boundary of what a trace can carry
rather than a gap in the checker.

P0-4 has no LKV counterpart. LDS races between wavefronts are an AMD
question, and on this hardware they are a common one.
