"""template.py: a project started from a clone, then updated from the template."""

from __future__ import annotations

import sys
import unittest

from support import TreeCase, run


class Template(TreeCase):
    def test_a_project_starts_from_a_clone_and_takes_later_changes(self):
        project = self.base / "product"
        run("git", "clone", "-q", self.root, project, cwd=self.base)
        tool = [sys.executable, "scripts/template.py"]
        started = run(*tool, "init", "Product One", cwd=project)
        self.assertIn("Product One starts from the template", started.stdout)
        self.assertEqual(run("git", "remote", cwd=project).stdout.strip(), "template")
        settings = (project / "process.toml").read_text()
        self.assertIn('name = "Product One"', settings)
        self.assertIn(f'source = "{self.root}"', settings)
        self.assertEqual(run(sys.executable, "check.py", cwd=project).returncode, 0)
        self.assertIn("already the project Product One", run(*tool, "init", "Again", cwd=project, check=False).stderr)

        # The project tunes one file, the template changes another and the same one elsewhere.
        (project / "handoff.md").write_text("# Orientation\n\nThe product's own.\n")
        self.commit(project, "the product's orientation")
        (self.root / "docs/new-guide.md").write_text("# A new guide\n")
        self.commit(self.root, "the template gains a guide")
        looked = run(*tool, "update", "--check", cwd=project).stdout
        self.assertIn("1 commit(s) to merge", looked)
        self.assertFalse((project / "docs/new-guide.md").exists())
        updated = run(*tool, "update", cwd=project)
        self.assertIn("the template gains a guide", updated.stdout)
        self.assertTrue((project / "docs/new-guide.md").exists())
        self.assertIn("The product's own.", (project / "handoff.md").read_text())
        self.assertIn("nothing new on template/main", run(*tool, "update", cwd=project).stdout)

        # A change on both sides of one passage is a conflict the project resolves.
        (project / "SPEC.md").write_text("# Specification\n\nThe product's.\n")
        self.commit(project, "the product's specification")
        (self.root / "SPEC.md").write_text("# Specification\n\nThe template's.\n")
        self.commit(self.root, "the template's specification")
        conflict = run(*tool, "update", cwd=project, check=False)
        self.assertEqual(conflict.returncode, 1)
        self.assertIn("conflict with the project's in:\nSPEC.md", conflict.stderr)


    def test_init_with_an_origin_shares_the_state_from_the_first_item(self):
        project = self.base / "product"
        origin = self.base / "product.git"
        run("git", "clone", "-q", self.root, project, cwd=self.base)
        run("git", "init", "-q", "--bare", "-b", "main", origin, cwd=self.base)
        started = run(sys.executable, "scripts/template.py", "init", "Product", "--origin", origin, cwd=project)
        self.assertIn("main is pushed", started.stdout)
        self.assertIn('remote = "origin"', (project / "process.toml").read_text())
        self.assertEqual(run("git", "status", "--porcelain", cwd=project).stdout, "")
        run(sys.executable, "scripts/item.py", "start", "first", "--work", "x", cwd=project)
        refs = run("git", "for-each-ref", "--format=%(refname)", "refs/process/", cwd=origin).stdout
        self.assertIn("refs/process/items/first", refs)
        self.assertIn("refs/process/numbers", refs)

    def test_init_says_how_to_finish_when_the_first_push_fails(self):
        project = self.base / "product"
        run("git", "clone", "-q", self.root, project, cwd=self.base)
        started = run(sys.executable, "scripts/template.py", "init", "Product", "--origin", self.base / "nowhere.git",
                      cwd=project)
        self.assertIn("the push to it failed", started.stderr)
        self.assertIn("git push -u origin main", started.stderr)
        self.assertIn('remote = "origin"', (project / "process.toml").read_text())

    def test_a_question_title_gets_one_question_mark_and_an_unpinned_decision_is_accepted(self):
        run(sys.executable, "scripts/next_id.py", "--question", "--file", "--asked-by", "x", "--title", "Is it so?",
            cwd=self.root)
        written = sorted((self.root / "roadmap/questions").glob("Q-*.md"))[-1].read_text()
        self.assertIn("Is it so?\n", written)
        self.assertNotIn("??", written)
        (self.root / "docs/decisions/D-9.md").write_text(
            "# D-9 — A rule\n\n**Decision:** so.\n\n**Alternative:** otherwise.\n\n"
            "**Pinned by:** `not pinned:` it orders the work and no test can hold that.\n")
        run(sys.executable, "check.py", "--generate", cwd=self.root, check=False)
        self.assertNotIn("D-9", self.check().stderr)


if __name__ == "__main__":
    unittest.main()
