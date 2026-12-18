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

## Specs considered and not built

### `s_waitcnt` ordering: why it is not a spec here

An earlier plan listed an `s_waitcnt` spec to replace LKV's mbarrier specs.
It was dropped, for a reason worth stating.

`s_waitcnt` is not in the LLVM IR. The backend inserts it, in the
`SIInsertWaitcnts` pass, long after the point this tool reads. At
`--cuda-device-only -S -emit-llvm` there is nothing to check. A spec would
either have to read ISA, which means trusting a second toolchain stage, or
guess, which this tool does not do.

The question `s_waitcnt` answers on real hardware is whether data is waited
for before it is reused. At IR level that same question is the one P0-4 asks:
is an LDS write ordered against another wavefront's read. So P0-4 covers the
ground, at the level where the evidence actually exists.

P0-2 covers the rest of LKV's hang specs: a divergent barrier, which is what
LKV's role trip-count spec (P0-2) and named-barrier spec (P0-6) are both
about on hardware that has roles and named barriers. AMD has neither, and it
has one workgroup barrier, so one spec answers both.

### Dropped from LKV

`P1-1` (TMEM reuse) and `P1-3` (async-proxy fences) have no AMD counterpart.
There is no TMEM and no async proxy.
