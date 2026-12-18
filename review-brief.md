# Review: mac-acceptance

You review mac-acceptance and change nothing: no edit, no commit, no push.  You
did not write it, and its author's reasoning is not evidence; the tree is.

- Worktree: /Users/jan/src/ica-roadmap-public-mac-acceptance, branch mac-acceptance at e511508809b1c133e4a1d03595f0868b100482fe
- The change: `git diff main...e511508809b1c133e4a1d03595f0868b100482fe`
- The author's journal and report: /Users/jan/src/ica-roadmap-public/.git/items/mac-acceptance

## Diff summary

```text
ROADMAP.md                | 22 +++++++++++++---------
 docs/decisions.md         |  1 +
 docs/decisions/D-86.md    | 17 +++++++++++++++++
 roadmap/questions/Q-62.md | 35 +++++++++++++++++++++++++++++++++++
 4 files changed, 66 insertions(+), 9 deletions(-)
```

## What was asked


Record the maintainer response to Q-62 and revise R2 acceptance accordingly. Keep live Linux direct and Mac gateway mandatory, live Mac direct optional when available, retain synthetic Mac direct coverage. Use supplied question and verbatim answer. No product or completion claims.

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

    python3 scripts/item.py review mac-acceptance --commit e511508809b1 --by YOU --pass --findings FILE
    python3 scripts/item.py review mac-acceptance --commit e511508809b1 --by YOU --fail --findings FILE

The findings file may be anywhere; the tool keeps a copy with the item.
The commit named is the one you were briefed on: if the branch has moved
since, the tool refuses the verdict and you review the new head.
Pass only a change you would promote as it stands.  A finding that need
not hold up the promotion is still written down.
