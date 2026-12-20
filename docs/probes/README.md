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

**So intervals were not the problem here.** The first reading of this probe
was published as a non-relational limit, argued from the tile structure.
That was the wrong explanation of this figure: an interval analysis that
respects a branch bounds this kernel at a concrete launch. Whether intervals
suffice for a whole *range* of launches is a separate question, and the
section below answers it with a measurement rather than an argument.

**What made the difference** is where the refinement goes. The first attempt
decomposed the guard correctly — `r < M && c < N` does not survive
compilation as a comparison, it becomes a `sel` chain feeding one branch —
and then narrowed the single environment the probe shared across all blocks.
That is unsound and it showed: sixteen bounded stores became one. The
working version keeps an environment per block, refines on the **edge** out
of a branch, and joins at merge points. A fact then holds only where it
holds. No dominance computation is needed, because the join does that work.

## The half intervals cannot do

Bounding a concrete launch is not the same as a whole-range verdict, and the
difference is measurable. `fill_ok` guards with `i < n` and `fill_bug` with
`i <= n`, a one-element overrun. At a concrete `n = 64` the analysis
separates them exactly:

| kernel     | guard    | highest byte | buffer |
|------------|----------|--------------|--------|
| `fill_ok`  | `i < n`  | 256          | 256    |
| `fill_bug` | `i <= n` | 260          | 256    |

No slack at all, and the bug is caught. Now ask the same question over a
range of `n`:

```
$ range_probe.py fill_ok.kir.json  --guards --grid 1024,1,1 \
      --block 64,1,1 --arg n=1:100000
highest offset reached, store width included: 262144
$ range_probe.py fill_bug.kir.json --guards --grid 1024,1,1 \
      --block 64,1,1 --arg n=1:100000
highest offset reached, store width included: 262144
```

Identical. The analysis can no longer tell the correct kernel from the
buggy one, and the reason is the heart of the problem: the buffer is `n`
elements, so the bound and the thing it must be compared against move
together. Intervals take `n` at its largest for the guard and leave the
buffer symbolic, which relates nothing to anything. At `n = 1` the buffer is
four bytes and the guard admits one thread; interval reasoning with a range
keeps neither fact.

**So the entry has two halves, and only one is solved.** A concrete launch
is bounded by an interval analysis that respects branches, which this probe
now does. A range of launches needs the offset related to the buffer size
symbolically, which is the relational argument the roadmap entry named
first. That part is untouched.

## Why this is not a `rkv.py` subcommand

The concrete half works well enough to be useful, and it is deliberately not
offered as one. Every verdict this tool prints comes from Lean, and the
refusal discipline is the reason anyone should trust the four verdicts at
all. A Python analysis that reports bounds would read as a fifth, and it
would be the one with no proof behind it.

The cost of that is real: a user cannot easily run the off-by-one check that
catches `fill_bug` at 260 against a 256-byte buffer. The alternative cost is
a tool whose output means two different things depending on which part
produced it, and that is worse. The probe stays a probe until its reasoning
is in Lean, at which point it is a verdict and belongs in the table with the
rest.

**What has since crossed into Lean.** Every transfer function the probe
uses now has its soundness argued in `lean/RKV/Spec/Range.lean`, and so does
the whole chain above them: the step, the block, the phis, the induction
across blocks, and the edge refinement this probe introduced.

`rangeSoundAt` gives each block its own environment and applies a guard on
the edge out of the branch that proves it, which is what this probe does in
Python. A kernel that stays in bounds only because it checks its own index
now gets a verdict.

**The frontend now finds the certificate.** `frontend/range_cert.py`
carries this probe's analysis, and `rkv.py check` can be asked for `p0_7`.
The probe stays as the record of how the reasoning was arrived at and of
the readings it got wrong; the tool is where the verdicts come from.

Split-K now gets an answer here, and the answer is a refusal:

    UNDECIDED  block 4, load: the offset is not bounded, which is what a
               loop-carried address looks like

The two loop-carried matrix loads do not bound at all, in either place.
The tool declines rather than guessing, and says which access it declined
on.

**A fifth wrong reading, caught before it was published.** This entry
said those loads need a relational claim between the counter and the
address, which an interval cannot carry. That was not the obstacle. The
obstacle was in the checker: `checkPhi` read every phi arm in the block's
own environment, whichever edge the arm arrived on, so a counter that
grows could not fit its own claim however the certificate was written.
Version 0.22 gave each edge its own environment, and 0.23 reads the
block's steps again under the edge's refinement. Both of split-K's
loop-carried loads now bound and fit. Intervals were enough; what was
missing was reading them on the right edge, and then reading the steps
again once the edge had been refined.

The reading was caught the same way the fourth one should have been: by
checking the claim against the thing itself. Four frontend changes made
the loads bound, and running the Lean checker on the result showed it
refused them, which located the obstacle in one step.

The fifth reading had one more step in it. "An interval carries no
alignment, so that access reads as UNDECIDED" was true of the domain as
it stood, and it was measured. It was not a limit: an alignment is a
fact a certificate can carry and a checker can verify, and `AlignEnv`
carries it. **P0-7 now proves the whole split-K kernel in bounds.**

The lesson that survives is the method, not the verdict. Each of the
five wrong readings was a claim about what could not be done, and four
of them were settled by measuring the thing itself. The fifth was
settled by building it.

**The fourth wrong reading**, and the one that cost most. The three above
were about the figures. This one was about what they meant: 131840 was read
as a non-relational limit, argued from the 4x4 tile, and published that way
in a release. It is a guard the probe skipped. Checking the kernel source
took one command and should have come before the explanation rather than
after the release. The reading also happened to be the discouraging one: it
said the feature needed a different abstract domain, when it needed a
branch.
