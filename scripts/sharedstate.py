"""The process's state shared between clones, as refs on the remote.

A project with a remote keeps what must be seen and agreed by every
clone under refs/process/ there:

    refs/process/token          who holds the promotion token
    refs/process/numbers        the highest decision, row and question number given out
    refs/process/items/NAME     a running item's state, journal, brief and report
    refs/process/done/NAME      the same once it is finished
    refs/process/manager        the roadmap manager's ledger and handoffs

The token and the numbers are agreed by compare-and-swap: a push that
names the value it expects, which the remote accepts from exactly one
clone.  An item's state is written by the clone that holds its worktree
and read by the others.  The clone's own items/ directory stays the
working copy, and the whole of it when the project has no remote.
"""

from __future__ import annotations

import json
import shutil
import socket
import subprocess
from pathlib import Path

REFS = "refs/process"
SEEN = "refs/process-seen"  # what the remote held at the last fetch


class SharedError(RuntimeError):
    pass


class Shared:
    def __init__(self, main_checkout: Path, common: Path, remote: str):
        self.cwd = main_checkout
        self.common = common
        self.remote = remote
        self.me = f"{socket.gethostname()}:{main_checkout}"

    def run(self, *args: str, stdin: str | None = None) -> subprocess.CompletedProcess:
        return subprocess.run(["git", *args], cwd=self.cwd, text=True, capture_output=True, input=stdin)

    def out(self, *args: str, stdin: str | None = None) -> str:
        result = self.run(*args, stdin=stdin)
        if result.returncode != 0:
            raise SharedError(f"git {' '.join(args)}: {result.stderr.strip()}")
        return result.stdout.strip()

    # ---- one small value agreed by compare-and-swap

    def read(self, name: str) -> tuple:
        """(the ref's commit on the remote or "", its value or None)."""
        listed = self.run("ls-remote", self.remote, f"{REFS}/{name}")
        if listed.returncode != 0:
            raise SharedError(f"the remote `{self.remote}` cannot be reached, and the promotion token and the "
                              f"reserved numbers are agreed there: {listed.stderr.strip()}")
        if not listed.stdout.strip():
            return "", None
        sha = listed.stdout.split()[0]
        self.out("fetch", "-q", self.remote, f"{REFS}/{name}")
        return sha, json.loads(self.out("log", "-1", "--format=%B", sha))

    def write(self, name: str, value: dict, expect: str) -> bool:
        """Set the value if the remote still holds `expect` ("" for no ref)."""
        tree = self.out("hash-object", "-t", "tree", "-w", "--stdin", stdin="")
        parents = ["-p", expect] if expect else []
        sha = self.out("commit-tree", tree, *parents, "-m", json.dumps(value))
        ref = f"{REFS}/{name}"
        return self.run("push", "-q", f"--force-with-lease={ref}:{expect}", self.remote, f"{sha}:{ref}").returncode == 0

    def delete(self, name: str, expect: str) -> bool:
        ref = f"{REFS}/{name}"
        return self.run("push", "-q", f"--force-with-lease={ref}:{expect}", self.remote, f":{ref}").returncode == 0

    # ---- the promotion token

    def holder(self) -> dict | None:
        return self.read("token")[1]

    def take(self, name: str, why: str, at: str) -> dict | None:
        """None when the token is now this clone's NAME's; else its holder."""
        _, held = self.read("token")
        if held:
            return None if held["holder"] == name and held["clone"] == self.me else held
        if self.write("token", {"holder": name, "clone": self.me, "since": at, "why": why}, ""):
            return None
        return self.read("token")[1] or {"holder": "another clone", "clone": "?", "since": at}

    def release(self, name: str, anyone: bool = False) -> bool:
        sha, held = self.read("token")
        if held and held["holder"] == name and (anyone or held["clone"] == self.me):
            return self.delete("token", sha)
        return False

    # ---- numbers

    def reserve(self, tops: dict, sizes: dict) -> dict:
        """A block of each kind above `tops` and above every block any
        clone took, agreed on the remote."""
        for _ in range(12):
            sha, taken = self.read("numbers")
            taken = taken or {}
            blocks, new = {}, dict(taken)
            for kind, top in tops.items():
                low = max(top, taken.get(kind, 0)) + 1
                blocks[kind] = [low, low + sizes[kind] - 1]
                new[kind] = blocks[kind][1]
            if self.write("numbers", new, sha):
                return blocks
        raise SharedError("the remote's number counter kept moving; try again")

    # ---- a directory published as a ref, and read back

    def tree(self, path: Path, exclude: tuple) -> str:
        lines = []
        for entry in sorted(path.iterdir()):
            if entry.name in exclude or entry.name.startswith("."):
                continue
            if entry.is_dir():
                lines.append(f"040000 tree {self.tree(entry, exclude)}\t{entry.name}")
            elif entry.is_file():
                lines.append(f"100644 blob {self.out('hash-object', '-w', str(entry))}\t{entry.name}")
        return self.out("mktree", stdin="\n".join(lines) + ("\n" if lines else ""))

    def publish(self, name: str, path: Path, exclude: tuple = ("runs",)) -> None:
        """Best effort: the local directory stays the truth of this clone."""
        try:
            ref = f"{REFS}/{name}"
            tree = self.tree(path, exclude)
            parent = self.run("rev-parse", "-q", "--verify", ref).stdout.strip()
            if parent and self.out("rev-parse", f"{parent}^{{tree}}") == tree:
                return
            sha = self.out("commit-tree", tree, *(["-p", parent] if parent else []), "-m", f"{name} on {self.me}")
            self.out("update-ref", ref, sha)
            self.run("push", "-q", "--force", self.remote, f"{ref}:{ref}")
        except (SharedError, OSError):
            pass

    def retire(self, name: str, path: Path) -> None:
        """A finished item: kept under done/, gone from the running ones."""
        self.publish(f"done/{name}", path)
        self.run("push", "-q", self.remote, f":{REFS}/items/{name}")
        self.run("update-ref", "-d", f"{REFS}/items/{name}")

    def materialize(self, commit: str, target: Path) -> None:
        marker = target / ".commit"
        if marker.exists() and marker.read_text() == commit:
            return
        shutil.rmtree(target, ignore_errors=True)
        target.mkdir(parents=True)
        for name in self.out("ls-tree", "-r", "--name-only", commit).splitlines():
            (target / name).parent.mkdir(parents=True, exist_ok=True)
            (target / name).write_text(self.out("show", f"{commit}:{name}") + "\n")
        marker.write_text(commit)

    def fetch_others(self) -> None:
        """The running items of other clones, under items/remote/NAME/."""
        fetched = self.run("fetch", "-q", "--prune", self.remote, f"+{REFS}/items/*:{SEEN}/items/*")
        if fetched.returncode != 0:
            return
        items = self.common / "items"
        seen = {}
        for line in self.out("for-each-ref", "--format=%(objectname) %(refname)", f"{SEEN}/items/").splitlines():
            commit, ref = line.split(" ", 1)
            seen[ref.rsplit("/", 1)[1]] = commit
        for name, commit in seen.items():
            if not (items / name).exists():  # this clone's own item is read from its own directory
                self.materialize(commit, items / "remote" / name)
        remote_dir = items / "remote"
        if remote_dir.is_dir():
            for entry in remote_dir.iterdir():
                if entry.name not in seen or (items / entry.name).exists():
                    shutil.rmtree(entry, ignore_errors=True)
