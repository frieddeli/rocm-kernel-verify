# An offset computed in 32 bits, and the shape where it wraps

PyTorch issue [#190857][e1] is the first bug in the parent project's
evidence table: FlexAttention's backward kernel computed its K/V pointer
offsets in `int32`, and the access became illegal once the flattened
address passed `INT32_MAX`. The kernel is right for every small shape,
which is why tests pass.

[e1]: https://github.com/pytorch/pytorch/issues/190857

## The two kernels

Both compute `out[i * STRIDE]`. The only difference is where the widening
happens.

| Kernel | Offset | P0-1 |
|---|---|---|
| `offset_ok` | `(long)i * STRIDE` | **PASS** |
| `offset_bug` | `i * STRIDE`, in `int` | **FAIL** |

In the compiled IR the bug is one `sext` moved across one `shl`:

    ; offset_bug
    %9  = shl nsw i32 %6, 20
    %10 = sext i32 %9 to i64        ; the wrap is already baked in

    ; offset_ok
    %9  = sext i32 %6 to i64
    %10 = shl nsw i64 %9, 22        ; widened first, so nothing wraps

## The counterexample names the shape

    FAIL: outside site=ir:22 wg=(32,0,0) wi=(0,0,0)
          buf=0 off=18446744065119617024 size=17179869184

Workgroup 32, work item 0, is global index `32 * 64 = 2048`. With
`STRIDE = 1048576` that is `2048 * 1048576 = 2^31` exactly — the first
index whose product leaves `int32`. The offset reported,
`18446744065119617024`, is `2^64 - 2^31`: the negative `int32` result,
sign-extended.

So the tool does not merely say the kernel is wrong. It names the first
work item for which it is wrong, and that is the shape a test would have to
reach.

## `nsw` is ignored, on purpose

Both kernels carry `nsw` on the shift, which tells LLVM it may assume no
signed wrap. That flag comes from C's rule that signed overflow is
undefined, not from a promise the hardware makes. A checker that honoured
it would conclude the wrap cannot happen and report PASS on the bug. P0-1
evaluates the 32-bit arithmetic exactly instead.

## Reproduce

    python3 rkv.py check --case examples/int32-offset/offset_ok.case.json
    python3 rkv.py check --case examples/int32-offset/offset_bug.case.json
