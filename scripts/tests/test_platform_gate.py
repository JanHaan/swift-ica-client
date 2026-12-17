import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "platform_gate.py"


class PlatformGateTests(unittest.TestCase):
    def test_requires_matching_linux_and_mac_passes(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            subprocess.run(["git", "-c", "user.name=test", "-c", "user.email=test@example.invalid",
                            "commit", "-qm", "candidate", "--allow-empty"], cwd=root, check=True)
            tree = subprocess.check_output(["git", "rev-parse", "HEAD^{tree}"], cwd=root, text=True).strip()
            worker = root / "scripts/rust-gate"
            worker.parent.mkdir()
            worker.write_text(f'#!/bin/sh\necho "rust $1 {tree} passed"\n')
            worker.chmod(0o755)
            record = root / ".scratch/linux.pass"
            record.parent.mkdir()

            def run(*args):
                return subprocess.run([sys.executable, SCRIPT, *args], cwd=root,
                                      text=True, capture_output=True)

            for line in (None, "", f"rust mac {tree} passed", f"rust hosted {tree} passed",
                         f"rust linux {tree} failed", f"rust linux {'b' * 40} passed"):
                with self.subTest(line=line):
                    if line is not None:
                        record.write_text(line + "\n")
                    result = run()
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("invalid linux evidence", result.stderr)
            record.write_text(f"rust linux {tree} passed\n")
            self.assertEqual(run().returncode, 0)
            self.assertNotEqual(run("--hosted").returncode, 0)
            record.with_name("hosted.pass").write_text(f"rust hosted {tree} passed\n")
            self.assertEqual(run("--hosted").returncode, 0)
            worker.write_text('#!/bin/sh\necho "rust mac stale passed"\n')
            self.assertIn("invalid mac evidence", run().stderr)
