# splitk-bug — a stride that forgot to scale

`examples/splitk` with one line changed:

```c
const int c = col0 + j0 + n;    // splitk.hip
const int c = col0 + tx + n;    // splitk_bug.hip, forgot to scale by TN
```

The column index uses the raw thread index where it needs the scaled one, so
work items write over each other inside one tile.

```
python3 rkv.py check --case examples/splitk-bug/case.json
```

```
verdict  : FAIL
  p0_3  FAIL      P0-3 output coverage exactly once
        - counterexample: doubleWrite site=splitk_bug.hip:77#0
          wg=(0,0,0) wi=(1,0,0) element=128
  p0_1  PASS      P0-1 global accesses in bounds
  p0_2  PASS      P0-2 barriers agree across a workgroup
  p0_5  PASS      P0-5 every use is covered by an s_waitcnt
```

## Why the other specs pass

This is the point of having five specs rather than one verdict.

Every address still lands inside the output buffer, so P0-1 is right to
pass: the kernel is not writing out of bounds, it is writing the wrong
element. The barriers are untouched, so P0-2 passes. The waits are the
compiler's, so P0-5 passes.

Only P0-3 can see this bug, and it names the element: work item 1 of
workgroup 0 writes element 128, which another work item has already written.

A kernel with this bug runs, returns, and gives an answer that looks like a
matrix. That is the bug class split-K epilogues keep producing.
