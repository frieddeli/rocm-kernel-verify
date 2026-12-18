# KIR: the contract between the frontend and Lean

KIR is what the frontend hands to the Lean layer. It is JSON. Version `0.1`.

The design rule is simple. KIR holds only what a spec needs, and it holds it
exactly. If the frontend cannot express something exactly, it emits a refusal
instead of an approximation.

## Top level

```json
{
  "kir_version": "0.1",
  "kernel": "splitk_kernel",
  "target": "gfx906",
  "sites": [ ... ],
  "refusals": [ ... ]
}
```

## A store site

One entry per store that the frontend could slice.

```json
{
  "id": "splitk.hip:77#0",
  "src_file": "splitk.hip",
  "src_line": 77,
  "ir_line": 1840,
  "bytes": 4,
  "buffer": "dst",
  "addr": { "k": "bin", "op": "add", "w": 64, "a": {...}, "b": {...} },
  "pred": { "k": "icmp", "op": "slt", "w": 32, "a": {...}, "b": {...} }
}
```

| Field | Meaning |
|---|---|
| `id` | `<source file>:<line>#<n>`, or `ir:<n>` with no line tables. `n` separates several stores written on one source line. |
| `bytes` | width of this store, in bytes |
| `buffer` | the kernel pointer argument the address is based on |
| `addr` | byte offset from the start of that buffer |
| `pred` | an i1 expression; the store runs when it is non-zero |

`addr` and `pred` are closed. Their only free names are the launch symbols and
the kernel arguments.

## A refusal

```json
{
  "id": "splitk.hip:77",
  "src_file": "splitk.hip",
  "src_line": 77,
  "ir_line": 1840,
  "reason": "store is inside a loop",
  "where": "store float %1, ptr addrspace(1) %2, align 4"
}
```

One refusal anywhere in the spec's buffer makes the whole case `UNDECIDED`.
A refusal is never downgraded to a warning.

## Expressions

Every node has a kind `k`. Every node that produces a value has a width `w`
in bits. A value of width `w` is the unsigned `w`-bit number. Signed
operations sign-extend first. Every operation wraps at `w` bits, exactly as
the hardware does.

| `k` | Fields | Meaning |
|---|---|---|
| `const` | `w`, `v` | literal; `v` is the unsigned value |
| `sym` | `name`, `w` | `bx`, `by`, `bz` (workgroup id) or `tx`, `ty`, `tz` (work-item id) |
| `arg` | `name`, `w` | a kernel argument, replaced by its case-file value before Lean sees it |
| `bin` | `op`, `w`, `a`, `b` | see the table below |
| `cast` | `op`, `frm`, `w`, `a` | `zext`, `sext` or `trunc` |
| `icmp` | `op`, `w`, `a`, `b` | yields i1; `eq ne slt sle sgt sge ult ule ugt uge` |
| `select` | `w`, `c`, `a`, `b` | `c` non-zero picks `a` |
| `not1` | `a` | i1 negation |
| `and1` | `a`, `b` | i1 conjunction |
| `or1` | `a`, `b` | i1 disjunction |

`bin` operations: `add sub mul shl lshr ashr and or xor udiv sdiv urem srem
smin smax umin umax`.

Division and remainder by zero yield zero. LLVM calls that undefined
behaviour, so a kernel that relies on it is outside what this tool models.

## Why there is no instruction list

LKV's KIR carries roles, basic blocks and events, because its specs reason
about barrier protocols and trip counts. P0-3 needs only the address and the
condition of each store. Slicing to expressions keeps the Lean evaluator
small and keeps `native_decide` fast.

Specs that need control flow, such as P0-2, will need blocks and events in
KIR. That will be version `0.2`, and it will be additive.
