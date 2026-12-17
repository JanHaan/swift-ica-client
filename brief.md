# Brief: R1.30

You carry R1.30 from here to its report.  Read AGENTS.md, then
the change skill (.agents/skills/change/SKILL.md); this brief is the rest
of what you need, and nothing in another conversation is.

- Worktree: /Users/jan/src/ica-roadmap-public-r1-30  (work only here)
- Branch: r1-30, from 56d5cc6cf6472b2a41207dd9296f3505fe9fb301
  Check first: `git merge-base HEAD 56d5cc6cf6472b2a41207dd9296f3505fe9fb301` prints that commit.
- Reserved numbers: decisions D-46 to D-55, rows SR-44 to SR-53, questions Q-42 to Q-51;
  `python3 scripts/next_id.py` gives them out.
- Running beside you: R1.40, hosted-swift.  Coordinate shared ground with its owner.
- State and journal: /Users/jan/src/ica-roadmap-public/.git/items/R1.30
  `python3 scripts/item.py resume R1.30` after any reopen;
  `python3 scripts/item.py note R1.30 TEXT` for every decision and finding as you make it.

## Models

Set the model and effort on every subagent, stream or agent you start;
never let one inherit yours by default.  `python3 scripts/item.py model
ROLE` says what a role runs on here, and `item.py model` lists the roles.
Raise effort one step, never past the cap, only when a result at the
default was wrong or shallow, and say so in your report.

## The work

### R1.30 — Exercise Rust from the Mac app


Status: active
Depends on: R1.20

Bind the planner to Swift behind a narrow interface with explicit ownership
and errors. Compare plans without changing the production connection path.
Exit evidence: a Mac integration test covers repeated calls, invalid input
and cleanup. The app builds and the existing Swift suite passes.

## How it ends

Check it with the exact tests for what it touches, close it by the
checklist in docs/process.md, commit it complete on its branch, then
gate it (`item.py gate`), promote it (`item.py promote`) and finish it (`item.py finish`).
End with one message in the report form (.agents/skills/change/report.md),
and write the same text to /Users/jan/src/ica-roadmap-public/.git/items/R1.30/report.md before you
finish the item (finish keeps that directory under items/done/): whoever
runs the roadmap may be a later session than the one that started you, and
reads it there.  That file is yours alone to write.
A decision that is the maintainer's is a question file, never only a line
in the report: carry on with its default and with everything its answer
cannot change.
