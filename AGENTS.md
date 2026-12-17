# AGENTS.md

Guidance for coding agents working in this repository. `CLAUDE.md` is a
symlink to this file, so every harness reads the same text; edit this one.
`check.py` holds it to a byte budget: move detail to its maintained
reference when it grows.

Read [the loop](docs/process.md#the-loop) before implementation work and
[closing an item](docs/process.md#closing-an-item) before declaring one
complete. The [change skill](.agents/skills/change/SKILL.md) puts the
steps in order, and `scripts/item.py` runs the mechanical ones and keeps
an item's state on disk for a reopened session. These rules apply whether
or not a skill is selected.

## Repository state

ICAViewer is a native Swift client for published Windows apps on macOS. See [capabilities](docs/capabilities.md) and the [manual](manual/README.md).

## Commands

```sh
scripts/py check.py                      # python3, or the pinned environment's where the host has none
python3 check.py                         # every document invariant
python3 check.py --generate              # rewrite the generated pages
python3 -m unittest discover -s scripts/tests
python3 scripts/item.py status           # what is running, and the current item
python3 scripts/item.py resume ITEM      # where an item stands, after any reopen
python3 scripts/next_id.py --help        # decision, row and question numbers
python3 scripts/manager.py brief         # the roadmap manager's starting context
python3 scripts/item.py review ITEM      # what a reviewer of the item is asked
python3 scripts/remote.py list           # SSH peers configured in process.local.toml
python3 scripts/template.py update       # merge the template's later changes
```

On macOS with Swift 6, run `swift build` and `swift test`. Select one test with `swift test --filter createLateTitleOwnerPopupDestroy`.

## Sources of truth

Use the repository's documents in this order:

1. `SPEC.md` decides what the product does.
2. `docs/decisions/` holds every rule that was a choice, with the
   alternative and what pins it. Read the decision before reviving an
   idea it rejected; supersede it with a new one rather than editing it.
3. `ROADMAP.md` is the sole authority for open work, with the register
   under `roadmap/register/`, the maintainer's open decisions under
   `roadmap/questions/` and the inputs under `roadmap/inputs/`. Do not
   create a parallel TODO list anywhere, and cite an item, row or question
   only there.
4. `handoff.md` gives the design principles that are not reversed without
   new evidence.
5. `docs/capabilities.md` is the derived inventory of what the product
   does today; edit the entry a change affects rather than appending.
6. `check.py` holds the cheap textual invariants across all of them.
   Extend it, with a control, when a new one can be checked mechanically.

## Working rules

- Work only in your item's worktree, on its branch. At the start, check
  that `pwd` and the branch are the brief's and that
  `git merge-base HEAD BASE` prints the brief's base.
- Batch independent reads and searches in one step. Run the exact tests
  for what you changed, in one invocation; say of every run what its scope
  was. No complete local suite is required before a commit: the gate
  runs it once on the candidate.
- Never pipe a check through a filter that hides its failure status, and
  never wait in a `sleep` loop. A command that may outlast the session
  runs detached with a log and a result file.
- Write a decision or a finding into the journal as you make it,
  `python3 scripts/item.py note ITEM TEXT`.
- After any documentation edit run `python3 check.py`, then read the
  prose against what it describes: the check is mechanical.
- Take numbers from `python3 scripts/next_id.py`, never by looking at the
  directory.
- Set the model and effort on every subagent or agent you start, by its
  role: `python3 scripts/item.py model ROLE`. Never let one inherit yours.
- Do not touch another session's branch, worktree or resources; an idle
  session has not released them.
- Do not change a version or release designation, and do not publish,
  without the maintainer's explicit word.

## Questions do not stop the work

A decision that is the maintainer's is a question file
(`python3 scripts/next_id.py --question --file --asked-by ITEM`), never
only a line in a report. State the default you take, carry on with it and
with everything the answer cannot change. A stated default is not
approval for an action that needs the answer.

## Friction is a finding

Record what a newcomer could not have guessed, a workaround, an unhelpful
refusal, having to read source to use a tool, or documentation that
disagrees with a tool. Fix it in the item and name it in the commit, or,
when it outlives the item, file a `usability` row
(`python3 scripts/next_id.py --row --file`) and name the row in your
report. [The register and friction](docs/process.md#the-register-and-friction)
says more.

## Ending

End with one message in [the report form](.agents/skills/change/report.md):
what exists and where, the evidence a reader can check, what was not done
or not run, where the state is, friction, and last what needs the
maintainer.

## Design constraints

Preserve native Mac window behavior and keep private session captures out of Git. For authentication or untrusted protocol input changes, add a fresh read-only Codex review alongside the Claude review.
