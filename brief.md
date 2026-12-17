# Brief: R1.10

You carry R1.10 from here to its report.  Read AGENTS.md, then
the change skill (.agents/skills/change/SKILL.md); this brief is the rest
of what you need, and nothing in another conversation is.

- Worktree: /Users/jan/src/ica-roadmap-public-r1-10  (work only here)
- Branch: r1-10, from 9f2f32f90b9abbeea5b46bbcaaf262496a25231e
  Check first: `git merge-base HEAD 9f2f32f90b9abbeea5b46bbcaaf262496a25231e` prints that commit.
- Reserved numbers: decisions D-6 to D-15, rows SR-4 to SR-13, questions Q-2 to Q-11;
  `python3 scripts/next_id.py` gives them out.
- Running beside you: nothing.  Coordinate shared ground with its owner.
- State and journal: /Users/jan/src/ica-roadmap-public/.git/items/R1.10
  `python3 scripts/item.py resume R1.10` after any reopen;
  `python3 scripts/item.py note R1.10 TEXT` for every decision and finding as you make it.

## Models

Set the model and effort on every subagent, stream or agent you start;
never let one inherit yours by default.  `python3 scripts/item.py model
ROLE` says what a role runs on here, and `item.py model` lists the roles.
Raise effort one step, never past the cap, only when a result at the
default was wrong or shallow, and say so in your report.

## The work

### R1.10 — Establish the cross-platform gate


Status: active
Depends on: none

Provide reproducible Rust builds and tests on NixOS and macOS. Run the
existing Swift gate on the Mac. Verify that machine-specific checks run
against the same candidate and that a missing host cannot count as a pass.
Record which direct and gateway routes are actually available on the Linux workstation,
Mac and Linux lab host without recording private addresses or starting lab VMs.
Exit evidence: a clean Rust build and test on both platforms, the Mac Swift
suite, and a negative control for missing or stale platform evidence.

## How it ends

Check it with the exact tests for what it touches, close it by the
checklist in docs/process.md, commit it complete on its branch, then
gate it (`item.py gate`), promote it (`item.py promote`) and finish it (`item.py finish`).
End with one message in the report form (.agents/skills/change/report.md),
and write the same text to /Users/jan/src/ica-roadmap-public/.git/items/R1.10/report.md before you
finish the item (finish keeps that directory under items/done/): whoever
runs the roadmap may be a later session than the one that started you, and
reads it there.  That file is yours alone to write.
A decision that is the maintainer's is a question file, never only a line
in the report: carry on with its default and with everything its answer
cannot change.
