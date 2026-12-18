# Review: R2.10

You review R2.10 and change nothing: no edit, no commit, no push.  You
did not write it, and its author's reasoning is not evidence; the tree is.

- Worktree: /Users/jan/src/ica-roadmap-public-r2-10, branch r2-10 at d8a219ff0d3843916fdab0b988807fc0617e5609
- The change: `git diff main...d8a219ff0d3843916fdab0b988807fc0617e5609`
- The author's journal and report: /Users/jan/src/ica-roadmap-public/.git/items/R2.10

## Diff summary

```text
.gitignore                                 |   1 +
 README.md                                  |  21 +-
 ROADMAP.md                                 |  11 +-
 SPEC.md                                    |   7 +
 Sources/ICAKit/DirectPlanner.swift         |  52 ++
 Sources/icactl/main.swift                  |  26 +
 Tests/ICAKitTests/DirectPlannerTests.swift |  21 +
 docs/capabilities.md                       |   6 +
 docs/decisions.md                          |   1 +
 docs/decisions/D-66.md                     |  17 +
 linux/direct.py                            |  50 ++
 roadmap/register.md                        |   1 +
 roadmap/register/SR-64.md                  |  16 +
 rust/Cargo.lock                            | 840 +++++++++++++++++++++++++++++
 rust/Cargo.toml                            |   4 +
 rust/examples/web.rs                       |  11 +
 rust/src/bin/direct.rs                     |   4 +
 rust/src/bin/pipe/mod.rs                   |  38 ++
 rust/src/lib.rs                            |   1 +
 rust/src/store.rs                          | 339 ++++++++++++
 rust/tests/store.rs                        | 131 +++++
 rust/tests/support/web.rs                  |  56 ++
 scripts/rust-gate                          |   9 +-
 scripts/tests/test_direct.py               |  19 +
 scripts/tests/test_platform_gate.py        |   5 +-
 25 files changed, 1682 insertions(+), 5 deletions(-)
```

## What was asked


### R2.10 — Launch through direct StoreFront


Status: complete
Depends on: R1.30, R1.40

Implement direct sign-in, enumeration and launch in Rust. Exercise the
same core from both frontends. Preserve the existing Mac gateway route.
Exit evidence: synthetic sign-in and failure tests pass on both platforms.
A direct store lists resources and returns a launch plan on the Linux workstation
without exposing credentials or tickets in diagnostics.

Done: Both terminal clients use Rust for direct sign-in, enumeration and
launch planning. The store tests cover domain selection and ICA section
precedence. `directPlannerIntegration` and `test_direct` exercise success
and failure. On 2026-12-18 the maintainer signed in on Linux with a
domain-qualified account, listed resources and selected one. The client
confirmed a direct launch plan and stopped before session setup. The earlier
Mac gateway success counts under D-86. Both Mac routes passed synthetic
checks. Live Mac direct was not exercised.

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

    python3 scripts/item.py review R2.10 --commit d8a219ff0d38 --by YOU --pass --findings FILE
    python3 scripts/item.py review R2.10 --commit d8a219ff0d38 --by YOU --fail --findings FILE

The findings file may be anywhere; the tool keeps a copy with the item.
The commit named is the one you were briefed on: if the branch has moved
since, the tool refuses the verdict and you review the new head.
Pass only a change you would promote as it stands.  A finding that need
not hold up the promotion is still written down.
