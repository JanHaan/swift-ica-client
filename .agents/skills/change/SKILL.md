---
name: change
description: Carry a roadmap item, or any other repository change, from its start to the main branch - worktree, brief, reserved numbers, checks, closing, gate, promotion, clean-up and the report - and dispatch items to agents. Use for product, test, tooling, process and roadmap work; exclude read-only questions and release or version changes.
---

# Carry an item or change to main

Read the checkout's [AGENTS.md](../../../AGENTS.md), then the item's text
in `ROADMAP.md` (its heading, the Mechanics and the rows and questions it
names) and the documents it touches.
[The process](../../../docs/process.md) owns the rules and the gate; this
skill puts the steps in order. `scripts/item.py` does every step that
needs no judgement and keeps the item's state on disk.

## After any reopen, first

A restart, a resume or a change of account ends the session's background
commands and in-process subagents. Run `python3 scripts/item.py resume
ITEM` (or without ITEM from the item's worktree) before anything else: it
prints the worktree's state, the gate runs, the journal's last lines and
the next step. Check that `pwd` and the branch are the brief's.

## An item, start to finish

1. **Start.** `python3 scripts/item.py start ITEM`, from anywhere in the
   clone. It refuses a complete item or one whose dependencies are not
   complete, makes the worktree and branch from main, reserves decision,
   row and question numbers, marks the item active and prints the brief.
2. **Work** only in the worktree. Run the exact tests for what the change
   touches, in one invocation. Note each decision and finding as you make
   it, `item.py note ITEM TEXT`. Take numbers from
   `python3 scripts/next_id.py`. When you file a question for the
   maintainer and your harness has `ask_async`, post it there too
   (`ref`: the `Q-N` id, link to the file, `mode`: `blocked` or
   `proceeding`) and withdraw it if settled another way; the file under
   `roadmap/questions/` stays the record.
3. **Close** by [the checklist](../../../docs/process.md#closing-an-item):
   the specification, the decisions, the capability inventory, the
   register rows met, settled and filed, the questions, the status and
   `Done:` paragraph, the full `python3 check.py`.
4. **Commit it complete**, the closing commit included.
5. **Review**, where `item.py resume` says the change needs one:
   `item.py review ITEM --launch` starts a reviewer with its brief (or
   prints the brief for one started by hand). You do not review your own
   change. Fix what a failed review found, commit, and have it reviewed
   again.
6. **Gate and promote**, when `process.toml` says items gate alone or the
   change is to the gate's own machinery: `item.py gate ITEM`, read the
   log on a failure, then `item.py promote ITEM` (`--dry-run` first if
   unsure). If main moved, `item.py merge-main ITEM`, resolve what
   conflicts in your own worktree, and review and gate the merged tree;
   `item.py resume` says when this is the next step. In batches, stop after step 5 and report the branch and head:
   [a batch](../../../docs/process.md#batches-and-the-promotion-token)
   takes it, and you leave the branch alone from then on, fixing only
   what the batch's integrator routes to you.
7. **Report** in [the report form](report.md); `item.py report ITEM`
   drafts it. Write it to `report.md` in the item's state directory, as
   the brief says; that file is the item's own agent's to write, and no
   other session overwrites it.
8. **Finish**: `item.py finish ITEM`, from the main checkout, once it has
   landed. The state, logs, reviews and report are kept; `item.py resume
   ITEM` and `report ITEM` still read them.

An item that says `Promotion: maintainer` stops at the passed candidate:
report it. Releases and versions are never covered.

## Dispatching items to agents

A session that runs the roadmap keeps no state beyond what `item.py`
keeps:

- `item.py start ITEM` makes the worktree and the brief; the brief is the
  agent's whole first message. One fresh agent per item, created in that
  worktree.
- `item.py status` lists what runs, each with its next step, the token's
  holder and the current item.
- Form batches from the items reported complete: `item.py batch form
  NAME --integrator WHO`, `batch add NAME ITEM ...`, `gate NAME`,
  `promote NAME`, `finish NAME`. Tell each member it is in the batch.
- Act on reports, not transcripts, and check the hashes and runs a report
  names before passing them on.
- Long helper work goes to a separate agent or a detached run, not an
  in-process subagent, which ends with the session.

## Improving this skill

Fix the skill and `item.py` between items, never while an item runs on
them. Record what an item met in its report's FRICTION, and as a register
row when it outlives the item.
