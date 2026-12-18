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

**Why.** The probe is path-insensitive. `splitk.hip` guards its edge stores:

```c
const int r = row0 + i0 + m;
const int c = col0 + j0 + n;
if (r < M && c < N) {
```

The probe ignores that branch, so it reads every store as if the kernel
never checked its indices. Work the same arithmetic under the guard, with
`r` at most 127 and `c` at most 127, and it gives

```
16384*1*4  +  128*127*4  +  127*4   =  131068
```

plus a 4-byte store: exactly 131072, the buffer. The figure the probe
reports is not the kernel's, and the gap is the guard.

**So this does not confirm the roadmap entry's reason.** The entry said a
whole-range verdict needs a per-kernel symbolic argument. What this probe
actually shows is that an interval reading needs to respect a branch, which
is ordinary and well understood.

It is still more work than it sounds, and the second attempt is why. The
guard does not survive compilation as a comparison: `r < M && c < N` becomes
a `sel` chain feeding one branch, so a predicate must be decomposed before
it says anything. A fact that holds on one block must also not be applied to
another, which means an environment per block rather than the single shared
one this probe uses. A patch that decomposed the `sel` chain correctly but
narrowed one shared environment made the analysis strictly worse: sixteen
bounded stores became one.

A sweep of the grid shows the shape of the answer, with the same guard
ignored at each size:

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

**Also still missing**: the two loop-carried matrix loads do not bound at
all, and a probe written in Python proves nothing the Lean kernel has
checked. Every transfer function would need its soundness argued there, and
so would the dominance reasoning that lets a guard be applied at all.

**The fourth wrong reading.** The three above were about the figures. This
one was about what they meant: the 131840 was read as a non-relational
limit, on the strength of the 4x4 tile structure, and published that way in
a release. It is a guard the probe skips. Checking the kernel source took
one command and should have come before the explanation, not after it.
