"""Controls: each refusal check.py makes, shown firing on a broken tree."""

from __future__ import annotations

import os
import unittest

from support import TreeCase

ROW = """---
kind: limit
family: Process
status: open
opened: 2026-01-01
activation: When the thing is touched.
effort: S
impact: S
count: 0
---

Something stands.
"""

QUESTION = """# Q-900 — Shall it be so?

Asked by the tests on 2026-01-01.

**Options:**

1. Yes.
2. No.

**Recommendation:** yes.

**Default until answered:** it is so meanwhile.

**What waits on the answer:** nothing.
"""


class Controls(TreeCase):
    def refused(self, text):
        result = self.check()
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn(text, result.stderr)

    def edit(self, name, old, new):
        path = self.root / name
        text = path.read_text()
        self.assertIn(old, text)
        path.write_text(text.replace(old, new, 1))

    def write(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        self.item_generate()

    def item_generate(self):
        from support import run
        import sys
        run(sys.executable, "check.py", "--generate", cwd=self.root, check=False)

    def test_the_tree_passes(self):
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("still the template's", result.stdout)

    def test_guide_budget_and_alias(self):
        with (self.root / "AGENTS.md").open("a") as handle:
            handle.write("x" * 30000)
        self.refused("over its budget")
        os.remove(self.root / "CLAUDE.md")
        (self.root / "CLAUDE.md").write_text("a copy")
        self.refused("must be a symlink to AGENTS.md")

    def test_item_forms(self):
        self.edit("ROADMAP.md", "Status: planned\nDepends on: none", "Status: someday\nDepends on: none")
        self.refused("status `someday`")

    def test_active_item_needs_complete_dependencies(self):
        self.edit("ROADMAP.md", "Status: planned\nDepends on: R1.10", "Status: active\nDepends on: R1.10")
        self.refused("R1.20 is active while its dependency R1.10 is not complete")

    def test_complete_needs_done_and_done_is_short(self):
        self.edit("ROADMAP.md", "Status: planned\nDepends on: none", "Status: complete\nDepends on: none")
        self.refused("a `Done:` paragraph goes with the status `complete`")
        self.edit("ROADMAP.md", "### R1.20", "Done: " + "it went on and on. " * 80 + "\n\n### R1.20")
        self.refused("the reasoning goes in the commit")

    def test_blocked_and_missing_parts(self):
        self.edit("ROADMAP.md", "Status: planned\nDepends on: none", "Status: blocked\nDepends on: R9.90")
        self.refused("`Blocked because:` goes with the status `blocked`")
        self.refused("depends on `R9.90`, which is no live item")
        self.edit("ROADMAP.md", "### R1 gate", "### The end")
        self.refused("phase R1 has no `### R1 gate`")

    def test_citations(self):
        self.edit("README.md", "\n", "\nSee R1.10 for that.\n")
        self.refused("cites the item R1.10: work is cited in ROADMAP.md")
        self.edit("README.md", "See R1.10 for that.", "See `R1.10` for that.")
        self.assertEqual(self.check().returncode, 0)
        self.edit("ROADMAP.md", "SR-1 says", "SR-77 and Q-88 and D-99 say")
        self.refused("cites SR-77, which has no file")
        self.refused("cites Q-88, which has no file")
        self.refused("cites D-99, which has no file")

    def test_links(self):
        self.edit("README.md", "\n", "\n[gone](docs/nowhere.md) and [no heading](docs/process.md#no-such-heading)\n")
        self.refused("links to `docs/nowhere.md`, which does not exist")
        self.refused("that file has no such heading")

    def test_register_rows(self):
        self.write("roadmap/register/SR-900.md", ROW.replace("kind: limit", "kind: wish").replace("effort: S", "effort: XL"))
        self.refused("kind is one of")
        self.refused("effort is S, M or L")
        self.write("roadmap/register/SR-900.md", ROW.replace("status: open", "status: scheduled: R1.10"))
        self.refused("scheduled on R1.10, whose text does not name SR-900")
        self.write("roadmap/register/SR-900.md", ROW + "\nTODO more.\n")
        self.refused("a part is still `TODO`")

    def test_register_cap_age_and_stale_page(self):
        (self.root / "process.toml").write_text("[register]\ncap = 1\nage = 0\n")
        (self.root / "roadmap/register/SR-900.md").write_text(ROW)
        self.refused("roadmap/register.md: stale")
        self.item_generate()
        self.refused("open rows, over the cap of 1")
        self.edit("ROADMAP.md", "Status: planned\nDepends on: none", "Status: complete\nDepends on: none")
        self.edit("ROADMAP.md", "### R1.20", "Done: it exists.\n\n### R1.20")
        self.refused("open through 1 completed items, over 0")
        result = self.next_id("--keep", "SR-900", "Nothing touched it.")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("SR-900.md:1: open through", self.check().stderr)

    def test_questions(self):
        self.write("roadmap/questions/Q-900.md", QUESTION)
        self.assertEqual(self.check().returncode, 0)
        self.assertIn("Q-900", (self.root / "roadmap/register.md").read_text())
        self.write("roadmap/questions/Q-900.md", QUESTION.replace("it is so meanwhile.", "option 1."))
        self.refused("the default says what it is in words")
        self.write("roadmap/questions/Q-900.md", QUESTION.replace("2. No.\n", ""))
        self.refused("options are a list numbered from 1, at least two")
        self.write("roadmap/questions/Q-900.md", QUESTION.replace("**Recommendation:** yes.\n", ""))
        self.refused("lacks its `**Recommendation:**` paragraph")
        self.write("roadmap/questions/Q-900.md", QUESTION + "\n**Answer:** yes.\n")
        self.refused("an answer opens `**Answer (YYYY-MM-DD, WHO):**`")
        self.write("roadmap/questions/Q-900.md", QUESTION + "\n**Answer (2026-01-02, the coordinator for the maintainer):** yes.\n")
        self.assertEqual(self.check().returncode, 0)
        self.write("roadmap/questions/Q-900.md", QUESTION + "\n**Answer (2026-01-02, the maintainer):** yes.\n")
        self.assertEqual(self.check().returncode, 0)
        self.assertNotIn("Q-900", (self.root / "roadmap/register.md").read_text())

    def test_roles_name_a_declared_tier_and_stay_under_the_cap(self):
        (self.root / "process.toml").write_text(
            '[models]\nmax_effort = "medium"\n[roles]\nreview = { tier = "huge", effort = "high" }\n')
        self.refused("names the tier `huge`, which [tiers] does not declare")
        (self.root / "process.toml").write_text('[review]\nlevel = "sometimes"\n')
        self.refused("review.level is one of off, marked, all")
        (self.root / "process.toml").write_text("")
        self.edit("ROADMAP.md", "Status: planned\nDepends on: none", "Status: planned\nDepends on: none\nReview: maybe")
        self.refused("the only review line is `Review: required`")
        return
        self.refused("runs at `high`, above models.max_effort `medium`")

    def test_excluded_paths_and_spec_numbers(self):
        (self.root / "vendor").mkdir()
        (self.root / "vendor/notes.md").write_text("The SR-71 flew; see [gone](nowhere.md).\n")
        self.refused("vendor/notes.md:1: cites the row SR-71")
        with (self.root / "process.toml").open("a") as handle:
            handle.write('[check]\nexclude = ["vendor/"]\n')
        self.assertEqual(self.check().returncode, 0)
        with (self.root / "SPEC.md").open("a") as handle:
            handle.write("\n[0010] It starts.\n\n[0020] It stops.\n\n[0010] It starts again.\n\n[30] Short.\n")
        self.refused("paragraph [0010] is already defined on line")
        self.refused("paragraph number [30] is not four digits")

    def test_decisions(self):
        self.write("docs/decisions/D-9.md", "# D-9 — A rule\n\n**Decision:** so.\n\n**Alternative:** otherwise.\n\n"
                                            "**Pinned by:** `scripts/tests/test_nothing.py`.\n")
        self.refused("pinned by `scripts/tests/test_nothing.py`, which is not in the tree")
        self.write("docs/decisions/D-9.md", "# D-9 — A rule\n\n**Decision:** so.\n\n**Pinned by:** hope.\n")
        self.refused("lacks its `**Alternative:**` paragraph")
        self.refused("names the test or check that holds the decision")


if __name__ == "__main__":
    unittest.main()
