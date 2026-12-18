# barrier-bug — a workgroup that does not agree

`examples/barrier` with one line changed:

```c
const int mine = rounds;                          // barrier_ok.hip
const int mine = (tid & 1) ? rounds : rounds + 1;  // barrier_bug.hip
```

Odd and even work items run a different number of barriers.

```
python3 rkv.py check --case examples/barrier-bug/case.json
```

```
verdict  : FAIL
  p0_3  PASS      P0-3 output coverage exactly once
  p0_1  PASS      P0-1 global accesses in bounds
  p0_2  FAIL      P0-2 barriers agree across a workgroup
        - counterexample: barrierCountDiffers wg=(0,0,0)
          wi=(0,0,0) ran 3, wi=(1,0,0) ran 2
  p0_4  PASS      P0-4 LDS accesses are ordered by a barrier
```

The counterexample names two work items of one workgroup and the number of
barriers each reached. Work item 0 is even and runs three; work item 1 is
odd and runs two.

## What this costs on hardware

A work item that skips a barrier another is waiting at leaves the workgroup
stuck, and the dispatch with it. This is not a wrong answer; it is a hang.

## Why P0-4 passes

P0-4 counts epochs between barriers and finds no two wavefronts touching one
LDS byte unordered. That reading only means something when the barriers
agree, which here they do not, so P0-4's PASS is answering a question whose
premise P0-2 has already rejected. Ask for both together, and read P0-2
first.
