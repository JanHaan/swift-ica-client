# Roadmap

## Authority and scope

`SPEC.md` decides what the product does. This file is the sole authority
for open work: its phases, items, dependencies and gates. A work item
cannot overrule the specification; a change to what the product does
updates `SPEC.md`, the tests that pin it and this file together.

There is no second list. Work is not tracked in issue files, in `TODO`
comments, in the specification or in a chat: an idea that is not an item
here, a row under `roadmap/register/` or a question under
`roadmap/questions/` is not planned. Item, row and question identities are
cited in this file and under `roadmap/` and nowhere else; `check.py`
refuses one anywhere else, outside a code span.

The baseline is ICAViewer 0.11.5. The next objectives await maintainer discussion.

Releases and version designations are outside every item: each needs the
maintainer's explicit decision.

## Mechanics

**Identities.** Phases are `R1`, `R2` and so on, in order, and each ends in
one gate. Items are `R1.10`, `R1.20`, spaced in tens; work found between
two items takes a unit identity, the earlier item's number plus one, so 21
after 20. An identity is never reused or renumbered. An item that will not
be done keeps its heading with the title marked `(retired)` and a
paragraph saying why, and no status, dependency, promotion or review line; a phase
retired before it started keeps its heading the same way, with no item and
no gate. Every live item has one status line, one dependency line and its
exit evidence:

```text
### R2.10 — Title

Status: planned
Depends on: R1.20

What the item does, in a paragraph or two.
Exit evidence: what will exist, and the test or run that shows it.
```

A status is `planned`, `active`, `blocked` or `complete`. `blocked`
carries one `Blocked because:` line, which no other status keeps. An item
is `active` or `complete` only when its dependencies are complete; several
may be active at once. There are no dates, estimates or versions here.

**Order.** Items are worked in the order they stand in this file. The
current item is the first that is `active`, or `planned` with its
dependencies complete; `python3 scripts/item.py status` names it, and no
document stores it (D-3). An item whose dependencies are complete may run
beside it.

**Completion.** An item is complete when its exit evidence exists. It then
gets a `Done:` paragraph of a few lines, which `check.py` holds to a byte
budget: what now exists and the evidence for it, by name. The reasoning
goes in the commits and in the decisions under `docs/decisions/`; the
roadmap does not narrate. The gate's pass on the promoted tree is recorded
as a note on the promoted commit (D-2), `git notes --ref=gate show COMMIT`.
A phase's gate is claimed when all its items have their exit evidence:
the change that completes the last item adds one line under the gate's
heading, `Claimed: ` and the commit or date.

**Authority.** An item's agent decides everything inside its item, checks
it with the exact tests for what it touches, commits it complete on its
branch and removes its worktree and branch once it has landed, without
asking again. Who gates and promotes is `process.toml`'s to say: alone, the
item's agent on its own passed gate; in batches, the batch's integrator,
and an item does not push, gate or promote alone. An item opts out with
one line, `Promotion: maintainer`, which returns promotion of any
candidate holding it to the maintainer, whose own word for that candidate
lets it be promoted with `--maintainer`. An item whose change needs a
second judgement says `Review: required`, and `process.toml`'s
`review.level` says whether that line, every item or none is held to a
passed review before promotion. What the product does, anything
breaking for its users, an exception to a rule here and every release or
version are the maintainer's, asked as questions.

**The register.** A row is only for what outlives the item that met it and
waits for a trigger. A finding the item fixes is named in its commit
message and its `Done:` paragraph, not filed. Each row is one file under
`roadmap/register/`, its identity the file name, `SR-1` onward: a front
matter block of `key: value` lines, then a body of a few lines saying what
stands and what would complete it. The keys are `kind` (`limit`, `watch`,
`defect`, `proposal` or `usability`), `family` (one of `process.toml`'s),
`status` (`open`, or `scheduled: R2.10` with the items that take it on,
each of whose text names the row), `opened` (a date), `activation` (what
triggers it), `effort` and `impact` (each `S`, `M` or `L`) and `count`
(the number of complete items when it was filed or last kept).
`python3 scripts/next_id.py --row --file` writes one. A settled or retired
row has no file: it is deleted in the commit that says why, and the
history keeps it. `roadmap/register.md` is generated and never edited.

The register holds at most 60 open rows; at the cap an item cannot close
until it has brought the count under it. An open row that has stood
through more than ten completed items is reviewed: scheduled on an item,
put to the maintainer for retirement, or kept with a body line `Kept:` and
one sentence saying why, which restarts its count. An item's agent may
delete a row its change fixed or one that duplicates another, naming the
evidence in the commit; retiring a row as not worth doing is the
maintainer's.

**Questions.** A decision only the maintainer can take is a question, one
file under `roadmap/questions/`, `Q-1` onward, never a register row and
never asked only in a report or a chat. The file begins with the question
as its heading, then `Asked by WHO on DATE.`, then what the maintainer
needs to decide it, and four paragraphs each opening with its label in
bold: `Options:`, a list numbered from 1 with at least two;
`Recommendation:`; `Default until answered:`, in words and not by an
option's number alone; and `What waits on the answer:`, the work it holds
up or `nothing`. The asker carries on with the default and with everything
the answer cannot change; a stated default is not approval for an action
that needs the answer. A question closes with one paragraph, `**Answer
(YYYY-MM-DD, the maintainer):**`, in the maintainer's words (or naming
whoever the maintainer had answer it), and where the
answer is a rule, a decision under `docs/decisions/`. A decision reopened
is a new question. `roadmap/register.md` lists the open ones with their
defaults.

**Inputs.** A measurement, inventory or review that a decision item cites
is a file under `roadmap/inputs/`, dated in its name when it is a
measurement.

The gate is a safety net rather than a verdict: green says a tree passed
there, and no item claims more.
