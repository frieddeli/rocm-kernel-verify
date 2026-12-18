# barrier — a small kernel with LDS and a loop

A deliberately small kernel: one workgroup of 256 work items, a loop whose
trip count is an argument, LDS, and barriers. Every spec passes.

```
python3 rkv.py check --case examples/barrier/case.json
```

```
verdict  : PASS
  p0_3  PASS      P0-3 output coverage exactly once
  p0_1  PASS      P0-1 global accesses in bounds
  p0_2  PASS      P0-2 barriers agree across a workgroup
  p0_4  PASS      P0-4 LDS accesses are ordered by a barrier
  p0_5  PASS      P0-5 every use is covered by an s_waitcnt
```

## What it is for

`examples/splitk` is the realistic case and runs 8192 work items. This one
runs 256 and still exercises LDS, barriers and a data-dependent loop, so it
is the example to reach for when reading generated Lean or adding a spec.
`rounds` is an argument rather than a constant, which is why it is also the
example used for a launch family over a value that changes the barrier
count.

## The variation

`barrier-bug` makes odd and even work items run a different number of
barriers.
