# A shared buffer, two streams, and nothing between them

P0-14 asks whether a graph's nodes are ordered by its edges. A graph is
not the only thing that orders work, and the README used to say so as a
stated limit:

> **Ordering outside a graph.** Stream order and events order launches
> too. P0-14 reads a graph, so two kernels ordered only by a stream are
> not decided.

P0-16 closes it. Four mechanisms order work outside a graph:

1. two operations on one stream run one after the other;
2. an event recorded in one stream and waited on in another orders them;
3. the null stream synchronises with every blocking stream;
4. `hipStreamSynchronize` and `hipDeviceSynchronize` block the host, so
   everything issued afterwards follows everything issued before.

The spec builds the same dependency graph P0-14 already decides, from
those four instead of a graph's edges. The claim and the decision
procedure do not change; `lean/RKV/Spec/Stream.lean` proves the
construction carries each one.

## The null stream is the part worth stating

By default the null stream waits for every blocking stream, and every
blocking stream waits for it. That **adds** ordering. A model that ignored
it would call two operations unordered when the runtime does order them --
a false alarm, not a wrong pass, but still wrong. `null_waits_for_blocking`
is the theorem that says this model does not ignore it.

A stream this capture never saw created is read as **blocking**, which is
the safe direction: a blocking stream carries more ordering, so reading it
that way can never turn a real fault into a pass.
`blocking_keeps_the_edge` states it.

## The two traces are from a real run

Both come from `host/test/stream/stream_exercise.hip` on a gfx906 card
under ROCm 7.14, with real stream handles, a real event handle, and real
device pointers.

`real_stream_ok.jsonl` exercises three of the four mechanisms, each on its
own pair of buffers so the only conflicting pairs are inside a case:

| Case | What orders the pair |
|---|---|
| memset on `s1`, event recorded on `s1`, waited on `s2`, copy on `s2` | an event |
| memset on `s1`, copy on `s1` | stream order |
| memset on `s1`, `hipStreamSynchronize(s1)`, copy on `s2` | a host-side synchronise |

    $ python3 rkv.py streams --trace examples/stream-order/real_stream_ok.jsonl
    PASS: P0-16 operations are ordered by streams and events
      10 operations on 2 stream(s), 3 event(s): every conflicting pair is ordered.

`real_stream_bug.jsonl` drops everything between the two:

    hipMemsetAsync(a, 0, N, s1);
    hipMemcpyAsync(b, a, N, hipMemcpyDeviceToDevice, s2);

    $ python3 rkv.py streams --trace examples/stream-order/real_stream_bug.jsonl
    FAIL: P0-16 operations are ordered by streams and events
      counterexample: unordered writer=0 reader=1 byte=126734309548032
        (neither waits for the other)
      writer: hipMemsetAsync on stream 1
      reader: hipMemcpyAsync on stream 2
      Stream order, an event, the null stream and a host-side
      synchronise all order work. None of them orders this pair.

The two `hipStreamSynchronize` calls at the end of that run do not help,
and the spec is right not to count them: both come after both operations,
so neither can order the pair.

## What is still refused

A kernel launch. The trace carries its stream, so P0-16 knows what orders
it, but not what it touches -- and a pair cannot be judged without both
footprints. P0-14 refuses a kernel node for the same reason. Joining
P0-1's footprints to either spec's ordering would close it, and that is
the one limit of this pair that remains.

## Reproduce

    python3 rkv.py streams --trace examples/stream-order/real_stream_ok.jsonl
    python3 rkv.py streams --trace examples/stream-order/real_stream_bug.jsonl
