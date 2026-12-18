# Brief: mac-acceptance

You carry mac-acceptance from here to its report.  Read AGENTS.md, then
the change skill (.agents/skills/change/SKILL.md); this brief is the rest
of what you need, and nothing in another conversation is.

- Worktree: /Users/jan/src/ica-roadmap-public-mac-acceptance  (work only here)
- Branch: mac-acceptance, from 1bcfc1900b4dae24a399d2684cb5d0b87e35fe63
  Check first: `git merge-base HEAD 1bcfc1900b4dae24a399d2684cb5d0b87e35fe63` prints that commit.
- Reserved numbers: decisions D-86 to D-95, rows SR-84 to SR-93, questions Q-82 to Q-91;
  `python3 scripts/next_id.py` gives them out.
- Running beside you: R2.10.  Coordinate shared ground with its owner.
- State and journal: /Users/jan/src/ica-roadmap-public/.git/items/mac-acceptance
  `python3 scripts/item.py resume mac-acceptance` after any reopen;
  `python3 scripts/item.py note mac-acceptance TEXT` for every decision and finding as you make it.

## Models

Set the model and effort on every subagent, stream or agent you start;
never let one inherit yours by default.  `python3 scripts/item.py model
ROLE` says what a role runs on here, and `item.py model` lists the roles.
Raise effort one step, never past the cap, only when a result at the
default was wrong or shallow, and say so in your report.

## The work

Record the maintainer response to Q-62 and revise R2 acceptance accordingly. Keep live Linux direct and Mac gateway mandatory, live Mac direct optional when available, retain synthetic Mac direct coverage. Use supplied question and verbatim answer. No product or completion claims.

## How it ends

Check it with the exact tests for what it touches, close it by the
checklist in docs/process.md, commit it complete on its branch, then
gate it (`item.py gate`), promote it (`item.py promote`) and finish it (`item.py finish`).
End with one message in the report form (.agents/skills/change/report.md),
and write the same text to /Users/jan/src/ica-roadmap-public/.git/items/mac-acceptance/report.md before you
finish the item (finish keeps that directory under items/done/): whoever
runs the roadmap may be a later session than the one that started you, and
reads it there.  That file is yours alone to write.
A decision that is the maintainer's is a question file, never only a line
in the report: carry on with its default and with everything its answer
cannot change.
