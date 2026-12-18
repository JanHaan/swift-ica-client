# Brief: R2.20

You carry R2.20 from here to its report.  Read AGENTS.md, then
the change skill (.agents/skills/change/SKILL.md); this brief is the rest
of what you need, and nothing in another conversation is.

- Worktree: /Users/jan/src/ica-roadmap-public-r2-20  (work only here)
- Branch: r2-20, from d8a219ff0d3843916fdab0b988807fc0617e5609
  Check first: `git merge-base HEAD d8a219ff0d3843916fdab0b988807fc0617e5609` prints that commit.
- Reserved numbers: decisions D-96 to D-105, rows SR-94 to SR-103, questions Q-92 to Q-101;
  `python3 scripts/next_id.py` gives them out.
- Running beside you: nothing.  Coordinate shared ground with its owner.
- State and journal: /Users/jan/src/ica-roadmap-public/.git/items/R2.20
  `python3 scripts/item.py resume R2.20` after any reopen;
  `python3 scripts/item.py note R2.20 TEXT` for every decision and finding as you make it.

## Models

Set the model and effort on every subagent, stream or agent you start;
never let one inherit yours by default.  `python3 scripts/item.py model
ROLE` says what a role runs on here, and `item.py model` lists the roles.
Raise effort one step, never past the cap, only when a result at the
default was wrong or shallow, and say so in your report.

## The work

### R2.20 — Complete an interactive session


Status: active
Depends on: R2.10

Connect to the selected application, negotiate the required channels,
render the remote image and forward input. Exercise the Swift and Rust
paths against equivalent synthetic inputs before switching Mac behavior.
Exit evidence: on the Linux workstation a user opens a published application, types,
clicks, sees the resulting screen updates and disconnects cleanly.
Record the route, negotiated features and limitations without session data.

## How it ends

Check it with the exact tests for what it touches, close it by the
checklist in docs/process.md, commit it complete on its branch, then
gate it (`item.py gate`), promote it (`item.py promote`) and finish it (`item.py finish`).
End with one message in the report form (.agents/skills/change/report.md),
and write the same text to /Users/jan/src/ica-roadmap-public/.git/items/R2.20/report.md before you
finish the item (finish keeps that directory under items/done/): whoever
runs the roadmap may be a later session than the one that started you, and
reads it there.  That file is yours alone to write.
A decision that is the maintainer's is a question file, never only a line
in the report: carry on with its default and with everything its answer
cannot change.
