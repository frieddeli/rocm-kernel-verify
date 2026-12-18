# waitcnt-bug: a wait that is one short

This is the kernel from `examples/barrier`, unchanged. The HIP source and
the LLVM IR in this directory are byte for byte the same as the correct
example. One line of the **assembly** differs:

```diff
  ds_read_b32 v1, v0
  s_add_i32 s0, s0, -1
  s_cmp_eq_u32 s0, 0
- s_waitcnt lgkmcnt(0)
+ s_waitcnt lgkmcnt(1)
  v_add_f32_e32 v1, 1.0, v1
```

`ds_read_b32` starts a read into `v1`. `lgkmcnt(0)` waits for it to land.
`lgkmcnt(1)` allows one LDS operation to still be outstanding, and the read
into `v1` is that one operation. So `v_add_f32_e32` reads `v1` before the
value arrives. The kernel reads whatever was in the register before. There
is no fault, no hang and no error code.

## What the tool says

```
$ python3 rkv.py check --case examples/waitcnt-bug/case.json
verdict  : FAIL
  p0_3  PASS      P0-3 output coverage exactly once
  p0_1  PASS      P0-1 global accesses in bounds
  p0_2  PASS      P0-2 barriers agree across a workgroup
  p0_4  PASS      P0-4 LDS accesses are ordered by a barrier
  p0_5  FAIL      P0-5 every use is covered by an s_waitcnt
        - counterexample: uncoveredUse site=barrier_ok.hip:15#2 reg=v1
          waiting on lgkmcnt
```

Four specs pass. They read the LLVM IR, and the LLVM IR is correct. The
fifth reads the assembly, and finds the bug. This is the whole reason P0-5
reads a different file: the backend inserts `s_waitcnt`, so at IR level
there is nothing to be wrong.

## Why the assembly is hand-edited

No compiler emits this. `SIInsertWaitcnts` gets wait counts right, and a
bug there would be a bug in LLVM. The hazard is real in three places:

- hand-written assembly;
- inline `asm` in HIP, where the programmer owns the wait;
- a compiler or a backend patch under test.

The third is the honest use. If you change the backend, or write the waits
yourself, this spec checks the result. Editing the assembly by hand is how
the example shows a failure without shipping a broken compiler.

`rkv.py` does not care where the assembly came from. Point the case file's
`isa` field at any `.s` file for the kernel it names.
