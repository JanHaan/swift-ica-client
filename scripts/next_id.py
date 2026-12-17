#!/usr/bin/env python3
"""Give out the next decision, register row or question number.

    next_id.py --decision [--file --title TEXT]
    next_id.py --row [--file]
    next_id.py --question [--file --asked-by WHO --title TEXT]
    next_id.py --delete SR-12 [SR-13 ...]
    next_id.py --keep SR-12 WHY

Run from an item's worktree it gives the lowest unused number of the block
`item.py start` reserved for that item, so parallel items never take the
same one.  Anywhere else it gives the first number above every file in
this checkout and every block any item of the clone holds; two branches
that still take the same number collide as an add/add conflict on the
file, which is the detection, and the integrator renumbers the later one.

--file writes the record with its parts to fill in; check.py refuses a
part left as TODO.  --delete removes settled rows and regenerates the
register page; say why in the commit message.  --keep restarts an aged
row's count with one sentence saying why it stays.
"""

from __future__ import annotations

import argparse
import datetime
import json
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import projectlib as lib  # noqa: E402
import sharedstate  # noqa: E402

KINDS = {
    "decision": ("D", lib.DECISION_DIR),
    "row": ("SR", lib.REGISTER_DIR),
    "question": ("Q", lib.QUESTION_DIR),
}


def states(root: Path) -> list:
    try:
        common = Path(lib.git("rev-parse", "--path-format=absolute", "--git-common-dir", cwd=root))
    except (lib.GitError, OSError):
        return []
    return [json.loads(path.read_text()) for path in common.glob("items/**/state.json")]


def kind_spec(root: Path, kind: str) -> tuple[str, str]:
    if kind == "decision":
        return lib.decision_prefix(lib.load_config(root, local=False)), lib.DECISION_DIR
    if kind == "row":
        return "SR-", lib.REGISTER_DIR
    return "Q-", lib.QUESTION_DIR


def allocate(root: Path, kind: str) -> str:
    prefix, directory = kind_spec(root, kind)
    used = {lib.number(name) for name in lib.identities(root, directory, prefix=prefix)}
    every = states(root)
    here = root.resolve()
    for state in every:
        if Path(state["worktree"]).resolve() == here and kind in state.get("reserved", {}):
            low, high = state["reserved"][kind]
            free = [n for n in range(low, high + 1) if n not in used]
            if free:
                return f"{prefix}{free[0]}"
            print(f"next_id.py: {state['name']}'s block of {kind} numbers is used up; taking one above every block",
                  file=sys.stderr)
    try:
        common = Path(lib.git("rev-parse", "--path-format=absolute", "--git-common-dir", cwd=root))
    except (lib.GitError, OSError):
        return f"{prefix}{max(used, default=0) + 1}"
    with lib.locked(common):  # a number given out is claimed, so the next caller gets another
        top = max(used, default=0)
        for state in states(root):
            top = max(top, state.get("reserved", {}).get(kind, [0, 0])[1])
        taken = lib.claims(common)
        top = max(top, taken.get(kind, 0)) + 1
        main_checkout = Path(lib.git("worktree", "list", "--porcelain", cwd=root).splitlines()[0].split(" ", 1)[1])
        remote = lib.load_config(main_checkout, local=False)["project"]["remote"]
        if remote:  # agreed with every other clone
            shared = sharedstate.Shared(main_checkout, common, remote)
            top = shared.reserve({kind: top - 1}, {kind: 1})[kind][0]
        taken[kind] = top
        (common / "items" / "claims.json").write_text(json.dumps(taken) + "\n")
    return f"{prefix}{top}"


def skeleton(root: Path, kind: str, identity: str, args) -> str:
    today = datetime.date.today().isoformat()
    if kind == "row":
        config = lib.load_config(root)
        roadmap = lib.parse_roadmap((root / lib.ROADMAP).read_text(), config)
        return (
            "---\n"
            f"kind: TODO one of {', '.join(lib.KINDS)}\n"
            f"family: TODO one of {', '.join(config['register']['families'])}\n"
            "status: open\n"
            f"opened: {today}\n"
            "activation: TODO what triggers this row, usually the next item that touches a named path\n"
            "effort: TODO S, M or L\n"
            "impact: TODO S, M or L\n"
            f"count: {roadmap.complete_count()}\n"
            "---\n\n"
            "TODO what stands: the symptom as it was met and what the person was doing.\n\n"
            "Completion: TODO what would complete it.\n"
        )
    if kind == "question":
        return (
            f"# {identity} — {(args.title or 'TODO the question').rstrip('?')}?\n\n"
            f"Asked by {args.asked_by or 'TODO who'} on {today}.\n\n"
            "TODO what the maintainer needs to decide it: the facts, measured where they can be.\n\n"
            "**Options:**\n\n1. TODO\n2. TODO\n\n"
            "**Recommendation:** TODO the option and why.\n\n"
            "**Default until answered:** TODO what is done meanwhile, in words.\n\n"
            "**What waits on the answer:** TODO the work it holds up, or `nothing`.\n"
        )
    return (
        f"# {identity} — {args.title or 'TODO the rule in a few words'}\n\n"
        f"Decided {today}.\n\n"
        "**Decision:** TODO the rule, stated so that it can be checked (do not cite item or row numbers here; "
        "check.py refuses them outside ROADMAP.md).\n\n"
        "**Alternative:** TODO what was not chosen, and why.\n\n"
        "**Pinned by:** TODO the test or check that holds it, as a path in backticks and in the tree by this\n"
        "commit; or the words not pinned: and why nothing can hold it.\n"
    )


def regenerate(root: Path) -> None:
    subprocess.run([sys.executable, str(root / "check.py"), "--generate"], cwd=root, capture_output=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    what = parser.add_mutually_exclusive_group(required=True)
    what.add_argument("--decision", action="store_true")
    what.add_argument("--row", action="store_true")
    what.add_argument("--question", action="store_true")
    what.add_argument("--delete", nargs="+", metavar="ROW")
    what.add_argument("--keep", nargs=2, metavar=("ROW", "WHY"))
    parser.add_argument("--file", action="store_true", help="write the record with its parts to fill in")
    parser.add_argument("--asked-by", help="the item, or what the work is, that asks a question")
    parser.add_argument("--title", help="a decision's title, or a question without its question mark")
    args = parser.parse_args()
    try:
        root = Path(lib.git("rev-parse", "--show-toplevel", cwd=Path.cwd()))
    except (lib.GitError, OSError):
        root = Path(__file__).resolve().parent.parent

    if args.delete:
        for identity in args.delete:
            path = root / lib.REGISTER_DIR / f"{identity}.md"
            if not path.exists():
                print(f"next_id.py: {identity} has no file", file=sys.stderr)
                return 1
            path.unlink()
            print(f"deleted {identity}; say why in the commit message, and put any citation of it in a code span")
        regenerate(root)
        return 0
    if args.keep:
        identity, why = args.keep
        path = root / lib.REGISTER_DIR / f"{identity}.md"
        if not path.exists():
            print(f"next_id.py: {identity} has no file", file=sys.stderr)
            return 1
        roadmap = lib.parse_roadmap((root / lib.ROADMAP).read_text(), lib.load_config(root))
        lines = path.read_text().rstrip("\n").split("\n")
        lines = [f"count: {roadmap.complete_count()}" if line.startswith("count:") and index < lines.index("---", 1)
                 else line for index, line in enumerate(lines)]
        path.write_text("\n".join(lines) + f"\n\nKept: {why}\n")
        regenerate(root)
        print(f"{identity} kept; its count restarts")
        return 0

    kind = "decision" if args.decision else "row" if args.row else "question"
    identity = allocate(root, kind)
    if args.file:
        path = root / KINDS[kind][1] / f"{identity}.md"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(skeleton(root, kind, identity, args))
        print(f"{identity}: wrote {path.relative_to(root)}; fill in each TODO, then `python3 check.py --generate`")
    else:
        print(identity)
    return 0


if __name__ == "__main__":
    sys.exit(main())
