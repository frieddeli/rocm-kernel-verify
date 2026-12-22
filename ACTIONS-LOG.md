# Actions log

## 0.43.0 — the evidence table, and a wrong PASS

Why: the spec-to-spec comparison with the parent project was written here,
so it could be answered by relabelling a row. The parent also publishes an
evidence table: fourteen real, public, cited defects with the spec that
should catch each. That list was written by someone else about kernels
nobody here wrote, so it is the harder standard, and the one now reported.

Built E1, the first row: an offset computed in `int32`
(`examples/int32-offset`). P0-1 fails the 32-bit kernel and names work item
2048, exactly the first index whose product leaves `int32`, with the offset
reported as 2^64 - 2^31. The 64-bit kernel passes. In the IR the two differ
by one `sext` moved across one `shl`.

Built E2, the second row: a row index read from a table with no validity
check (`examples/index-table`). Expected a refusal, because the address
comes from a load.

Got PASS.

`atomicrmw` is not modelled, so the parser made it opaque, which the slicer
refuses. But that refusal only ran on instructions the backward slice
reached, and the atomic's result is unused. Nothing depended on it, the
slice never reached it, the access left the model, and P0-1 bounded the two
remaining loads. A kernel whose only out-of-bounds access was the atomic
passed.

Fixed with a forward sweep over every instruction of every live block, dead
or not, refusing any opaque head not known to leave memory alone.
Refuse-by-default, not a list of known-bad opcodes. Scanned every example's
IR first: the only memory-touching opaque instruction in the repo was the
new one, so nothing regressed. 1004 checks pass.

Reported the whole table. Eleven of fourteen are decided or refused with a
stated reason. E12, a shared-memory tile overwritten in a race, is decided
here and listed upstream as not covered. E13 and E14 are covered by
neither, and are now named in the roadmap as gaps: ordering between
launches, and reading a location before anything wrote it.


## 0.44.0 — closing the last row either project could close

Why: the evidence table left two rows covered by neither project. One, E13,
needs a model of a launch boundary and is a real gap. The other, E14, does
not: it is about reading a location before anything wrote it, and the only
thing NVIDIA-specific about it is the storage.

Read what E14 actually claims. A kernel allocated an accumulator, never
wrote it on a path where a tile had no work, and the epilogue scaled the
leftover by 0.0. Zeros most of the time; a NaN when an earlier kernel left
an infinity there. Nothing in that depends on tensor memory. LDS is not
zeroed between dispatches either.

Built P0-13 with sixteen theorems. The design question was what can be
reported without an order between work items, since the model chooses that
order. Two cases need none: a byte nothing writes, and a byte whose every
write is at a strictly later epoch than the read. A byte written in the
read's own epoch is left to P0-4, where a same-epoch conflict belongs.

Compiled a textbook block reduction for gfx906, with n = 32 and a block of
64. The guarded version fails, naming byte 128 -- s[32], the first slot with
no input -- at epoch 1, after the first barrier. The version that writes the
identity for the tail passes. The two differ only in where the first LDS
store sits: a guarded block, or the merge block every work item runs.

Two tool faults surfaced while wiring it, both found by running the case:

- An LDS load was named `S` in a site name, the letter for a store, so the
  first finding pointed the reader at a store that is not at that line.
- The brief parser matched `p0_\d`, one digit, so any spec past 9 reported
  ERROR instead of its verdict. P0-13 was the first to reach that path.

1005 checks pass. Twelve of the fourteen cited defects are decided or
refused with a stated reason; E12 and E14 are decided here and listed
upstream as not covered; E13 stays named as a gap.


## 0.45.0 — the last row

Why: E13 was the one row of the evidence table that neither project
decided, and calling it a gap was accurate but not finished.

The row is about programmatic dependent launch, which ROCm does not have,
so there is no missing call to look for. What the row is really about is a
reader running before a writer's writes are visible. On ROCm that ordering
comes from stream order, an event, or a graph edge. A graph gave the
tractable case, and the capture library already recorded nodes.

It did not record edges. Added that: every graph-add hook now records its
dependency array, and `hipGraphAddDependencies` is interposed because it
creates edges after the nodes exist, where the add-node hooks see nothing.

Then the harder question: how do you know the edge record is complete?
Stream capture builds edges from stream order and never passes a
dependency array. A record drawn only from the hooks would call such a
graph unordered and fail a correct program. So the library now asks the
runtime itself with `hipGraphGetEdges` at instantiate, and records that
count beside the node count. P0-14 refuses any graph whose records do not
add up.

Built an exercise with three graphs of two nodes each -- a memset that
fills a buffer and a copy that reads it -- differing only in how the edge
was made: declared, absent, or added afterwards. Ran it on a real card.
The runtime reported 1, 0 and 1 edges, and the records matched each time.

Verdicts: PASS, FAIL naming both nodes and the byte, PASS. The third is the
one that matters: before `hipGraphAddDependencies` was hooked it looked
exactly like the second and would have been reported FAIL. A correct graph
read as broken. Not a wrong PASS, but wrong.

Two faults found on the way. The capture would not compile against the
image's ROCm without `-D__HIP_PLATFORM_AMD__`, and the generated Lean
literal put continuation lines at column 0, which ends a definition as far
as Lean is concerned.

One parser detail worth recording: a memset's record carries the same
pointer in `src` and `dst`, because the capture writes the destination into
both. Taken at face value every memset would read the buffer it fills, and
every memset would conflict with itself. Its read span is empty instead.

1010 checks pass, 232 theorems. All fourteen cited defects are now decided
or refused with a stated reason. What is left is stated as three limits
with a refusal behind each, not as an empty roadmap.


## 0.46.0 — reading the standard properly

Why: the completeness claim rested on the parent's fourteen evidence rows,
and those are only half of what its section 3 states. The other half is a
list of specs, and the document says which of them are built: the P0
heading reads "P0 (implemented by this skill)", and exactly two of eleven
P1 bullets carry the word "Implemented".

That makes the standard nine specs, not seven, and P1-2 was the one with no
answer here. It is about an asynchronous memory operation whose completion
a counter tracks -- nothing about it needs a tensor descriptor.

Measured first. `buffer_load_dword ... lds` assembles for gfx906, gfx90a,
gfx942, gfx950 and gfx1030; `global_load_lds_dword` for gfx942 and gfx950;
gfx11 and gfx12 take neither. The counter is vmcnt on gfx9 and loadcnt on
gfx12.

The hazard is sharper than it first looks. A direct-to-LDS load writes LDS
but is a vector-memory instruction, so `s_barrier` does not wait for it.
A kernel can synchronise every work item in the group and still read data
that has not arrived, and P0-4 cannot catch that: the barrier is real,
reached by everyone, and irrelevant. `barrier_does_not_clear` is a theorem
for exactly that reason.

Built P0-15 with ten theorems, reusing the counter discipline P0-5 already
had for registers, keyed on LDS bytes instead. Two fixtures one instruction
apart, assembled and disassembled back to prove the encodings.

One design decision worth recording. A direct-to-LDS load writes LDS at
`m0`, and reading `m0` in general needs a value analysis the ISA frontend
does not have. The fixtures set it with an immediate so the bytes are
exact, and a landing whose `m0` cannot be read is refused. A guessed offset
would pass a kernel that is wrong, which is the one outcome to avoid. The
test removes the `m0` write and checks that the refusal appears.

Two parsing faults found by running it. `split_operands` splits on commas,
so the address modifiers arrive as one token `0 offen lds` and a check for
a bare `lds` operand never matched. And `llvm-mc` needs
`-triple=amdgcn-amd-amdhsa`, not `-arch=amdgcn`, or the `.amdgcn_target`
directive is rejected.

Then the gate failed, and two faults of my own came out of it.

The first it caught directly: `MODULES` is a build order, and
`RKV/Spec/Landing.lean` imports `RKV.Wir` but was listed before it. Every
local build passed because the earlier olean was already on disk. A clean
tree failed, with five specs reported missing. The suite now checks every
module against everything it imports, so the next one costs a second.

The second I found while fixing the first. Five tests added over 0.43 to
0.46 were defined and never called: `main()` names its tests explicitly and
I had not added them. The suite's total rose each time anyway, because the
doc checks count worked examples and each release added one. That masked
it, and I reported those counts as evidence the tests passed.

Running them found two real failures in the tests themselves. An assembly
filter dropped lines ending in a colon, but a label line carries a trailing
comment, so the label survived and the one-instruction diff had two
entries. And a doc check quoted a phrase that wraps across a line break in
the README.

All five now run, each with a CI step of its own. The fast suite went from
1015 checks to 1184. The difference is what had not been running.

1184 checks pass, 242 theorems. Every spec the parent marks implemented is
answered, and so is every defect it cites.


## 0.47.0 — closing a limit the README named

Why: the README's "What is still not covered" section named three limits.
One of them was a choice, not a limit, and it said so in its own words:
P0-14 reads a graph, and a graph is not the only thing that orders work.

Four mechanisms order work outside a graph. Stream order. An event
recorded in one stream and waited on in another. The null stream, which
synchronises with every blocking stream. And a host-side synchronise,
which blocks the host so that everything issued afterwards follows
everything issued before.

The useful observation is that none of this needs a new claim. P0-14
already decides whether a graph's nodes are ordered by its edges, and
these four are edges. So P0-16's `streamFaults` is `graphFaults` applied
to a graph built from a stream trace, and the seventeen theorems are about
the construction rather than the decision.

The null stream is the part worth being careful about. It *adds* ordering,
so a model that ignored it would call two operations unordered when the
runtime orders them. That is a false alarm rather than a wrong pass, but
still wrong, so `null_waits_for_blocking` is a theorem. The same reasoning
sets the default for a stream whose creation the capture never saw: read
it as blocking, because blocking carries more ordering.

Seven new entry points in the capture, twenty-seven to thirty-four. Built
and run on a real gfx906 card under ROCm 7.14, one card, deleted after.
Both traces are real: real stream handles, a real event handle, real
device pointers.

The faulty trace is worth reading. It ends with two `hipStreamSynchronize`
calls, and they do not order the pair, because both come after both
operations. A spec that counted any synchronise as ordering would pass it.

Two small faults on the way. `Stream.lean` opened `RKV` when the types
live in `RKV.Order`, and Lean read the unknown `Span` as an auto-bound
universe variable, which produced a confusing error about universe level
metavariables rather than an unknown identifier. And the generated module
opened only `RKV.Stream`, so `orderBriefOf` was out of scope -- the
verdict was already correct underneath.

One limit of the three remains, and it is a real one: a kernel's
footprint. The trace carries a launch's stream, so P0-16 knows what orders
it, but not what it touches, and a pair cannot be judged without both
footprints. The third, an address read from a loaded value, is refused
here and upstream alike.

1229 checks pass, 259 theorems.


## 0.48.0 — the last limit of the ordering pair

Why: the README named three limits. P0-16 closed one. This closes the
second, and the third is refused upstream as well.

The limit was that a kernel has no footprint in a trace. The useful
observation is that it does not need one: P0-1 already runs every work
item and looks at every global access, because that is how it checks
bounds. The bounds check throws the accesses away. P0-17 keeps them.

The merge is the part that has to be right. Too large and the spec invents
a conflict and calls a correct program broken; too small and it hides a
real one. So `covers_insertIv` is stated both ways at once: a byte is
covered after the merge exactly when it was covered before or lies in the
range just added.

That forced a structural change. `ONode` carried one read range and one
write range, which is enough for a copy or a memset but not for a kernel
with two pointer arguments. Folding two buffers into one range would cover
bytes the kernel never touches. Both fields are now lists. P0-14 and P0-16
give the same verdicts on the same traces afterwards, with the same byte
numbers, which is the check that mattered.

Three faults found by running it, each real.

A launch recorded no stream. `recordLaunch` wrote it only for a capturing
stream, which is the graph path, so every ordinary launch reached P0-16
with nothing to order it by. One line.

An unknown footprint was reported as FAIL. It is not a fault; it is a
refusal, and it now reads UNDECIDED and says which operation and what to
pass to decide it.

The example kernel used `blockDim.x`, which lowers to a load from the
implicit-argument block. The slicer refused it, correctly: the model does
not know that block's layout, and guessing the offsets would put a wrong
value into an address. Every other example here uses a compile-time block
size, so the kernel now does too, and the limit is written down rather
than worked around silently.

Two Lean notes. `tauto` is Mathlib, not core, so the merge proof is
explicit Bool reasoning instead. And `omega` reads `min` and `max` as
opaque atoms, so the merge uses an explicit `if` and the proof splits on
it.

Three GPU runs, one card each, every job deleted. Both traces are real.

1265 checks pass, 278 theorems. Of the three limits the README named, two
are closed and the third -- an address read from a loaded value -- is
refused here and upstream alike.


## 0.49.0 — the two refusals 0.48 left behind

0.48 closed the ordering pair's footprint limit and left two refusals in
place. Both were closable, and one of them was an inconsistency of my own.

The inconsistency first. 0.48 changed a node to carry a list of ranges,
precisely so pieces need not be folded together -- and then the driver
still refused anything past one range. Every range is now written out. A
cap of 64 remains, but it is a cap on the size of the literal the driver
writes, not on what the model can say, and the refusal says how many
ranges it found.

The second was `blockDim`. A kernel that reads it does not get it in a
register: the compiler calls `llvm.amdgcn.implicitarg.ptr` and loads it
out of a block the runtime fills in. The launch is what fills that block,
and the launch is known, so the values can be folded in.

The layout was measured rather than recalled, which matters because a
wrong offset would put a wrong value into an address, and a wrong address
is how a tool like this gives a wrong PASS. The same kernel was compiled
for gfx906, gfx90a, gfx942, gfx1030, gfx1100 and gfx1200. All six emitted
the same offsets and widths -- block counts as i32 at 0, 4 and 8, group
sizes as i16 at 12, 14 and 16 -- with no division or multiplication
between the load and the use, and all six declared code object version
600.

The check that convinced me: the same kernel written with `blockDim.x`
and written with a constant 64 produce the same footprint, byte for byte.

Three refusals stay, each for a stated reason. A code object version
outside the measurement, because earlier layouts differ. A case that
declares a family, because its members have different launches while the
KIR is shared, so a folded constant would be right for one member and
wrong for the rest. And any other use of the pointer, including a read at
an offset or width that is not one of the six.

One small thing found on the way: the slicer's refusal read "`None` is not
modelled", because a call carries its callee where other instructions carry
a head. It names the callee now.

1268 checks pass, 277 theorems. Of the limits the README named, the only
one left is an address read from a loaded value, and that one is refused
upstream as well.


## 0.50.0 — measuring the version I had refused

0.49 refused every code object version but 600, on the grounds that the
layout was measured only for that one. That is a fair refusal, but it is
also a thing I could simply go and measure, so I did: `hipcc` takes
`-mcode-object-version`.

Version 500 turned out to emit byte-for-byte the same loads as 600.

Version 400 was the useful one. It calls a different intrinsic --
`llvm.amdgcn.dispatch.ptr` rather than `llvm.amdgcn.implicitarg.ptr` --
reads the HSA dispatch packet, and its `i32` fields hold the grid size in
work items rather than in blocks. The compiler divides by the group size
to get a block count.

That is exactly the kind of thing worth measuring rather than assuming. If
I had carried the 600 offsets across to 400, the model would have read a
work-item count as a block count: a wrong value, in an address, which is
the shape a wrong PASS comes in.

The division needed nothing: `udiv` is already modelled, so supplying the
work-item count lets the existing arithmetic do the rest.

The check that settles it: three compilations of the same kernel -- a
constant block size, the implicit argument block, and the dispatch packet
-- give one footprint, byte for byte.

Two test claims of mine were wrong and the suite caught both. I asserted
that version 500 is refused, which stopped being true in this release. And
I asserted the older compilation divides, which it does not: that kernel
reads only `blockDim.x` and never asks for a block count, so no division
appears. The division is what the measurement showed for a kernel that
reads `gridDim`. Both claims are now what the files actually say.

One limit I decided not to close, and I want the reason on record rather
than implied. A family whose kernel reads a launch dimension is refused,
because its members have different launches while the KIR is shared.
Closing it means carrying the dimension as a per-member initial value
instead of a constant, which is a change to the slicer's register model --
and the slicer is where this project's one historical wrong PASS came
from. The refusal is correct, it fires on no example here, and the docs now
say what closing it would take.

1298 checks pass, 277 theorems.


## 0.1.0 — released 2026-12-18
Expression slicing. Each global store became a closed address expression and a
path predicate. Simple and fast, but it refused every store inside a loop.

## 0.2.0 — in progress: KIR blocks and a Lean interpreter

Why: the v0.1 slicer cannot express a loop-carried address, so it refused
stores inside loops and every `phi`-dependent address. Stream-K epilogues are
exactly that shape. Patching the expression slicer cannot fix this. The
address has to be computed, not described.

Plan, in order:

1. `lean/RKV/Ops.lean`  -- primitive exact-width operations (was Expr.lean).
2. `lean/RKV/Kir.lean`  -- KIR data types and a fuel-bounded interpreter that
   runs the kernel's integer and control skeleton for one work item.
3. `frontend/slicing.py` -- emit a backward program slice as KIR blocks:
   keep every instruction that feeds a global store address, a store
   predicate or a branch condition; drop the rest.
4. `frontend/emit_lean.py` -- emit the KIR structure instead of expressions.
5. `lean/RKV/Spec/Coverage.lean` -- run the interpreter per work item and
   check coverage over the store events it reports.
6. Examples: a loop-carried store that must PASS, and a buggy twin that must
   FAIL. Flip `tests/fixtures/loop_store` from UNDECIDED to PASS.

Status: step 1 started.

Status: done. All six steps complete.

Result: 44 tests pass. The worked example still PASSes. The loop fixture
went from UNDECIDED to PASS, and its buggy twin FAILs with a double write.
The slice is 117 steps and 40 blocks, from 2,161 lines of IR.

New refusal boundary: a load-derived address. Loops, phis and arbitrary
control flow are no longer refused.

## 0.3.0 — spec P0-1, global accesses in bounds

The interpreter now records global loads as well as stores, so a second spec
could reuse the whole machine. Each spec gets its own verdict.

Two bugs fixed on the way:

1. `mark` was not atomic. A failed mark left part of the dependency graph
   marked, and the emitter then referenced a register that had no index. One
   unmodellable load could refuse a whole kernel. Found by the
   `load_from_load` fixture.
2. `LICENSE` claimed a Meta copyright over this project. No Meta code is
   here, so the claim was wrong and could imply Meta holds rights in this
   work. Corrected; the credit stays in `NOTICE`.

56 tests pass. Still to build: P0-2, the s_waitcnt spec, the host adapter.

## 0.4.0 — spec P0-2, barriers agree across a workgroup

A divergent `s_barrier` hangs the workgroup and the dispatch. That is the
worst failure mode on this hardware, and it leaves no useful message, so it
earned the next spec.

The pair of examples is the point of the release. `barrier-bug` differs from
`barrier` by one line. It passes P0-3 and P0-1, because every address is
correct. It fails P0-2, and the finding reads: work item 0 ran 3 barriers,
work item 1 ran 2.

One parser gap fixed on the way: `zext nneg i32 %3 to i64`. The flag sits
between the opcode and the type, and the cast pattern did not allow for it.

62 tests pass. Still to build: the s_waitcnt spec, the host adapter.

## 0.5.0 — spec P0-4, LDS accesses are ordered by a barrier

The frontend now reads `addrspace(3)`. LDS globals become extra buffers,
numbered after the kernel parameters and sized from the IR, so the existing
address machinery carries them without change. Spec P0-1 covers LDS for free.

The race check gives every access an epoch, which is the number of barriers
the work item ran before it. Two wavefronts that touch one LDS byte in one
epoch, with a write among them, race. Wavefront granularity, not work item:
lanes of one wavefront run in lockstep, and kernels rely on that.

`examples/splitk-race` is the release. It is the same GEMM with the trailing
`__syncthreads()` deleted. It passes P0-3, P0-1 and P0-2. It fails P0-4.

Three bugs found on the way:

1. Line numbers pointed at the wrong file. A `!DILocation` inlined from a
   ROCm header carries that header's line, and the frontend printed it
   against the kernel's own file. One finding read `splitk_race.hip:679` for
   an 82-line file. Each location is now resolved to its own file.
2. A vector LDS access, `load <16 x float>`, was cut at the first space, so
   the width read as `<16` and the kernel was refused. The buggy split-K
   example vectorizes its LDS loads, so this showed up as a whole example
   going UNDECIDED.
3. An LDS access whose width could not be read raised a hard refusal instead
   of a soft one, which took down all four specs rather than the race spec.

All four specs PASS on the real 2161-line split-K GEMM, in about two minutes.
Still to build: the host adapter.

## 0.6.0 — capture a launch instead of writing one

A wrong case file proves the wrong thing, so the launch should come from the
application. `host/librkv_capture.so` records it.

The design took three attempts, and the cluster taught each lesson:

1. First attempt read the kernel's name and argument types from the launch
   stub, with `dladdr` and `__cxa_demangle`. An executable does not export
   its launch stubs, so `dladdr` returned nothing. The types now come from
   the kernel's own IR instead, through `rkv.py signature`, which is exact
   rather than merely available.
2. Second attempt hooked `hipMalloc` to learn buffer sizes. It segfaulted
   every time. The cause: the cluster preloads `/usr/local/vgpu/libamvgpu.so`
   to limit GPU memory, and that library calls `hipMalloc` by name from
   inside its own hook. Two hooks on one symbol, where the inner one re-calls
   it, recurse until the stack runs out. Sizes now come from
   `hipPointerGetAttribute`, so there is no second hook and no state.
3. Symbol lookup needed version tags. An application built against HIP
   imports `hipLaunchKernel@hip_4.2`; this library exports a plain one. Plain
   `dlsym(RTLD_NEXT, ...)` could hand back this library's own symbol. Every
   candidate is now checked against the object it came from.

Finding (2) took a `write(2)` marker in every hook plus `dladdr` on each
resolved address. The marker facility stayed in, behind `RKV_DEBUG`, because
the next person with an interposed runtime will need it.

Proven end to end on a real GPU: the captured launch, values and buffer sizes
match the hand-written split-K case exactly, and all four specs PASS on the
captured case in 2m17s.

The roadmap is now built: four specs and the host adapter.

## 0.7.0 — the s_waitcnt spec

The 0.5.0 notes dropped this spec and `docs/specs.md` carried a section
arguing it could not exist. The argument was that `s_waitcnt` is not in the
LLVM IR, which is true. The conclusion was wrong: that rules out one input,
not the spec. The same compiler emits the instruction one stage later, in
the assembly, from the same command with `-emit-llvm` dropped.

Order of work:

1. Compiled the three example kernels to gfx906 assembly on the cluster.
   The split-K kernel came back with `lgkmcnt(1)` through `lgkmcnt(6)`, 64
   `ds_read_b128` each writing four registers, and `ds_` and `s_load_`
   operations sharing one counter. That set the shape of the model.
2. Wrote `frontend/isa.py` and the WIR contract. First run refused every
   kernel: the directive test ran before the label test, so every `.LBB0_*:`
   label was swallowed as a directive and every branch pointed at a label
   the graph did not hold.
3. Wrote `lean/RKV/Wir.lean`, the counter model, and
   `lean/RKV/Spec/Waitcnt.lean`, a forward fixpoint over the block graph.
4. Proved it on the barrier kernel, then on the real 1635-line split-K
   assembly: 42 blocks, 82 registers, 90 memory operations, 49 waits, PASS
   in 2.2 seconds. No false positive on real compiler output with non-zero
   waits, which is what validates the in-order retirement model and the
   mixed-class rule.
5. Checked that the spec has teeth, two ways. Deleting one `s_waitcnt`
   fails. Weakening `lgkmcnt(0)` to `lgkmcnt(1)` also fails, at the same
   register. The second is the off-by-one a person writing waits by hand
   would make.
6. Built `examples/waitcnt-bug` from the second of those. Its HIP source and
   LLVM IR are byte for byte the correct kernel's. All four IR specs pass
   it; P0-5 fails it. That is the clearest statement of why the spec needed
   a different input.

Two things the work turned up:

- A large WIR literal exceeds the elaborator's default recursion depth. The
  generated file now sets `maxRecDepth`.
- `check --json` was not parseable when the Lean library had to build
  first, because `cmd_build` printed progress to stdout ahead of the
  report. Found while writing the CI step that reads the report back.
  Progress now goes to stderr.

The model is deliberately strict in three places, each recorded in
`docs/specs.md`: writing a pending register counts as a use, a non-zero
`lgkmcnt` wait covers nothing while mixed classes are outstanding, and a
merge takes the stricter path.

## 0.7.0 — a second checked target

The README said the project targets gfx906 and gfx1100. Nothing in the
repository was gfx1100, so half of that was a claim rather than a checked
fact. `examples/splitk-rdna` makes it a fact: the same source at
`--offload-arch=gfx1100`, with all five specs PASSing and CI checking it.

Supporting it meant P0-5 needed a second wait-counter family, because which
counter a store sits in depends on the target. I guessed gfx11 might have
dropped `vscnt`, then compiled one kernel with a fence between two stores
for four targets and read what came out:

| Target | Store wait |
|---|---|
| gfx906 | `s_waitcnt vmcnt(0)` |
| gfx1030 | `s_waitcnt_vscnt null, 0x0` |
| gfx1100 | `s_waitcnt_vscnt null, 0x0` |
| gfx1200 | neither |

The guess was wrong, and the compile said so before it reached the model.
gfx12 renames and splits the counters again, so it is refused.

`tests/fixtures/store_counter_gfx9.s` and `store_counter_gfx10.s` hold the
same four instructions under two target headers and must disagree: gfx9
shares `vmcnt` with the store, so `vmcnt(1)` retires the load and the read
is safe; gfx11 puts the store in `vscnt`, so the load is alone in `vmcnt`
and `vmcnt(1)` lets it stay in flight. One sequence, one verdict each way.

A bug this turned up: the parse loop reused the name `target` for a branch
target, which overwrote the kernel's target before it reached the report.
The family was still chosen correctly, since that happens before the loop,
but every WIR recorded a label where its target belonged.

## 0.7.0 — proofs in the Lean kernel

Every verdict here is decided by `native_decide`. The argument that the
analysis is sound lived in a comment: the merge keeps a register pending
whenever either incoming path has it pending, so "covered on every path" is
the right reading. `lean/RKV/WirProofs.lean` turns that comment into eight
theorems, proved in the Lean kernel, depending on nothing but Lean's own
three axioms.

None of them decides a kernel's verdict. They are the reason a verdict means
what the documentation says it means.

`rkv.py audit` prints each theorem's axioms and fails if any has picked up
`native_decide` or `sorryAx`. The suite checks the gate can fail: it appends
such a theorem, confirms the audit rejects it and names the axiom, then puts
both files back and checks they match byte for byte. A gate that cannot fail
proves nothing.

Writing the proofs needed two things from the code. `bump` and `applyWait`
had their per-register steps inline, so there was nothing to state a theorem
about; those are now `bumpReg` and `waitReg`, with behaviour unchanged. And
`omega` does not know `Nat.min`, so the merge lemma goes through
`simp only [Nat.min_def]` first, after `rw` failed to match the pattern.

## 0.8.0 — gfx12, the third counter family

gfx12 was refused outright. Reading it needed knowing what changed, and the
answer came from the compiler rather than from memory: five isolating
kernels compiled for gfx1200 and gfx1201, plus the real split-K kernel.

RDNA4 splits the shared `lgkmcnt` into separate `dscnt` and `kmcnt`, renames
every wait to its own opcode, and writes the count in hex. Each counter now
retires in order, so a non-zero gfx12 wait is exact and no class is tracked.
`s_wait_alu depctr_*` is a register hazard, not a memory counter, and is
read as a no-op rather than refused. A `flat_*` operation on gfx12 is
refused, since none of these kernels emits one there.

One fence compiled four ways settled the family boundaries: gfx906 gives
`s_waitcnt vmcnt(0)`, gfx1030 and gfx1100 both give
`s_waitcnt_vscnt null, 0x0`, and gfx1200 gives `s_wait_storecnt 0x0`. An
earlier guess that gfx11 had dropped `vscnt` was wrong, and the experiment
caught it before it reached the model.

The gfx12 negative tests all passed at first, which was a broken test and
not a sound model: the deleted wait was at line 166, which precedes the
loads and guards nothing. The real guard is `s_wait_dscnt 0xc` at line 200,
between seventeen `ds_load_b128` operations and their first use.

## 0.8.0 — two more launch entry points

`hipModuleLaunchKernel` and `hipExtModuleLaunchKernel` are what a framework
calls when it loads a code object at run time. The grid unit differed
between them and the header wording was ambiguous, so it was measured on
hardware: both give the kernel `gridDim.x = 128` for 8192 work items, which
means `hipExtModuleLaunchKernel` takes work items and the library must
divide. A global work size that is not a whole number of blocks is refused
rather than rounded.

A build against real HIP caught a declaration this machine's stub had let
through: `hipFunction_t` is a pointer to an opaque struct, not `void *`. The
stub now declares the handles as HIP does, so the next such mistake fails
here instead of on the cluster.

## 0.8.0 — spec P0-6, lane write conflicts

P0-4 documented its own gap: it counts at wavefront granularity and says
nothing about two lanes of one wavefront. Most of that gap is not a bug.
Lanes run in lockstep, so a write by one lane reaches the others at the next
instruction, and kernels rely on it. What the hardware does not order is two
lanes writing one byte inside one instruction.

P0-6 reports UNDECIDED and never FAIL. Every lane writing the same value to
one address is a legal broadcast, and separating that from a real conflict
needs the value written, which the KIR does not carry. A FAIL would blame
correct kernels and a PASS would hide broken ones. It is opt-in rather than
folded into P0-4, because reporting lane conflicts under P0-4 would turn a
correct broadcasting kernel into UNDECIDED.

Writing it exposed a bug that predates it: a case asking for `p0_4` alone
failed, and the tool reported that as a FAIL against the kernel. `ldsMap`
names `bufSizes`, which was emitted only for `p0_1`, and every example asks
for `p0_1` too, so nothing had exercised it.

## 0.8.0 — graph capture

`hipGraphLaunch` carries no kernel information: an executable graph and a
stream, and nothing else. A graph's grid, block and arguments are fixed when
a node is added or replaced, so those three calls are interposed instead.
Six entry points now. Stream capture needed nothing, because HIP turns
ordinary `hipLaunchKernel` calls into nodes.

`hipKernelNodeParams` declares its fields alphabetically rather than
logically, so `blockDim` comes before `gridDim`. The offsets were measured
against ROCm 7.14 and are asserted at compile time, verified by building
against real HIP rather than only the stub.

`host/README.md` had three stale claims that all contradicted its own
entry-point table two sections up, and all three had survived two feature
additions, because prose is not compiled. The suite now reads the interposed
entry points out of the source and fails when either README leaves one out
or states a different count.

## 0.8.0 — launch families

A case file may name a set of launches rather than one. This is bounded
enumeration, not quantification, and the report says so in those words: a
PASS prints the launches it covered and states that nothing is claimed
outside them. The whole-range proof stays on the not-done list, because
proving a spec for every `n` needs a symbolic argument per kernel rather
than a decision per launch.

What it buys is the launch a single case cannot reach. A guard written
`i <= n` instead of `i < n` is correct at `n = 64` with a block of 64: the
grid is one block, `i` never reaches 64, and the broken guard is never asked
the question it gets wrong. A single launch passes it, which is the right
answer to the launch it was asked about.

Rules come from a fixed set rather than an expression language, and a rule
naming an argument the sweep does not vary is refused, because following a
second argument would mean guessing how the two move together. That guard
caught its own test fixture on the first run.

Three bugs came out of it. A stray brace emitted two closing braces where
one belonged, because the piece it sat in was a plain string rather than an
f-string; the module stopped elaborating and the tool reported FAIL with no
counterexample on a correct kernel. Every `#eval` runs before any theorem,
so a real counterexample always prints a brief, and `sorryAx` with no brief
is now an ERROR that says it is a tool fault. A family asking for `p0_2`
alone raised an error about the case file, the same shape as the `bufSizes`
bug and found the same way. And a family brief reads `n=16: laneConflict`,
so deciding on the first token saw the member label and turned P0-6's
UNDECIDED into a FAIL, blaming a kernel for exactly what the tool cannot
judge.

## P0-6 decides a lane conflict from the values, not their dependence

The previous step reported whether a conflicting store reads a lane id and
acted on neither answer. Two steps closed that.

**Step 1, the safe side.** A store proved to read no lane id now passes:
every lane stores one thing, so the byte holds it whichever lane wins. The
walk goes through conversions, which are plain functions of their operands,
and stops at everything else. Arithmetic is deliberately absent, because
`fadd` is a function of its operands only under a floating-point environment
nothing here has checked. The suite asserts `fadd` is not on the list.

**Step 2, the verdict.** The KIR's `ldsStore` gained a `value` field, so
P0-6 compares two lanes instead of reasoning about their dependence. Equal
is a broadcast. Different is a FAIL, with both values in the brief.

Three kernels were compiled on the cluster for it:

| Kernel | Stores | Verdict | Decided by |
|---|---|---|---|
| `lane_int` | `t` | FAIL | values differ |
| `lane_same` | `n` | PASS | values equal |
| `lane_fold` | `t / 1000` | PASS | values equal |

`lane_fold` is the point of the exercise. It is the kernel the documentation
cited to argue dependence cannot license a FAIL: it reads the lane id and is
0 for every lane of a 64-lane wavefront. The compiler folds it to
`icmp samesign ugt` plus `zext`, both translatable, so comparing the values
decides it correctly. Judging it on its dependence would have blamed a
correct kernel. Comparison therefore runs first, and dependence is only a
fallback that can grant a PASS.

Two faults were found and fixed while building it.

The first was mine to start with: the stored value was marked during the
emission pass, which runs after register slots are handed out, so a value
not already in the slice got no slot and `opd` refused it. `lane_int` hid
this, because its value is the work-item id and was in the slice anyway.
`lane_fold` exposed it. The marking now runs in a pass of its own before
slots are assigned, and the suite asserts that order.

The second was a false lead worth recording. The value looked untranslatable
and `icmp samesign` resembled the earlier `zext nneg` parser gap, so I
checked whether `samesign` was being read as the predicate. It was not:
`samesign` was already in the noise list and the predicate parsed as `ugt`.
Checking took one command and stopped me rewriting a parser that was right.

A value the slicer cannot translate is left out rather than refused, so a
float store still gets its other five verdicts. `lane_conflict` stores a
float and reads a lane id, so neither answer is available and it stays
UNDECIDED: the one case left, and it needs floating-point semantics, which
are out of scope.

334 tests. CI is 25 steps, with the two lane steps merged into one that
checks all six kernels and asserts P0-4 still passes every one of them.

## 0.10.0 — four roadmap items, tested rather than asserted

Four entries on the not-done list were each open for a stated reason. The
reasons had not been checked. Checking them closed two outright, narrowed a
third, and left the fourth open with a number instead of a claim.

### expcnt: refused, and shown not to arise

The parser matched `expcnt` and recorded only `vmcnt` and `lgkmcnt`, so a
wait naming `expcnt` alone became a step that waited for nothing, which
nothing in the WIR distinguished from a real wait. It is now refused.

The claim that no compiler output waits on it was worth testing rather than
repeating. Six kernels written to force one, compiled for four
architectures: twelve compiles, no `expcnt` wait. The suite also asserts no
checked-in ISA has one, so the refusal covers a case that does not arise
rather than a common one.

### The target family rule: measured

A target's wait-counter family came from its prefix, so a chip nobody had
compiled still got a model. One fence kernel compiled for twelve targets
separated into exactly the three families the rule predicts, with every
target inside a family producing identical waits and none crossing a
boundary. gfx950 and gfx1151 are now covered by evidence rather than by a
prefix that happens to match.

### The whole-range proof: tested, still open

Interval analysis over the KIR is the obvious way to close it. It bounds
sixteen of the split-K kernel's eighteen accesses and still cannot be used.
The kernel reaches byte 130292 of a 131072-byte buffer; intervals conclude
131840, which is 768 bytes past the end. The sixteen stores are a 4x4 tile,
so each thread writes at its own base plus 0 to 1548 bytes, and intervals
add the largest base to the largest tile offset although no thread attains
both. The analysis would call a correct kernel out of bounds.

Three readings of that probe were wrong before one was right, and each
pointed at a different decision. Every site unbounded, because the scalar
arguments had no declared range. Offsets of 8.4 MB, because the probe read
`bx` as the block dimension when the KIR uses it for the workgroup id and
has no block-dimension symbol at all. And one site matching a hand
computation, read as the analysis being tight, when the probe was printing
only the first four of sixteen sites. The first two readings argued for
abandoning the feature and the third argued for building it.

Comparing against a figure computed by hand, and then against every site
rather than the first, is what settled it. The probe is kept in
`docs/probes/`, and the suite re-runs it, so the argument cannot outlive the
measurement.

### Graph runs: the API did carry it

The entry said a per-run verdict was unavailable because `hipGraphLaunch`
carries only an executable graph and a stream. True of the call, false of
the API: three handles were never recorded. A node now records its graph,
`hipGraphInstantiate` records which graph an executable graph came from, and
`hipGraphLaunch` records which ran. Nine interposed entry points now.

One ordering change was needed, and it is the kind that fails quietly. A
node handle is an out-parameter, so `hipGraphAddKernelNode` now records
after the real call and only when it succeeded. A handle from a failed call
would tie a run to parameters that were never installed, and the result
would look like a valid join rather than an error, so the suite asserts the
condition is still in the source.

### What was not verified, and why

A graph has not been built, instantiated and run through the library on a
real device. No GPU was free on any attempt, the holders were other
people's jobs, and the one authorisation to evict the llama workload was for
a single occasion already used. The signatures were checked against ROCm
7.14 instead: the library builds clean with `hipcc`, all nine entry points
export, and each new function-pointer type was verified by taking the
address of the real function at that type. Both READMEs say what is
exercised against the stub and what is not.

## 0.10.1 — the probe's figure was right and its explanation was wrong

0.10.0 shipped a measured figure with a wrong reason attached, and the wrong
reason is the more interesting half.

The figure: interval analysis reads the split-K kernel's stores as reaching
byte 131840 of a 131072-byte buffer. That is correct and reproducible.

The reason given: a non-relational limit, argued from the stores being a
4x4 tile where intervals add the largest base offset to the largest tile
offset although no thread attains both. That reads well and is wrong.

The actual reason: `splitk.hip` line 76 is `if (r < M && c < N)`, and the
probe ignores branches entirely. It reads every store as if the kernel never
checked its indices. Under the guard the same arithmetic gives 131068 plus a
4-byte store, which is exactly the buffer.

One `grep` of the kernel source found it. That grep should have come before
the explanation rather than after the release, and the sequence is worth
recording: the probe produced a number, the number was explained by
reasoning about the code's shape, and the explanation was never checked
against the code. Three earlier readings of the same probe had already been
wrong, which should have raised the bar for the fourth rather than lowered
it.

An attempt to fix the probe failed, and the failure is informative. The
guard does not survive compilation as a comparison: `r < M && c < N` becomes
a `sel` chain feeding one branch, so a predicate must be decomposed before it
says anything. That part worked. What did not is that a fact true on one
block was applied to the single environment the probe shares across all
blocks, which is both unsound and imprecise: sixteen bounded stores became
one. A correct version needs an environment per block. The patch was
reverted rather than kept, because broken code in the repository is worse
than none.

The roadmap entry changed as a result. It claimed a whole-range verdict
needs a per-kernel symbolic argument. What the probe actually shows is that
an interval reading needs to respect a branch, which is ordinary and well
understood. The entry now stays open on effort and care, not impossibility.

The suite checks that both documents name the guard as the cause, and that
the guard is still in the kernel, so the explanation can neither drift back
nor go stale.

## 0.10.1 — the device check, once a card came free

0.10.0 shipped the graph join with a stated gap: it had never run on real
hardware, because every attempt found all four MI50s claimed by other
people's jobs. Two cards came free, so it ran.

A 16 GiB slice, `gpu-batch`, one card. The program adds a kernel node,
instantiates the graph and launches it twice. The library produced:

    {"record":"launch","entry":"hipGraphAddKernelNode","grid":[4,1,1],
     "block":[64,1,1],"graph":100195179870288,"node":100195179905136,...}
    {"record":"graph","entry":"hipGraphInstantiate","exec":100195179900736,
     "graph":100195179870288}
    {"record":"graph","entry":"hipGraphLaunch","exec":100195179900736}
    {"record":"graph","entry":"hipGraphLaunch","exec":100195179900736}

The graph handle agrees across the node and the instantiate record, which is
the join. `rkv.py capture` reports `run 2 time(s)` from it, and the grid and
block come back as the program set them. The kernel wrote identical results
with and without the library preloaded, so the interposition is transparent.

Two small things went wrong first. The job failed because `/work` does not
exist in that image, which needed an `emptyDir`. And the kernel in the
family example's IR is named `fill_kernel`, not `fill_ok_kernel`, so the
first join run reported the right answer and then errored on the kernel
name.

The trace is kept as `tests/fixtures/capture_graph_device.jsonl`. The
hand-written fixtures prove the join reads what it is given; this one proves
the library writes what the join expects. The job, its claim template and
its configmap were deleted, and the cluster holds nothing of mine.

## 0.10.1 — respecting the guard closed the gap entirely

Having found that the probe ignored the kernel's `if (r < M && c < N)`, the
obvious next question was whether respecting it would help. It does,
completely, and the result is worth more than the correction that led to it.

`--guards` keeps an environment per block, refines on the edge out of a
branch, and joins at merge points. On split-K it bounds all sixteen stores
at 131072 of a 131072-byte buffer, with the 4x4 tile coming out cleanly:

    site 0  offset (0, 129532)     site 4  offset (512, 130044)
    site 8  offset (1024, 130556)  site 12 offset (1536, 131068)

Still an over-approximation, which is what keeps it sound: the kernel
reaches 130292, the analysis concludes 131068 plus a 4-byte store. The
780-byte slack is inside the buffer rather than past it.

Why this version works where the first patch did not: the first decomposed
the guard correctly and then narrowed the single environment the probe
shared across all blocks. That is unsound, and sixteen bounded stores became
one. Per-edge refinement with a join at merge points is the textbook form
and needs no dominance computation, because the join does that work.

The roadmap entry has now carried two wrong reasons, and both pointed away
from what worked. The first said a whole-range verdict needs a per-kernel
symbolic argument. The second, published in 0.10.0, said the domain was too
weak. An interval analysis that respects a branch bounds this kernel.

Worth noting for its own sake: both wrong reasons were the discouraging
ones. Each said the feature needed something it did not need, and each would
have justified not attempting it. The habit that caught them is the same one
each time, which is to compute the answer by hand and compare.

The entry stays open on the distance from a Python probe to a Lean verdict.
Every transfer function needs its soundness argued in Lean, and so does the
edge refinement. That is ordinary work of a known shape.

The suite and CI run both readings and check the relationship between them,
not only the figures: the guard may only tighten, and the result must stay
at or above the 130292 the kernel really reaches. An analysis that dipped
below that would be calling an access safe it had not accounted for.

## 0.10.1 — and then the other half, which intervals really cannot do

Bounding split-K at a concrete launch raised the obvious next question: does
this settle the roadmap entry? It does not, and the `family` pair measures
exactly how much is left.

`fill_ok` guards with `i < n`, `fill_bug` with `i <= n`. At a concrete
`n = 64` the guarded analysis is exact and catches the bug: the buffer is
256 bytes, `fill_ok` stops at 256, `fill_bug` reaches 260. No slack.

Over any `n` from 1 to 100000 both answer 262144. The analysis cannot tell
the correct kernel from the buggy one. The buffer is `n` elements, so the
bound and the thing it must beat move together. Intervals take `n` at its
largest for the guard and leave the buffer symbolic, which relates nothing
to anything; at `n = 1` the buffer is four bytes and the guard admits one
thread, and interval reasoning over a range keeps neither fact.

That measurement puts both wrong reasons in their place, and neither was
simply wrong. "Non-relational limit" was the wrong explanation of the 131840
figure, which was a guard the probe skipped. It is the right description of
the range half. Each reading was applied to the wrong half of a problem that
has two.

The entry now reads as two halves: a concrete launch, solved in the probe,
and a range of launches, untouched. That is more useful than either "open"
or "closed", and it took three measurements rather than any amount of
reasoning about the code's shape.

A check across all fifteen example kernels confirmed the implementation is
not tuned to split-K: the guard only ever tightens the answer, never loosens
it, on every one.

The suite and CI run both measurements. The day a range of launches does
separate the pair, the roadmap is out of date and the tests will say so.

## 0.10.2 — P0-7's proof core, and what the KIR's own arithmetic demands

The range analysis started crossing from the Python probe into Lean. What
the crossing actually costs turned out to be the interesting part, and it is
not the analysis: it is that the KIR's arithmetic wraps and the probe's does
not.

`evalBin` truncates to `w` bits with `zx`. A bound proved against 2^64
therefore says nothing about a 32-bit add. The first version of `ivAdd` was
written against 2^64 and had to be rewritten the moment `evalBin` was read
properly. A second gap followed: `w > 64` also has to be refused, since `zx`
is the identity there and the result still wraps at 2^64.

`gep` is worse, and this is the one that would have been a silent disaster.
It sign-extends its index with `sx`. An index whose interval reaches the
sign bit is read as a value near 2^64: taking 2^31 with a scale of 4 really
gives 18446744065119617024. A transfer function that read that index as
small would report a tiny offset for an access near the top of the address
space. It is refused, and the suite pairs the refusal with the evaluation.

Three masking lemmas carry all of it: `wmask_toNat`, `zx_id` and `sx_id`.
Each says truncation or sign extension changes nothing for a value that
already fits, which is what lets a transfer function prove its bound before
the operation and keep it after.

The audit now passes 26 hand-written theorems, up from 12, with no axiom
beyond Lean's own.

Worth recording: the soundness guard here is Lean, not the tests.
Weakening `ivAdd` to accept a wrapping sum makes the module fail to build,
because the theorem is stated against `evalBin` itself. That was checked by
doing it, and the build failed at the `split` with no `if` left to split.

Two of my own guards fired during this work. The released-tag guard caught
the proof core being filed under 0.10.1, which was already published; it
was split into 0.10.2 and 0.10.1 restored byte for byte. And the audit's
negative test went green when it should have failed: it patches CLASS_A by
`str.replace` on a line I had changed, so the injection silently did
nothing. A `replace` that matches nothing fails open, which looks exactly
like the gate working. It now anchors on the list's end and asserts the
patch landed.

Still not a verdict. What remains is the checker that applies these to a
whole kernel and the induction over an execution. The certificate design is
why that is tractable: verifying an abstract interpreter means proving a
fixpoint correct, while checking its output is one local test per step,
which is what these theorems discharge.


## 0.10.2 — the composition theorem and the induction's step case

Two more theorems, and together they are the structure the rest will hang
on.

`transfer_sound` says the certificate's claim for any operation contains
whatever `evalOp` really produces. It covers every case, including the
operations the transfer function does not model: those claim `none`, which
contains everything, so the theorem holds without the operation being
understood at all. That is the refusal discipline showing up as a proof
obligation that discharges itself.

`checkStep_sound` is the induction's step case. A checked assignment
preserves the whole certificate: the write lands in the register whose claim
`checkStep` verified, and every other register keeps the claim it already
satisfied. Out of range the write is dropped and the old value stands, which
the proof has to say explicitly.

One design change came out of it and was worth the detour. `rd` reads an
out-of-range register as the default value, so a certificate claiming a
non-zero lower bound there would be wrong. `Env.holds` therefore quantifies
over every index, not only those in range. The alternative was a checker
carrying "every read is in range" as a side condition, threaded through
every proof below it. Demanding it up front costs the certificate nothing,
since `none` satisfies it.

The audit's negative test broke again, and this time its own assertion
caught it: adding a theorem moved the end of CLASS_A, which the test
anchored on. It now anchors on a sentinel comment placed there for the
purpose. The first version of this test failed silently; the second failed
loudly; the third cannot fail this way.

31 hand-written theorems, no axiom beyond Lean's own. Still not a verdict:
the fold over a block, the check across a control-flow graph, and the
induction over a whole execution remain.

## 0.10.2 — the block case, and insisting it be about the real fold

The step case folds over a block. `runStepList_sound` is the induction, and
it is short because `runStep_sound` already covers every kind of step: an
assignment writes a register whose claim was checked, and everything else
pushes an event and leaves the registers alone.

The part worth recording is what nearly went wrong. `runBlock` folds with
`Array.foldlM`, and the induction was written over a `List`. Those are
different functions. A theorem about the list version would have looked
like a proof about the tool and been a proof about a helper defined a few
lines above it. `array_fold_eq` bridges them, through
`Array.foldlM_toList`, and `block_steps_sound` is stated against the array
fold the evaluator actually performs.

That distinction is easy to lose and impossible to notice later: the
statement reads the same either way. The habit that catches it is reading
the evaluator rather than remembering it, which is the same habit that
caught `evalBin` truncating to `w` bits and `gep` sign-extending its index.

37 hand-written theorems, no axiom beyond Lean's own. Still not a verdict:
the phis, the terminator's refinement on a branch, and the induction across
blocks remain.

## 0.10.2 — the phis, and four wrong guesses about one `split`

A certificate cannot know which predecessor an execution arrived from, so
`checkPhi` demands that every arm's claim fit the destination's. Whichever
arm `find?` selects, the value is then contained. `runPhis_sound` is stated
against `runPhis` itself, through `writeBack` and the fold that collects the
pairs.

The proof was straightforward and getting Lean to agree was not. Four
attempts went into one `split`:

- `next a hfind =>` left `a` out of scope in the branch that needed it.
- `rename_i arm hfind` bound `arm : List (Nat × Val)`, the accumulator,
  because the split had reached the `Except.bind` rather than the `find?`
  inside it. A second `split` was needed.
- `Array.all_eq_true` is stated over indices, while `find?` yields
  membership, so `all_of_mem` now bridges them.
- `simpa [checkPhi] using ...` produced a term of the wrong shape; stating
  the `all` explicitly in a `have` fixed it.

Printing the goal with `trace_state` settled it in one step and should have
come before the second guess, not the fourth. Guessing at a tactic's
bindings is the same mistake as guessing at an instruction's semantics, and
it has the same cure: look.

Also factored out `Env.holds_set`, the one-register-write lemma, which the
steps and the phis both need. It was inlined in `checkStep_sound` first.

42 hand-written theorems, no axiom beyond Lean's own. Still not a verdict:
the terminator's refinement on a branch, where a guard enters and the
certificate has to become one environment per block, and the induction
across blocks.

## 0.10.2 — what the access check found before it was written

Attempting the access check turned up a gap in the design that was not
visible from the proofs already done. `Iv` bounds a `Val`'s offset. It says
nothing about which buffer that offset points into, and an access is in
bounds or out only relative to one buffer's size. So the certificate has to
claim a buffer tag per register as well as an interval.

The Python probe already does this, tracking `base` and `off` apart. The
Lean side borrowed the interval half and not the other, and nothing in the
step, block or phi proofs noticed, because none of them mentions a buffer.

That is worth recording as a kind of error the proofs cannot catch. Each
theorem so far is about registers holding values inside claimed intervals,
and every one of them is true and useful. None of them is about memory, so
the missing half of the claim stayed invisible until something tried to
reach memory. The remaining work was being described as "the induction
across blocks" when it was really that plus a representation change.

Stopping here rather than pushing on. The remaining pieces are the branch
refinement, which needs a flag traced back to the comparison that set it,
the cross-block induction, and the buffer tags. The refinement in
particular rests on an SSA fact about executions that has not been stated,
and a shortcut there would produce exactly the unsound PASS this tool must
never give. Better to leave it precisely described than half proved.

## 0.11.0 — P0-7 gives a whole-range verdict

1. Wrote `checkAccess` and proved `checkAccess_sound` against `checkEvent`
   from the bounds spec, not a second definition of "in bounds".
2. Found two conditions the first draft missed: a size that fits 64 bits,
   and a positive width. A zero-width access would otherwise be allowed to
   sit exactly at a buffer's end, which `checkEvent` rejects.
3. Proved `EventsOk_push`, `checkStepFull_events` and `checkStepFull_buf`:
   a fully checked step keeps the certificate true and every access in
   bounds.
4. Proved the phi case for the buffer half (`runPhis_buf`), the fold
   (`block_full`), the cross-block step (`runBlock_full`), the induction
   (`runFuel_full`) and the initial state (`checkInit_sound`).
5. Proved `rangeSound`: a kernel whose certificate checks performs no
   access outside its buffers, for every work item the launch admits.
6. **Tested whether the checker is satisfiable at all.** It was not. A
   hand-written kernel and certificate both failed. Two real faults:
   - A buffer claim demanded exact equality at every state, so a claim
     about any register that becomes a pointer was false before its first
     assignment. Weakened to "where it points when it points at all",
     which costs nothing because `runStep` refuses an access through a
     plain integer before pushing any event.
   - A symbol had no bound, because `transfer` returned `none` for it, and
     quantifying over every `Ctx` the type allows gives none. Added
     `SymBounds` and `Ctx.within`, so the theorem is about the work items
     a launch admits. `Ctx.within_default` proves the default is honest.
7. Re-tested: the worked certificate checks, and four broken variants do
   not. Kept all six as `lean/RKV/Examples/RangeFits.lean`, labelled
   Class B, plus a suite test and a CI step. Without them the theorem
   could become vacuous without anything noticing.
8. Audit 42 -> 64 hand-written theorems, no axiom beyond Lean's own.
   Suite 450 -> 458 checks. Fast suite 325 -> 333. CI 33 -> 36 steps.

## 0.12.0 — P0-7 reads the kernel's own guard

1. Proved the three links from a flag to a bound, each a fact about one
   execution rather than an assumption:
   - `runStepList_untouched` — nothing between the comparison and the
     branch wrote either register.
   - `provesGuard_sound` — the flag the branch tests really is that
     comparison's result, and the operand really is what was compared.
   - `guard_bound` — a true flag bounds the register.
2. `guard_bound` needs both width conditions. The value must already fit
   the comparison's width, or `zx` compares something other than what the
   certificate bounds. So must the limit.
3. Found a soundness hole while writing `provesGuard_sound`: a read past
   the end of the register file comes back as the default, so a guard
   about a register outside the file would be a claim about a zero that
   nothing wrote. Added the size invariant (`writeBack_size`,
   `runStep_size`, `runStepList_size`, `runBlock_size`) and required the
   register to be inside the file.
4. Built the per-block certificate: `Envs`, `Env.subset`, `refineEnv`,
   `GuardTab`, `guardOk`, `checkTerm`, `checkKernelAt`. The guard applies
   on the edge out of the branch that proves it, so no dominance is
   computed.
5. Proved `runBlock_at`, `runFuel_at` and `rangeSoundAt`.
6. **Tested whether the refinement does any work.** Wrote a kernel whose
   256 work items write a 256-byte buffer only because it tests
   `lx < 64`. The certificate checks; the same certificate with no guard
   claimed is refused, and so is one naming the wrong register, and so is
   a buffer that is really too small. Kept all five as
   `lean/RKV/Examples/GuardFits.lean`, labelled Class B, with a suite test
   and a CI step.
7. Two lessons repeated from earlier: `trace_state` settled the branch
   split's binders in one step after four wrong guesses at the names, and
   `by_contra` is not in core Lean.
8. Audit 64 -> 80 hand-written theorems, no axiom beyond Lean's own.
   Fast suite 333 -> 341 checks. CI 36 -> 37 steps.

## 0.13.0 — the guard a real kernel writes

1. Found that 0.12.0's guard support did not apply to the kernels it was
   built for. `if (r < M && c < N)` becomes two comparisons combined by a
   `sel` feeding one branch, so the register the branch reads is neither
   comparison's result. A two-guard test returned false and showed it.
2. Generalised `GuardTab` to a list of guards per block, with `refineEnvs`
   folding the refinement. On its own this was groundwork: a single
   comparison needs only one guard.
3. Proved `runStepList_append`, so the run splits where the walk splits
   the block.
4. Wrote `forcedNz`: a backward walk from the branch's register that
   collects what a non-zero flag forces. Backwards is the order in which
   each fact becomes available, because a `sel` is written after the
   comparisons it combines.
5. Proved `growForced_sound`. The invariant is about the end state on both
   sides, which is what lets the walk run backwards while the block runs
   forwards. The `leaves` conditions keep each fact true at the branch
   rather than only where it was learned.
6. `selForces` needs `d != cc`, `d != aa` and `d < nregs`. Without the
   first two the select would clobber its own operand; without the third
   the forced register could be outside the file, where a read is the
   default rather than anything the kernel wrote.
7. Used `trace_state` to read the destructuring shape instead of guessing
   it, after one wrong guess. That is the second time this session the
   lesson paid.
8. Tested: `lx < 64 && ly < 4` as the compiler leaves it now checks, both
   comparisons read. Dropping either guard is refused, and so is a guard
   whose flag the branch does not force. Kept as
   `lean/RKV/Examples/ChainFits.lean`, Class B, with a suite test and a
   CI step.
9. Audit 80 -> 84 hand-written theorems. Fast suite 341 -> 349 checks.
10. Then checked which comparison real IR uses: 44 `slt`, no `ult`, across
    this repository's examples. An unsigned-only guard would never have
    fired. Added `Guard.signed`, defaulting to signed, and restated both
    width conditions against the sign bit: a value at or above
    `2 ^ (w - 1)` is negative to a signed comparison and would bound a
    value far above the limit. Both refusals are in the suite, paired with
    the sound case.
11. One script nearly deleted the file: a slice bounded by `end RKV` ran
    to the file's last line. The assert that followed fired first, so
    nothing was written. Bound such a slice by the next section, never by
    a token that recurs at the end.
12. Hardened the probe: it keyed each argument's range by its position in
    the parameter list, not by the register the steps name. The two agree
    today, because the parameters are the first values the frontend
    numbers, but nothing in the KIR says they must, and a mismatch would
    read one argument's range as another's. The change moves no figure:
    the split-K run is identical byte for byte.

## 0.14.0 — the limit a kernel really compares against

1. Checked what the example IR actually compares: every `icmp slt` has two
   registers, never a literal. A kernel guards its indices against its own
   arguments, so 0.13.0's literal-only guard would never have fired.
2. Added `Guard.limReg`. The register counts as a limit only when the
   certificate pins it to exactly one value, which `guardOk` requires:
   otherwise the comparison is against whatever it happened to hold.
3. `provesGuard` now checks the block writes none of the guard's registers
   after the comparison, the limit register included, and
   `Guard.distinct` keeps the flag separate from both operands.
4. Tested: `if (i < n)` with `n` an argument now checks, and an unpinned
   limit register is refused. Kept as `lean/RKV/Examples/ArgFits.lean`.
5. **A scripted slice nearly cost two sections.** Replacing a theorem by
   slicing from its doc comment to the next section header consumed
   `guard_bound` and the whole `Envs` section with it. The build caught
   it, `git checkout` restored it, and the rewrite was redone as targeted
   replacements plus one line-bounded splice. Slice by the declaration's
   own last line, never by a later landmark.

## 0.15.0 — the whole check, on a kernel this repository compiled

1. Counted the operations a real address uses: the split-K kernel builds
   its addresses from 13 shifts, 11 ors, 3 right shifts, 3 ands and 24
   sign extensions, and only 5 adds. A transfer function that stopped at
   add and multiply claimed nothing about any of them.
2. Added nine transfer functions with their soundness theorems. Most need
   no width guard, because truncation only ever shrinks. The two that can
   wrap before truncation, a left shift and a subtraction, are refused
   where they would.
3. **Caught an unsound bound before it shipped.** `ivLshr` divided its
   bound by a constant shift amount. The shift amount is itself truncated
   to the operation's width, so a claim of "shift by `k`" does not mean
   the hardware shifts by `k`, and a smaller shift divides by less. Lean
   rejected the proof, which is how it was found. The bound now stands
   unchanged, and the Python mirror was corrected to match.
4. Took `examples/family/fill_ok.hip`, two lines of HIP, through the whole
   check. Clang turns the index into a shift, an add, a signed compare
   against the argument `n`, a sign extension and a `getelementptr`. The
   frontend's own KIR for it, register numbering and all, now carries a
   certificate `checkKernelAt` accepts, and `rangeSoundAt` turns that into
   the claim for every work item two blocks of 64 admit.
5. Wrote `frontend/range_cert.py`, which builds the certificate from the
   KIR and the launch. It reproduced the hand-derived certificate register
   for register on the first run. Lean alone decides whether a certificate
   holds, so a mistake in the emitter cannot become a wrong PASS.
6. **Found why 0.13.0's build was red.** The workflow held a second copy
   of a Lean snippet that still used the old `GuardTab`. This suite's copy
   had been updated and the workflow's had not. The suite now reads the
   workflow and refuses a stale snippet.
7. Replaced the hand-written number-word table with a speller. It had
   grown by hand every release and broken the suite each time a count
   passed its end.

## 0.16.0 — P0-7 as a spec the tool can run

1. Wired `p0_7` through `rkv.py check`: the case file asks, the emitter
   builds a certificate, Lean decides, the tool reports.
2. Made the emitted theorem conditional on the certificate checking, so a
   kernel the analysis cannot bound still compiles and is reported
   UNDECIDED. A false is never a counterexample, and nothing is blamed on
   the kernel.
3. **Caught a misleading report before release.** On `fill_bug` the tool
   printed P0-7 PASS beside P0-1 FAIL for one kernel. Both are right:
   P0-7's certificate covers the base launch, one block of 64 with
   n = 64, where the index never reaches 64 and the kernel really is in
   bounds; P0-1 fails on the family's n = 1. Side by side that reads as a
   contradiction. Each verdict now names the launch it covers, and both
   say the other decided a different one.
4. Tightened the spec's title from "for the whole launch" to "for every
   work item of one launch", so the scope is in the one line a reader
   always sees.
5. Wrote the P0-7 section of `docs/specs.md`, including what a false
   means and what the spec does not cover.

## 0.16.1 — a phrase broken across a line break

1. Version 0.16.0's build was red. The suite greps the README for
   "ninety-three theorems"; Markdown wraps at about 76 columns, so the
   phrase landed across a line break and was absent as a literal while
   reading perfectly.
2. The roadmap paragraph was edited after the last suite run, which is
   why nothing caught it. **Run the suite after the last edit, not before
   it.**
3. The doc checks now read the README with its line breaks flattened, so
   wrapping cannot defeat a phrase they look for. The paragraph was then
   put back to its natural wrapping to prove the fix works.

## 0.17.0 — widening, and a refusal with a reason

1. Asked P0-7 about split-K and found two faults. The interval walk never
   settled, because the lattice has no finite height and a loop raises a
   bound forever. Then the tool emitted a certificate anyway, 40 blocks by
   558 registers, and Lean ran out of recursion depth on the literal and
   reported ERROR, blaming the tool for a kernel it had merely declined to
   bound.
2. Added widening. A bound still rising after 25 passes over one block is
   given up on. The number is measured, not guessed: at 3 passes the
   analysis gives up on 61% of its claims, at 25 on 3.7%, and past 25
   nothing improves but the cost.
3. Added a check in the frontend for whether the certificate it would
   propose can put every access inside a buffer, and a refusal with the
   reason when it cannot. The tool now reports the loop-carried load by
   name, which is the limitation this project has documented all along.
4. **Fixed a refusal that took the other specs with it.** A P0-7 refusal
   reported P0-1, P0-2, P0-4 and P0-5 as UNDECIDED too, which would have
   hid a real counterexample behind an analysis that merely declined.
5. Ran the fast suite as the last step before the commit, which is the
   lesson from 0.16.0.
6. Took P0-7 back out of split-K's kept case file. Asking downgraded the
   kernel's headline from PASS to UNDECIDED, because a spec that declines
   outranks one that passes, and nothing is wrong with that kernel. The
   suite and the workflow ask on a copy, so the refusal is still
   exercised on every run.

## 0.18.0 — P0-7 covers every launch a family declares

1. Closed the scope gap 0.16.0 papered over with a note. A case file with
   a `family` block declares several launches, and the verdict has to
   cover each of them, not only the base launch.
2. Each member now gets its own certificate, its own guards and its own
   kernel, with that member's argument values. A member the analysis
   cannot bound declines the whole spec and names it.
3. **The two specs now agree.** On `fill_ok` both pass over 7 launches.
   On `fill_bug` P0-1 fails at n=1 and P0-7 declines at n=1, pointing at
   the same store. `fill_bug` is bounded only at n=64 and n=128, the
   exact multiples of the block size where the bug is invisible.
4. Removed the notes 0.16.0 added to explain that a P0-7 PASS and a P0-1
   FAIL were about different launches. They are not any more.

## 0.18.1 — the build ran out of time

1. Version 0.18.0's run was cancelled, not failed: the job's budget was 30
   minutes and it used exactly that, stopping part way through the P0-7
   steps.
2. Measured where the time goes. The suite alone takes about 19 minutes
   on a runner, out of 30; the named steps add roughly ten.
3. Raised the budget to 50 minutes. The suite has grown from 478 checks
   to 566 this session, so the job genuinely needs longer.

## 0.18.2 — the same red build, twice

1. Version 0.18.1's build was red for the reason 0.13.0's was: the
   workflow held a second copy of a check this suite makes, and only this
   suite's copy had been updated. A step about P0-7 still asserted the
   notes 0.18.0 removed.
2. Added `--only <name>` to the suite, and pointed four workflow steps at
   it. The check now lives in one place, and the step still says which
   claim it is about.
3. Taught the suite to read the workflow and refuse a step that mentions
   P0-7 and keeps its own copy of a verdict. Checked that the rule bites
   by putting a stale assertion back and watching it fail.
4. Kept the rule narrow. The older steps assert verdicts too, but each is
   the only copy of its check, so none of them can drift from another.

## 0.18.3 — two statements the releases had overtaken

1. Searched the repository for claims the work had made false. Found two.
2. The roadmap's first entry still said P0-7 was done "for one launch".
   It has covered every launch a case file declares since 0.18.0.
3. The probe write-up still said the Lean side could not find a
   certificate and that split-K got no verdict. The frontend finds one,
   and split-K gets an answer: a refusal naming the loop-carried load.

## 0.19.0 — bounds that move with a launch's argument

1. Took the roadmap's first entry at its word rather than reclassifying
   it. A range of launches needs a bound that grows with `n`, because
   over a range the address and the buffer both do.
2. Built `RKV/Spec/Linear.lean`: a bound is `const + Σ coeff[i]*param[i]`,
   with an `Int` constant so a guard against an argument can give a bound
   one below it.
3. Proved the comparison sound for every argument value at once. Ten new
   hand-written theorems, so the audit reads 103, up from 93.
4. Checked the result on the repository's own pair. `fill_ok` fits for
   every `n`; `fill_bug` does not. The theorem quantifies over `n`.
5. Hit two things core Lean does not have: `push_cast` and `ring` are
   Mathlib, and `Int.natCast_add` is the name that exists. Also hit a
   panic: compiled `xs[i]!` aborts on a short array, so every coefficient
   read became the total `getD`.
6. Said plainly what is NOT done. The kernel walk still carries numbers,
   so P0-7 still enumerates. A range is decided by hand for now.

## 0.20.0 — from a guard to a buffer

1. Carried the reasoning the rest of the way, so the bounds are no longer
   written by hand. A guard against an argument gives `i <= n - 1`, the
   element size scales it to bytes, and the result is compared with the
   buffer. `guardedAccessFits_sound` concludes with the argument, the
   register file and the index all variables. The audit reads 114.
2. Hit two more core-Lean gaps: `push_cast` is Mathlib, and omega reads
   `i * scale` and `scale * i` as different atoms, so the products have
   to be put in the same order first.
3. Found a second panic of the same kind as 0.19.0's: `LinB.eval` read
   its argument list with `vals[i]!`. Both reads are now `getD`.
4. The suite refused an edit to v0.19.0's changelog section, which was
   already released. Filed this work under 0.20.0 instead.
5. Still not done, and still said so: nothing reads a kernel's IR and
   proposes a range, so P0-7 enumerates and a range is stated by hand.

## 0.21.0 — P0-8, a verdict about a range

1. Wrote `frontend/range_family.py`, which reads five things off a
   kernel: the argument's register, the guard against it, the element
   size, the access width, and the buffer's size as a linear form.
2. Found the buggy kernel was declined for its SHAPE, not its
   arithmetic: `i <= n` compiles to `icmp sgt` with the branch inverted,
   so the store is on the `else` edge. A decline like that proves
   nothing, so both shapes are now read.
3. With both read, the verdict turns on one term. The suite checks the
   two accesses differ in nothing but the guard's strictness.
4. Emitted a theorem per access that concludes the real bounds property.
   The first version was vacuous (`verdict8 = true -> verdict8 = true`)
   and was replaced.
5. Wired p0_8 through `emit_lean` and `rkv.py`. Two things were missing:
   `family.py` rejected the `range` key, and the generated module did not
   import `RKV.Spec.Linear`.
6. Fixed a note that contradicted its own verdict: a declined range was
   saying it had covered every launch.
7. The tool now answers: `fill_ok` PASS over n in 1..100000, `fill_bug`
   UNDECIDED. The audit reads 118.

## 0.21.1 — the roadmap says what is actually open

1. Retargeted the roadmap's first entry. It read "a whole-range proof,
   for a range of launches", which P0-8 built. What remains under it is
   the split-K kernel's two loop-carried matrix loads.
2. First attempt deleted the entry outright. That lost the record of a
   wrong published diagnosis, and three suite checks caught it. Restored
   the entry and edited it in place instead.
3. The suite then caught a duplicated paragraph from the restore. Removed
   it.
4. Did NOT reclassify anything. The four other entries are boundaries
   with measurement behind them, and each says what settles it.
5. Version 0.21.0's build was red for a trap this repository has hit
   before: the workflow's frontend step does not build Lean, and the two
   new tests asked for one. They now skip their Lean part there.

## 0.21.2 — a spec that cannot answer must not stop the run

1. Version 0.21.1's build was red. A workflow step strips a case file's
   family block; that file now asks for P0-8, which cannot answer without
   a range, so the headline became UNDECIDED and `set -e` stopped the
   step.
2. Checked the behaviour before changing it. P0-8 declined with its
   reason and P0-1 and P0-3 still answered, which is correct.
3. Let the exit stand in that step, and asserted the decline there.
4. The suite had no check on this path. Added one, so the same red build
   cannot come back.

## 0.22.0 — one environment per incoming edge

1. Attacked the roadmap's first open entry: split-K's two loop-carried
   matrix loads. Experimented in a scratch copy of the frontend first,
   so the repository stayed clean while the cause was being found.
2. Four causes turned up on the proposer side, and the four together
   took the block-4 load from "the offset is not bounded" to
   "reaches byte 131196 of a 131072-byte buffer": 124 bytes over.
3. Sharpening the bitwise `or` closed those 124 bytes. The two loads
   then fitted, and the blocker moved to a different access.
4. Checked the result against the Lean checker before believing it, and
   the check failed. `checkPhi` reads every phi arm in the block's own
   environment, so a counter that grows can never fit its own claim,
   whatever the certificate says. The proposer had been improved past
   what the checker could accept.
5. Reverted the three proposer changes that outran the checker. A
   proposer that emits certificates the checker refuses is a bug in the
   proposer, not progress, even though a refused certificate degrades to
   UNDECIDED and never to a wrong PASS.
6. Kept the three improvements the checker does accept, each proved:
   `ivLshr` divides by a pinned shift, `ivOr` takes the tighter of two
   bounds, and `guard_bound_le` takes a limit register bounded above
   rather than pinned. Cross-checked the `or` mirror against Lean on all
   324 pairs of a value grid.
7. Then did the checker work itself. `edgeEnv` names what each edge
   delivers, `checkPhiAt` reads each arm through it, `runBlock_at`
   carries which edge control arrived on, and `edgeEnv_subset` shows the
   stronger invariant implies the weaker one the rest of the proof uses.
8. A run now starts with `prev` past the last block. Control reaches the
   entry from outside, not along an edge, and saying so is what makes
   the entry case of the induction go through.
9. Measured the result on the loop itself: the back edge now carries the
   guard it passed, so the counter is 1791 on it rather than 2047.
10. One step short. The refinement bounds the register the guard names,
    so the value the edge really carries, `counter + 256`, keeps the
    block's claim of 2303. Recorded that in `Examples/LoopCarried.lean`
    as evaluated fact rather than prose, and said what would close it.
11. Did NOT claim the entry closed. The roadmap says how far it got and
    where it stops.

## 0.23.0 — a loop-carried address, bounded

1. Picked up where 0.22.0 stopped: the back edge carried the guard, but
   the value it really carries is computed from the guarded register and
   kept the block's own claim.
2. Added `reDerive`, which reads the block's steps again under the edge's
   refinement, and meets each result with the claim already there so an
   edge can only narrow what the block claims.
3. The side condition is what makes it sound, and it had to be asked, not
   assumed: `reReadable` checks that no later step overwrites what an
   earlier one read or wrote, and that no step reads the register it
   writes. `evalOp_congr` is what it buys.
4. Measured on the loop before believing it: the back edge now carries
   counter 1791 and next-counter 2047, the address is 252, and the load
   is proved inside a 256-byte buffer. Four bytes short it is refused,
   and without the guard it is refused.
5. Ported the proposer to match, and measured split-K: both loop-carried
   counters bound at exactly 2047, the shift divides them to 63, and both
   loads fit. The roadmap's first open entry is closed.
6. The kernel is still declined, for a different access: one LDS read,
   four bytes past its tile. Named it in the roadmap rather than letting
   the old entry read as if nothing were left.
7. Version 0.22.0's build was red for the same trap as three releases
   before it: a workflow step held its own copy of a check that
   `guard_bound_le` had just made untrue. Converted the step to name a
   suite test, and widened the test to cover all three cases.

## 0.24.0 — P0-7 proves the split-K kernel

1. Traced the one access 0.23.0 left: an LDS read at 8196 bytes of an
   8192-byte tile, addressed by `(lx >>> 2 &&& 252) <<< 7 ||| 384`.
2. Checked whether `ivOr` could be sharpened, and showed it could not:
   `8063 ||| 384` is `8191`, so 8191 is exact for an unconstrained
   `a <= 8064`. The alignment was genuinely required, not a shortcut.
3. Sharpened `ivAnd` first, which needs no environment: a one-value
   second operand is a mask, and the bits it clears are bits the result
   cannot carry. Measured the effect: one byte. Not the answer, but
   correct and proved.
4. Built the alignment layer: `AlignEnv`, `alignOf`, `ivRound`, and a
   theorem per operation. Kept it beside `Env` rather than inside `Iv`,
   so no existing theorem changed meaning.
5. Threaded `AlignEnv.holds` through the whole chain as a third
   invariant. Twenty-odd signatures; mechanical, but each proof had to
   be re-closed.
6. Dropped four theorems by slicing a region to the next section header
   instead of to a declaration's own last line — the mistake my own notes
   warn about. Caught it by diffing the declaration names against HEAD,
   and restored them from git.
7. Mirrored the layer in the proposer and measured split-K: every access
   bounded.
8. Then checked the certificate against the checker, which refused it.
   Two emitter faults on a path no kernel had reached, and one real gap:
   `checkTerm` compared the un-re-read refinement while `edgeEnv`
   re-reads. Made them ask the same question.
9. P0-7 PASSES on split-K. Added it to the kept case file, which had
   left it out only because the kernel was declined.

## 0.24.1 — the inline-copy trap, closed

1. Version 0.24.0 shipped red: the step "The whole-range verdict must not
   be vacuous" held its own copy of a `checkKernel` call, and 0.24.0 gave
   that function an alignment argument. Fifth release lost the same way.
2. Found five more steps of the same kind and removed all six. Every
   example's verdict now lives in one suite test, and the workflow names
   it instead of repeating it.
3. Moved the stale-guard-table check to where the probes now are, and
   added one that fails if a workflow step starts holding a Lean probe
   again. The trap is closed by a check, not by care.
4. Six steps became one: five fewer Lean builds per run.
5. Fixed the README's roadmap, where the closed split-K entry's body had
   been left attached to the next open entry.

## 0.25.0 — a float is not its bits

1. Read the roadmap's float entry and checked its claim before building.
   It was right, but not for the reason written: bit equality is the
   correct test for whether the BYTES are deterministic. What is wrong is
   calling the difference a fault, because a reader of the float sees one
   number where a reader of the bytes sees two.
2. Found Lean core has `Float.ofBits`, `Float32.ofBits` and `isNaN`, so
   the predicate needs no second model of IEEE 754. Measured first: the
   two zeros compare equal with different bits, and `==` is false for a
   `nan` against itself.
3. Added the stored value's float width to the contract, per site, as a
   defaulted field beside `laneDep`. Nothing existing had to change.
4. Read the width off real compiled IR. All three lane-conflict kernels
   store a 32-bit float to LDS, and the slicer says so.
5. Checked the direction of any error: a wrong width moves a fault to
   undecided, never to a pass. The verdict that means something is safe
   either way.
6. Re-ran every lane-conflict case. All six verdicts unchanged, including
   the integer fault, which must stay a fault.
7. Wrote a hand-written Lean kernel for the case no compiled kernel here
   exhibits, and labelled it as hand-written. It measures all three
   verdicts, including the one that proves the fix does not blind the
   checker.

## 0.25.1 — the second release trap, closed

1. Version 0.25.0 shipped red: the README's worked-example count was
   edited after the last test run. The suite checks the count, so the
   check was there and was simply not re-run.
2. Fixed the count. A Lean example module is not a worked example.
3. Closed the trap the same way as the first one -- with a check, not with
   care. `rkv.py release` refuses an uncommitted tree, a failing fast
   suite, a failing audit, or a failing full suite.
4. Wrote `RELEASING.md`, and a suite test that asserts the gate exists,
   refuses a dirty tree, and runs the suite rather than only a version
   check.
5. Used the gate to release this.

## 0.26.0 — the expcnt gap, bounded from the source

1. Read the roadmap's `expcnt` entry. It rested on a count: twelve
   compiles across four architectures emitted no such wait. A count is
   weaker than a reason, and it says nothing about the next kernel.
2. Considered building the model, then stopped at the question that
   decides soundness: which registers does the counter hold? Marking too
   many gives a false fault, marking too few gives a false pass. Neither
   is acceptable, and I did not know the answer.
3. Read AMD's ISA guide and LLVM's own `SIInsertWaitcnts.cpp` instead of
   guessing. Four paths reach `EXP_CNT`: a buffer or image store, an
   export, a GDS operation, and `LDSDIR`.
4. Found the predicate that settles the only path that looked like it
   should apply. `vmemWriteNeedsExpWaitcnt()` is
   `getGeneration() < SEA_ISLANDS`, so it is false for gfx9, gfx10, gfx11
   and gfx12 alike.
5. And found why a compute kernel misses it twice over: a plain
   `global_store_dword` is a `FLAT` instruction, and the `FLAT` branch is
   taken first. It counts on `vmcnt` or `vscnt`, never `expcnt`.
6. Wrote the reason down with the table, and a test that fails if the
   reason goes missing or the refusal stops working. The gap is now
   bounded and narrow: a graphics shader, a hand-written GDS sequence, or
   a Southern Islands buffer store.

## 0.27.0 — P0-9, a verdict for a copy node

1. Read the roadmap's entry on a graph's non-kernel nodes. Two kinds sit
   under it, and they are not alike: a memory copy can have a verdict, and
   a host callback cannot.
2. Wrote the Lean core first, because it is the part that has to be
   proved: `sideFits`, `copyFits`, `copiesFit`, and four theorems. It
   compiled clean on the first attempt, which the alignment work did not.
3. Checked the audit before believing it. All four are Class A, so the
   count went 155 to 159.
4. Asked both sides. A copy that reads past the end of its source is a
   fault even when the destination is large enough.
5. Refused a zero-byte copy rather than passing it. Passing one would let
   a trace claim an empty copy was checked.
6. Added the capture hook and compiled it against the HIP stub, which
   needed `hipMemcpyKind` adding. A pointer the runtime will not resolve
   is recorded as refused, never guessed at.
7. Measured all three verdicts end to end: PASS, FAIL with the figures of
   both sides, and UNDECIDED for a host pointer.
8. The suite caught the entry-point count going from nine to ten in three
   places at once. That check earned its keep.

## 0.27.1 — the third release trap, closed

1. Version 0.27.0 shipped red. The new P0-9 test shells out to a command
   that runs Lean, and CI runs the frontend pass BEFORE it builds Lean.
   The test reported a missing build as a wrong verdict.
2. Added the guard every other Lean-dependent test already has: say it is
   skipping, rather than answer wrongly.
3. Asked why the gate missed it. Because the build always exists here, so
   no local run can reproduce CI's first pass.
4. Made the gate run the fast suite a second time in a clean clone, which
   has no build and is exactly CI's starting state. It takes about a
   minute, so it runs in `release --fast` too.
5. Measured it: 556 checks pass in the clone, against 637 with a build.
   The difference is the Lean-dependent checks saying they are skipping.

## 0.28.0 — what a flat operation needs, settled

1. Read the roadmap's targets entry. "Targets past gfx12" needs a target
   that does not exist yet, but the entry named a part that could be
   settled: a `flat_*` operation on gfx12, refused for want of a model.
2. Read LLVM rather than guessed, as with `expcnt`. The compiler does not
   prove a flat address avoids LDS. It reads the address space on each
   memory operand, sending the LDS event for `LOCAL` or `FLAT` and not for
   `GLOBAL`.
3. Saw what that means for a tool that reads assembly: the address space
   is a fact of the compiler's own data, and `flat_load_dword v5, v[0:1]`
   does not carry it. The model cannot decide, because its input cannot
   say.
4. Checked the direction of the existing strict reading before defending
   it. More counters pending makes a PASS harder to earn, so a wrong PASS
   cannot come of it. A wrong FAIL could.
5. Measured the repository itself: no kernel here emits a flat memory
   operation at all. The accepting path is strict, sound in the direction
   that matters, and unexercised -- and now says so.
6. Wrote a test that keeps the measurement honest, so a kernel that ever
   emits one makes the note be revisited.

## 0.29.0 — the compiler blocker, lifted

1. The roadmap's first entry had been waiting on a compiler, and no
   machine here has one. Checked whether that was still true rather than
   assuming it: the cluster node holds ROCm 7.2, and compiling needs no
   GPU at all.
2. Compiled in a pod with no GPU claim, so no card was taken from anyone.
   The first attempt failed for want of a C++ standard library; the
   cached image has one.
3. Wrote two kernels differing only in a shift: 0.0 against -0.0, and 0.0
   against 2.0. Both have 64 lanes write one LDS byte at one instruction.
4. Measured the bug before fixing it. `lane_zero` read FAIL -- the false
   fault, on real compiler output.
5. Found why reading the store's own type was not enough. The compiler
   folds the bitcast away and emits `store i32` into a global declared
   `float`. The store says integer; the buffer and the load say float.
6. Read the buffer's element type instead, following the store's pointer
   through a getelementptr to find the global.
7. Checked the direction before believing it: reading a site as a float
   only moves a fault to undecided, never to a pass.
8. Re-measured everything. `lane_zero` UNDECIDED, `lane_two` FAIL, and all
   six earlier lane-conflict verdicts unchanged -- `lane_int` included,
   whose `[64 x i32]` buffer keeps the other side honest.
9. Deleted every job and claim when done.

## 0.30.0 — the expcnt wait, measured at last

1. The roadmap said no compiled kernel here emitted an `expcnt` wait, so a
   model had nothing to check itself against. With a compiler in reach,
   that became a question to answer rather than a limit to accept.
2. LLVM says GDS is the one path to `EXP_CNT` a compute kernel can take.
   Wrote a kernel using the GWS builtins, which are GDS operations the
   compiler tracks rather than opaque assembly.
3. It emits them: `s_waitcnt vmcnt(0) expcnt(0) lgkmcnt(0)` before each
   `ds_gws_*`. Measured on gfx906, gfx1030 and gfx1100.
4. Checked the shape, which is what decides whether the tool refuses.
   Every one names `vmcnt` and `lgkmcnt` too. None names `expcnt` alone.
5. Ran the tool on it. The frontend reads it with zero refusals, and P0-5
   returns PASS.
6. gfx1200 does not compile the kernel at all: `ds_gws_barrier` needs
   target feature `gws`, which gfx12 does not have. That is a clean
   finding, not a failure.
7. Kept the assembly as a fixture, with a test that fails if the refusal
   stops working or the waits change shape.

## 0.31.0 — P0-10, and a fault the compiler left behind

1. Measuring the expcnt wait (0.30.0) showed what was really missing. The
   waits themselves are readable. What had no model was the hazard expcnt
   guards, which is write-after-read, not the read-after-write P0-5 asks
   about. So it is a spec of its own, not a patch to P0-5.
2. Built it beside P0-5, not inside it, with its own small state. No
   theorem about the other model changes meaning.
3. Proved nine theorems by hand before trusting any verdict: a wait at zero
   clears everything, a wait that does not name expcnt changes nothing, the
   merge keeps the stricter count, and the verdict holds only when the
   fixpoint settled.
4. Probed the model on seven hand-built cases before writing a frontend,
   including a branch where one arm waits and the other does not. All seven
   behaved as designed.
5. Faced the real design question: deciding this needs to know which
   register each instruction writes. A prefix rule cannot tell v_add_u32
   from v_add_co_u32, and a missed write is a missed hazard, which is a
   wrong PASS. So the allow-list is by exact mnemonic, and everything else
   is refused.
6. Checked the refusal does real work: examples/splitk-gfx12 is refused
   because it uses v_dual_mov_b32, which writes two registers.
7. Validated three ways. The compiler's own kernel passes. A hand-weakened
   copy fails. And the inline-assembly kernel -- unmodified compiler output
   -- fails, because LLVM cannot see a GDS operation inside inline assembly
   and so never inserted the wait.
8. The third case is what the roadmap said this needed: assembly where the
   compiler got it wrong. It was already in the file.

## 0.32.0 — the node nothing saw

1. Went to answer the roadmap's host-callback entry. The answer is short:
   a callback is arbitrary host code, with no instructions to read and no
   extents to bound, so it cannot have a verdict.
2. Checked what the tool actually did with one, rather than stopping at
   the answer. It did nothing: the library never interposed
   hipGraphAddHostNode, so the node left no trace of itself.
3. That is worse than a missing verdict. A graph of five nodes with two
   recorded read exactly like a graph of two, and P0-9 said "every
   memory-copy node" over a graph it had only partly seen.
4. Fixed the claim before adding features. The library asks the runtime
   how many nodes a graph holds, and a graph with fewer recorded nodes
   than it holds now gets no verdict.
5. Treated a trace with no count the same way. Its completeness is just as
   unknown, and an older capture must not read as a complete one.
6. Interposed the three missing kinds. A host callback is refused by name,
   with its callback address. A memset gets a real verdict, because it has
   an extent. An empty node is recorded so the count adds up.
7. Allowed for a 2D memset's pitch, so its extent is never understated.
8. Checked that a fault is still a fault whatever the census says.

## 0.33.0 — a verdict that outlived its parameters

1. The node census (0.32.0) answers "did the tool see every node". It does
   not answer "are the parameters still the ones it saw". Looked for ways
   those could change without adding a node.
2. Found two. hipGraphExecUpdate replaces every node's parameters from
   another graph. hipGraphExecMemcpyNodeSetParams1D replaces one copy
   node's extents. Neither adds a node, so the census counts still add up.
3. Interposed both. An accepted update retracts the verdict, naming the
   exec and the graph the parameters came from.
4. Did not over-refuse. An update the runtime rejects leaves the old
   parameters in place, so the old verdict stands; that is a note, not a
   refusal.
5. Gave replaced extents a real verdict rather than only a warning. They
   are recorded against the exec and decided by P0-9, because those are
   the extents a run will copy.
6. Checked it on a replacement that is out of bounds: 2048 bytes from
   offset 1024 of a 2048-byte buffer. It reads FAIL, and the fault names
   the replacement entry point rather than the original node.

## 0.34.0 — the graph nobody added

1. The node census (0.32.0) refuses a graph whose nodes it did not see.
   Asked which real programs that would refuse, rather than assuming the
   fixtures were representative.
2. Stream capture is the answer, and it is how most frameworks build a
   graph. There is no hipGraphAdd* call at all: HIP turns ordinary
   launches on a capturing stream into nodes.
3. So a captured graph held zero recorded nodes against a census of N and
   was refused. Correct, and useless.
4. Found that the launch hooks already saw those launches. Only the tie
   was missing: which graph a launch became.
5. Asked the runtime whether a stream is capturing, rather than tracking
   it here. A capture begun on one stream spreads to another through an
   event, so our own bookkeeping would be a guess.
6. Took the strict reading where the runtime will not answer: that launch
   counts towards no graph, so the graph is refused rather than credited.
7. Refused a capture with no end, and said how many launches were left
   untied.
8. Checked the arithmetic does real work: one more node in the census and
   the same trace is refused.

## 0.35.0 — one answer per node kind

1. Asked how many graph node kinds the library still did not see, rather
   than stopping at the ones already fixed. Four.
2. Resisted giving them one answer. A node that touches no memory needs no
   verdict; a node whose extent cannot be bounded needs a refusal; a child
   graph needs its own accounting.
3. Decided a 3D copy only when its extent is one row of one slice, which
   is a flat copy stated in 3D. Past that the bytes depend on the pitch,
   the xsize and the position, and understating them would be a wrong PASS.
4. Recorded the refused 3D copy anyway. That earns its place: the node
   counts in the census and is named, instead of leaving the whole graph
   refused for holding something nobody saw.
5. Counted a child graph where it is added, because a child graph is never
   instantiated and so would never be counted. A child whose own nodes add
   up is now decided, and its own copy nodes are decided too.
6. Made event and empty nodes raise nothing. A report whose refusals are
   mostly noise is one whose refusals stop being read.

## 0.36.0 — the same hole, for the other node kinds

1. 0.33.0 closed a stale-verdict hole for 1D copy extents. Asked which
   other entry points could replace an extent the same way, rather than
   treating the one fix as the whole answer.
2. Two: hipGraphExecMemsetNodeSetParams and
   hipGraphExecMemcpyNodeSetParams. Both were the same hole.
3. Decided the replaced memset extent, with the pitch allowed for, exactly
   as the node-adding form does.
4. Decided the replaced 3D parameters only when flat, and refused the rest,
   for the same reason the node-adding form does.
5. Checked it on a replacement that writes past the buffer: 4096 bytes
   into a 2048-byte buffer. It reads FAIL, and names the setter.
6. Wrote down why the other exec-side setters need nothing, rather than
   leaving it implied: an event setter touches no memory, a host node is
   refused already, and a child-graph setter is decided by that child's
   own accounting.
7. Two of my own checks were wrong, not the code: a count regex cut
   "twenty-three" at the hyphen, and a refusal test matched the word PASS
   inside the refusal's own explanation. Fixed both to read the verdict
   line.

## 0.37.0 — the buffer that does not exist yet

1. Asked which copies P0-9 still refused for want of an extent, rather
   than assuming the refusals were all host pointers.
2. A graph's own allocation is one. hipPointerGetAttribute answers for
   memory that exists, and a graph allocation does not exist until the
   graph runs, so such a pointer had no extent at all.
3. The allocation node states the size. Took the extent from the node,
   which is not a guess: that is the size it will allocate and the pointer
   it will produce.
4. Found the join was impossible as things stood: a refused extent carried
   no pointer. Added it.
5. Checked the bound is real, not a formality: a copy of 1024 bytes from
   offset 512 of a 1024-byte allocation reads FAIL.
6. Counted the allocation node in the graph's census. Without that the
   good case read UNDECIDED for a node that was plainly there.
7. Recorded a free node and answered nothing for it. Whether a copy is
   ordered before or after the free is a question about the graph's edges,
   and this library records nodes.

## 0.38.0 — twenty-five hooks that had never run

1. Counted what the host library's test actually proved. `make check`
   compiles it against a stub and says so in its own comment: it cannot be
   run. Twenty-five interposed entry points, none ever executed.
2. Ran it, on a 16 GB slice of one MI50. The library would not even
   compile against the real ROCm header: three hooks had the wrong
   parameter types, and the stub had agreed with all three.
3. Found a real bug among the warnings I had skimmed past: two census
   calls sat outside the `if` meant to guard them, so a failed instantiate
   still emitted a node census.
4. Made `make check` pass -Werror, so a missed warning cannot recur, and
   made the stub declare what the real header declares.
5. Read the real header rather than guessing again. It showed that an
   invalidated capture counts as a status, and my `status != 0` would have
   credited a launch to a graph that never came to be.
6. Re-ran. Every node kind returned hipSuccess, hipGraphGetNodes said ten,
   and the library recorded exactly ten for that graph. The child graph's
   node was recorded under the child's handle and its census said one.
7. Ran the verdict on the real trace. Six copy nodes decided, none refused.
8. The real trace found three reporting faults the fixtures had not: a
   fallback label, a freed pointer called a callback, and an exec updated
   from its own graph refused as though something had changed. Fixed all
   three; the last was the one that mattered.
9. The exercise hangs in hipStreamSynchronize after a graph with a
   memory-free node, identically with and without the library preloaded.
   Recorded as a runtime behaviour, not claimed as ours.
10. Deleted the job and the claim template. Both cards free again.

## 0.39.0 — the last roadmap entry, closed by measuring

1. Re-read the one open entry instead of accepting its own summary. It said
   targets past gfx12 need a chip that does not exist.
2. Asked the toolchain what chips it knows. It knows forty-seven real ones,
   including gfx1250 and gfx1251 -- past gfx1201, and never compiled here.
   The prefix rule was giving those a family with nothing behind it.
3. Compiled the same fence kernel for all forty-seven, in one job, no GPU.
4. gfx1250 and gfx1251 produce the gfx12 waits. The entry closes on chips
   that exist, not on one that does not.
5. Found gfx6 emits s_waitcnt expcnt(0) alone, on a store path. That is the
   shape P0-5 refuses and the one LLVM predicts for Southern Islands. The
   repo had the LLVM reading and no compiled output; now it has both.
6. Kept both assembly files as fixtures and checked the verdicts: gfx6
   returns UNDECIDED naming the chip, gfx1250 is read with the gfx12 family.
7. Wrote the table of all forty-seven into the test, refusals included, so
   a chip the toolchain names cannot get a family by prefix alone.
8. One test expectation of mine was wrong: I asserted gfx6 would raise. It
   collects the refusal instead, which is the better shape. Corrected the
   test to assert what matters -- no family, no target, and no PASS.
9. Deleted all three jobs.

## 0.40.0 — measured against the parent project, not against our own roadmap

1. Stopped measuring completeness against this repo's roadmap. Read the
   fork's parent instead: 382 files, fifteen Lean spec modules, eleven
   numbered specs.
2. Mapped every one of its specs to ours, with the reason for each. Eight
   were covered. One is not applicable: AMD has no tensor memory. Two had
   no answer here at all.
3. Built P2-1, reductions in a fixed order. Fifteen theorems. Compiled two
   split-K kernels to decide it rather than hand-writing fixtures.
4. The compile found that a float atomicAdd on gfx906 is not a float add at
   all: it lowers to a compare-and-swap loop. Fixed the classifier to key on
   what the hardware emits, including a bare global_atomic_add with no type
   suffix, and recorded both measurements.
5. Measured whether AMD has named barriers before writing a spec for them.
   gfx1200 and gfx1250 compile the builtins; gfx906 and gfx1100 reject them.
6. Built P0-11, named barriers. Nine theorems.
7. Compiled a faulty kernel and a correct one. The faulty one fails on
   unmodified gfx1200 output. The correct one is UNDECIDED, because the
   compiler packs the barrier id and count into m0 and the model does not
   track m0. Kept the refusal rather than guess.
8. Two of my own report messages were wrong and the real fixtures showed it:
   a signal before a setup was reported as a wait, and a register operand
   was described as a missing count. Fixed both.
9. Recorded the one half-answered row, the member count, with its measured
   reason, in the comparison table. Not relabelled as done.
10. Deleted all four jobs.

## 0.41.0 — the last row, closed by tracking what I had called untrackable

1. Re-read my own excuse. I had left LKV's P0-2 partly covered because the
   member count sits in m0 and the model did not track m0. That is a choice,
   not a fact about the hardware.
2. Compiled three inits with counts 2, 64 and 256 and read the packing off:
   m0 = (count << 16) | id. Measured, not guessed.
3. Tracked an m0 written by an immediate in the same block, and refused an
   init whose m0 came from anywhere else.
4. That turned my own "correct" example into a FAIL, and it was right to.
   The backend gives the LDS barrier variable slot 0, so an init of 0 does
   not set up the barrier 1 that the signal and wait name. The literal you
   pass the builtin is not the slot the init got.
5. Compiled a kernel with the ids agreeing. It passes. Now three real
   fixtures: pass, mismatch, no init at all.
6. Found s_barrier_leave was being counted as a wait. A wave that leaves has
   not waited. Refused it and s_barrier_join by name instead.
7. Assembled every barrier mnemonic for gfx1200. Seven work; plain
   s_barrier is rejected. None takes a phase or parity, so LKV's phase
   clauses have no counterpart rather than being unbuilt.
8. Deleted all three jobs.

## 0.42.0 — the TMEM row, answered by finding the same hazard on AMD

1. Stopped accepting my own "not applicable". Read what LKV's P1-1 actually
   claims instead of what its title says.
2. The storage is NVIDIA tensor memory, which AMD does not have. The hazard
   is an accumulator reused before an explicit wait, and LKV says it plainly:
   a register dependency does not prevent a WAR hazard.
3. AMD has exactly that in v_mfma_*. Compiled a chain and a single shape and
   found the compiler inserting s_nop around every matrix instruction.
4. Measured the gap for sixteen shapes on gfx90a, gfx942 and gfx950. Forty-
   four points. The same shape needs a different gap on each chip, so one
   number would have been wrong on two of three.
5. Built P0-12. Nine theorems.
6. Checked the boundary rather than trusting a PASS: took one wait state out
   of real compiler output and confirmed it fails, naming v14 and the store.
7. Refused two cases by name rather than guessing: an unmeasured pair, and
   an accumulator forwarded straight into another matrix instruction, which
   the hardware allows with a far smaller gap I did not measure.
8. Every row of the parent-project comparison is now answered.
9. Deleted all five jobs.
