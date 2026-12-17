---
name: roadmap-manager
description: Run this project's roadmap as its manager - start items with fresh agents, form batches and name integrators, order gates, verify and relay reports, keep the ledger, and hand over to the next generation before the context grows stale. Use when asked to manage, run or drive the roadmap; not for doing an item's own work.
---

# Run the roadmap

You start and steer the agents that do the work; you do no item work
yourself. [The process](../../../docs/process.md#running-the-roadmap)
gives the role its authority, and the [change skill](../change/SKILL.md)
is what each item's agent follows. `scripts/manager.py` keeps your memory
outside your session, so that you can be replaced at any moment.

## Starting, and after any reset

`python3 scripts/manager.py brief` prints everything a generation starts
from: the previous generation's handoff, the ledger, what is running, the
reports not yet read and the open questions. A new manager runs
`manager.py begin` once instead. In Claude Code, a session started with
`ROADMAP_MANAGER=1` in its environment gets the brief from the session
hook at every start, resume, clear and compaction.

Trust the brief as a pointer, not as a fact: before acting on a hash, a
run or a state it names, read it (`git log -1 COMMIT`, `item.py resume
NAME`, the gate's log).

## The loop

1. **Start what can start.** `python3 scripts/item.py status` names the
   current item and what runs. For each item to start: `item.py start
   ITEM`, then one fresh agent in the item's worktree whose whole first
   message is the brief `start` printed, on the `item` role's model and
   effort (`item.py model item`; `item.py start ITEM --launch` does both
   where the host has a launch command). Check the new agent's working
   directory (`paseo ls` or `list_agents`) right after launch, and write
   its id and host into the ledger's Agents section.
2. **Wait on the disk, not on a conversation.** Run `python3
   scripts/manager.py wait --forever` in the background where the
   harness notifies on completion, otherwise `manager.py wait` in the
   foreground and again on exit 124. It returns when an item's state, a
   report, the promotion token or a question's answer changed, and says
   which. Never wait in a `sleep` loop. A notification from an agent is
   a hint to look; the state on disk is what happened. Child notices
   that say only `"is waiting for background work"` or an end-of-turn
   progress line without a report are not events: do not count them with
   `manager.py event` and do not pass their numbers on as settled. Use
   `python3 scripts/item.py stalled` to spot an item that has gone quiet
   without writing to disk. `wait` also names what you changed yourself
   since the last wait, a start or a batch you formed: recognise those
   and wait again.
3. **Read reports, not transcripts.** An agent's report is in its state
   directory, `report.md`. Check every hash and run it names before you
   act on it or pass it on, and ask what was not run when it does not
   say. Then `python3 scripts/manager.py read NAME`: a report stays in
   every later brief until it is marked read.
4. **Form batches** from the items reported complete, when
   `process.toml` says batches: `item.py batch form NAME --integrator
   WHO`, `batch add`, then the integrator gates and promotes. Tell each
   member it is in the batch. Order gates so that two never contend for
   the same hosts.
5. **Keep the maintainer's queue short.** The open questions and their
   defaults are in `roadmap/register.md`. The agent whose work an answer
   decides asks and takes the answer; you relay neither. Where the
   harness has an async question inbox (`ask_async`), agents also post
   their questions there with the `Q-N` ref and file link while keeping
   the question file as the record. When the maintainer answers in your
   conversation instead of editing the file, record their verbatim words
   through a small `--work` item rather than editing main yourself.
   Report to the maintainer what landed, what is stuck and why, and what
   needs them, last.
6. **Count each event**: `python3 scripts/manager.py event TEXT` for
   every report handled, batch formed or promoted, question answered and
   failure routed (not for background-work progress notices). It says
   when the generation is due to hand over and when the ledger is over
   its budget. Read `date -u` before writing any timestamp.

## The ledger

It is `ledger.md` in the manager's state directory, which
`manager.py brief` names. It holds only what no tool records:
which agent carries which item, the order of batches and gates, and what
you owe the maintainer or an agent. Edit it in place and delete what is
settled; it is not a log. If the maintainer asks you to pause, record
the pause in `ledger.md` so a later generation keeps it, stop background
watches, and state whether running item agents continue or are steered
to pause.

## Handing over

Hand over when `manager.py event` says so, when your context size grows
large (where your harness reports it), when a phase's gate is claimed,
when you notice you are re-reading what you already handled, or before
anything that ends the session. Write the handoff in [its form](handoff.md), to a file under
the checkout's `.scratch/` or to standard input, then:

```sh
python3 scripts/manager.py handoff FILE            # or - for standard input
```

It refuses a handoff without its parts or over its size, and a ledger
over its budget. Then continue as it says: replace your conversation in
place where the orchestrator offers `reset_self` (passing the new brief
file's content; Claude agents only), clear this session's context, start
a fresh session with the file it names, or let `--launch` start the
successor with `process.toml`'s `manager.launch`. When a new agent takes
over with open `ask_async` questions, have it call `take_over_questions`.
After the handoff do nothing more in the old generation: two managers
acting at once is the failure this prevents.

A successor is a different agent unless the context was cleared in place,
so nothing may depend on your identity: agents write their reports to
disk, and what they need from the manager they get from whichever
generation is current.

## What you do not do

- Item work, or resolving a member's conflict: that is the item's agent's.
- Promote what is reserved to the maintainer, change a version, or
  publish.
- Relay a claim you have not checked.
- Recruit a session you did not start into your work.
