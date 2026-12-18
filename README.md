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
verdict, and one may be proved while another is refused.

`examples/splitk-race` is the same GEMM as `examples/splitk` with the
trailing `__syncthreads()` deleted. It **passes P0-3, P0-1 and P0-2**. It
fails P0-4:

```
p0_4  FAIL   ldsRace wg=(0,0,0) site=splitk_race.hip:66 wi=(64,0,0)
             wave=1 other=wave0 epoch=1 lds=9 byte=2048 theOtherAccessWrote
```

The `examples/barrier-bug` kernel shows the same point for barriers. It differs from
`examples/barrier` by one line. It **passes P0-3 and P0-1**, because its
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
spec     : P0-3 output coverage exactly once, P0-1 global accesses in bounds
sites    : 18   blocks: 40
verdict  : PASS
  p0_3  PASS      P0-3 output coverage exactly once
        - trust base: native_decide (...)
        - eval cross-check: ok
  p0_1  PASS      P0-1 global accesses in bounds
        - trust base: native_decide (...)
        - eval cross-check: ok
```

The same kernel with one wrong column index:

```bash
python3 rkv.py check --case examples/splitk-bug/case.json
```

```
verdict  : FAIL
  p0_3  FAIL      P0-3 output coverage exactly once
        - counterexample: doubleWrite site=splitk_bug.hip:77#0
          wg=(0,0,0) wi=(1,0,0) element=128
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
and `llvm.smin/smax/umin/umax`.

Loops and `phi` nodes are supported. The interpreter runs them.

Refused, and therefore `UNDECIDED`:

- an address or a condition that depends on a memory load;
- a `getelementptr` with more than one index;
- a `switch` terminator;
- any instruction the parser does not model, when an address or a condition
  needs it.

Caught at run time, and therefore `FAIL`, not a refusal:

- pointer arithmetic that the model does not allow, such as a pointer used as
  an integer operand;
- a work item that runs out of `fuel`.

Floating-point instructions are left unmodelled on purpose. They feed stored
values, never addresses, so they cannot affect this spec.

## Tests

```bash
python3 tests/run_tests.py --fast   # frontend only, seconds
python3 tests/run_tests.py          # with Lean, a few minutes
```

The suite checks the failure paths, not just the passing one: a buggy kernel
must `FAIL`, a store in a loop must come back `UNDECIDED`, and four mutated
case files must each `FAIL` with the right finding.

## Status and roadmap

Version 0.5. Four specs, five worked examples, one target family.

Next, in order:

1. Spec P0-2, trip-count agreement between roles.
4. An `s_waitcnt` ordering spec, which replaces LKV's mbarrier specs.
5. A host adapter that records real launches through `hipLaunchKernel`, so a
   case file can be captured instead of written.

## Licence

MIT. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
