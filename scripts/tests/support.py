"""A throwaway clone of this tree for the script tests."""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[2]
FIXTURE = Path(__file__).resolve().parent / "fixture"
# What the template owns and a project keeps as it is: the tools, the
# skills, the hooks and the process's own two guides.
TOOLING = ("check.py", "scripts/", ".agents/", ".claude/", ".codex/", ".gitignore",
           "process.local.toml.example", "docs/process.md", "docs/environments.md")
ENV = {
    **os.environ,
    "GIT_AUTHOR_NAME": "test", "GIT_AUTHOR_EMAIL": "test@example.invalid",
    "GIT_COMMITTER_NAME": "test", "GIT_COMMITTER_EMAIL": "test@example.invalid",
    "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_SYSTEM": os.devnull,
}


def run(*command, cwd, check=True):
    result = subprocess.run([str(part) for part in command], cwd=cwd, env=ENV, text=True, capture_output=True)
    if check and result.returncode != 0:
        raise AssertionError(f"{command} failed ({result.returncode}):\n{result.stdout}{result.stderr}")
    return result


class TreeCase(unittest.TestCase):
    """Gives each test `self.root`, a committed copy of the tree on `main`
    whose gate is check.py alone."""

    batches = False

    def setUp(self):
        self.base = Path(tempfile.mkdtemp(prefix="process-test-")).resolve()
        self.addCleanup(shutil.rmtree, self.base, True)
        self.root = self.base / "project"
        # The tools under test come from this tree; the documents they are
        # tested on come from the fixture project, so that a project's own
        # roadmap, specification and records never decide a test's result.
        listed = subprocess.run(["git", "ls-files", "-co", "--exclude-standard"], cwd=SOURCE, text=True,
                                capture_output=True, check=True).stdout.split("\n")
        for name in filter(None, listed):
            if name.startswith(TOOLING):
                self.place(SOURCE / name, self.root / name)
        for source in sorted(FIXTURE.rglob("*")):
            if source.is_file():
                self.place(source, self.root / source.relative_to(FIXTURE))
        os.symlink("AGENTS.md", self.root / "CLAUDE.md")
        run(sys.executable, "check.py", "--generate", cwd=self.root)
        (self.root / "process.toml").write_text(
            f'[process]\nbatches = {"true" if self.batches else "false"}\n'
            f'[gate]\ncommands = ["{sys.executable} check.py"]\nalone = ["process.toml"]\n')
        run("git", "init", "-q", "-b", "main", ".", cwd=self.root)
        self.commit(self.root, "the tree")

    @staticmethod
    def place(source, target):
        if not (source.exists() or source.is_symlink()):
            return
        target.parent.mkdir(parents=True, exist_ok=True)
        if source.is_symlink():
            os.symlink(os.readlink(source), target)
        else:
            shutil.copy2(source, target)

    def commit(self, tree, message):
        run("git", "add", "-A", cwd=tree)
        run("git", "commit", "-q", "-m", message, cwd=tree)
        return run("git", "rev-parse", "HEAD", cwd=tree).stdout.strip()

    def check(self, tree=None):
        return run(sys.executable, "check.py", cwd=tree or self.root, check=False)

    def item(self, *args, cwd=None, check=True):
        return run(sys.executable, "scripts/item.py", *args, cwd=cwd or self.root, check=check)

    def next_id(self, *args, cwd=None, check=True):
        return run(sys.executable, "scripts/next_id.py", *args, cwd=cwd or self.root, check=check)

    def worktree(self, name):
        return self.base / f"project-{name.lower().replace('.', '-')}"

    def complete(self, identity):
        """Close a started item on its branch, as its agent would."""
        tree = self.worktree(identity)
        path = tree / "ROADMAP.md"
        out, inside = [], False
        for line in path.read_text().splitlines(keepends=True):
            if line.startswith("#"):
                if inside:
                    out.append("Done: finished in a test, shown by the test that finished it.\n\n")
                inside = line.startswith(f"### {identity} — ")
            elif inside and line.startswith("Status:"):
                line = "Status: complete\n"
            out.append(line)
        path.write_text("".join(out))
        return self.commit(tree, f"{identity}: complete")
