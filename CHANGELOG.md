# Changelog

## 0.50.0

### Added: the older launch-block layout, measured

0.49 folded in `blockDim` and `gridDim` from the implicit argument block
and refused every code object version but 600. Two of the refused ones
turned out to be readable, and measuring them showed why guessing would
have been wrong.

Version 500 emits byte-for-byte the same loads as 600, so it shares the
layout.

Version 400 does something else entirely. It calls
`llvm.amdgcn.dispatch.ptr` rather than `llvm.amdgcn.implicitarg.ptr`,
reads the HSA dispatch packet, and its `i32` fields are the grid size in
**work items** rather than in blocks -- the compiler emits
`udiv grid_items, blockDim` to get a block count. Assuming the two
versions shared a layout would have put a work-item count where a block
count belongs, which is a wrong value in an address.

The division needs nothing special: `udiv` is an ordinary instruction this
model already handles, so the work-item count is supplied and the division
does the rest.

`examples/kernel-footprint/scale_dyn_cov4.gfx906.ll` is the same kernel
compiled with `-mcode-object-version=4`. P0-17 gives all three
compilations the same footprint: a constant block size, the implicit
argument block, and the dispatch packet. That agreement is the check that
the folded values are right.

A version outside 400, 500 and 600 is still refused rather than read with
either layout.

### Changed: the family refusal says what closing it would take

A family whose kernel reads a launch dimension is still refused: its
members have different launches while the KIR is shared. The docs now say
that closing it means carrying the dimension as a per-member initial value
rather than a constant, which is a change to the slicer's register model,
and that the refusal fires on no example here.

## 0.49.0

### Added: `blockDim` and `gridDim` are read, not refused

0.48 closed the ordering pair's footprint limit but left two refusals
behind, and both were closable.

A kernel that reads `blockDim` does not get it in a register. The compiler
calls `llvm.amdgcn.implicitarg.ptr` and loads it out of a block the runtime
fills in -- and the launch is what fills it. So the six values are folded
in where the launch is known.

The layout was measured, not recalled. The same kernel was compiled for
gfx906, gfx90a, gfx942, gfx1030, gfx1100 and gfx1200. Every one emitted
the same offsets and widths, with no arithmetic between the load and the
use: the block counts as `i32` at 0, 4 and 8, and the group sizes as `i16`
at 12, 14 and 16. All six declared code object version 600, and a module
declaring another version is refused rather than read with those offsets.

`examples/kernel-footprint/scale_dyn.gfx906.ll` is the same kernel written
with `blockDim.x` instead of a constant. P0-17 gives it the same footprint
as the constant version: bytes 0 to 1024 written in `out`, bytes 0 to 1024
read in `in`.

Still refused, by name: a case that declares a family, whose members have
different launches while the KIR is shared; a code object version outside
the measurement; and any other use of the pointer, including a read at an
offset or width that is not one of the six.

### Fixed: a footprint in pieces was refused for no reason

0.48 made a node carry a list of ranges and then did not use it: the
driver still refused anything past one range. Every range is now written
out, and only a footprint past 64 of them is refused -- a cap on the size
of the literal, not on what the model can say. Pieces are still never
widened to the range that spans them.

### Fixed: an unmodelled call named nothing

The slicer's refusal read "`None` is not modelled", because a call carries
its callee where other instructions carry a head. It now names the callee.

## 0.48.0

### Added: P0-17, a kernel's footprint

This was the last limit the README named for the ordering pair:

> **A kernel's footprint in a trace.** P0-14 and P0-16 order the
> operations whose footprint the capture can state. A kernel is refused,
> because bounding what it touches needs the kernel's own accesses, which
> the trace does not carry.

Nothing new has to be computed to close it. P0-1 already runs every work
item and looks at every global access, because that is how it checks
bounds. The bounds check throws them away. P0-17 keeps them.

Nineteen theorems. `covers_insertIv` is the one the module rests on: a
byte is covered after the merge exactly when it was covered before or lies
in the range just added. A footprint that grew would report a correct
program as broken; one that shrank would pass a wrong one.

`python3 rkv.py streams --trace T --ir K.ll --kernel NAME` gives a launch
a footprint. Without it the launch is refused, and the refusal now reads
as UNDECIDED rather than FAIL, which it should have all along: an unknown
footprint is not a fault.

### Changed: a node carries a list of ranges

`ONode.reads` and `ONode.writes` were one range each. A copy touches one
and so does a memset, but a kernel reads as many buffers as it has pointer
arguments, and folding those into a single range would cover bytes it
never touches -- a conflict with a byte a node never touched is a correct
program reported as broken. Both are now lists, and `conflict` asks
whether any written range meets any range the other operation touches.

P0-14 and P0-16 give the same verdicts on the same traces as before,
including the same byte numbers.

### Fixed: a launch recorded no stream

`recordLaunch` wrote the stream only when the stream was capturing, for
the graph path. Every ordinary launch therefore reached P0-16 with nothing
to order it by. It is now recorded on every launch that has one.

### Added: `examples/kernel-footprint`

Two traces from a real gfx906 run under ROCm 7.14, and the kernel's IR. A
kernel writes a buffer on one stream and a copy reads it on another. With
an event between them it passes; without one it fails, naming
`hipLaunchKernel` as the writer. Without the IR both are UNDECIDED.

## 0.47.0

### Added: P0-16, operations are ordered by streams and events

The README named this as a limit, in these words:

> **Ordering outside a graph.** Stream order and events order launches
> too. P0-14 reads a graph, so two kernels ordered only by a stream are
> not decided.

It is closed. Four mechanisms order work outside a graph: stream order, an
event recorded in one stream and waited on in another, the null stream's
implicit synchronisation, and a host-side synchronise. P0-16 builds the
dependency graph P0-14 already decides, from those four instead of a
graph's edges, so the claim and the decision procedure do not change.

Seventeen theorems, about the construction rather than the decision.
`null_waits_for_blocking` is the one a model is tempted to drop: the null
stream waits for every blocking stream, which *adds* ordering, and a model
that ignored it would call two operations unordered when the runtime does
order them. `blocking_keeps_the_edge` states the other side: a stream the
capture never saw created is read as blocking, because that keeps ordering
rather than dropping it. `deps_are_earlier` proves the graph runs forward
only, so a path through it always means something.

Seven new entry points, twenty-seven to thirty-four: `hipMemcpyAsync`,
`hipMemsetAsync`, `hipEventRecord`, `hipStreamWaitEvent`,
`hipStreamCreateWithFlags`, `hipStreamSynchronize` and
`hipDeviceSynchronize`.

`examples/stream-order` holds two traces from a real gfx906 run under ROCm
7.14, with real stream handles, a real event handle and real device
pointers. The first exercises three of the four mechanisms, each on its
own pair of buffers; it passes. The second drops everything between a
memset on one stream and a copy on another; it fails, naming both calls
and their streams.

The two `hipStreamSynchronize` calls at the end of the faulty run do not
help, and the spec is right not to count them: both come after both
operations.

### Changed

- `README.md` no longer lists ordering outside a graph as a limit, and the
  remaining footprint limit is stated for both specs rather than for P0-14
  alone.

## 0.46.0

### Added: P0-15, a direct-to-LDS load has landed before its data is touched

The parent project's taxonomy heads one list "P0 (implemented by this
skill)" and marks exactly two of its eleven P1 bullets "Implemented". The
rest of that list, and all of P2, is its own future work. So the standard
is its nine implemented specs plus the fourteen cited defects, and P1-2 was
the last of the nine without an answer here.

P1-2 is about an asynchronous memory operation whose completion a counter
tracks. AMD has one: `buffer_load_* ... lds` writes LDS without passing
through a register, and `global_load_lds_*` does the same on gfx942 and
gfx950. Measured to assemble for gfx906, gfx90a, gfx942, gfx950 and
gfx1030; gfx11 and gfx12 do not take the `lds` form.

It is tracked by `vmcnt`, and that is the trap. `s_barrier` orders LDS
instructions against each other, and a direct-to-LDS load is a
vector-memory instruction that happens to write LDS, so a barrier does not
wait for it. A kernel can synchronise every work item and still read data
that has not arrived -- which is also why P0-4 cannot catch it: the barrier
is real, reached by every work item, and irrelevant.
`barrier_does_not_clear` is the theorem that states it.

Ten theorems. `examples/lds-landing` holds two gfx906 fixtures that differ
by one instruction, `s_waitcnt vmcnt(0)` against `s_barrier`. Both were
assembled with `llvm-mc` and disassembled back, so every encoding is real.
The first passes; the second fails, naming the site and the byte, and the
report says how many barriers the kernel has and why none of them helps.

A landing whose `m0` the frontend cannot read is refused, not guessed: the
load writes LDS at `m0`, and an assumed offset would pass a kernel that is
wrong.

### Fixed: two faults in this project's own process

- **`MODULES` was out of import order.** `RKV/Spec/Landing.lean` imports
  `RKV.Wir` and was listed before it. Every local build passed, because the
  earlier `.olean` was already on disk; the release gate failed on a clean
  tree with five specs reported missing. The suite now checks the whole
  list -- every module against every module it imports -- so the next one
  costs a second rather than a fifty-minute gate.

- **Five tests were defined and never called.** `main()` names its tests
  explicitly, and the tests added in 0.43 through 0.46 were not added to
  it. The suite's total still rose each time, because the doc checks count
  worked examples and each release added one, which hid it. Running them
  found two real failures in the tests themselves: a label line with a
  trailing comment survived an assembly filter, and a doc check quoted a
  phrase that wraps across a line break.

  All five are now called, and each has a step of its own in CI. The fast
  suite went from 1015 checks to 1184: the difference is what was not
  being run.

### Changed

- `README.md` states the standard as both halves of the parent's section 3:
  every spec it marks implemented, and every defect it cites. It now maps
  P1-1 and P1-2 as well as the P0 set, and names the nine unimplemented P1
  bullets as out of scope for either project.

## 0.45.0

### Added: P0-14, ordering between launches

The last row of the parent project's evidence table that neither project
decided (E13, cutlass#2760). SM90 array and grouped GEMMs never called
`wait_on_dependent_grids()`, so under programmatic dependent launch they
could read their inputs before the previous kernel's writes were visible.

ROCm has no programmatic dependent launch, so there is no call to leave
out. Ordering between launches comes from stream order, from an event, or
-- in a graph -- from an edge. A node that reads a buffer another node
writes, with no path between them, is the same defect here.

P0-14 decides it from a capture, with fourteen theorems.
`examples/graph-order` carries a trace from a real gfx906 run under ROCm
7.14: three graphs of two nodes each, differing only in how the edge was
made. The declared edge passes, the missing edge fails naming both nodes
and the byte, and the edge added afterwards passes.

### Added to the capture: a graph's edges

- `hipGraphAddDependencies` is now interposed. Without it an edge made
  after its nodes exist is invisible, and the graph carrying it reads as
  unordered: a correct graph reported as broken. The third graph of the
  example is exactly that case, and it is why the hook exists.
- `hipGraphRemoveDependencies` is interposed. A removed edge makes every
  earlier record of it stale, and there is no sound way to subtract one
  record from another, so P0-14 refuses the graph.
- Every graph-add entry point records the dependency array it was given.
- **An edge census.** Hooking one more entry point does not prove the
  record is complete: stream capture builds edges from stream order and
  passes no dependency array at all. So at instantiate the library asks
  the runtime with `hipGraphGetEdges` and records the answer beside the
  node census. P0-14 refuses any graph whose records do not add up to it.

  This matters more than the node census, and in the other direction. A
  node nobody saw makes a verdict incomplete. An edge nobody saw makes a
  correct graph look broken.

Twenty-seven entry points, up from twenty-five. `make -C host check`
passes with `-Werror`, and the library was rebuilt and rerun against the
real runtime to produce the trace.

### Status

All fourteen cited defects in the evidence table are now decided or
refused with a stated reason. Three of them -- E12, E13 and E14 -- are
decided here and listed upstream as not covered. E2 is the one refusal:
its address comes from a value loaded at run time, and the parent refuses
that shape for the same reason.

What is still not covered is now stated as three limits with a refusal
behind each, rather than an empty roadmap: a kernel node's footprint
inside a graph, ordering outside a graph, and an address that comes from a
loaded value.

## 0.44.0

### Added: P0-13, an LDS byte is written before it is read

The last row of the parent project's evidence table (E14,
flash-attention#2906) is marked **not covered** there. A block-sparse
forward kernel never wrote its output accumulator when a tile had no live
key block, and the epilogue zeroed the leftover by scaling it by 0.0: zeros
most of the time, a NaN whenever an earlier kernel had left an infinity in
that memory.

AMD has no tensor memory, so the storage does not carry across. The fault
does. LDS is not zeroed between dispatches, so a read of a byte no work
item wrote returns whatever the last kernel left.

P0-13 decides it, with sixteen theorems. A finding is reported only where
no order between work items is needed:

- no work item writes the byte, in any epoch; or
- every write to the byte is at a strictly later epoch than the read.

A byte written in the read's own epoch is left to P0-4, which is where a
same-epoch conflict belongs. The split keeps the two specs from reporting
one defect twice, and keeps this one from failing a correct kernel.

`examples/lds-init` is a textbook block reduction compiled for gfx906. With
`n = 32` and a block of 64, the guarded version fails, naming byte 128
(`s[32]`, the first slot with no input) at epoch 1 (after the first
`__syncthreads()`) and the load at IR line 37. The version that writes the
identity for the tail passes. The two differ by where the first LDS store
sits: a guarded block, or the merge block every work item runs.

### Fixed

- An LDS load was named `S` in a site name, the letter for a store, so a
  P0-13 finding about a read pointed the reader at a store that is not
  there. The letter now follows the instruction. `docs/kir.md` says what
  the letters mean.
- The brief parser matched `p0_\d`, a single digit, so a spec numbered
  past 9 reported ERROR ("the proof passed but nothing was evaluated")
  instead of its verdict. P0-13 was the first to reach that path.

### Status

Twelve of the fourteen cited defects in the evidence table are now decided
or refused with a stated reason, and two of those, E12 and E14, are decided
here and listed upstream as not covered. E13, ordering between launches, is
covered by neither and stays named as a gap.

## 0.43.0

Published as part of 0.44.0; this version has no tag of its own.

Measured against the parent project's evidence table, not its spec names.

### Fixed: a wrong PASS

`atomicrmw` is not modelled, so the parser made it an opaque instruction,
which the slicer refuses. That refusal only ran on instructions the
backward slice reached. An atomic whose result is unused was never
reached, so the access left the model, and P0-1 reported PASS over a
kernel whose only out-of-bounds access was that atomic.

An unmodelled instruction is now refused by a forward sweep over every
instruction of every live block, whether or not anything depends on it.
The refusal names the opcode and quotes the instruction. The sweep is
refuse-by-default: it allows a list of opaque heads that cannot touch
memory, and refuses everything else. No existing example trips it, which
the tests check by scanning every example's IR.

### Added

- `examples/int32-offset`: the first defect in the parent's evidence
  table (pytorch#190857), an offset computed in `int32`. P0-1 fails the
  32-bit kernel and names work item 2048, the first index whose product
  leaves `int32`; the 64-bit kernel passes. The two differ in the IR by
  one `sext` moved across one `shl`. `nsw` is ignored, because it encodes
  C's rule about signed overflow rather than a promise the hardware makes.
- `examples/index-table`: the second defect (flash-attention#2755), a row
  index read from a table with no validity check. Refused, because the
  address comes from a load. This is the case that found the wrong PASS.
- `README.md`: the evidence table, fourteen cited public defects with the
  verdict this tool gives. Eleven are decided or refused with a stated
  reason. E12, a shared-memory tile overwritten in a race, is decided here
  and listed upstream as not covered. Two are covered by neither and are
  now named as gaps in the roadmap: ordering between launches, and reading
  a location before anything wrote it.
- `tests/run_tests.py`: a test that pins the sweep, including that it is
  refuse-by-default rather than a list of known-bad opcodes.

## 0.42.0 — 2026-12-22

**Every row of the comparison with the parent project is now answered.**

### Added
**P0-12, a matrix destination is not touched before its wait states pass.**
Nine theorems.

The last open row was LKV's P1-1, TMEM reuse, marked not applicable because
AMD has no tensor memory. The storage does not carry across; the **hazard**
does, and LKV states it plainly: "a register dependency does not prevent a
WAR hazard". A `v_mfma_*` writes its accumulator over many cycles, the
hardware does not interlock every case, and the ISA requires wait states
before the next read or write of the destination.

The gaps were measured, not assumed. One matrix instruction followed by an
immediate read of its destination, compiled for sixteen shapes on gfx90a,
gfx942 and gfx950. The same shape needs a different gap on each chip — a
`32x32x8f16` needs 19 wait states on gfx90a, 11 on gfx942 and 12 on gfx950 —
so a single number would be wrong on two of the three.

A target or shape not in the table is refused, and so is an accumulator that
feeds straight into another matrix instruction: the hardware forwards that
with a much smaller gap, and that gap was not measured either.

`examples/mfma-waitstates` pins the boundary. The passing file is
unmodified gfx90a output with nineteen wait states; the failing one is that
file with a single state taken away. The check names the register and the
instruction that touched it.

### Changed
`rkv.py` gained `mfma`. Thirteen specs, 202 hand-written theorems, still
with no axiom beyond Lean's own.

## 0.41.0 — 2026-12-21

### Fixed
**The last open row against the parent project is closed, and closing it
found a fault.**

0.40.0 left LKV's P0-2 partly covered, on the grounds that the member count
sits in `m0` and this model did not track `m0`. That was a choice, not a
fact. The packing was read off compiled output: three inits with counts 2,
64 and 256 gave `m0` of `0x20000`, `0x400000` and `0x1000000`, so
`m0 = (count << 16) | id`.

The frontend now tracks an `m0` written by an immediate in the same block
and refuses an init whose `m0` came from anywhere else. With the id
readable, P0-11 decides all three clauses of LKV's P0-2's malformed-barrier
case: a count of zero or less, an init of the same slot with another count,
and a slot used without exactly one init.

Tracking it found a real fault on unmodified gfx1200 output. This looks
right and is not:

    __builtin_amdgcn_s_barrier_init(&bar, 256);
    __builtin_amdgcn_s_barrier_signal(1);
    __builtin_amdgcn_s_barrier_wait(1);

The backend gives the LDS barrier variable slot 0, so the init sets up
barrier 0 while the signal and wait name barrier 1. Nothing sets up barrier
1 and the wait does not return. The literal passed to the builtin is not the
slot the init got. `examples/named-barrier` now has this kernel, the same
kernel with `0` in both places, which passes, and one with no init at all.

`s_barrier_leave` was being counted as a wait. It is not: a wave that leaves
a barrier has not waited on it. It and `s_barrier_join` are refused by name,
because either changes which waves the barrier waits for.

### Added
A `countZero` finding and its theorem: a barrier set up for no members can
never be released, whatever else is true of the path.

### Changed
LKV's other two P0-2 clauses are about mbarrier phases, and they now have no
counterpart rather than being unbuilt. Assembling every barrier mnemonic for
gfx1200 gives seven that work and plain `s_barrier` rejected as "not
supported on this GPU" — and not one of the seven takes a phase or a parity.
The hardware keeps no phase, so there is no phase ledger to check.

## 0.40.0 — 2026-12-21

Measured against the project this forked from, rather than against this
project's own roadmap. `README.md` now carries the row-by-row comparison
with `facebookresearch/lean_kernel_verify`. Two of its specs had no answer
here. Both are built.

### Added
**P2-1, the writes to one element land in an order that does not matter.**
Opt-in, and it changes no P0 verdict: many kernels add floating-point values
atomically on purpose. For each element, either at most one write reaches
it, or every write that reaches it commutes with the others. Fifteen
theorems, `applyOp_comm` among them, which is what makes "order-free" more
than a label.

The measurement is the finding. On gfx906, without `-munsafe-fp-atomics`, a
float `atomicAdd` **is not a float add**: it compiles to a compare-and-swap
loop. So the fault names `global_atomic_cmpswap`, which is order-sensitive
because it reads the value it replaces, and not an add that is not in the
output. The integer kernel emits `global_atomic_add` with no type suffix at
all. `examples/splitk-determinism` has both.

**P0-11, a named barrier is initialised before it is waited on.** gfx12
only, by measurement: `__builtin_amdgcn_s_barrier_signal` and `_wait`
compile for gfx1200 and gfx1250 and are rejected for gfx906 and gfx1100
with `needs target feature`. Nine theorems. A hang is not a wrong answer,
which is why this needs its own spec: a wait on a barrier nothing set up
does not return, and the kernel stops rather than producing anything to
check.

`examples/named-barrier` has a faulty kernel that is unmodified gfx1200
output, and a correct one that comes back **UNDECIDED**. That second verdict
is the point. The compiler packs the barrier id and member count into `m0`
and emits a bare `s_barrier_init m0`, so the instruction names neither.
Matching it to a later `s_barrier_signal 1` would need `m0` tracked, and
this model does not track it, so the frontend refuses rather than guess.

That same measurement is why the member count is not checked against the
number of signallers, which is the half of LKV's P0-2 left unanswered. It is
recorded as a limit with its reason, not as a gap in effort.

### Changed
`rkv.py` gained `determinism` and `namedbarrier`. The Lean kernel carries
192 hand-written theorems, still with no axiom beyond Lean's own.

## 0.39.0 — 2026-12-21

### Changed
**Every target the toolchain names is now measured, and the last roadmap
entry is closed.**

A target's wait-counter family was decided from its prefix, checked against
twelve compiled chips. The toolchain names forty-seven real chips, among
them gfx1250 and gfx1251 — past gfx1201, and never compiled here. A target
matching a prefix was getting a family with no evidence behind it, which is
the assumption the twelve-chip table existed to prevent.

The same fence kernel was compiled for all forty-seven. The prefix rule
disagrees with none of them. gfx1250 and gfx1251 produce `s_wait_kmcnt 0x0`
and `s_wait_storecnt 0x0`, the same as gfx1200. "Targets past gfx12" is
closed by the newest two chips this toolchain can name, not by a chip
nobody has.

Fourteen chips compile and are refused anyway. gfx7 and gfx8 emit exactly
what gfx9 does for this kernel, and that is not enough to claim they share
the whole scheme.

### Added
`tests/fixtures/fence_gfx600.s`. **gfx6 emits `s_waitcnt expcnt(0)` alone**,
on a store path — the shape P0-5 refuses, and the one LLVM predicts: it
sends the `EXP_CNT` event for a buffer store only when
`vmemWriteNeedsExpWaitcnt()` holds, which is `getGeneration() <
SEA_ISLANDS`. gfx6 is Southern Islands. This repository had that reading
from the LLVM source and no compiled output to confirm it. Now it has both,
and a gfx6 kernel returns UNDECIDED naming the chip.

`tests/fixtures/fence_gfx1250.s`, the output that closed the entry.

## 0.38.0 — 2026-12-21

### Fixed
**The capture library had never been run.** `make -C host check` compiles
it against a stub and says so: "it cannot be run". For twenty-five
interposed entry points that was the whole test, and it hid four real
defects. Running it on a GPU found all four.

- `hipStreamBeginCapture` was declared with `unsigned` where HIP takes
  `hipStreamCaptureMode`, and `hipStreamIsCapturing` likewise. Neither
  compiles against the real header.
- `hipStreamIsCapturing`'s result was read as `status != 0`, which counts
  an **invalidated** capture as active. An invalidated capture produces no
  graph, so a launch made during it belongs to none. Only
  `hipStreamCaptureStatusActive` counts now.
- `hipGraphExecMemcpyNodeSetParams` was declared with a `const` pointer
  where HIP takes a plain one.
- Two `censusOf` calls sat outside the `if` meant to guard them, so a
  **failed** instantiate still emitted a node census. The compiler warned,
  under `-Wmisleading-indentation`, and nothing made that stop the build.

`make check` now passes `-Werror`, and the stub declares what the real
header declares rather than what is convenient.

Running it also found three faults in the reporting that hand-written
fixtures had not: a memory-free node fell through to a fallback label, a
freed pointer was announced as a callback, and an executable graph updated
from the graph it was instantiated from was refused as though its
parameters had changed, when they were the ones already decided. A report
whose refusals are mostly false is one whose refusals stop being read.

### Added
`host/test/graph/graph_exercise.hip`, the program that found them. It adds
every node kind to one graph, instantiates it, replaces two extents,
updates the exec, and captures a second graph from a stream.

On ROCm 7.14 and gfx906 every call returned `hipSuccess`,
`hipGraphGetNodes` said ten nodes, and the library recorded exactly ten for
that graph.

`tests/fixtures/real_graph.jsonl`, that run's trace. It is the only fixture
here a real runtime wrote, and P0-9 decides six copy nodes in it with none
refused.

## 0.37.0 — 2026-12-21

### Added
**A graph that allocates its own buffers can be decided now.**

`hipPointerGetAttribute` answers for memory that exists. A graph allocation
does not exist until the graph runs, so such a pointer had no extent to
give, and every copy node using one was refused for want of one. A graph
that allocates and copies within itself could not be decided at all.

`hipGraphAddMemAllocNode` records the device pointer the node will produce
and how big it will be. That is where the extent comes from, and it is not
a guess: it is the size the node will allocate, and the pointer is the one
it will produce. For the join to work a refused extent now carries its
pointer, which it did not before.

The bound is a real one: a fixture copies 1024 bytes from offset 512 of a
1024-byte graph allocation, and it reads FAIL.

`hipGraphAddMemFreeNode` records the node and the pointer, and answers
nothing. Whether a copy is ordered before or after the free is a question
about the graph's edges rather than its nodes, and this library records
nodes.

Twenty-five entry points, up from twenty-three.

## 0.36.0 — 2026-12-21

### Fixed
Two more entry points that replace an extent after a verdict, closing the
same hole 0.33.0 closed for 1D copies:

| Entry point | What it now records |
|---|---|
| `hipGraphExecMemsetNodeSetParams` | A memset node's new extent, against the exec. P0-9 decides it, with the pitch allowed for. |
| `hipGraphExecMemcpyNodeSetParams` | A copy node's new 3D parameters. Decided when the extent is one row of one slice, refused otherwise. |

Before this a verified exec could have a memset node's extent replaced with
one that writes past the buffer, under a verdict nobody retracted. A
fixture now replaces it with 4096 bytes into a 2048-byte buffer, and it
reads FAIL.

The exec-side setters that carry no extent need nothing, and the reason is
written down rather than left implied. An event setter touches no memory. A
host setter swaps a callback, and a host node is refused already, so its
verdict cannot go stale. A child-graph setter changes which graph a child
node holds, and that child's own accounting is what decides it.

Twenty-three entry points, up from twenty-one.

## 0.35.0 — 2026-12-21

### Added
Four more graph node kinds, twenty-one entry points in all. They do not all
get the same answer:

| Entry point | What it gets |
|---|---|
| `hipGraphAddMemcpyNode` | A verdict when its extent is one row of one slice, which is a flat copy stated in 3D. Refused otherwise, and still recorded. |
| `hipGraphAddEventRecordNode` | Recorded. It touches no memory, so it raises nothing. |
| `hipGraphAddEventWaitNode` | The same. |
| `hipGraphAddChildGraphNode` | The parent's node and the child's handle, and a census of the child graph. |

A 3D copy is bounded exactly only when its extent is one row of one slice.
Past that the bytes it touches depend on the pitch, the xsize and the
position in a way this library does not model, and a reading that
understated them would be a wrong PASS. Recording the refusal still earns
its place: the node counts in the graph's census and is named in the
report, instead of leaving the whole graph refused for holding something
nobody saw.

A child graph is never instantiated, so it would never be counted. It is
counted where it is added instead, which lets a child whose own nodes add
up be decided rather than refused -- and the child's own copy nodes are
decided too, not merely counted.

An event node raises nothing at all. A report whose refusals are mostly
noise is one whose refusals stop being read.

## 0.34.0 — 2026-12-21

### Added
**A stream-captured graph gets a verdict now, not a refusal.** This is how
most frameworks build a HIP graph:

```cpp
hipStreamBeginCapture(stream, mode);
  ... ordinary launches ...
hipStreamEndCapture(stream, &graph);
```

There is no `hipGraphAdd*` call anywhere -- HIP turns the launches into
nodes. So a captured graph held zero recorded nodes against a census of N,
and the node census added in 0.32.0 refused it. Correct, and useless.

The launch hooks already saw those launches. What was missing was the tie:
which graph a launch became. Each launch hook now asks the runtime, through
`hipStreamIsCapturing`, whether its stream is capturing, and records the
stream when it is. `hipStreamEndCapture` names the graph, and the two are
joined.

Capture is asked of the runtime rather than tracked here, because a capture
begun on one stream spreads to another through an event. A stream the
runtime will not answer for counts towards no graph, which is the strict
reading.

A capture with no end in the trace is refused, and it says how many
launches were left untied.

Seventeen entry points, up from fifteen.

## 0.33.0 — 2026-12-21

### Fixed
**A verdict must not outlive the parameters it was about.**

An executable graph's parameters can change after it was instantiated, and
two entry points do it without adding a single node. The node census added
in 0.32.0 cannot catch either, because the counts still add up.

| Entry point | What it now records |
|---|---|
| `hipGraphExecUpdate` | That the exec's parameters were replaced wholesale, from which graph, and whether the runtime accepted it. An accepted update retracts the verdict. One the runtime refused leaves the old parameters in place and the old verdict standing, reported as a note rather than a refusal. |
| `hipGraphExecMemcpyNodeSetParams1D` | One copy node's new extents, against the exec. P0-9 decides these, because these are what a run will copy. |

Before this, a verified exec could be handed a different graph's parameters
and run them under the old verdict, and a copy node's extents could be
replaced with out-of-bounds ones that nothing looked at.

Fifteen entry points, up from thirteen.

## 0.32.0 — 2026-12-21

### Fixed
**A graph's verdict covers the graph now, not just the trace.** This closes
a real hole.

A HIP graph can hold node kinds the capture library did not interpose at
all. A host callback, a memset node and an empty node left no trace of
themselves, so a graph of five nodes with two recorded read exactly like a
graph of two. "Every memory-copy node stays inside its buffers" was a claim
about the trace wearing the words of a claim about the graph.

A node this tool never saw is not a node nothing wrote.

At instantiate the library now calls `hipGraphGetNodes` for the number of
nodes a graph really holds, and that count is compared against what was
recorded. A graph with fewer recorded nodes than it holds gets no verdict,
and it says how many went unseen. A trace with no count at all is treated
the same way, because its completeness is equally unknown.

A fault is still a fault whatever the census says.

### Added
Three more entry points, thirteen in all:

| Entry point | What it gets |
|---|---|
| `hipGraphAddHostNode` | Refused by name, with its node and callback address. Arbitrary host code has no instructions to read and no extents to bound, so it cannot have a verdict from this tool at all. |
| `hipGraphAddMemsetNode` | A verdict. It has an extent, so it is recorded as a copy with one side and P0-9 decides it. A 2D memset's extent allows for its pitch, so the bytes it touches are never understated. |
| `hipGraphAddEmptyNode` | Recorded. It touches no memory, and it makes the count add up. |

This also answers the roadmap's host-callback entry. The verdict is that
such a node cannot have one, and the useful part was never the verdict: it
was noticing that the node had been invisible.

## 0.31.0 — 2026-12-21

### Added
**P0-10: no register is overwritten while an export or GDS operation still
has to read it.** A tenth spec, and the one the roadmap asked for under
`expcnt`.

`expcnt` guards a different hazard from the one P0-5 asks about. P0-5 asks
whether a register is read before the load that fills it has landed:
read-after-write. This asks whether a register is written while something
still has to read it: write-after-read. AMD's ISA guide says `EXP_CNT`
reports when the data has been read out of the register, "at which time it
is safe to overwrite the contents of that VGPR".

Three kernels decide it:

| Kernel | P0-10 |
|---|---|
| `gds_waits.s`, `gds_gws_kernel` | `PASS` |
| `gds_overwrite.s`, `gds_gws_kernel` | `FAIL` |
| `gds_waits.s`, `gds_asm_kernel` | `FAIL` |

The first is the compiler's own GWS kernel: it waits on `expcnt(0)` before
each reuse, twice. The second is the same assembly with one wait weakened
by hand, so the spec is checked for catching the hazard and not merely for
agreeing with the compiler.

**The third is unmodified compiler output, and it fails.** The kernel
writes GDS through inline assembly. LLVM models inline assembly as one
opaque instruction, so it never scored `EXP_CNT` and never inserted a wait;
the next instruction overwrites the address register. The `"memory"`
clobber orders the assembly against memory, not against register reuse.
That is the assembly the roadmap said a model of `expcnt` would need to
check itself against.

Nine new hand-written theorems, 168 in all, no axiom beyond Lean's own.

### Changed
The allow-list for which register an instruction writes is by **exact
mnemonic**, never by prefix. A prefix cannot tell `v_add_u32`, which writes
one register, from `v_add_co_u32`, which writes a carry register too, nor
`v_mov_b32` from `v_dual_mov_b32`, the gfx11 form that writes two. Missing
a write means missing a hazard, and that is a wrong PASS. Anything not on
the list is refused: `examples/splitk-gfx12` is refused because it uses
`v_dual_mov_b32`.

New command: `rkv.py expcnt --isa <file> --kernel <name>`.

## 0.30.0 — 2026-12-21

### Changed
The `expcnt` gap is measured now, not only bounded. The roadmap recorded
that no compiled kernel here emitted such a wait, so a model had nothing
to check itself against. A GDS kernel was compiled to find out, and it
does emit them:

```
	s_waitcnt vmcnt(0) expcnt(0) lgkmcnt(0)
	ds_gws_init v0 gds
```

Every such wait names `vmcnt` and `lgkmcnt` too. **None names `expcnt`
alone**, which is the only shape this frontend refuses. So the frontend
reads a real GDS kernel with no refusal at all, and P0-5 decides it:
`tests/fixtures/gds_waits.s` is that kernel, compiled for gfx906, and it
passes.

The same source compiles with the same waits for gfx1030 and gfx1100. For
gfx1200 it does not compile: `ds_gws_barrier` needs target feature `gws`,
which gfx12 does not have.

So the model is not missing a wait it cannot read. What is missing is a
model of the hazard `expcnt` guards — a write to a register that a GDS
operation or an export must still read — which is a write-after-read
question rather than the read-after-write one P0-5 asks. That would be a
spec of its own, and it would need assembly where the compiler got it
wrong to be worth checking against.

### Added
`tests/fixtures/gds_waits.s` and its `.hip` source, kept as a fixture, and
a test that fails if the refusal stops working or the waits change shape.

## 0.29.0 — 2026-12-21

### Added
**A float lane write conflict is decided, on compiled IR.** This was the
roadmap's first open entry, and it had been waiting on a compiler.

`examples/lane-float` holds two kernels compiled by ROCm 7.2 for gfx906,
differing only in a shift. Each has 64 lanes write one LDS byte at one
instruction:

| Kernel | Lanes write | P0-6 |
|---|---|---|
| `lane_zero` | `0.0` and `-0.0` | `UNDECIDED` |
| `lane_two` | `0.0` and `2.0` | `FAIL` |

Before this release, `lane_zero` read `FAIL`. That was the false fault,
measured on real compiler output rather than argued about.

### Fixed
A store's own type is not enough to say what the bytes hold. The value is
built as a bit pattern and bitcast, the compiler folds the bitcast away,
and what it emits is `store i32` into a global declared `float`. The store
says integer; the buffer and the load say float.

So P0-6 reads the **buffer's element type** when a store writes an integer
of the same width. The frontend keeps each LDS global's element type for
that, and follows a store's pointer through a `getelementptr` to find which
global it is.

That cannot produce a wrong PASS: reading a site as a float only moves a
fault to undecided, and undecided is not a pass. A program that
deliberately stored integers into a float buffer and read them back as
integers would get undecided where a fault was meant, which is the honest
ask. `examples/lane-conflict/lane_int` keeps the other side honest, with a
`[64 x i32]` buffer whose conflict is still a fault.

All six earlier lane-conflict verdicts are unchanged.

### Changed
Eleven worked examples, up from ten.

## 0.28.0 — 2026-12-21

### Changed
What a `flat_*` operation needs is now known exactly, and it is not a
missing model. This was the last part of the roadmap's targets entry that
could be settled without a target that does not exist yet.

LLVM does not prove a flat address avoids LDS. It reads the address space
recorded on each memory operand, sending `LDS_ACCESS` for a `LOCAL` or
`FLAT` operand and not for a `GLOBAL` one. **An assembly file carries no
such address space**, so P0-5, which reads assembly, cannot tell a global
flat operation from a generic one.

Counting on both counters is the strict reading of that unknown. Strict is
safe in the one direction that matters: more counters pending makes a PASS
harder to earn, never easier, so a wrong PASS cannot come of it. It could
in principle produce a wrong FAIL, on a kernel whose flat operation was on
a global pointer and which therefore waited on one counter only.

On gfx12 the counters are split four ways, so a strict reading would have
to name which two — `loadcnt` plus `dscnt` for a load, `storecnt` plus
`dscnt` for a store — and that pair depends on the same unknown. It stays
refused, and the reason is now the real one rather than a count of
compiles.

Measured: no kernel in this repository emits a flat memory operation at
all. The only `flat_` matches in its fixtures and examples are the
`flat_scratch` register and `flat_workgroup_size` metadata. A test keeps
that measurement honest, so a kernel that ever emits one makes the note be
revisited rather than left standing.

## 0.27.1 — 2026-12-21

### Fixed
Version 0.27.0's build was red. `test_a_copy_node_gets_a_verdict` shells
out to `rkv.py copies`, which runs Lean, and CI runs the frontend pass
**before** it builds Lean. The test reported a missing build as a wrong
verdict instead of saying it was skipping, which every other
Lean-dependent test in the suite already does.

### Changed
The release gate now runs the fast suite twice: once here, and once in a
clean clone with no `lean/.build`. That second run is exactly CI's
starting state.

Locally the build always exists, so the gate could not have caught this.
A clean clone can, and it takes about a minute, so it runs even in
`release --fast`.

That is the third release trap closed by a check rather than by care. The
first was a CI step holding its own copy of a check. The second was a doc
edited after the last test run. This one is a test that needed Lean
without saying so.

## 0.27.0 — 2026-12-20

### Added
**P0-9: every memory-copy node stays inside its buffers.** This is the
ninth spec, and it answers the roadmap's entry on a graph's non-kernel
nodes.

A graph node need not be a kernel. A copy that runs off the end of a
buffer is as wrong as a store that does, and no spec that reads a kernel's
instructions can see it: there are no instructions to read.

The capture library interposes `hipGraphAddMemcpyNode1D` and records the
byte count, the direction, and each pointer's base, size and offset,
resolved through the runtime. `rkv.py copies --trace t.jsonl` decides it:

```
PASS: P0-9 every memory-copy node stays inside its buffers
  2 copy node(s) decided, 0 refused
```

Both sides are asked, because a copy that reads past the end of its source
is a fault even when the destination is large enough. A zero-byte copy is
refused rather than passed: it is not an access, and admitting one would
let a trace claim an empty copy was checked when nothing was.

`RKV/Spec/Copy.lean` holds four new hand-written theorems, bringing the
audit to 159. `copiesFit_sound` is the one a verdict rests on: not that
some node was checked, but that none was missed.

A **host pointer** has no device extent, so a host-to-device copy reads as
`UNDECIDED`. That is a fact about the trace, not about the copy.

A **host callback** node still gets no verdict, and cannot: it runs
arbitrary code on the processor, and nothing in a trace says what it
touches. Saying so is the only honest answer, and the spec says it.

### Changed
The capture library interposes ten entry points, up from nine.

## 0.26.0 — 2026-12-20

### Changed
The `expcnt` gap is bounded from the compiler's source rather than counted.
It used to rest on an observation: six kernels written to force such a
wait, compiled for four architectures, emitted none. A count says nothing
about the next kernel.

Four paths in LLVM's `SIInsertWaitcnts.cpp` reach `EXP_CNT`, and a HIP
compute kernel takes none of them:

| Path | Event | Reaches a compute kernel? |
|---|---|---|
| A buffer or image store | `VMW_GPR_LOCK` | Only before Sea Islands |
| An export | `EXP_GPR_LOCK` | Graphics only |
| A GDS operation | `GDS_GPR_LOCK` | Not emitted from HIP |
| `LDSDIR` | `EXP_LDS_ACCESS` | Graphics only, and a read |

The store path is the one that looks like it should apply. It is guarded
by `vmemWriteNeedsExpWaitcnt()`, which is `getGeneration() < SEA_ISLANDS`:
false for gfx9, gfx10, gfx11 and gfx12 alike. A plain `global_store_dword`
misses it twice over, because it is a `FLAT` instruction and the `FLAT`
branch is taken first, counting on `vmcnt` or `vscnt`.

So the model is not missing a hazard these kernels can have. What is left
to model is a graphics shader, a hand-written GDS sequence, or a Southern
Islands buffer store. The refusal already covers all three, and a kernel
that waits on `expcnt` alone still gets no verdict.

Building the model was considered and set aside at the question that
decides soundness: which registers the counter holds. Marking too many
gives a false fault, marking too few a false pass. The answer is now
written down, so the work is specified rather than guessed.

## 0.25.1 — 2026-12-20

### Fixed
Version 0.25.0's build was red. The README's worked-example count went from
ten to eleven for a Lean example module, which is not a worked example, and
the edit landed after the last test run. The suite checks that count, so
the check existed and simply was not run again.

### Added
`rkv.py release`, which refuses a tree that is not ready: uncommitted
changes, a failing fast suite, a failing audit, or a failing full suite.
`RELEASING.md` writes the steps down.

This is the second release trap closed by a check rather than by care. The
first was a CI step holding its own copy of a check, which cost five
releases. **Run the suite after the last edit, not before it** is the whole
rule, and the gate is the rule as a command.

## 0.25.0 — 2026-12-20

### Fixed
P0-6 called a fault what a reader of a float would not see. Two lanes that
write one byte at one instruction with different bit patterns leave the
byte unspecified, and for an integer that is a fault. For a float the two
patterns may be one number: `0.0` and `-0.0` differ in bits, and so do two
`nan` payloads. P0-6 compared bits and reported a fault.

The contract now carries the stored value's float width per site, read off
the IR, and 0 where the site stores no float. P0-6 reports undecided
rather than a fault when the two patterns are one number. Undecided is the
honest answer, not a pass: the byte's contents are still unspecified, and
a reader of the bytes rather than the float still sees a difference.

Lean's own `Float` and `Float32` decide what one number means, so there is
no second model of IEEE 754 here for the first one to disagree with.
Equality alone is not the test, because IEEE 754 says a `nan` equals
nothing, itself included, which is not what a reader of the byte sees.

The float decision runs in the evaluator, never in the Lean kernel, so the
hand-written count is unchanged at 155. A wrong width cannot turn a fault
into a pass: marking a site as a float only moves a fault to undecided.

### Added
`RKV/Examples/LaneFloat.lean`, a hand-written kernel where two lanes store
`0.0` and `-0.0` to one LDS byte. It measures the three verdicts:

```
0.0 vs -0.0, read as a float    ->  laneConflict   (undecided)
0.0 vs -0.0, read as an integer ->  laneDiffers    (a fault)
0.0 vs  2.0, read as a float    ->  laneDiffers    (a fault)
```

The last line is the point: reading a site as a float does not blind the
checker to a real difference. The kernel is hand-written and labelled as
such, because no compiled kernel in this repository stores two patterns of
one float to one byte.

### Changed
The workflow's budget is 90 minutes, up from 50. Version 0.24.1's run took
about 85.

## 0.24.1 — 2026-12-20

### Fixed
Version 0.24.0's build was red, for the fifth time from the same cause: a
workflow step held its own copy of a check, and a signature change went
past it. The step was "The whole-range verdict must not be vacuous", and
0.24.0 gave `checkKernel` an alignment argument.

Five other steps held copies of the same kind. All six are gone. Every
example's verdict, true and false alike, is now checked in one suite test
and the workflow names it. The workflow holds no Lean probe of its own,
and the suite refuses one that appears: the stale-shape check follows the
probes into the suite, and a new check reads the workflow and fails if a
step starts writing its own.

Six steps also became one, which is five fewer Lean builds on every run.

### Changed
The README's roadmap reads as it should now. The split-K story had become
a long entry under "Not done" describing work that is done, with the
closed entry's body left attached to the next open one. It moved to
"Done, and how it was reached", and its last paragraph no longer says the
loop-carried loads do not bound.

## 0.24.0 — 2026-12-20

### Added
**P0-7 proves the split-K kernel in bounds.** Every access it can
perform, for every work item the launch admits, is inside a buffer. The
kernel is the repository's largest: 40 blocks, 558 registers, two
software-pipelined loops and an LDS double buffer. It was the roadmap's
first open entry, and it is closed.

One access was left after 0.23.0: an LDS read bounded at 8196 bytes of an
8192-byte tile. Its address is `(lx >>> 2 &&& 252) <<< 7 ||| 384`, and no
interval could sharpen it. With `a <= 8064` and nothing else known,
`8063 ||| 384` is `8191`, so 8191 was exact. The bound only improves if
something rules 8063 out, and what rules it out is that `a` is a multiple
of 128.

`AlignEnv` carries that fact, one claim per register: `al.at i = k` says
the register holds a multiple of `2 ^ k`. It is a separate array beside
`Env`, as `BufEnv` is, so every theorem about an interval stays about
exactly what it was about. `alignOf` says what a step's result is
provably a multiple of, and `ivRound` rounds the bound down to such a
multiple.

Only two operations are read, because only two are needed and each is a
theorem:

| | claim | proved by |
|---|---|---|
| `a <<< k` | a multiple of `2 ^ k`, whatever `a` is | `shl_mod` |
| `a ||| b` | a multiple of what both are | `or_mod` |

Everything else claims `2 ^ 0`, which every value satisfies. A claim is
accepted only where the operation justifies it (`al.at dst ≤ alignOf al
op`), a phi's only where every arm justifies it (`checkPhiAlign`), and a
starting value's only where it holds before anything runs (`checkInit`).
`AlignEnv.holds` is then an invariant of the whole run, threaded beside
`Env.holds` and `BufEnv.holds` through `runStep`, `runPhis`, `runBlock`,
`runFuel` and both `rangeSound` and `rangeSoundAt`.

`ivAnd` is sharpened too, and needs no environment: when the second
operand is one value it is a mask, and the bits it clears are bits the
result cannot carry. `lx >>> 2 &&& 252` bounds at 60 rather than 63,
which is 384 bytes once shifted up seven places.

The split-K chain now measures:

| register | claim |
|---|---|
| `lx` | 255 |
| `>>> 2` | 63 |
| `&&& 252` | 60 |
| `<<< 7` | 7680, a multiple of 128 |
| `||| 384` | 8064, still a multiple of 128 |

and the read lands inside its tile. The two loop-carried matrix loads
bound at the figures 0.23.0 gave: counters 2047, shift to 63, both loads
inside their buffers.

`examples/splitk/case.json` now asks for P0-7. It did not while the
kernel was declined, because a spec that declines outranks one that
passes and the headline would have read UNDECIDED.

The audit counts one hundred and fifty-five hand-written theorems, up
from one hundred and thirty-eight.

### Fixed
Two emitter faults, on a path no kernel had reached before: a guard
record wrapped across lines could close its own structure early, because
a field indented less than the first field ends a structure instance and
a record nested in a list does not start at a fixed column; and the
interval literal for a 40-block kernel exhausted the elaborator's
recursion budget. Guard records are now written on one line, and both
emitters raise `maxRecDepth`.

`checkTerm` and `edgeEnv` now ask the same question. `edgeEnv` re-reads
the block's steps on a guarded edge and `checkTerm` compared the
un-re-read refinement, so a certificate tight enough for what the edge
actually delivers was refused.

## 0.23.0 — 2026-12-20

### Added
**A loop-carried address is now bounded, and proved in bounds.** This was
the first open entry on the roadmap.

Version 0.22.0 gave each edge its own environment, so a phi arm is read
where it arrives rather than in the block. That carried the guard onto a
loop's back edge and left one step: the refinement bounds the register
the comparison names, and the value the edge really carries is computed
*from* that register, so it kept the block's own claim.

`reDerive` reads the block's steps again under the edge's refinement.
Each step narrows its destination to the transfer function of its
operands, met with the claim already there, so an edge can only narrow
what the block claims and never widen it.

`reReadable` is the side condition that makes re-reading sound: no later
step may overwrite what an earlier one read or wrote, and no step may
read the register it writes. Static single assignment makes all three
true of compiled IR, and the check asks rather than assuming.
`evalOp_congr` is what the condition buys: an operation depends only on
the registers it names, so one whose operands are unchanged may be
evaluated at the end of the block instead of where it ran.

On a loop shaped like split-K's inner loop, with the counter running
0, 256, ... while `counter < 1792`:

| | claim |
|---|---|
| the block, which must cover the pass that leaves | counter 2047, next 2303 |
| the back edge, which carries the guard | counter 1791, next 2047 |

The address takes `counter >>> 5` times four bytes, which is 252, and
`checkKernelAt` says the load is inside a 256-byte buffer. Four bytes
short it is refused, and without the guard it is refused, so the bound is
one the kernel earned. `lean/RKV/Examples/LoopCarried.lean` evaluates all
of it.

On the split-K kernel itself both loop-carried matrix loads now bound.
The counters reach 2047, the shift divides them to 63, and both loads
land inside their buffers. P0-7 still declines the kernel, and now for a
different access: one LDS read, bounded at 8196 bytes of an 8192-byte
tile. That address is a multiple of 128, which the walk cannot see, so an
`or` folding a small field into a large one keeps 127 bytes it cannot
use. Seeing it needs an alignment claim, which this domain does not
carry.

The audit counts one hundred and thirty-eight hand-written theorems, up
from one hundred and eighteen.

### Fixed
Version 0.22.0's build was red, for the trap this repository has hit
three times now: a workflow step held its own copy of a check. The step
"A guard against a kernel argument must be read" asserted that an
unpinned limit register is refused, which `guard_bound_le` had just made
untrue. The step now names a suite test, and the test covers all three
cases: an upper bound is enough, a claim above the limit is refused, and
no claim at all is refused.

## 0.22.0 — 2026-12-20

### Added
One environment per incoming edge, so a phi can be read in the
environment its own edge sends rather than in the block's.

A block's environment has to cover every pass through it. For a loop that
includes the pass that leaves, so a counter's claim must allow its last
value. `checkPhi` read every arm in that environment, whichever edge the
arm arrived on, and a counter that grows was then unbounded by
construction: the back arm is `counter + 256` against a claim for
`counter`, which no certificate can satisfy however it is written.

`edgeEnv` names what each edge delivers: the guard's refinement on the
edge out of a proved branch, the target's own claim everywhere else.
`checkPhiAt` reads each arm through it. `runBlock_at` carries which edge
control arrived on, and `edgeEnv_subset` shows every edge still delivers
at least the target's claim, so the stronger invariant implies the one
the rest of the proof already used.

On split-K's inner loop the back edge now carries the guard it passed:
the counter is 1791 on it rather than the 2047 the block must allow.
`lean/RKV/Examples/LoopCarried.lean` evaluates that, and the one step
still missing: the refinement bounds the register the guard names, so the
value the edge really carries, `counter + 256`, keeps the block's claim of
2303 instead of becoming 2047.

Three transfer functions were sharpened, each with its soundness proof:

- `ivLshr` divides the bound when the shift amount is pinned to one value
  that its own truncation leaves alone. An amount that is not pinned is
  left alone, because truncation can turn a large claimed shift into a
  small real one, and a smaller shift divides by less.
- `ivOr` takes the tighter of two bounds. The sum always holds; when both
  operands fit in `k` bits so does the or, which gives `2 ^ k - 1`. That
  is the useful one where a small field is folded into a large one:
  `255 ||| 31` is 255, not 286.
- `guard_bound_le` concludes the same bound from a limit register that is
  only bounded above, not pinned. `a < v` with `v ≤ lim` gives `a < lim`.
  Pinning would refuse split-K's `smin K _`, which the walk bounds at `K`
  without knowing which operand wins.

Together the first two turn a counter of 2047 into an address of 252
rather than leaving it at 2047.

### Changed
A run now starts with `prev` past the last block rather than naming the
entry itself. Control reaches the entry from outside, not along an edge,
and no block LLVM emits is its own predecessor. A kernel whose entry
block carries a phi now fails with `noPhiArm` instead of quietly reading
an arm from itself.

The audit counts one hundred and twenty-six hand-written theorems, up
from one hundred and eighteen.

## 0.21.2 — 2026-12-20

### Fixed
Version 0.21.1's build was red. A workflow step strips a case file's
family block to show what one launch hides. That file now asks for P0-8,
which cannot answer without a range, so it reports UNDECIDED and the
headline follows. The step read the exit code and stopped.

The behaviour is right: a spec that cannot answer says so and leaves the
others decided. The step now lets the exit stand, and asserts that P0-8
declines with its reason while P0-1 and P0-3 still answer.

The suite did not cover this path. It does now, so the same red build
cannot come back.

## 0.21.1 — 2026-12-20

### Changed
The roadmap's first entry now names what is actually open. It read "a
whole-range proof, for a range of launches", which P0-8 built in 0.21.0.
What remains under it is the split-K kernel's two **loop-carried** matrix
loads: the address depends on the loop counter, so bounding them needs a
relational claim between the counter and the address, which neither a
number nor a linear form in the arguments can carry. Both P0-7 and P0-8
decline them by name.

The entry's record of a wrong published diagnosis is kept. It said
intervals answer 262144 for either example kernel over any `n`, which is
true and is a limit of intervals rather than of the question; that is now
said, with P0-8's answer beside it.

### Fixed
The README counted "seven specs" and "one hundred and fourteen
theorems". There are eight and 118.

Version 0.21.0's build was red: the two new tests asked for a Lean build,
and the workflow's frontend step does not make one. They now skip their
Lean part there, the way the other Lean-dependent tests do, and still run
every check that is pure Python.

## 0.21.0 — 2026-12-20

### Added, P0-8: in bounds for every launch in a range
Version 0.20.0 proved the reasoning a range needs. Nothing read a
kernel's IR and proposed one, so a range was stated by hand. P0-8 is the
spec that asks it of a real kernel.

A case file declares a `range` beside its family's `values`. `values` is
what P0-7 enumerates; `range` is what P0-8 answers in **one** statement.
Nothing grows with the range's size: `[1, 100000]` costs what `[1, 10]`
costs, which the suite checks by emitting both and comparing.

```
$ rkv.py check --case examples/family/fill_ok.case.json
  p0_8  PASS      P0-8 in bounds for every launch in a range
        - covered every launch with n in 1 .. 100000, as one statement

$ rkv.py check --case examples/family/fill_bug.case.json
  p0_8  UNDECIDED P0-8 in bounds for every launch in a range
        - asked about every launch with n in 1 .. 100000; no launch is
          covered
```

### The separation rests on arithmetic, not shape
`fill_bug` compiles `i <= n` to `icmp sgt i, n` with the branch inverted,
so the store sits on the `else` edge. Reading only `icmp slt` taken would
have declined that kernel for its shape, which proves nothing. Both
shapes are now read, so both kernels are read the same way and the
verdict turns on one term: a strict guard bounds the index at `n - 1`, so
the access reaches `4n` and the `4n` buffer holds it; a guard that is not
strict bounds it at `n`, so the access reaches `4n + 4` and it does not.

The suite checks that the two accesses differ in nothing but the guard.

### What it declines
One varied argument only; a guard against an argument only; no LDS, which
a launch sizes rather than an argument. Each refusal names the access.

The audit grew from 114 hand-written theorems to 118. The emitted
implication needs no compiler axiom at all, because Lean's own kernel
decides the comparison.

## 0.20.0 — 2026-12-20

### Added, the reasoning from a guard to a buffer
Version 0.19.0 proved the comparison a range of launches needs. It did
not prove how a kernel reaches the bounds being compared, so the example
pair's bounds were written by hand.

Three steps now carry it:

1. `guard_refines` reads a guard against an argument. The kernel compared
   the index with a register pinned to argument `n`, and the branch was
   taken, so the index is at most `n - 1`.
2. `gepBound_sound` scales that claim to bytes. An index bounded by `hi`
   at an element size of `scale` reaches at most `hi * scale + off`.
3. `accessFits` compares the result with the buffer.

`guardedAccessFits` runs all three:

```
guardedAccessFits 0 4 0 4 (4n)  =  true   -- i < n, 4-byte store
guardedAccessFits 0 8 0 8 (4n)  =  false  -- 8-byte elements
guardedAccessFits 0 4 4 4 (4n)  =  false  -- one element of slack
guardedAccessFits 0 4 0 8 (4n)  =  false  -- wide access, narrow stride
```

`guardedAccessFits_sound` concludes that the access stays inside the
buffer, with the argument, the register file and the index all left as
variables. The audit grew from 103 hand-written theorems to 114.

### Fixed
`LinB.eval` read its argument list with `vals[i]!`, which panics in
compiled code when the list is shorter than the coefficients. Both reads
are now the total `getD`, so a bound that mentions an argument the launch
does not pass reads it as zero instead of aborting.

### What this does not yet do
The Lean side decides a range. Nothing reads a kernel's IR and proposes
one: P0-7 still enumerates the launches a case file declares, so a range
is stated by hand, as `RKV/Examples/RangeOfLaunches.lean` does, and
`rkv.py check` cannot yet be asked for one. The README and
`docs/specs.md` say so in those words.

## 0.19.0 — 2026-12-20

### Added, bounds that move with a launch's argument
Every bound in `RKV.Spec.Range` is a number, settled before the
certificate is built. That settles one launch, and a list of them. It
cannot settle a **range**: `fill_ok` writes `n` elements into a buffer of
`n` elements, so over a range the address and the buffer both grow and no
constant separates them.

`RKV.Spec.Linear` bounds a register by a linear form in the launch's
scalar arguments. Two such bounds compare without knowing the arguments,
which separates the example pair with `n` left as a variable:

```
accessFits (4n - 4) 4 (4n)  =  true     -- fill_ok,  i < n
accessFits (4n)     4 (4n)  =  false    -- fill_bug, i <= n
```

`accessFits_sound` turns the first into a statement about every `n` at
once. The audit grew from 93 hand-written theorems to 103.

The comparison is sound but not complete. `LinB.le` reads an inequality
term by term, so it declines `2n ≤ n * n` and `n + 100 ≤ 2n`, both true
for large `n`. Declining costs a verdict, never a wrong verdict.

### What this does not yet do
The arithmetic a range needs is proved. The kernel walk that produces
those two bounds is not: P0-7 still enumerates the launches a case file
declares. Until the walk carries linear bounds instead of numbers, a
range is decided by hand, as `RKV/Examples/RangeOfLaunches.lean` does,
and not by `rkv.py check`. The README and `docs/specs.md` say so in those
words.

### Fixed
The suite spelled 103 as "one hundred three". It now reads numbers aloud
the way the README writes them.

## 0.18.3 — 2026-12-20

### Fixed, two statements the releases had overtaken
The roadmap's first entry still said P0-7 was done "for one launch". It
covers every launch a case file declares, as of 0.18.0. What is not done
is a *range*, such as every `n` from 1 to 100000, which is relational
rather than a matter of enumeration.

The probe write-up still said the Lean side could not find a certificate
and that split-K got no verdict. The frontend finds one, and split-K gets
an answer: a refusal naming the loop-carried load.

## 0.18.2 — 2026-12-20

### Fixed
Version 0.18.1's build was red for the same reason 0.13.0's was: the
workflow held a second copy of a check this suite makes, and only this
suite's copy had been updated. A step about P0-7 still asserted the notes
0.18.0 removed.

Four steps now name one of the suite's tests instead of asserting in their
own Python, so the check lives in one place and the step still says which
claim it is about. `tests/run_tests.py --only <name>` runs one test.

The suite now reads the workflow and refuses a step that mentions P0-7 and
keeps its own copy of a verdict. The rule is narrow on purpose: the older
steps assert verdicts too, but each is the only copy of its check and so
cannot drift from another.

## 0.18.1 — 2026-12-20

### Fixed
Version 0.18.0's build was cancelled rather than failed. The job's budget
was 30 minutes and it used exactly that, stopping part way through the
P0-7 steps. The suite alone now takes about 19 minutes on a runner, and
the named steps add roughly ten, so the budget is 50.

## 0.18.0 — 2026-12-20

### Added, P0-7 covers every launch a family declares
A case file with a `family` block declares several launches, and the
verdict has to cover each of them. Version 0.16.0 built one certificate,
for the base launch, and said so in a note. That was honest but thin: a
P0-7 PASS could sit beside a P0-1 FAIL on one kernel, and the report had
to explain that the two had decided different launches.

Each member now gets its own certificate, its own guards and its own
kernel, with that member's argument values. A member the analysis cannot
bound declines the whole spec and names it, because a verdict over a
declared set means every member of it.

### The two specs now agree
On the family pair this separates the two kernels exactly, which is what
the roadmap has claimed all along.

| | P0-1 | P0-7 |
|---|---|---|
| `fill_ok`, `i < n` | PASS, 7 launches | PASS, 7 launches |
| `fill_bug`, `i <= n` | FAIL at n=1 | UNDECIDED at n=1 |

Both point at the same launch and the same store. `fill_bug` is bounded
only at n=64 and n=128, the exact multiples of the block size where the
index never reaches the limit and the bug is invisible.

### Removed
The notes 0.16.0 added to explain that a P0-7 PASS and a P0-1 FAIL were
about different launches. They are not about different launches any more.

## 0.17.0 — 2026-12-20

### Added, widening, so the walk settles on a kernel with a loop
The interval lattice has no finite height: a loop that adds one each round
raises a bound forever. Without widening the walk spent its whole budget
on the split-K kernel and concluded nothing.

A bound still rising after 25 passes over one block is now given up on.
That number is measured, not guessed. On split-K, 40 blocks and 22320
claims:

| Passes before giving up | Claims given up | Time |
|---|---|---|
| 3 | 61.4% | 0.14s |
| 12 | 25.2% | 0.31s |
| 25 | 3.7% | 0.61s |
| 200 | 3.7% | 4.89s |

Past 25 the precision stops improving and only the cost rises. The 836
claims left are the loop-carried addresses, which no number of passes will
bound.

### Added, a refusal with a reason, before any Lean is written
P0-7 now checks in the frontend whether the certificate it would propose
can put every access inside a buffer, and declines with the reason when it
cannot. On split-K the tool reports

    UNDECIDED  block 4, load: the offset is not bounded, which is what a
               loop-carried address looks like

which is the limitation this project has documented all along, now
reported by the tool rather than asserted in a document.

Declining early also matters because the certificate it would otherwise
emit is 40 blocks by 558 registers. Lean ran out of recursion depth on
that literal before deciding anything, and reported ERROR rather than
UNDECIDED, blaming the tool for a kernel it had merely declined to bound.

### The flagship example does not ask for P0-7
Asking would downgrade split-K's headline verdict from PASS to UNDECIDED,
because a spec that declines outranks one that passes, and nothing is
wrong with that kernel: P0-1, P0-2, P0-4 and P0-5 all pass on it. The
suite and the workflow ask on a copy of the case file instead, so the
refusal is still exercised on every run.

### Fixed
One spec refusing took every other spec down with it. A P0-7 refusal
reported P0-1, P0-2, P0-4 and P0-5 as UNDECIDED too, which would have hid
a real counterexample behind an analysis that merely declined. The tool
now drops the spec the error names and emits the rest.

## 0.16.1 — 2026-12-19

### Fixed
Version 0.16.0's build was red. The suite checks that the README states
the theorem count in words, and Markdown wraps at about 76 columns, so
"ninety-three theorems" landed across a line break: absent as a literal
while reading perfectly. The roadmap paragraph was edited after the last
suite run, so nothing caught it before the tag.

The checks now read the README with its line breaks flattened, so a phrase
they grep for cannot be defeated by wrapping.

## 0.16.0 — 2026-12-19

### Added, P0-7 as a spec the tool can run
`rkv.py check` can now be asked for `p0_7`. A case file requests it the
way it requests any other spec. The tool builds a certificate from the
kernel's KIR and the launch, writes it into the generated Lean, and
reports a verdict.

P0-7 does not run the kernel. It checks a certificate, and `rangeSoundAt`
turns a certificate that holds into the claim that every work item the
launch admits stays inside a buffer, whether 64 or 64 million. P0-1 runs
the kernel and decides the work items it walks. The two divide the work,
and `docs/specs.md` now has a section saying how.

### A false is never a counterexample
P0-7 reports UNDECIDED, never FAIL. A false says the analysis could not
bound every access, which is a statement about the analysis: a kernel it
cannot bound may be perfectly correct. P0-1 is the spec that returns a
real counterexample. The emitted theorem is conditional on the certificate
checking, so the generated module compiles either way and nothing is
blamed on the kernel.

### The scope, which the report now states
A certificate covers the launch the case file states and no other. On a
case file with a `family` block, P0-1 may fail on a member P0-7 never
looked at, so a P0-7 PASS can sit beside a P0-1 FAIL on one kernel
without contradicting it. Each verdict now names the launch it covers,
and both say plainly that the other decided a different one.

`examples/family/fill_bug.hip` is the case: at one block of 64 with
`n = 64` the index never reaches 64, so the kernel really is in bounds
and P0-7 passes, while P0-1 fails on the family's `n = 1`.

## 0.15.0 — 2026-12-19

### Added, the rest of the address arithmetic
A transfer function that stopped at add and multiply claimed nothing about
a real address. The split-K kernel's addresses are built from 13 shifts,
11 ors, 3 right shifts, 3 ands and 24 sign extensions, and only 5 adds.

`transfer` now covers a subtraction, a bitwise and, or, a left shift, a
right shift, the four minimum and maximum operations, and the three casts,
each with its soundness theorem. Most need no width guard, because
truncation only ever shrinks. The two that can wrap before truncation, a
left shift and a subtraction, are refused where they would.

### Added, the whole check on a kernel this repository compiled
`examples/family/fill_ok.hip` is two lines of HIP. Clang turns the index
into a shift, an add, a signed compare against the argument `n`, a sign
extension and a `getelementptr`. `lean/RKV/Examples/FillOk.lean` carries
the frontend's own KIR for that file, register numbering and all, with a
certificate that `checkKernelAt` accepts: every access the kernel can
perform, for every work item two blocks of 64 admit, is inside `out`.

### Added, the certificate emitter
`frontend/range_cert.py` builds a certificate from a kernel's KIR and its
launch. It mirrors the Lean checker, including the `sel` walk a compiled
conjunction needs, and emits Lean.

Lean alone decides whether a certificate holds. This module only proposes
one, so a mistake in it cannot become a wrong PASS: a proposal Lean
rejects reads as the analysis declining to answer. A `false` from P0-7 is
never a counterexample; finding a real out-of-bounds access is P0-1's job,
which runs the kernel.

### Fixed
`ivLshr` divided its bound by a constant shift amount. That was wrong: the
shift amount is itself truncated to the operation's width, so a claim of
"shift by `k`" does not mean the hardware shifts by `k`, and a smaller
shift divides by less. The bound now simply stands, which is sound because
a right shift never raises a value.

Version 0.13.0's build was red. The workflow held a second copy of a Lean
snippet that still used the old `GuardTab`, which this suite's copy had
been updated for and the workflow's had not. The suite now reads the
workflow and refuses a stale snippet.

## 0.14.0 — 2026-12-19

### Added, the limit a kernel really compares against
A kernel guards its indices against its own arguments, not against
constants: `if (i < n)` compares a register against a register. Across
this repository's examples every `icmp slt` compares two registers, so
0.13.0's guard, which accepted only a literal limit, would never have
fired on a real kernel.

A guard may now name the register the comparison read. That register is
only a limit if the certificate pins it to exactly one value, which
`guardOk` requires: without it the comparison would be against whatever
the register happened to hold.

`provesGuard` now checks that the block writes none of the registers the
guard reads after the comparison, the limit register included, and
`Guard.distinct` keeps the flag separate from both operands so the
comparison cannot clobber what it compared.

`lean/RKV/Examples/ArgFits.lean` is the worked case, with the unpinned
limit register beside it, refused.

## 0.13.0 — 2026-12-19

### Added, the guard a real kernel writes
`if (r < M && c < N)` does not survive compilation as two branches. It
becomes two comparisons combined by a `sel`, feeding one branch, so the
register the branch reads is neither comparison's result. Reading only
that register bounds nothing, which made 0.12.0's guard support
inapplicable to the kernels it was built for.

`forcedNz` walks the block backwards from the branch's register and
collects what a non-zero flag forces to be non-zero. Backwards is the
order in which each fact becomes available, because a `sel` is written
after the comparisons it combines.

`growForced_sound` carries the argument. A `sel` whose false arm is zero
is non-zero only when its condition and its true arm are both non-zero,
and the `leaves` conditions keep each fact true at the branch rather than
only where it was learned. `runStepList_append` splits the run where the
walk splits the block.

The audit now passes 84 hand-written theorems, up from 80.

### Changed, several guards per branch
`GuardTab` holds a list of guards per block rather than one, because a
conjunction proves one bound per comparison. `refineEnvs` folds the
refinement over the list, and every guard must be forced, usable and
proved before any of them applies.

### Added, the comparison a kernel is actually written with
A guard now records whether the kernel compared signed, and signed is the
default. Clang emits `icmp slt` for a plain `int` index: across this
repository's examples the IR holds 44 `slt` and no `ult`, so an
unsigned-only guard would never have fired on a real kernel.

Both of `guard_bound`'s width conditions are now stated against the sign
bit rather than the width. A value at or above `2 ^ (w - 1)` is negative
to a signed comparison: it would compare below the limit while being far
above it, which is exactly the unsound bound this tool must never give.
`guardOk` refuses such a range, and refuses such a limit.

### Fixed, the probe keyed arguments by position
`docs/probes/range_probe.py` keyed each argument's range by its position
in the parameter list rather than by the register the steps name. The two
agree today, because the parameters are the first values the frontend
numbers, but nothing in the KIR says they must, and a mismatch would read
one argument's range as another's. The split-K run is identical byte for
byte after the change.

### Added, the worked case
`lean/RKV/Examples/ChainFits.lean` holds `lx < 64 && ly < 4` as the
compiler leaves it. Both comparisons are read. Dropping either guard is
refused, and so is a guard whose flag the branch does not force. Those are
evaluations by `native_decide`, Class B, and none is counted among the
hand-written theorems.

## 0.12.0 — 2026-12-19

### Added, P0-7 reads the kernel's own guard
`rangeSoundAt` is proved. It is the per-block version of the whole-range
verdict: each block has its own environment, and the guard is applied on
the edge out of the branch that proves it. A kernel that stays in bounds
only because it checks its own index now gets a verdict rather than a
refusal.

Refining on the edge, rather than inside the block, is what avoids
computing dominance. A block reached from two predecessors gets whatever
both edges deliver, and the check demands that each edge's outgoing claim
fit the successor's incoming claim.

The audit now passes 80 hand-written theorems, up from 64.

### Added, the three links from a flag to a bound
A branch tests a flag, and a flag bounds nothing on its own. Each link is
a fact about one execution, so each is proved:

- `runStepList_untouched` — nothing between the comparison and the branch
  wrote either register.
- `provesGuard_sound` — the flag the branch tests really is that
  comparison's result, and the operand really is what was compared.
- `guard_bound` — a true flag bounds the register. Both width conditions
  are needed: the value must already fit the comparison's width, or `zx`
  would compare something other than what the certificate bounds, and so
  must the limit.

### Added, the register file's size
A read past the end of the file comes back as the default, so a guard
about a register outside it would be a claim about a zero that nothing
wrote. `writeBack_size`, `runStep_size`, `runStepList_size` and
`runBlock_size` establish that nothing ever changes the size, and
`guardOk` requires the register to be inside the file.

### Added, evidence that the refinement does any work
`lean/RKV/Examples/GuardFits.lean` holds a kernel whose 256 work items
write a 256-byte buffer only because it tests `lx < 64`. The certificate
checks. The same certificate with no guard claimed is refused, and so is
one naming the wrong register, and so is a buffer that is really too
small. Those are evaluations by `native_decide`, Class B, and none is
counted among the hand-written theorems.

## 0.11.0 — 2026-12-19

### Added, P0-7 decides a whole range of launches
`rangeSound` is proved. A kernel whose certificate checks performs no
access outside its buffers, for every work item the launch admits:

    checkInit k e b = true →
    checkKernel k sb e b sizes = true →
    ∀ c, c.within sb → ∀ fuel evs,
      run k c fuel = .ok evs →
      ∀ i, i < evs.size → checkEvent k sizes c evs[i]! = .ok ()

This is the quantifier roadmap entry 1 asked for. It is one theorem rather
than one `native_decide` per input, and the audit reports it with no axiom
beyond Lean's own. The audit now passes 64 hand-written theorems, up
from 42.

Three parts had to be built for it.

`BufEnv` carries a buffer tag per register. An interval bounds an offset
and says nothing about which buffer it reaches, while an access is in
bounds only relative to one buffer's size, so the certificate has to claim
both. This was not visible until the access check was attempted.

`SymBounds` and `Ctx.within` carry the launch. A kernel indexed by `lx`
has no bound at all if `lx` may be any 32-bit number, so quantifying over
every context the type allows would have produced a theorem that is true
and verifies nothing. `Ctx.within_default` proves every context satisfies
the default bounds, since `evalOp` truncates to 32 bits.

`checkAccess_sound` is stated against `checkEvent` from the bounds spec,
not a second definition of "in bounds" that might differ from it.

### Added, evidence that the verdict is not vacuous
A `checkKernel` that answered `false` always would satisfy `rangeSound`
and verify nothing. `lean/RKV/Examples/RangeFits.lean` is the evidence
against that reading: a worked kernel, launch and certificate that check,
with four variants that do not, including a buffer one element too small
and a certificate that understates its own range. Those are evaluations by
`native_decide`, Class B, and none is counted among the hand-written
theorems.

### Changed, what a buffer claim means
A buffer claim says where a register points *when it points at all*, so a
register holding a plain integer satisfies any claim. Every register
starts as an integer and only later becomes a pointer; demanding exact
equality at every state made any such claim false before its first
assignment, and no certificate could be written. Allowing the integer
costs nothing, because `runStep` refuses an access through one before
pushing any event.

### Still open
A single certificate cannot express a guard. A kernel that needs its own
guard read to stay in bounds fails the check and gets no verdict rather
than a wrong one. The probe in `docs/probes/` already does the per-block
refinement; the Lean side of it is a precision improvement, not a
correctness prerequisite.

## 0.10.2 — 2026-12-19

### Added, P0-7's proof core in Lean
The range analysis has started crossing from a Python probe into Lean.
`lean/RKV/Spec/Range.lean` holds a transfer function per operation, each
with the theorem that makes it sound against the KIR's own semantics. The
audit now passes 26 hand-written theorems, up from 12.

The refusals are the substance, because an under-approximation is the one
error this tool must never make, and the KIR's arithmetic wraps:

- `evalBin` truncates to `w` bits, so a bound proved against 2^64 says
  nothing. A 32-bit add whose sum reaches 2^32 is refused. It really wraps
  to zero, and no interval over the naturals holds a value below its own
  operands.
- A width past 64 is refused too. `zx` is the identity there, so the result
  still wraps at 2^64 and a bound below 2^w proves nothing.
- `gep` sign-extends its index. An index reaching its sign bit is refused,
  because `sx` reads it as a value near 2^64. Taking 2^31 as an index and a
  scale of 4 really gives 18446744065119617024.

Each refusal is paired in the suite with the evaluation showing it is
needed rather than cautious. Soundness is enforced by Lean itself, not by
the tests: weakening `ivAdd` to accept a wrapping sum makes the module fail
to build, since the theorem is stated against `evalBin`.

Proved, with no axiom beyond Lean's own: `wmask_toNat`, `zx_id`, `sx_id`,
`ivAdd_sound`, `ivMul_sound`, `ivConst_sound`, `ivMeet_sound`,
`ivJoin_sound_left`, `ivJoin_sound_right`, `ivLtRefine_sound`,
`ivGep_sound`, `ivOpd_sound`, `Iv.holds_none`, `toNat_lt`.

Two theorems above the per-operation ones carry the structure.
`transfer_sound` says the claim for any operation contains whatever
`evalOp` really produces, the unmodelled operations included, since those
claim nothing. `checkStep_sound` is the induction's step case: a checked
assignment preserves the whole certificate, because the write lands where
the claim was verified and every other register keeps the claim it already
satisfied, including out of range where the write is dropped.

Getting there removed a side condition that would have spread. `rd` reads
an out-of-range register as the default value, so `Env.holds` quantifies
over every index rather than only those in range. A checker carrying "every
read is in range" would have had to thread it through every proof, and
demanding it up front costs the certificate nothing, since `none`
satisfies it.

`block_steps_sound` folds the step case over a block, and is stated
against the `Array.foldlM` that `runBlock` performs rather than a
list function defined nearby. That took a bridge lemma, `array_fold_eq`,
and it was worth insisting on: without it the result would be about this
file's own code instead of the tool's.

The phis are covered too. A certificate cannot know which predecessor an
execution arrived from, so `checkPhi` demands that every arm's claim fit
the destination's, and `runPhis_sound` is stated against `runPhis` itself,
through `writeBack` and the fold that collects the pairs.

Still missing, and this is not a verdict yet. Writing the access check
found the third item, which was not obvious before:

- The terminator's refinement on a branch, where a guard enters. It needs
  one environment per block, and the branch condition traced back to the
  comparison that defined it, since a non-zero flag bounds nothing by
  itself.
- The induction across blocks, over `runFuel`.
- A buffer tag per register. `Iv` bounds a `Val`'s offset and says nothing
  about which buffer it points into, while an access is in bounds only
  relative to one buffer's size. The certificate has to claim both, and
  the probe already tracks them apart.

The certificate
design is why this is tractable at all. Verifying an abstract interpreter
means proving a fixpoint correct; checking its output is one local test
per step, which is
what these theorems discharge.

### Counts
- 450 tests, up from 435.
- CI is 33 steps, up from 32.

## 0.10.1 — 2026-12-19

### Fixed, the range probe's write-up named the wrong cause
0.10.0 reported that interval analysis reads the split-K kernel's stores as
reaching byte 131840 of a 131072-byte buffer. That figure is right. The
reason given for it was not: it was published as a non-relational limit, on
the strength of the stores being a 4x4 tile.

The actual cause is that the probe is path-insensitive. `splitk.hip` guards
its edge stores with `if (r < M && c < N)`, and the probe ignores that
branch, so it reads every store as if the kernel never checked its indices.
Under the guard the same arithmetic gives `16384*1*4 + 128*127*4 + 127*4`,
which is 131068, plus a 4-byte store: exactly the buffer.

This matters because it changes what the roadmap entry claims. It said a
whole-range verdict needs a per-kernel symbolic argument. What the probe
shows is that an interval reading needs to respect a branch, which is
ordinary. The entry now stays open on effort rather than on impossibility.

It is still more work than it sounds, and the attempt is why. The guard does
not survive compilation as a comparison: `r < M && c < N` becomes a `sel`
chain feeding one branch, so a predicate must be decomposed first, and a
fact true on one block must not be applied to another. A patch that
decomposed the chain correctly but narrowed a single shared environment made
the analysis strictly worse, taking sixteen bounded stores to one. It was
reverted rather than kept as broken code.

The suite now checks that both documents name the guard as the cause and
that the guard is still in the kernel, so the explanation cannot drift back
or go stale.

### Added, the graph join is verified on a real device
0.10.0 shipped the join with a stated gap: a graph had never been built,
instantiated and run through the capture library on real hardware. A GPU
freed up, so it has been.

On an MI50 under ROCm 7.14, a program that adds a kernel node, instantiates
the graph and launches it twice produced a trace holding all four records
the join needs, with the graph handle agreeing across the node and the
instantiate record. `rkv.py capture` reports `run 2 time(s)` from it, and
the node's grid and block survive as `grid [4, 1, 1] block [64, 1, 1]`,
which is what the program set.

The kernel wrote the same results with and without the library preloaded, so
the interposition is transparent. The trace is kept as
`tests/fixtures/capture_graph_device.jsonl`, and the suite joins it, so the
hand-written fixtures now prove the join reads what it is given and this one
proves the library writes what the join expects.

The caveat is removed from the README and from `host/README.md`.

### Added, respecting the guard bounds the kernel inside its buffer
Having found that the probe ignored `if (r < M && c < N)`, the next question
was whether respecting it would help. It does, completely.

`range_probe.py --guards` keeps an environment per block, refines on the
edge out of a branch, and joins at merge points. On the split-K kernel it
bounds all sixteen stores at 131072 of a 131072-byte buffer, and the 4x4
tile comes out cleanly, each row 512 bytes apart and each column 4. The
stores are proved in bounds.

It stays an over-approximation, which is what keeps it sound: the kernel
reaches 130292 and the analysis concludes 131068 plus a 4-byte store. The
780-byte slack is now inside the buffer rather than past it.

So intervals were never the obstacle. This roadmap entry has now had two
wrong reasons, and both pointed away from the thing that worked: the first
said a whole-range verdict needs a per-kernel symbolic argument, and the
second said the domain was too weak. An interval analysis that respects a
branch bounds this kernel.

The entry is still open, and now for a reason that can be worked through
rather than argued about: a Python probe proves nothing the Lean kernel has
checked. Every transfer function needs its soundness argued in Lean, and so
does the edge refinement.

The suite and CI run both readings and check the relationship between them,
not just the figures: the guard may only tighten the answer, and the result
must stay at or above what the kernel really reaches. An analysis that dipped
below 130292 would be calling an access safe that it had not accounted for.

### Measured, the roadmap entry has two halves and one is still open
Bounding a concrete launch is not a whole-range verdict, and the `family`
pair measures the difference. `fill_ok` guards with `i < n`, `fill_bug` with
`i <= n`, a one-element overrun.

At a concrete `n = 64` the guarded analysis is exact and catches the bug:
the buffer is 256 bytes, `fill_ok` stops at 256, `fill_bug` reaches 260.

Over any `n` from 1 to 100000 both answer 262144. The analysis can no longer
tell the correct kernel from the buggy one. The buffer is `n` elements, so
the bound and the thing it must beat move together; intervals take `n` at
its largest for the guard and leave the buffer symbolic, relating nothing to
anything. At `n = 1` the buffer is four bytes and the guard admits one
thread, and interval reasoning over a range keeps neither fact.

So the entry splits cleanly. A concrete launch needs an interval analysis
that respects branches, which now exists in the probe. A range of launches
needs the offset related to the buffer size symbolically, which is the
relational argument the entry named first and which is untouched.

This also places the two wrong reasons. "Non-relational limit" was the wrong
explanation of the 131840 figure, which was a skipped guard. It is the right
description of the range half. Both readings were partly right and each was
applied to the wrong half.

The suite and CI run both measurements, so the day a range of launches does
separate the pair, the roadmap is out of date and the tests say so.

### Counts
- 435 tests, up from 416.
- CI is 32 steps, up from 29.

## 0.10.0 — 2026-12-19

Four roadmap items were open. Two were open because nothing had tested
the claim behind them, and both are now settled by compiler output. One
asked for something the graph API was said not to carry, and it does carry
it. The fourth was tested and stays open, with a number instead of a claim.

### Added, a wait on expcnt alone is refused
- `expcnt` is not modelled, and a wait that names it and nothing else now
  refuses the kernel instead of recording a step that waits for nothing. A
  wait that also names `vmcnt` or `lgkmcnt` is still read for those.
- `tests/fixtures/expcnt_only.s` and its case file are the worked case.

The counter orders a write's data register against reuse, which is not the
hazard P0-5 asks about, so dropping it from a combined wait loses nothing.
Dropping it from a wait that names nothing else is different: the step then
waits for no counter, and nothing in the WIR tells that from a real wait.

Twelve compiles bound the case. Six kernels written to force such a wait — a
store with its data register immediately overwritten, a store-and-recompute
loop, an LDS write with the data register reused, eight stores in flight
under register pressure, volatile stores, and a `float4` store with its
registers overwritten — emitted no `expcnt` wait on gfx906, gfx1030, gfx1100
or gfx1200. The suite asserts no checked-in ISA has one either, so the
refusal covers a case that does not arise here rather than a common one.

### Added, a graph run is tied to the parameters it uses
- Three more interposed entry points, nine in all: `hipGraphInstantiate`,
  `hipGraphInstantiateWithFlags` and `hipGraphLaunch`. They launch no kernel
  and are hooked for their handles.
- A kernel node now records the graph it was added to, so the three join:
  node to graph, graph to executable graph, executable graph to run.
- `rkv.py capture` reports the result.

```
graph    : node of graph 777, run 2 time(s)
```

and, for parameters that were set but never executed:

```
graph    : node of graph 777, run 0 time(s)
           these parameters were built but never run
```

The handles are pointers in the captured process. They mean nothing outside
it, are written as opaque numbers, and are never dereferenced. A node handle
is an out-parameter, so `hipGraphAddKernelNode` now records after the real
call and only when it succeeded: a handle from a failed call would tie a run
to parameters that were never installed.

Checked against ROCm 7.14: the library builds clean with `hipcc`, all nine
entry points export, and the three new function-pointer types match HIP's
own prototypes. A graph has not been built and run through the library on a
real device, and the documentation says so; the join is exercised against
the test stub and hand-written traces.

What is still left out is everything that is not a kernel. A graph holding
memory copies or host callbacks is read for its kernel nodes only.

### Added, a probe directory, and the measured reason item 1 stays open
- `docs/probes/range_probe.py` runs interval analysis over a KIR the tool
  produced, to test the obvious way to close the whole-range roadmap item.
- `docs/probes/README.md` states the question, the answer, and the three
  wrong readings it took to get there.

The answer is that interval analysis bounds sixteen of the split-K kernel's
eighteen accesses and still cannot be used. The kernel's highest byte is
130292 and the `dst` buffer is 131072. Intervals conclude 131840, which is
768 bytes past the end, so the analysis would call a correct kernel out of
bounds.

The sixteen stores are a 4x4 tile, so each thread writes at its own base
offset plus 0 to 1548 bytes. Intervals add the largest base to the largest
tile offset, and no thread attains both: a thread near the top of its base
range is by construction near the bottom of its tile. That correlation is
what a non-relational domain drops.

So the roadmap entry is confirmed rather than overturned, now with a number.
The suite and CI re-run the probe and check that both documents still quote
the figures the argument turns on.

### Added, the target family rule is measured, not assumed
- A target's wait-counter family is decided from its prefix, so a chip
  nobody compiled would still be given a model. The same fence kernel was
  compiled for twelve targets to check that rule.

| Family | Targets compiled | What they inserted |
|---|---|---|
| gfx9 | gfx906, gfx908, gfx90a, gfx942, gfx950 | `s_waitcnt lgkmcnt(0)` |
| gfx10 | gfx1010, gfx1030, gfx1100, gfx1101, gfx1151 | that, and `s_waitcnt_vscnt null, 0x0` |
| gfx12 | gfx1200, gfx1201 | `s_wait_kmcnt 0x0` and `s_wait_storecnt 0x0` |

Every target inside a family produced identical waits, and none crossed a
boundary. gfx950, the newest CDNA part, and gfx1151 are therefore covered by
evidence rather than by a prefix that happens to match. The suite holds the
table and asserts both halves: each measured target maps to its family, and
an unknown target, including gfx8 and anything at gfx13 or beyond, still
refuses rather than being read with the wrong counter model.

### Counts
- 416 tests, up from 355.
- CI is 29 steps, up from 26.

## 0.9.0 — 2026-12-19

P0-6 could find two lanes writing one LDS byte and could not say whether
that was a fault. It can now. The stored value travels with the store, so
two lanes are compared rather than guessed at, and the roadmap item that
said a verdict was impossible is closed for every value the frontend can
translate.

### Added, P0-6 decides a lane conflict from the values
- The KIR's `ldsStore` carries the stored value when the frontend can
  translate it. P0-6 compares two lanes directly instead of reasoning about
  their dependence: equal is a broadcast and passes, different is a **FAIL**
  with both values in the brief.
- `examples/lane-conflict/lane_int.hip`, `lane_same.hip` and `lane_fold.hip`
  are the three new cases.

`lane_fold.hip` is the one that matters. It stores `t / 1000`, which reads
the lane id and is 0 for every lane of a 64-lane wavefront: the kernel the
documentation cited to argue dependence cannot license a FAIL. The compiler
folds it to `icmp ugt` plus `zext`, the slicer translates both, and P0-6
now passes it by comparing the values. Judging it on its dependence would
have called a correct kernel a fault, so comparison runs first and
dependence is only a fallback that can grant a PASS.

The six kernels in `examples/lane-conflict` now separate completely:

| Kernel | Stores to one byte | Verdict |
|---|---|---|
| `lane_ok` | no, a byte each | PASS |
| `lane_same` | `n` | PASS |
| `lane_fold` | `t / 1000` | PASS |
| `lane_uniform` | `(float)n` | PASS |
| `lane_int` | `t` | FAIL |
| `lane_conflict` | `(float)t` | UNDECIDED |

`value` is the contract's one optional field. A value the slicer cannot
translate is left out rather than refused, so a float store does not cost a
kernel its other five verdicts, and P0-6 reads an absent value as unknown.

The slicer marks a stored value in a pass of its own, before register slots
are handed out. Marking it during emission leaves it without a slot;
`lane_fold` is what caught that, because its value is in the slice for no
other reason.

### Added, P0-6 proves a broadcast safe
- A site where the stored value reads no lane id now **passes** instead of
  being reported. Every lane stores one thing, so the byte holds it
  whichever lane wins. `examples/lane-conflict/lane_uniform.hip` is one, and
  P0-6 passes it.

The two directions are not symmetric, and only one of them is closed.
Lane-invariance settles the safe side outright. Lane-dependence settles
nothing: `t / 1000` reads the lane id and is 0 for every lane of a 64-lane
wavefront, so reading one is not writing a different one, and that site
stays UNDECIDED with the dependence in its brief.

What counts as proof is narrow on purpose. The walk goes through
conversions, which are plain functions of their operands, and stops at
everything else. Arithmetic is deliberately absent: `fadd` is a function of
its operands under the default floating-point environment, and nothing here
has checked these kernels are compiled under one, so it is not assumed. A
site the frontend said nothing about reads as `unknown`, so a missing entry
is never a pass.

The parser keeps an unmodelled instruction's opcode name alongside its
operands, which is what lets a conversion be told from something that may
not be a function of its operands at all.

### Fixed
- Three statements described the old behaviour and now do not:
  the decision table in `docs/specs.md`, the P0-6 paragraph in
  `README.md`, and the `ldsStore` row in `docs/kir.md`.
- Every lane kernel with a case file must now be named in both
  documents, and the three whose verdicts carry the argument must
  appear in the spec table with the verdict the suite asserts.

### Counts
- 355 tests, up from 314.
- CI is 26 steps, up from 24. The two lane steps are one step
  that checks all six kernels.

## 0.8.0 — 2026-12-18

gfx12 was refused. It is now a checked target, which makes three
wait-counter families. Spec P0-6 fills the gap P0-4 documented, a case file
may now name a family of launches rather than one, graph nodes are captured,
and two paths that nothing exercised no longer fail for the tool's own
reason.

### Added, launch families
- A case file may name a set of launches with a `family` key. P0-1, P0-2,
  P0-3, P0-4 and P0-6 then cover every member of that set. P0-5 needs none
  of it: it already holds for every launch.
- `examples/family` holds two kernels one character apart that a single
  launch cannot tell apart.

This is bounded enumeration, not quantification, and the report says so in
those words: a PASS prints the launches it covered and the line "a declared
set, not a range: nothing is claimed for a launch outside it". The
whole-range proof stays on the not-done list, because it is still not done.
Proving a spec for every `n` needs a symbolic argument per kernel rather
than a decision per launch.

What it buys is the launch a single case cannot reach. A guard written
`i <= n` instead of `i < n` is correct at n=64 with a block of 64: the grid
is one block, `i` never reaches 64, and the broken guard is never asked the
question it gets wrong. At n=65 the grid is two blocks and the kernel writes
past the region. The example shows a single launch passing the broken kernel
and a family of two failing it.

Varying an argument moves the grid and the region with it in a
kernel-specific way, so the case file names a rule from a fixed set:
`same`, `blocks_for(<arg>)`, `same_as(<arg>)` and
`bytes_for(<arg>, <bytes>)`. There is no expression language. A rule the
tool does not know is refused, and so is a rule naming an argument the sweep
does not vary, because following a second argument would mean guessing how
the two move together.

Argument values live in `Kernel.init` rather than in `Launch`, so a member
carries a whole parameter set, each rendered through the same functions a
single launch goes through. One `native_decide` covers the family, and
`List.findSome?` stops at the first failure, so a family whose first member
is broken costs one launch rather than all of them. The counterexample
carries the member's label.

### Added, P0-6 says what the lanes store
- A lane conflict's brief now ends with whether the stored value reads a
  lane id, which the frontend answers by walking the same def-use graph it
  walks to decide what moves an address.

The verdict is unchanged, deliberately. Dependence over-approximates
difference: `t / 1000` reads the lane id and is 0 for every lane of a
64-lane wavefront, so a FAIL on dependence alone would blame correct
kernels. The other direction is sound, and two compiles showed it buys less
than it looks:

- A constant broadcast does not survive `-O2`. The optimiser forwards the
  constant, deletes the shared array, and writes the constant straight to
  global memory, so the textbook legal broadcast never reaches the IR.
  `examples/lane-conflict/lane_bcast.hip` records it.
- A uniform write survives when the read is at a lane-varying index, but its
  value goes through `uitofp`, which the slicer does not model. An unmodelled
  instruction need not be a function of its operands at all, so the walk
  reports that it could not tell rather than claiming a broadcast. Proving
  invariance there needs a list of opcodes known to be pure.
  `examples/lane-conflict/lane_uniform.hip` records it.

So the dependence is reported and not acted on. An UNDECIDED with no detail
tells a reader nothing about which way to look; this one does.

The parser now keeps an unmodelled instruction's register operands, because
the question is about the graph rather than about the instruction. This
cannot widen what gets translated: the slicer refuses an unmodelled
instruction before traversing it, and the suite checks that an address
depending on a float conversion is still refused.

### Added, a README for every example
- The five oldest examples had none: `splitk`, `splitk-bug`, `splitk-race`,
  `barrier` and `barrier-bug`. Each now states what it is, what changed from
  the example it varies, the verdict it produces, and why the specs that
  pass are right to pass. The suite fails when an example has no README.
- The suite also checks the README's summary counts against what is on
  disk: the number of worked examples and of hand-written theorems. Three
  stale claims about the entry points had already survived two feature
  additions, so the rest are checked rather than trusted.

### Fixed, a family turned an UNDECIDED into a FAIL
- A family brief reads `n=16: laneConflict ...`. The verdict was decided on
  the brief's first token, which was then the member label rather than the
  finding, so P0-6 over a family read as FAIL. That blamed a kernel for
  something the tool had not judged, and a lane conflict is precisely what
  it cannot judge. The member labels are known to the classifier, so the
  prefix is now removed by name rather than guessed at.
- P0-4 and P0-6 over a family are exercised end to end. The `fill_*` kernels
  have no LDS, so nothing had run that path.

### Fixed, an emitter bug read as a kernel fault
- A FAIL with no counterexample is now an ERROR that says it is a tool
  fault. Every `#eval` runs before any theorem, so a real counterexample
  always prints a brief; `sorryAx` with no brief means the generated module
  never evaluated. A stray brace in a family literal made a correct kernel
  read as "FAIL - proof term depends on sorryAx" with no counterexample,
  which is the tool blaming a kernel for its own bug.

### Fixed, two paths nothing exercised
- A family asking for P0-2 alone raised an error about the case file. The
  member emitter always called `_buf_sizes`, which needs a declared size for
  every pointer, while only P0-1, P0-4 and P0-6 read one. Same shape as the
  `bufSizes` bug P0-6 exposed.
- A family rule whose spec was not asked for is refused instead of quietly
  doing nothing. `region_count` moves only P0-3's region, and `buffers` only
  the sizes P0-1, P0-4 and P0-6 read.

### Added, graph capture
- `hipGraphAddKernelNode`, `hipGraphKernelNodeSetParams` and
  `hipGraphExecKernelNodeSetParams` are interposed. Six entry points now.

`hipGraphLaunch` takes an executable graph and a stream, and carries no
kernel information at all, so there was nothing to hook there. A graph's
grid, block and arguments are fixed when a node is added or replaced, and
those are the calls the library now watches. Each is recorded as its own
launch, so a node added and then replaced leaves two records and `--launch`
picks between them.

Stream capture needed nothing: between `hipStreamBeginCapture` and
`hipStreamEndCapture`, HIP turns ordinary `hipLaunchKernel` calls into
nodes, and that hook already saw them.

`hipKernelNodeParams` declares its fields in alphabetical rather than
logical order, so `blockDim` comes before `gridDim`. The offsets were
measured against ROCm 7.14 and are asserted at compile time, so a
reordering fails the build rather than reading every field from the wrong
place. `gridDim` is in blocks, like `hipLaunchKernel`'s first `dim3`, so
nothing is converted.

What this does not settle: a node's parameters are read when they are set,
not when the graph runs, and a graph may run many times. The record says
what a node was built with, and the verdict holds for that.

### Fixed, stale claims in the host documentation
- `host/README.md` still said the library "interposes `hipLaunchKernel` and
  nothing else", listed `hipModuleLaunchKernel` as unrecorded, and said the
  graph entry points were not interposed. All three contradicted its own
  entry-point table two sections up. They now match the code.
- The suite reads the interposed entry points out of `host/rkv_capture.cpp`
  and fails when either README leaves one out or states a different count.
  Three stale claims survived two feature additions because prose is not
  compiled; this compiles it.

### Added, spec P0-6
- `p0_6`, opt-in: no two lanes of one wavefront write one LDS byte at one
  instruction. `examples/lane-conflict` holds two kernels one line apart
  that P0-4 passes and P0-6 separates.

P0-4 treats a wavefront as one unit, which is right: its lanes run in
lockstep, so a write by one lane reaches the others at the next instruction
with no barrier, and kernels rely on it. What that leaves out is two lanes
writing one byte **inside** one instruction, where the hardware fixes no
order and one lane wins at random.

P0-6 reports UNDECIDED and never FAIL, deliberately. Every lane writing the
same value to one address is a legal broadcast, and separating that from a
real conflict needs the value written, which the contract does not carry:
`ldsStore` has a site, a pointer and a width, and no value operand. A FAIL
would blame correct kernels and a PASS would hide broken ones, so the spec
names the site and says it cannot decide. Carrying stored values in the KIR
is the work a verdict here is waiting on.

It is opt-in rather than folded into P0-4, because P0-4 means "no race
between wavefronts" and people rely on that reading. Reporting lane
conflicts under it would turn a correct broadcasting kernel into UNDECIDED.

The advice line is now chosen per finding. Telling someone to raise `fuel`
over a lane conflict would send them after the wrong thing, since no amount
of fuel can decide it.

### Fixed, a spurious FAIL on a single-spec case
- A case asking for `p0_4` alone failed, and the tool reported that as a
  FAIL against the kernel. `ldsMap` names `bufSizes`, which was emitted only
  when `p0_1` was asked for. Every example asks for `p0_1` as well, so
  nothing exercised it until `p0_6` arrived. Both LDS specs now emit it, and
  the suite checks each of them on its own.

### Added, gfx12 (RDNA4)
- `frontend/isa.py` reads the gfx12 scheme: `s_wait_loadcnt`,
  `s_wait_storecnt`, `s_wait_dscnt` and `s_wait_kmcnt`, each with its count
  in hex.
- `examples/splitk-gfx12`, the split-K kernel at `--offload-arch=gfx1200`:
  1634 lines, 92 memory operations across all four counters, P0-5 PASS.
- `Counter.ds` and `Counter.km` in the model, with `RegState.pd` and
  `RegState.pk` to match.

RDNA4 does not only rename the counters, it splits them. On gfx9 a single
`s_waitcnt lgkmcnt(0)` covered an LDS read and a scalar load together. On
gfx12 the two sit in separate queues, so `s_wait_dscnt 0x0` says nothing
about a pending `s_load`. Carrying the old shared counter forward would
report a use as covered when nothing had waited for it.

The split also removes a complication. A shared counter needs class
tracking, because operations of different classes may retire out of order
and only `lgkmcnt(0)` orders them. Separate counters always retire in
order, so a non-zero gfx12 wait is exact and no class is tracked.

A PASS proves nothing on its own, so the suite breaks the wait standing
between 17 `ds_load_b128` operations and their first use, three ways:
deleted, weakened from `0xc` to `0xd`, and swapped for `s_wait_kmcnt`. All
three FAIL at `reg=v82`, naming `dscnt`. The third is the case that only
separate counters can catch, and CI runs it.

### Added, a third capture entry point
- `hipExtModuleLaunchKernel` is now interposed. It is the one entry point
  whose grid arrives in work items rather than blocks, so the library
  divides by the block size, and refuses a global work size that is not a
  whole number of blocks rather than rounding it.

The HIP header is explicit here, calling `globalWorkSizeX` "X grid dimension
specified in work-items" where `hipModuleLaunchKernel` says "as multiple of
blockDimX". HIP writes "in work-items" when it means work items, which is
the clearest evidence that the other entry point does not, and it confirms
the reading taken for that one in 0.7.0.

A gfx906 run checked both at once. The same launch written each way gives
the kernel `gridDim.x == 128` and 8192 work items, and the trace records
grid `[128,1,1]` for each, so the conversion is right in both directions.

### Added, four more theorems
- `clearIf_clear`, `clearIf_le`, `bumpIf_clear`, `bumpIf_le`. Twelve
  hand-written theorems now, still with no axiom beyond Lean's three.

Extending the proofs to four counters forced an improvement worth having on
its own: `bumpReg` and `waitReg` each repeated the same per-count update
four times over, and the proofs timed out on the resulting case tree.
Factoring the repetition into `bumpIf` and `clearIf` gave each step a name
and a lemma, and the proofs became short. Behaviour is unchanged.

### Refused on gfx12, not guessed
- A `flat_*` operation reaches two of the four counters, and no kernel here
  emits one on that target, so there is nothing to check a model against.
- Any `s_wait_*` form the model does not know, such as a combined
  `s_wait_loadcnt_dscnt`. Reading it as nothing would be a guess about what
  it covers.
- A gfx9 file relabelled `gfx1200`, because `s_waitcnt` is not a gfx12
  opcode.

### Changed
- 314 tests, up from 199.
- CI is 24 steps.

## 0.7.0 — 2026-12-18

Spec P0-5, the last spec on the roadmap. The tool now reads the ISA as well
as the LLVM IR, and gfx1100 is a checked target rather than a claim.

Two things that were prose are now checked. The soundness argument for the
wait analysis is eight theorems in the Lean kernel, gated so it cannot
quietly pick up `native_decide`. And the capture library records a launch
made through `hipModuleLaunchKernel`, with the grid unit settled on a card
rather than read off an ambiguous header comment.

### Added
- **Spec P0-5, "every use is covered by an `s_waitcnt`".** No register is
  read before a wait covers the memory operation that fills it, on any path
  through the kernel. A load read too early returns whatever was in the
  register before, with no fault and no warning.
- `frontend/isa.py`, a strict AMDGPU assembly parser, and WIR, the contract it
  emits. `docs/wir.md` records the contract.
- `lean/RKV/Wir.lean`, the wait-counter model, and
  `lean/RKV/Spec/Waitcnt.lean`, a forward fixpoint over the control-flow
  graph. A register counts as covered only when it is covered on every path
  that reaches the use.
- `examples/waitcnt-bug`, whose HIP source and LLVM IR are byte for byte the
  same as `examples/barrier`. One line of its assembly differs:
  `lgkmcnt(0)` weakened to `lgkmcnt(1)`. All four IR specs pass it. P0-5
  fails it, naming the register and the counter. The example states plainly
  that the assembly is hand-edited, and why.
- An `isa` field in the case file, and the assembly for three examples.
- 199 tests, up from 83.

### Added, a second capture entry point
- The capture library now interposes `hipModuleLaunchKernel`, which is what
  a framework calls when it loads a code object at run time instead of
  linking the kernel in. Until now such a launch was invisible.
- Its `kernelParams` form is read; its `extra` form, one packed argument
  buffer, is refused rather than parsed, because reading it needs the ABI's
  padding rules and a wrong guess shifts every argument silently.
- The trace records which entry point a launch came through, and the case
  file carries it.
- `rkv.py capture --isa` fills in the ISA path and asks for `p0_5`. A
  captured case could already carry that spec, since it takes nothing from
  the launch, but it needed a hand edit. Without the flag nothing changes.

The grid unit is the thing to get right here. The HIP header calls
`gridDimX` "X grid dimension specified as multiple of blockDimX", which
reads either way. Read the wrong way, every P0-1 bound would be off by the
block size, and the tool would report PASS on launches that run past the end
of a buffer.

It was settled on a gfx906 card. A probe passes 128 where the grid goes and
64 work items to a block, and the kernel reports what it got: `gridDim.x` is
128 and 8192 work items run, which is 128 x 64. So the argument counts
blocks, and nothing is scaled. Three things in the official headers agree,
and were how the unit was picked before the run: HIP's NVIDIA back end hands
`gridDimX` straight to `cuLaunchKernel`, whose grid is in blocks; two
launch-parameter structs in the same header say "grid in blocks"; and the
note under the function computes work items as `gridDim.x * blockDim.x`.

The same run checked the hook end to end: the trace records the launch as
`hipModuleLaunchKernel` with grid `[128,1,1]` and block `[64,1,1]`, matching
both what the application passed and what the kernel saw, and the
application produced identical output with and without the library
preloaded.

While building it, the hook declared the kernel handle as `void *`. Real HIP
declares `hipFunction_t` as a pointer to an opaque struct, so the library
built here and failed against ROCm. The test stub now declares the handle
the way HIP does, so this class of mismatch fails in CI rather than on a GPU
node, which is where it was caught.

### Added, second target
- `examples/splitk-rdna`, the split-K GEMM compiled for gfx1100 (RDNA3).
  All five specs PASS on it. The README claimed gfx1100 support before this
  and no gfx1100 file was in the repository; now there is one, and CI
  checks it.
- Two wait-counter families in P0-5. On gfx9 a store counts in `vmcnt`. On
  gfx10 and gfx11 it counts in a separate `vscnt`, waited by its own
  opcode, `s_waitcnt_vscnt`, and `vmcnt` counts loads alone. The frontend
  reads `.amdgcn_target` and picks the family, and refuses a target it does
  not hold, gfx12 included.
- `tests/fixtures/store_counter_gfx9.s` and `store_counter_gfx10.s`: the
  same four instructions under two target headers. gfx9 PASSes and gfx11
  FAILs, which is what makes the family handling worth having rather than a
  detail.

The families were settled by compiling one kernel for each target and
reading the wait a fence between two stores produces. gfx906 gives
`s_waitcnt vmcnt(0)`; gfx1030 and gfx1100 both give
`s_waitcnt_vscnt null, 0x0`; gfx1200 gives neither. Guessing here would
have been a false PASS on every RDNA kernel.

### Added, proofs in the Lean kernel
- `lean/RKV/WirProofs.lean`: eight theorems about the wait-counter model,
  proved by hand, depending on nothing but Lean's own three axioms. They do
  not decide any kernel's verdict. They establish the properties the
  analysis rests on.
- `rkv.py audit`, which prints each one's axioms and fails if any has picked
  up `native_decide` or `sorryAx`. CI runs it, and the suite checks that the
  gate can fail by adding such a theorem and confirming rejection.

`mergeReg_isClear` is the load-bearing one: a register the merge calls clear
was clear on both incoming paths. P0-5 reports a use as covered when it is
covered on every path into it, and that reading is correct only because of
this. Until now that argument lived in a comment.

Supporting it meant pulling the per-register steps out of `bump` and
`applyWait` into `bumpReg` and `waitReg`, so there was a named unit to prove
anything about. Behaviour is unchanged.

### Soundness
Two gaps were found by attacking the model rather than the examples, and
both are closed:
- A load landing in a register that another load, on the *other* counter,
  is still on its way to. The two retire independently, so the register may
  hold either result. The first model dropped the pending state silently,
  which would have been a PASS. It is now a finding.
- A non-gfx9 ISA. On gfx10 and later a store counts in `vscnt`, not
  `vmcnt`. Counting stores into `vmcnt` makes every wait look as though it
  covered more than it did, so a missing wait would have read as a PASS.
  The frontend now reads `.amdgcn_target` and refuses anything but gfx9, and
  refuses a file that states no target.

### Fixed
- `check --json` was not parseable when the Lean library had to build first.
  `cmd_build` printed its progress to stdout, ahead of the report. Progress
  now goes to stderr, and stdout carries the result alone. Found by writing
  the CI step that reads the report back.

### Changed
- `rkv.py capture --isa` fills in the ISA path and asks for `p0_5`. A
  captured case could already carry that spec, since it takes nothing from
  the launch, but it needed a hand edit. Without the flag nothing changes.
- A fixpoint that runs out of rounds is `UNDECIDED`, not `FAIL`. The graph
  and the lattice are both finite, so not settling means the budget was too
  small, never that the kernel is wrong. Blaming the kernel for the tool's
  budget would be the wrong answer.
- A case file that asks for `p0_5` alone no longer needs `ir`, `args`,
  `launch` or `values`. The spec answers for every launch, so demanding one
  was wrong.

### Why this spec reads a different file
`s_waitcnt` is not in the LLVM IR. The backend inserts it, in
`SIInsertWaitcnts`, long after the point the other four specs read. The
0.5.0 notes said this ruled the spec out. That was wrong: it rules out one
input, not the spec. The instruction is in the assembly the same compiler
emits one stage later, from the same command with `-emit-llvm` dropped.
`docs/specs.md` previously carried a section arguing the spec could not
exist. It now carries the spec.

### Note on what P0-5 proves
It is the only spec here that is not per-input. The other four answer a
question about one launch with one set of argument values. This one is a
property of the code: it holds for every launch, every work item and every
argument, because wait counters do not depend on data. It is also the
cheapest, at about two seconds on the split-K kernel against two minutes for
P0-4.

### Known limits
- `expcnt` is not modelled, on purpose. It orders a source register against
  reuse, a write-after-read hazard, which is not the hazard this spec asks
  about. A model needs correct output to check itself against, and there is
  none to be had: a copy loop with high register pressure, LDS writes and
  register reuse emits no `expcnt` wait on either target, and neither does
  any example here. A guess in this spec is a wrong verdict.
- A non-zero `lgkmcnt` wait is treated as covering nothing when operations of
  mixed classes are outstanding, because those may return out of order. This
  is the conservative reading, and it matches the obligation the compiler
  itself has.

## 0.6.0 — unreleased

A case file can now be captured from a running application.

### Added
- `host/librkv_capture.so`, an `LD_PRELOAD` library that records real
  launches. It hooks `hipLaunchKernel` and nothing else.
- `rkv.py signature`, which prints the argument shape straight from the
  kernel's IR, so the capture never guesses a width and never reads past an
  argument.
- `rkv.py capture`, which turns a trace and an `.ll` into a draft case file.
  It fills in the launch, the values and the buffer sizes, and leaves P0-3
  for a person, because no launch states the region a kernel should cover.
- `host/README.md`, and a fixture holding a real captured trace.
- Checked end to end on a GPU: the captured launch, values and buffer sizes
  match the hand-written split-K case exactly, and all four specs PASS on the
  captured case.
- 82 tests, up from 72.

### Fixed
- A site with no line table of its own now names the last line of the kernel
  before it, marked `~`, and carries the exact IR line with it. Before this,
  about half the LDS sites read `ir:536S` and named no source line at all.

### Changed
- `rkv.py capture --isa` fills in the ISA path and asks for `p0_5`. A
  captured case could already carry that spec, since it takes nothing from
  the launch, but it needed a hand edit. Without the flag nothing changes.
- KIR is version `0.3`. The additions since `0.2` are the barrier and LDS
  step kinds, the `lds` buffer list, and the graded refusal lists. All of it
  is additive. The 0.5.0 release should have carried this bump and did not.

### Notes on the design
- Buffer sizes come from `hipPointerGetAttribute`, not from watching
  `hipMalloc`. That is exact, it handles a kernel handed `buf + offset`, and
  it keeps the library stateless.
- **It deliberately does not hook `hipMalloc`.** A cluster that limits GPU
  memory interposes that symbol and calls it by name from inside its own
  hook. A second hook is then re-entered without end and the application dies
  on a stack overflow. This was found the hard way, on a real cluster.
- Symbol lookup goes by version tag, because an application built against HIP
  imports `hipLaunchKernel@hip_4.2` while this library exports a plain one.
  Each candidate is checked against the object it came from, so the library
  can never call itself.

## 0.5.0 — unreleased

A fourth spec, and the frontend now reads LDS.

### Added
- **Spec P0-4, LDS accesses are ordered by a barrier**
  (`lean/RKV/Spec/Race.lean`). No two wavefronts may touch one LDS byte
  between one pair of barriers with a write among them. Wavefront
  granularity, because lanes run in lockstep.
- The frontend reads `addrspace(3)`. LDS globals become extra buffers,
  numbered after the kernel parameters, sized from the IR. Spec P0-1 now
  covers LDS as well.
- `examples/splitk-race`: the split-K GEMM with the trailing
  `__syncthreads()` deleted. It passes P0-3, P0-1 and P0-2, and fails P0-4.
- A fixture pair that shares LDS across two wavefronts, with and without a
  barrier, so both directions are tested in seconds.
- All four specs PASS on the real 2161-line split-K GEMM, in about two
  minutes.

### Fixed
- **Line numbers pointed at the wrong file.** A `!DILocation` inlined from a
  ROCm header carries that header's line, and the frontend printed it against
  the kernel's own file. One finding read `splitk_race.hip:679` for an
  82-line file. Each location is now resolved to its own file, and a foreign
  line is dropped.
- At -O2 the compiler drops the line table on about half the LDS accesses.
  Those sites now fall back to the last line in the same block, marked `~`.

## 0.4.0 — unreleased

A third spec. This one catches a hang.

### Added
- **Spec P0-2, barriers agree across a workgroup**
  (`lean/RKV/Spec/Barrier.lean`). Every work item of a workgroup must reach
  the same barriers, in the same order. A divergent barrier hangs the
  workgroup, and the dispatch with it. This is the AMD form of LKV's P0-2 and
  P0-6 together.
- The interpreter records `s_barrier` as an event. `Event.isStore` became
  `Event.kind`, one of `store`, `load` or `barrier`.
- Two worked examples, both from hipcc: `examples/barrier` passes all three
  specs, and `examples/barrier-bug` differs by one line. The buggy one
  **passes P0-3 and P0-1** and fails P0-2. Two specs cannot see that bug.
- 62 tests, up from 56.

### Fixed
- The parser rejected a cast that carries a flag, such as
  `zext nneg i32 %3 to i64`. Casts now tolerate flags, and six more LLVM
  attributes are recognised as noise.

## 0.3.0 — unreleased

A second spec, and a verdict for each.

### Added
- **Spec P0-1, global accesses in bounds** (`lean/RKV/Spec/Bounds.lean`).
  Every global load and store must lie wholly inside its buffer. Exact in 64
  bits, so a wrapped address is caught. Five findings.
- The interpreter records global loads as well as stores. `Event` gained
  `isStore`, and KIR gained a `load` step.
- A verdict per spec. The overall verdict is the worst of them.
- Findings print as one parseable line, through `Finding.brief` and
  `BoundsFinding.brief`.
- Fixtures: a load that reads its address from another load, which must leave
  P0-3 provable while P0-1 goes UNDECIDED.
- 56 tests, up from 44.

### Fixed
- **Marking is now atomic.** A `mark` that hit an untranslatable dependency
  left part of the graph marked, and the emitter then wrote an instruction
  whose operand had no register. A whole kernel could be refused because of
  one unrelated load.
- `LICENSE` no longer claims a Meta copyright over this project. No Meta code
  is present, so the claim was wrong. The credit lives in `NOTICE`.

### Changed
- `rkv.py capture --isa` fills in the ISA path and asks for `p0_5`. A
  captured case could already carry that spec, since it takes nothing from
  the launch, but it needed a hand edit. Without the flag nothing changes.
- A refused load address blocks the bounds spec only, not the coverage spec.
- `buffers` in a case file is required by `p0_1`, with a size for every
  pointer argument.

## 0.2.0 — unreleased

Loops work. The frontend no longer describes an address; the Lean layer
computes it.

### Changed
- `rkv.py capture --isa` fills in the ISA path and asks for `p0_5`. A
  captured case could already carry that spec, since it takes nothing from
  the launch, but it needed a hand edit. Without the flag nothing changes.
- **KIR is now blocks, not expressions** (`kir_version` 0.2). The frontend
  emits the kernel's integer and control skeleton, and `lean/RKV/Kir.lean`
  interprets it once per work item. Control flow is kept whole.
- `lean/RKV/Expr.lean` became `lean/RKV/Ops.lean`, the primitive exact-width
  operations. The expression tree and its evaluator are gone.
- A case file may set `fuel`, the number of blocks one work item may run.
  Default 100000.

### Added
- Stores inside loops verify. `tests/fixtures/loop_store` went from
  UNDECIDED to PASS, and a buggy twin FAILs with a double write.
- `Finding.runtime`, for a work item the interpreter could not finish:
  out of fuel, pointer arithmetic, a store through an integer.
- Fixtures for the new refusal boundary: an address that comes from a load.
- 44 tests, up from 34.

### Removed
- The refusals for loops, for `phi`-dependent addresses, and for
  `phi`-dependent predicates. They are no longer needed.
- Post-dominator and control-dependence analysis in the frontend. The
  interpreter follows the real branches instead.

## 0.1.0 — unreleased

First release.

### Added
- Spec **P0-3**, output coverage exactly once, with five findings:
  double write, out of region, misaligned, width mismatch, not written.
- AMDGPU LLVM IR frontend: a strict parser, and a slicer that turns every
  global store into a byte offset and a path predicate.
- Lean 4 evaluator with exact `BitVec` widths, so address wrap is modelled.
- `rkv.py` with four verdicts: PASS, FAIL, UNDECIDED, ERROR.
- Findings carry a source file and line when the IR has line tables.
- Two worked examples on gfx906: one correct split-K epilogue, one with a
  column-index bug.
- 34 tests, including every FAIL and UNDECIDED path.
- CPU-only CI. No GPU is needed to run the checker.

### Known limits
- One spec, one target family, one worked kernel shape.
- A global store inside a loop is refused.
- An address or predicate that depends on a `phi` node or a load is refused.
- A verdict covers only the launch and the argument values of the case file.
- A PASS is decided by `native_decide`, so it trusts the Lean compiler, the
  C compiler and the runtime.
