# Review: R1.30

You review R1.30 and change nothing: no edit, no commit, no push.  You
did not write it, and its author's reasoning is not evidence; the tree is.

- Worktree: /Users/jan/src/ica-roadmap-public-r1-30, branch r1-30 at c0928240222f451bd499f4e618b700693b296e05
- The change: `git diff main...c0928240222f451bd499f4e618b700693b296e05`
- The author's journal and report: /Users/jan/src/ica-roadmap-public/.git/items/R1.30

## Diff summary

```text
README.md                                     |  6 +++
 ROADMAP.md                                    | 10 +++-
 Tests/ICAKitTests/LaunchComparisonTests.swift | 47 +++++++++++++++-
 docs/decisions.md                             |  1 +
 docs/decisions/D-46.md                        | 17 ++++++
 rust/Cargo.toml                               |  4 ++
 rust/examples/planner.rs                      | 39 ++++++++++++++
 rust/tests/launch.rs                          | 78 ++-------------------------
 rust/tests/support/mod.rs                     | 76 ++++++++++++++++++++++++++
 scripts/rust-gate                             | 13 ++++-
 scripts/tests/test_platform_gate.py           | 14 +++++
 11 files changed, 227 insertions(+), 78 deletions(-)
```

## What was asked


### R1.30 — Exercise Rust from the Mac app


Status: complete
Depends on: R1.20

Bind the planner to Swift behind a narrow interface with explicit ownership
and errors. Compare plans without changing the production connection path.
Exit evidence: a Mac integration test covers repeated calls, invalid input
and cleanup. The app builds and the existing Swift suite passes.

Done: The Mac worker runs `rustPlannerIntegration` on a temporary Rust
library. It compares all shared cases with ICAKit twice, checks malformed
input and short buffers, and closes each handle. A worker control rejects
a skipped test. Swift build and the full Swift suite passed. Production
connections still use Swift.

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

    python3 scripts/item.py review R1.30 --commit c0928240222f --by YOU --pass --findings FILE
    python3 scripts/item.py review R1.30 --commit c0928240222f --by YOU --fail --findings FILE

The findings file may be anywhere; the tool keeps a copy with the item.
The commit named is the one you were briefed on: if the branch has moved
since, the tool refuses the verdict and you review the new head.
Pass only a change you would promote as it stands.  A finding that need
not hold up the promotion is still written down.
