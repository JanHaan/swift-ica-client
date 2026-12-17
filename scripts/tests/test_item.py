"""item.py and next_id.py carried through real clones: an item alone, a
main that moved, reserved numbers, and a batch."""

from __future__ import annotations

import json
import pathlib
import subprocess
import sys
import unittest

from support import ENV, TreeCase, run


class Alone(TreeCase):
    def test_an_item_from_start_to_finish(self):
        status = self.item("status").stdout
        self.assertIn("Next roadmap item: R1.10", status)
        refused = self.item("start", "R1.20", check=False)
        self.assertIn("R1.20 waits for R1.10", refused.stderr)

        brief = self.item("start", "R1.10").stdout
        tree = self.worktree("R1.10")
        self.assertIn(str(tree), brief)
        self.assertIn("Status: active", (tree / "ROADMAP.md").read_text())
        self.assertIn("Current roadmap work: R1.10", self.item("status").stdout)
        self.assertIn("already started", self.item("start", "R1.10", check=False).stderr)

        # No pass, no promotion; an incomplete item is no candidate either.
        self.assertIn("no gate passed on the head's tree", self.item("promote", "R1.10", check=False).stderr)
        (tree / "scratch.txt").write_text("uncommitted")
        self.assertIn("uncommitted changes", self.item("gate", "R1.10", check=False).stderr)
        (tree / "scratch.txt").unlink()
        self.item("gate", "R1.10")
        self.assertIn("R1.10 is not complete", self.item("promote", "R1.10", check=False).stderr)

        head = self.complete("R1.10")
        self.item("note", "R1.10", "closed", "in", "the", "test")
        self.assertIn("gate passed", self.item("gate", "R1.10").stdout)
        self.assertIn("already passed", self.item("gate", "R1.10").stdout)
        self.assertIn("next: `item.py promote R1.10`", self.item("resume", cwd=tree).stdout)
        self.assertIn("may be promoted", self.item("promote", "R1.10", "--dry-run").stdout)
        self.item("promote", "R1.10")
        self.assertEqual(run("git", "rev-parse", "main", cwd=self.root).stdout.strip(), head)
        note = run("git", "notes", "--ref=gate", "show", head, cwd=self.root).stdout
        self.assertIn("Gate: passed on tree", note)
        self.assertIn("NEEDS MAINTAINER", self.item("report", "R1.10").stdout)

        self.assertIn("run it from the main checkout", self.item("finish", "R1.10", cwd=tree, check=False).stderr)
        self.item("finish", "R1.10")
        self.assertFalse(tree.exists())
        self.assertEqual(run("git", "branch", "--list", "r1-10", cwd=self.root).stdout, "")
        self.assertIn("Next roadmap item: R1.20", self.item("status").stdout)
        # A finished item can still be read, and its kept state names the kept files.
        resumed = self.item("resume", "R1.10").stdout
        self.assertIn("finished", resumed)
        self.assertIn("next: nothing: it is finished", resumed)
        self.assertIn(head[:12], self.item("report", "R1.10").stdout)
        self.assertIn("R1.10 is finished", self.item("gate", "R1.10", check=False).stderr)
        kept = json.loads((self.root / ".git/items/done/R1.10/state.json").read_text())
        self.assertTrue(all(pathlib.Path(run["log"]).is_file() for run in kept["gates"]), kept["gates"])

    def test_a_failed_gate_is_recorded_and_refuses_promotion(self):
        self.item("start", "broken", "--work", "break a document")
        tree = self.worktree("broken")
        (tree / "README.md").write_text("[gone](nowhere.md)\n")
        self.commit(tree, "a broken link")
        failed = self.item("gate", "broken", check=False)
        self.assertEqual(failed.returncode, 1)
        self.assertIn("gate FAILED", failed.stdout)
        self.assertIn("no gate passed", self.item("promote", "broken", check=False).stderr)

    def test_a_main_that_moved_needs_a_merge_and_a_new_gate(self):
        for name in ("first", "second"):
            self.item("start", name, "--work", f"add {name}.txt")
            (self.worktree(name) / f"{name}.txt").write_text(name)
            self.commit(self.worktree(name), f"add {name}.txt")
            self.item("gate", name)
        self.item("promote", "first")
        refused = self.item("promote", "second", check=False)
        self.assertIn("moved and is not an ancestor of the head", refused.stderr)
        self.assertIn("main moved since this branch took it: `item.py merge-main second`", self.item("resume", "second").stdout)
        self.item("merge-main", "second")
        self.assertIn("no gate passed", self.item("promote", "second", check=False).stderr)
        self.item("gate", "second")
        self.item("promote", "second")
        self.assertTrue((self.root / "first.txt").exists() and (self.root / "second.txt").exists())
        self.assertIn("promotion token: free", self.item("queue").stdout)

    def test_promotions_take_turns(self):
        for name in ("first", "second"):
            self.item("start", name, "--work", f"add {name}.txt")
            (self.worktree(name) / f"{name}.txt").write_text(name)
            self.commit(self.worktree(name), f"add {name}.txt")
        self.item("merge-main", "first")
        self.assertIn("promotion token: first", self.item("queue").stdout)
        self.item("gate", "second")
        self.assertIn("first holds the promotion token", self.item("promote", "second", check=False).stderr)
        self.item("queue", "--release", "first")
        self.item("promote", "second")

    def test_numbers_are_reserved_per_item(self):
        self.item("start", "first", "--work", "one")
        self.item("start", "second", "--work", "two")
        common = self.root / ".git" / "items"
        first = json.loads((common / "first" / "state.json").read_text())["reserved"]
        second = json.loads((common / "second" / "state.json").read_text())["reserved"]
        def top(directory):  # the highest number the tree already holds
            return max(int(path.stem.split("-")[1]) for path in (self.root / directory).glob("*-*.md"))
        rows, decisions, questions = top("roadmap/register"), top("docs/decisions"), top("roadmap/questions")
        self.assertEqual(first["row"], [rows + 1, rows + 10])
        self.assertEqual(second["row"], [rows + 11, rows + 20])
        self.assertEqual(first["decision"], [decisions + 1, decisions + 10])
        self.assertEqual(self.next_id("--row", cwd=self.worktree("first")).stdout.strip(), f"SR-{rows + 1}")
        self.assertEqual(self.next_id("--row", cwd=self.worktree("second")).stdout.strip(), f"SR-{rows + 11}")
        self.assertEqual(self.next_id("--row").stdout.strip(), f"SR-{rows + 21}")  # outside an item: above every block
        written = self.next_id("--question", "--file", "--asked-by", "second", "--title", "Is it so",
                               cwd=self.worktree("second")).stdout
        self.assertIn(f"Q-{questions + 11}", written)
        self.assertIn("a part is still `TODO`", self.check(self.worktree("second")).stderr)

    def test_models_by_role_and_the_launch_command(self):
        with (self.root / "process.toml").open("a") as handle:
            handle.write('[roles]\nprose = { tier = "deep", effort = "low" }\n')
        self.assertEqual(self.item("model", "item").stdout.strip(), "tier:standard medium")
        self.assertIn("no role `poet`", self.item("model", "poet", check=False).stderr)
        self.assertIn("[launch] item is empty", self.item("start", "one", "--work", "x", "--launch", check=False).stderr)
        (self.root / "process.local.toml").write_text(  # the host's own file, untracked
            '[tiers]\nstandard = "some/model"\ndeep = "top/model"\n'
            '[launch]\nitem = "printf \'%s %s %s\' {model} {effort} {name} > launched.txt && test -f {prompt}"\n')
        self.assertEqual(self.item("model", "prose").stdout.strip(), "top/model low")
        started = self.item("start", "two", "--work", "y", "--launch")
        self.assertIn("some/model, effort medium", started.stderr)
        self.assertEqual((self.worktree("two") / "launched.txt").read_text(), "some/model medium two")

    def test_a_candidate_is_held_to_its_own_gate(self):
        self.item("start", "stricter", "--work", "a gate that always fails")
        tree = self.worktree("stricter")
        (tree / "process.toml").write_text(f'[gate]\ncommands = ["{sys.executable} check.py", "false"]\n')
        self.commit(tree, "the gate gains a command")
        failed = self.item("gate", "stricter", check=False)
        self.assertIn("gate FAILED at `false`", failed.stdout)

    def test_a_hosts_own_file_cannot_change_the_gate(self):
        (self.root / "process.local.toml").write_text('[gate]\ncommands = ["true"]\n')
        refused = self.item("status", check=False)
        self.assertIn("process.local.toml sets [gate]", refused.stderr)
        self.assertIn("process.local.toml sets [gate]", self.check().stderr)
        (self.root / "process.local.toml").write_text('[manager]\nevents = 1\n')
        self.assertIn("process.local.toml sets [manager] events", self.item("status", check=False).stderr)

    def test_starts_at_the_same_moment_reserve_different_numbers(self):
        names = [f"work-{n}" for n in range(6)]
        running = [subprocess.Popen([sys.executable, "scripts/item.py", "start", name, "--work", "x"], cwd=self.root,
                                    env=ENV, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) for name in names]
        self.assertEqual([process.wait() for process in running], [0] * 6)
        blocks = [tuple(json.loads((self.root / ".git/items" / name / "state.json").read_text())["reserved"]["row"])
                  for name in names]
        self.assertEqual(len(set(blocks)), 6, blocks)
        outside = {self.next_id("--row").stdout.strip() for _ in range(3)}
        self.assertEqual(len(outside), 3, outside)  # work that is no item: each call claims its number

    def test_a_review_is_required_by_level_mark_or_path(self):
        def settings(level, always="[]"):
            (self.root / "process.toml").write_text(
                f'[gate]\ncommands = ["{sys.executable} check.py"]\nalone = []\n'
                f'[review]\nlevel = "{level}"\nalways = {always}\n')
            self.commit(self.root, f"review.level is {level}")

        # off: nothing asks.  marked: a path under `always` does.
        settings("marked", '["guarded/"]')
        self.item("start", "plain", "--work", "add plain.txt")
        (self.worktree("plain") / "plain.txt").write_text("plain")
        self.commit(self.worktree("plain"), "add plain.txt")
        self.item("gate", "plain")
        self.item("promote", "plain")

        self.item("start", "guarded", "--work", "add guarded/file.txt")
        tree = self.worktree("guarded")
        (tree / "guarded").mkdir()
        (tree / "guarded/file.txt").write_text("one")
        self.commit(tree, "add guarded/file.txt")
        self.item("gate", "guarded")
        refused = self.item("promote", "guarded", check=False)
        self.assertIn("needs a passed review of this change (it changes guarded/file.txt", refused.stderr)
        self.assertIn("it needs a review", self.item("resume", "guarded").stdout)
        asked = self.item("review", "guarded")
        self.assertIn("add guarded/file.txt", asked.stdout)  # named work: what its brief asked
        self.assertIn("You review guarded and change nothing", asked.stdout)
        self.assertIn("review is required", asked.stderr)
        self.assertIn("names its reviewer", self.item("review", "guarded", "--pass", check=False).stderr)
        self.assertIn("comes with its findings",
                      self.item("review", "guarded", "--commit", "HEAD", "--by", "r", "--fail", check=False).stderr)
        findings = self.base / "findings.md"
        findings.write_text("1. guarded/file.txt:1 says one and should say two.\n")
        judged = run("git", "rev-parse", "HEAD", cwd=tree).stdout.strip()
        self.assertIn("names the commit it judged", self.item("review", "guarded", "--by", "r", "--pass", check=False).stderr)
        self.item("review", "guarded", "--commit", judged, "--by", "reviewer", "--fail", "--findings", findings)
        self.assertIn("needs a passed review", self.item("promote", "guarded", check=False).stderr)

        # The fix is a new change; a pass on it holds through a merge of main.
        (tree / "guarded/file.txt").write_text("two")
        self.commit(tree, "say two")
        moved = self.item("review", "guarded", "--commit", judged, "--by", "reviewer", "--pass", check=False)
        self.assertIn("the change moved while it was reviewed", moved.stderr)  # a verdict on the old head lets nothing through
        self.item("review", "guarded", "--commit", "HEAD", "--by", "reviewer", "--pass")
        self.item("merge-main", "guarded")
        self.item("gate", "guarded")
        self.item("promote", "guarded")
        head = run("git", "rev-parse", "main", cwd=self.root).stdout.strip()
        self.assertIn("Review: guarded passed by reviewer", run("git", "notes", "--ref=gate", "show", head, cwd=self.root).stdout)
        self.item("finish", "plain")
        self.item("finish", "guarded")

        # marked: the item's own line asks.  all: everything is asked.
        path = self.root / "ROADMAP.md"
        path.write_text(path.read_text().replace("Status: planned\nDepends on: none",
                                                 "Status: planned\nDepends on: none\nReview: required"))
        self.commit(self.root, "R1.10 needs a review")
        self.item("start", "R1.10")
        self.complete("R1.10")
        self.item("gate", "R1.10")
        self.assertIn("the item says `Review: required`", self.item("promote", "R1.10", check=False).stderr)
        tree = self.worktree("R1.10")  # the brief quotes the item as the candidate's roadmap has it now
        (tree / "ROADMAP.md").write_text((tree / "ROADMAP.md").read_text().replace(
            "It does the first thing.", "It does the first thing, as revised."))
        self.commit(tree, "the item's text is revised")
        self.assertIn("as revised", self.item("review", "R1.10").stdout)
        settings("all")
        self.item("start", "small", "--work", "add small.txt")
        (self.worktree("small") / "small.txt").write_text("small")
        self.commit(self.worktree("small"), "add small.txt")
        self.item("gate", "small")
        self.assertIn("review.level is `all`", self.item("promote", "small", check=False).stderr)

    def test_the_reviewer_runs_on_the_second_tier_where_the_host_has_one(self):
        with (self.root / "process.toml").open("a") as handle:
            handle.write('[roles]\nreview = { tier = "second", effort = "medium" }\n')
        (self.root / "process.local.toml").write_text('[tiers]\nstandard = "one/model"\n')
        self.assertEqual(self.item("model", "review").stdout.strip(), "one/model medium")  # no second: the standard one
        (self.root / "process.local.toml").write_text(
            '[tiers]\nstandard = "one/model"\nsecond = "other/model"\n'
            '[launch]\nreview = "printf \'%s %s\' {model} {name} > reviewer.txt && test -f {prompt}"\n')
        self.assertEqual(self.item("model", "review").stdout.strip(), "other/model medium")
        self.assertEqual(self.item("model", "item").stdout.strip(), "one/model medium")
        self.item("start", "change", "--work", "add change.txt")
        self.item("review", "change", "--launch")
        self.assertEqual((self.worktree("change") / "reviewer.txt").read_text(), "other/model change")

    def test_promotion_reserved_to_the_maintainer(self):
        path = self.root / "ROADMAP.md"
        path.write_text(path.read_text().replace("Status: planned\nDepends on: none",
                                                 "Status: planned\nDepends on: none\nPromotion: maintainer"))
        self.commit(self.root, "R1.10 is the maintainer's to promote")
        self.item("start", "R1.10")
        self.complete("R1.10")
        self.item("gate", "R1.10")
        self.assertIn("says `Promotion: maintainer`", self.item("promote", "R1.10", check=False).stderr)
        self.item("promote", "R1.10", "--maintainer")


    def test_new_work_item_is_not_ready_to_promote_and_stalled_lists_idle_items(self):
        # First land a gated change on main so main itself carries a passing gate note.
        self.item("start", "first", "--work", "add first.txt")
        tree = self.worktree("first")
        (tree / "first.txt").write_text("first")
        self.commit(tree, "add first.txt")
        self.item("gate", "first")
        self.item("promote", "first")
        self.item("finish", "first")

        # A freshly started --work item at main's commit must not say `promote`.
        self.item("start", "fresh", "--work", "add fresh.txt")
        status = self.item("resume", "fresh").stdout
        self.assertIn("no commits yet", status)
        self.assertNotIn("item.py promote", status)

        self.assertEqual(self.item("stalled", "--minutes", "60").returncode, 0)
        stalled = self.item("stalled", "--minutes", "0", check=False)
        self.assertEqual(stalled.returncode, 1)
        self.assertIn("fresh", stalled.stdout)


class Remote(TreeCase):
    def setUp(self):
        super().setUp()
        self.origin = self.base / "origin.git"
        run("git", "init", "-q", "--bare", "-b", "main", self.origin, cwd=self.base)
        run("git", "remote", "add", "origin", self.origin, cwd=self.root)
        with (self.root / "process.toml").open("a") as handle:
            handle.write('[project]\nremote = "origin"\n')
        self.commit(self.root, "the project has a remote")
        run("git", "push", "-q", "-u", "origin", "main", cwd=self.root)

    def test_a_start_fetches_and_a_promotion_pushes(self):
        # Someone else lands on the remote; the start is from there, not from the stale local main.
        other = self.base / "other"
        run("git", "clone", "-q", self.origin, other, cwd=self.base)
        (other / "theirs.txt").write_text("theirs")
        run("git", "add", "-A", cwd=other)
        run("git", "commit", "-q", "-m", "theirs", cwd=other)
        run("git", "push", "-q", "origin", "main", cwd=other)

        self.item("start", "mine", "--work", "add mine.txt")
        tree = self.worktree("mine")
        self.assertTrue((tree / "theirs.txt").exists())
        (tree / "mine.txt").write_text("mine")
        head = self.commit(tree, "add mine.txt")
        run("git", "push", "-q", "origin", "mine", cwd=tree)
        self.item("gate", "mine")
        run("git", "merge", "-q", "--ff-only", "origin/main", cwd=self.root)
        self.item("promote", "mine")
        self.assertEqual(run("git", "rev-parse", "refs/heads/main", cwd=self.origin).stdout.strip(), head)
        self.assertIn("Gate: passed", run("git", "notes", "--ref=gate", "show", head, cwd=self.origin).stdout)
        self.item("finish", "mine")
        self.assertEqual(run("git", "branch", "--list", "mine", cwd=self.origin).stdout, "")


    def test_a_candidate_that_sets_the_remote_is_pushed_to_it(self):
        fresh = self.base / "fresh.git"
        run("git", "init", "-q", "--bare", "-b", "main", fresh, cwd=self.base)
        path = self.root / "process.toml"
        path.write_text(path.read_text().replace('remote = "origin"', 'remote = ""'))
        self.commit(self.root, "no remote yet")
        run("git", "remote", "add", "later", fresh, cwd=self.root)
        self.item("start", "wire", "--work", "name the remote")
        tree = self.worktree("wire")
        (tree / "process.toml").write_text((tree / "process.toml").read_text().replace('remote = ""', 'remote = "later"'))
        head = self.commit(tree, "the project's remote")
        self.item("gate", "wire")
        self.item("promote", "wire")
        self.assertEqual(run("git", "rev-parse", "refs/heads/main", cwd=fresh).stdout.strip(), head)


class TwoClones(Remote):
    """Two clones of one remote, as two hosts would be."""

    def setUp(self):
        super().setUp()
        self.second = self.base / "elsewhere" / "project"
        self.second.parent.mkdir()
        run("git", "clone", "-q", self.origin, self.second, cwd=self.base)

    def test_numbers_token_and_state_are_shared_through_the_remote(self):
        self.item("start", "here", "--work", "add here.txt")
        self.item("start", "there", "--work", "add there.txt", cwd=self.second)
        here = json.loads((self.root / ".git/items/here/state.json").read_text())["reserved"]["row"]
        there = json.loads((self.second / ".git/items/there/state.json").read_text())["reserved"]["row"]
        self.assertEqual(there[0], here[1] + 1)                     # blocks agreed on the remote
        outside = {self.next_id("--row").stdout.strip(), self.next_id("--row", cwd=self.second).stdout.strip()}
        self.assertEqual(len(outside), 2, outside)

        # Each clone sees what runs in the other, and its report once written.
        self.assertIn("there", self.item("status").stdout)
        self.assertIn("here", self.item("status", cwd=self.second).stdout)
        (self.second / ".git/items/there/report.md").write_text("RESULT: done\n")
        self.item("note", "there", "reported", cwd=self.second)
        seen = self.item("status").stdout
        self.assertIn("[reported]", [line for line in seen.splitlines() if line.startswith("there")][0])

        # One token for both clones.
        for clone, name in ((self.root, "here"), (self.second, "there")):
            tree = clone.parent / f"project-{name}"
            (tree / f"{name}.txt").write_text(name)
            self.commit(tree, f"add {name}.txt")
            run("git", "push", "-q", "origin", name, cwd=tree)
        self.item("merge-main", "here")
        self.assertIn("promotion token: here", self.item("queue", cwd=self.second).stdout)
        self.item("gate", "there", cwd=self.second)
        refused = self.item("promote", "there", cwd=self.second, check=False)
        self.assertIn("holds the promotion token", refused.stderr)
        self.item("gate", "here")
        self.item("promote", "here")
        self.assertIn("promotion token: free", self.item("queue", cwd=self.second).stdout)

        # A finished item leaves the running ones and is kept under done/.
        self.item("finish", "here")
        refs = run("git", "for-each-ref", "--format=%(refname)", "refs/process/", cwd=self.origin).stdout
        self.assertIn("refs/process/done/here", refs)
        self.assertNotIn("refs/process/items/here", refs)
        self.assertIn("refs/process/items/there", refs)
        listed = self.item("status", cwd=self.second).stdout.splitlines()
        self.assertFalse([line for line in listed if line.startswith("here")], listed)


class Batches(TreeCase):
    batches = True

    def test_a_batch_is_its_members_gate(self):
        self.item("start", "R1.10")
        self.item("start", "extra", "--work", "add extra.txt")
        self.item("start", "unfinished", "--work", "half a change")
        (self.worktree("extra") / "extra.txt").write_text("extra")
        self.commit(self.worktree("extra"), "add extra.txt")
        (self.worktree("unfinished") / "half.txt").write_text("half")

        self.assertIn("does not gate alone", self.item("gate", "extra", check=False).stderr)
        self.assertIn("does not promote alone", self.item("promote", "extra", check=False).stderr)
        self.assertIn("names its integrator", self.item("batch", "form", "batch-1", check=False).stderr)
        self.item("batch", "form", "batch-1", "--integrator", "the test")
        added = self.item("batch", "add", "batch-1", "R1.10", "extra", "unfinished").stdout
        self.assertIn("left out R1.10: its branch does not hold it complete", added)
        self.assertIn("extra joined batch-1", added)
        self.assertIn("left out unfinished: its worktree has uncommitted changes", added)

        self.complete("R1.10")
        self.assertIn("R1.10 joined batch-1", self.item("batch", "add", "batch-1", "R1.10").stdout)
        self.assertIn("R1.10, extra", self.item("batch", "list").stdout.replace("extra, R1.10", "R1.10, extra"))
        self.assertIn("is in batch-1", self.item("gate", "extra", check=False).stderr)

        # A member that moves after it joined is not the tree the batch merged.
        self.item("gate", "batch-1")
        (self.worktree("extra") / "late.txt").write_text("late")
        self.commit(self.worktree("extra"), "a late change")
        self.assertIn("branch moved past the head the batch merged", self.item("promote", "batch-1", check=False).stderr)
        self.item("batch", "drop", "batch-1", "extra")
        self.assertFalse((self.worktree("batch-1") / "extra.txt").exists())
        self.item("batch", "add", "batch-1", "extra")
        self.item("gate", "batch-1")
        self.item("promote", "batch-1")
        for name in ("extra.txt", "late.txt"):
            self.assertTrue((self.root / name).exists())
        self.assertIn("Status: complete", (self.root / "ROADMAP.md").read_text())

        self.item("finish", "batch-1")
        for name in ("batch-1", "R1.10", "extra"):
            self.assertFalse(self.worktree(name).exists(), name)
        self.assertIn("unfinished", self.item("status").stdout)

    def test_a_change_to_the_gate_gates_alone(self):
        self.item("start", "gate-change", "--work", "change the gate")
        tree = self.worktree("gate-change")
        with (tree / "process.toml").open("a") as handle:
            handle.write("# a comment\n")
        self.commit(tree, "process.toml: a comment")
        self.item("start", "other", "--work", "add other.txt")
        (self.worktree("other") / "other.txt").write_text("other")
        self.commit(self.worktree("other"), "add other.txt")
        self.item("batch", "form", "batch-1", "--integrator", "the test")
        added = self.item("batch", "add", "batch-1", "other", "gate-change").stdout
        self.assertIn("left out gate-change: it changes the gate's own machinery", added)
        self.item("gate", "gate-change")
        self.item("promote", "gate-change")

    def test_conflicting_members_are_left_to_their_agents(self):
        for name in ("first", "second"):
            self.item("start", name, "--work", "write shared.txt")
            (self.worktree(name) / "shared.txt").write_text(name)
            self.commit(self.worktree(name), "write shared.txt")
        self.item("batch", "form", "batch-1", "--integrator", "the test")
        added = self.item("batch", "add", "batch-1", "first", "second").stdout
        self.assertIn("first joined batch-1", added)
        self.assertIn("left out second: it conflicts in shared.txt", added)
        self.assertEqual(run("git", "status", "--porcelain", cwd=self.worktree("batch-1")).stdout, "")

    def test_batch_add_validates_every_member_before_merging_any(self):
        self.item("start", "good", "--work", "add good.txt")
        (self.worktree("good") / "good.txt").write_text("ok")
        self.commit(self.worktree("good"), "add good.txt")
        self.item("batch", "form", "batch-1", "--integrator", "the test")
        refused = self.item("batch", "add", "batch-1", "good", "no-such-member", check=False)
        self.assertEqual(refused.returncode, 1)
        self.assertIn("no running item, work or batch is named no-such-member", refused.stderr)
        self.assertIn("no members", self.item("batch", "list").stdout)

    def test_decision_prefix_without_hyphen_and_review_role_and_repeat_finish(self):
        (self.root / "process.toml").write_text(
            f'[gate]\ncommands = ["{sys.executable} check.py"]\nalone = []\n'
            '[ids]\ndecision_prefix = "D"\n'
            '[roles]\nitem = { tier = "standard", effort = "medium" }\n'
            'review = { tier = "second", effort = "medium" }\n'
            'verdict = { tier = "second", effort = "high" }\n'
        )
        run(sys.executable, "check.py", "--generate", cwd=self.root)
        self.commit(self.root, "decision_prefix D and verdict role")
        brief = self.item("start", "custom", "--work", "add custom.txt").stdout
        self.assertIn("decisions D1 to D10", brief)
        tree = self.worktree("custom")
        self.assertEqual(self.next_id("--decision", cwd=tree).stdout.strip(), "D1")
        (tree / "custom.txt").write_text("hello\n")
        self.commit(tree, "add custom.txt")
        asked = self.item("review", "custom", "--role", "verdict")
        self.assertIn("## Diff summary", asked.stdout)
        self.assertIn("custom.txt", asked.stdout)
        self.assertIn("verdict role's model", asked.stderr)
        self.item("gate", "custom")
        self.item("promote", "custom")
        # Simulate a prior done/custom directory so finish archives it instead of failing.
        prior = self.root / ".git" / "items" / "done" / "custom"
        prior.mkdir(parents=True, exist_ok=True)
        (prior / "old.txt").write_text("prior")
        self.item("finish", "custom")
        self.assertTrue((prior / "state.json").exists())
        archived = list((self.root / ".git" / "items" / "done").glob("custom-*"))
        self.assertEqual(len(archived), 1)
        self.assertEqual((archived[0] / "old.txt").read_text(), "prior")


if __name__ == "__main__":
    unittest.main()
