# family — one launch is not enough

Two kernels, one character apart. A single launch passes both. A family of
seven separates them.

## The character

```c
if (i <= n) out[i] = 1.0f;   // fill_bug.hip
if (i <  n) out[i] = 1.0f;   // fill_ok.hip
```

## Why one launch misses it

At `n = 64` with a block of 64 the grid is one block, so `i` never reaches
64 and the broken guard is never asked the question it gets wrong. The
kernel writes elements 0 to 63 and is correct for that launch.

```
python3 rkv.py check --case examples/family/fill_bug.case.json
```

with the `family` key removed:

```
verdict  : PASS
  p0_3  PASS      P0-3 output coverage exactly once
  p0_1  PASS      P0-1 global accesses in bounds
```

That PASS is not wrong. It is the right answer to the launch it was asked
about, which is the whole problem.

## What the family finds

```json
"family": {
  "vary": "n",
  "values": [1, 63, 64, 65, 127, 128, 129],
  "grid_x": "blocks_for(n)",
  "region_count": "same_as(n)",
  "buffers": {"out": "bytes_for(n, 4)"}
}
```

```
verdict  : FAIL
  p0_3  FAIL      P0-3 output coverage exactly once
        - counterexample: n=1: outOfRegion site=fill_bug.hip:19#0
          wg=(0,0,0) wi=(1,0,0) addr=4
```

With the family cut to `[64, 65]`, the boundary itself shows:

```
        - counterexample: n=65: outOfRegion site=fill_bug.hip:19#0
          wg=(1,0,0) wi=(1,0,0) addr=260
```

Workgroup 1, work item 1, byte 260: element 65 of a 65-element region.
`fill_ok.hip` passes all seven.

## This is not a range proof

A family is finite and declared. Each member is decided on its own, and the
report says so:

```
        - covered 7 launches: n=1, n=63, n=64, n=65, n=127, n=128, n=129
        - a declared set, not a range: nothing is claimed for a launch
          outside it
```

Seven launches is seven launches. A kernel that breaks at `n = 1000` with
these seven passing still gets a PASS, and the PASS means what it says and
nothing more. Choose boundaries, not a sweep: one either side of each block
multiple earns more than a hundred consecutive values.

## Rules

Varying `n` moves the grid and the region with it, and how it moves them is
kernel-specific. The case file names a rule from a fixed set. There is no
expression language, and a rule the tool does not know is refused rather
than guessed.

| Field | Rule | Meaning |
|---|---|---|
| `grid_x` | `blocks_for(n)` | ceil(n / blockX) |
| `grid_x` | `same` | unchanged |
| `region_count` | `same_as(n)` | n |
| `region_count` | `same` | unchanged |
| `buffers.<name>` | `bytes_for(n, 4)` | n times 4 bytes |
| `buffers.<name>` | `same` | unchanged |

A rule may only name the argument the sweep varies. `blocks_for(m)` in a
sweep over `n` is refused: following a second argument would mean guessing
how the two move together.

## Cost

Every member is evaluated. These kernels run 64 work items a launch, so
seven members is cheap. A family over a kernel with 8192 work items a launch
costs 8192 times the member count, so pick boundaries rather than a range.

## The block size

Both kernels take the block size from a `#define`, as a tiled kernel does.
Reading `blockDim.x` compiles to a load from the dispatch packet, and the
slicer refuses an address that depends on a load.

## Regenerating

    hipcc --cuda-device-only -O2 -gline-tables-only \
        --offload-arch=gfx906 -S -emit-llvm fill_bug.hip \
        -o fill_bug.gfx906.ll
