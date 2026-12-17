# Review: hosted-tests

You review hosted-tests and change nothing: no edit, no commit, no push.  You
did not write it, and its author's reasoning is not evidence; the tree is.

- Worktree: /Users/jan/src/ica-roadmap-public-hosted-tests, branch hosted-tests at d1a3c6f7589dbd466305b6dfe580438b800a8f3c
- The change: `git diff main...d1a3c6f7589dbd466305b6dfe580438b800a8f3c`
- The author's journal and report: /Users/jan/src/ica-roadmap-public/.git/items/hosted-tests

## Diff summary

```text
Tests/ICAKitTests/CDMTests.swift | 6 ++++--
 1 file changed, 4 insertions(+), 2 deletions(-)
```

## What was asked


Restore hosted Swift test compilation after Actions 50059934858. Resolve CDMTests.swift:232 #expect type-check timeout and any further demonstrated hosted test failures without weakening assertions or disabling checks. Test locally and verify reviewed branch in GitHub Actions. No production behavior changes.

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

    python3 scripts/item.py review hosted-tests --commit d1a3c6f7589d --by YOU --pass --findings FILE
    python3 scripts/item.py review hosted-tests --commit d1a3c6f7589d --by YOU --fail --findings FILE

The findings file may be anywhere; the tool keeps a copy with the item.
The commit named is the one you were briefed on: if the branch has moved
since, the tool refuses the verdict and you review the new head.
Pass only a change you would promote as it stands.  A finding that need
not hold up the promotion is still written down.
