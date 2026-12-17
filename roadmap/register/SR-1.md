---
kind: limit
family: Process
status: open
opened: 2026-12-09
activation: When a CI provider's runs, rather than a local run, are to be the evidence a promotion needs; a change to `scripts/item.py`'s `cmd_gate` or `passing_gate`.
effort: M
impact: M
count: 0
---

`scripts/item.py gate` runs `process.toml`'s gate commands on the host it is called on and records the pass by tree; it reads no CI run. A project whose gate needs hosts the agent's machine does not have, other operating systems or hardware, has no way to make those lanes the promotion's evidence, and the CI workflow's result is checked by eye.

Completion: `item.py gate` records a named CI run of the head's tree, with every required job passed, as the pass `promote` asks for, with a watch that returns at the first failed job.
