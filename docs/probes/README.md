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

**Why.** The probe was path-insensitive. `splitk.hip` guards its edge stores:

```c
const int r = row0 + i0 + m;
const int c = col0 + j0 + n;
if (r < M && c < N) {
```

Ignoring that branch reads every store as if the kernel never checked its
indices. Respect it, with `--guards`, and the same analysis gives:

```
18 store/load sites, 16 bounded
unbounded: [(18, 'load'), (19, 'load')]
highest offset reached, store width included: 131072
```

131072 of a 131072-byte buffer: the stores are **proved in bounds**, and the
4x4 tile comes out cleanly, each row 512 bytes apart and each column 4.

```
   site 0  (store): param 2 offset (0, 129532)    bytes 4
   site 4  (store): param 2 offset (512, 130044)  bytes 4
   site 8  (store): param 2 offset (1024, 130556) bytes 4
   site 12 (store): param 2 offset (1536, 131068) bytes 4
```

It is still an over-approximation, which is what keeps it sound: the kernel
really reaches 130292, and the analysis concludes 131068 plus a 4-byte
store. The 780-byte gap is slack inside the buffer rather than outside it.

**So intervals were never the problem.** The roadmap entry said a
whole-range verdict needs a per-kernel symbolic argument, and the first
reading of this probe was published as a non-relational limit. Neither is
right. An interval analysis that respects a branch bounds this kernel.

**What made the difference** is where the refinement goes. The first attempt
decomposed the guard correctly — `r < M && c < N` does not survive
compilation as a comparison, it becomes a `sel` chain feeding one branch —
and then narrowed the single environment the probe shared across all blocks.
That is unsound and it showed: sixteen bounded stores became one. The
working version keeps an environment per block, refines on the **edge** out
of a branch, and joins at merge points. A fact then holds only where it
holds. No dominance computation is needed, because the join does that work.

**Still missing, and this is the real distance to a verdict.** A probe
written in Python proves nothing the Lean kernel has checked. Every transfer
function would need its soundness argued there, and so would the edge
refinement. That is the whole of the remaining work, and it is now ordinary
work with a known shape rather than a research question. The two
loop-carried matrix loads also do not bound at all.

**The fourth wrong reading**, and the one that cost most. The three above
were about the figures. This one was about what they meant: 131840 was read
as a non-relational limit, argued from the 4x4 tile, and published that way
in a release. It is a guard the probe skipped. Checking the kernel source
took one command and should have come before the explanation rather than
after the release. The reading also happened to be the discouraging one: it
said the feature needed a different abstract domain, when it needed a
branch.
