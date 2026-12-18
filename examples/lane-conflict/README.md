# lane-conflict — what P0-4 cannot see

Two kernels that differ in one line. P0-4 passes both. P0-6 separates them.

## The line

```c
slot[0] = (float)t;   // lane_conflict.hip: every lane writes ONE byte
slot[t] = (float)t;   // lane_ok.hip:       every lane writes its own
```

## Why P0-4 is right to pass it

P0-4 asks whether two **wavefronts** touch one LDS byte in one epoch with a
write among them. Here there is one wavefront, and the barrier is in place,
so there is no race of that kind. P0-4 passing is the correct answer to the
question P0-4 asks.

Lanes of one wavefront run in lockstep, so a write by one lane at an
instruction reaches the others at the next instruction with no barrier.
Kernels rely on that, and P0-4 treats a wavefront as one unit for exactly
that reason.

## What P0-6 asks instead

The hardware fixes no order between lanes **inside one instruction**. When
two lanes write one byte at one instruction, one wins and which one is
unspecified.

```
python3 rkv.py check --case examples/lane-conflict/lane_conflict.case.json
```

```
verdict  : UNDECIDED
  p0_4  PASS      P0-4 LDS accesses are ordered by a barrier
  p0_6  UNDECIDED P0-6 no two lanes write one LDS byte at one instruction
        - laneConflict wg=(0,0,0) site=lane_conflict.hip:15#0
          wi=(1,0,0) other=item0 epoch=0 lds=2 byte=0
```

Line 15 is the write. Work item 1 and work item 0 both land on byte 0.

`lane_ok.case.json` passes both specs.

## What the report tells you

The brief says whether the stored value reads a lane id:

```
laneConflict ... lds=2 byte=0 (the stored value reads a lane id)
```

"Reads a lane id" is not "writes a different value", so this does not
settle the verdict. `t / 1000` reads the lane id and is 0 for every lane of
a 64-lane wavefront. What it does is tell you which way to look, which an
UNDECIDED with no detail cannot.

| What is known about the stored value | Verdict |
|---|---|
| translated, and the two lanes are equal | PASS, a broadcast |
| not translated, but reads no lane id | PASS, a broadcast |
| translated, and the two lanes differ | FAIL, with both values |
| not translated, and reads a lane id | UNDECIDED |

P0-6 compares the values when it has them and falls back to their
dependence when it does not. Comparing comes first, because dependence
over-approximates difference.

## Two things the compiler settled

`lane_bcast.hip` writes a constant from every lane, which is the textbook
legal broadcast. At `-O2` there is **no LDS in the output at all**: the
optimiser forwards the constant, deletes the shared array, and writes the
constant straight to global memory. The pattern this spec was most worried
about never reaches the IR.

`lane_uniform.hip` stores a kernel argument instead, which is uniform by
definition, and reads at a lane-varying index so the write cannot be
forwarded. That one keeps its LDS, and **P0-6 passes it**: the stored value
goes through `sitofp`, which the slicer cannot translate and which is still
a plain function of its operand, so every lane provably stores one thing.

```
python3 rkv.py check --case examples/lane-conflict/lane_uniform.case.json
```

```
verdict  : PASS
  p0_4  PASS      P0-4 LDS accesses are ordered by a barrier
  p0_6  PASS      P0-6 no two lanes write one LDS byte at one instruction
```

## A conflict that is a fault

`lane_int.hip` is `lane_conflict.hip` with an integer array, so the stored
value is `t` itself and the slicer translates it. P0-6 then compares two
lanes instead of reasoning about their dependence, and reports a fault with
both values:

```
python3 rkv.py check --case examples/lane-conflict/lane_int.case.json
```

```
verdict  : FAIL
  p0_6  FAIL      P0-6 no two lanes write one LDS byte at one instruction
        - counterexample: laneDiffers wg=(0,0,0) site=lane_int.hip:10#0
          wi=(1,0,0) other=item0 epoch=0 lds=2 byte=0
          stores 1 where item0 stored 0
```

Work item 1 stores 1 to the byte where work item 0 stored 0, at the same
instruction, in the same wavefront. The hardware fixes no order between
them, so the byte's contents are unspecified. `lane_same.hip` is the same
kernel storing the argument `n` instead, and it passes: the values are
compared and found equal.

What counts as proof is narrow on purpose. The walk goes through
conversions and stops at anything else. Arithmetic is left out: `fadd` is a
function of its operands under the default floating-point environment, and
nothing here has checked these kernels are compiled under one.

## Why dependence is not enough

Reading a lane id is not the same as writing a different value.
`lane_fold.hip` is the proof: `t / 1000` reads the lane id and is 0 for
every lane of a 64-lane wavefront. Judging it on its dependence would call
a correct kernel a fault.

```
python3 rkv.py check --case examples/lane-conflict/lane_fold.case.json
```

```
  p0_6  PASS      P0-6 no two lanes write one LDS byte at one instruction
```

It passes because the values are compared, not their dependence. The
compiler folds the division to `icmp samesign ugt i32 %3, 999` plus a
`zext`, both of which the slicer translates, so P0-6 evaluates the store for
each lane and finds the results equal.

Dependence is the fallback for when the value cannot be translated, and it
can only ever grant a PASS. `lane_conflict.hip` stores a float and reads a
lane id, so neither answer is available and it stays UNDECIDED.

## Why it is opt-in

P0-4 means "no race between wavefronts", and people rely on that reading.
Folding this check into P0-4 would turn a correct broadcasting kernel into
UNDECIDED and take meaning away from a verdict that already works. A case
file asks for `p0_6` when it wants it.

## Regenerating

    hipcc --cuda-device-only -O2 -gline-tables-only \
        --offload-arch=gfx906 -S -emit-llvm lane_conflict.hip \
        -o lane_conflict.gfx906.ll
