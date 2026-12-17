# Brief: R1.20

You carry R1.20 from here to its report.  Read AGENTS.md, then
the change skill (.agents/skills/change/SKILL.md); this brief is the rest
of what you need, and nothing in another conversation is.

- Worktree: /Users/jan/src/ica-roadmap-public-r1-20  (work only here)
- Branch: r1-20, from 3b7be8a58acd4b3082266a229547195e473f5391
  Check first: `git merge-base HEAD 3b7be8a58acd4b3082266a229547195e473f5391` prints that commit.
- Reserved numbers: decisions D-16 to D-25, rows SR-14 to SR-23, questions Q-12 to Q-21;
  `python3 scripts/next_id.py` gives them out.
- Running beside you: R1.10.  Coordinate shared ground with its owner.
- State and journal: /Users/jan/src/ica-roadmap-public/.git/items/R1.20
  `python3 scripts/item.py resume R1.20` after any reopen;
  `python3 scripts/item.py note R1.20 TEXT` for every decision and finding as you make it.

## Models

Set the model and effort on every subagent, stream or agent you start;
never let one inherit yours by default.  `python3 scripts/item.py model
ROLE` says what a role runs on here, and `item.py model` lists the roles.
Raise effort one step, never past the cap, only when a result at the
default was wrong or shallow, and say so in your report.

## The work

### R1.20 — Compare Rust and Swift launch routing


Status: active
Depends on: R1.10

Port the pure connection planning rules in ICAConnectPlan and EDTPolicy.choose,
including EDTMode parsing. Clear ICA_DIRECT_CGP and ICA_DIRECT_TLS_SOCKS
for baseline runs and test each override explicitly.
Use synthetic launch fields and stable outputs for route, framing and
transport. Keep the Swift implementation available for comparison.
Exit evidence: both implementations agree on shared direct, gateway,
raw ICA, CGP, TLS and UDP policy cases, including missing and invalid
fields. A deliberately changed expectation fails the comparison.

## How it ends

Check it with the exact tests for what it touches, close it by the
checklist in docs/process.md, commit it complete on its branch, then
gate it (`item.py gate`), promote it (`item.py promote`) and finish it (`item.py finish`).
End with one message in the report form (.agents/skills/change/report.md),
and write the same text to /Users/jan/src/ica-roadmap-public/.git/items/R1.20/report.md before you
finish the item (finish keeps that directory under items/done/): whoever
runs the roadmap may be a later session than the one that started you, and
reads it there.  That file is yours alone to write.
A decision that is the maintainer's is a question file, never only a line
in the report: carry on with its default and with everything its answer
cannot change.
