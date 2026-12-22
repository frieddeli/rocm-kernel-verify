# What a kernel touches, so its ordering can be decided

Until this spec, the README named one last limit for the ordering pair:

> **A kernel's footprint in a trace.** P0-14 and P0-16 order the
> operations whose footprint the capture can state: copies, memsets,
> events, and the operations that touch no memory. A kernel is refused,
> because bounding what it touches needs the kernel's own accesses, which
> the trace does not carry.

P0-17 closes it, and the closing move is that **nothing new has to be
computed**. P0-1 already runs every work item and looks at every global
access, because that is how it checks bounds. The bounds check then throws
the accesses away. P0-17 keeps them.

## Without the IR, the launch is refused

    $ python3 rkv.py streams --trace examples/kernel-footprint/k_bug.jsonl
    UNDECIDED: P0-16 operations are ordered by streams and events
      refused : hipLaunchKernel on stream 1: the trace does not say what it
                touches.
      Give the kernel's IR with --ir and --kernel, and P0-17 states it
      from the kernel's own accesses.

That is the honest answer, not a pass. A pair cannot be judged without
both footprints.

## With the IR, the pair is decided

    $ python3 rkv.py streams --trace examples/kernel-footprint/k_bug.jsonl \
          --ir examples/kernel-footprint/scale.gfx906.ll \
          --kernel _Z5scalePfPKfi --target gfx906
    FAIL: P0-16 operations are ordered by streams and events
      counterexample: unordered writer=0 reader=1 byte=129332473233408
        (neither waits for the other)
      writer: hipLaunchKernel on stream 1
      reader: hipMemcpyAsync on stream 2

`k_ok.jsonl` is the same run with an event between the two, and it passes.
Both traces are from a real gfx906 card under ROCm 7.14. The kernel is

    __global__ void scale(float *out, const float *in, int n) {
      int i = blockIdx.x * NT + threadIdx.x;
      if (i < n) out[i] = in[i] * 2.0f;
    }

launched over a grid of 4 blocks of 64, with `n = 256` and two 1024-byte
buffers. P0-17 reads its footprint as bytes 0 to 1024 written in `out` and
bytes 0 to 1024 read in `in`, and moves both into the device addresses the
trace's other operations are written in.

## The merge is where the care is

A footprint that is too large invents a conflict and reports a correct
program as broken. One that is too small hides a real conflict and passes
a wrong one. `covers_insertIv` in `lean/RKV/Spec/Footprint.lean` states
that the merge does neither:

> a byte is covered after the merge exactly when it was covered before or
> lies in the range just added.

Ranges that only meet end to end are merged, because `[0,4)` and `[4,8)`
cover the same bytes as `[0,8)`. Ranges that do not meet are **kept
apart**, and a node carries a list of them, because folding them into the
range that spans them would cover bytes the kernel never touches.

## `blockDim` is read, not refused

`scale` takes its block size from a constant. The natural way to write the
same kernel takes it from the launch:

    __global__ void scale_dyn(float *out, const float *in, int n) {
      int i = blockIdx.x * blockDim.x + threadIdx.x;
      if (i < n) out[i] = in[i] * 2.0f;
    }

`blockDim` is not in a register. The compiler calls
`llvm.amdgcn.implicitarg.ptr` and loads it out of a block the runtime
fills in, and the launch is what fills it. So the six values are folded in
where the launch is known.

The layout was **measured, not recalled**, and measuring it mattered,
because the compiler does not always use the same one.

The same kernel was compiled for gfx906, gfx90a, gfx942, gfx1030, gfx1100
and gfx1200. Every one emitted the same offsets and widths, with no
arithmetic between the load and the use, and every one declared code
object version 600:

| Offset | Width | HIP calls it |
|---|---|---|
| 0, 4, 8 | `i32` | `gridDim.x`, `.y`, `.z` -- the block counts |
| 12, 14, 16 | `i16` | `blockDim.x`, `.y`, `.z` -- the group sizes |

Version 500 emits byte-for-byte the same loads.

**Version 400 does something else entirely.** It calls
`llvm.amdgcn.dispatch.ptr` instead, reads the HSA dispatch packet, and its
`i32` fields are the grid size in **work items** rather than in blocks:

| Offset | Width | What it holds |
|---|---|---|
| 4, 6, 8 | `i16` | the group sizes, `blockDim.x`, `.y`, `.z` |
| 12, 16, 20 | `i32` | the grid size in work items |

So `gridDim.x` is not read at all there; the compiler emits
`udiv grid_items_x, blockDim.x`. Guessing that the two versions shared a
layout would have put a work-item count where a block count belongs.
Nothing special is needed for the division: `udiv` is an ordinary
instruction this model already handles, so the work-item count is supplied
and the division does the rest.

The kernel below never asks for a block count -- it reads only
`blockDim.x` -- so no division appears in its IR. The division is what the
measurement showed for a kernel that reads `gridDim`, and it is why the
table records work-item counts rather than block counts.

A module declaring any other version is refused rather than read with
either layout.

### Three compilations, one answer

| File | How the block size is read | Code object |
|---|---|---|
| `scale.gfx906.ll` | a constant in the source | 600 |
| `scale_dyn.gfx906.ll` | `blockDim.x`, implicit argument block | 600 |
| `scale_dyn_cov4.gfx906.ll` | `blockDim.x`, dispatch packet | 400 |

P0-17 gives all three the same footprint: bytes 0 to 1024 written in
`out`, bytes 0 to 1024 read in `in`. That agreement is the check that the
folded values are right.

## What is still refused

- **A kernel whose footprint runs to more than 64 separate ranges.**
  Pieces are kept apart, not widened to the range that spans them,
  because widening would cover bytes the kernel never touches. The cap is
  only on the size of the literal the driver writes, and the refusal says
  how many ranges it found.
- **A case that declares a family, when the kernel reads a launch
  dimension.** The members have different launches while the KIR is
  shared, so a folded constant would be right for one member and wrong
  for the rest. This one is structural rather than unfinished: closing it
  means carrying the dimension as a per-member initial value instead of a
  constant, which is a change to the slicer's register model. Neither
  family example reads a dimension, so the refusal does not fire today.
- **A module whose code object version is none of 400, 500 and 600**, the
  three that were measured.
- **Any other use of the implicit-argument pointer**, including a read at
  an offset or width that is not one of the six.
- **A trace that launches more than one kernel**, when only one IR file
  was given: they cannot be told apart.
- **An argument the capture could not read**, including a pointer whose
  allocation size the runtime would not state.

## Reproduce

    python3 rkv.py streams --trace examples/kernel-footprint/k_ok.jsonl \
        --ir examples/kernel-footprint/scale.gfx906.ll \
        --kernel _Z5scalePfPKfi --target gfx906
    python3 rkv.py streams --trace examples/kernel-footprint/k_bug.jsonl \
        --ir examples/kernel-footprint/scale.gfx906.ll \
        --kernel _Z5scalePfPKfi --target gfx906
    python3 rkv.py streams --trace examples/kernel-footprint/k_bug.jsonl \
        --ir examples/kernel-footprint/scale_dyn.gfx906.ll \
        --kernel _Z9scale_dynPfPKfi --target gfx906
