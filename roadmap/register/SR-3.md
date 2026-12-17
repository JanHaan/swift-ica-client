---
kind: usability
family: Process
status: open
opened: 2026-12-09
activation: When an item is first run under a sandboxing harness; a change to where `scripts/item.py` keeps its state or to `docs/environments.md`'s Codex section.
effort: S
impact: M
count: 0
---

Under Codex's workspace sandbox a session in an item's worktree cannot write the clone's Git directory: `git add` and `git commit` fail on the worktree's index lock, and the journal, the gate records and the report file under `items/` cannot be written. The guide tells the launcher to add that directory as a writable root, which was not tried in a live session; the denial itself was reproduced with `codex sandbox`, and a live Codex session under Paseo's default permissions carried an item only by having each Git and tool command approved.

Completion: An item carried start to finish by a sandboxed Codex session with the documented launch line, or the state moved to where a sandboxed worktree session can write it.
