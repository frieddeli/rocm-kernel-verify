# Releasing

Run the gate. It refuses a tree that is not ready.

```bash
python3 rkv.py release          # the fast suite, the audit, the full suite
python3 rkv.py release --fast   # the fast suite only, for a quick look
```

Then tag what the gate approved:

```bash
git tag -a v<version> -m '<what changed>'
git push origin HEAD && git push origin v<version>
```

## Why the gate exists

Releases went wrong here twice, each in its own way, and both are now
closed by a check rather than by care.

**A step held its own copy of a check.** Five releases shipped red because
a CI step kept a `#eval` of its own, and a signature change went past it.
A step names a suite test now. A drift test fails if one starts holding a
probe again.

**A doc was edited after the last test run.** Version 0.25.0 shipped red
because the README's worked-example count changed after the suite had
passed. The suite checks that count; it simply was not run again.

**A test needed Lean without saying so.** Version 0.27.0 shipped red
because a new test shelled out to a command that runs Lean, and CI runs
the frontend pass before it builds Lean. Locally the build always exists,
so the gate could not have caught it. Now the gate runs the fast suite a
second time in a clean clone, which is exactly CI's starting state.

**Run the suite after the last edit, not before it.** That is the whole
rule, and `rkv.py release` is the rule as a command.

## What the gate checks

1. The tree has no uncommitted changes, because a tag names a commit.
   Pass `--dirty` to check the tree as it stands.
2. The fast suite passes.
3. The fast suite passes again in a clean clone with no `lean/.build`, so
   a test that needs Lean has to say it is skipping rather than report a
   wrong verdict.
4. The axiom audit passes: every hand-written theorem, no axiom beyond
   Lean's own.
5. The full suite passes, Lean included. This takes about half an hour.

## What the gate does not do

It does not tag, push, or write a changelog. It says whether the tree is
ready and stops. Releasing stays a decision, not an automation.
