# KIR: the contract between the frontend and Lean

KIR is what the frontend hands to the Lean layer. It is JSON. Version `0.3`.

KIR is the kernel's **integer and control skeleton**: every instruction that
feeds the address of a global store, a global load or an LDS access, a store
predicate, or a branch condition. The frontend drops everything else, because
nothing else can move an address. Barriers are kept, because the specs about
ordering need them.

Control flow is kept whole. Loops stay loops. The Lean interpreter runs them,
so a loop-carried address needs no closed form.

The design rule is simple. If the frontend cannot express something exactly,
it emits a refusal instead of an approximation.

## Top level

```json
{
  "kir_version": "0.3",
  "kernel": "splitk_kernel",
  "source_file": "splitk.hip",
  "nregs": 113,
  "entry": 0,
  "params": [ ... ],
  "blocks": [ ... ],
  "sites": ["splitk.hip:77#0", "splitk.hip:77#1"],
  "refusals": []
}
```

| Field | Meaning |
|---|---|
| `nregs` | how many registers the interpreter must allocate |
| `entry` | index of the entry block |
| `params` | the kernel arguments, in declaration order |
| `blocks` | the control-flow graph |
| `sites` | the name of each site, used in findings: stores, loads, barriers and LDS accesses |
| `refusals` | non-empty means the kernel was not sliced; every verdict is UNDECIDED |
| `load_refusals` | a global load address that could not be sliced; P0-1 alone is UNDECIDED |
| `lds_refusals` | an LDS access that could not be sliced; P0-4 alone is UNDECIDED |
| `lds` | the LDS buffers the kernel touches |
| `n_stores`, `n_loads`, `n_barriers`, `n_lds` | how many of each site there are |

A refusal list is graded on purpose. A global load the frontend cannot follow
says nothing about output coverage, because P0-3 never looks at a load, so
that spec still runs. Only the specs that depend on the missing fact go
UNDECIDED.

## LDS buffers

```json
{ "sym": "@_ZZ13splitk_kernelE2As", "reg": 9, "buf": 9, "bytes": 8192 }
```

An LDS (`addrspace(3)`) global becomes a buffer, numbered after the kernel
parameters. `bytes` comes from the IR, because the compiler states the size,
so a case file never has to. `reg` is preloaded with a pointer into `buf` at
offset zero, exactly as a pointer parameter is.

## Parameters

```json
{ "index": 2, "name": "dst", "reg": 2, "is_ptr": true }
```

`index` is the position in the kernel signature. `reg` is the register the
interpreter preloads. A pointer parameter is preloaded as a pointer into
buffer `index`, at offset zero. A non-pointer parameter is preloaded with the
value from the case file.

Buffer numbers follow parameter positions, so a non-pointer parameter still
takes a buffer number, with size zero. LDS buffers come after them all.

## Operands

An operand is a register or an immediate.

```json
{ "r": 7 }      // register 7
{ "i": 128 }    // the unsigned 64-bit immediate 128
```

## Blocks

```json
{
  "phis":  [ { "dst": 9, "arms": [[2, {"i": 0}], [4, {"r": 11}]] } ],
  "steps": [ { "dst": 10, "op": "bin", "kind": "add", "w": 32,
               "a": {"r": 9}, "b": {"i": 1} } ],
  "term":  { "t": "br", "c": {"r": 12}, "then": 1, "else": 3 }
}
```

A phi arm is `[predecessor block index, operand]`. All phis of a block are
evaluated against the predecessor and committed together, so one phi never
reads another's new value.

Terminators: `{"t":"ret"}`, `{"t":"jmp","b":N}`, or
`{"t":"br","c":OPERAND,"then":N,"else":M}`. A zero condition takes `else`.

## Steps

| `op` | Fields | Meaning |
|---|---|---|
| `sym` | `dst`, `sym` | a launch id: `bx`, `by`, `bz`, `tx`, `ty`, `tz` |
| `bin` | `dst`, `kind`, `w`, `a`, `b` | see below |
| `cast` | `dst`, `kind`, `frm`, `w`, `a` | `zext`, `sext` or `trunc` |
| `icmp` | `dst`, `kind`, `w`, `a`, `b` | yields i1 |
| `sel` | `dst`, `c`, `a`, `b` | `c` non-zero picks `a` |
| `gep` | `dst`, `base`, `idx`, `idxw`, `scale`, `off` | `base + idx*scale + off` |
| `store` | `site`, `ptr`, `bytes` | records one global store |
| `load` | `site`, `ptr`, `bytes` | records one global load |
| `ldsStore` | `site`, `ptr`, `bytes`, `value` | records one LDS store |
| `ldsLoad` | `site`, `ptr`, `bytes` | records one LDS load |
| `barrier` | `site` | records one `s_barrier` |

`value` is the stored value, and it is the one optional field in the
contract. The frontend fills it in when it can translate the value and
leaves it out when it cannot, which keeps a float store from costing a
kernel its other verdicts. Only P0-6 reads it, to compare two lanes of one
wavefront that write the same byte; an absent value reads as unknown, never
as a guess.

`bin` kinds: `add sub mul shl lshr ashr and or xor udiv sdiv urem srem
smin smax umin umax`.

`icmp` kinds: `eq ne slt sle sgt sge ult ule ugt uge`.

`gep` reads `idx` as a signed `idxw`-bit value, so a 32-bit index
sign-extends before it scales, exactly as LLVM does.

## Values and widths

A value of width `w` is the unsigned `w`-bit number, held in a 64-bit word.
Every operation masks its result back to `w` bits, so wrap is modelled.
Signed operations sign-extend to 64 bits first.

A value is either a plain integer or a pointer into one buffer. The
interpreter refuses to do arithmetic on a pointer, other than through `gep`,
and refuses to store through an integer. Both are reported as findings, not as
silent results.

Division and remainder by zero yield zero. LLVM calls that undefined
behaviour, so a kernel that relies on it is outside what this tool models.

## Site names

A site name points at the instruction a finding is about.

| Form | Meaning |
|---|---|
| `splitk.hip:77#0` | source line 77; `#0` tells apart several sites on one line |
| `splitk.hip:53~ir536#0` | at or after source line 53; the exact IR line is 536 |
| `ir:536S` | no source line at all; IR line 536. `S` is a store, `L` a load, `B` a barrier |

The `~` form exists because at -O2 the compiler drops the line table on about
half the LDS accesses, and because a line inlined from a ROCm header belongs
to that header and is dropped on purpose rather than printed against the
kernel's own file. The IR line is always carried, so the exact instruction is
never lost.

## Refusals

```json
{ "reason": "an address or a condition depends on a memory load",
  "where": "%6 = load i32, ptr addrspace(1) %5, align 4" }
```

One refusal makes the whole case `UNDECIDED`. A refusal is never downgraded
to a warning.

## Changes from version 0.2

Version 0.2 carried global stores and loads. Version 0.3 adds barriers and
LDS, which the ordering specs need:

- new step kinds `load`, `ldsStore`, `ldsLoad` and `barrier`;
- an `lds` list, naming each LDS buffer, its register and its size;
- graded refusals: `load_refusals` and `lds_refusals` block one spec each,
  while `refusals` still blocks them all;
- `sites` now names barriers and LDS accesses too, not only stores.

Every addition is additive. A reader of 0.2 that ignores the new fields still
reads a 0.3 document correctly, except that it would miss sites it does not
know about.

## Changes from version 0.1

Version 0.1 sliced each store to a closed address expression and a path
predicate computed from control dependences. That could not express a
loop-carried address, so it refused every store inside a loop and every
`phi`-dependent address.

Version 0.2 emits blocks and lets Lean interpret them. Loops, phis and
arbitrary control flow now work. The refusal list shrank to loads,
multi-index `getelementptr`, `switch` and unmodelled instructions.
