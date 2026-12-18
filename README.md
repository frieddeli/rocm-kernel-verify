# rocm-kernel-verify

Check AMD GPU kernels for indexing bugs with Lean 4. No GPU is needed.

This project applies the method of
[lean_kernel_verify](https://github.com/facebookresearch/lean_kernel_verify)
(LKV, MIT, Meta) to AMDGPU. LKV reads PTX and targets NVIDIA Blackwell. This
project reads AMDGPU LLVM IR and targets gfx906 and gfx1100. The architecture
is LKV's. No source code was copied. See [NOTICE](NOTICE).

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

A case file may ask for any of the four, or all of them. Each gets its own
verdict, and one may be proved while another is refused. Ask for P0-2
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

The `examples/barrier-bug` kernel shows the same point for barriers. It
differs from `examples/barrier` by one line. It **passes P0-3 and P0-1**, because its
addresses are correct. It fails P0-2:

```
p0_2  FAIL   barrierCountDiffers wg=(0,0,0) wi=(0,0,0) ran 3, wi=(1,0,0) ran 2
```

Two specs cannot see that bug. The third names it in one line.

## What it does not prove

- Numerics. Floating-point accuracy is out of scope.
- Performance.
- Race freedom and deadlock freedom.
- Anything below LLVM IR. The instruction selector and the assembler are not
  checked.
- Any shape but the one in the case file. A verdict covers the launch and the
  argument values you give it. It is not a proof for all shapes.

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
           ordered by a barrier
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
```

That is a real 2161-line kernel from hipcc, 8 workgroups of 256 work items,
and it takes about two minutes. The `spec` line is one line in the real
output; it is wrapped here to fit.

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
      |  hipcc --cuda-device-only -O2 -gline-tables-only -S -emit-llvm
      v
  kernel.gfx906.ll
      |  frontend/llir.py        parse the IR
      |  frontend/slicing.py     keep the integer and control skeleton (KIR)
      |  frontend/emit_lean.py   write it out as Lean data
      v
  Case.lean
      |  lean/RKV/Ops.lean           exact-width operations
      |  lean/RKV/Kir.lean           interpret KIR for one work item
      |  lean/RKV/Spec/Coverage.lean spec P0-3 over the store events
      v
  verdict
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

## Writing a case file

See `examples/splitk/case.json`. The fields are:

| Field | Meaning |
|---|---|
| `kernel` | the mangled or `extern "C"` name in the IR |
| `ir` | path to the `.ll` file |
| `args` | argument names, in the order the kernel declares them |
| `launch.grid`, `launch.block` | the launch geometry |
| `values` | the value of each non-pointer argument |
| `buffers` | the size in bytes of each pointer argument; required by `p0_1` |
| `spec.p0_3` | the buffer, base byte, element size and element count that must be covered |
| `spec.p0_1` | ask for the bounds spec; it reads sizes from `buffers` |
| `spec.p0_2` | ask for the barrier spec; it needs nothing else |
| `spec.p0_4` | ask for the race spec; takes `wave_size` (64 on gfx906, 32 on RDNA) and `max_epochs` |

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

It hooks `hipLaunchKernel` and nothing else. Buffer sizes come from the
runtime, through `hipPointerGetAttribute`, so a kernel handed `buf + offset`
is credited with the room left from the pointer on and not the whole
allocation. `RKV_SIG` comes from the kernel's own IR, so no argument width is
guessed and none is read past.

The captured case asks for P0-1, P0-2 and P0-4. It cannot ask for P0-3,
because no launch says which region the kernel should cover; that one is
left for you to fill in. See [host/README.md](host/README.md).

Checked end to end on the split-K example: the captured launch, values and
buffer sizes match the hand-written case exactly, and all four specs PASS on
it.
| `fuel` | optional; how many blocks one work item may run. Default 100000. |

Argument values are bound as constants before Lean sees them, so a case file
is a concrete launch, not a family of launches.

## Regenerating the IR

Any machine with ROCm can produce the IR. No GPU is needed to compile.

```bash
hipcc -x hip --offload-arch=gfx906 --cuda-device-only \
      -O2 -gline-tables-only -S -emit-llvm \
      examples/splitk/splitk.hip -o examples/splitk/splitk.gfx906.ll
```

`-gline-tables-only` keeps the `-O2` code identical and adds the line tables
that put a source line on each finding. Without it the report falls back to IR
line numbers.

ROCm 7.2.26015 and ROCm 7.14.60850 produce byte-identical IR for this
kernel, apart from the `__hip_cuid_*` symbol. That symbol is a per-compilation
identifier, not kernel code. Verified with the command above.

## What the frontend accepts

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
values, never addresses, so they cannot affect this spec.

## Tests

```bash
python3 tests/run_tests.py --fast   # frontend and capture only, seconds
python3 tests/run_tests.py          # with Lean, about 12 minutes
make -C host check                  # the capture library, no ROCm needed
```

The suite checks the failure paths, not just the passing one. Every spec has
a kernel that must `FAIL` it, and three of the four have a kernel that fails
that spec while passing the others. A refused address must come back
`UNDECIDED`, never `PASS`, and five mutated case files must each `FAIL` with
the right finding.

## Status and roadmap

Version 0.6. Four specs, five worked examples, a host capture, one target
family.

Not done, in order:

1. Races between two lanes of one wavefront. P0-4 treats a wavefront as one
   unit, because its lanes run in lockstep. A kernel that passes data between
   lanes still has to stop the compiler reordering the accesses, and this
   tool does not check that.
2. `hipModuleLaunchKernel` and `hipGraphLaunch` captures. Only
   `hipLaunchKernel` is recorded today.
3. More targets. Only gfx906 and gfx1100 are checked today.
4. A whole-range proof. Every verdict here is for one launch and one set of
   argument values, never for all of them.

## Licence

MIT. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
