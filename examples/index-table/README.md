# An index read from a table, and why this tool refuses it

FlashAttention PR [#2755][e2] is the second bug in the parent project's
evidence table: a sparse-MLA backward scatter-reduce epilogue added
atomically at rows read from a top-k index tensor, where `-1` marks an
invalid slot, with no validity check. The result was atomic adds at row -1.

[e2]: https://github.com/Dao-AILab/flash-attention/pull/2755

## The kernel

    int row = idx[i];
    atomicAdd(&out[row], val[i]);

`row` comes from memory. This model holds no data, so it cannot know what
`idx` contains, and an address it cannot bound is one it will not pass.

    UNDECIDED: the slicer refused this kernel
      refused : `atomicrmw` is not modelled, and an instruction this model
                drops is an access it never saw; an access it never saw
                cannot be bounded
        %18 = atomicrmw fadd ptr addrspace(1) %15, float %17 ...

The parent project refuses the same shape for the same reason: its
frontends refuse an address that depends on a value loaded from memory.

## This case found a wrong PASS

Before the refusal existed, this kernel returned **PASS**.

`atomicrmw` was not modelled, so it became an opaque instruction. Its result
is unused, so the backward slice from the store sites never reached it, so
the check that refuses unmodelled instructions never ran on it. The access
vanished, P0-1 bounded the two remaining loads, and the verdict was PASS
over a kernel whose only out-of-bounds access was the atomic.

A wrong PASS is the one answer this tool must never give. The fix is a
forward sweep over every instruction of every live block, whether or not
anything depends on it, refusing any opaque head not known to leave memory
alone. `tests/run_tests.py` pins it.

## Reproduce

    python3 rkv.py check --case examples/index-table/scatter.case.json
