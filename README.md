# rocm-kernel-verify

Check AMD GPU kernels for indexing bugs with Lean 4. No GPU is needed.

This project applies the method of
[lean_kernel_verify](https://github.com/facebookresearch/lean_kernel_verify)
(LKV, MIT, Meta) to AMDGPU. LKV reads PTX and targets NVIDIA Blackwell. This
project reads AMDGPU LLVM IR and assembly, and targets gfx906, gfx1100 and
gfx1200, with a worked example on each. The architecture is LKV's. No
source code was copied. See [NOTICE](NOTICE).

There is no hand-written model of the kernel. The real compiler runs, and the
checker reads what it produced.

## What it proves

**P0-3, output coverage exactly once.** For one launch and one output region,
every element of the region is written by exactly one store, and no store
lands outside the region.

This catches the bug class that split-K, stream-K and tiled epilogues keep
producing: a wrong stride, a missing scale factor, an off-by-one guard, a
slice that overlaps its neighbour.

**P0-1, global accesses in bounds.** Every global load and every global store
lies wholly inside the buffer it addresses. The arithmetic is exact in 64
bits, so an address that wraps is caught rather than hidden.

**P0-2, barriers agree across a workgroup.** Every work item of a workgroup
reaches the same barriers, in the same order. If one work item skips a
barrier that another waits at, the workgroup hangs, and the dispatch hangs
with it.

**P0-4, LDS accesses are ordered by a barrier.** No two wavefronts touch the
same LDS byte between the same pair of barriers with a write among them. This
is the race that makes a tiled kernel read the previous tile: it still runs,
and it still gives a plausible answer.

**P0-5, every use is covered by an `s_waitcnt`.** No register is read before
a wait covers the memory operation that fills it, on any path. A load that
is read too early returns whatever was in the register before, with no fault
and no warning.

This one reads the kernel's **assembly**, not its LLVM IR, because
`s_waitcnt` is not in the IR: the backend inserts it later. It is also the
only spec here that is not per-input. It holds for every launch, every work
item and every argument, because wait counters do not depend on data.

**P0-6, no two lanes write one LDS byte at one instruction.** Opt-in. P0-4
treats a wavefront as one unit, which is right: its lanes run in lockstep, so
a write by one lane reaches the others at the next instruction. What that
leaves out is two lanes writing one byte **inside** one instruction, where
the hardware fixes no order and one lane wins at random.

Every lane writing the same value to one address is a legal broadcast, so a
conflict is judged on the value each lane stores. P0-6 compares the two
values when the frontend could translate them: equal passes, and different
is a FAIL that names both. When it could not, a value proved to read no lane
id still passes, because every lane stores one thing whatever it is.
Otherwise the site is UNDECIDED.

Comparison comes before dependence, because reading a lane id is not the
same as writing a different value. `t / 1000` reads the lane id and is 0 for
every lane of a 64-lane wavefront. See `examples/lane-conflict`, six kernels
that P0-4 passes and P0-6 separates into four passes, one fault and one
open question.

A case file may ask for any of the six, or all of them. Each gets its own
verdict, and one may be proved while another is refused. It may also name a
**family** of launches instead of one, and the verdict then covers every
member of that set and says how many. That is a declared set, not a range:
see "Launch families" in `docs/specs.md`. Ask for P0-2
whenever you ask for P0-4: an epoch is a count of barriers, so the two specs
only line up when the barriers agree.

`examples/splitk-race` is the same GEMM as `examples/splitk` with the
trailing `__syncthreads()` deleted. It **passes P0-3, P0-1 and P0-2**. It
fails P0-4:

```
p0_4  FAIL   ldsRace wg=(0,0,0) site=splitk_race.hip:53~ir536#0 wi=(64,0,0)
             wave=1 other=wave0 epoch=1 lds=9 byte=2048 theOtherAccessWrote
```

Line 53 is where the kernel writes the `Bs` tile. Work item 64, in wavefront
1, writes a byte that wavefront 0 is still reading from the tile before it.

`examples/waitcnt-bug` makes the point for the fifth spec, and shows why it
had to read a different file. Its HIP source and its LLVM IR are byte for
byte the same as the correct kernel. One line of its assembly differs:
`lgkmcnt(0)` weakened to `lgkmcnt(1)`. All four IR specs pass. P0-5 fails:

```
p0_5  FAIL   uncoveredUse site=barrier_ok.hip:15#2 reg=v1
             waiting on lgkmcnt
```

The `examples/barrier-bug` kernel shows the same point for barriers. It
differs from `examples/barrier` by one line. It **passes P0-3 and P0-1**,
because its addresses are correct. It fails P0-2:

```
p0_2  FAIL   barrierCountDiffers wg=(0,0,0) wi=(0,0,0) ran 3, wi=(1,0,0) ran 2
```

Two specs cannot see that bug. The third names it in one line.

## What it does not prove

- Numerics. Floating-point accuracy is out of scope.
- Performance.
- Race freedom and deadlock freedom.
- Anything below the assembly. P0-1 to P0-4 read the LLVM IR, so the
  instruction selector is not checked by them. P0-5 reads the assembly, so it
  sees one stage further down, but the assembler and the hardware are below
  both.
- Any shape but the ones in the case file, for P0-1 to P0-4 and P0-6. A
  verdict covers the launches and argument values you give it, whether that
  is one launch or a declared family of them, and claims nothing outside
  that set. P0-5 is the exception: it holds for every launch.

## Verdicts

| Verdict | Meaning |
|---|---|
| `PASS` | Lean proved the spec for this case. |
| `FAIL` | Lean found a counterexample. The report names the source line, the work item and the element. |
| `UNDECIDED` | The frontend refused part of the kernel. Nothing was proved. |
| `ERROR` | The tool, the case file or the environment must be fixed. |

The frontend translates exactly or refuses. It never guesses. So an
unsupported construct can produce `UNDECIDED`, never a wrong `PASS`.

## Trust base

A `PASS` is decided with `native_decide`. That trusts:

- the Lean kernel;
- the Lean compiler;
- the C compiler and the linker;
- the Lean runtime;
- any `@[implemented_by]` or `@[extern]` override in scope.

This is a real cost, not a formality. Per-input evaluation at realistic sizes
is not possible in the Lean kernel alone. Every report names the native axiom
it depends on, so the weaker trust base stays visible.

### What is proved in the kernel instead

Not everything leans on that. The properties the wait analysis rests on are
proved by hand, in `lean/RKV/WirProofs.lean`, and depend on nothing but
Lean's own three axioms:

```bash
python3 rkv.py audit
```

```
  RKV.cap_lt_clear      PASS   none
  RKV.mergeReg_wf       PASS   Classical.choice, Quot.sound, propext
  RKV.mergeReg_isClear  PASS   Classical.choice, Quot.sound, propext
  ...
PASS: 8 hand-written theorems, no axiom beyond Lean's own
```

The one that matters most is `mergeReg_isClear`: a register the merge calls
clear was clear on **both** incoming paths. P0-5 reports a use as covered
when it is covered on every path into it, and that reading is only correct
because of this. Were the merge to call a register clear that one path
leaves pending, a use on that path would pass without a wait.

The others say a wait can only clear a register and never make one pending,
that issuing an operation leaves an unrelated register alone, and that a
count stays inside the lattice so the merge lemma still applies afterwards.

`rkv.py audit` fails if any of them picks up `native_decide` or `sorryAx`,
and CI runs it. The suite also checks that the gate can fail, by adding a
`native_decide` theorem and confirming the audit rejects it.

## Requirements

- Lean 4.37.1. Install with [elan](https://github.com/leanprover/elan). The
  repository pins the version in `lean-toolchain`.
- Python 3.10 or newer. Standard library only.
- Linux. No GPU. No ROCm, unless you want to compile your own kernel to IR.

## Quickstart

```bash
# a correct split-K GEMM epilogue
python3 rkv.py check --case examples/splitk/case.json
```

```
case     : splitk-128x128x256-s2
kernel   : splitk_kernel  (gfx906)
spec     : P0-3 output coverage exactly once, P0-1 global accesses in bounds,
           P0-2 barriers agree across a workgroup, P0-4 LDS accesses are
           ordered by a barrier, P0-5 every use is covered by an s_waitcnt
sites    : 278   blocks: 40
verdict  : PASS
  p0_3  PASS      P0-3 output coverage exactly once
        - trust base: native_decide (...)
        - eval cross-check: ok
  p0_1  PASS      P0-1 global accesses in bounds
        - trust base: native_decide (...)
        - eval cross-check: ok
  p0_2  PASS      P0-2 barriers agree across a workgroup
        - trust base: native_decide (...)
        - eval cross-check: ok
  p0_4  PASS      P0-4 LDS accesses are ordered by a barrier
        - trust base: native_decide (...)
        - eval cross-check: ok
  p0_5  PASS      P0-5 every use is covered by an s_waitcnt
        - trust base: native_decide (...)
        - eval cross-check: ok
```

That is a real 2161-line kernel from hipcc, 8 workgroups of 256 work items,
and it takes about two minutes. The `spec` line is one line in the real
output; it is wrapped here to fit.

The first run also prints a `built RKV/...` line per module while it
compiles the Lean library, which takes about a minute and happens once.
Those lines go to standard error, so the report above is all that reaches a
pipe or a file.

The same kernel with one wrong column index:

```bash
python3 rkv.py check --case examples/splitk-bug/case.json
```

```
verdict  : FAIL
  p0_3  FAIL      P0-3 output coverage exactly once
        - counterexample: doubleWrite site=splitk_bug.hip:77#0
          wg=(0,0,0) wi=(1,0,0) element=128
        - proof term depends on sorryAx
  p0_1  PASS      P0-1 global accesses in bounds
  p0_2  PASS      P0-2 barriers agree across a workgroup
  p0_4  PASS      P0-4 LDS accesses are ordered by a barrier
  p0_5  PASS      P0-5 every use is covered by an s_waitcnt
```

Read that as: the store at `splitk_bug.hip:77` writes element 128 of `dst`
twice. Work item 1 of workgroup (0,0,0) is the second writer. Element 128 is
row 0, column 1, because `ldd` is 128.

The two kernels differ by one line:

```c
const int c = col0 + j0 + n;   // correct
const int c = col0 + tx + n;   // bug: forgot to scale by TN
```

## How it works

```
  kernel.hip
      |
      +-- hipcc ... -S -emit-llvm        +-- hipcc ... -S
      v                                  v
  kernel.gfx906.ll                   kernel.gfx906.s
      |  frontend/llir.py                |  frontend/isa.py
      |    parse the IR                  |    parse the assembly,
      |  frontend/slicing.py             |    keep the registers, the
      |    keep the integer and          |    memory operations and
      |    control skeleton (KIR)        |    every s_waitcnt (WIR)
      |  frontend/emit_lean.py           |  frontend/emit_lean.py
      v                                  v
  Case.lean                          Wait.lean
      |  RKV/Ops.lean   exact widths     |  RKV/Wir.lean
      |  RKV/Kir.lean   one work item    |    the counter model
      |  RKV/Spec/Coverage.lean  P0-3    |  RKV/Spec/Waitcnt.lean
      |  RKV/Spec/Bounds.lean    P0-1    |    P0-5, a fixpoint over
      |  RKV/Spec/Barrier.lean   P0-2    |    the control-flow graph
      |  RKV/Spec/Race.lean      P0-4    |
      v                                  v
      +----------------> verdict <-------+
```

The slicer keeps every instruction that feeds a global store address, a store
predicate or a branch condition, and drops the rest. Control flow is kept
whole, so loops stay loops. For the worked example that is 117 steps and 40
blocks, out of 2,161 lines of IR.

Lean then interprets that skeleton once per work item, with exact `BitVec`
widths, and collects the stores it issued. It marks each written element and
reports the first double write, out-of-region store, misaligned store or
unwritten element.

Because the interpreter executes the loop rather than describing it, a
loop-carried address needs no closed form. `fuel` bounds how many blocks one
work item may run, so a runaway loop ends in a `runtime` finding, never in a
wrong PASS.

## Documentation

| File | What it covers |
|---|---|
| [docs/specs.md](docs/specs.md) | all five specs, what each proves, and what a PASS does not mean |
| [docs/kir.md](docs/kir.md) | KIR, the contract the LLVM IR frontend emits |
| [docs/wir.md](docs/wir.md) | WIR, the contract the ISA frontend emits |
| [docs/probes/README.md](docs/probes/README.md) | questions asked of a feature before building it, and the answers |
| [host/README.md](host/README.md) | capturing a launch from a running application |
| [lean/RKV/WirProofs.lean](lean/RKV/WirProofs.lean) | the theorems proved in the Lean kernel, with no extra axioms |
| [examples/waitcnt-bug/README.md](examples/waitcnt-bug/README.md) | why P0-5 reads the assembly and not the IR |
| [examples/splitk-rdna/README.md](examples/splitk-rdna/README.md) | what changes on a second target |
| [examples/splitk-gfx12/README.md](examples/splitk-gfx12/README.md) | what changes again on RDNA4 |
| [examples/lane-conflict/README.md](examples/lane-conflict/README.md) | what P0-4 cannot see, and how P0-6 decides it |
| [examples/family/README.md](examples/family/README.md) | why one launch is not enough, and what a family does not prove |
| [CONTRIBUTING.md](CONTRIBUTING.md) | adding a spec, and the refusal discipline |

## Writing a case file

See `examples/splitk/case.json`. The fields are:

| Field | Meaning |
|---|---|
| `kernel` | the mangled or `extern "C"` name in the IR |
| `ir` | path to the `.ll` file |
| `isa` | path to the `.s` file; required by `p0_5` only |
| `args` | argument names, in the order the kernel declares them |
| `launch.grid`, `launch.block` | the launch geometry |
| `values` | the value of each non-pointer argument |
| `buffers` | the size in bytes of each pointer argument; required by `p0_1` |
| `spec.p0_3` | the buffer, base byte, element size and element count that must be covered |
| `spec.p0_1` | ask for the bounds spec; it reads sizes from `buffers` |
| `spec.p0_2` | ask for the barrier spec; it needs nothing else |
| `spec.p0_4` | ask for the race spec; takes `wave_size` (64 on gfx906, 32 on RDNA) and `max_epochs` |
| `spec.p0_5` | ask for the wait spec; reads `isa`, and takes `fuel` for the fixpoint |
| `fuel` | optional; how many blocks one work item may run. Default 100000. |

Argument values are bound as constants before Lean sees them, so a case file
is a concrete launch, not a family of launches.

`p0_5` uses none of `launch`, `values` or `buffers`. It answers for every
launch, so a case file may ask for it alone, and then `ir`, `args`,
`launch` and `values` may all be left out. See
`tests/fixtures/cross_counter_case.json` for the shortest case file the tool
accepts.

## Capturing a launch instead of writing one

A wrong case file proves the wrong thing. `host/librkv_capture.so` records a
real launch, so the grid, the argument values and the buffer sizes come from
the application rather than from memory.

```sh
make -C host
export RKV_SIG=$(python3 rkv.py signature --ir kernel.gfx906.ll)
RKV_TRACE=trace.jsonl LD_PRELOAD=$PWD/host/librkv_capture.so ./my_app
python3 rkv.py capture --trace trace.jsonl --ir kernel.gfx906.ll \
    --names A,B,dst,M,N,K,ldd,kt_per,dst_z_stride --out case.json
```

It hooks thirty-four entry points. Three are launches: `hipLaunchKernel`,
`hipModuleLaunchKernel` and `hipExtModuleLaunchKernel`. The last two are
what a framework calls when it loads a code object at run time, and the
third takes its grid in work items rather than blocks, so the library
divides. Three are graph nodes: `hipGraphAddKernelNode`,
`hipGraphKernelNodeSetParams` and `hipGraphExecKernelNodeSetParams`, which
is where a graph's grid and arguments are actually set. Two record a graph's
edges, which are the whole of the ordering between its nodes:
`hipGraphAddDependencies`, without which an edge made after its nodes exist
is invisible, and `hipGraphRemoveDependencies`, which makes P0-14 refuse
the graph rather than trust a stale record. Seven order work outside a
graph, which is what P0-16 reads: `hipMemcpyAsync` and `hipMemsetAsync`
carry a footprint and a stream, `hipEventRecord` and `hipStreamWaitEvent`
are the two halves of an event, `hipStreamCreateWithFlags` says whether a
stream is blocking, and `hipStreamSynchronize` and `hipDeviceSynchronize`
block the host so that everything issued afterwards follows everything
issued before. Three more launch
nothing and are hooked only for their handles: `hipGraphInstantiate`,
`hipGraphInstantiateWithFlags` and `hipGraphLaunch`, which between them say
which run used which parameters. The last four launch nothing either and
are not kernels at all. `hipGraphAddMemcpyNode1D` records a memory-copy
node, with each pointer's extent resolved through the runtime, which is
what P0-9 decides. `hipGraphAddMemsetNode` records the destination's
extent, as a copy with one side, so P0-9 decides it too.
`hipGraphAddHostNode` records a host callback, which gets no verdict and is
refused by name. `hipGraphAddEmptyNode` records a node that touches no
memory, so that a graph's node count adds up.

Four more are graph nodes that are not kernels either, and they do not all
get the same answer. `hipGraphAddMemcpyNode` is decided when its extent is
one row of one slice, which is a flat copy stated in 3D; past that the bytes
it touches depend on the pitch, the xsize and the position, so it is
refused, and recorded, so the node still counts in the census and is named.
`hipGraphAddEventRecordNode` and `hipGraphAddEventWaitNode` touch no memory
and raise nothing. `hipGraphAddChildGraphNode` records the parent's node and
the child's handle, and counts the child graph, which is never instantiated
and so would never be counted; a child whose own nodes add up is decided
rather than refused.

Two more cover stream capture, which is how most frameworks build a graph.
A capture makes nodes without any `hipGraphAdd*` call: HIP turns ordinary
launches on a capturing stream into nodes. `hipStreamBeginCapture` records
that a capture began; each launch hook asks the runtime, through
`hipStreamIsCapturing`, whether its stream is capturing; and
`hipStreamEndCapture` names the graph those launches became, which is what
joins the two. Capture spreads from one stream to another through an
event, so asking the runtime is exact where our own bookkeeping would be a
guess. A capture with no end in the trace is refused.

Two more are a graph's own allocations. `hipGraphAddMemAllocNode` records
the device pointer the node will produce and how big it will be:
`hipPointerGetAttribute` answers for memory that exists, and a graph
allocation does not exist until the graph runs, so this is the only place
that extent can come from. A copy into such a buffer is decided from it, and
a refused extent carries its pointer so the two can be joined.
`hipGraphAddMemFreeNode` records the node and the pointer; whether a copy is
ordered before or after the free is a question about the graph's edges
rather than its nodes, and this library does not answer it.

Two more replace an extent in an executable graph after any verdict about
it. `hipGraphExecMemsetNodeSetParams` replaces a memset node's extent, and
P0-9 decides the new one. `hipGraphExecMemcpyNodeSetParams` replaces a copy
node's 3D parameters, decided when the extent is one row of one slice and
refused otherwise. The exec-side setters that carry no extent need nothing:
an event setter touches no memory, a host node is refused already so its
verdict cannot go stale, and a child-graph setter is decided by that
child's own accounting.

Two entry points can change what an executable graph runs after any verdict
about it, and neither adds a node, so the census cannot catch them.
`hipGraphExecUpdate` replaces every node's parameters from another graph:
an accepted update retracts the verdict, and one the runtime refused leaves
it standing. `hipGraphExecMemcpyNodeSetParams1D` replaces one copy node's
extents, and P0-9 decides the new ones, because those are what a run will
copy.

At instantiate the library also calls `hipGraphGetNodes` for the number of
nodes a graph really holds. That count is what tells a complete trace from
one that missed a node kind, and a graph with fewer recorded nodes than it
holds gets no verdict.

Buffer sizes come from the
runtime, through `hipPointerGetAttribute`, so a kernel handed `buf + offset`
is credited with the room left from the pointer on and not the whole
allocation. `RKV_SIG` comes from the kernel's own IR, so no argument width is
guessed and none is read past.

The captured case asks for P0-1, P0-2 and P0-4. It cannot ask for P0-3,
because no launch says which region the kernel should cover; that one is
left for you to fill in. See [host/README.md](host/README.md).

Pass `--isa` as well and the case asks for P0-5 too, since that spec reads
the assembly and takes nothing from the launch:

```bash
python3 rkv.py capture --trace trace.jsonl \
    --ir kernel.gfx906.ll --isa kernel.gfx906.s --out case.json
```

Checked end to end on the split-K example: the captured launch, values and
buffer sizes match the hand-written case exactly, and all four specs the
captured case asks for PASS on it.

## Regenerating the IR and the ISA

Any machine with ROCm can produce both. No GPU is needed to compile.

```bash
# the LLVM IR, for P0-1 to P0-4
hipcc -x hip --offload-arch=gfx906 --cuda-device-only \
      -O2 -gline-tables-only -S -emit-llvm \
      examples/splitk/splitk.hip -o examples/splitk/splitk.gfx906.ll

# the assembly, for P0-5: the same command without -emit-llvm
hipcc -x hip --offload-arch=gfx906 --cuda-device-only \
      -O2 -gline-tables-only -S \
      examples/splitk/splitk.hip -o examples/splitk/splitk.gfx906.s
```

The two come from one source and one set of flags. `s_waitcnt` appears only
in the second, which is why P0-5 reads it.

For another target, change one flag. `examples/splitk-rdna` is the same
source at `--offload-arch=gfx1100`, and its case file sets
`"wave_size": 32`, because RDNA runs 32 lanes to a wavefront where gfx906
runs 64. `examples/splitk-gfx12` is the same source again at
`--offload-arch=gfx1200`, where the counters are split four ways.

`-gline-tables-only` keeps the `-O2` code identical and adds the line tables
that put a source line on each finding. Without it the report falls back to IR
line numbers.

ROCm 7.2.26015 and ROCm 7.14.60850 produce byte-identical IR for this
kernel, apart from the `__hip_cuid_*` symbol. That symbol is a per-compilation
identifier, not kernel code. Verified with the command above.

## What the frontends accept

### The LLVM IR frontend, for P0-1 to P0-4

Supported: `add sub mul shl lshr ashr and or xor udiv sdiv urem srem`,
`zext sext trunc`, `icmp`, `select`, `getelementptr` with one index,
`bitcast`, `ptrtoint`, `inttoptr`, the workgroup and work-item id intrinsics,
`llvm.amdgcn.s.barrier`, and `llvm.smin/smax/umin/umax`.

Memory: global (`addrspace(1)`) stores and loads, and LDS (`addrspace(3)`)
stores and loads. A vector access such as `load <16 x float>` is read at its
real width, 64 bytes, not refused. LDS globals are sized from the IR.

Instruction flags are tolerated wherever LLVM prints them, including
`nneg`, `nuw`, `nsw`, `exact`, `disjoint`, `samesign` and `inbounds`.

Loops and `phi` nodes are supported. The interpreter runs them.

Refused, and therefore `UNDECIDED`:

- an address or a condition that depends on a memory load;
- a `getelementptr` with more than one index;
- a `switch` terminator;
- a global other than an LDS buffer used as a pointer base;
- any instruction the parser does not model, when an address or a condition
  needs it.

A refusal is graded. One that blocks only a global load's address makes P0-1
`UNDECIDED` and leaves P0-3 alone, because P0-3 never looks at a load. One
that blocks only an LDS access makes P0-4 `UNDECIDED`. Only a refusal on a
store address or a branch condition takes down every spec.

Caught at run time, and therefore `FAIL`, not a refusal:

- pointer arithmetic that the model does not allow, such as a pointer used as
  an integer operand;
- a work item that runs out of `fuel`.

Floating-point instructions are left unmodelled on purpose. They feed stored
values, never addresses, so they cannot affect these specs.

### The ISA frontend, for P0-5

It reads every instruction, but keeps only three things about each: the
registers it names, whether it is a memory operation and on which counter,
and the counts of each `s_waitcnt`. It does not model arithmetic at all,
because a wait counter does not depend on a value.

Register ranges expand: `v[8:11]` is four registers, each waited separately.
`vcc`, `exec` and `m0` are left out, because no memory operation writes them.

Refused, and therefore `UNDECIDED`:

- a branch it cannot follow: `s_setpc`, `s_swappc`, `s_call`, `s_rfe`;
- a branch to a label the file does not hold;
- a register range it cannot read;
- an `s_waitcnt` that names no counter;
- a kernel label the file does not hold.

`expcnt` is not modelled. It orders a source register against reuse, which
is a different hazard from the one P0-5 asks about. It is left out on
purpose: no compiled kernel tried here emits an `expcnt` wait, so there is
no correct output to check a model against, and a guess here is a wrong
verdict.

P0-5 models three wait-counter families: gfx9, where a store counts in
`vmcnt`; gfx10, covering RDNA1 to RDNA3, where a store counts in a separate
`vscnt` and `vmcnt` counts loads alone; and gfx12, RDNA4, where there are
four counters with an opcode each and the shared `lgkmcnt` is split into
`s_wait_dscnt` and `s_wait_kmcnt`. The frontend reads `.amdgcn_target` and
refuses any other target, because reading a kernel with the wrong counter
model can make a missing wait look like a PASS.

## Tests

```bash
python3 tests/run_tests.py --fast   # frontend and capture only, seconds
python3 tests/run_tests.py          # with Lean, about 16 minutes
make -C host check                  # the capture library, no ROCm needed
```

The suite checks the failure paths, not just the passing one. Every spec has
a kernel that must `FAIL` it, and four of the five have a kernel that fails
that spec while passing the others. Two fixtures hold the same instructions
under two target headers and must disagree, because the wait counters
differ. A refused address must come back
`UNDECIDED`, never `PASS`, and five mutated case files must each `FAIL` with
the right finding.

## Status and roadmap

Version 0.50. Eighteen specs, twenty-one worked examples, three wait-counter
families, forty-seven targets measured, a host capture through thirty-four
entry points, and two hundred and seventy-seven theorems in the Lean kernel.

Every spec on the roadmap is built. A case file may ask about a declared
set of launches or about a range of them. P0-6 decides a lane write
conflict for every stored value the frontend can translate. And P0-7
proves the split-K kernel in bounds: 40 blocks, 558 registers, two
software-pipelined loops and an LDS double buffer, with every access
inside a buffer for every work item the launch admits.

An empty roadmap is not a claim that nothing is missing, because the
roadmap is written here. Every defect in the evidence table below is now answered. The three the
parent marks as not covered -- a shared-memory tile overwritten in a race,
ordering between launches, and reading a location before anything wrote it
-- are decided here by P0-4, P0-14 and P0-13.

### What is still not covered

An empty roadmap is not a claim that nothing is missing, because the
roadmap is written here. These are the limits worth stating:

- **A launch dimension outside the layouts that were measured.** A kernel
  that reads `blockDim` or `gridDim` loads it from a block the runtime
  fills in, and P0-17 folds in the launch's own values. Two layouts were
  measured, because the compiler uses two: code object 500 and 600 read
  the implicit argument block, and 400 reads the HSA dispatch packet
  through a different intrinsic, with the grid size in work items and a
  division to get the block count. A module declaring any other version is
  refused rather than read with either.
- **A family whose kernel reads a launch dimension.** Its members have
  different launches while the KIR is shared, so a folded constant would
  be right for one member and wrong for the rest. Closing it means
  carrying the dimension as a per-member initial value, which is a change
  to the slicer's register model; the refusal does not fire on any example
  here.
- **An address that comes from a loaded value.** This model holds no data,
  so an index read from a table is refused rather than guessed (E2). The
  parent refuses the same shape.

Each is a stated limit with a refusal behind it, not a silent gap.

## What this covers, measured against the project it forked from

This is a ROCm port of [`facebookresearch/lean_kernel_verify`][lkv] (LKV),
which verifies NVIDIA kernels. The useful question is not whether this
project's own roadmap is empty. It is whether it covers what LKV covers, on
hardware that is not the same.

Each row is one of LKV's specs, and what answers it here.

| LKV spec | Here | How |
|---|---|---|
| P0-1 global accesses in bounds | **P0-1, P0-7, P0-8** | Bounds per access, then per work item of a launch, then over a range of launches. |
| P0-2 role trip-count agreement | **P0-11**, for the clauses this hardware has | See below. |
| P0-3 output coverage exactly once | **P0-3** | The same spec. |
| P0-4 mbarrier protocol | **P0-2, P0-4** | AMD has no mbarrier. `s_barrier` is the workgroup barrier, so P0-2 checks the workgroup agrees on its barriers and P0-4 checks LDS accesses are ordered by one. |
| P0-5 mask-elision soundness | **P0-7** | A mask dropped as provably safe is a fault only if an access then leaves its buffer, and P0-7 decides that for every work item of a launch. |
| P0-6 named barriers convergent | **P0-11** | gfx12 named barriers. Measured: the builtins compile for gfx1200 and gfx1250, and are rejected earlier with `needs target feature`. |
| P0-7 global waits reached | **P0-5** | `s_waitcnt` coverage, over the three measured counter families. |
| P1-1 TMEM reuse ordered | **P0-12** | AMD has no tensor memory, but it has the hazard: a `v_mfma_*` accumulator reused before its wait states pass. A register dependency does not supply them. |
| P1-2 async store source reuse | **P0-10** | A register overwritten while an export or GDS operation still has to read it. The analogue of reusing an async store's source. |
| P1-3 async-proxy accesses ordered | **P0-5** | AMD has no proxy. A direct-to-LDS load is ordered against ordinary access by `s_waitcnt`, which is what P0-5 decides. |
| P2-1 reductions in a fixed order | **P2-1** | The same spec, keyed by the reductions this hardware has. |

Every row is answered. And three specs here have no LKV counterpart,
because the hazards are AMD's own:

| Here | What |
|---|---|
| **P0-6** | No two lanes write one LDS byte at one instruction. |
| **P0-9** | Every memory-copy node of a HIP graph stays inside its buffers. |
| **P0-11** | *(also above)* a named barrier is set up before it is waited on. |

### The P0-2 row, and what it can mean here

LKV's P0-2 has three clauses. The first is a malformed barrier: a member
count of zero or less, an init of the same slot with another count, or a
slot used without exactly one init. **P0-11 decides all three.**

Deciding them needed the member count, and the count is not in the
instruction. The compiler packs it with the barrier id into `m0`, and the
packing was read off compiled output rather than guessed:

| Count written | `m0` emitted |
|---|---|
| 2 | `0x20000` |
| 64 | `0x400000` |
| 256 | `0x1000000` |

So `m0 = (count << 16) | id`. The frontend tracks an `m0` written by an
immediate in the same block, and refuses an init whose `m0` came from
anywhere else.

Tracking it found a real fault, in `examples/named-barrier`. This kernel
looks right and is not:

    __builtin_amdgcn_s_barrier_init(&bar, 256);
    __builtin_amdgcn_s_barrier_signal(1);
    __builtin_amdgcn_s_barrier_wait(1);

The backend gives the LDS barrier variable **slot 0**, so the init sets up
barrier 0 while the signal and wait name barrier 1. Nothing sets up barrier
1, and the wait does not return. The literal passed to the builtin is not
the slot the init got, and on unmodified gfx1200 output P0-11 reports it.

LKV's other two clauses are about mbarrier **phases**: a waited phase
completing early, arrivals that do not match the count per phase, a
cross-role wait cycle in the lockstep model. Those have no counterpart here,
and that is measured too. Assembling every barrier mnemonic for gfx1200
gives `s_barrier_init`, `s_barrier_join`, `s_barrier_signal`,
`s_barrier_signal_isfirst`, `s_barrier_wait`, `s_barrier_leave` and
`s_get_barrier_state` — and plain `s_barrier`, rejected as "not supported on
this GPU". Not one of them takes a phase or a parity. Each names a barrier,
and the init also a count. There is no phase ledger to check because the
hardware keeps no phase.

`s_barrier_join` and `s_barrier_leave` are refused by name: either changes
which waves the barrier waits for, so the count read from the init is no
longer the count in force.

### The P1-1 row, and what carried across

LKV's P1-1 is about NVIDIA tensor memory, which AMD does not have. What
carries across is not the storage but the **hazard**: an accumulator reused
while an earlier access still has to finish, where completion comes from an
explicit wait rather than from a register name. LKV states it plainly --
"a register dependency does not prevent a WAR hazard".

AMD has exactly that in `v_mfma_*`. The instruction writes its accumulator
over many cycles and the hardware does not interlock every case, so the ISA
requires wait states before the next read or write of the destination. P0-12
checks them.

The gaps were measured rather than assumed. One matrix instruction followed
by an immediate read of its destination, compiled for sixteen shapes on
gfx90a, gfx942 and gfx950:

| Shape | gfx90a | gfx942 | gfx950 |
|---|---|---|---|
| `32x32x8f16` | 19 | 11 | 12 |
| `16x16x16f16` | 11 | 7 | 8 |
| `32x32x4f16` | 19 | 19 | 20 |
| `32x32x1f32` | 19 | 18 | 18 |
| `4x4x1f32` | 5 | 4 | 4 |

The same shape needs a different gap on each chip, so a single number would
be wrong on two of the three. A pair that was not measured is refused, and
so is an accumulator that feeds straight into another matrix instruction:
the hardware forwards that with a much smaller gap, and that gap was not
measured either.

`examples/mfma-waitstates` pins the boundary. The passing file is
unmodified gfx90a output with 19 wait states; the failing one is that file
with a single state taken away.

[lkv]: https://github.com/facebookresearch/lean_kernel_verify

Done, and how it was reached:

**Targets past gfx12, and every target the toolchain names.** A target's
family was decided from its prefix, and twelve chips had been compiled to
check that rule. The toolchain names forty-seven real chips. The same fence
kernel was compiled for all forty-seven, and the prefix rule disagrees with
none of them.

| Family | Wait the fence produced | Targets compiled |
|---|---|---|
| gfx9 | `s_waitcnt lgkmcnt(0)` | gfx900, 902, 904, 906, 908, 909, 90a, 90c, 942, 950 |
| gfx10, gfx11 | that, plus `s_waitcnt_vscnt null, 0x0` | gfx1010-1013, 1030-1036, 1100-1103, 1150-1153 |
| gfx12 | `s_wait_kmcnt 0x0` and `s_wait_storecnt 0x0` | gfx1200, 1201, **1250, 1251** |
| refused | `s_waitcnt expcnt(0)`, alone | gfx600, 601, 602 |
| refused | `s_waitcnt lgkmcnt(0)` | gfx700-705, gfx801-810 |

gfx1250 and gfx1251 are the targets past gfx1201, and they measure to the
same family. That is what closed this entry: not a chip nobody has, but the
newest two this toolchain can name.

The refused rows are the point of the exercise. gfx7 and gfx8 compile, and
for this kernel they emit exactly what gfx9 does -- but one kernel is not
enough to say they share the whole scheme, so they stay refused.

**gfx6 is the one that earns its refusal.** It emits `s_waitcnt expcnt(0)`
**alone**, on a store path. That is the shape P0-5 refuses, and the one
LLVM predicts: it sends the `EXP_CNT` event for a buffer store only when
`vmemWriteNeedsExpWaitcnt()` holds, which is `getGeneration() <
SEA_ISLANDS`. gfx6 is Southern Islands, so it holds there and nowhere
later. The repository had recorded that reading from the LLVM source;
`tests/fixtures/fence_gfx600.s` is the compiled output that confirms it,
and a gfx6 kernel returns UNDECIDED naming the chip.

A target outside the modelled prefixes gets no family and no target, so a
prefix cannot be re-derived from what comes back.

P0-5 has a worked example on gfx906, gfx1100 and
   gfx1200, and a target's family is decided from its prefix. That prefix
   rule is measured, not assumed: the same fence kernel compiled for twelve
   targets separates into exactly the three families the rule predicts.

   | Family | Targets compiled |
   |---|---|
   | gfx9 | gfx906, gfx908, gfx90a, gfx942, gfx950 |
   | gfx10 | gfx1010, gfx1030, gfx1100, gfx1101, gfx1151 |
   | gfx12 | gfx1200, gfx1201 |

   The gfx9 targets inserted `s_waitcnt lgkmcnt(0)`. The gfx10 targets
   inserted that and `s_waitcnt_vscnt null, 0x0`, the separate store
   counter. The gfx12 targets inserted `s_wait_kmcnt 0x0` and
   `s_wait_storecnt 0x0`, the split counters with hex operands. Every
   target within a family produced identical output.

   So gfx950 and gfx1151 are covered by evidence rather than by a prefix
   that happens to match. A target outside the three prefixes still refuses
   rather than being read with the wrong counter model.

   **What a `flat_*` operation needs is now known exactly, and it is not a
   missing model.** LLVM does not prove a flat address avoids LDS: it reads
   the address space on each memory operand, sending the LDS event for a
   `LOCAL` or `FLAT` operand and not for a `GLOBAL` one. An assembly file
   carries no such address space, so P0-5 cannot tell the two apart.
   Counting on both counters is the strict reading of that unknown, and
   strict is safe in the one direction that matters: more counters pending
   makes a PASS harder to earn, never easier, so a wrong PASS cannot come
   of it. On gfx12 the counters are split four ways, so a strict reading
   would have to name which two — `loadcnt` plus `dscnt` for a load,
   `storecnt` plus `dscnt` for a store — and that pair depends on the same
   unknown, so it is refused instead of picked.

   No kernel in this repository emits a flat memory operation at all; the
   only `flat_` matches are the `flat_scratch` register and
   `flat_workgroup_size` metadata. A test keeps that measurement honest,
   so a kernel that ever emits one makes this note be revisited rather
   than left standing.
A **range**, such as every `n` from 1 to 100000, needs a bound that
moves with `n`, because over a range the address and the buffer both
do. `RKV.Spec.Linear` bounds a register by a linear form in the
launch's scalar arguments, and proves the comparison sound for every
argument value at once. That separates the example pair with `n` left
as a variable:

```
accessFits (4n - 4) 4 (4n)  =  true     -- fill_ok,  i < n
accessFits (4n)     4 (4n)  =  false    -- fill_bug, i <= n
```

The reasoning that reaches those bounds is proved too. A guard
against an argument gives `i ≤ n - 1`, the element size scales it to
bytes, and the result is compared with the buffer:

```
guardedAccessFits 0 4 0 4 (4n)  =  true   -- i < n, 4-byte store
guardedAccessFits 0 8 0 8 (4n)  =  false  -- 8-byte elements
guardedAccessFits 0 4 4 4 (4n)  =  false  -- one element of slack
```

`guardedAccessFits_sound` concludes that the store stays in the
buffer, with `n`, the register file and the index all left as
variables. That is the claim a range needs.

**P0-8 asks this of a real kernel.** A case file declares a `range`
beside its family's `values`, and the tool answers in one statement:

```
$ rkv.py check --case examples/family/fill_ok.case.json
  p0_8  PASS      P0-8 in bounds for every launch in a range
        - covered every launch with n in 1 .. 100000, as one statement

$ rkv.py check --case examples/family/fill_bug.case.json
  p0_8  UNDECIDED P0-8 in bounds for every launch in a range
        - asked about every launch with n in 1 .. 100000; no launch
          is covered
```

Nothing grows with the range's size: `[1, 100000]` costs what
`[1, 10]` costs. `docs/specs.md` has the full section, including the
four things it declines.

Five of the other seven verdicts are for the launches named in the
case file, never for all of them. P0-5 and P0-8 are the exceptions:
P0-5 holds for every input, and P0-8 for every launch in its range.

A **launch family** narrows this without closing it: a case file may name
a set of launches, and the verdict then covers every member of that set.
That is bounded enumeration, not quantification, and the report says so
in those words. See "Launch families" in `docs/specs.md`.

A probe tested the obvious way to close it, and the result is why this
entry still stands. Interval analysis over the KIR needs no per-kernel
reasoning and answers the range question in one pass, and it does bound
sixteen of the split-K kernel's eighteen accesses. It still cannot be
used, because on that kernel it is wrong in the one direction that
matters:

| | Highest byte reached | 131072-byte buffer |
|---|---|---|
| What the kernel does | 130292 | fits |
| What intervals conclude | 131840 | 768 bytes over |

The entry has two halves, and the probe in `docs/probes/` now separates
them.

**A concrete launch is solved.** The probe first read split-K's stores as
reaching byte 131840 of a 131072-byte buffer, and that was published as a
limit of non-relational analysis. It was not. `splitk.hip` guards its
edge stores with `if (r < M && c < N)`, and the probe ignored branches.
Respect the guard and the same interval analysis bounds all sixteen
stores at 131072 of 131072: in bounds. It stays sound, since the kernel
really reaches 130292, so the slack is now inside the buffer. On the
`family` pair it is exact, separating a correct `i < n` from a buggy
`i <= n` at 256 against 260 bytes.

**A range of launches is now solved too.** This entry recorded that
intervals answer 262144 for either kernel over any `n` from 1 to
100000, because the buffer is `n` elements and the bound moves with
it. That is a limit of intervals, not of the question.
`RKV.Spec.Linear` bounds a register by a linear form in the launch's
arguments instead, so the bound and the buffer move together and can
be compared. P0-8 reads one off the kernel and separates the pair:
`fill_ok` PASSes for every `n` in 1 .. 100000, and `fill_bug` does
not, and the verdict turns on one term: `i < n` bounds the index at
`n - 1`, so the store reaches `4n` and the `4n` buffer holds it;
`i <= n` bounds it at `n`, so the store reaches `4n + 4` and it does
not. The tool's own output for both is shown above.

**The two matrix loads now bound.** They are loop-carried: the
counter enters its block from two places at once, from outside with
its starting value and from the block's own back edge with whatever
the last pass produced.

Two things were wrong, both in the checker. It read every phi arm in
the block's own environment, whichever edge the arm arrived on; and a
block's environment has to cover the pass that leaves the loop, so a
counter that grows was unbounded by construction. The back arm is
`counter + 256` against a claim for `counter`, and widening the claim
widens the arm with it, so no certificate could satisfy the check
however it was written. Then, once each edge had its own environment,
the guard still bounded only the register its comparison names, while
the value the edge really carries is computed from that register.

`edgeEnv` names what each edge delivers and `checkPhiAt` reads each
arm through it. `reDerive` reads the block's steps again under the
edge's refinement, met with the claim already there, so an edge can
only narrow what the block claims. `reReadable` is the side condition
that makes re-reading sound: no later step may overwrite what an
earlier one read or wrote, and no step may read the register it
writes. Static single assignment makes all three true, and the check
asks rather than assuming.

On a loop with the counter running 0, 256, ... while
`counter < 1792`:

| | claim |
|---|---|
| the block, which must cover the pass that leaves | counter 2047, next 2303 |
| the back edge, which carries the guard | counter 1791, next 2047 |

The address takes `counter >>> 5` times four bytes, which is 252, and
`checkKernelAt` says the load is inside a 256-byte buffer. Four bytes
short it is refused, and without the guard it is refused, so the bound
is one the kernel earned. `lean/RKV/Examples/LoopCarried.lean`
evaluates all of it.

Three supporting pieces are proved alongside: a right shift by a
pinned amount divides the bound (`ivLshr_sound`), a bitwise or of two
`k`-bit values stays under `2 ^ k` (`ivOr_sound`), and a limit held in
a register needs only an upper bound rather than an exact one
(`guard_bound_le`). The first two turn a counter of 2047 into an
address of 252; the third is what lets split-K's `smin K _` serve as a
limit at all.

**The last access needed an alignment, and now has one.** One LDS
read was bounded at 8196 bytes of an 8192-byte tile. Its address is
`(lx >>> 2 &&& 252) <<< 7 ||| 384`, and no interval could sharpen it:
with `a <= 8064` and nothing else known, `8063 ||| 384` is `8191`, so
8191 was exact. The bound only improves if something rules 8063 out,
and what rules it out is that `a` is a multiple of 128.

`AlignEnv` carries that, one claim per register, beside `Env` as
`BufEnv` is. `alignOf` says what a step's result is provably a
multiple of and `ivRound` rounds the bound down to one. Two
operations are read, and each is a theorem: a shift by `k` places
leaves a multiple of `2 ^ k` whatever it shifts (`shl_mod`), and an
or of two multiples is a multiple (`or_mod`). Everything else claims
`2 ^ 0`, which every value satisfies. A claim counts only where the
operation justifies it, a phi's only where every arm does, and a
starting value's only where it holds before anything runs.

`ivAnd` needed no environment for its share: when the second operand
is one value it is a mask, and the bits it clears are bits the result
cannot carry.

| register | claim |
|---|---|
| `lx` | 255 |
| `>>> 2` | 63 |
| `&&& 252` | 60 |
| `<<< 7` | 7680, a multiple of 128 |
| `||| 384` | 8064, still a multiple of 128 |

**P0-7 proves the split-K kernel in bounds**: every access it can
perform, for every work item the launch admits. That is 40 blocks and
558 registers, two software-pipelined loops and an LDS double buffer,
and the case file asks for it.

**The crossing into Lean has started.** `lean/RKV/Spec/Range.lean` holds
the proof core: a transfer function per operation, each with the theorem
that makes it sound against the KIR's own semantics, and each refusing
the cases where its bound would not hold. One hundred and fifty-five
hand-written theorems now pass the axiom audit, up from twelve.

The refusals are the substance, since an under-approximation is the one
error this tool must never make. A 32-bit add whose sum reaches 2^32 is
refused, because it really wraps to zero and no interval over the
naturals holds a value below its own operands. A `gep` whose index
reaches its sign bit is refused, because `sx` reads such an index as a
value near 2^64. Both cases are paired in the suite with the evaluation
that shows the refusal is needed rather than cautious.

Soundness is enforced by Lean, not by the tests: weakening `ivAdd` to
accept a wrapping sum makes the module fail to build, because the
theorem is stated against `evalBin` itself.

Above the per-operation lemmas the structure reaches the whole kernel.
`transfer_sound` says the claim for any operation contains whatever
`evalOp` really produces, including the operations the transfer
function does not model, which claim nothing. `checkStep_sound` is the
induction's step case. `block_full` folds that over a block,
`runBlock_full` adds the phis and the terminator, `runFuel_full` runs
the induction across blocks, and `rangeSound` is the result:

    checkInit k e b = true →
    checkKernel k sb e b sizes = true →
    ∀ c, c.within sb → ∀ fuel evs,
      run k c fuel = .ok evs →
      ∀ i, i < evs.size → checkEvent k sizes c evs[i]! = .ok ()

A kernel whose certificate checks performs no access outside its
buffers, **for every work item the launch admits**. That is the
quantifier this entry asked for. It is one theorem, not one per input,
and it carries no compiler axiom.

Three details decide whether that statement means anything.

It is quantified over the work items of a launch, not over every
context the type allows. A kernel indexed by `lx` has no bound at all
if `lx` may be any 32-bit number, so the analysis carries one bound per
symbol and `Ctx.within` names the launch. `Ctx.within_default` proves
every context satisfies the default bounds, since `evalOp` truncates to
32 bits, so the default claims nothing it has not earned.

The access check needs a buffer tag as well as an interval, because an
interval bounds an offset and says nothing about which buffer it
reaches, while an access is in bounds only relative to one buffer's
size. `BufEnv` carries the tag, and `checkAccess_sound` is stated
against `checkEvent` from the bounds spec rather than a second
definition that might differ from it.

A buffer claim means "where this register points when it points at
all". Every register starts as a plain integer and only later becomes a
pointer, so demanding exact equality at every state would make any such
claim false before its first assignment, and no certificate could be
written. Allowing the integer costs nothing, because `runStep` refuses
an access through one before pushing any event.

The fold is stated against the `Array.foldlM` that `runBlock` actually
performs, not a list function defined nearby, which took a bridge
lemma. Without it the result would have been about this file's own code
rather than the tool's.

**A verdict that verifies nothing would satisfy the theorem.** A
`checkKernel` that answered `false` always makes `rangeSound` true and
useless. `lean/RKV/Examples/RangeFits.lean` is the evidence against
that reading: a worked kernel, launch and certificate that check, with
four variants that do not. Those are evaluations by `native_decide`,
Class B, and none is counted among the hand-written theorems.

**The guard is read too.** A single certificate cannot say "and here
`r` is below `M`", so `rangeSoundAt` gives each block its own
environment and applies the guard on the edge out of the branch that
proves it. A kernel that stays in bounds only because it checks its own
index now gets a verdict instead of a refusal.

Refining on the edge, rather than inside the block, is what avoids
computing dominance: a block reached from two predecessors gets
whatever both edges deliver, and the check demands that each edge's
outgoing claim fit the successor's incoming claim.

Reading a guard back out of a branch took three links, and each is a
fact about one execution rather than an assumption.
`runStepList_untouched` says nothing between the comparison and the
branch wrote either register. `provesGuard_sound` says the flag the
branch tests really is that comparison's result, and the operand really
is what was compared. `guard_bound` says a true flag bounds the
register, which needs both width conditions: the value must already fit
the comparison's width, or `zx` would compare something other than what
the certificate bounds, and so must the limit.

The register file's size had to be carried as well. A read past the end
of the file comes back as the default, so a guard about a register
outside it would be a claim about a zero nothing wrote. Nothing ever
changes the size, which `writeBack_size` and `runStep_size` establish.

`lean/RKV/Examples/GuardFits.lean` is the evidence that the refinement
does any work: a kernel whose 256 work items write a 256-byte buffer
only because it tests `lx < 64`. The certificate checks; the same
certificate with no guard claimed is refused, and so is one naming the
wrong register.

**The guard a real kernel writes is a conjunction**, and that does not
survive compilation as two branches. `if (r < M && c < N)` becomes two
comparisons combined by a `sel` feeding one branch, so the register the
branch reads is neither comparison's result, and reading only that
register would bound nothing.

`forcedNz` walks the block backwards from the branch's register and
collects what a non-zero flag forces to be non-zero. Backwards is the
order in which each fact becomes available, because a `sel` is written
after the comparisons it combines. `growForced_sound` carries the
argument: a `sel` whose false arm is zero is non-zero only when its
condition and its true arm are both non-zero, and the `leaves`
conditions keep each fact true at the branch rather than only where it
was learned.

`lean/RKV/Examples/ChainFits.lean` is the worked case: `lx < 64 &&
ly < 4` as the compiler leaves it. Both comparisons are read. Dropping
either guard is refused, and so is a guard whose flag the branch does
not force.

A guard records whether the kernel compared **signed**, and signed is
the default: clang emits `icmp slt` for a plain `int` index, and across
this repository's examples the IR holds 44 `slt` and no `ult`. An
unsigned-only guard would never have fired on a real kernel.

**The limit is a register, not a literal.** A kernel guards its indices
against its own arguments, so `if (i < n)` compares a register against
a register, and every `icmp slt` in this repository's examples does. A
guard may name that register, and the certificate must pin it to
exactly one value; otherwise the comparison would be against whatever
it happened to hold. `lean/RKV/Examples/ArgFits.lean` is the worked
case, with the unpinned register beside it, refused.

**It runs on a kernel this repository compiled.**
`examples/family/fill_ok.hip` is two lines of HIP. Clang turns the
index into a shift, an add, a signed compare against the argument `n`,
a sign extension and a `getelementptr`, which is why `transfer` covers
a subtraction, a bitwise and, or, a left shift, a right shift, the four
minimum and maximum operations and the three casts, each with its
soundness theorem. `lean/RKV/Examples/FillOk.lean` carries the
frontend's own KIR for that file, register numbering and all, and
`checkKernelAt` accepts its certificate: every access the kernel can
perform, for every work item two blocks of 64 admit, is inside `out`.

`frontend/range_cert.py` builds that certificate from the KIR and the
launch. **Lean alone decides whether it holds.** The emitter only
proposes, so a mistake in it cannot become a wrong PASS: a proposal
Lean rejects reads as the analysis declining to answer. A `false` from
P0-7 is never a counterexample. Finding a real out-of-bounds access is
P0-1's job, which runs the kernel.

The same kernel with `i <= n` instead of `i < n` compiles to `icmp
sgt` with the branch inverted, which this checker does not read as a
guard, so P0-7 refuses rather than answering. That refusal is the
discipline, not a gap: the off-by-one is P0-1's to find.

**`rkv.py check` can run it.** A case file asks for `p0_7` the way it
asks for any other spec. The tool builds the certificate, writes it
into the generated Lean, and reports a verdict. **A false is never a
counterexample**: it says the analysis could not bound every access,
so the verdict is UNDECIDED, and P0-1 is what returns a real one.

**It covers every launch a case file declares.** A `family` block
declares several, and each gets its own certificate, its own guards
and its own kernel with that member's argument values. A member the
analysis cannot bound declines the whole spec and names it, because a
verdict over a declared set means every member of it.

On the family pair that separates the two kernels exactly:

| | P0-1 | P0-7 |
|---|---|---|
| `fill_ok`, `i < n` | PASS, 7 launches | PASS, 7 launches |
| `fill_bug`, `i <= n` | FAIL at n=1 | UNDECIDED at n=1 |

Both point at the same launch and the same store. `fill_bug` is
bounded only at n=64 and n=128, the exact multiples of the block size
where the index never reaches the limit and the bug is invisible.
`docs/specs.md` has the full section.

That is why both width conditions are stated against the sign bit
rather than the width. A value at or above `2 ^ (w - 1)` is negative to
a signed comparison: it would compare below the limit while being far
above it. `guardOk` refuses such a range, and refuses such a limit, and
both refusals are in the suite paired with the sound case.

**What is still missing is a range of launches.** A certificate is
built for one launch, so asking the `family` pair about any `n` from 1
to 100000 is still out of reach: the buffer is `n` elements, so the
bound and the thing it must be compared against move together. That is
the relational argument this entry named first, and it is untouched.

**The tool now says so itself.** Ask P0-7 about split-K and it reports

    UNDECIDED  block 4, load: the offset is not bounded, which is what
               a loop-carried address looks like

rather than leaving the limitation to a document. It declines in the
frontend, before writing any Lean, because the certificate it would
otherwise emit is 40 blocks by 558 registers and Lean runs out of
recursion depth on that literal before deciding anything.

The walk settles on a kernel with a loop because a bound still rising
after 25 passes over one block is given up on. That number is measured:
at 3 passes the analysis gives up on 61% of its claims, at 25 on 3.7%,
and past 25 nothing improves but the cost. The 836 claims left are the
loop-carried addresses.

The two accesses that did not bound at all were the loop-carried matrix
loads, and the last one to bound was the LDS read above. All of them
bound now: see `docs/probes/` for the probes and how to repeat them.

**A float lane write conflict is decided, on compiled IR.** P0-6 used to
compare bit patterns, which calls a fault what a reader of the float would
not see: `0.0` and `-0.0` have different bits and are one number, and so do
two `nan` payloads. The contract carries the stored value's float width per
site, and P0-6 reports undecided rather than a fault when two patterns are
one number. Lean's own `Float` decides what one number means, so there is
no second model of IEEE 754 here to disagree with the first.

`examples/lane-float` holds two kernels compiled by ROCm 7.2 for gfx906,
differing only in a shift. Each has 64 lanes write one LDS byte at one
instruction:

| Kernel | Lanes write | P0-6 |
|---|---|---|
| `lane_zero` | `0.0` and `-0.0` | `UNDECIDED` |
| `lane_two` | `0.0` and `2.0` | `FAIL` |

Before the fix, `lane_zero` read `FAIL`. That was the false fault, measured
rather than argued.

The kernels also showed that a store's own type is not enough. The value is
built as a bit pattern and bitcast, the compiler folds the bitcast away,
and what it emits is `store i32` into a global declared `float`. The store
says integer; the buffer and the load say float. So P0-6 reads the buffer's
element type when a store writes an integer of the same width, because the
bytes hold a float whatever the store called it.

That cannot produce a wrong PASS: reading a site as a float only moves a
fault to undecided, and undecided is not a pass.
`examples/lane-conflict/lane_int` keeps the other side honest, with a
`[64 x i32]` buffer whose conflict is still a fault.

**`expcnt` has a spec now, and it found a real fault.** The roadmap asked
for a model of `expcnt`, and the honest blocker was that no compiled kernel
here emitted such a wait, so a model had nothing to check itself against.
Both halves are answered.

A GDS kernel emits them. Every one names `vmcnt` and `lgkmcnt` too, never
`expcnt` alone, so P0-5 reads a real GDS kernel with no refusal and decides
it. What `expcnt` guards is a **different** hazard from the one P0-5 asks
about: P0-5 asks whether a register is read before the load that fills it
has landed, and `expcnt` asks whether a register is written while an export
or GDS operation still has to read it. So it is a spec of its own, P0-10.

| Kernel | P0-10 |
|---|---|
| `gds_waits.s`, `gds_gws_kernel` | `PASS` |
| `gds_overwrite.s`, `gds_gws_kernel` | `FAIL` |
| `gds_waits.s`, `gds_asm_kernel` | `FAIL` |

The first is the compiler's own kernel: it waits on `expcnt(0)` before each
reuse, twice. The second is the same assembly with one wait weakened by
hand. **The third is unmodified compiler output**, and it fails for a
reason worth knowing: the kernel writes GDS through inline assembly, LLVM
models inline assembly as one opaque instruction, so it never scored
`EXP_CNT` and never inserted a wait. The next instruction overwrites the
address register. The `"memory"` clobber orders the assembly against
memory, not against register reuse.

Deciding this needs to know which register each instruction writes, and
that is where a guess would report a fault that is not one — or worse, miss
one. So the allow-list is by exact mnemonic, never by prefix: a prefix
cannot tell `v_add_u32`, which writes one register, from `v_add_co_u32`,
which writes a carry register too. Anything not on the list is refused.
`examples/splitk-gfx12` is refused because it uses `v_dual_mov_b32`, the
gfx11 form that writes two. That is the spec working.

Nine theorems, all hand-written, 168 in all. See `docs/specs.md`.

**A graph's verdict covers the graph now.** The roadmap asked for a verdict
on a graph's host callback nodes, and the answer is that they cannot have
one: a callback is arbitrary host code, with no instructions to read and no
extents to bound. But looking at it turned up something worse than a
missing verdict.

A HIP graph can hold node kinds the capture library did not interpose at
all. A host callback, a memset node and an empty node left **no trace of
themselves**, so a graph of five nodes with two recorded read exactly like
a graph of two. "Every memory-copy node stays inside its buffers" was a
claim about the trace wearing the words of a claim about the graph. A node
this tool never saw is not a node nothing wrote.

The library now asks the runtime how many nodes each graph holds, at
instantiate, and the count is compared against what was recorded. A graph
with fewer recorded nodes than it holds gets no verdict, and it says how
many went unseen. A trace with no count at all is treated the same way.

Three more kinds are interposed. A host callback is refused **by name**,
with its node and callback address, rather than passed over. A memset node
gets a real verdict, because it has an extent: it is recorded as a copy
with one side, and a 2D memset's extent allows for its pitch so the bytes
it touches are never understated. An empty node is recorded, because it
touches no memory and it makes the count add up.

A fault is still a fault whatever the census says.

Not done:

Nothing. Every entry above was closed by
building or by measuring.


## When this project is finished

A project that writes its own roadmap can always declare itself done, so
the measure here is someone else's.

**This project is feature complete when every spec the project it forked
from marks as implemented, and every defect its
[`references/bug_taxonomy.md`][tax0] cites, is either decided by a spec
here or refused with a stated reason, and the refusal says what the tool
cannot know.**

Both halves of that are read off the same document, not chosen here. Its
section 3 heads one list **"P0 (implemented by this skill)"** and marks
exactly two of its eleven P1 bullets **"Implemented"**; the rest of that
list, and all of P2, is the parent's own future work, unimplemented there
as well. So the standard is its P0 set plus P1-1 and P1-2 -- nine specs --
together with the fourteen cited defects of its section 2.

That list holds fourteen real, public, cited defects in PyTorch,
FlashAttention and CUTLASS. It was written by other people about kernels
nobody here wrote, which is what makes it a test rather than a
self-assessment. The table below reports every row with the verdict this
tool actually gives, and `tests/run_tests.py` pins each one to a worked
example.

As of version 0.46 both halves are met. Thirteen of the fourteen cited
defects are decided and one is refused, and that refusal -- an address read
from a table this model cannot see -- is the same one the parent makes. All
nine implemented specs are answered, the last of them by P0-15.

Three things that condition deliberately does **not** mean:

- **Not that the tool is bug-free.** Building these cases found a wrong
  PASS in this tool, described below. The condition is about coverage, and
  running real cases is what tests the implementation.
- **Not that nothing is left.** Three limits are stated under
  [Status and roadmap](#status-and-roadmap), each with a refusal behind it.
  A refusal is a visible limit; a gap is not.
- **Not that the parent's list is the only list.** Three specs here answer
  hazards AMD has and NVIDIA does not, so they appear on no row of it.

[tax0]: https://github.com/facebookresearch/lean_kernel_verify/blob/main/references/bug_taxonomy.md


### The two P1 specs the parent marks as implemented

Its P1 list has eleven bullets. Two carry the word **Implemented**; the
other nine are its own future work. Those two are part of the standard,
and the nine are not -- for either project.

| LKV spec | Here | How |
|---|---|---|
| P1-1 TMEM reuse ordered | **P0-12** | AMD has no tensor memory, but it has the hazard the spec is about: the operative sentence is that a register dependency does not prevent a WAR hazard, and `v_mfma_*` writes its accumulator over many cycles without interlocking every case. Forty-four wait-state counts measured over gfx90a, gfx942 and gfx950. |
| P1-2 async store sources reuse ordered | **P0-15** | An asynchronous memory operation whose completion a counter tracks. On AMD that is `buffer_load_* ... lds`, tracked by `vmcnt`. The trap is that `s_barrier` does not wait for it, so a kernel can synchronise every work item and still read data that has not arrived. |

The nine unimplemented bullets are listed there as TMA descriptor legality,
cluster and 2-CTA data flow, mbarrier lifecycle, completion/wait work-item
correspondence, whole-kernel IR scans, global deadlock freedom beyond the
lockstep cases, writer/reader index-map agreement, buffer reuse beyond bulk
store sources, and proxy fences. Several have no AMD counterpart at all
(there is no TMA and no mbarrier); of the rest, buffer reuse is P0-4 here,
index-map agreement is P0-3, and the lockstep deadlock cases are P0-2 and
P0-11.
## The same question, asked with real bugs

The comparison above maps spec to spec, and the mapping is this project's
own. A spec name can be answered on paper by relabelling it. A bug cannot.

LKV's [`references/bug_taxonomy.md`][tax] carries an evidence table: fourteen
real, public, cited defects in PyTorch, FlashAttention and CUTLASS, each
with the spec that should catch it. That list was written by someone else,
about kernels nobody here wrote. It is the harder test, so it is the one
reported here, with the verdict this tool actually gives.

[tax]: https://github.com/facebookresearch/lean_kernel_verify/blob/main/references/bug_taxonomy.md

| # | The defect | Here | Evidence |
|---|---|---|---|
| E1 | int32 pointer offsets, illegal access past `INT32_MAX` ([pytorch#190857][e1]) | **FAIL** | [`examples/int32-offset`](examples/int32-offset) names work item 2048, the first index whose product leaves `int32`. |
| E2 | atomic add at row -1, from an unchecked index table ([flash-attention#2755][e2]) | **refused** | [`examples/index-table`](examples/index-table). The address comes from a load, so neither tool can bound it; LKV refuses the same shape for the same reason. |
| E3 | a tile-rounded tail lands on the next sequence's rows ([2865a89][e3]) | **FAIL** | Bounds and coverage over a shape family: [`examples/family`](examples/family). |
| E4 | an early exit never writes its own slot and writes another's ([flash-attention#2842][e4]) | **FAIL** | Coverage exactly once: [`examples/splitk-bug`](examples/splitk-bug) reports `doubleWrite` with the element. |
| E5-E9 | warps disagree on counts or trip counts, and the kernel hangs ([#2760][e5], [#2705][e6], [cutlass#3782][e7], [cutlass#3783][e8], 4.3.0) | **FAIL** | [`examples/barrier-bug`](examples/barrier-bug) and [`examples/named-barrier`](examples/named-barrier), which names the barrier id signalled but never set up. |
| E10 | a lane election inside a copy ([cutlass#2879][e10]) | **FAIL** | [`examples/lane-conflict`](examples/lane-conflict): a stored value that reads a lane id. |
| E11 | a mask-elided variant the host selects for a shape it does not fit ([flash-attention#3075][e11]) | **FAIL** | P0-8 over a declared range: [`examples/family`](examples/family). |
| E12 | a shared-memory tile overwritten in a race ([1c41d2b][e12]) | **FAIL** | [`examples/splitk-race`](examples/splitk-race). **LKV lists this one as not covered.** |
| E13 | a missing `wait_on_dependent_grids` under dependent launch ([cutlass#2760][e13]) | **FAIL** | [`examples/graph-order`](examples/graph-order), from a real run: three graphs differing only in one edge. **LKV lists this one as not covered.** |
| E14 | an uninitialised accumulator read, zeroed by a scale by 0.0 ([flash-attention#2906][e14]) | **FAIL** | [`examples/lds-init`](examples/lds-init) names the byte and the epoch. **LKV lists this one as not covered.** |

[e1]: https://github.com/pytorch/pytorch/issues/190857
[e2]: https://github.com/Dao-AILab/flash-attention/pull/2755
[e3]: https://github.com/Dao-AILab/flash-attention/commit/2865a891a90c01f21d9d1390c063b4fbf2331fd1
[e4]: https://github.com/Dao-AILab/flash-attention/issues/2842
[e5]: https://github.com/Dao-AILab/flash-attention/issues/2760
[e6]: https://github.com/Dao-AILab/flash-attention/pull/2705
[e7]: https://github.com/NVIDIA/cutlass/issues/3782
[e8]: https://github.com/NVIDIA/cutlass/issues/3783
[e10]: https://github.com/NVIDIA/cutlass/issues/2879
[e11]: https://github.com/Dao-AILab/flash-attention/issues/3075
[e12]: https://github.com/Dao-AILab/flash-attention/commit/1c41d2b0e5021907374e9509250ad7a22e5693bd
[e13]: https://github.com/NVIDIA/cutlass/issues/2760
[e14]: https://github.com/Dao-AILab/flash-attention/pull/2906

All fourteen are now decided or refused with a stated reason. Three of
them -- E12, E13 and E14 -- are decided here and listed upstream as not
covered.

E2 is the one refusal: its address comes from a value loaded at run time,
and LKV refuses that shape for the same reason. A refusal is not a pass.
It is the tool saying what it cannot know, which is the whole point of the
discipline.

### What the taxonomy puts outside Lean's reach

Its first section divides the work by tool, and three of its six rows are
not proof work at all:

| Dimension | The taxonomy's tool |
|---|---|
| Numerical accuracy, rounding | tests against an FP64 reference |
| Performance, bank conflicts, occupancy | a profiler |
| Loud config failures, compile errors | a CI compile sweep |

Those stay out of scope here for the reason given there, not because this
project chose it. The exception is the determinism of a reduction, which is
not accuracy but order: P2-1 decides it, and
[`examples/splitk-determinism`](examples/splitk-determinism) shows a float
`atomicAdd` on gfx906 compiling to a compare-and-swap loop rather than a
float add.

### E2 found a wrong PASS

The index-table case was written to be refused, and at first it was not. It
returned **PASS**.

`atomicrmw` is not modelled, so the parser made it an opaque instruction,
which the slicer refuses. But that refusal only ran on instructions the
backward slice reached, and the atomic's result is unused. Nothing depended
on it, the slice never reached it, and the access left the model. P0-1 then
bounded the two remaining loads and passed a kernel whose only
out-of-bounds access was the atomic.

A wrong PASS is the one answer this tool must never give. An unmodelled
instruction is now refused by a forward sweep over every instruction of
every live block, dead or not, and the sweep names what it refused. No
other example trips it, which the tests check by scanning every example's
IR for opaque opcodes.

That is what the exercise was for. Reading a taxonomy row and agreeing with
it proves nothing; running the case is what found the bug.


## Licence

MIT. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
