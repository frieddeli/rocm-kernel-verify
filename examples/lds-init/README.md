# A reduction that reads LDS slots nobody wrote

FlashAttention PR [#2906][e14] is the last row of the parent project's
evidence table, and it is marked **not covered** there. A block-sparse
forward kernel on SM100 never wrote its output accumulator when a Q tile had
no live KV block, and the epilogue zeroed the leftover by scaling it by 0.0.
The result was zeros most of the time, and a NaN whenever an earlier kernel
had left an infinity in that memory.

[e14]: https://github.com/Dao-AILab/flash-attention/pull/2906

AMD has no tensor memory, so the storage does not carry across. The fault
does. LDS is not zeroed between dispatches: a workgroup that reads an LDS
byte no work item wrote reads whatever the last kernel left there.

## The two kernels

A textbook block reduction, launched with one block of 64 and `n = 32`.

    // init_bug
    if (i < n) s[t] = in[i];

    // init_ok
    s[t] = (i < n) ? in[i] : 0.0f;

Work items 32 to 63 have no input. In `init_bug` they write nothing, so
`s[32]` to `s[63]` hold whatever was in LDS; the first round of the
reduction reads them and folds that into the result.

| Kernel | P0-13 |
|---|---|
| `init_ok` | **PASS** |
| `init_bug` | **FAIL** |

The compiler shows the difference plainly. In `init_bug` the store sits in a
block reached only when `i < n`:

    br i1 %8, label %9, label %14
    9:                     ; preds = %3
      store float %13, ptr addrspace(3) %10

In `init_ok` that block is empty and the store is in the merge block, so
every work item runs it.

## The counterexample

    FAIL: readUninit site=ir:37L byte=128 epoch=1
          (no work item writes this byte)

Byte 128 is `s[32]`, the first slot with no input, and epoch 1 is after the
first `__syncthreads()`. IR line 37 is the load:

    %18 = getelementptr inbounds nuw i8, ptr addrspace(3) %15, i32 128
    %19 = load float, ptr addrspace(3) %18, align 4

## What makes the finding sound

Work items are walked in an order this model chooses, so "written" and
"read" alone cannot say which came first. P0-13 reports only the two cases
that need no order at all:

- no work item writes the byte, in any epoch; or
- every write to the byte is at an epoch strictly later than the read.

A byte written in the read's own epoch is left alone. A write earlier in
that work item's own program order does precede the read, and a write by
another work item in the same epoch is a race, which is P0-4's finding.
The split keeps the two specs from reporting one defect twice, and keeps
this one from failing a kernel that is correct.

## Reproduce

    python3 rkv.py check --case examples/lds-init/init_ok.case.json
    python3 rkv.py check --case examples/lds-init/init_bug.case.json
