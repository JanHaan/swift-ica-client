#!/usr/bin/env python3
"""Every cheap textual invariant of the project's documents.

    python3 check.py              # check; exit 1 names each defect
    python3 check.py --generate   # write the generated pages, then check

It holds the forms ROADMAP.md's Mechanics and docs/process.md state: the
roadmap's items, the register's rows, cap and age rule, the questions, the
decisions, where an identity may be cited, the generated pages, relative
links, and the size budgets.  It is mechanical: it does not establish that
a document is accurate.  Extend it when a new mechanically checkable
invariant is introduced or when it misses a textual defect, with a control
in scripts/tests/test_check.py that shows the refusal firing.
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT / "scripts"))

import projectlib as lib  # noqa: E402


class Report:
    def __init__(self):
        self.problems = []
        self.notes = []

    def add(self, path, line, message):
        self.problems.append(f"{path}:{line}: {message}" if line else f"{path}: {message}")


def markdown_files(root: Path) -> list:
    """Every Markdown file Git tracks or would track; .scratch/ and anything
    else ignored is a stream's own notes and is not read."""
    try:
        listed = subprocess.run(
            ["git", "ls-files", "-co", "--exclude-standard", "*.md"],
            cwd=root, text=True, capture_output=True, check=True,
        ).stdout.split("\n")
        names = [name for name in listed if name and (root / name).exists()]
    except (OSError, subprocess.CalledProcessError):
        names = [
            str(path.relative_to(root))
            for path in root.rglob("*.md")
            if not any(part.startswith(".") and part != ".agents" and part != ".claude"
                       for part in path.relative_to(root).parts)
        ]
    # The script tests' fixture project is a project of its own, checked where the tests place it.
    excluded = ("scripts/tests/fixture/", *lib.load_config(root, local=False)["check"]["exclude"])
    names = [name for name in names if not name.startswith(excluded)]
    seen, out = set(), []
    for name in sorted(names):
        real = (root / name).resolve()
        if real not in seen:  # a symlinked alias is read once
            seen.add(real)
            out.append(name)
    return out


def check_guide(root, config, report):
    guide = root / "AGENTS.md"
    if not guide.exists():
        report.add("AGENTS.md", 0, "the agent guide is missing")
        return
    size = len(guide.read_bytes())
    limit = config["budgets"]["agents"]
    if size > limit:
        report.add("AGENTS.md", 0, f"{size} bytes, over its budget of {limit}; move detail to its maintained reference")
    alias = root / "CLAUDE.md"
    if not alias.is_symlink() or os.readlink(alias) != "AGENTS.md":
        report.add("CLAUDE.md", 0, "must be a symlink to AGENTS.md, so every harness reads one text")
    for problem in lib.role_problems(config):
        report.add("process.toml", 0, problem)
    process = root / "docs/process.md"
    if process.exists():
        size = len(process.read_bytes())
        limit = config["budgets"]["process"]
        if size > limit:
            report.add("docs/process.md", 0, f"{size} bytes, over its budget of {limit}; it says what is done now, "
                                             "and how a rule came about goes in its commit")


def check_roadmap(root, config, report):
    path = root / lib.ROADMAP
    if not path.exists():
        report.add(lib.ROADMAP, 0, "the roadmap is missing")
        return lib.Roadmap(items={}, phases={}, problems=[])
    roadmap = lib.parse_roadmap(path.read_text(), config)
    for line, message in roadmap.problems:
        report.add(lib.ROADMAP, line, message)
    return roadmap


def check_register(root, config, roadmap, report):
    open_rows = 0
    complete = roadmap.complete_count()
    for name in lib.identities(root, lib.REGISTER_DIR):
        rel = f"{lib.REGISTER_DIR}/{name}.md"
        text = (root / rel).read_text()
        keys, body, problem = lib.split_front_matter(text)
        if problem:
            report.add(rel, 1, problem)
            continue
        for key in lib.ROW_KEYS:
            if key not in keys:
                report.add(rel, 1, f"front matter lacks `{key}`")
        for key in keys:
            if key not in lib.ROW_KEYS:
                report.add(rel, 1, f"front matter key `{key}` is not one of {', '.join(lib.ROW_KEYS)}")
        if "TODO" in text:
            report.add(rel, 0, "a part is still `TODO`")
        if keys.get("kind") not in lib.KINDS:
            report.add(rel, 1, f"kind is one of {', '.join(lib.KINDS)}")
        if keys.get("family") not in config["register"]["families"]:
            report.add(rel, 1, "family is one of process.toml's register.families: "
                               + ", ".join(config["register"]["families"]))
        for key in ("effort", "impact"):
            if keys.get(key) not in lib.SIZES:
                report.add(rel, 1, f"{key} is S, M or L")
        if not lib.DATE_RE.match(keys.get("opened", "")):
            report.add(rel, 1, "opened is a date, YYYY-MM-DD")
        if not keys.get("activation"):
            report.add(rel, 1, "activation says what triggers the row")
        if not body:
            report.add(rel, 0, "the body says what stands and what would complete it")
        status = keys.get("status", "")
        scheduled = lib.row_scheduled_on(status)
        if status == "open":
            open_rows += 1
            count = keys.get("count", "")
            if not count.isdigit():
                report.add(rel, 1, "count is the number of complete items when the row was filed or last kept")
            else:
                stood = complete - int(count)
                if stood > config["register"]["age"]:
                    report.add(
                        rel, 1,
                        f"open through {stood} completed items, over {config['register']['age']}: schedule it on an "
                        f"item that names it, put its retirement to the maintainer as a question, or keep it with "
                        f"`python3 scripts/next_id.py --keep {name} WHY`",
                    )
        elif scheduled and re.fullmatch(r"scheduled: R\d+\.\d+(, R\d+\.\d+)*", status):
            for identity in scheduled:
                item = roadmap.items.get(identity)
                if item is None or item.retired:
                    report.add(rel, 1, f"scheduled on `{identity}`, which is no live item")
                elif name not in lib.ROW_RE.findall(item.text):
                    report.add(rel, 1, f"scheduled on {identity}, whose text does not name {name}")
                elif item.status == "complete":
                    report.add(rel, 1, f"scheduled on {identity}, which is complete: delete the row or reopen it")
        else:
            report.add(rel, 1, "status is `open` or `scheduled: R1.10[, R1.20]`")
    cap = config["register"]["cap"]
    if open_rows > cap:
        report.add(lib.REGISTER_DIR, 0, f"{open_rows} open rows, over the cap of {cap}: schedule, settle or put "
                                        "enough to the maintainer before an item closes")


def check_questions(root, report):
    for name in lib.identities(root, lib.QUESTION_DIR):
        rel = f"{lib.QUESTION_DIR}/{name}.md"
        text = (root / rel).read_text()
        found = lib.question_parts(text)
        if not re.fullmatch(rf"# {name} — .+\?", found["heading"]):
            report.add(rel, 1, f"begins with the question as its heading, `# {name} — ...?`")
        if not re.fullmatch(r"Asked by .+ on \d{4}-\d{2}-\d{2}\.", found["asked"]):
            report.add(rel, 0, "its second line reads `Asked by WHO on YYYY-MM-DD.`")
        for label, part in found["parts"].items():
            if not part:
                report.add(rel, 0, f"lacks its `**{label}**` paragraph")
        options = found["parts"]["Options:"] or ""
        numbers = re.findall(r"^(\d+)\. ", options, re.M)
        if len(numbers) < 2 or numbers != [str(n) for n in range(1, len(numbers) + 1)]:
            report.add(rel, 0, "options are a list numbered from 1, at least two")
        default = found["parts"]["Default until answered:"] or ""
        if re.fullmatch(r"(?i)(option )?\d+\.?", default.strip()):
            report.add(rel, 0, "the default says what it is in words, not by its option number alone")
        if found["answer_like"] and not found["answered"]:
            report.add(rel, 0, "an answer opens `**Answer (YYYY-MM-DD, WHO):**`, WHO being the maintainer or whoever answers for them")
        if "TODO" in text:
            report.add(rel, 0, "a part is still `TODO`")


def check_decisions(root, config, report):
    for name in lib.identities(root, lib.DECISION_DIR, prefix=lib.decision_prefix(config)):
        rel = f"{lib.DECISION_DIR}/{name}.md"
        text = (root / rel).read_text()
        heading = text.splitlines()[0] if text else ""
        if not re.fullmatch(rf"# {name} — .+", heading):
            report.add(rel, 1, f"begins `# {name} — Title`")
        for label in lib.DECISION_LABELS:
            if not lib.labelled(text, label):
                report.add(rel, 0, f"lacks its `**{label}**` paragraph")
        pinned = lib.labelled(text, "Pinned by:") or ""
        paths = re.findall(r"`([^`\s]+)`", pinned)
        unpinned = pinned.replace("`", "").startswith("not pinned:")
        if not paths and not unpinned:
            report.add(rel, 0, "`**Pinned by:**` names the test or check that holds the decision as a path in "
                               "backticks, or opens with the words not pinned: and says why nothing can")
        for path in [] if unpinned else paths:
            if "/" in path or "." in path:
                if not (root / path.split("::")[0]).exists():
                    report.add(rel, 0, f"pinned by `{path}`, which is not in the tree")
        if "TODO" in text:
            report.add(rel, 0, "a part is still `TODO`")


def check_spec(root, report):
    """A paragraph number is a citation anchor: defined once, four digits."""
    path = root / "SPEC.md"
    if not path.exists():
        return
    seen = {}
    for line, text in lib.prose_lines(path.read_text()):
        match = re.match(r"^\[(\d+)\](?!\()", text)
        if not match:
            continue
        number = match.group(1)
        if len(number) != 4:
            report.add("SPEC.md", line, f"paragraph number [{number}] is not four digits")
        elif number in seen:
            report.add("SPEC.md", line, f"paragraph [{number}] is already defined on line {seen[number]}; "
                                        "a number is never reused")
        else:
            seen[number] = line


def check_citations(root, config, files, roadmap, report):
    rows = set(lib.identities(root, lib.REGISTER_DIR, prefix="SR-"))
    questions = set(lib.identities(root, lib.QUESTION_DIR, prefix="Q-"))
    decisions = set(lib.identities(root, lib.DECISION_DIR, prefix=lib.decision_prefix(config)))
    decision_re = lib.decision_re(config)
    for name in files:
        if name in lib.GENERATED:
            continue
        work_file = name == lib.ROADMAP or name.startswith("roadmap/")
        for line, text in lib.prose_lines((root / name).read_text()):
            cited = (
                [(identity, "item") for identity in lib.ITEM_RE.findall(text)]
                + [(identity, "row") for identity in lib.ROW_RE.findall(text)]
                + [(identity, "question") for identity in lib.QUESTION_RE.findall(text)]
            )
            for identity, sort in cited:
                if not work_file:
                    report.add(name, line, f"cites the {sort} {identity}: work is cited in ROADMAP.md and under "
                                           "roadmap/ and nowhere else (an example goes in a code span)")
                elif sort == "item" and identity not in roadmap.items:
                    report.add(name, line, f"cites {identity}, which the roadmap does not hold")
                elif sort == "row" and identity not in rows:
                    report.add(name, line, f"cites {identity}, which has no file: a row that has left is cited in a code span")
                elif sort == "question" and identity not in questions:
                    report.add(name, line, f"cites {identity}, which has no file")
            for identity in decision_re.findall(text):
                if identity not in decisions:
                    report.add(name, line, f"cites {identity}, which has no file under {lib.DECISION_DIR}/")


def slug(heading: str) -> str:
    heading = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", heading.replace("`", ""))
    return re.sub(r"[^\w\- ]", "", heading.strip().lower()).replace(" ", "-")


def anchors(path: Path, cache: dict) -> set:
    if path not in cache:
        found, counts = set(), {}
        fence = None
        for line in path.read_text().splitlines():
            marker = line.lstrip()[:3]
            if fence:
                fence = None if marker == fence else fence
                continue
            if marker in ("```", "~~~"):
                fence = marker
                continue
            match = re.match(r"^#{1,6} (.+)$", line)
            if match:
                base = slug(match.group(1))
                seen = counts.get(base, 0)
                counts[base] = seen + 1
                found.add(base if seen == 0 else f"{base}-{seen}")
        cache[path] = found
    return cache[path]


def check_links(root, files, report):
    cache = {}
    for name in files:
        source = root / name
        for line, text in lib.prose_lines(source.read_text()):
            for target in re.findall(r"\]\(([^)\s]+)\)", text):
                if re.match(r"^[a-z][a-z0-9+.-]*:", target):
                    continue
                path_part, _, anchor = target.partition("#")
                goal = (source.parent / path_part).resolve() if path_part else source.resolve()
                if not goal.exists():
                    report.add(name, line, f"links to `{target}`, which does not exist")
                elif anchor and goal.suffix == ".md" and anchor not in anchors(goal, cache):
                    report.add(name, line, f"links to `{target}`, and that file has no such heading")


def check_generated(root, generate, report):
    for rel, render in lib.RENDERERS.items():
        wanted = render(root)
        path = root / rel
        if generate:
            path.parent.mkdir(parents=True, exist_ok=True)
            if not path.exists() or path.read_text() != wanted:
                path.write_text(wanted)
                report.notes.append(f"wrote {rel}")
        elif not path.exists() or path.read_text() != wanted:
            report.add(rel, 0, "stale: run `python3 check.py --generate`")


def check_template_marks(root, files, report):
    """A `TEMPLATE:` line marks a part the project has not written yet."""
    for name in files:
        for line, text in enumerate((root / name).read_text().splitlines(), 1):
            if text.startswith("> TEMPLATE:"):
                report.notes.append(f"{name}:{line}: still the template's: {text[11:].strip()}")


def run(root: Path, generate: bool = False) -> Report:
    report = Report()
    config = lib.load_config(root)
    check_generated(root, generate, report)
    files = markdown_files(root)
    check_guide(root, config, report)
    roadmap = check_roadmap(root, config, report)
    check_register(root, config, roadmap, report)
    check_questions(root, report)
    check_decisions(root, config, report)
    check_spec(root, report)
    check_citations(root, config, files, roadmap, report)
    check_links(root, files, report)
    check_template_marks(root, files, report)
    return report


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--generate", action="store_true",
                        help="write the generated pages (" + ", ".join(lib.GENERATED) + ") before checking")
    parser.add_argument("--root", type=Path, default=ROOT, help=argparse.SUPPRESS)
    args = parser.parse_args()
    try:
        report = run(args.root.resolve(), args.generate)
    except lib.ConfigError as error:
        print(f"check.py: {error}", file=sys.stderr)
        return 1
    for note in report.notes:
        print(f"note: {note}")
    for problem in report.problems:
        print(problem, file=sys.stderr)
    if report.problems:
        print(f"check.py: {len(report.problems)} defect(s)", file=sys.stderr)
        return 1
    print("check.py: every check passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
