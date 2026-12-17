import os
import unittest

from linux.direct import plan


@unittest.skipUnless(os.environ.get("ICA_TEST_WEB"), "requires Rust web example")
class DirectTests(unittest.TestCase):
    def test_direct(self):
        def choose(names):
            self.assertEqual(names, ["Editor"])
            return 0

        command = [os.environ["ICA_TEST_WEB"]]
        args = ("https://store.example/Citrix/StoreWeb", "example", "private-password", choose)
        result = plan(command, *args)
        self.assertEqual(result, dict(host="app.example", port=1494, tls=False, framing="raw"))
        with self.assertRaises(ValueError):
            plan(command + ["reject"], *args)
