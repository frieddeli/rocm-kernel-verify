# Split-K, and whether the answer depends on the order

Two kernels of one shape. Each workgroup sums a stride of the input, then
adds its partial sum into one output element with an atomic. The only
difference is the element's type.

`rkv.py determinism` decides them:

| Kernel | Atomic the compiler emitted | P2-1 |
|---|---|---|
| `splitk_u32` | `global_atomic_add` | **PASS** |
| `splitk_f32` | `global_atomic_cmpswap` | **FAIL** |

## The measurement that matters

A float `atomicAdd` on gfx906 **is not a float add**. Without
`-munsafe-fp-atomics` the compiler lowers it to a compare-and-swap loop, and
`tests/fixtures/splitk_f32.s` is the output that shows it.

That changes the reason for the verdict. A float add would be
order-sensitive because the rounding depends on the order. A compare-and-swap
is order-sensitive because it reads the value it replaces. P2-1 reports the
operation the hardware actually runs, so the fault names
`global_atomic_cmpswap`, not an add that is not there.

The integer kernel emits `global_atomic_add`, with no type suffix at all.
Integer addition commutes exactly, so every order gives one answer and the
element passes.

## What a FAIL here does and does not mean

It is a statement about determinism, not about correctness. Many kernels add
floating-point values atomically on purpose, and this spec changes no P0
verdict. It says only this: the result of a run depends on which workgroup
reached the element first, and this model sees nothing that orders them.

## Reproduce

    python3 rkv.py determinism --isa tests/fixtures/splitk_u32.s \
        --kernel splitk_u32
    python3 rkv.py determinism --isa tests/fixtures/splitk_f32.s \
        --kernel splitk_f32

The assembly was compiled with ROCm 7.2 for gfx906:

    clang++ -x hip --offload-arch=gfx906 --cuda-device-only -O2 \
        -gline-tables-only -S -fno-gpu-rdc -o splitk_f32.s splitk_f32.hip
