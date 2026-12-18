# splitk-rdna: the same kernel on a second target

This is `examples/splitk`, compiled for gfx1100 (RDNA3) instead of gfx906
(Vega / CDNA). The HIP source is the same file. Everything else is what the
compiler did with it.

```bash
python3 rkv.py check --case examples/splitk-rdna/case.json
```

All five specs PASS.

## What the target changes

**The LLVM IR does not change.** `splitk.gfx1100.ll` and
`examples/splitk/splitk.gfx906.ll` differ in six lines: the target triple,
the data layout, and the per-compilation `__hip_cuid_*` symbol. None of that
is kernel code. So P0-1, P0-2 and P0-3 read the same program.

**P0-4 changes, because a wavefront is a different size.** RDNA runs 32
lanes to a wavefront, where gfx906 runs 64. This kernel launches 256 work
items, so it has eight wavefronts here and four there. The case file says
`"wave_size": 32`. Getting this wrong matters in one direction: a wave size
that is too large hides races, because the spec treats one wavefront as a
single unit.

**P0-5 changes, because the wait counters are not the same.** On gfx9 a
store counts in `vmcnt`. On gfx10 and gfx11 it counts in a separate
`vscnt`, and `vmcnt` counts loads alone. The instruction that waits on it is
its own opcode, `s_waitcnt_vscnt null, 0x0`.

That difference decides verdicts, so the frontend reads `.amdgcn_target` and
refuses a target it does not model.
`tests/fixtures/store_counter_gfx9.s` and `store_counter_gfx10.s` are the
same instructions under the two headers:

```
global_load_dword  v5, v[0:1], off
global_store_dword v[2:3], v6, off
s_waitcnt vmcnt(1)
v_add_f32_e32      v7, 1.0, v5
```

On gfx9 the store is in `vmcnt` too, so two operations are outstanding and
`vmcnt(1)` retires the older one. The load has landed. **PASS.**

On gfx11 the store is in `vscnt`, so the load is the only thing in `vmcnt`.
`vmcnt(1)` permits one outstanding operation, and that one is the load.
The read is too early. **FAIL.**

Reading an RDNA kernel with the gfx9 model would have returned PASS there.
That is why an unmodelled target is refused rather than guessed at.

## gfx12 is refused

RDNA4 renames and splits the counters again, into `s_wait_loadcnt` and
`s_wait_storecnt`. That scheme is not modelled, so P0-5 on a gfx12 kernel is
`UNDECIDED`. The other four specs are unaffected: they read the IR.
