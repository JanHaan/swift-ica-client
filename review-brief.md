# Review: R1.20

You review R1.20 and change nothing: no edit, no commit, no push.  You
did not write it, and its author's reasoning is not evidence; the tree is.

- Worktree: /Users/jan/src/ica-roadmap-public-r1-20, branch r1-20 at 56d5cc6cf6472b2a41207dd9296f3505fe9fb301
- The change: `git diff main...56d5cc6cf6472b2a41207dd9296f3505fe9fb301`
- The author's journal and report: /Users/jan/src/ica-roadmap-public/.git/items/R1.20

## Diff summary

```text
README.md                                     |  19 +-
 ROADMAP.md                                    |  12 +-
 Tests/ICAKitTests/LaunchComparisonTests.swift |  54 ++++
 rust/Cargo.lock                               |   9 +
 rust/Cargo.toml                               |   3 +
 rust/src/launch.rs                            | 340 ++++++++++++++++++++++++++
 rust/src/lib.rs                               |   1 +
 rust/tests/launch.rs                          |  88 +++++++
 rust/tests/launch.txt                         |  31 +++
 scripts/rust-gate                             |  17 +-
 scripts/tests/test_platform_gate.py           |  67 +++++
 11 files changed, 638 insertions(+), 3 deletions(-)
```

## What was asked


### R1.20 — Compare Rust and Swift launch routing


Status: complete
Depends on: R1.10

Port the pure connection planning rules in ICAConnectPlan and EDTPolicy.choose,
including EDTMode parsing. Clear ICA_DIRECT_CGP and ICA_DIRECT_TLS_SOCKS
for baseline runs and test each override explicitly.
Use synthetic launch fields and stable outputs for route, framing and
transport. Keep the Swift implementation available for comparison.
Exit evidence: both implementations agree on shared direct, gateway,
raw ICA, CGP, TLS and UDP policy cases, including missing and invalid
fields. A deliberately changed expectation fails the comparison.

Done: The Rust launch planner and unchanged Swift planner share 30
synthetic cases in `rust/tests/launch.txt`. The tests `shared_launch_routing`
and `sharedLaunchRouting` check endpoints, framing, TLS, encryption,
requested and effective EDT modes, targets and failures with isolated
switches. The markedColon and canonicalTicket cases pin Swift character
boundaries and semicolon equivalence. Both rejected a changed route for
`plain` and passed on restore. The NixOS gate now keeps the HTTPS proxy
for the locked fetch. `test_worker_limits_https_proxy_to_linux_fetch`
checks isolation and failure output.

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

    python3 scripts/item.py review R1.20 --commit 56d5cc6cf647 --by YOU --pass --findings FILE
    python3 scripts/item.py review R1.20 --commit 56d5cc6cf647 --by YOU --fail --findings FILE

The findings file may be anywhere; the tool keeps a copy with the item.
The commit named is the one you were briefed on: if the branch has moved
since, the tool refuses the verdict and you review the new head.
Pass only a change you would promote as it stands.  A finding that need
not hold up the promotion is still written down.
