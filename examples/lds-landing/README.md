# A barrier where a counter wait belongs

The parent project's bug taxonomy lists **P1-2, "async store sources reuse
ordered"**, as implemented: a write of the memory an asynchronous operation
reads must follow a wait that completed it. Its P1 list names the other
direction too, *"the data-ready side of loads"*. Neither depends on a tensor
descriptor. Both are about an asynchronous memory operation whose
completion a counter tracks.

AMD has one, and it is not obscure.

## `buffer_load_dword ... lds`

A direct-to-LDS load writes LDS without passing through a register. It was
measured to assemble on gfx906, gfx90a, gfx942, gfx950 and gfx1030, and
gfx942 and gfx950 also take `global_load_lds_dword`. gfx11 and gfx12 do not
take the `lds` form at all.

It is tracked by **`vmcnt`**. That is the whole trap:

> `s_barrier` orders LDS instructions against each other. A direct-to-LDS
> load is not an LDS instruction -- it is a vector-memory instruction that
> happens to write LDS. A barrier does not wait for it.

So a kernel can synchronise every work item in the group and still read
data that has not arrived. `barrier_does_not_clear` in
`lean/RKV/Spec/Landing.lean` is the theorem that says so.

This is also why P0-4 cannot catch it. P0-4 orders LDS accesses by
barriers, and here the barrier is real, reached by every work item, and
irrelevant.

## The two fixtures differ by one line

    $ diff landing_ok.s landing_bug.s
    <       s_waitcnt vmcnt(0)
    >       s_barrier

Both were assembled with `llvm-mc -triple=amdgcn-amd-amdhsa -mcpu=gfx906`
and disassembled back, so every encoding is real:

    buffer_load_dword v0, s[0:3], 0 offen lds   // E0511000 80000000
    s_waitcnt vmcnt(0)                          // BF8C0F70
    ds_read_b32 v1, v0                          // D86C0000 01000000

| Fixture | Between the load and the read | P0-15 |
|---|---|---|
| `landing_ok` | `s_waitcnt vmcnt(0)` | **PASS** |
| `landing_bug` | `s_barrier` | **FAIL** |

    $ python3 rkv.py landing --isa examples/lds-landing/landing_bug.s \
          --kernel landing_bug
    FAIL: P0-15 a direct-to-LDS load has landed before its data is touched
      counterexample: readTooSoon site=landing.hip:6 byte=0
        (a direct-to-LDS load had not landed; wait on vmcnt first)
      The kernel has 1 barrier(s), and none of them helps: `s_barrier`
      orders LDS instructions against each other, while a direct-to-LDS load
      is a vector-memory instruction tracked by vmcnt.

## Why `m0` is set in both fixtures

A direct-to-LDS load writes LDS at the address in `m0`. Both fixtures set
it with an immediate, so the landing's bytes can be read exactly, and the
read's address comes from a `v_mov_b32` of an immediate for the same
reason.

That is not decoration. **A landing whose `m0` this frontend cannot read is
refused**, because tracking it in general needs a value analysis the ISA
frontend does not have. Guessing the offset would be the one thing this
tool must never do: a landing assumed to target bytes it does not would
pass a kernel that is wrong.

## What the spec reports

| Finding | Meaning |
|---|---|
| `readTooSoon site byte` | LDS was read before the load filling it had landed |
| `clobbered site byte` | LDS was written while a landing was still going to write it, so which value survives is unspecified |

`lBump_keeps_pending` states the other half of the counter discipline:
issuing more memory operations moves an outstanding count further back in
the queue and never clears it. Only a wait clears anything.

## Reproduce

    python3 rkv.py landing --isa examples/lds-landing/landing_ok.s \
        --kernel landing_ok
    python3 rkv.py landing --isa examples/lds-landing/landing_bug.s \
        --kernel landing_bug
