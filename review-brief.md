# Review: R1.10

You review R1.10 and change nothing: no edit, no commit, no push.  You
did not write it, and its author's reasoning is not evidence; the tree is.

- Worktree: /Users/jan/src/ica-roadmap-public-r1-10, branch r1-10 at 3b7be8a58acd4b3082266a229547195e473f5391
- The change: `git diff main...3b7be8a58acd4b3082266a229547195e473f5391`
- The author's journal and report: /Users/jan/src/ica-roadmap-public/.git/items/R1.10

## Diff summary

```text
.github/workflows/gate.yml          | 23 ++++++++++++++++++--
 README.md                           | 20 +++++++++++++++++
 ROADMAP.md                          | 10 ++++++++-
 docs/decisions.md                   |  1 +
 docs/decisions/D-6.md               | 16 ++++++++++++++
 docs/process.md                     | 25 ++++++++++++---------
 flake.nix                           |  2 +-
 process.toml                        |  4 ++--
 roadmap/inputs/routes-2026-12-17.md | 17 +++++++++++++++
 roadmap/register.md                 |  2 ++
 roadmap/register/SR-4.md            | 17 +++++++++++++++
 roadmap/register/SR-5.md            | 17 +++++++++++++++
 rust/Cargo.lock                     |  7 ++++++
 rust/Cargo.toml                     |  4 ++++
 rust/src/lib.rs                     |  9 ++++++++
 scripts/platform_gate.py            | 21 ++++++++++++++++++
 scripts/rust-gate                   | 34 +++++++++++++++++++++++++++++
 scripts/tests/test_platform_gate.py | 43 +++++++++++++++++++++++++++++++++++++
 18 files changed, 256 insertions(+), 16 deletions(-)
```

## What was asked


### R1.10 — Establish the cross-platform gate


Status: complete
Depends on: none

Provide reproducible Rust builds and tests on NixOS and macOS. Run the
existing Swift gate on the Mac. Verify that machine-specific checks run
against the same candidate and that a missing host cannot count as a pass.
Record which direct and gateway routes are actually available on the Linux workstation,
Mac and Linux lab host without recording private addresses or starting lab VMs.
Exit evidence: a clean Rust build and test on both platforms, the Mac Swift
suite, and a negative control for missing or stale platform evidence.

Done: The gate requires a clean build and test of the locked Rust smoke
crate on NixOS and macOS. The Mac gate requires the Linux result for its own tree
and runs Swift build and test. scripts/tests/test_platform_gate.py rejects
missing, failed, wrong-platform and stale results. README.md covers the
handoff without SSH access. The process guide avoids product links that
broke fixture validation. The [route inventory](roadmap/inputs/routes-2026-12-17.md)
separates unavailable and unverified paths.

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

    python3 scripts/item.py review R1.10 --commit 3b7be8a58acd --by YOU --pass --findings FILE
    python3 scripts/item.py review R1.10 --commit 3b7be8a58acd --by YOU --fail --findings FILE

The findings file may be anywhere; the tool keeps a copy with the item.
The commit named is the one you were briefed on: if the branch has moved
since, the tool refuses the verdict and you review the new head.
Pass only a change you would promote as it stands.  A finding that need
not hold up the promotion is still written down.
