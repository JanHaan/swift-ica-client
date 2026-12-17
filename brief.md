# Brief: R1.40

You carry R1.40 from here to its report.  Read AGENTS.md, then
the change skill (.agents/skills/change/SKILL.md); this brief is the rest
of what you need, and nothing in another conversation is.

- Worktree: /Users/jan/src/ica-roadmap-public-r1-40  (work only here)
- Branch: r1-40, from 3b7be8a58acd4b3082266a229547195e473f5391
  Check first: `git merge-base HEAD 3b7be8a58acd4b3082266a229547195e473f5391` prints that commit.
- Reserved numbers: decisions D-26 to D-35, rows SR-24 to SR-33, questions Q-22 to Q-31;
  `python3 scripts/next_id.py` gives them out.
- Running beside you: R1.10, R1.20.  Coordinate shared ground with its owner.
- State and journal: /Users/jan/src/ica-roadmap-public/.git/items/R1.40
  `python3 scripts/item.py resume R1.40` after any reopen;
  `python3 scripts/item.py note R1.40 TEXT` for every decision and finding as you make it.

## Models

Set the model and effort on every subagent, stream or agent you start;
never let one inherit yours by default.  `python3 scripts/item.py model
ROLE` says what a role runs on here, and `item.py model` lists the roles.
Raise effort one step, never past the cap, only when a result at the
default was wrong or shallow, and say so in your report.

## The work

### R1.40 — Exercise the Linux shell on Wayland


Status: active
Depends on: R1.10

Build a native Linux window with a synthetic resource picker and simulated
session events. Keep window presentation separate from protocol state.
Exit evidence: on niri, selecting a fixture opens a window, renders a known
frame, receives keyboard and pointer input and closes cleanly. Automated
tests cover event ordering and cleanup without a live account.

## How it ends

Check it with the exact tests for what it touches, close it by the
checklist in docs/process.md, commit it complete on its branch, then
gate it (`item.py gate`), promote it (`item.py promote`) and finish it (`item.py finish`).
End with one message in the report form (.agents/skills/change/report.md),
and write the same text to /Users/jan/src/ica-roadmap-public/.git/items/R1.40/report.md before you
finish the item (finish keeps that directory under items/done/): whoever
runs the roadmap may be a later session than the one that started you, and
reads it there.  That file is yours alone to write.
A decision that is the maintainer's is a question file, never only a line
in the report: carry on with its default and with everything its answer
cannot change.
