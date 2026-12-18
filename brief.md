# Brief: R2.10

You carry R2.10 from here to its report.  Read AGENTS.md, then
the change skill (.agents/skills/change/SKILL.md); this brief is the rest
of what you need, and nothing in another conversation is.

- Worktree: /Users/jan/src/ica-roadmap-public-r2-10  (work only here)
- Branch: r2-10, from 3cc08a91743d0aa958929e452926fa2ccab0adc9
  Check first: `git merge-base HEAD 3cc08a91743d0aa958929e452926fa2ccab0adc9` prints that commit.
- Reserved numbers: decisions D-66 to D-75, rows SR-64 to SR-73, questions Q-62 to Q-71;
  `python3 scripts/next_id.py` gives them out.
- Running beside you: hosted-tests.  Coordinate shared ground with its owner.
- State and journal: /Users/jan/src/ica-roadmap-public/.git/items/R2.10
  `python3 scripts/item.py resume R2.10` after any reopen;
  `python3 scripts/item.py note R2.10 TEXT` for every decision and finding as you make it.

## Models

Set the model and effort on every subagent, stream or agent you start;
never let one inherit yours by default.  `python3 scripts/item.py model
ROLE` says what a role runs on here, and `item.py model` lists the roles.
Raise effort one step, never past the cap, only when a result at the
default was wrong or shallow, and say so in your report.

## The work

### R2.10 — Launch through direct StoreFront


Status: active
Depends on: R1.30, R1.40

Implement direct sign-in, enumeration and launch in Rust. Exercise the
same core from both frontends. Preserve the existing Mac gateway route.
Exit evidence: synthetic sign-in and failure tests pass on both platforms.
A direct store lists resources and returns a launch plan on the Linux workstation
without exposing credentials or tickets in diagnostics.

## How it ends

Check it with the exact tests for what it touches, close it by the
checklist in docs/process.md, commit it complete on its branch, then
gate it (`item.py gate`), promote it (`item.py promote`) and finish it (`item.py finish`).
End with one message in the report form (.agents/skills/change/report.md),
and write the same text to /Users/jan/src/ica-roadmap-public/.git/items/R2.10/report.md before you
finish the item (finish keeps that directory under items/done/): whoever
runs the roadmap may be a later session than the one that started you, and
reads it there.  That file is yours alone to write.
A decision that is the maintainer's is a question file, never only a line
in the report: carry on with its default and with everything its answer
cannot change.
