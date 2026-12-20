# A float lane write conflict

Two kernels, compiled for gfx906, each with 64 lanes writing **one** LDS
byte at **one** instruction. They differ only in a shift.

| Kernel | Lanes write | P0-6 |
|---|---|---|
| `lane_zero` | `0.0` and `-0.0` | `UNDECIDED` |
| `lane_two` | `0.0` and `2.0` | `FAIL` |

`0.0` and `-0.0` are two bit patterns of one number. Every reader of the
float sees one value, and a reader of the bytes does not, so the byte's
contents are unspecified while the number is not. That is undecided, and
calling it a fault says more than is true.

`0.0` and `2.0` are two numbers. That is a fault, and it stays one.

## Why the store's own type is not enough

The value is built as a bit pattern and bitcast:

```cpp
const unsigned bits = ((unsigned)(t & 1)) << 31;
s[0] = __uint_as_float(bits);
```

The compiler folds the bitcast away. What it emits is an **integer** store
into a buffer declared `float`:

```llvm
@_ZZ16lane_zero_kernelE1s.0 = internal ... addrspace(3) global float undef
  %3 = shl i32 %2, 31
  store i32 %3, ptr addrspace(3) @_ZZ16lane_zero_kernelE1s.0, align 4
  ...
  %4 = load float, ptr addrspace(3) @_ZZ16lane_zero_kernelE1s.0, align 4
```

The store says integer. The buffer, and the load, say float. So P0-6 reads
the **buffer's element type** when a store writes an integer of the same
width: the bytes hold a float whatever the store called it.

That cannot produce a wrong PASS. Reading a site as a float only moves a
fault to undecided, and undecided is not a pass.

`examples/lane-conflict/lane_int` keeps the other side honest: its buffer
is `[64 x i32]`, so its store claims no float width, and its conflict is
still a fault.

Note the compiler also dropped the `& 1`, because a shift left by 31 keeps
bit 0 alone. Lane 0 writes `0.0`, lane 1 writes `-0.0`, and so on.

## Reproducing

```
clang++ -x hip --offload-arch=gfx906 --cuda-device-only \
  -O2 -gline-tables-only -S -emit-llvm -fno-gpu-rdc \
  -o lane_zero.ll lane_zero.hip
```

ROCm 7.2.0. The `.hip` sources are kept beside the `.ll` files.

```
rkv.py check --case examples/lane-float/lane_zero.case.json
rkv.py check --case examples/lane-float/lane_two.case.json
```
