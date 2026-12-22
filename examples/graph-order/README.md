# A graph node that reads what another writes, with no edge between them

CUTLASS issue [#2760][e13], fixed by [#2719][fix], is the row of the parent
project's evidence table that neither project decided. SM90 array and
grouped GEMMs never called `wait_on_dependent_grids()`, so under
programmatic dependent launch they could read their inputs before the
previous kernel's writes were visible. Rare wrong results.

[e13]: https://github.com/NVIDIA/cutlass/issues/2760
[fix]: https://github.com/NVIDIA/cutlass/pull/2719

ROCm has no programmatic dependent launch, so there is no call to leave
out. Ordering between launches comes from stream order, from an event, or
-- in a graph -- from an edge. A node that reads a buffer another node
writes, with no path between them, is the same defect in the form this
hardware has.

## Three graphs from one real run

`order.jsonl` is the trace of `order_exercise.hip` run on gfx906 under
ROCm 7.14, with the capture library preloaded. It builds three graphs that
each hold two nodes: a memset that fills buffer `a`, and a 1D copy that
reads `a` and writes `b`.

| Graph | How the edge was made | P0-14 |
|---|---|---|
| 1 | the copy declares the memset as a dependency | **PASS** |
| 2 | no dependency at all | **FAIL** |
| 3 | `hipGraphAddDependencies` after both nodes exist | **PASS** |

    $ python3 rkv.py order --trace examples/graph-order/order.jsonl
    PASS: graph 1 of 3: every conflicting pair is ordered
      2 node(s), 1 edge(s), and the runtime agrees on the count.
    FAIL: graph 2 of 3: unordered writer=0 reader=1 byte=138391807066112
      writer: hipGraphAddMemsetNode
      reader: hipGraphAddMemcpyNode1D
    PASS: graph 3 of 3: every conflicting pair is ordered

## Graph 3 is the one that matters

Graph 3 is ordered, and nothing in the add-node calls says so: both nodes
were added with a null dependency array, and the edge was created
afterwards by `hipGraphAddDependencies`. Before that entry point was
interposed, graph 3 looked exactly like graph 2 and would have been
reported **FAIL**. A correct graph read as broken.

That is why the capture now hooks `hipGraphAddDependencies`, and why
`hipGraphRemoveDependencies` is hooked too: an edge removed after it was
recorded makes every earlier record of it stale, so the graph is refused.

## The edge census is what makes a verdict possible

Hooking one more entry point does not prove the records are complete.
Stream capture builds a graph's edges from stream order and never passes a
dependency array at all, so a fully ordered graph can carry no `deps`
record whatsoever.

So the capture asks the runtime itself, with `hipGraphGetEdges`, and
records the answer beside the node census:

    {"record":"edgecensus","entry":"hipGraphInstantiate",...,"edges":1}

P0-14 refuses any graph whose recorded dependencies do not add up to that
count. In this run all three agree: 1, 0 and 1.

This matters more than the node census does. A node nobody saw makes a
verdict incomplete; an edge nobody saw makes a correct graph look broken.

## What is refused

| Node | Why |
|---|---|
| a kernel node | its footprint needs the kernel's own accesses, which the trace does not carry |
| a host callback | arbitrary host code; nothing says what it touches |
| a child graph | its nodes are not in this graph's records |
| an allocation or free | it produces or retires a pointer rather than touching one |

An empty node and an event node touch no buffer, so their footprint is
known and empty.

## Reproduce

    python3 rkv.py order --trace examples/graph-order/order.jsonl

To capture a fresh trace, build `order_exercise.hip` and the capture
library against the same ROCm, then preload the library. See
[host/README.md](../../host/README.md).
