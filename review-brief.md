# Review: R2.20

You review R2.20 and change nothing: no edit, no commit, no push.  You
did not write it, and its author's reasoning is not evidence; the tree is.

- Worktree: /Users/jan/src/ica-roadmap-public-r2-20, branch r2-20 at db6bde996c5f79d157e96c6526c68f3ec9567704
- The change: `git diff main...db6bde996c5f79d157e96c6526c68f3ec9567704`
- The author's journal and report: /Users/jan/src/ica-roadmap-public/.git/items/R2.20

## Diff summary

```text
README.md                                      |  30 +
 ROADMAP.md                                     |   2 +-
 SPEC.md                                        |   9 +
 Tests/ICAKitTests/DirectSessionTests.swift     |  23 +
 Tests/ICAKitTests/Fixtures/direct-session.json |   8 +
 docs/capabilities.md                           |   5 +-
 docs/decisions.md                              |   1 +
 docs/decisions/D-96.md                         |  16 +
 linux/direct.py                                |  66 +-
 linux/interactive.py                           | 237 +++++++
 rust/Cargo.lock                                |   2 +
 rust/Cargo.toml                                |   2 +
 rust/examples/web.rs                           |  16 +-
 rust/src/bin/pipe/cgp.rs                       | 232 +++++++
 rust/src/bin/pipe/interactive.rs               | 249 ++++++++
 rust/src/bin/pipe/mod.rs                       |  31 +-
 rust/src/lib.rs                                |   2 +
 rust/src/store.rs                              |   5 +
 rust/src/thinwire.rs                           | 813 +++++++++++++++++++++++++
 rust/src/thinwire/bitmap.rs                    | 344 +++++++++++
 rust/src/wd.rs                                 | 602 ++++++++++++++++++
 rust/src/wd/modules.rs                         | 396 ++++++++++++
 rust/src/wd/wire.rs                            | 232 +++++++
 rust/tests/support/peer.rs                     | 141 +++++
 scripts/tests/test_direct.py                   |  47 ++
 scripts/tests/test_interactive.py              | 129 ++++
 26 files changed, 3608 insertions(+), 32 deletions(-)
```

## What was asked


### R2.20 — Complete an interactive session


Status: active
Depends on: R2.10

Connect to the selected application, negotiate the required channels,
render the remote image and forward input. Exercise the Swift and Rust
paths against equivalent synthetic inputs before switching Mac behavior.
Exit evidence: on the Linux workstation a user opens a published application, types,
clicks, sees the resulting screen updates and disconnects cleanly.
Record the route, negotiated features and limitations without session data.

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

    python3 scripts/item.py review R2.20 --commit db6bde996c5f --by YOU --pass --findings FILE
    python3 scripts/item.py review R2.20 --commit db6bde996c5f --by YOU --fail --findings FILE

The findings file may be anywhere; the tool keeps a copy with the item.
The commit named is the one you were briefed on: if the branch has moved
since, the tool refuses the verdict and you review the new head.
Pass only a change you would promote as it stands.  A finding that need
not hold up the promotion is still written down.
