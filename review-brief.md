# Review: hosted-swift

You review hosted-swift and change nothing: no edit, no commit, no push.  You
did not write it, and its author's reasoning is not evidence; the tree is.

- Worktree: /Users/jan/src/ica-roadmap-public-hosted-swift, branch hosted-swift at d145b6225a3dc20d72b50fa9a519519cf0053b99
- The change: `git diff main...d145b6225a3dc20d72b50fa9a519519cf0053b99`
- The author's journal and report: /Users/jan/src/ica-roadmap-public/.git/items/hosted-swift

## Diff summary

```text
roadmap/register.md       |  1 +
 roadmap/register/SR-34.md | 18 ++++++++++++++++++
 2 files changed, 19 insertions(+)
```

## What was asked


Restore the hosted Swift build at GDTWire.swift and ThinwireEngine.swift seen in GitHub Actions 50057639587 and base 50052792501. Preserve behavior, cover changes, verify hosted compiler where possible and file any remaining defect. Coordinate the gate with manager.

## What to judge

1. Does the change do what the item asks, and is its exit evidence real:
   do the tests named exist, and do they test the claim?
2. Is it correct: read the changed code for defects, the changed prose
   against what it describes.
3. What did the author not run or not say?  Run what you need to check a
   claim, and say what you ran and its scope.
4. Does it keep the project's rules: AGENTS.md, the decisions it touches,
   docs/process.md's closing checklist?

## How it ends

Write your findings to a file, most serious first, each with the file and
line, what is wrong and how you know.  Then record the verdict, which is
the whole of your authority here:

    python3 scripts/item.py review hosted-swift --commit d145b6225a3d --by YOU --pass --findings FILE
    python3 scripts/item.py review hosted-swift --commit d145b6225a3d --by YOU --fail --findings FILE

The findings file may be anywhere; the tool keeps a copy with the item.
The commit named is the one you were briefed on: if the branch has moved
since, the tool refuses the verdict and you review the new head.
Pass only a change you would promote as it stands.  A finding that need
not hold up the promotion is still written down.
