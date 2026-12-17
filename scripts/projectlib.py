"""Readers shared by check.py, scripts/item.py and scripts/next_id.py.

Everything here reads the working files of one checkout: process.toml, the
roadmap, the register rows, the questions and the decisions.  Nothing here
decides anything; docs/process.md and ROADMAP.md's Mechanics say what the
forms mean.
"""

from __future__ import annotations

import contextlib
import fcntl
import json
import re
import subprocess
import tomllib
from dataclasses import dataclass, field
from pathlib import Path

DEFAULTS = {
    "project": {"name": "project", "main": "main", "remote": ""},
    "process": {"batches": False},
    "ids": {"block": 10, "decision_prefix": "D-"},
    "register": {
        "cap": 60,
        "age": 10,
        "families": ["Product", "Quality", "Usability", "Process"],
    },
    "gate": {"commands": ["python3 check.py"], "alone": [".github/", "process.toml"]},
    "budgets": {"agents": 24576, "process": 49152, "done": 800},
    "models": {"max_effort": "high"},
    "tiers": {"deep": "", "standard": "", "fast": "", "small": "", "second": ""},
    "roles": {
        "manager": {"tier": "standard", "effort": "medium"},
        "item": {"tier": "standard", "effort": "medium"},
        "review": {"tier": "second", "effort": "medium"},
    },
    "launch": {"item": "", "review": ""},
    "review": {"level": "marked", "always": []},
    "template": {"source": "", "remote": "template", "branch": "main"},
    "check": {"exclude": []},
}

# What a host may set in its untracked process.local.toml: which model a
# tier is and how agents are launched.  Anything else there is refused,
# since a rule that is not in the tree is not a rule a reader can see.
LOCAL_TABLES = {"tiers": None, "launch": None, "manager": {"launch"}, "hosts": None}


class ConfigError(RuntimeError):
    pass

ROADMAP = "ROADMAP.md"
REGISTER_DIR = "roadmap/register"
QUESTION_DIR = "roadmap/questions"
DECISION_DIR = "docs/decisions"
REGISTER_PAGE = "roadmap/register.md"
DECISION_PAGE = "docs/decisions.md"
GENERATED = (REGISTER_PAGE, DECISION_PAGE)

ITEM_RE = re.compile(r"\bR\d+\.\d+\b")
ROW_RE = re.compile(r"\bSR-\d+\b")
QUESTION_RE = re.compile(r"\bQ-\d+\b")
DECISION_RE = re.compile(r"\bD-\d+\b")

STATUSES = ("planned", "active", "blocked", "complete")
KINDS = ("limit", "watch", "defect", "proposal", "usability")
SIZES = ("S", "M", "L")
ROW_KEYS = ("kind", "family", "status", "opened", "activation", "effort", "impact", "count")
QUESTION_LABELS = (
    "Options:",
    "Recommendation:",
    "Default until answered:",
    "What waits on the answer:",
)
DECISION_LABELS = ("Decision:", "Alternative:", "Pinned by:")
DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")


def load_config(root: Path, local: bool = True) -> dict:
    """process.toml over DEFAULTS, one level of tables deep, then the
    host's own process.local.toml for the tables it may set."""
    config = {table: dict(values) for table, values in DEFAULTS.items()}
    path = root / "process.toml"
    if path.exists():
        with path.open("rb") as handle:
            for table, values in tomllib.load(handle).items():
                config.setdefault(table, {}).update(values)
    path = root / "process.local.toml"
    if local and path.exists():
        with path.open("rb") as handle:
            for table, values in tomllib.load(handle).items():
                allowed = LOCAL_TABLES.get(table, set())
                extra = set(values) - allowed if allowed is not None else set()
                if table not in LOCAL_TABLES or extra:
                    what = f"[{table}]" + (f" {', '.join(sorted(extra))}" if table in LOCAL_TABLES else "")
                    raise ConfigError(
                        f"process.local.toml sets {what}: a host's own file may set only [tiers], [launch], [hosts] "
                        f"and [manager] launch; everything else is the tree's, in process.toml")
                config.setdefault(table, {}).update(values)
    return config


class Lock:
    """One writer at a time on the clone's item state.  Held for a
    command's bookkeeping and given up around anything long."""

    def __init__(self, common: Path):
        (common / "items").mkdir(parents=True, exist_ok=True)
        self.handle = (common / "items" / ".lock").open("w")
        self.held = False

    def acquire(self) -> None:
        if not self.held:
            fcntl.flock(self.handle, fcntl.LOCK_EX)
            self.held = True

    def release(self) -> None:
        if self.held:
            fcntl.flock(self.handle, fcntl.LOCK_UN)
            self.held = False


@contextlib.contextmanager
def locked(common: Path):
    lock = Lock(common)
    lock.acquire()
    try:
        yield
    finally:
        lock.release()
        lock.handle.close()


def claims(common: Path) -> dict:
    """The highest number of each kind given out to work that is no item."""
    path = common / "items" / "claims.json"
    return json.loads(path.read_text()) if path.exists() else {}


EFFORTS = ("low", "medium", "high")


def role_model(config: dict, role: str) -> tuple:
    """(tier, model on this host or "", effort) for a role."""
    entry = config.get("roles", {}).get(role)
    if entry is None:
        raise KeyError(role)
    tiers = config.get("tiers", {})
    # A tier the host has no model for runs on the standard one.
    return entry["tier"], tiers.get(entry["tier"]) or tiers.get("standard", ""), entry["effort"]


REVIEW_LEVELS = ("off", "marked", "all")


def role_problems(config: dict) -> list:
    out = []
    cap = config.get("models", {}).get("max_effort", "high")
    if cap not in EFFORTS:
        out.append(f"models.max_effort is one of {', '.join(EFFORTS)}")
        cap = "high"
    if config.get("review", {}).get("level") not in REVIEW_LEVELS:
        out.append(f"review.level is one of {', '.join(REVIEW_LEVELS)}")
    for role, entry in config.get("roles", {}).items():
        if not isinstance(entry, dict) or set(entry) != {"tier", "effort"}:
            out.append(f"role `{role}` is `{{ tier = ..., effort = ... }}`")
            continue
        if entry["tier"] not in config.get("tiers", {}):
            out.append(f"role `{role}` names the tier `{entry['tier']}`, which [tiers] does not declare")
        if entry["effort"] not in EFFORTS:
            out.append(f"role `{role}`: effort is one of {', '.join(EFFORTS)}")
        elif EFFORTS.index(entry["effort"]) > EFFORTS.index(cap):
            out.append(f"role `{role}` runs at `{entry['effort']}`, above models.max_effort `{cap}`")
    return out


def git(*args: str, cwd: Path, check: bool = True) -> str:
    result = subprocess.run(
        ["git", *args], cwd=cwd, text=True, capture_output=True, check=False
    )
    if check and result.returncode != 0:
        raise GitError(f"git {' '.join(args)}: {result.stderr.strip() or result.stdout.strip()}")
    return result.stdout.strip()


class GitError(RuntimeError):
    pass


def decision_prefix(config: dict | None = None) -> str:
    return (config or DEFAULTS).get("ids", {}).get("decision_prefix", "D-")


def decision_re(config: dict | None = None) -> re.Pattern:
    return re.compile(rf"\b{re.escape(decision_prefix(config))}\d+\b")


def number(identity: str) -> int:
    match = re.search(r"(\d+)$", identity)
    if not match:
        raise ValueError(f"no number in identity {identity!r}")
    return int(match.group(1))


def prose_lines(text: str):
    """(line number, line with code spans blanked) for every line outside a
    fenced block.  An identity in a code span or a fence is a spelling, not
    a citation."""
    fence = None
    for index, line in enumerate(text.splitlines(), 1):
        stripped = line.lstrip()
        marker = stripped[:3]
        if fence:
            if marker == fence:
                fence = None
            continue
        if marker in ("```", "~~~"):
            fence = marker
            continue
        yield index, re.sub(r"`[^`]*`", "``", line)


# ---------------------------------------------------------------- roadmap


@dataclass
class Item:
    identity: str
    title: str
    phase: str
    line: int
    retired: bool = False
    statuses: list = field(default_factory=list)
    depends: list = field(default_factory=list)
    depends_lines: int = 0
    blocked: bool = False
    promotion: list = field(default_factory=list)
    review: list = field(default_factory=list)
    exit_evidence: bool = False
    done_bytes: int | None = None
    text: str = ""

    @property
    def status(self) -> str:
        return self.statuses[0] if self.statuses else ""

    @property
    def maintainer_promotes(self) -> bool:
        return "maintainer" in self.promotion

    @property
    def review_required(self) -> bool:
        return "required" in self.review


@dataclass
class Roadmap:
    items: dict
    phases: dict  # identity -> {"title", "line", "retired", "gate"}
    problems: list  # (line, message)

    def complete_count(self) -> int:
        return sum(1 for item in self.items.values() if item.status == "complete")

    def pointer(self) -> Item | None:
        """The serial lane's item: the first in document order that is
        active, or planned with its dependencies complete."""
        for item in self.items.values():
            if item.status == "active":
                return item
            if item.status == "planned" and self.ready(item):
                return item
        return None

    def ready(self, item: Item) -> bool:
        return all(
            dep in self.items and self.items[dep].status == "complete"
            for dep in item.depends
        )


PHASE_HEADING = re.compile(r"^## (R\d+) — (.+)$")
ITEM_HEADING = re.compile(r"^### (R\d+\.\d+) — (.+)$")
GATE_HEADING = re.compile(r"^### (R\d+) gate$")


def parse_roadmap(text: str, config: dict) -> Roadmap:
    items: dict = {}
    phases: dict = {}
    problems: list = []
    phase = None
    item = None
    in_done = False
    lines = text.splitlines()
    prose = {index for index, _ in prose_lines(text)}

    for index, line in enumerate(lines, 1):
        if index not in prose:
            if item:
                item.text += line + "\n"
            continue
        if line.startswith("## "):
            item, in_done = None, False
            match = PHASE_HEADING.match(line)
            phase = match.group(1) if match else None
            if match:
                if phase in phases:
                    problems.append((index, f"phase {phase} has two headings"))
                phases[phase] = {
                    "title": match.group(2),
                    "line": index,
                    "retired": match.group(2).endswith("(retired)"),
                    "gate": False,
                }
            elif re.match(r"^## R\d", line):
                problems.append((index, "a phase heading reads `## R1 — Title`"))
            continue
        if line.startswith("### "):
            item, in_done = None, False
            match = ITEM_HEADING.match(line)
            gate = GATE_HEADING.match(line)
            if match:
                identity = match.group(1)
                if identity in items:
                    problems.append((index, f"item {identity} has two headings"))
                    continue
                if phase != identity.split(".")[0]:
                    problems.append((index, f"item {identity} is not under its phase's heading"))
                item = Item(
                    identity=identity,
                    title=match.group(2),
                    phase=identity.split(".")[0],
                    line=index,
                    retired=match.group(2).endswith("(retired)"),
                )
                items[identity] = item
            elif gate:
                if gate.group(1) != phase:
                    problems.append((index, f"{gate.group(1)}'s gate is not under its phase's heading"))
                elif phase in phases:
                    phases[phase]["gate"] = True
            elif re.match(r"^### R\d", line):
                problems.append((index, "an item heading reads `### R1.10 — Title`, a gate `### R1 gate`"))
            continue
        if item is None:
            continue
        item.text += line + "\n"
        if in_done:
            if line.strip():
                item.done_bytes += len(line.encode()) + 1
            else:
                in_done = False
            continue
        if line.startswith("Status:"):
            item.statuses.append(line[7:].strip())
        elif line.startswith("Depends on:"):
            item.depends_lines += 1
            value = line[11:].strip()
            if value != "none":
                item.depends += [part.strip() for part in value.split(",")]
        elif line.startswith("Blocked because:"):
            item.blocked = True
        elif line.startswith("Promotion:"):
            item.promotion.append(line[10:].strip())
        elif line.startswith("Review:"):
            item.review.append(line[7:].strip())
        elif line.startswith("Exit evidence:"):
            item.exit_evidence = True
        elif line.startswith("Done:"):
            if item.done_bytes is not None:
                problems.append((index, f"{item.identity} has two `Done:` paragraphs"))
            item.done_bytes = len(line.encode()) + 1
            in_done = True

    for identity, entry in phases.items():
        members = [item for item in items.values() if item.phase == identity]
        if entry["retired"]:
            if members or entry["gate"]:
                problems.append((entry["line"], f"retired phase {identity} keeps no item and no gate"))
        elif not entry["gate"]:
            problems.append((entry["line"], f"phase {identity} has no `### {identity} gate`"))

    for item in items.values():
        where, name = item.line, item.identity
        if item.retired:
            if item.statuses or item.depends_lines or item.promotion or item.review:
                problems.append((where, f"retired item {name} keeps no status, dependency, promotion or review line"))
            continue
        if len(item.statuses) != 1:
            problems.append((where, f"{name} needs exactly one `Status:` line"))
        elif item.status not in STATUSES:
            problems.append((where, f"{name}: status `{item.status}` is not one of {', '.join(STATUSES)}"))
        if item.depends_lines != 1:
            problems.append((where, f"{name} needs exactly one `Depends on:` line (`none` or item identities)"))
        if not item.exit_evidence:
            problems.append((where, f"{name} has no `Exit evidence:`"))
        if item.blocked != (item.status == "blocked"):
            problems.append((where, f"{name}: `Blocked because:` goes with the status `blocked` and no other"))
        if any(value != "maintainer" for value in item.promotion) or len(item.promotion) > 1:
            problems.append((where, f"{name}: the only promotion line is `Promotion: maintainer`"))
        if any(value != "required" for value in item.review) or len(item.review) > 1:
            problems.append((where, f"{name}: the only review line is `Review: required`"))
        if (item.done_bytes is not None) != (item.status == "complete"):
            problems.append((where, f"{name}: a `Done:` paragraph goes with the status `complete` and no other"))
        limit = config["budgets"]["done"]
        if item.done_bytes and item.done_bytes > limit:
            problems.append(
                (where, f"{name}: its `Done:` paragraph is {item.done_bytes} bytes, over {limit}; "
                        "the reasoning goes in the commit and the decisions")
            )
        for dep in item.depends:
            other = items.get(dep)
            if dep == name or other is None or other.retired:
                problems.append((where, f"{name} depends on `{dep}`, which is no live item"))
            elif item.status in ("active", "complete") and other.status != "complete":
                problems.append((where, f"{name} is {item.status} while its dependency {dep} is not complete"))
    return Roadmap(items=items, phases=phases, problems=problems)


def set_status(text: str, identity: str, status: str) -> str:
    """The roadmap's text with the item's status line rewritten."""
    out, inside, changed = [], False, False
    for line in text.splitlines(keepends=True):
        if line.startswith("#"):
            inside = line.startswith(f"### {identity} — ")
        elif inside and not changed and line.startswith("Status:"):
            line = f"Status: {status}\n"
            changed = True
        out.append(line)
    if not changed:
        raise ValueError(f"{identity} has no status line to rewrite")
    return "".join(out)


# ---------------------------------------------------------------- records


def split_front_matter(text: str):
    """(keys, body, problem) of a register row."""
    lines = text.splitlines()
    if not lines or lines[0] != "---" or "---" not in lines[1:]:
        return {}, text, "no front matter between `---` lines"
    end = lines.index("---", 1)
    keys = {}
    for line in lines[1:end]:
        if ":" not in line:
            return {}, text, f"front matter line `{line}` is not `key: value`"
        key, value = line.split(":", 1)
        if key.strip() in keys:
            return {}, text, f"front matter key `{key.strip()}` twice"
        keys[key.strip()] = value.strip()
    return keys, "\n".join(lines[end + 1:]).strip(), None


def row_scheduled_on(status: str) -> list:
    if not status.startswith("scheduled"):
        return []
    return ITEM_RE.findall(status)


def labelled(text: str, label: str) -> str | None:
    """The paragraph that opens with **label**, without the label."""
    match = re.search(
        r"^\*\*" + re.escape(label) + r"\*\*(.*?)(?=^\*\*[A-Z][^*\n]*\*\*|\Z)",
        text,
        re.M | re.S,
    )
    return match.group(1).strip() if match else None


# Who answered is named: the maintainer, or whoever the maintainer gave the question to.
ANSWER_RE = re.compile(r"^\*\*Answer \((\d{4}-\d{2}-\d{2}), [^)\n]+\):\*\*", re.M)


def question_parts(text: str) -> dict:
    lines = text.splitlines()
    heading = lines[0] if lines else ""
    asked = next((line for line in lines[1:] if line.strip()), "")
    parts = {label: labelled(text, label) for label in QUESTION_LABELS}
    return {
        "heading": heading,
        "asked": asked,
        "parts": parts,
        "answered": bool(ANSWER_RE.search(text)),
        "answer_like": bool(re.search(r"^\*\*Answer", text, re.M)),
    }


def identities(root: Path, directory: str, prefix: str | None = None) -> list:
    folder = root / directory
    if not folder.is_dir():
        return []
    pattern = re.compile(rf"{re.escape(prefix)}\d+") if prefix else re.compile(r"[A-Z]+-?\d+")
    names = [path.stem for path in folder.glob("*.md") if pattern.fullmatch(path.stem)]
    return sorted(names, key=number)


def one_line(text: str, limit: int = 160) -> str:
    flat = " ".join(text.split()).replace("|", "\\|")
    return flat if len(flat) <= limit else flat[: limit - 4].rstrip() + " ..."


def render_register(root: Path) -> str:
    out = [
        "# The register",
        "",
        "Generated by `python3 check.py --generate` from the files under "
        "`roadmap/register/` and `roadmap/questions/`; edit those, never this.",
        "`ROADMAP.md`'s Mechanics says what a row and a question are.",
        "",
        "| Row | Family | Kind | Status | Opened | What stands |",
        "| --- | --- | --- | --- | --- | --- |",
    ]
    for name in identities(root, REGISTER_DIR):
        keys, body, _ = split_front_matter((root / REGISTER_DIR / f"{name}.md").read_text())
        first = body.split("\n\n")[0] if body else ""
        out.append(
            f"| [{name}](register/{name}.md) | {keys.get('family', '')} | {keys.get('kind', '')} "
            f"| {keys.get('status', '')} | {keys.get('opened', '')} | {one_line(first)} |"
        )
    out += [
        "",
        "## Open questions",
        "",
        "| Question | Asked | Default until answered | What waits on the answer |",
        "| --- | --- | --- | --- |",
    ]
    for name in identities(root, QUESTION_DIR):
        found = question_parts((root / QUESTION_DIR / f"{name}.md").read_text())
        if found["answered"]:
            continue
        title = found["heading"].split(" — ", 1)[-1]
        parts = found["parts"]
        out.append(
            f"| [{name}](questions/{name}.md): {one_line(title)} | {one_line(found['asked'])} "
            f"| {one_line(parts['Default until answered:'] or '')} "
            f"| {one_line(parts['What waits on the answer:'] or '')} |"
        )
    return "\n".join(out) + "\n"


def render_decisions(root: Path) -> str:
    config = load_config(root, local=False)
    out = [
        "# Decisions",
        "",
        "Generated by `python3 check.py --generate` from the files under "
        "`docs/decisions/`; edit those, never this.",
        "A decision is a rule that was a choice: what was chosen, the "
        "alternative, and what pins it.",
        "",
        "| Decision | Title | Standing |",
        "| --- | --- | --- |",
    ]
    for name in identities(root, DECISION_DIR, prefix=decision_prefix(config)):
        text = (root / DECISION_DIR / f"{name}.md").read_text()
        heading = text.splitlines()[0] if text else ""
        superseded = labelled(text, "Superseded by:")
        standing = f"superseded by {superseded}" if superseded else "yes"
        out.append(
            f"| [{name}](decisions/{name}.md) | {one_line(heading.split(' — ', 1)[-1])} | {one_line(standing)} |"
        )
    return "\n".join(out) + "\n"


RENDERERS = {REGISTER_PAGE: render_register, DECISION_PAGE: render_decisions}
