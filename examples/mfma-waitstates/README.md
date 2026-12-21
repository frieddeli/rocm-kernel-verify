# A matrix accumulator, and the wait states it needs

A `v_mfma_*` writes its accumulator over many cycles, and the hardware does
**not** interlock every case. The ISA requires wait states between the
instruction and the next read or write of its destination, and a register
dependency does not supply them. The dependency is plain to a reader of the
code and invisible to the hardware.

This is the hazard LKV checks for NVIDIA tensor memory: an accumulator
reused while an earlier access still has to finish, where completion comes
from an explicit wait rather than from a register name.

## The gap was measured, not assumed

One matrix instruction followed by an immediate read of its destination,
compiled for sixteen shapes on gfx90a, gfx942 and gfx950. The wait states
the compiler inserts are the gap. `s_nop n` supplies `n + 1`.

| Shape | gfx90a | gfx942 | gfx950 |
|---|---|---|---|
| `32x32x8f16` | 19 | 11 | 12 |
| `16x16x16f16` | 11 | 7 | 8 |
| `32x32x4f16` | 19 | 19 | 20 |
| `4x4x4f16` | 5 | 5 | 5 |
| `32x32x1f32` | 19 | 18 | 18 |
| `16x16x4f32` | 11 | 10 | 10 |
| `4x4x1f32` | 5 | 4 | 4 |

The same shape needs a different gap on each chip, so a single number would
be wrong on two of the three. A pair that was not measured is **refused**.

## The three files

| File | Wait states | P0-12 |
|---|---|---|
| `mfma_ok.gfx90a.s` | `s_nop 15` + `s_nop 2` = 19 | **PASS** |
| `mfma_ok.gfx942.s` | what gfx942 needs | **PASS** |
| `mfma_bug.gfx90a.s` | `s_nop 15` + `s_nop 1` = 18 | **FAIL** |

The first two are unmodified compiler output. The third is the first with
one wait state taken away, which is the point: the check is exact to a
single state, and it names the register and the instruction.

    FAIL: P0-12, v14 is touched before its wait states have passed
      at: global_store_dwordx4 v0, v[14:17], s[0:1] offset:48

## What is refused

Two cases, both by name rather than by guessing:

- A **target or shape not in the measured table.** The gap it needs is
  unknown, and a kernel must not pass on a number nobody checked.
- An accumulator that **feeds straight into another matrix instruction.**
  The hardware forwards that with a much smaller gap than a plain read
  needs. On gfx90a the compiler emits only `s_nop 1` between two chained
  `32x32x8f16`, against 19 before a store. That gap was not measured, so
  reporting the table's number there would be a fault that is not one.

## Reproduce

    python3 rkv.py mfma --isa tests/fixtures/mfma_ok.gfx90a.s  --kernel mfma_one
    python3 rkv.py mfma --isa tests/fixtures/mfma_ok.gfx942.s  --kernel mfma_one
    python3 rkv.py mfma --isa tests/fixtures/mfma_bug.gfx90a.s --kernel mfma_one

Compiled with ROCm 7.2:

    clang++ -x hip --offload-arch=gfx90a --cuda-device-only -O2 \
        -gline-tables-only -S -fno-gpu-rdc -o mfma_ok.gfx90a.s mfma_one.hip
