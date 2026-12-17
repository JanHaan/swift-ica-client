# Getting going in each environment

How to run the [process](process.md) under each agent harness and
orchestrator: a shell, Claude Code, Codex, Antigravity (`agy`), Paseo. The process itself is the same everywhere: the scripts and
the files on disk carry it, and an environment only decides how a session
is started and how it learns where it stands.

## Before any of them

- The tools need Python 3.11 or later and Git. `scripts/py` runs the
  host's `python3`, or the pinned environment's through `nix develop`
  where the host has none, as on NixOS; use it wherever these guides
  write `python3`, since an agent's shell keeps no environment between
  commands. The session hook goes through it too.
- An item's worktree is a sibling of the clone, `../CLONE-r1-10` for the
  item `R1.10`. A harness that returns to its starting directory after
  each command needs `cd WORKTREE &&` before each one; a session opened
  in the worktree does not.
- The tree must be committed once: `item.py` makes worktrees from the
  main branch.
- An item's state lives in the clone's Git directory, so everything that
  works on one item uses the same clone. With `project.remote` set, each
  host works from its own clone and the remote carries the promotion
  token, the reserved numbers and every item's state between them:
  `item.py status` lists the other hosts' items, and a manager on one
  host sees the reports written on another.
- `python3 check.py` should pass before the first item starts.

## A person at a shell

No harness is needed. One item, start to finish:

```sh
python3 scripts/item.py start R1.10      # prints the brief; work in the worktree it names
python3 scripts/item.py gate R1.10       # after closing the item and committing it
python3 scripts/item.py promote R1.10
python3 scripts/item.py finish R1.10     # from the main checkout
```

## Claude Code

It reads `CLAUDE.md` (the symlink to `AGENTS.md`), the two skills under
`.claude/skills/` and the hook in `.claude/settings.json`; accept the
project's hooks when it asks on first opening the checkout.

- **An item.** Run `python3 scripts/item.py start R1.10` in the main
  checkout, open a new session in the worktree it names, and paste the
  brief as the first message. The `change` skill orders the rest.
- **After a restart, a resume, a clear or a compaction** in an item's
  worktree, the hook prints `item.py resume` into the session.
- **The manager.** Start it in the main checkout with the variable that
  marks its session, run `python3 scripts/manager.py begin` once, and
  select the `roadmap-manager` skill:

  ```sh
  ROADMAP_MANAGER=1 claude
  ```

  To hand over, it runs `manager.py handoff FILE` and you type `/clear`:
  the hook prints the next generation's brief. A compaction is survived
  the same way.
- Background commands and in-process subagents end with the session;
  give long work to a separate session or agent.

## Codex

It reads `AGENTS.md`, discovers both skills under `.agents/skills/`, and
runs the same session hook from `.codex/hooks.json`. Codex loads a
project's hooks only once they are trusted: open the checkout, run
`/hooks`, and review and trust the definition; an untrusted or changed
hook is skipped without a word in the session.

- **An item.** After `python3 scripts/item.py start R1.10`, start a
  session in the worktree with the brief as its prompt, interactively or
  headless:

  ```sh
  codex -C ../project-r1-10 "$(cat "$(git rev-parse --git-common-dir)/items/R1.10/brief.md")"
  codex exec -C ../project-r1-10 "$(cat "$(git rev-parse --git-common-dir)/items/R1.10/brief.md")"
  ```

- **Starting in an empty directory.** The sandbox shows protected,
  empty `.git`, `.agents` and `.codex` entries in the working directory
  that are not on disk, so `git clone URL .` is refused as "not an empty
  directory" until it runs with approval, outside the sandbox.
- **Nix.** Inside the sandbox `nix develop` cannot reach the Nix daemon
  or write its fetcher cache, so on a host without a system Python every
  call of the tools needs approval. Run such a host's Codex sessions
  with full access, or give them a `python3` on `PATH`.
- **The sandbox.** Under Codex's workspace sandbox a session in a
  worktree cannot write the clone's Git directory, which holds the
  worktree's own index and the item's state: `git add`, `git commit`,
  `item.py note` and the report file all fail with "Read-only file
  system". Give the session that directory as a further writable root,
  `--add-dir "$(git rev-parse --path-format=absolute --git-common-dir)"`,
  and check with a first `git commit` that it took; otherwise run the
  item without the sandbox.
- **After a resume, a clear or a compaction** the hook prints
  `item.py resume` into the session as developer context.
- **The manager.** `ROADMAP_MANAGER=1 codex` in the main checkout, then
  `python3 scripts/manager.py begin` and the `roadmap-manager` skill. If
  the session's first context does not show the manager's brief after a
  clear, the hook did not see the variable: run `python3
  scripts/manager.py brief` yourself, which the skill says to do first
  in any case.
- `AGENTS.md` is held under 24 KiB so that it fits Codex's default
  instruction budget with room for a host's own instructions.

## Antigravity (`agy`)

It reads `AGENTS.md`, discovers both skills under `.agents/skills/`, and
runs the session hook from `.agents/hooks.json` (which calls
`scripts/session_hook.py --format agy` and returns `injectSteps` JSON on
`SessionStart`).

- **An item.** After `python3 scripts/item.py start R1.10`, start a
  session in the item's worktree with the brief as its prompt,
  interactively (`-i`) or headless (`-p`):

  ```sh
  cd ../project-r1-10 && agy -p --mode auto --model MODEL --effort medium \
      "$(cat "$(git rev-parse --git-common-dir)/items/R1.10/brief.md")"
  ```

- **The manager.** `ROADMAP_MANAGER=1 agy` in the main checkout, then
  `python3 scripts/manager.py begin` and the `roadmap-manager` skill.
  When handing over, `paseo-hubbish`'s `reset_self` is Claude-only, so
  an `agy` manager hands over by starting a successor (`manager.py
  handoff FILE --launch`, or `create_agent`) or opening a new
  conversation with the brief file.
- **Under Paseo.** Pass `--provider antigravity/MODEL --thinking EFFORT
  --mode auto` (or `provider: "antigravity"` to `create_agent`).

## Paseo

Paseo's own CLI is enough; no plugin is needed.

- **An item.** After `item.py start`, start one agent in the item's
  worktree with the brief as its prompt:

  ```sh
  env -u PASEO_AGENT_CWD -u PASEO_WORKSPACE_ID -u PASEO_AGENT_ID \
      paseo run --no-wait --cwd ../project-r1-10 --title R1.10 \
      "$(cat "$(git rev-parse --git-common-dir)/items/R1.10/brief.md")"
  ```

  A new agent without `--cwd` shares the caller's checkout and isolates
  nothing. Started from inside another Paseo agent, the caller's own
  `PASEO_AGENT_CWD`, `PASEO_WORKSPACE_ID` and `PASEO_AGENT_ID` win over
  `--cwd` unless unset as above; check the new agent's directory with
  `paseo inspect ID`. Unsetting `PASEO_AGENT_ID` detaches the agent so
  it is not grouped as a subagent and sends no notifications. Where the
  Paseo MCP is loaded, `create_agent` with `cwd: WORKTREE` both isolates
  the worktree and keeps the parent link and notifications.
- **The manager.** Start it as an agent in the main checkout with
  `--env ROADMAP_MANAGER=1` and the prompt "Run `python3
  scripts/manager.py begin` and follow the roadmap-manager skill." Set
  `process.local.toml`'s `[manager] launch` to the `paseo run` line
  given in `process.local.toml.example`; `manager.py handoff FILE
  --launch` then starts each next generation as a new agent, and the old
  one ends.
- **Waiting.** The manager runs `python3 scripts/manager.py wait --forever`
  in the background rather than relying on notifications alone: a
  successor has a new agent id, and notifications from background-work
  waits are progress lines rather than reports.

## Paseo with an in-place reset tool

Where the orchestrator gives an agent a tool that replaces its own
conversation and keeps its identity, as the `paseo-hubbish` plugin's
`reset_self` does (Claude agents only), use it for the manager's
handover instead of a successor agent: run `python3 scripts/manager.py
handoff FILE`, then call the reset with the content of the brief file
that command names. The agent id stays, so the agents it started keep
notifying it. Treat a notification as a reason to look and
`manager.py wait` and the reports on disk as what happened. Agents on
other hosts are created with an explicit `cwd` in that host's own clone.
Where the `asyncquestions` MCP (`ask_async`) is loaded, agents also post
maintainer questions to the inbox with `ref` set to the `Q-N` id while
keeping `roadmap/questions/Q-N.md` as the repository record.

## Another harness

Any harness that reads `AGENTS.md` and can run shell commands works: the
skills' source is under `.agents/skills/`, and a harness that does not
discover skills is pointed at `.agents/skills/change/SKILL.md` in its
first message. Without session hooks, the session runs the hook's two
commands itself, which both skills tell it to do first:

```sh
python3 scripts/item.py resume           # in an item's worktree
python3 scripts/manager.py brief         # as the manager
```

For an orchestrator that starts agents from a command line, set
`manager.launch` to that command, with `{prompt}` for the file holding
the first message and `{cwd}` for the main checkout.

## Single-host agents with SSH

Running all agents on one host and reaching other machines (a Mac, a
hardware rig, another architecture) over plain SSH avoids cross-host
agent plugins and remote state synchronization. Declare each peer under
`[hosts.<name>]` in the untracked `process.local.toml` (see
`process.local.toml.example`), then use `scripts/remote.py`:

```sh
python3 scripts/remote.py list
python3 scripts/remote.py check mac
python3 scripts/remote.py run mac --sync -- ./scripts/test-darwin.sh
python3 scripts/remote.py clean mac
```

`--sync` pushes the local commit to `refs/remote-run/<tag>` on the
remote checkout using Git's delta transfer, checks it out detached in a
sibling worktree there (`<checkout>-remote-<tag>`), verifies that the
remote `HEAD` matches the local commit, runs the command inside it, and
returns the remote exit status unchanged. The remote host's own main
branch and working tree are left untouched.

## Models on this host

Copy `process.local.toml.example` to `process.local.toml` in the main
checkout and name the model each tier is on this host, spelled as your
launcher wants it. `python3 scripts/item.py model` then lists what every
role runs on, `item.py start ITEM --launch` starts the item's agent on
the `item` role's model with the `[launch]` command you set there,
`item.py review NAME --launch` starts a reviewer on the `second` tier,
meant for a model of another provider than the one that writes (when
that provider cannot be reached, start the reviewer by hand on the
standard tier with the brief `item.py review NAME` prints, and say so in
the report), and
`manager.py handoff FILE --launch` does the same for the manager. The
file is ignored by Git: accounts, plans and model names stay on the host.
[Models and cost](process.md#models-and-cost) says which role does what.

## Enforcing promotion on GitHub

By default the rules are held by the tools: nothing stops a push to main
that did not go through `item.py promote`. To have GitHub refuse one,
protect the main branch: require the `gate` status check to pass and
disallow force pushes. A candidate's branch is pushed first, the workflow
runs on its head, and `item.py promote` then pushes that same commit to
main, which GitHub accepts because the commit already carries the passed
check. A commit that never ran the gate is refused. Keep this optional:
it ties the project to one forge, and the local gate record remains what
`promote` itself checks.

## What is the same everywhere

- One item, one fresh agent, its first message the brief.
- The agent ends with the report, sent and also written to its state
  directory.
- A question for the maintainer is a file with its default, however the
  environment notifies the maintainer of it.
- Nothing waits in a `sleep` loop, and nothing a successor needs is only
  in a conversation.
