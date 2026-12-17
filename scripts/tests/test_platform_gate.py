import unittest

from scripts.platform_gate import require_pass


class PlatformGateTests(unittest.TestCase):
    def test_requires_matching_linux_pass(self):
        tree = "a" * 40
        for record in (None, b"", f"rust mac {tree} passed\n".encode(),
                       f"rust hosted {tree} passed\n".encode(),
                       f"rust linux {tree} failed\n".encode(),
                       f"rust linux {'b' * 40} passed\n".encode()):
            with self.subTest(record=record), self.assertRaises(SystemExit):
                require_pass(record, "linux", tree)
        require_pass(f"rust linux {tree} passed\n".encode(), "linux", tree)
