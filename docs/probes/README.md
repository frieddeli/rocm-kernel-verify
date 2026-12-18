# Probes

A probe answers one question about whether a feature is worth building. It
is not part of the tool, nothing imports it, and the suite does not run it.
It is kept because the answer is evidence, and because a later reader should
be able to repeat it rather than take this repository's word for it.

## `range_probe.py`

**Question.** Roadmap item 1 asks for a verdict over a range of launches
rather than the ones a case file names. Interval analysis over the KIR is
the obvious way to get one: it needs no per-kernel reasoning and answers the
whole range in a single pass. Would it bound a real kernel's addresses?

**Answer.** It bounds most of them, and it is still unusable, because on the
split-K kernel it is wrong in the one direction this tool must never be
wrong in.

```
python3 rkv.py extract --case examples/splitk/case.json -o /tmp/k.json
python3 docs/probes/range_probe.py /tmp/k.json \
    --grid 2,2,2 --block 256,1,1 \
    --arg M=128 --arg N=128 --arg K=256 \
    --arg ldd=128 --arg kt_per=4 --arg dst_z_stride=16384
```

```
18 store/load sites, 16 bounded
unbounded: [(18, 'load'), (19, 'load')]
highest offset reached, store width included: 131840
   site 0 (store): param 2 offset (0, 130288) bytes 4
   ...
   site 15 (store): param 2 offset (1548, 131836) bytes 4
```

The `dst` buffer is 131072 bytes. The kernel's own highest byte is 130292,
which the tool's exact check confirms by evaluating the launch. The analysis
concludes 131840, which is 768 bytes past the end.

**Why.** The sixteen stores are a 4x4 tile: each thread writes at its own
base offset plus 0 to 1548 bytes. Intervals add the largest base to the
largest tile offset, and no thread attains both — a thread near the top of
its base range is by construction near the bottom of its tile. Intervals are
non-relational, so that correlation is exactly what they drop.

So the probe confirms the roadmap entry rather than overturning it, and now
with a number: a whole-range spec needs a domain that keeps the relationship
between a base and an offset, such as octagons or polyhedra, or the
per-kernel symbolic argument the entry started with.

A sweep of the grid shows the shape of the answer, with the same
over-approximation at each size:

| Grid | Highest offset intervals give |
|---|---|
| (1,1,1) | 31728 |
| (2,2,2) | 130288 |
| (3,3,3) | 228848 |

**What it cost to trust.** Three readings of this probe were wrong before
one was right.

1. Every site unbounded. The scalar arguments had no declared range, and the
   split-K addresses depend on `ldd` and `dst_z_stride`, not only on the
   launch.
2. Offsets of 8.4 MB. The probe read `bx` as the block dimension. In the KIR
   `bx`/`by`/`bz` are the **workgroup** id and `tx`/`ty`/`tz` the work-item
   id, and there is no block-dimension symbol at all.
3. A single site matching a hand computation, read as the analysis being
   tight. It was tight for that site. Site 15 is the one that matters, and
   printing only the first four sites hid it.

The first two readings would have supported abandoning the feature, and the
third would have supported building it. Comparing against a figure computed
by hand, and then against every site rather than the first, is what settled
it.

**Also still missing**, beyond the relational problem: the two loop-carried
matrix loads do not bound at all, and a probe written in Python proves
nothing the Lean kernel has checked. Every transfer function would need its
soundness argued there.
