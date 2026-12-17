# Brief: hosted-clipboard

You carry hosted-clipboard from here to its report.  Read AGENTS.md, then
the change skill (.agents/skills/change/SKILL.md); this brief is the rest
of what you need, and nothing in another conversation is.

- Worktree: /Users/jan/src/ica-roadmap-public-hosted-clipboard  (work only here)
- Branch: hosted-clipboard, from 3cc08a91743d0aa958929e452926fa2ccab0adc9
  Check first: `git merge-base HEAD 3cc08a91743d0aa958929e452926fa2ccab0adc9` prints that commit.
- Reserved numbers: decisions D-76 to D-85, rows SR-74 to SR-83, questions Q-72 to Q-81;
  `python3 scripts/next_id.py` gives them out.
- Running beside you: R2.10.  Coordinate shared ground with its owner.
- State and journal: /Users/jan/src/ica-roadmap-public/.git/items/hosted-clipboard
  `python3 scripts/item.py resume hosted-clipboard` after any reopen;
  `python3 scripts/item.py note hosted-clipboard TEXT` for every decision and finding as you make it.

## Models

Set the model and effort on every subagent, stream or agent you start;
never let one inherit yours by default.  `python3 scripts/item.py model
ROLE` says what a role runs on here, and `item.py model` lists the roles.
Raise effort one step, never past the cap, only when a result at the
default was wrong or shallow, and say so in your report.

## The work

Investigate and fix hosted ClipboardFileWaitTests timeouts in run 50066508330. See /Users/jan/.local/state/ica-run-50066508330.nm0dri/. Preserve ready, partial, host failure and timeout coverage, avoid timing-dependent scheduling, verify hosted result. No unrelated changes.

## How it ends

Check it with the exact tests for what it touches, close it by the
checklist in docs/process.md, commit it complete on its branch, then
gate it (`item.py gate`), promote it (`item.py promote`) and finish it (`item.py finish`).
End with one message in the report form (.agents/skills/change/report.md),
and write the same text to /Users/jan/src/ica-roadmap-public/.git/items/hosted-clipboard/report.md before you
finish the item (finish keeps that directory under items/done/): whoever
runs the roadmap may be a later session than the one that started you, and
reads it there.  That file is yours alone to write.
A decision that is the maintainer's is a question file, never only a line
in the report: carry on with its default and with everything its answer
cannot change.
