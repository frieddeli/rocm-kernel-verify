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

## Specs not yet implemented

### P0-1: global accesses in bounds

Needs care on AMD. `buffer_load` and `buffer_store` clamp against
`num_records` in the buffer resource descriptor, so an out-of-range buffer
access returns zero instead of faulting. `global_*` and `flat_*` have no such
clamp. The spec must therefore be scoped to the instructions that can really
go out of bounds, or it will report findings that the hardware already
handles.

The measured example compiles to `global_store_dword`, so the clamp does not
apply there.

### P0-2: trip-count agreement between roles

Needs basic blocks and events in KIR, not just sliced expressions. This is the
hang and wait-cycle spec.

### `s_waitcnt` ordering

Replaces LKV's mbarrier specs (P0-4, P1-2, P1-3), which model NVIDIA units
that AMD does not have. The AMD question is whether `lgkmcnt`, `vmcnt` and
`vscnt` are waited down far enough before LDS or global data is reused.

### Dropped from LKV

`P1-1` (TMEM reuse) and `P1-3` (async-proxy fences) have no AMD counterpart.
There is no TMEM and no async proxy.
