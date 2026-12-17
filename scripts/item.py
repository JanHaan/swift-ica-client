#!/usr/bin/env python3
"""Carry a roadmap item through the steps that need no judgement.

    item.py start ITEM [--base REV] [--launch]   worktree, branch, reserved numbers, brief
    item.py start NAME --work TEXT           the same for work that is no roadmap item
    item.py resume [NAME]                    where the work stands, after any reopen
    item.py note NAME TEXT                   a dated line in the journal
    item.py status                           every running item, the token, the pointer
    item.py gate NAME [--again]              run the gate on the head, record it by tree
    item.py batch form NAME --integrator WHO
    item.py batch add|drop NAME MEMBER ...
    item.py batch list
    item.py merge-main NAME                  take the token, merge main into the branch
    item.py promote NAME [--dry-run] [--maintainer]
    item.py finish NAME                      remove worktree and branch, keep the state
    item.py queue [--release NAME]           the promotion token
    item.py review NAME [--launch]           what a reviewer is asked; start one
    item.py review NAME --commit SHA --by WHO --pass|--fail [--findings FILE]   record a review's verdict
    item.py report NAME                      a draft of the report
    item.py model [ROLE]                     the model and effort a role runs on, on this host

The state is kept under the clone's common Git directory, items/NAME/,
shared by every worktree of the clone and outside every tree, so a
reopened session loses nothing.  docs/process.md says what each step is
for; this refuses what that text forbids and says what to do instead.
"""

from __future__ import annotations

import argparse
import datetime
import json
import re
import shlex
import shutil
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import projectlib as lib  # noqa: E402
import sharedstate  # noqa: E402
from projectlib import git  # noqa: E402

KINDS_OF_ID = {"decision": lib.DECISION_DIR, "row": lib.REGISTER_DIR, "question": lib.QUESTION_DIR}


class Refusal(Exception):
    """A step the rules do not allow; its text says what to do instead."""


def now() -> str:
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%MZ")


class Clone:
    def __init__(self, cwd: Path):
        self.cwd = cwd
        self.common = Path(git("rev-parse", "--path-format=absolute", "--git-common-dir", cwd=cwd))
        self.main_checkout = Path(git("worktree", "list", "--porcelain", cwd=cwd).splitlines()[0].split(" ", 1)[1])
        self.config = lib.load_config(self.main_checkout)
        self.items = self.common / "items"
        self.lock = lib.Lock(self.common)
        self.main = self.config["project"]["main"]
        self.remote = self.config["project"]["remote"]
        # With a remote, the token, the numbers and each item's state are shared through it.
        self.shared = sharedstate.Shared(self.main_checkout, self.common, self.remote) if self.remote else None
        self.dirty = set()

    # ---- state

    def state_path(self, name: str) -> Path:
        return self.items / name / "state.json"

    def home(self, name: str) -> Path:
        """An item's state directory: the running one, or the kept one once it is finished."""
        done = self.items / "done" / name
        return done if done.is_dir() and not (self.items / name).is_dir() else self.items / name

    def load(self, name: str, finished: bool = False) -> dict:
        path = self.state_path(name)
        if not path.exists():
            done = self.items / "done" / name / "state.json"
            if done.exists() and finished:  # reading a finished item is always allowed
                return {**json.loads(done.read_text()), "finished": True}
            if done.exists():
                raise Refusal(f"{name} is finished; its state is kept in {done.parent}")
            raise Refusal(f"no running item, work or batch is named {name}; `item.py status` lists them")
        return json.loads(path.read_text())

    def save(self, state: dict) -> None:
        path = self.state_path(state["name"])
        path.parent.mkdir(parents=True, exist_ok=True)
        state.setdefault("clone", self.shared.me if self.shared else str(self.main_checkout))
        path.write_text(json.dumps(state, indent=2) + "\n")
        self.dirty.add(state["name"])

    def publish(self) -> None:
        """Once a command: what it changed, for the other clones to read."""
        if self.shared:
            for name in self.dirty:
                if (self.items / name).is_dir():
                    self.shared.publish(f"items/{name}", self.items / name)
        self.dirty.clear()

    def others(self) -> list:
        """The running items of other clones, as the remote last had them."""
        if not self.shared:
            return []
        self.shared.fetch_others()
        return [json.loads(path.read_text()) for path in sorted(self.items.glob("remote/*/state.json"))]

    def live(self) -> list:
        if not self.items.is_dir():
            return []
        return [json.loads(path.read_text()) for path in sorted(self.items.glob("*/state.json"))
                if path.parent.name != "done"]

    def every_state(self) -> list:
        done = [json.loads(path.read_text()) for path in sorted(self.items.glob("done/*/state.json"))]
        return self.live() + done

    def note(self, name: str, text: str) -> None:
        journal = self.items / name / "journal.md"
        journal.parent.mkdir(parents=True, exist_ok=True)
        with journal.open("a") as handle:
            handle.write(f"- {now()} {text}\n")
        self.dirty.add(name)

    def from_cwd(self) -> str:
        here = self.cwd.resolve()
        for state in self.live():
            tree = Path(state["worktree"])
            if here == tree or tree in here.parents:
                return state["name"]
        raise Refusal("this directory is no running item's worktree; name the item")

    # ---- git

    def base_ref(self) -> str:
        if self.remote:
            git("fetch", self.remote, cwd=self.main_checkout)
            return f"{self.remote}/{self.main}"
        return self.main

    def clean(self, tree: Path) -> bool:
        return git("status", "--porcelain", cwd=tree) == ""

    def head(self, tree: Path) -> str:
        return git("rev-parse", "HEAD", cwd=tree)

    def tree_of(self, commit: str) -> str:
        return git("rev-parse", f"{commit}^{{tree}}", cwd=self.main_checkout)

    def is_ancestor(self, older: str, newer: str) -> bool:
        result = subprocess.run(["git", "merge-base", "--is-ancestor", older, newer],
                                cwd=self.main_checkout, capture_output=True)
        return result.returncode == 0

    def roadmap_at(self, ref: str) -> lib.Roadmap:
        return lib.parse_roadmap(git("show", f"{ref}:{lib.ROADMAP}", cwd=self.main_checkout), self.config)

    def changed_paths(self, base: str, head: str) -> list:
        return [p for p in git("diff", "--name-only", f"{base}...{head}", cwd=self.main_checkout).split("\n") if p]

    def gates_alone(self, state: dict) -> bool:
        """A change to the gate's own machinery is its own candidate."""
        head = git("rev-parse", state["branch"], cwd=self.main_checkout)
        paths = self.changed_paths(state["base"], head)
        return any(path.startswith(prefix) for path in paths for prefix in self.config["gate"]["alone"])

    # ---- the promotion token

    def queue(self) -> dict:
        if self.shared:
            held = self.shared.holder()
            return held or {"holder": None, "since": None}
        path = self.items / "queue.json"
        return json.loads(path.read_text()) if path.exists() else {"holder": None, "since": None}

    def set_holder(self, holder, why: str) -> None:
        self.items.mkdir(parents=True, exist_ok=True)
        if not self.shared:
            (self.items / "queue.json").write_text(json.dumps({"holder": holder, "since": now()}) + "\n")
        with (self.items / "queue-history.jsonl").open("a") as handle:
            handle.write(json.dumps({"at": now(), "holder": holder, "why": why}) + "\n")

    def held_by(self, held: dict) -> Refusal:
        where = f" in {held['clone']}" if held.get("clone") else ""
        return Refusal(
            f"{held['holder']}{where} holds the promotion token since {held['since']}: promotions take turns, so "
            f"a candidate never gates against a main that moves under it.  Carry on with other work and try again "
            f"once `item.py queue` shows it free; `item.py queue --release {held['holder']}` is its holder's to run")

    def take_token(self, name: str, why: str) -> None:
        if self.shared:
            held = self.shared.take(name, why, now())
            if held:
                raise self.held_by(held)
            self.set_holder(name, why)
            return
        held = self.queue()
        if held["holder"] == name:
            return
        if held["holder"] and self.state_path(held["holder"]).exists():
            raise self.held_by(held)
        self.set_holder(name, why)

    def release_token(self, name: str, why: str, anyone: bool = False) -> None:
        if self.shared:
            if self.shared.release(name, anyone):
                self.set_holder(None, why)
        elif self.queue()["holder"] == name:
            self.set_holder(None, why)


# -------------------------------------------------------------- numbers


def highest_at(clone: Clone, ref: str, directory: str, prefix: str | None = None) -> int:
    listed = git("ls-tree", "--name-only", f"{ref}:{directory}", cwd=clone.main_checkout, check=False)
    pattern = rf"^{re.escape(prefix)}(\d+)\.md$" if prefix else r"^[A-Z]+-?(\d+)\.md$"
    numbers = [int(m.group(1)) for m in re.finditer(pattern, listed, re.M)]
    return max(numbers, default=0)


def reserve(clone: Clone, base: str) -> dict:
    """A block of each kind of number that no other item of the clone,
    running or finished, holds and the base does not use."""
    size = clone.config["ids"]["block"]
    prefixes = {"decision": lib.decision_prefix(clone.config), "row": "SR-", "question": "Q-"}
    tops = {}
    for kind, directory in KINDS_OF_ID.items():
        top = highest_at(clone, base, directory, prefix=prefixes[kind])
        for state in clone.every_state():
            top = max(top, state.get("reserved", {}).get(kind, [0, 0])[1])
        tops[kind] = max(top, lib.claims(clone.common).get(kind, 0))
    if clone.shared:  # agreed with every other clone on the remote
        return clone.shared.reserve(tops, {kind: size for kind in tops})
    return {kind: [top + 1, top + size] for kind, top in tops.items()}


# ---------------------------------------------------------------- steps


def slug(name: str) -> str:
    return name.lower().replace(".", "-")


def brief(clone: Clone, state: dict, text: str) -> str:
    beside = [s["name"] for s in clone.live() if s["name"] != state["name"] and s["kind"] != "batch"]
    reserved = state["reserved"]
    alone = not clone.config["process"]["batches"]
    ending = (
        "gate it (`item.py gate`), promote it (`item.py promote`) and finish it (`item.py finish`)"
        if alone else
        "report its branch and head; a batch takes it, and you leave the branch alone from then on"
    )
    dprefix = lib.decision_prefix(clone.config)
    return f"""# Brief: {state['name']}

You carry {state['name']} from here to its report.  Read AGENTS.md, then
the change skill (.agents/skills/change/SKILL.md); this brief is the rest
of what you need, and nothing in another conversation is.

- Worktree: {state['worktree']}  (work only here)
- Branch: {state['branch']}, from {state['base']}
  Check first: `git merge-base HEAD {state['base']}` prints that commit.
- Reserved numbers: decisions {dprefix}{reserved['decision'][0]} to {dprefix}{reserved['decision'][1]}, rows SR-{reserved['row'][0]} to SR-{reserved['row'][1]}, questions Q-{reserved['question'][0]} to Q-{reserved['question'][1]};
  `python3 scripts/next_id.py` gives them out.
- Running beside you: {', '.join(beside) or 'nothing'}.  Coordinate shared ground with its owner.
- State and journal: {clone.items / state['name']}
  `python3 scripts/item.py resume {state['name']}` after any reopen;
  `python3 scripts/item.py note {state['name']} TEXT` for every decision and finding as you make it.

## Models

Set the model and effort on every subagent, stream or agent you start;
never let one inherit yours by default.  `python3 scripts/item.py model
ROLE` says what a role runs on here, and `item.py model` lists the roles.
Raise effort one step, never past the cap, only when a result at the
default was wrong or shallow, and say so in your report.

## The work

{text.strip()}

## How it ends

Check it with the exact tests for what it touches, close it by the
checklist in docs/process.md, commit it complete on its branch, then
{ending}.
End with one message in the report form (.agents/skills/change/report.md),
and write the same text to {clone.items / state['name'] / 'report.md'} before you
finish the item (finish keeps that directory under items/done/): whoever
runs the roadmap may be a later session than the one that started you, and
reads it there.  That file is yours alone to write.
A decision that is the maintainer's is a question file, never only a line
in the report: carry on with its default and with everything its answer
cannot change.
"""


def cmd_start(clone: Clone, args) -> None:
    name = args.name
    is_item = bool(lib.ITEM_RE.fullmatch(name))
    if not is_item and not args.work:
        raise Refusal(f"{name} is no item identity; work that is no roadmap item is started with --work TEXT")
    if not is_item and not re.fullmatch(r"[a-z][a-z0-9-]*", name):
        raise Refusal("work that is no item takes a lower-case name, letters, digits and hyphens")
    if clone.state_path(name).exists() or (clone.items / "done" / name).exists():
        raise Refusal(f"{name} was already started; `item.py resume {name}` says where it stands")
    base_ref = args.base or clone.base_ref()
    base = git("rev-parse", base_ref, cwd=clone.main_checkout)
    text = args.work or ""
    if is_item:
        roadmap = clone.roadmap_at(base)
        item = roadmap.items.get(name)
        if item is None or item.retired:
            raise Refusal(f"the roadmap at {base_ref} holds no live item {name}")
        if item.status == "complete":
            raise Refusal(f"{name} is complete")
        if not roadmap.ready(item):
            waiting = [dep for dep in item.depends if roadmap.items[dep].status != "complete"]
            raise Refusal(f"{name} waits for {', '.join(waiting)}, not complete at {base_ref}")
        text = f"### {name} — {item.title}\n\n{item.text}".replace("Status: planned", "Status: active", 1)
    branch = slug(name)
    worktree = clone.main_checkout.parent / f"{clone.main_checkout.name}-{branch}"
    if worktree.exists():
        raise Refusal(f"{worktree} already exists; remove it or adopt its work by hand")
    state = {
        "name": name,
        "kind": "item" if is_item else "work",
        "worktree": str(worktree),
        "branch": branch,
        "base": base,
        "started": now(),
        "reserved": reserve(clone, base),
        "gates": [],
    }
    git("worktree", "add", "-b", branch, str(worktree), base, cwd=clone.main_checkout)
    if is_item:
        path = worktree / lib.ROADMAP
        path.write_text(lib.set_status(path.read_text(), name, "active"))
        git("commit", "-q", "-m", f"{name}: started", "--", lib.ROADMAP, cwd=worktree)
    clone.save(state)
    words = brief(clone, state, text)
    (clone.items / name / "brief.md").write_text(words)
    clone.note(name, f"started from {base[:12]} in {worktree}")
    print(words)
    tier, model, effort = lib.role_model(clone.config, "item")
    template = clone.config.get("launch", {}).get("item", "")
    print(f"its agent runs on the item role's model: {model or 'tier ' + tier + ' (not set on this host)'}, "
          f"effort {effort}", file=sys.stderr)
    if args.launch:
        if not template:
            raise Refusal("the item is started, but [launch] item is empty: set it in process.local.toml, or start "
                          f"the agent by hand in {worktree} with {clone.items / name / 'brief.md'} as its first message")
        clone.lock.release()  # the agent may run for hours
        command = template.format(prompt=shlex.quote(str(clone.items / name / "brief.md")),
                                  cwd=shlex.quote(str(worktree)), name=shlex.quote(name),
                                  model=shlex.quote(model), effort=shlex.quote(effort))
        result = subprocess.run(command, shell=True, cwd=worktree)
        if result.returncode != 0:
            raise Refusal(f"the item is started, but its launch command failed ({result.returncode}): {command}")
        clone.note(name, "agent launched")


def next_step(clone: Clone, state: dict) -> str:
    tree = Path(state["worktree"])
    name = state["name"]
    if state.get("finished"):
        return f"nothing: it is finished, and its state, logs and report are kept in {clone.home(name)}"
    if not tree.exists():
        return f"the worktree is gone; `item.py finish {name}` if the work landed, else restore it"
    if state.get("promoted"):
        return f"`item.py finish {name}`"
    if state.get("batch"):
        return f"in {state['batch']}: leave the branch alone until that batch reports"
    if not clone.clean(tree):
        return "uncommitted changes: finish and commit the work"
    head = clone.head(tree)
    passed = passing_gate(clone, clone.tree_of(head))
    complete = state["kind"] != "item" or getattr(
        lib.parse_roadmap((tree / lib.ROADMAP).read_text(), clone.config).items.get(name), "status", "") == "complete"
    main_ref = f"{clone.remote}/{clone.main}" if clone.remote else clone.main
    if complete and not clone.is_ancestor(main_ref, head):  # a pass on this tree could not be promoted
        return (f"{clone.main} moved since this branch took it: `item.py merge-main {name}`, then review where "
                "required and gate the merged tree")
    if state["kind"] == "batch":
        if not state["members"]:
            return f"`item.py batch add {name} MEMBER ...`"
        return f"`item.py promote {name}`" if passed else f"`item.py gate {name}`"
    if state["kind"] == "item":
        item = lib.parse_roadmap((tree / lib.ROADMAP).read_text(), clone.config).items.get(name)
        if item and item.status != "complete":
            return "work, then close the item by docs/process.md's checklist and commit it complete"
    if head == state["base"]:
        return "no commits yet: finish and commit the work"
    if review_reason(clone, state, head) and not passing_review(clone, state, head):
        return f"committed complete; it needs a review: `item.py review {name}`"
    if clone.config["process"]["batches"] and not clone.gates_alone(state):
        return "committed complete: report the branch and head; a batch takes it"
    return f"`item.py promote {name}`" if passed else f"`item.py gate {name}`"


def cmd_resume(clone: Clone, args) -> None:
    name = args.name or clone.from_cwd()
    state = clone.load(name, finished=True)
    tree = Path(state["worktree"])
    print(f"{name} ({state['kind']}), started {state['started']}{', finished' if state.get('finished') else ''}")
    print(f"  worktree: {tree}{'' if tree.exists() else '  (missing)'}")
    if tree.exists():
        print(f"  branch:   {state['branch']} at {clone.head(tree)[:12]}, "
              f"{'clean' if clone.clean(tree) else 'with uncommitted changes'}")
    for kind, (low, high) in state.get("reserved", {}).items():
        print(f"  reserved {kind}s: {low} to {high}")
    if state["kind"] == "batch":
        print(f"  integrator: {state['integrator']}; members: "
              + (", ".join(f"{m['name']}@{m['head'][:12]}" for m in state["members"]) or "none"))
    for run in state["gates"]:
        print(f"  gate: {'passed' if run['passed'] else 'FAILED'} on {run['commit'][:12]} "
              f"(tree {run['tree'][:12]}) at {run['at']}, log {run['log']}")
    journal = clone.home(name) / "journal.md"
    if journal.exists():
        print("  journal, last lines:")
        for line in journal.read_text().splitlines()[-8:]:
            print(f"    {line}")
    print(f"  next: {next_step(clone, state)}")


def cmd_note(clone: Clone, args) -> None:
    clone.load(args.name)
    clone.note(args.name, " ".join(args.text))


def cmd_status(clone: Clone, args) -> None:
    live = clone.live()
    if not live:
        print("nothing is running in this clone")
    for state in live:
        reported = "  [reported]" if (clone.items / state["name"] / "report.md").exists() else ""
        print(f"{state['name']:<12} {state['kind']:<6} {state['branch']:<16} next: {next_step(clone, state)}{reported}")
    for state in clone.others():
        reported = "  [reported]" if (clone.items / "remote" / state["name"] / "report.md").exists() else ""
        print(f"{state['name']:<12} {state['kind']:<6} {state['branch']:<16} in {state.get('clone', 'another clone')}"
              f"{reported}")
    holder = clone.queue()["holder"]
    print(f"promotion token: {holder or 'free'}")
    roadmap = lib.parse_roadmap((clone.main_checkout / lib.ROADMAP).read_text(), clone.config)
    running = {state["name"] for state in live}
    for item in roadmap.items.values():  # an item is active on its own branch before main says so
        if item.identity in running and item.status == "planned":
            item.statuses = ["active"]
    pointer = roadmap.pointer()
    if pointer:
        form = "Current roadmap work" if pointer.status == "active" else "Next roadmap item"
        print(f"{form}: {pointer.identity} — {pointer.title}")
    else:
        print("the roadmap has no item ready to start")


def passing_gate(clone: Clone, tree: str):
    """A recorded pass on this exact tree, whichever name ran it: the same
    bytes need no second run, and nothing else counts as the same.  The
    gate's commands are part of the tree, so the same tree ran the same
    gate."""
    for state in clone.every_state():
        for run in state.get("gates", []):
            if run["tree"] == tree and run["passed"]:
                return run
    return None


def cmd_gate(clone: Clone, args) -> None:
    state = clone.load(args.name)
    tree = Path(state["worktree"])
    if state.get("batch"):
        raise Refusal(f"{args.name} is in {state['batch']}, whose gate is its evidence")
    if state["kind"] != "batch" and clone.config["process"]["batches"] and not clone.gates_alone(state):
        raise Refusal(
            f"{args.name} does not gate alone: the complete gate belongs to a batch.  Check it with the exact "
            f"tests for what it touches, commit it complete and report it"
        )
    if not clone.clean(tree):
        raise Refusal("the worktree has uncommitted changes; the gate runs on a commit")
    commit = clone.head(tree)
    tree_hash = clone.tree_of(commit)
    earlier = passing_gate(clone, tree_hash)
    if earlier and not args.again:
        print(f"this tree already passed the gate on {earlier['commit'][:12]} at {earlier['at']} "
              f"(log {earlier['log']}); --again runs it anyway")
        return
    runs = clone.items / args.name / "runs"
    runs.mkdir(parents=True, exist_ok=True)
    log = runs / f"gate-{commit[:12]}-{len(state['gates']) + 1}.log"
    # The candidate's own gate, from its tree and nothing outside it: a
    # change that adds a check is held to that check.
    commands = lib.load_config(tree, local=False)["gate"]["commands"]
    if not commands:
        raise Refusal("the candidate's process.toml names no gate command")
    clone.lock.release()  # a gate may run for hours; the state is written under the lock again
    passed = True
    with log.open("w") as handle:
        for command in commands:
            handle.write(f"$ {command}\n")
            handle.flush()
            result = subprocess.run(command, shell=True, cwd=tree, stdout=handle, stderr=subprocess.STDOUT)
            handle.write(f"[exit {result.returncode}]\n")
            if result.returncode != 0:
                passed = False
                print(f"gate FAILED at `{command}` (exit {result.returncode}); read {log}")
                break
    clone.lock.acquire()
    state = clone.load(args.name)  # what others wrote meanwhile is kept
    state["gates"].append({"commit": commit, "tree": tree_hash, "passed": passed, "commands": commands,
                           "log": str(log), "at": now()})
    clone.save(state)
    clone.note(args.name, f"gate {'passed' if passed else 'FAILED'} on {commit[:12]}, log {log}")
    if not passed:
        raise SystemExit(1)
    print(f"gate passed on {commit[:12]} (tree {tree_hash[:12]}), log {log}")


def regenerate(tree: Path) -> None:
    check = tree / "check.py"
    if check.exists():
        subprocess.run([sys.executable, str(check), "--generate"], cwd=tree, capture_output=True)
        git("add", "--", *lib.GENERATED, cwd=tree, check=False)


def merge_member(clone: Clone, tree: Path, member: dict) -> str | None:
    """Merge a member's head into the batch; the reason it was left out,
    or None.  The integrator resolves no member's source."""
    result = subprocess.run(
        ["git", "merge", "--no-ff", "--no-commit", member["head"]], cwd=tree, capture_output=True, text=True)
    conflicted = [p for p in git("diff", "--name-only", "--diff-filter=U", cwd=tree).split("\n") if p]
    if result.returncode != 0 and (not conflicted or any(p not in lib.GENERATED for p in conflicted)):
        git("merge", "--abort", cwd=tree, check=False)
        return ("it conflicts in " + ", ".join(conflicted)) if conflicted else result.stderr.strip()
    for path in conflicted:  # a generated page is never merged by hand
        git("checkout", "--theirs", "--", path, cwd=tree)
    regenerate(tree)
    if git("rev-parse", "-q", "--verify", "MERGE_HEAD", cwd=tree, check=False):
        git("commit", "-q", "-m", f"Merge {member['name']} into {tree.name}: it joins the batch", cwd=tree)
    return None


def cmd_batch(clone: Clone, args) -> None:
    if args.action == "list":
        for state in clone.live():
            if state["kind"] == "batch":
                print(f"{state['name']} (integrator {state['integrator']}): "
                      + (", ".join(m["name"] for m in state["members"]) or "no members"))
        return
    if not args.name:
        raise Refusal("name the batch")
    if args.action == "form":
        if not args.integrator:
            raise Refusal("a batch names its integrator, the one session that may push, gate and promote it: "
                          "--integrator WHO")
        if not re.fullmatch(r"[a-z][a-z0-9-]*", args.name):
            raise Refusal("a batch takes a lower-case name, letters, digits and hyphens")
        if clone.state_path(args.name).exists() or (clone.items / "done" / args.name).exists():
            raise Refusal(f"{args.name} already exists")
        base = git("rev-parse", clone.base_ref(), cwd=clone.main_checkout)
        worktree = clone.main_checkout.parent / f"{clone.main_checkout.name}-{args.name}"
        git("worktree", "add", "-b", args.name, str(worktree), base, cwd=clone.main_checkout)
        clone.save({"name": args.name, "kind": "batch", "worktree": str(worktree), "branch": args.name,
                    "base": base, "started": now(), "integrator": args.integrator, "members": [], "gates": []})
        clone.note(args.name, f"formed from {base[:12]}, integrator {args.integrator}")
        print(f"{args.name} formed in {worktree} from {base[:12]}")
        return
    batch = clone.load(args.name)
    if batch["kind"] != "batch":
        raise Refusal(f"{args.name} is no batch")
    tree = Path(batch["worktree"])
    if not clone.clean(tree):
        raise Refusal(f"{tree} has uncommitted changes")
    if args.action == "add":
        # Validate every member name before merging any, so a bad operand never leaves a partial merge.
        loaded = [(name, clone.load(name)) for name in args.members]
        for name, member in loaded:
            reason = None
            member_tree = Path(member["worktree"])
            head = clone.head(member_tree)
            alone = clone.gates_alone(member)
            if member["kind"] == "batch":
                reason = "it is a batch"
            elif member.get("batch"):
                reason = f"it is in {member['batch']}"
            elif not clone.clean(member_tree):
                reason = "its worktree has uncommitted changes"
            elif alone and (batch["members"] or len(args.members) > 1):
                reason = "it changes the gate's own machinery and gates alone, as a batch of one"
            elif any(m.get("alone") for m in batch["members"]):
                reason = "the batch holds a member that gates alone"
            elif member["kind"] == "item":
                item = clone.roadmap_at(head).items.get(name)
                if item is None or item.status != "complete":
                    reason = "its branch does not hold it complete"
            entry = {"name": name, "head": head, "alone": alone}
            reason = reason or merge_member(clone, tree, entry)
            if reason:
                print(f"left out {name}: {reason}")
                continue
            batch["members"].append(entry)
            member["batch"] = args.name
            clone.save(member)
            clone.save(batch)
            clone.note(args.name, f"{name} joined at {head[:12]}")
            clone.note(name, f"joined {args.name} at {head[:12]}; the branch is left alone from here")
            print(f"{name} joined {args.name} at {head[:12]}")
    elif args.action == "drop":
        names = set(args.members)
        unknown = names - {m["name"] for m in batch["members"]}
        if unknown:
            raise Refusal(f"not in {args.name}: {', '.join(sorted(unknown))}")
        own = git("log", "--first-parent", "--no-merges", "--format=%h %s", f"{batch['base']}..HEAD", cwd=tree)
        git("reset", "-q", "--hard", batch["base"], cwd=tree)  # rebuilt from before the members, never a revert
        kept = []
        for member in batch["members"]:
            if member["name"] in names:
                dropped = clone.load(member["name"])
                dropped.pop("batch", None)
                clone.save(dropped)
                clone.note(member["name"], f"dropped from {args.name}; it joins a later batch")
                continue
            reason = merge_member(clone, tree, member)
            if reason:
                raise Refusal(f"rebuilding {args.name} without {', '.join(sorted(names))}: {member['name']} no "
                              f"longer merges ({reason})")
            kept.append(member)
        batch["members"] = kept
        clone.save(batch)
        clone.note(args.name, f"dropped {', '.join(sorted(names))}; rebuilt from {batch['base'][:12]}")
        print(f"{args.name} rebuilt without {', '.join(sorted(names))}")
        if own:
            print("commits made on the batch after its merges, to pick again where they still apply:")
            print(own)


# ---------------------------------------------------------------- review


def change_id(clone: Clone, head: str) -> str:
    """What the candidate changes against main, as one identity that a
    merge of main leaves alone and any edit of the change moves."""
    diff = subprocess.run(["git", "diff", "--binary", f"{clone.main}...{head}"], cwd=clone.main_checkout,
                          capture_output=True, check=True).stdout
    result = subprocess.run(["git", "patch-id", "--stable"], cwd=clone.main_checkout, input=diff,
                            capture_output=True, check=True).stdout.decode()
    return result.split()[0] if result.strip() else "no-change"


def review_reason(clone: Clone, state: dict, head: str) -> str:
    """Why this candidate needs a review, or "" when it needs none."""
    level = clone.config["review"]["level"]
    if level == "off":
        return ""
    if level == "all":
        return "review.level is `all`"
    if state["kind"] == "item":
        item = clone.roadmap_at(head).items.get(state["name"])
        if item and item.review_required:
            return "the item says `Review: required`"
    always = tuple(clone.config["review"]["always"])
    touched = [path for path in clone.changed_paths(clone.main, head) if always and path.startswith(always)]
    return f"it changes {touched[0]}, which review.always names" if touched else ""


def passing_review(clone: Clone, state: dict, head: str):
    wanted = change_id(clone, head)
    for review in reversed(state.get("reviews", [])):
        if review["change"] == wanted:
            return review if review["passed"] else None  # the latest verdict on this change decides
    return None


def review_brief(clone: Clone, state: dict, head: str) -> str:
    name = state["name"]
    # What was asked is what the candidate's own roadmap says now, not what it said when the item started.
    item = clone.roadmap_at(head).items.get(name) if state["kind"] == "item" else None
    if item:
        text = f"\n\n### {name} — {item.title}\n\n{item.text}"
    else:
        text = (clone.items / name / "brief.md").read_text().split("## The work", 1)[-1].split("## How it ends")[0]
    diff_stat = git("diff", "--stat", f"{clone.main}...{head}", cwd=clone.main_checkout, check=False)
    stat_block = f"\n\n## Diff summary\n\n```text\n{diff_stat}\n```" if diff_stat else ""
    return f"""# Review: {name}

You review {name} and change nothing: no edit, no commit, no push.  You
did not write it, and its author's reasoning is not evidence; the tree is.

- Worktree: {state['worktree']}, branch {state['branch']} at {head}
- The change: `git diff {clone.main}...{head}`
- The author's journal and report: {clone.items / name}{stat_block}

## What was asked
{text.rstrip()}

## What to judge

1. Does the change do what the item asks, and is its exit evidence real:
   do the tests named exist, and do they test the claim?
2. Is it correct: read the changed code for defects, the changed prose
   against what it describes.
3. What did the author not run or not say?  Run what you need to check a
   claim, and say what you ran and its scope.
4. Does it keep the project's rules: AGENTS.md, the decisions it touches,
   docs/process.md's closing checklist?

## How it ends

Write your findings to a file, most serious first, each with the file and
line, what is wrong and how you know.  Then record the verdict, which is
the whole of your authority here:

    python3 scripts/item.py review {name} --commit {head[:12]} --by YOU --pass --findings FILE
    python3 scripts/item.py review {name} --commit {head[:12]} --by YOU --fail --findings FILE

The findings file may be anywhere; the tool keeps a copy with the item.
The commit named is the one you were briefed on: if the branch has moved
since, the tool refuses the verdict and you review the new head.
Pass only a change you would promote as it stands.  A finding that need
not hold up the promotion is still written down.
"""


def cmd_review(clone: Clone, args) -> None:
    state = clone.load(args.name)
    if state["kind"] == "batch":
        raise Refusal("a review is of a member's own change; review each member before the batch takes it")
    tree = Path(state["worktree"])
    if not clone.clean(tree):
        raise Refusal("the worktree has uncommitted changes; a review is of a commit")
    head = clone.head(tree)
    if args.passed is None:
        words = review_brief(clone, state, head)
        path = clone.items / args.name / "review-brief.md"
        path.write_text(words)
        role = args.role or "review"
        try:
            tier, model, effort = lib.role_model(clone.config, role)
        except KeyError:
            raise Refusal(f"no role `{role}`; process.toml's [roles] has: "
                          + ", ".join(clone.config.get("roles", {}))) from None
        print(words)
        reason = review_reason(clone, state, head)
        print(f"review {'is required: ' + reason if reason else 'is not required for this change'}; the reviewer runs "
              f"on the {role} role's model: {model or 'tier ' + tier + ' (not set on this host)'}, effort {effort}",
              file=sys.stderr)
        if args.launch:
            template = clone.config["launch"]["review"]
            if not template:
                raise Refusal(f"[launch] review is empty: set it in process.local.toml, or start the reviewer by hand "
                              f"in {tree} with {path} as its first message")
            clone.lock.release()
            command = template.format(prompt=shlex.quote(str(path)), cwd=shlex.quote(str(tree)),
                                      name=shlex.quote(args.name), model=shlex.quote(model), effort=shlex.quote(effort))
            if subprocess.run(command, shell=True, cwd=tree).returncode != 0:
                raise Refusal(f"the review's launch command failed: {command}")
        return
    if not args.by:
        raise Refusal("a verdict names its reviewer: --by WHO")
    if not args.commit:
        raise Refusal("a verdict names the commit it judged, as the review's brief gives it: --commit SHA")
    judged = git("rev-parse", "--verify", "-q", f"{args.commit}^{{commit}}", cwd=tree, check=False)
    if judged != head:
        raise Refusal(f"the verdict is for {args.commit}, and the branch is now at {head[:12]}: the change moved "
                      f"while it was reviewed.  `item.py review {args.name}` gives the brief for the new head")
    reviews = clone.items / args.name / "reviews"
    reviews.mkdir(parents=True, exist_ok=True)
    findings = ""
    if args.findings:
        findings = str(reviews / f"{len(state.get('reviews', [])) + 1}.md")
        shutil.copyfile(args.findings, findings)
    elif not args.passed:
        raise Refusal("a failed review comes with its findings: --findings FILE")
    state.setdefault("reviews", []).append({"commit": head, "change": change_id(clone, head), "passed": args.passed,
                                            "by": args.by, "findings": findings, "at": now()})
    clone.save(state)
    clone.note(args.name, f"review by {args.by}: {'passed' if args.passed else 'FAILED'} on {head[:12]}"
                          + (f", findings {findings}" if findings else ""))
    print(f"review {'passed' if args.passed else 'FAILED'} on {head[:12]} by {args.by}; it holds for this change "
          "through a merge of main, and a further edit of the change needs a new one")


def cmd_merge_main(clone: Clone, args) -> None:
    state = clone.load(args.name)
    tree = Path(state["worktree"])
    if not clone.clean(tree):
        raise Refusal("the worktree has uncommitted changes")
    final = not state.get("batch") and (
        state["kind"] == "batch" or not clone.config["process"]["batches"] or clone.gates_alone(state))
    if final and not args.no_queue:
        clone.take_token(args.name, "merging main before promotion")
    target = clone.base_ref()
    if clone.is_ancestor(target, clone.head(tree)):
        print(f"{target} is already an ancestor of the head")
        return
    result = subprocess.run(["git", "merge", "--no-edit", target], cwd=tree, capture_output=True, text=True)
    if result.returncode != 0:
        raise Refusal(f"merging {target} conflicts; resolve it in {tree}, run `python3 check.py --generate`, "
                      f"and commit.  {'The token stays held.' if final else ''}")
    regenerate(tree)
    if not clone.clean(tree):
        git("commit", "-q", "-m", "Regenerate the generated pages after merging main", cwd=tree)
    clone.note(args.name, f"merged {target}; the tree is new and needs its own gate")
    print(f"merged {target}; the merged tree needs its own gate: `item.py gate {args.name}`")


def promotion_checks(clone: Clone, state: dict, maintainer: bool) -> tuple:
    name = state["name"]
    tree = Path(state["worktree"])
    if state.get("batch"):
        raise Refusal(f"{name} is in {state['batch']}, which promotes it")
    if state["kind"] != "batch" and clone.config["process"]["batches"] and not clone.gates_alone(state):
        raise Refusal(f"{name} does not promote alone: a batch takes it (`item.py batch add BATCH {name}`)")
    if state["kind"] == "batch" and not state["members"]:
        raise Refusal(f"{name} has no members")
    if not clone.clean(tree):
        raise Refusal("the worktree has uncommitted changes; the promoted tree must be the one tested")
    head = clone.head(tree)
    run = passing_gate(clone, clone.tree_of(head))
    if not run:
        raise Refusal(f"no gate passed on the head's tree; `item.py gate {name}`.  A changed tree needs new evidence")
    target = clone.base_ref()
    if not clone.is_ancestor(target, head):
        raise Refusal(f"{target} moved and is not an ancestor of the head; `item.py merge-main {name}`, then gate "
                      f"the merged tree")
    roadmap = clone.roadmap_at(head)
    members = state["members"] if state["kind"] == "batch" else [{"name": name, "head": head}]
    for member in members:
        member_state = clone.load(member["name"])
        if member_state["kind"] == "item":
            item = roadmap.items.get(member["name"])
            if item is None or item.status != "complete":
                raise Refusal(f"{member['name']} is not complete in the candidate's roadmap")
            if item.maintainer_promotes and not maintainer:
                raise Refusal(
                    f"{member['name']} says `Promotion: maintainer`: report the passed candidate {head[:12]}; the "
                    f"maintainer promotes it, or says so for this candidate and you run `promote --maintainer`")
        reason = review_reason(clone, member_state, member["head"])
        if reason and not passing_review(clone, member_state, member["head"]):
            raise Refusal(f"{member['name']} needs a passed review of this change ({reason}): "
                          f"`item.py review {member['name']}` says what a reviewer is asked")
        if state["kind"] == "batch":
            moved = git("rev-parse", member_state["branch"], cwd=clone.main_checkout)
            if moved != member["head"]:
                raise Refusal(f"{member['name']}'s branch moved past the head the batch merged "
                              f"({member['head'][:12]}); a member leaves its branch alone")
    return head, run, members


def cmd_promote(clone: Clone, args) -> None:
    state = clone.load(args.name)
    head, run, members = promotion_checks(clone, state, args.maintainer)
    if git("branch", "--show-current", cwd=clone.main_checkout) != clone.main or not clone.clean(clone.main_checkout):
        raise Refusal(f"the main checkout {clone.main_checkout} must be on {clone.main} and clean")
    note = (f"Gate: passed on tree {run['tree']} at {run['at']}\n"
            f"Commands: {'; '.join(run['commands'])}\nCandidate: {args.name} ("
            + ", ".join(m["name"] for m in members) + ")")
    for member in members:
        review = passing_review(clone, clone.load(member["name"]), member["head"])
        if review:
            note += f"\nReview: {member['name']} passed by {review['by']} at {review['at']}"
    # (read before main moves: a review is of the change against main)
    for member in members:  # a stated default is not approval: say what is still asked
        for identity in lib.identities(Path(state["worktree"]), lib.QUESTION_DIR):
            found = lib.question_parts((Path(state["worktree"]) / lib.QUESTION_DIR / f"{identity}.md").read_text())
            if not found["answered"] and f"Asked by {member['name']} " in found["asked"]:
                waits = lib.one_line(found["parts"]["What waits on the answer:"] or "")
                print(f"note: {identity}, asked by {member['name']}, is not answered; what waits on it: {waits}  "
                      f"If that is this promotion, it waits: stop here.", file=sys.stderr)
    if args.dry_run:
        print(f"{args.name} may be promoted: {head[:12]}, gate passed at {run['at']}")
        return
    clone.take_token(args.name, "promotion")
    # The remote is the one main will name once the candidate has landed: a
    # candidate that sets the project's remote is pushed to it.
    remote = lib.load_config(Path(state["worktree"]), local=False)["project"]["remote"]
    if remote:
        git("push", remote, f"{head}:refs/heads/{clone.main}", cwd=clone.main_checkout)
    git("merge", "-q", "--ff-only", head, cwd=clone.main_checkout)
    git("notes", "--ref=gate", "add", "-f", "-m", note, head, cwd=clone.main_checkout)
    if remote:
        git("push", remote, "refs/notes/gate", cwd=clone.main_checkout, check=False)
    else:
        print(f"the project names no remote, so {clone.main} was not pushed anywhere")
    for member in members + ([{"name": args.name}] if state["kind"] == "batch" else []):
        member_state = clone.load(member["name"])
        member_state["promoted"] = {"commit": head, "via": args.name, "at": now()}
        clone.save(member_state)
        clone.note(member["name"], f"promoted to {clone.main} at {head[:12]} via {args.name}")
    # main holds the gated tree byte for byte, so that pass is main's own.
    clone.release_token(args.name, "promoted")
    print(f"{clone.main} is at {head[:12]}, the tree the gate passed; `item.py finish {args.name}`")


def finish_one(clone: Clone, state: dict) -> None:
    name = state["name"]
    tree = Path(state["worktree"])
    branch_head = git("rev-parse", "--verify", "-q", state["branch"], cwd=clone.main_checkout, check=False)
    if branch_head and not clone.is_ancestor(branch_head, clone.main):
        raise Refusal(f"{name}'s head {branch_head[:12]} is not on {clone.main}; it has not landed")
    if tree.exists():
        if not clone.clean(tree):
            raise Refusal(f"{tree} has uncommitted changes")
        git("worktree", "remove", str(tree), cwd=clone.main_checkout)
    if branch_head:
        git("branch", "-q", "-D", state["branch"], cwd=clone.main_checkout)
        if clone.remote:
            git("push", clone.remote, "--delete", state["branch"], cwd=clone.main_checkout, check=False)
    clone.release_token(name, "finished")
    clone.note(name, "finished: worktree and branch removed")
    done = clone.items / "done"
    done.mkdir(parents=True, exist_ok=True)
    target = done / name
    if target.exists():
        stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
        archived = done / f"{name}-{stamp}"
        counter = 1
        while archived.exists():
            archived = done / f"{name}-{stamp}-{counter}"
            counter += 1
        shutil.move(str(target), str(archived))
    shutil.move(str(clone.items / name), str(target))
    kept = target / "state.json"  # the logs and findings moved with it
    kept.write_text(kept.read_text().replace(str(clone.items / name) + "/", str(target) + "/"))
    clone.dirty.discard(name)
    if clone.shared:
        clone.shared.retire(name, target)
    print(f"{name} finished; its state is kept in {target}")


def cmd_finish(clone: Clone, args) -> None:
    state = clone.load(args.name)
    if state.get("batch") and clone.state_path(state["batch"]).exists():
        raise Refusal(f"{args.name} is in {state['batch']}; finishing that batch finishes its members")
    if Path(state["worktree"]) in [clone.cwd.resolve(), *clone.cwd.resolve().parents]:
        raise Refusal(f"run it from the main checkout, {clone.main_checkout}: this directory is about to be removed")
    if state["kind"] == "batch":
        for member in state["members"]:
            finish_one(clone, clone.load(member["name"]))
    finish_one(clone, state)


def cmd_queue(clone: Clone, args) -> None:
    if args.release:
        clone.release_token(args.release, "released by hand", anyone=True)
    queue = clone.queue()
    where = f" in {queue['clone']}" if queue.get("clone") else ""
    print(f"promotion token: {queue['holder'] + where + ' since ' + queue['since'] if queue['holder'] else 'free'}")


def cmd_report(clone: Clone, args) -> None:
    state = clone.load(args.name, finished=True)
    tree = Path(state["worktree"])
    head = clone.head(tree) if tree.exists() else (state.get("promoted") or {}).get("commit", "(worktree gone)")
    gates = [f"  gate {'passed' if run['passed'] else 'FAILED'} on {run['commit'][:12]}: "
             f"{'; '.join(run['commands'])}, log {run['log']}" for run in state["gates"]]
    promoted = state.get("promoted")
    questions = []
    if tree.exists():
        for identity in lib.identities(tree, lib.QUESTION_DIR):
            text = (tree / lib.QUESTION_DIR / f"{identity}.md").read_text()
            found = lib.question_parts(text)
            if not found["answered"] and f"Asked by {args.name} " in found["asked"]:
                questions.append(
                    f"  {lib.QUESTION_DIR}/{identity}.md: {found['heading'].split(' — ', 1)[-1]}\n"
                    f"    default taken: {lib.one_line(found['parts']['Default until answered:'] or '')}\n"
                    f"    waits on it: {lib.one_line(found['parts']['What waits on the answer:'] or '')}")
    print(f"""RESULT: done | partly done | stopped | failed
  {args.name}: branch {state['branch']} at {head[:12]}{', on ' + clone.main if promoted else ', not on ' + clone.main}.

EVIDENCE:
{chr(10).join(gates) or '  (no gate run recorded; name each command you ran and its scope)'}

NOT DONE:
  (what the brief asked that you did not do, and what you did not verify)

STATE:
  {clone.home(args.name)}; worktree {state['worktree']}{' (removed)' if state.get('finished') else ''}

FRICTION:
  (what a newcomer could not have guessed, one line each; rows filed, by identity; or None)

NEEDS MAINTAINER:
{chr(10).join(questions) or '  nothing'}""")


def cmd_model(clone: Clone, args) -> None:
    roles = [args.role] if args.role else list(clone.config.get("roles", {}))
    for role in roles:
        try:
            tier, model, effort = lib.role_model(clone.config, role)
        except KeyError:
            raise Refusal(f"no role `{role}`; process.toml's [roles] has: "
                          + ", ".join(clone.config.get("roles", {}))) from None
        if args.role:
            print(f"{model or 'tier:' + tier} {effort}")
        else:
            print(f"{role:<10} {tier:<10} {model or '(not set on this host)':<32} {effort}")
    if not args.role and not any(clone.config.get("tiers", {}).values()):
        print("no tier names a model here: copy process.local.toml.example to process.local.toml", file=sys.stderr)


def item_last_activity(clone: Clone, state: dict) -> float:
    """Newest modification time across the item's state files and worktree."""
    mtimes = []
    home = clone.home(state["name"])
    for path in home.rglob("*"):
        if path.is_file():
            mtimes.append(path.stat().st_mtime)
    tree = Path(state["worktree"])
    if tree.exists():
        mtimes.append(tree.stat().st_mtime)
        try:
            git_dir = Path(lib.git("rev-parse", "--path-format=absolute", "--git-dir", cwd=tree))
            for name in ("index", "HEAD"):
                p = git_dir / name
                if p.exists():
                    mtimes.append(p.stat().st_mtime)
        except lib.GitError:
            pass
    return max(mtimes) if mtimes else 0.0


def cmd_stalled(clone: Clone, args) -> None:
    now = time.time()
    cutoff = args.minutes * 60.0
    stalled = []
    for state in clone.live():
        idle = now - item_last_activity(clone, state)
        if idle >= cutoff:
            stalled.append((state["name"], idle, next_step(clone, state)))
    if not stalled:
        print(f"no running item has been idle for {args.minutes:g} min or more")
        return
    for name, idle, nxt in stalled:
        print(f"{name:<14} idle {idle / 60:.0f} min  next: {nxt}")
    raise SystemExit(1)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("start"); p.add_argument("name"); p.add_argument("--work"); p.add_argument("--base")
    p.add_argument("--launch", action="store_true")
    p = sub.add_parser("resume"); p.add_argument("name", nargs="?")
    p = sub.add_parser("note"); p.add_argument("name"); p.add_argument("text", nargs="+")
    sub.add_parser("status")
    p = sub.add_parser("gate"); p.add_argument("name"); p.add_argument("--again", action="store_true")
    p = sub.add_parser("batch"); p.add_argument("action", choices=["form", "add", "drop", "list"])
    p.add_argument("name", nargs="?"); p.add_argument("members", nargs="*"); p.add_argument("--integrator")
    p = sub.add_parser("merge-main"); p.add_argument("name"); p.add_argument("--no-queue", action="store_true")
    p = sub.add_parser("promote"); p.add_argument("name"); p.add_argument("--dry-run", action="store_true")
    p.add_argument("--maintainer", action="store_true")
    p = sub.add_parser("finish"); p.add_argument("name")
    p = sub.add_parser("queue"); p.add_argument("--release")
    p = sub.add_parser("review"); p.add_argument("name"); p.add_argument("--by"); p.add_argument("--findings"); p.add_argument("--commit")
    p.add_argument("--launch", action="store_true"); p.add_argument("--role", default="review")
    p.add_argument("--pass", dest="passed", action="store_const", const=True)
    p.add_argument("--fail", dest="passed", action="store_const", const=False)
    p = sub.add_parser("report"); p.add_argument("name")
    p = sub.add_parser("model"); p.add_argument("role", nargs="?")
    p = sub.add_parser("stalled"); p.add_argument("--minutes", type=float, default=60)
    args = parser.parse_args()
    clone = None
    try:
        clone = Clone(Path.cwd())
        clone.lock.acquire()
        globals()["cmd_" + args.command.replace("-", "_")](clone, args)
    except (Refusal, lib.GitError, lib.ConfigError, sharedstate.SharedError) as refusal:
        print(f"item.py: {refusal}", file=sys.stderr)
        return 1
    finally:
        if clone:
            clone.publish()
            clone.lock.release()
    return 0


if __name__ == "__main__":
    sys.exit(main())
