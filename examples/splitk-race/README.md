# splitk-race — a missing barrier between tiles

`examples/splitk` with one `__syncthreads()` removed:

```c
        __syncthreads();   // splitk.hip, between the tiles
        // splitk_race.hip: nothing here
```

The next tile overwrites the LDS staging buffers while other work items are
still reading the current one.

```
python3 rkv.py check --case examples/splitk-race/case.json
```

```
verdict  : FAIL
  p0_3  PASS      P0-3 output coverage exactly once
  p0_1  PASS      P0-1 global accesses in bounds
  p0_2  PASS      P0-2 barriers agree across a workgroup
  p0_4  FAIL      P0-4 LDS accesses are ordered by a barrier
        - counterexample: ldsRace wg=(0,0,0)
          site=splitk_race.hip:53~ir536#0 wi=(64,0,0) wave=1 other=wave0
          epoch=1 lds=9 byte=2048 theOtherAccessWrote
```

## Reading the counterexample

Work item 64 is the first lane of wave 1. It touches LDS byte 2048 in epoch
1, and wave 0 wrote that byte in the same epoch. `theOtherAccessWrote` says
which side of the pair was the write.

An epoch is a count of barriers, so epoch 1 means "after the first barrier
and before the second". Removing a barrier merges two epochs into one, which
is exactly how the accesses end up unordered.

## Why P0-2 still passes

Every work item still reaches the same barriers in the same order; there is
simply one fewer of them. P0-2 asks whether the workgroup agrees, not
whether there are enough. The two specs are asking different questions, and
both answers are correct.

Ask for P0-2 whenever you ask for P0-4: an epoch is a count of barriers, so
P0-4's reasoning only lines up when the barriers agree.

## The site name

`splitk_race.hip:53~ir536` carries a tilde because the access was inlined
from a header, so the line table points at the call site and the IR value
number disambiguates it.
