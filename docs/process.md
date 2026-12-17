# Development process

How an idea becomes work on the main branch, who decides what on the way,
and what holds each step. `ROADMAP.md`'s Mechanics own the forms of an
item, a register row and a question; this file owns the order of work, the
commands and the gate. It says what is done now. How a rule came about
goes in its commit message, and `check.py` holds this file to a byte
budget so that it stays the text an agent can read whole.

The process assumes one maintainer, who decides what the product is, and
any number of agents and contributors, who do the work. It is built to
keep three things true when many sessions work at once and none of them
remembers the last: there is one statement of each fact, every claim of
"done" names evidence a reader can check, and nothing waits on the
maintainer except what only the maintainer can decide.

## The records

| record | where | written by | states |
|---|---|---|---|
| specification | `SPEC.md` | whoever changes what the product does, with the tests that pin it | normative; numbered paragraphs never renumbered |
| decision, `D-n` | `docs/decisions/D-n.md` | whoever makes a choice a later reader could reverse | standing, or superseded by a later decision |
| item, `R1.10` | a heading in `ROADMAP.md` | planned by the maintainer or a planning item | planned, active, blocked, complete; or retired |
| register row, `SR-n` | `roadmap/register/SR-n.md` | whoever meets a finding that outlives its item | open, scheduled; deleted when settled |
| question, `Q-n` | `roadmap/questions/Q-n.md` | the agent whose work the answer decides | open with a default in force; answered |
| input | `roadmap/inputs/` | an item that measures or inventories | cited by the items that decide from it |
| capability inventory | `docs/capabilities.md` | every item that changes what a user can do | current; edited in place, never appended to |
| orientation | `handoff.md` | the maintainer; items that change a principle | current |
| item state | the clone's Git directory, `items/NAME/`, and `refs/process/` on the remote | `scripts/item.py` | running, then kept under `items/done/` |
| gate pass | the item state, then a note on the promoted commit | `scripts/item.py` | passed or failed, on one tree |

Use them in this order when they disagree: `SPEC.md`, the decisions,
`ROADMAP.md`, `handoff.md`, then everything derived. `docs/capabilities.md`
and the generated pages are derived: none decides anything.

A decision records a rule that was a choice: what was chosen, the
alternative, and the test or check that pins it, which is in the tree by
the same commit; a decision nothing can pin, one about the order of
work for instance, says `not pinned:` and why. Write one whenever a
later session could reasonably choose the other way; without the
alternative on record, it will. A decision is not edited to reverse it: a
new one supersedes it, and the old one gains one paragraph,
`**Superseded by:** D-9`, which the generated index shows, and before reviving a rejected idea, read the
decision that rejected it.

## Who decides

| | decides | does not |
|---|---|---|
| the maintainer | what the product does and for whom; which candidates need a review; anything breaking for its users; releases and versions; retiring work as not worth doing; exceptions to these rules; promotion of an item marked `Promotion: maintainer` | get asked what an agent can find out or decide |
| an item's agent | everything inside its item: design, code, tests, the decisions it records | push, gate or promote where `process.toml` gives that to a batch; change another session's branch or worktree |
| a batch's integrator | merging members, the batch's gate, its promotion | resolve a member's source conflict; that is the member's |
| the session that runs the roadmap | which items start, which batch takes them, the order of gates | do item work, or relay what it has not verified |

Authorization carries into a brief and is not asked for again at each
handoff. Silence, an idle session or a peer's message is not
authorization. A request to evaluate or review returns findings; it does
not carry permission to implement or publish them.

## The loop

| stage | command | what it gives |
|---|---|---|
| start | `python3 scripts/item.py start ITEM` | a worktree and branch from main, reserved numbers, the item marked active, the brief |
| after any reopen | `python3 scripts/item.py resume [ITEM]` | where the work stands and its next step |
| edit and test | the exact tests for what the change touches, in one invocation | feedback; a filtered run is not the gate |
| record as you go | `python3 scripts/item.py note ITEM TEXT` | a dated journal line a successor can read |
| after a document edit | `python3 check.py` | every textual invariant; then read the prose against what it describes |
| close | [the checklist](#closing-an-item) | the item complete on its branch, in one tree |
| gate | `python3 scripts/item.py gate NAME` | `process.toml`'s gate commands on the head, recorded by tree |
| review, where required | `python3 scripts/item.py review NAME` | the reviewer's brief; then its verdict recorded against the change |
| promote | `python3 scripts/item.py promote NAME` | main fast-forwarded to the tested tree, the pass noted on it |
| report | `python3 scripts/item.py report NAME` | a draft of [the report](../.agents/skills/change/report.md), saved in the item's state |
| finish | `python3 scripts/item.py finish NAME` | worktree and branch removed; the state, logs, reviews and report kept and still readable |

`item.py` does every step that needs no judgement and refuses what these
rules forbid, saying what to do instead; `python3 scripts/item.py --help`
lists the steps. Its state lives under the clone's common Git directory,
shared by every worktree and outside every tree, so a session that was
restarted, resumed or replaced finds it, and is [shared with other
clones](#state-shared-between-clones) through the remote. A decision or a finding goes
into the journal as it is made: what a successor needs is never only in a
conversation.

Choose the smallest test that can expose the changed behaviour, broaden
only for another affected part, and let the gate validate the candidate
once. A complete local suite is for an investigation that needs it, never
a ritual before each commit. Say of every run what its scope was; an
exit status of zero from a filtered run is not full-suite evidence, and a
check is never piped through a filter that hides its failure.

Work that is no roadmap item, a fix the maintainer asked for directly,
follows the same steps: `item.py start NAME --work TEXT` gives it a
worktree, branch, reserved numbers and brief, and it gates and promotes as
an item does, with no roadmap entry read or marked.

## Closing an item

Before an item is committed complete:

1. Its exit evidence exists, and the tests that show it are in the tree.
2. `SPEC.md` says what the product now does, and each rule that was a
   choice has its decision, with the test that pins it.
3. `docs/capabilities.md` is edited where a capability changed, and
   `README.md` where a newcomer would notice.
4. Each register row whose activation the change met is taken into the
   item or has its activation restated. Rows the item settled are
   deleted, `python3 scripts/next_id.py --delete ROW`, with the reason in
   the commit message.
5. Findings the item fixed are named in the commit and the `Done:`
   paragraph. Only what outlives the item is filed as a row, friction
   included ([the register](#the-register-and-friction)).
6. Every decision that is the maintainer's is a question file with its
   default.
7. The item's status is `complete` and its `Done:` paragraph says what
   exists and names the evidence.
8. `python3 check.py` passes, the register under its cap and no open row
   past its age, and the changed prose has been read against what it
   describes.

Then commit. The closing commit is part of the item's branch: the tree
the gate tests is the tree that says the item is complete.

## The gate

The candidate's `process.toml` defines the complete gate. Its commands
run in order on a clean head, including any check the change itself adds.
They cover the product build, tests, lints, `check.py` and script tests.

Every new candidate tree needs a trusted NixOS worker's Rust result in
`.scratch/linux.pass`. The cross-platform gate instructions in `README.md`
describe how to transfer the unsigned record. The gate checks platform, tree and outcome.
The operator verifies the source. The Mac runs its own Rust check and
the Swift build and suite. For batches use the merged tree and its worktree.

CI runs the same checks with hosted Linux supplying the Rust result
through a prerequisite job. The workflow adds `--hosted` to the platform
command to consume `.scratch/hosted.pass`. Only the NixOS record qualifies
for promotion. CI also runs the oldest supported Python, which may differ
from a developer's pinned interpreter.

A pass is evidence about one tree (D-1). `item.py gate` records the head's
tree hash with the result and the log's path; a tree that already passed
is not run again, whichever branch it is on. A changed tree, by a commit
or by merging main, needs a new pass. `item.py promote` refuses a head
without a pass on its tree, a head main is not an ancestor of, and a
candidate whose items are not complete in its own roadmap; it then
fast-forwards main, so main holds the tested bytes, and writes the pass as
a note on the promoted commit (D-2). Nothing is force-pushed: a rejected
race calls for a fetch, a merge and a new gate.

When the gate fails, read the log of the first failed command and
investigate it; a rerun without a cause is not a fix. A failure the
change did not cause is still a finding: fix it, or file it as a `defect`
row naming the run.

A change to the gate's own machinery, the paths `gate.alone` lists, is its
own candidate even in batches: a broken gate must not be discovered
underneath other members' work.

## Review

A review is a second judgement by someone who did not write the change.
`process.toml`'s `review.level` says which candidates need one passed
before promotion:

| level | a review is required for |
|---|---|
| `off` | nothing |
| `marked` | an item whose text says `Review: required`, and any change under a path `review.always` names |
| `all` | every item and every piece of named work |

`python3 scripts/item.py review NAME` prints the reviewer's brief: what
was asked, the command that shows the diff, and what to judge; `--launch`
starts a reviewer with it. The reviewer changes nothing, writes its
findings to a file and records the verdict for the commit it was briefed
on, `item.py review NAME --commit SHA --by WHO --pass --findings FILE` or
`--fail`. The author leaves the branch alone while it is reviewed: a
verdict for a commit the branch has moved past is refused. `promote` refuses a candidate that needs a review and
has no pass, and writes the pass into the promoted commit's note.

A verdict is about the change against main. It holds through a merge of
main and through a batch taking the member, and any further edit of the
change, a fix for the review's own findings included, needs a new one.
The reviewer runs on the `review` role's model, which is the `second`
tier: a model of another provider than the one that wrote the change,
where the host has one, so that the two do not share blind spots.
In batches each member is reviewed on its own branch before the batch
takes it.

## Batches and the promotion token

With `batches = true`, the complete gate belongs to a batch, not to an
item. An item is checked with the exact tests for what it touches,
committed complete on its branch and reported; it does not gate, push or
promote, and `item.py` refuses it. The session that runs the roadmap forms
a batch and names its integrator:

```sh
python3 scripts/item.py batch form batch-1 --integrator NAME
python3 scripts/item.py batch add batch-1 R2.10 R2.20
python3 scripts/item.py gate batch-1
python3 scripts/item.py promote batch-1
python3 scripts/item.py finish batch-1
```

`batch add` merges each member's branch in order and leaves out, saying
why, a member that is not complete, has uncommitted changes or conflicts.
A conflict confined to generated pages is resolved by regenerating them;
any other is the member's own: its agent merges the batch's branch into
its own, resolves and checks it there, and is added again. A member leaves
its branch alone while the batch is open, and `promote` refuses a batch
whose member moved. One gate on the merged tree is the evidence of every
member.

When the batch's gate fails, the integrator reads the first failure and
routes it to the member whose change reaches it. That member fixes it on
a branch cut from the batch's head, which the integrator fast-forwards the
batch to. A member that cannot be fixed so is dropped, `item.py batch
drop`, which rebuilds the batch from before its members rather than
reverting, and joins a later batch.

Promotions take turns. The clone holds one promotion token: `merge-main`
takes it before a candidate's final merge of main, `promote` before it
lands, and landing or `finish` gives it up. A candidate that finds it held
carries on with other work and takes no final merge, since a candidate
gated against a main that then moves gates twice. `item.py queue` shows
the holder.

## Questions for the maintainer

A decision that is the maintainer's is a question file,
`python3 scripts/next_id.py --question --file --asked-by ITEM`, in the form
`ROADMAP.md`'s Mechanics give. Three rules keep the maintainer from
becoming the queue everything waits in:

- The question carries what is needed to decide it without opening
  anything else: the facts, measured where they can be, the options, a
  recommendation.
- It states the default in force until it is answered, and the asker
  carries on with that default and with everything the answer cannot
  change. It holds up only the work its answer decides, and says which.
- A stated default is not approval. An action that needs the answer, a
  release, a breaking change, a promotion reserved to the maintainer,
  waits for it.

The agent whose work the answer decides asks, and takes the answer; no
session relays it. The answer is written into the file in the
maintainer's words, with its date, and becomes a decision where it is a
rule. `roadmap/register.md` lists the open questions with their defaults:
that table is what a report to the maintainer quotes. A question asked
on an item's branch reaches that page when the item lands; until then the
manager's brief lists it from the branch, and `promote` names every
unanswered question its candidate asked. When what waits on a question is
the promotion itself, the item says `Promotion: maintainer` or is
`blocked` on it.

## The register and friction

The register holds what outlives the item that met it and waits for a
trigger: a known limit, something to watch, a defect not yet fixed, a
proposal, a usability finding. It is not a backlog of intentions; work
that is planned is an item.

Friction is a finding. Everyone working in the checkout has the paths,
tools and conventions in hand, which is exactly where usability problems
go unseen. So whoever meets one of these records it:

- something a newcomer could not guess: a flag, a path, an order of steps
  the documentation does not lead to;
- a workaround: routing around a tool instead of using it;
- a refusal that does not say what to do, or says something misleading;
- having to read the source to learn how to use something;
- documentation that disagrees with what the tool does.

A finding the current item fixes is named in its commit and `Done:`
paragraph. One that outlives the item becomes a `usability` row: the
symptom as it was met, what the person was doing, and an activation,
usually the next item that touches the area. Merge it into a row that
already says the same. An agent names every row it files in its report.

The cap and the age rule keep the register read. At 60 open rows an item
cannot close until it has scheduled, settled or put to the maintainer
enough of them. A row open through more than ten completed items is
scheduled, questioned or kept with a reason, `python3 scripts/next_id.py
--keep ROW WHY`. With many items a day, a sweep between batches does this
for all rows at once, as work of its own.

## State shared between clones

A project with a remote, `process.toml`'s `project.remote`, keeps what
every clone must see and agree on as refs under `refs/process/` there, so
that agents on several hosts work on one project (D-5):

| ref | what it holds | how it is written |
|---|---|---|
| `refs/process/token` | who holds the promotion token | created by exactly one clone; a second take is refused by the remote |
| `refs/process/numbers` | the highest decision, row and question number given out | advanced by compare-and-swap, retried when another clone was first |
| `refs/process/items/NAME` | a running item's state, journal, brief and report | by the clone that holds its worktree, once per command |
| `refs/process/done/NAME` | the same once it is finished | by `item.py finish` |
| `refs/process/manager` | the manager's ledger, handoffs and generation | by `manager.py` |

The clone's own `items/` directory stays its working copy, and is the
whole of the state when there is no remote. `item.py status` lists the
items of other clones with the clone that runs them, `manager.py wait`
wakes on their reports, and `manager.py begin` in another clone continues
the manager begun elsewhere. An item is written only by the clone that
holds its worktree: its review and gate are recorded there. A gate's log
stays on the host that ran it. The token and the numbers need the remote
reachable; an item's state is published on a best effort and a failed
push loses nothing locally.

## Parallel sessions

Every writer gets its own worktree and branch from a named commit;
`item.py start` makes them. A new chat or a new agent alone isolates
nothing. Separate worktrees still share the clone's refs, so no session
checks out, resets, rebases or removes another's branch or worktree.

Numbers are reserved, not guessed. `item.py start` reserves a block of
decision, row and question numbers for the item, and
`python3 scripts/next_id.py` gives them out, so two items never file the
same one; a number given to work that is no item is claimed as it is
given. The tools take one lock on the clone's state, so starts and
allocations made at the same moment do not collide. Two branches that still do collide as an add/add conflict on
the file, and the integrator renumbers the later.

A generated page is never merged by hand. After a merge, run
`python3 check.py --generate` and commit what it writes.

A stream's own notes go under `.scratch/`, which Git ignores and no check
reads. Planning and analysis that matter are an input, a decision or the
journal; nothing else is committed.

**Briefs.** A brief is the whole of what its reader knows: a memory, a
skill on another host or the sender's context does not reach it. It names
the task and its exit evidence; the worktree, branch and base commit,
which the reader verifies first; the reserved numbers; what runs beside
it; the authorized actions; the exact tests for what the work touches;
and the form of the result. `item.py start` writes this brief, and it is
the agent's whole first message. One item, one fresh agent.

**Reports.** Every agent ends with one message in
[the report form](../.agents/skills/change/report.md) and sends nothing
before it: result, evidence, what was not done, state, friction, and last
what needs the maintainer. Its reader acts on that message alone.
"Passed" without a command and its scope, or a run a reader can open, is
not evidence, and the report says plainly what was not run. Whoever passes
a report on first checks the hashes and runs it names.

**Long commands.** A session restart ends its background commands and
in-process subagents without a word. A command that can outlast the
session runs detached, writing its log and a result file that the next
session reads; waiting is done on that result, never in a `sleep` loop.
Long helper work goes to a separate agent, not an in-process subagent. A
host that runs several agents limits its heavy jobs, builds and suites,
to a few slots, and the tools queue for them.

## Running the roadmap

From several items a day, one session runs the roadmap and does no item
work; the [roadmap-manager skill](../.agents/skills/roadmap-manager/SKILL.md)
is its recipe. It starts items, each with a fresh agent in the item's
worktree given the brief; forms batches from the items reported complete
and names each integrator; orders gates so that two never contend for the
same hosts; and reports to the maintainer. It acts on reports, not
transcripts, and verifies a report's hashes and runs before relaying them.

The manager's context fills with reports it has already acted on, so it
works in generations, and `scripts/manager.py` keeps its memory outside
any session:

| step | command | what it does |
|---|---|---|
| begin | `python3 scripts/manager.py begin` | generation 1 and an empty ledger |
| start of a generation | `python3 scripts/manager.py brief` | the last handoff, the ledger, what is running, the reports not yet read, the open questions |
| acknowledge | `python3 scripts/manager.py read NAME` | marks an item's report read; until then every brief lists it |
| count | `python3 scripts/manager.py event TEXT` | records one handled event; says when the generation is due to hand over and when the ledger is over its budget |
| wait | `python3 scripts/manager.py wait` | returns when an item's state, a report, the token or a question's answer changed, naming it; exit 124 when nothing did |
| hand over | `python3 scripts/manager.py handoff FILE [--launch]` | checks the handoff's [form](../.agents/skills/roadmap-manager/handoff.md), advances the generation, writes the successor's first message |

A generation ends after a set number of events, `process.toml`'s
`manager.events`. The next one is the same session with its context
cleared, a fresh session given the brief, or an agent started by
`manager.launch`. The checked-in `.claude/settings.json` runs
`scripts/session_hook.py` at every session start, resume, clear and
compaction in Claude Code: in a session whose environment has
`ROADMAP_MANAGER=1` it prints the brief, and in an item's worktree it
prints `item.py resume`. Another harness runs those two commands itself.

Nothing depends on one agent's identity surviving a handoff. An item's
agent writes its report to its state directory as well as sending it, and
the manager waits on the disk rather than on a notification, so a
successor that no agent has ever heard of finds every report. The ledger
holds only what no tool records, within a line budget.

## Models and cost

Which model does a piece of work, and at what effort, is decided per role
and set explicitly; it is never whatever the spawning session happens to
run on. `process.toml` names the roles, the tier of model each takes and
its effort, and caps the effort of every agent. Which model a tier is
depends on a host's subscriptions and stays out of the repository, in
`process.local.toml`, which may set the tiers and the launch commands and
nothing else. `python3 scripts/item.py model [ROLE]` prints what a
role runs on here, and the launch commands take it from there.

| role | work | tier | effort |
|---|---|---|---|
| `manager` | running the roadmap | standard | medium |
| `item` | an item's main session | standard | medium |
| `design` | design decisions, hard debugging | standard | high |
| `stream` | an implementation stream with its own worktree | standard | medium |
| `review`, `verdict` | reviewing a change; the final judgement on a review | standard | medium; high |
| `prose` | text an end user reads | deep | low |
| `reading` | logs, transcripts, searches, mechanical edits | fast | high |
| `lookup`, `sorting` | lookups and conversions; classification needing judgement | small | low; high |

The rules that go with the table:

- Set the model and effort on every agent, stream and subagent started.
  A brief names the roles its reader may spawn.
- Reduce repeated orchestration, never reasoning effort, review depth or
  required checks. Raise effort one step, not past the cap, only when a
  result at the default was wrong or shallow, and say so in the report.
- The strongest tier is rationed to small contexts: a subagent with a
  brief and the passage, never a long-running or orchestrating session,
  which re-reads its whole context every turn.
- A session keeps its model and its account for the whole item. A change
  of either starts a new prompt cache, and the conversation so far is
  paid for again.
- Every turn re-reads the context, so batch independent tool calls in
  one turn, read the item and the rows it names rather than the roadmap
  whole, and start one fresh session per item from a short brief.
- A wait shorter than the prompt cache's lifetime keeps the cache; a
  longer one pays for the context again. A subagent's blocking wait stays
  under five minutes a call, a main session waits on a completion
  notification, and a session about to idle for more than an hour on the
  maintainer writes its state down and ends.

Revisit the table when a model generation changes or a measurement of
the project's own sessions disagrees with it; the table is a default, and
the measurement decides.

## Rules and the failure each prevents

Each rule is here for the failure it names. Keep it while the reason
holds, and say so in the commit when it no longer does.

- The roadmap does not narrate. A roadmap that tells each item's story
  grows past what a session can read; a `Done:` paragraph is a few lines,
  and the reasoning is in the commit and the decision.
- One gate per candidate, promotions in turn. Items that each gate alone
  pile up runs and gate again after every landing.
- The first push should pass. Run the affected checks on the merged tree
  before pushing it; when the gate fails on something a local check could
  have caught, add that check.
- A tool is tried on past cases before a live candidate depends on it.
- "Complete" names what was not run: the report asks for it, and its
  reader asks again.
- Numbers are reserved at the start, or parallel agents take the same one.
- Long work is detached and its state is on disk, or a restart silently
  loses it.
- Heavy jobs take slots, or a host with many agents building at once runs
  out of memory.
- A bound on a noisy measurement fails on noise. Judge by deterministic
  counts where they exist, and keep timing out of the gate's verdict
  unless a repeat confirms it.
- Read the clock, the hash and the run; do not write them from memory.
- A brief carries its rules itself, since nothing else reaches its
  reader.

## Changing the process

A project started from the template shares its history, so the
template's later changes arrive by a merge: `python3 scripts/template.py
update`, run as named work in its own worktree, merges them into whatever
the project has tuned and stops on a real conflict.
`template.py update --check` says from any checkout whether there is
anything to merge. A project's first update usually conflicts in
`README.md`, which every project rewrites: keep the project's text. A
merge that is clean in Git can still leave an item's text and its `Done:`
paragraph disagreeing, or keep a local workaround for something the
update fixed, so read the roadmap and `process.toml` after it. Named work that turns out to change nothing is ended
with `item.py finish NAME`, which accepts a branch that equals main.

The process is the product's too: a change to this file, `check.py`,
`scripts/item.py` or the skill is an item or named work, gates as a batch
of one, and is made between items, never underneath a running one, which
keeps the steps it started with. The exception is a fix for what blocks a
running item: it lands as named work, and the blocked item then merges
main. A new mechanical rule comes with a
control in `scripts/tests/` that shows its refusal firing. When a rule and
a tool disagree, that is friction: fix one of them in the same change.
