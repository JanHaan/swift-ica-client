# Brief: hosted-tests

You carry hosted-tests from here to its report.  Read AGENTS.md, then
the change skill (.agents/skills/change/SKILL.md); this brief is the rest
of what you need, and nothing in another conversation is.

- Worktree: /Users/jan/src/ica-roadmap-public-hosted-tests  (work only here)
- Branch: hosted-tests, from 64cae042cceaae34c5c8afef43e64c3c7339bf86
  Check first: `git merge-base HEAD 64cae042cceaae34c5c8afef43e64c3c7339bf86` prints that commit.
- Reserved numbers: decisions D-56 to D-65, rows SR-54 to SR-63, questions Q-52 to Q-61;
  `python3 scripts/next_id.py` gives them out.
- Running beside you: R1.30, R1.40.  Coordinate shared ground with its owner.
- State and journal: /Users/jan/src/ica-roadmap-public/.git/items/hosted-tests
  `python3 scripts/item.py resume hosted-tests` after any reopen;
  `python3 scripts/item.py note hosted-tests TEXT` for every decision and finding as you make it.

## Models

Set the model and effort on every subagent, stream or agent you start;
never let one inherit yours by default.  `python3 scripts/item.py model
ROLE` says what a role runs on here, and `item.py model` lists the roles.
Raise effort one step, never past the cap, only when a result at the
default was wrong or shallow, and say so in your report.

## The work

Restore hosted Swift test compilation after Actions 50059934858. Resolve CDMTests.swift:232 #expect type-check timeout and any further demonstrated hosted test failures without weakening assertions or disabling checks. Test locally and verify reviewed branch in GitHub Actions. No production behavior changes.

## How it ends

Check it with the exact tests for what it touches, close it by the
checklist in docs/process.md, commit it complete on its branch, then
gate it (`item.py gate`), promote it (`item.py promote`) and finish it (`item.py finish`).
End with one message in the report form (.agents/skills/change/report.md),
and write the same text to /Users/jan/src/ica-roadmap-public/.git/items/hosted-tests/report.md before you
finish the item (finish keeps that directory under items/done/): whoever
runs the roadmap may be a later session than the one that started you, and
reads it there.  That file is yours alone to write.
A decision that is the maintainer's is a question file, never only a line
in the report: carry on with its default and with everything its answer
cannot change.
