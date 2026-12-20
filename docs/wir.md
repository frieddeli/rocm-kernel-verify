# WIR, the wait-counter contract

WIR is what `frontend/isa.py` hands to the Lean layer for spec P0-5. It is a
second contract, beside [KIR](kir.md), because P0-5 asks a question the LLVM
IR cannot answer.

`wir_version` is `"0.1"`.

## Why a second contract

`s_waitcnt` is inserted by the backend, in the `SIInsertWaitcnts` pass. It
does not exist in the LLVM IR that KIR is built from. So the ISA frontend
reads the assembly the same compiler emits one stage later: the same `hipcc`
command with `-emit-llvm` dropped.

WIR keeps only what a wait-counter question needs. It throws away the
arithmetic, the addresses and the values, all of which KIR keeps and this
spec does not look at. It keeps control flow whole, because the answer
depends on every path into a use.

## Shape

```json
{
  "wir_version": "0.1",
  "kernel": "splitk_kernel",
  "source_file": "splitk.hip",
  "nregs": 82,
  "regs": ["s0", "s4", "v0", "..."],
  "entry": 0,
  "blocks": [
    {
      "label": ".LBB0_3",
      "steps": [ ... ],
      "succs": [4, 5],
      "preds": [2]
    }
  ],
  "sites": ["splitk.hip:53#0", "isa:118#0"],
  "n_mem": 90,
  "n_wait": 49,
  "refusals": []
}
```

Registers are physical and whole. `v[8:11]` becomes four entries, because a
wait covers each of them separately. `vcc`, `exec` and `m0` are left out: no
memory operation writes them, so none can ever hold a pending load.

## Steps

Each step is one instruction. There are three kinds.

| `k` | Fields | Meaning |
|---|---|---|
| `use` | `uses`, `site` | reads registers, touches no counter |
| `mem` | `counter`, `cls`, `defs`, `uses`, `site` | a memory operation |
| `wait` | `vm`, `lgkm`, `ds`, `km`, `vs`, `site` | a wait; `-1` means the instruction did not name that counter |

`counter` is one of:

| Value | Counter | Targets |
|---|---|---|
| `vm` | `vmcnt`, and `loadcnt` on gfx12 | all |
| `vs` | `vscnt`, and `storecnt` on gfx12 | gfx10 and later |
| `lgkm` | the shared `lgkmcnt` | gfx9, gfx10 |
| `both` | a `flat_*` operation, counting on `vmcnt` and `lgkmcnt` at once | gfx9, gfx10 |
| `dscnt` | `s_wait_dscnt`, LDS alone | gfx12 |
| `kmcnt` | `s_wait_kmcnt`, scalar memory alone | gfx12 |

`cls` is the class within the shared `lgkmcnt`: `ds`, `smem`, `flat`, or
`vmem` where the class is not used. The class matters because `lgkm`
operations of different classes may return out of order, so only
`lgkmcnt(0)` orders them against each other.

On gfx12 there is no class to track. LDS and scalar memory have separate
counters there, and two operations in one counter always retire in order, so
a non-zero wait is exact. That is also why the two cannot be merged: a
`s_wait_dscnt` says nothing about a pending `s_load`, and treating them as
one counter would pass a use that nothing had waited for.

### Why every register is a use

For a `mem` step, `defs` holds the registers the operation will later write,
and `uses` holds the ones it reads now. For a `use` step, `uses` holds
**every** register the instruction names, including the one it writes.

That is deliberate. Overwriting a register that an outstanding load will
later land in loses the write, exactly as reading it early reads the wrong
value. Both need the same wait, so both are treated the same way.

## Site names

A site names the source line the assembler's `.loc` directive gives, as
`file:line#n`, with `n` counting from zero within that line. A location
whose scope is an inlined header belongs to that header, not to the kernel,
so it is dropped rather than printed against the kernel's file. An
instruction with no usable location is named `isa:LINE#n`, where `LINE` is
the line of the `.s` file.

## Refusals

`refusals` is non-empty when the parser could not read something exactly:

- a branch it cannot follow, such as `s_setpc` or `s_call`;
- a branch to a label the file does not hold;
- a register range it cannot read;
- a kernel label the file does not hold;
- an `s_waitcnt` that names no counter;
- an `s_waitcnt` that names `expcnt` and nothing else. Four paths in LLVM
  reach that counter, and a HIP compute kernel takes none of them: a buffer
  or image store, but only when `vmemWriteNeedsExpWaitcnt()` is true, and
  that is `getGeneration() < SEA_ISLANDS`; an export; a GDS operation; and
  `LDSDIR`. A plain `global_store_dword` is a `FLAT` instruction and takes
  the `FLAT` branch, which counts on `vmcnt` or `vscnt`. See
  `docs/specs.md`. The model has no
  counter for it, so the step would wait for nothing and nothing in the WIR
  would tell that from a real wait. A wait that also names `vmcnt` or
  `lgkmcnt` is read for those;
- a gfx12 wait opcode this model does not know.

A non-empty `refusals` makes P0-5 `UNDECIDED`. It never makes it `PASS`.
Each entry carries a `reason` and, where there is one, the `where` line it
came from.

## What the Lean side does with it

`lean/RKV/Wir.lean` holds the counter model: the per-register state, and the
three transitions for issuing an operation, waiting, and merging two paths.
`lean/RKV/Spec/Waitcnt.lean` runs a forward fixpoint over the block graph
and returns the first use no wait covers. See [specs.md](specs.md) for the
model in prose.
