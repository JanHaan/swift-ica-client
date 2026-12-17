# Review: R1.40

You review R1.40 and change nothing: no edit, no commit, no push.  You
did not write it, and its author's reasoning is not evidence; the tree is.

- Worktree: /Users/jan/src/ica-roadmap-public-r1-40, branch r1-40 at 7152e33fdfe73bfb20163f11ba332e2331b8e76e
- The change: `git diff main...7152e33fdfe73bfb20163f11ba332e2331b8e76e`
- The author's journal and report: /Users/jan/src/ica-roadmap-public/.git/items/R1.40

## Diff summary

```text
README.md                         |  14 ++++++
 ROADMAP.md                        |  10 +++-
 SPEC.md                           |   6 +++
 docs/capabilities.md              |   4 ++
 docs/decisions.md                 |   1 +
 docs/decisions/D-26.md            |  16 ++++++
 flake.nix                         |   7 +++
 linux/session.py                  |  63 +++++++++++++++++++++++
 linux/shell.py                    | 103 ++++++++++++++++++++++++++++++++++++++
 roadmap/register.md               |   1 +
 roadmap/register/SR-24.md         |  19 +++++++
 scripts/tests/test_linux_shell.py |  46 +++++++++++++++++
 12 files changed, 289 insertions(+), 1 deletion(-)
```

## What was asked


### R1.40 — Exercise the Linux shell on Wayland


Status: complete
Depends on: R1.10

Build a native Linux window with a synthetic resource picker and simulated
session events. Keep window presentation separate from protocol state.
Exit evidence: on niri, selecting a fixture opens a window, renders a known
frame, receives keyboard and pointer input and closes cleanly. Automated
tests cover event ordering and cleanup without a live account.

Done: The offline GTK picker and simulated session live in `linux/`.
On isolated niri at 896a791, Space opened the window. Pixels (190,500)
and (536,500) matched #184070 and #f8b030. A letter, click and Escape
produced KEY POINTER CLOSE after SELECT FRAME DRAW and exited 0.
`scripts/tests/test_linux_shell.py` checks ordering, teardown and idle
callback cancellation. Escape targets its own window. The README
explains redraws and repeated keys.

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

    python3 scripts/item.py review R1.40 --commit 7152e33fdfe7 --by YOU --pass --findings FILE
    python3 scripts/item.py review R1.40 --commit 7152e33fdfe7 --by YOU --fail --findings FILE

The findings file may be anywhere; the tool keeps a copy with the item.
The commit named is the one you were briefed on: if the branch has moved
since, the tool refuses the verdict and you review the new head.
Pass only a change you would promote as it stands.  A finding that need
not hold up the promotion is still written down.
