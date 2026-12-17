#!/usr/bin/env python3
"""The roadmap manager's memory, kept outside any one session.

    manager.py begin                 start managing: generation 1, an empty ledger
    manager.py brief                 everything a generation starts from
    manager.py event TEXT            record one handled event; says when to hand over
    manager.py wait [--timeout S]    return when an item, a report, the token or a question changed
    manager.py read NAME ...         mark an item's report as read
    manager.py handoff FILE [--launch]   end this generation with FILE (or - for stdin) as its handoff
    manager.py status                generation, events, ledger size
    manager.py end                   stop managing

The session that runs the roadmap grows stale: its context fills with
reports it has already acted on.  It therefore works in generations.  A
generation ends by writing a handoff in a fixed form; the next starts from
`brief`, which prints that handoff, the ledger, what is running, the
reports not yet read and the open questions, and from nothing else.  The
next generation may be a new agent, or the same session after its context
was cleared or compacted: scripts/session_hook.py prints the brief at the
start of any session whose environment has ROADMAP_MANAGER=1.

Nothing here depends on one agent's identity surviving.  What a successor
needs is on disk: each item's state and report under the clone's Git
directory, the ledger and the handoffs under its manager/ directory.
"""

from __future__ import annotations

import argparse
import datetime
import json
import shlex
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import projectlib as lib  # noqa: E402
import sharedstate  # noqa: E402

HANDOFF_PARTS = ("RUNNING:", "NEXT:", "OWED:", "WATCH:", "NOT VERIFIED:")
DEFAULTS = {"events": 40, "ledger_lines": 150, "handoff_bytes": 6000, "launch": ""}
LEDGER = """# Ledger

What the session that runs the roadmap must know and no tool already
records.  Edit it in place and keep it short: `manager.py` holds it to a
line budget.  What `item.py status` says is not repeated here.

## Agents

One line per agent started: the item, the agent's id and host, when.

## Order

The batches formed and planned, and the order their gates run in.

## Owed

What was promised to the maintainer or to an agent and is not yet done.
"""


def now() -> str:
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%MZ")


class Manager:
    def __init__(self, cwd: Path):
        self.common = Path(lib.git("rev-parse", "--path-format=absolute", "--git-common-dir", cwd=cwd))
        self.main_checkout = Path(
            lib.git("worktree", "list", "--porcelain", cwd=cwd).splitlines()[0].split(" ", 1)[1])
        self.home = self.common / "manager"
        self.items = self.common / "items"
        config = lib.load_config(self.main_checkout)
        self.settings = {**DEFAULTS, **config.get("manager", {})}
        remote = config["project"]["remote"]
        self.shared = sharedstate.Shared(self.main_checkout, self.common, remote) if remote else None
        self.fetched = 0.0

    def refresh(self, every: float = 0) -> None:
        """Other clones' items, read from the remote at most once per `every` seconds."""
        if self.shared and time.monotonic() - self.fetched >= every:
            self.shared.fetch_others()
            self.fetched = time.monotonic()

    def publish(self) -> None:
        if self.shared and self.home.is_dir():
            self.shared.publish("manager", self.home, exclude=("seen.json",))

    @property
    def active(self) -> bool:
        return (self.home / "generation").exists()

    @property
    def generation(self) -> int:
        return int((self.home / "generation").read_text())

    def require(self) -> None:
        if not self.active:
            raise SystemExit("manager.py: no roadmap manager is running here; `manager.py begin` starts one")

    def events(self) -> list:
        path = self.home / f"events-{self.generation}.log"
        return path.read_text().splitlines() if path.exists() else []

    def ledger_lines(self) -> int:
        return len((self.home / "ledger.md").read_text().splitlines())

    def last_handoff(self) -> Path | None:
        path = self.home / "handoffs" / f"{self.generation - 1}.md"
        return path if path.exists() else None

    # ---- what changed on disk

    def snapshot(self) -> dict:
        """The files whose change is an event for the manager."""
        watched = {}
        self.refresh(every=30)
        patterns = ["*/state.json", "*/report.md", "done/*/state.json", "queue.json",
                    "remote/*/.commit", "remote/*/report.md"]
        for pattern in patterns:
            for path in self.items.glob(pattern):
                watched[str(path.relative_to(self.common))] = path.stat().st_mtime_ns
        main_questions = {}
        for path in (self.main_checkout / lib.QUESTION_DIR).glob("Q-*.md"):
            state = "answered" if lib.question_parts(path.read_text())["answered"] else "open"
            main_questions[path.name] = state
            watched[f"{self.main_checkout.name}/{path.name}"] = state
        for state_file in self.items.glob("*/state.json"):
            tree = Path(json.loads(state_file.read_text())["worktree"])
            if not tree.exists():
                continue
            for path in (tree / lib.QUESTION_DIR).glob("Q-*.md"):
                state = "answered" if lib.question_parts(path.read_text())["answered"] else "open"
                if main_questions.get(path.name) != state:
                    watched[f"{tree.name}/{path.name}"] = state
        return watched

    def changes(self, record: bool) -> list:
        seen_path = self.home / "seen.json"
        seen = json.loads(seen_path.read_text()) if seen_path.exists() else {}
        current = self.snapshot()
        out = []
        for name, value in current.items():
            if name not in seen:
                out.append(f"new: {name}")
            elif seen[name] != value:
                out.append(f"changed: {name}" + (f" ({value})" if isinstance(value, str) else ""))
        out += [f"gone: {name}" for name in seen if name not in current]
        if record:
            seen_path.write_text(json.dumps(current))
        return out

    def reports(self) -> list:
        """Reports nobody has marked read, whichever generation they came in."""
        path = self.home / "read.json"
        read = json.loads(path.read_text()) if path.exists() else {}
        found = [p for pattern in ("*/report.md", "done/*/report.md", "remote/*/report.md")
                 for p in self.items.glob(pattern)]
        return sorted(p for p in found if read.get(p.parent.name) != self.stamp(p))

    @staticmethod
    def stamp(report: Path):
        """What identifies one writing of a report: another clone's by its content."""
        if report.parent.parent.name == "remote":
            return report.read_text()
        return report.stat().st_mtime_ns

    def mark_read(self, names: list) -> list:
        path = self.home / "read.json"
        read = json.loads(path.read_text()) if path.exists() else {}
        missing = []
        for name in names:
            report = next((p for p in (self.items / name / "report.md", self.items / "done" / name / "report.md",
                                       self.items / "remote" / name / "report.md") if p.exists()), None)
            if report is None:
                missing.append(name)
            else:
                read[name] = self.stamp(report)  # a report rewritten later is unread again
        path.write_text(json.dumps(read))
        return missing


def run_tool(manager: Manager, *args: str) -> str:
    script = Path(__file__).resolve().parent / "item.py"
    result = subprocess.run([sys.executable, str(script), *args], cwd=manager.main_checkout,
                            text=True, capture_output=True)
    return (result.stdout + result.stderr).strip()


def brief(manager: Manager) -> str:
    generation = manager.generation
    handoff = manager.last_handoff()
    reports = manager.reports()
    register = manager.main_checkout / lib.REGISTER_PAGE
    questions = register.read_text().split("## Open questions", 1)[-1].strip() if register.exists() else ""
    on_main = {path.name for path in (manager.main_checkout / lib.QUESTION_DIR).glob("Q-*.md")}
    for state_file in sorted(manager.items.glob("*/state.json")):  # asked on a branch, not yet on main
        state = json.loads(state_file.read_text())
        for path in sorted((Path(state["worktree"]) / lib.QUESTION_DIR).glob("Q-*.md")):
            found = lib.question_parts(path.read_text())
            if path.name not in on_main and not found["answered"]:
                questions += (f"\n| {path.stem} (on {state['name']}'s branch, {path}): "
                              f"{lib.one_line(found['heading'].split(' — ', 1)[-1])} | {lib.one_line(found['asked'])} "
                              f"| {lib.one_line(found['parts']['Default until answered:'] or '')} "
                              f"| {lib.one_line(found['parts']['What waits on the answer:'] or '')} |")
    parts = [
        f"# Roadmap manager, generation {generation}",
        "You run the roadmap of this clone and do no item work.  Read the roadmap-manager skill\n"
        "(.agents/skills/roadmap-manager/SKILL.md) first.  Everything you know is below and on disk;\n"
        "nothing from an earlier generation's conversation reaches you.  Verify before you act on it:\n"
        "read the hash, the run and the clock rather than trusting this text.",
        f"Main checkout: {manager.main_checkout}\nManager state: {manager.home}\n"
        f"Hand over after {manager.settings['events']} events (`manager.py event TEXT` counts them); "
        f"{len(manager.events())} so far.",
        "## Handoff from generation " + str(generation - 1) + "\n\n" + handoff.read_text().strip()
        if handoff else "## Handoff\n\nNone: this is the first generation.",
        "## Ledger\n\n" + (manager.home / "ledger.md").read_text().strip(),
        "## What is running (`item.py status`)\n\n" + run_tool(manager, "status"),
        "## Reports not yet read (`manager.py read NAME` once you have acted on one)\n\n"
        + ("\n".join(str(path) for path in reports) or "none"),
        "## Open questions\n\n" + (questions or "none"),
    ]
    return "\n\n".join(parts) + "\n"


def cmd_begin(manager: Manager, args) -> None:
    if not manager.active and manager.shared:  # a manager begun in another clone is continued, not begun twice
        manager.shared.run("fetch", "-q", manager.shared.remote, f"+{sharedstate.REFS}/manager:{sharedstate.SEEN}/manager")
        commit = manager.shared.run("rev-parse", "-q", "--verify", f"{sharedstate.SEEN}/manager").stdout.strip()
        if commit:
            manager.shared.materialize(commit, manager.home)
            (manager.home / ".commit").unlink()
            (manager.home / "handoffs").mkdir(exist_ok=True)
            manager.changes(record=True)
            print(f"[continuing the manager another clone began, at generation {manager.generation}]\n")
            print(brief(manager))
            return
    if manager.active:
        raise SystemExit(f"manager.py: generation {manager.generation} is already running; `manager.py brief` "
                         "gives a new session its start")
    (manager.home / "handoffs").mkdir(parents=True, exist_ok=True)
    (manager.home / "ledger.md").write_text(LEDGER)
    (manager.home / "generation").write_text("1\n")
    manager.changes(record=True)
    print(brief(manager))


def cmd_brief(manager: Manager, args) -> None:
    manager.require()
    print(brief(manager))


def cmd_event(manager: Manager, args) -> None:
    manager.require()
    with (manager.home / f"events-{manager.generation}.log").open("a") as handle:
        handle.write(f"{now()} {' '.join(args.text)}\n")
    count, limit = len(manager.events()), manager.settings["events"]
    lines, cap = manager.ledger_lines(), manager.settings["ledger_lines"]
    print(f"event {count} of {limit} in generation {manager.generation}")
    if lines > cap:
        print(f"the ledger has {lines} lines, over {cap}: shorten it now, dropping what `item.py status` already says")
    if count >= limit:
        print("hand over now: write the handoff in the skill's form and run `manager.py handoff FILE`")


def cmd_read(manager: Manager, args) -> None:
    manager.require()
    missing = manager.mark_read(args.names)
    if missing:
        raise SystemExit(f"manager.py: no report from {', '.join(missing)}")
    print(f"{len(manager.reports())} report(s) still unread")


def cmd_wait(manager: Manager, args) -> None:
    manager.require()
    deadline = None if (args.forever or args.timeout <= 0) else time.monotonic() + args.timeout
    while True:
        found = manager.changes(record=False)
        if found:
            manager.changes(record=True)
            print("\n".join(found))
            return
        if deadline is not None and time.monotonic() >= deadline:
            print(f"nothing changed in {args.timeout} s")
            raise SystemExit(124)
        step = 5 if deadline is None else min(5, max(0.2, deadline - time.monotonic()))
        time.sleep(step)


def cmd_handoff(manager: Manager, args) -> None:
    manager.require()
    text = sys.stdin.read() if args.file == "-" else Path(args.file).read_text()
    problems = [f"lacks its `{part}` part" for part in HANDOFF_PARTS
                if not any(line.startswith(part) for line in text.splitlines())]
    limit = manager.settings["handoff_bytes"]
    if len(text.encode()) > limit:
        problems.append(f"is {len(text.encode())} bytes, over {limit}: it says what no tool records, not the history")
    if manager.ledger_lines() > manager.settings["ledger_lines"]:
        problems.append(f"comes with a ledger over {manager.settings['ledger_lines']} lines; shorten the ledger first")
    if problems:
        raise SystemExit("manager.py: the handoff " + "; ".join(problems))
    generation = manager.generation
    (manager.home / "handoffs" / f"{generation}.md").write_text(text.rstrip("\n") + "\n")
    (manager.home / "generation").write_text(f"{generation + 1}\n")
    manager.changes(record=True)
    prompt = manager.home / f"brief-{generation + 1}.md"
    prompt.write_text(brief(manager))
    print(f"generation {generation} handed over; generation {generation + 1} starts from {prompt}")
    launch = manager.settings["launch"]
    if args.launch and launch:
        _, model, effort = lib.role_model(lib.load_config(manager.main_checkout), "manager")
        command = launch.format(prompt=shlex.quote(str(prompt)), cwd=shlex.quote(str(manager.main_checkout)),
                                generation=generation + 1, model=shlex.quote(model), effort=shlex.quote(effort))
        result = subprocess.run(command, shell=True, cwd=manager.main_checkout)
        if result.returncode != 0:
            raise SystemExit(f"manager.py: the launch command failed ({result.returncode}): {command}\n"
                             f"the handoff is written; start generation {generation + 1} from {prompt} by hand")
        print("the successor is started; end this session now and do nothing more in it")
    else:
        print("continue by one of:\n"
              "  - clearing this session's context (in Claude Code, /clear): the session hook prints the brief\n"
              "    when the session was started with ROADMAP_MANAGER=1;\n"
              f"  - starting a fresh session in {manager.main_checkout} with that file as its first message;\n"
              "  - setting process.toml's manager.launch and passing --launch.\n"
              "Do nothing more in this generation.")


def cmd_status(manager: Manager, args) -> None:
    if not manager.active:
        print("no roadmap manager is running here")
        return
    print(f"generation {manager.generation}, {len(manager.events())} of {manager.settings['events']} events, "
          f"ledger {manager.ledger_lines()} of {manager.settings['ledger_lines']} lines, "
          f"{len(manager.reports())} report(s) unread")


def cmd_end(manager: Manager, args) -> None:
    manager.require()
    ended = manager.home.with_name(f"manager-ended-{datetime.datetime.now().strftime('%Y%m%d-%H%M%S')}")
    manager.home.rename(ended)
    print(f"managing ended; its ledger and handoffs are kept in {ended}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("begin")
    sub.add_parser("brief")
    p = sub.add_parser("event"); p.add_argument("text", nargs="+")
    p = sub.add_parser("read"); p.add_argument("names", nargs="+")
    p = sub.add_parser("wait"); p.add_argument("--timeout", type=float, default=270)
    p.add_argument("--forever", action="store_true")
    p = sub.add_parser("handoff"); p.add_argument("file"); p.add_argument("--launch", action="store_true")
    sub.add_parser("status")
    sub.add_parser("end")
    args = parser.parse_args()
    try:
        manager = Manager(Path.cwd())
    except (lib.GitError, lib.ConfigError) as error:
        print(f"manager.py: {error}", file=sys.stderr)
        return 1
    try:
        globals()["cmd_" + args.command](manager, args)
    finally:
        if args.command not in ("wait", "status", "end"):
            manager.publish()
    return 0


if __name__ == "__main__":
    sys.exit(main())
