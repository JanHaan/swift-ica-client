# Brief: hosted-swift

You carry hosted-swift from here to its report.  Read AGENTS.md, then
the change skill (.agents/skills/change/SKILL.md); this brief is the rest
of what you need, and nothing in another conversation is.

- Worktree: /Users/jan/src/ica-roadmap-public-hosted-swift  (work only here)
- Branch: hosted-swift, from 3b7be8a58acd4b3082266a229547195e473f5391
  Check first: `git merge-base HEAD 3b7be8a58acd4b3082266a229547195e473f5391` prints that commit.
- Reserved numbers: decisions D-36 to D-45, rows SR-34 to SR-43, questions Q-32 to Q-41;
  `python3 scripts/next_id.py` gives them out.
- Running beside you: R1.20, R1.40.  Coordinate shared ground with its owner.
- State and journal: /Users/jan/src/ica-roadmap-public/.git/items/hosted-swift
  `python3 scripts/item.py resume hosted-swift` after any reopen;
  `python3 scripts/item.py note hosted-swift TEXT` for every decision and finding as you make it.

## Models

Set the model and effort on every subagent, stream or agent you start;
never let one inherit yours by default.  `python3 scripts/item.py model
ROLE` says what a role runs on here, and `item.py model` lists the roles.
Raise effort one step, never past the cap, only when a result at the
default was wrong or shallow, and say so in your report.

## The work

Restore the hosted Swift build at GDTWire.swift and ThinwireEngine.swift seen in GitHub Actions 50057639587 and base 50052792501. Preserve behavior, cover changes, verify hosted compiler where possible and file any remaining defect. Coordinate the gate with manager.

## How it ends

Check it with the exact tests for what it touches, close it by the
checklist in docs/process.md, commit it complete on its branch, then
gate it (`item.py gate`), promote it (`item.py promote`) and finish it (`item.py finish`).
End with one message in the report form (.agents/skills/change/report.md),
and write the same text to /Users/jan/src/ica-roadmap-public/.git/items/hosted-swift/report.md before you
finish the item (finish keeps that directory under items/done/): whoever
runs the roadmap may be a later session than the one that started you, and
reads it there.  That file is yours alone to write.
A decision that is the maintainer's is a question file, never only a line
in the report: carry on with its default and with everything its answer
cannot change.
