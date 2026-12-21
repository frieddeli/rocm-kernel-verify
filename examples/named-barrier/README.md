# Named barriers on gfx12

gfx12 replaced the single workgroup barrier with named ones. Plain
`s_barrier` is **rejected** for gfx1200: "instruction not supported on this
GPU". In its place a workgroup sets a barrier up with `s_barrier_init`,
announces arrival with `s_barrier_signal <id>`, and blocks on it with
`s_barrier_wait <id>`. Several can be in flight at once, each with its own
member count.

That is what lets producer and consumer roles coexist in one workgroup. It
is also what makes a hang possible, and a hang is not a wrong answer. The
kernel simply stops.

## Measured first

The builtins compile for gfx1200 and gfx1250. They are rejected for gfx906
and gfx1100 with `needs target feature`. So this spec applies to gfx12 and
nothing earlier, by measurement rather than by reading a manual.

## Three kernels

| Kernel | What it does | P0-11 |
|---|---|---|
| `nb_good` | sets barrier 0 up, then signals and waits on 0 | **PASS** |
| `nb_imm` | sets barrier 0 up, then signals and waits on **1** | **FAIL** |
| `nb_bug` | signals and waits on 1, sets nothing up | **FAIL** |

All three are unmodified compiler output for gfx1200.

## The one worth reading

`nb_imm` is the interesting one, because it looks right:

    __builtin_amdgcn_s_barrier_init(&bar, 256);
    __builtin_amdgcn_s_barrier_signal(1);
    __builtin_amdgcn_s_barrier_wait(1);

The backend gives the LDS barrier variable **slot 0**. So the init sets up
barrier 0, and the signal and wait name barrier 1. Nothing sets up barrier
1, and the wait does not return:

    FAIL: P0-11, a signal on barrier 1 that is not initialised on every path
      at: s_barrier_signal 1

The literal you pass to `s_barrier_signal` is not the slot the init got.
`nb_good` is the same kernel with `0` in both places, and it passes.

## How the id was recovered

The barrier id is not in the init instruction. The compiler packs it with
the member count into `m0`, and the packing was read off compiled output:

| Count written | `m0` emitted |
|---|---|
| 2 | `0x20000` |
| 64 | `0x400000` |
| 256 | `0x1000000` |

So `m0 = (count << 16) | id`. The frontend tracks an `m0` written by an
immediate in the same block, and refuses an init whose `m0` came from
anywhere else. Guessing would match a barrier to the wrong init, and a wrong
PASS is the one answer this tool must never give.

## Reproduce

    python3 rkv.py namedbarrier --isa tests/fixtures/nb_good.s --kernel nb_good
    python3 rkv.py namedbarrier --isa tests/fixtures/nb_init.s --kernel nb_imm
    python3 rkv.py namedbarrier --isa tests/fixtures/nb_bug.s  --kernel nb_bug

Compiled with ROCm 7.2 for gfx1200:

    clang++ -x hip --offload-arch=gfx1200 --cuda-device-only -O2 \
        -gline-tables-only -S -fno-gpu-rdc -o nb_good.s nb_good.hip
