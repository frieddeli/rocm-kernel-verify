# Named barriers on gfx12

gfx12 added named barriers. A workgroup sets one up with
`s_barrier_init`, announces arrival with `s_barrier_signal <id>`, and blocks
on it with `s_barrier_wait <id>`. Several can be in flight at once, each
with its own member count, which is what lets producer and consumer roles
coexist inside one workgroup.

It is also what makes a hang possible, and a hang is not a wrong answer. The
kernel simply stops.

## Measured first

The builtins compile for gfx1200 and gfx1250. They are rejected for gfx906
and gfx1100 with `needs target feature`. So this spec applies to gfx12 and
nothing earlier, by measurement rather than by reading a manual.

## The two kernels

| Kernel | What it does | P0-11 |
|---|---|---|
| `nb_bug` | signals and waits on barrier 1, never sets it up | **FAIL** |
| `nb_imm` | sets barrier 1 up first, then signals and waits | **UNDECIDED** |

`nb_bug` is unmodified compiler output for gfx1200. It emits
`s_barrier_signal 1` and `s_barrier_wait 1` with no init anywhere, and the
verdict names the signal:

    FAIL: P0-11, a signal on barrier 1 that is not initialised on every path
      at: s_barrier_signal 1

## Why the correct kernel is undecided, not a pass

This is the finding worth keeping. On real gfx1200 output the compiler does
**not** put the barrier id in the instruction. It packs the id and the
member count into `m0` and emits:

    s_mov_b32 m0, 0x1000000
    s_barrier_init m0

So `s_barrier_init` names neither the barrier nor the count. Matching that
init to a later `s_barrier_signal 1` would need `m0` tracked through the
kernel, and this model does not track it. A barrier id this model cannot
read is one it cannot match, so the spec refuses rather than guess.

That is the honest verdict. Guessing that `m0` holds barrier 1 would turn a
kernel this tool cannot check into one it reports as safe, and a wrong PASS
is the one answer this tool must never give.

## Reproduce

    python3 rkv.py namedbarrier --isa tests/fixtures/nb_bug.s --kernel nb_bug
    python3 rkv.py namedbarrier --isa tests/fixtures/nb_init.s --kernel nb_imm

Compiled with ROCm 7.2 for gfx1200:

    clang++ -x hip --offload-arch=gfx1200 --cuda-device-only -O2 \
        -gline-tables-only -S -fno-gpu-rdc -o nb_bug.s nb_bug.hip
