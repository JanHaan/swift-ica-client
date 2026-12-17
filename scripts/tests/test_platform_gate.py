import tempfile
import unittest
from pathlib import Path

from scripts.platform_gate import require_pass


class PlatformGateTests(unittest.TestCase):
    def test_requires_matching_linux_pass(self):
        tree = "a" * 40
        with tempfile.TemporaryDirectory() as directory:
            result = Path(directory) / "linux.pass"
            with self.assertRaises(SystemExit):
                require_pass(result, "linux", tree)
            for record in ("", f"rust mac {tree} passed", f"rust linux {tree} failed",
                           f"rust linux {'b' * 40} passed"):
                with self.subTest(record=record), self.assertRaises(SystemExit):
                    result.write_text(record + "\n")
                    require_pass(result, "linux", tree)
            result.write_text(f"rust linux {tree} passed\n")
            require_pass(result, "linux", tree)
