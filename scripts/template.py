#!/usr/bin/env python3
"""Start a project from the template, and take the template's later changes.

    template.py init NAME [--origin URL]   in a fresh clone of the template: make it the project NAME
    template.py update [--check]           merge the template's newer commits into this branch

`init` keeps the clone's history, so that the project and the template
share an ancestor: it renames the clone's `origin` to `template`, writes
the project's name and the template's address into process.toml and
commits.  With --origin it also adds the project's own remote, sets it as
the project's remote in that same commit and pushes, so that the first
item already starts with the state shared through it.

`update` fetches the `template` remote and merges its branch.  Because
the histories are shared, Git merges the template's changes into
whatever the project has tuned and stops on a real conflict.  Run it as
named work, `item.py start template-update --work ...`, in that work's
worktree, so that the merged tree is gated and promoted like any other.
`update --check` only says whether there is anything to merge, from any
checkout.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import projectlib as lib  # noqa: E402
from projectlib import git  # noqa: E402


def set_value(text: str, table: str, key: str, value: str) -> str:
    """process.toml with `key` of `[table]` set, the table added if absent."""
    pattern = re.compile(rf"(^\[{re.escape(table)}\]\n(?:(?!^\[).*\n)*?)^{re.escape(key)} = \"[^\"]*\"", re.M)
    if pattern.search(text):
        return pattern.sub(lambda match: f'{match.group(1)}{key} = "{value}"', text, count=1)
    if re.search(rf"^\[{re.escape(table)}\]\n", text, re.M):
        return re.sub(rf"^\[{re.escape(table)}\]\n", f'[{table}]\n{key} = "{value}"\n', text, count=1, flags=re.M)
    return text.rstrip("\n") + f'\n\n[{table}]\n{key} = "{value}"\n'


def cmd_init(root: Path, args) -> int:
    if not re.fullmatch(r"[A-Za-z][A-Za-z0-9 ._-]*", args.name):
        print("template.py: a project's name starts with a letter and holds letters, digits, spaces, . _ -", file=sys.stderr)
        return 1
    config = lib.load_config(root, local=False)
    remote = config["template"]["remote"]
    if config["template"]["source"]:
        print(f"template.py: this is already the project {config['project']['name']}, started from "
              f"{config['template']['source']}", file=sys.stderr)
        return 1
    if git("status", "--porcelain", cwd=root):
        print("template.py: the clone has uncommitted changes; init starts from the template as cloned", file=sys.stderr)
        return 1
    remotes = git("remote", cwd=root).split()
    if "origin" not in remotes:
        print("template.py: there is no `origin` remote to take the template's address from; clone the template "
              "first", file=sys.stderr)
        return 1
    source = git("remote", "get-url", "origin", cwd=root)
    commit = git("rev-parse", "HEAD", cwd=root)
    git("remote", "rename", "origin", remote, cwd=root)
    path = root / "process.toml"
    text = set_value(path.read_text(), "project", "name", args.name)
    text = set_value(text, "template", "source", source)
    main = config["project"]["main"]
    if args.origin:
        git("remote", "add", "origin", args.origin, cwd=root)
        text = set_value(text, "project", "remote", "origin")
    path.write_text(text)
    git("add", "process.toml", cwd=root)
    git("commit", "-q", "-m", f"Start {args.name} from the project template at {commit[:12]}", cwd=root)
    print(f"{args.name} starts from the template at {commit[:12]}; the template's remote is now `{remote}`.")
    if args.origin:
        pushed = git("push", "-q", "-u", "origin", main, cwd=root, check=False) is not None and \
            git("rev-parse", "-q", "--verify", f"origin/{main}", cwd=root, check=False) == git("rev-parse", "HEAD", cwd=root)
        if pushed:
            print(f"`origin` is {args.origin}; {main} is pushed, and the project's state is shared through it.")
        else:
            print(f"`origin` is {args.origin}, but the push to it failed.  The project is initialized and the "
                  f"setting is committed; once the remote can be reached, finish with:\n"
                  f"     git push -u origin {main}", file=sys.stderr)
        first = "Next:"
    else:
        first = f"""Next, without a remote of its own the project's state stays in this clone.  To share it later:
     git remote add origin URL && git push -u origin {main}
     then set `remote = "origin"` under [project] in process.toml and commit that on {main}; it is the
     one setting made outside an item, since no item can start through a remote that is not yet set.
Then:"""
    print(f"""{first}
  1. Read docs/environments.md for your harness, and copy process.local.toml.example to process.local.toml.
  2. scripts/py scripts/item.py start R1.10   (the roadmap's first item makes the documents the project's own)""")
    return 0


def cmd_update(root: Path, args) -> int:
    config = lib.load_config(root, local=False)
    remote, branch = config["template"]["remote"], config["template"]["branch"]
    if remote not in git("remote", cwd=root).split():
        source = config["template"]["source"]
        if not source:
            print("template.py: process.toml names no template source; this tree was not started with `init`",
                  file=sys.stderr)
            return 1
        git("remote", "add", remote, source, cwd=root)
    git("fetch", "-q", remote, cwd=root)
    target = f"{remote}/{branch}"
    behind = git("rev-list", "--count", f"HEAD..{target}", cwd=root)
    if behind == "0":
        print(f"nothing new on {target}")
        return 0
    print(git("log", "--oneline", f"HEAD..{target}", cwd=root))
    if args.check:
        print(f"{behind} commit(s) to merge: start named work (`item.py start template-update --work ...`) and "
              "run `template.py update` in its worktree")
        return 0
    if git("status", "--porcelain", cwd=root):
        print("template.py: the worktree has uncommitted changes", file=sys.stderr)
        return 1
    merged = git("merge", "--no-edit", "-m", f"Merge the project template at {git('rev-parse', '--short', target, cwd=root)}",
                 target, cwd=root, check=False)
    conflicted = git("diff", "--name-only", "--diff-filter=U", cwd=root)
    if conflicted:
        print(f"the template's changes conflict with the project's in:\n{conflicted}\n"
              "resolve them, run `python3 check.py --generate`, and commit; then gate the result", file=sys.stderr)
        return 1
    print(merged.splitlines()[-1] if merged else "merged")
    print("merged; run `python3 check.py --generate`, commit what it writes, and gate the result")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("init"); p.add_argument("name"); p.add_argument("--origin", metavar="URL")
    sub.add_parser("update").add_argument("--check", action="store_true")
    args = parser.parse_args()
    try:
        root = Path(git("rev-parse", "--show-toplevel", cwd=Path.cwd()))
        return {"init": cmd_init, "update": cmd_update}[args.command](root, args)
    except (lib.GitError, lib.ConfigError) as error:
        print(f"template.py: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
