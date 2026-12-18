# KIR: the contract between the frontend and Lean

KIR is what the frontend hands to the Lean layer. It is JSON. Version `0.2`.

KIR is the kernel's **integer and control skeleton**: every instruction that
feeds a global store address, a store predicate or a branch condition. The
frontend drops everything else, because nothing else can move an address.

Control flow is kept whole. Loops stay loops. The Lean interpreter runs them,
so a loop-carried address needs no closed form.

The design rule is simple. If the frontend cannot express something exactly,
it emits a refusal instead of an approximation.

## Top level

```json
{
  "kir_version": "0.2",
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
| `sites` | the name of each store site, used in findings |
| `refusals` | non-empty means the kernel was not sliced; the verdict is UNDECIDED |

## Parameters

```json
{ "index": 2, "name": "dst", "reg": 2, "is_ptr": true }
```

`index` is the position in the kernel signature. `reg` is the register the
interpreter preloads. A pointer parameter is preloaded as a pointer into
buffer `index`, at offset zero. A non-pointer parameter is preloaded with the
value from the case file.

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
| `store` | `site`, `ptr`, `bytes` | records one store event |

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

## Refusals

```json
{ "reason": "an address or a condition depends on a memory load",
  "where": "%6 = load i32, ptr addrspace(1) %5, align 4" }
```

One refusal makes the whole case `UNDECIDED`. A refusal is never downgraded
to a warning.

## Changes from version 0.1

Version 0.1 sliced each store to a closed address expression and a path
predicate computed from control dependences. That could not express a
loop-carried address, so it refused every store inside a loop and every
`phi`-dependent address.

Version 0.2 emits blocks and lets Lean interpret them. Loops, phis and
arbitrary control flow now work. The refusal list shrank to loads,
multi-index `getelementptr`, `switch` and unmodelled instructions.
