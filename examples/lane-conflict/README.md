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

## Why UNDECIDED and not FAIL

Every lane writing the **same** value to one address is a legal broadcast.
Telling that from a real conflict needs the value written, and the KIR
carries none: `ldsStore` has a site, a pointer and a width, and no value
operand.

So P0-6 reports where the conflict is and says plainly that it cannot
decide. A FAIL here would blame kernels that are correct; a PASS would hide
ones that are not.

## Why it is opt-in

P0-4 means "no race between wavefronts", and people rely on that reading.
Folding this check into P0-4 would turn a correct broadcasting kernel into
UNDECIDED and take meaning away from a verdict that already works. A case
file asks for `p0_6` when it wants it.

## Regenerating

    hipcc --cuda-device-only -O2 -gline-tables-only \
        --offload-arch=gfx906 -S -emit-llvm lane_conflict.hip \
        -o lane_conflict.gfx906.ll
