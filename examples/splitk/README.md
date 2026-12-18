# splitk — the worked example

A split-K GEMM epilogue on gfx906, and the case every other example is a
variation on. All five launch-dependent specs pass, plus P0-5.

```
python3 rkv.py check --case examples/splitk/case.json
```

```
sites    : 278   blocks: 40
verdict  : PASS
  p0_3  PASS      P0-3 output coverage exactly once
  p0_1  PASS      P0-1 global accesses in bounds
  p0_2  PASS      P0-2 barriers agree across a workgroup
  p0_4  PASS      P0-4 LDS accesses are ordered by a barrier
  p0_5  PASS      P0-5 every use is covered by an s_waitcnt
```

## The launch

`grid.x = N/BN`, `grid.y = M/BM`, `grid.z = S`, the split-K slice count.
The case file launches `(2, 2, 2)` blocks of 256 work items, so there are
8192 work items and two K slices writing the same output tile.

Split-K is the reason this kernel is the example. Two slices accumulate
partial sums over different ranges of K and combine them, so the epilogue
has to get every element exactly once across both slices. A wrong stride
there still runs and still gives a plausible answer.

## What is in the directory

| File | What it is |
|---|---|
| `splitk.hip` | the kernel |
| `splitk.gfx906.ll` | the LLVM IR that P0-1 to P0-4 read |
| `splitk.gfx906.s` | the assembly that P0-5 reads |
| `case.json` | the launch, the argument values and the specs asked for |
| `Case.lean` | the generated module, kept so the output can be read |
| `Wait.lean` | the generated P0-5 module |

The IR and the assembly come from one compile of one source file. P0-5 needs
the assembly because `s_waitcnt` is not in the IR: the backend inserts it
later.

## The toolchain

`case.json` records the exact flags, and that both ROCm 7.2.26015 and ROCm
7.14.60850 produce byte-identical IR apart from the `__hip_cuid_*` symbol.

## The variations

`splitk-bug` breaks the epilogue stride, `splitk-race` removes a barrier,
`splitk-rdna` compiles the same kernel for gfx1100, and `splitk-gfx12`
compiles it for gfx1200.

## Regenerating

    hipcc -x hip --offload-arch=gfx906 --cuda-device-only -O2 \
        -gline-tables-only -S -emit-llvm splitk.hip -o splitk.gfx906.ll
    hipcc -x hip --offload-arch=gfx906 --cuda-device-only -O2 \
        -gline-tables-only -S splitk.hip -o splitk.gfx906.s
