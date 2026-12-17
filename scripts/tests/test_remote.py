"""remote.py exercised end-to-end against a real second clone through a fake ssh shim."""

from __future__ import annotations

import os
import stat
import subprocess
import sys
import unittest
from pathlib import Path

from support import ENV, TreeCase, run


FAKE_SSH = """#!/usr/bin/env python3
import subprocess, sys
# Parse ssh-style options (-o key=val, etc.), then host, then remote command.
args = sys.argv[1:]
i = 0
while i < len(args) and args[i].startswith("-"):
    if args[i] in ("-o", "-p", "-i", "-l", "-F", "-J", "-W"):
        i += 2
    else:
        i += 1
if i >= len(args):
    sys.exit(255)
_host = args[i]
cmd = " ".join(args[i + 1:])
if not cmd:
    sys.exit(0)
res = subprocess.run(["sh", "-c", cmd])
sys.exit(res.returncode)
"""


class RemoteSSH(TreeCase):
    def setUp(self):
        super().setUp()
        self.shim = self.base / "fake-ssh"
        self.shim.write_text(FAKE_SSH)
        self.shim.chmod(self.shim.stat().st_mode | stat.S_IEXEC)
        self.peer = self.base / "peer-clone"
        run("git", "clone", "-q", str(self.root), str(self.peer), cwd=self.base)

    def remote(self, *args, cwd=None, check=True):
        return run(sys.executable, str(self.root / "scripts" / "remote.py"), *args, cwd=cwd or self.root, check=check)

    def configure_peer(self, extra=""):
        (self.root / "process.local.toml").write_text(
            "[hosts.peer]\n"
            'ssh = "peer.example"\n'
            f'checkout = "{self.peer}"\n'
            f'ssh_command = "{self.shim}"\n'
            f"{extra}"
        )

    def test_list_check_sync_run_and_clean(self):
        self.assertIn("no remote hosts configured", self.remote("list").stdout)
        self.assertIn("unknown host `peer`", self.remote("check", "peer", check=False).stderr)

        self.configure_peer('env = "REMOTE_ENV_MARK=ok"\n')
        listed = self.remote("list").stdout
        self.assertIn("peer", listed)
        self.assertIn("peer.example", listed)

        checked = self.remote("check", "peer").stdout
        self.assertIn("peer (peer.example):", checked)

        # Make a local unpushed commit in a feature branch and run on peer with --sync.
        self.item("start", "ssh-work", "--work", "test remote sync")
        tree = self.worktree("ssh-work")
        (tree / "remote_marker.txt").write_text("hello-from-local\n")
        head = self.commit(tree, "add remote marker")

        ran = self.remote(
            "run", "peer", "--sync", "--",
            "printf '%s:%s:%s' \"$(cat remote_marker.txt)\" \"$REMOTE_ENV_MARK\" \"$(git rev-parse HEAD)\"",
            cwd=tree,
        )
        self.assertEqual(ran.stdout.strip(), f"hello-from-local:ok:{head}")
        # Remote main checkout stayed untouched.
        self.assertFalse((self.peer / "remote_marker.txt").exists())
        # Sibling detached worktree exists.
        remote_wt = Path(f"{self.peer}-remote-ssh-work")
        self.assertTrue(remote_wt.is_dir())

        # Non-zero remote exit code is preserved.
        failed = self.remote("run", "peer", "--sync", "--", "exit 7", cwd=tree, check=False)
        self.assertEqual(failed.returncode, 7)

        # Clean removes the remote worktree and ref.
        cleaned = self.remote("clean", "peer", cwd=tree).stdout
        self.assertIn("removed ssh-work", cleaned)
        self.assertFalse(remote_wt.exists())
        refs = run("git", "for-each-ref", "refs/remote-run/", cwd=self.peer).stdout.strip()
        self.assertEqual(refs, "")


if __name__ == "__main__":
    unittest.main()
