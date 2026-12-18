# splitk-gfx12 — the same kernel on RDNA4

This is `examples/splitk`'s kernel compiled for **gfx1200**, so P0-5 is
checked on a third wait-counter scheme.

## Why a third target

RDNA4 does not rename the counters; it splits them.

| gfx9 | gfx10, gfx11 | gfx12 |
|---|---|---|
| `vmcnt` (loads and stores) | `vmcnt` (loads) | `s_wait_loadcnt` |
| | `vscnt` (stores) | `s_wait_storecnt` |
| `lgkmcnt` (LDS **and** scalar) | `lgkmcnt` (LDS and scalar) | `s_wait_dscnt` (LDS) |
| | | `s_wait_kmcnt` (scalar) |

The split is the part that matters. On gfx9 one `s_waitcnt lgkmcnt(0)`
covered an LDS read and a scalar load together. On gfx12 they sit in
separate queues, so `s_wait_dscnt 0x0` says nothing at all about a pending
`s_load`. A model that carried the old shared counter forward would report
a use as covered when nothing had waited for it.

Counts are written in hex here: this kernel's waits run from
`s_wait_dscnt 0x0` to `s_wait_dscnt 0xc`.

## What this example checks

```bash
python3 rkv.py check --case examples/splitk-gfx12/case.json
```

PASS, on 1634 lines of real compiler output with 92 memory operations
across all four counters.

A PASS on its own proves nothing, so the suite also breaks the wait that
stands between 17 `ds_load_b128` operations and their first use, three
ways:

| Change | Result |
|---|---|
| delete `s_wait_dscnt 0xc` | FAIL, `reg=v82 waiting on dscnt` |
| weaken it to `0xd` | FAIL, same register |
| swap it for `s_wait_kmcnt 0x0` | FAIL, same register |

The third is the one that could not be caught before. Swapping an LDS wait
for a scalar one is invisible to a model with a single shared counter,
because on gfx9 either spelling covered both.

## What is refused

A `flat_*` operation on gfx12 reaches two counters, and no kernel compiled
here emits one, so there is nothing to validate a model against. It is
refused rather than guessed.

A gfx9 file relabelled `gfx1200` is also refused: `s_waitcnt` is not a gfx12
opcode, and reading it as one would be a guess about what it covers.

## Regenerating

    hipcc --cuda-device-only -O2 -gline-tables-only \
        --offload-arch=gfx1200 -S splitk.hip -o splitk.gfx1200.s
