"""manager.py's generations and the session hook, on a real clone."""

from __future__ import annotations

import json
import os
import subprocess
import sys
import unittest

from support import ENV, TreeCase, run

HANDOFF = """RUNNING:
  extra: agent a1 on this host, working.

NEXT:
  1. Wait for extra's report.

OWED:
  nothing

WATCH:
  nothing

NOT VERIFIED:
  nothing
"""


class Generations(TreeCase):
    def manager(self, *args, check=True, stdin=None):
        result = subprocess.run([sys.executable, "scripts/manager.py", *args], cwd=self.root, env=ENV, text=True,
                                capture_output=True, input=stdin)
        if check and result.returncode != 0:
            raise AssertionError(f"manager.py {args}: {result.stdout}{result.stderr}")
        return result

    def hook(self, cwd, manager=False):
        env = {**ENV, "ROADMAP_MANAGER": "1"} if manager else {k: v for k, v in ENV.items() if k != "ROADMAP_MANAGER"}
        return subprocess.run([sys.executable, "scripts/session_hook.py"], cwd=self.root, env=env, text=True,
                              capture_output=True, input=json.dumps({"cwd": str(cwd), "source": "clear"}))

    def test_generations_hand_over_through_the_disk(self):
        self.assertIn("no roadmap manager", self.manager("brief", check=False).stderr)
        first = self.manager("begin").stdout
        self.assertIn("generation 1", first)
        self.assertIn("this is the first generation", first)
        self.assertIn("already running", self.manager("begin", check=False).stderr)

        # Nothing changed yet; then an item starts and its agent reports.
        self.assertEqual(self.manager("wait", "--timeout", "0.3", check=False).returncode, 124)
        self.item("start", "extra", "--work", "add extra.txt")
        self.assertIn("new: items/extra/state.json", self.manager("wait", "--timeout", "5").stdout)
        (self.root / ".git/items/extra/report.md").write_text("RESULT: done\n")
        self.assertIn("new: items/extra/report.md", self.manager("wait", "--timeout", "5").stdout)
        self.assertEqual(self.manager("wait", "--timeout", "0.3", check=False).returncode, 124)
        self.assertIn("[reported]", self.item("status").stdout)

        # A report stays unread across a handoff until someone marks it read.
        self.assertIn("items/extra/report.md", self.manager("brief").stdout.split("Reports not yet read")[1])
        self.assertIn("event 1 of 40", self.manager("event", "extra", "reported").stdout)
        refused = self.manager("handoff", "-", check=False, stdin="RUNNING:\n  nothing\n")
        self.assertIn("lacks its `NEXT:` part", refused.stderr)
        handed = self.manager("handoff", "-", stdin=HANDOFF).stdout
        self.assertIn("generation 1 handed over; generation 2 starts from", handed)

        second = self.manager("brief").stdout
        self.assertIn("generation 2", second)
        self.assertIn("Handoff from generation 1", second)
        self.assertIn("Wait for extra's report", second)
        self.assertIn("extra", second.split("What is running")[1])
        self.assertIn("0 so far", second)
        self.assertIn("generation 2, 0 of 40 events", self.manager("status").stdout)
        self.assertIn("items/extra/report.md", second.split("Reports not yet read")[1])
        self.assertIn("0 report(s) still unread", self.manager("read", "extra").stdout)
        self.assertIn("none", self.manager("brief").stdout.split("Reports not yet read")[1].split("##")[0])
        self.assertIn("no report from nobody", self.manager("read", "nobody", check=False).stderr)

    def test_a_generation_is_told_to_hand_over_and_to_shorten_its_ledger(self):
        with (self.root / "process.toml").open("a") as handle:
            handle.write("[manager]\nevents = 2\nledger_lines = 5\n")
        self.manager("begin")
        self.assertNotIn("hand over now", self.manager("event", "one").stdout)
        said = self.manager("event", "two").stdout
        self.assertIn("hand over now", said)
        self.assertIn("the ledger has", said)
        self.assertIn("shorten the ledger first", self.manager("handoff", "-", check=False, stdin=HANDOFF).stderr)

    def test_a_question_answered_is_an_event(self):
        self.manager("begin")
        path = self.root / "roadmap/questions/Q-1.md"
        path.write_text(path.read_text() + "\n**Answer (2026-01-02, the maintainer):** option 1.\n")
        self.assertIn("changed: project/Q-1.md (answered)", self.manager("wait", "--timeout", "5").stdout)

    def test_the_brief_lists_a_question_still_on_an_items_branch(self):
        self.manager("begin")
        self.item("start", "extra", "--work", "ask something")
        tree = self.worktree("extra")
        (tree / "roadmap/questions/Q-50.md").write_text(
            (self.root / "roadmap/questions/Q-1.md").read_text().replace("Q-1", "Q-50").replace("the fixture on", "extra on"))
        said = self.manager("brief").stdout.split("## Open questions")[1]
        self.assertIn("Q-50 (on extra's branch", said)
        run(sys.executable, "check.py", "--generate", cwd=tree)
        self.commit(tree, "a question")
        self.item("gate", "extra")
        self.assertIn("note: Q-50, asked by extra, is not answered", self.item("promote", "extra", "--dry-run").stderr)

    def test_the_launch_command_starts_the_successor(self):
        with (self.root / "process.toml").open("a") as handle:
            handle.write('[manager]\nlaunch = "cp {prompt} {cwd}/launched-{generation}.md"\n')
        self.manager("begin")
        self.assertIn("the successor is started", self.manager("handoff", "-", "--launch", stdin=HANDOFF).stdout)
        self.assertIn("generation 2", (self.root / "launched-2.md").read_text())

    def test_a_manager_sees_another_clones_report_and_is_continued_there(self):
        origin = self.base / "origin.git"
        run("git", "init", "-q", "--bare", "-b", "main", origin, cwd=self.base)
        run("git", "remote", "add", "origin", origin, cwd=self.root)
        with (self.root / "process.toml").open("a") as handle:
            handle.write('[project]\nremote = "origin"\n')
        self.commit(self.root, "the project has a remote")
        run("git", "push", "-q", "-u", "origin", "main", cwd=self.root)
        second = self.base / "elsewhere" / "project"
        second.parent.mkdir()
        run("git", "clone", "-q", origin, second, cwd=self.base)

        self.manager("begin")
        self.manager("wait", "--timeout", "0.3", check=False)
        self.item("start", "there", "--work", "add there.txt", cwd=second)
        (second / ".git/items/there/report.md").write_text("RESULT: done\n")
        self.item("note", "there", "reported", cwd=second)
        woke = self.manager("wait", "--timeout", "40").stdout
        self.assertIn("items/remote/there/report.md", woke)
        self.assertIn("items/remote/there/report.md", self.manager("brief").stdout)
        self.manager("read", "there")
        self.assertNotIn("remote/there/report.md", self.manager("brief").stdout.split("Reports not yet read")[1])

        # The manager's memory is on the remote: another clone continues it rather than beginning anew.
        self.manager("handoff", "-", stdin=HANDOFF)
        continued = subprocess.run([sys.executable, "scripts/manager.py", "begin"], cwd=second, env=ENV, text=True,
                                   capture_output=True)
        self.assertIn("continuing the manager another clone began, at generation 2", continued.stdout)
        self.assertIn("Wait for extra's report", continued.stdout)

    def test_the_session_hook_says_where_a_session_stands(self):
        self.assertEqual(self.hook(self.root).stdout, "")
        self.item("start", "extra", "--work", "add extra.txt")
        in_item = self.hook(self.worktree("extra")).stdout
        self.assertIn("this directory is an item's worktree", in_item)
        self.assertIn("next:", in_item)
        self.manager("begin")
        self.assertEqual(self.hook(self.root).stdout, "")  # not the manager's session
        inherited = self.hook(self.worktree("extra"), manager=True).stdout  # an agent the manager's shell started
        self.assertIn("this directory is an item's worktree", inherited)
        self.assertNotIn("roadmap manager", inherited)
        as_manager = self.hook(self.root, manager=True).stdout
        self.assertIn("you are this clone's roadmap manager", as_manager)
        self.assertIn("## Ledger", as_manager)
        self.assertEqual(self.hook(self.base).returncode, 0)  # outside any clone: silent, never a failure

    def test_each_harness_runs_the_same_hook(self):
        self.item("start", "extra", "--work", "add extra.txt")
        tree = self.worktree("extra")
        event = json.dumps({"cwd": str(tree), "source": "compact", "hook_event_name": "SessionStart"})
        for name, variable in ((".claude/settings.json", "CLAUDE_PROJECT_DIR"), (".codex/hooks.json", None)):
            groups = json.loads((self.root / name).read_text())["hooks"]["SessionStart"]
            command = groups[0]["hooks"][0]["command"]
            env = {**ENV, **({variable: str(tree)} if variable else {})}
            env["PATH"] = os.path.dirname(sys.executable) + os.pathsep + env["PATH"]
            result = subprocess.run(command, shell=True, cwd=tree, env=env, text=True, capture_output=True, input=event)
            self.assertEqual(result.returncode, 0, name + result.stderr)
            self.assertIn("this directory is an item's worktree", result.stdout, name)

        # Antigravity (agy) runs .agents/hooks.json from .agents/ and requires strict protojson injectSteps.
        agy_spec = json.loads((self.root / ".agents/hooks.json").read_text())["project-session-context"]["SessionStart"][0]
        agy_env = {**ENV, "PATH": os.path.dirname(sys.executable) + os.pathsep + ENV["PATH"]}
        agy_event = json.dumps({"cwd": str(tree), "hookEventName": "SessionStart"})
        agy_run = subprocess.run(agy_spec["command"], shell=True, cwd=tree / ".agents", env=agy_env,
                                 text=True, capture_output=True, input=agy_event)
        self.assertEqual(agy_run.returncode, 0, agy_run.stderr)
        payload = json.loads(agy_run.stdout)
        self.assertIn("this directory is an item's worktree", payload["injectSteps"][0]["systemMessage"]["systemMessage"])
        silent = subprocess.run(agy_spec["command"], shell=True, cwd=self.root / ".agents", env=agy_env,
                                text=True, capture_output=True,
                                input=json.dumps({"cwd": str(self.root), "hookEventName": "SessionStart"}))
        self.assertEqual(silent.returncode, 0, silent.stderr)
        self.assertEqual(json.loads(silent.stdout), {})

    def test_wait_ignores_existing_main_questions_copied_into_worktrees(self):
        self.manager("begin")
        self.manager("wait", "--timeout", "0.3", check=False)
        self.item("start", "extra", "--work", "add extra.txt")
        woke = self.manager("wait", "--forever").stdout
        self.assertIn("items/extra/state.json", woke)
        self.assertNotIn("Q-1.md", woke)

        # A brand-new question in the worktree (not on main) DOES wake the manager.
        tree = self.worktree("extra")
        run(sys.executable, "scripts/next_id.py", "--question", "--file", "--asked-by", "extra",
            "--title", "Should extra do X", cwd=tree)
        woke_q = self.manager("wait", "--forever").stdout
        self.assertIn("Q-", woke_q)


if __name__ == "__main__":
    unittest.main()
