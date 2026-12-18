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

    def test_interactive_wire(self):
        import json
        import subprocess
        import threading
        with subprocess.Popen([os.environ["ICA_TEST_WEB"], "session"],
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
            timer = threading.Timer(15, child.kill)
            timer.start()
            try:
                def send(**event):
                    child.stdin.write(json.dumps(event).encode() + b"\n")
                    child.stdin.flush()

                def receive():
                    return json.loads(child.stdout.readline())

                def frame():
                    self.assertEqual(receive(), {"frame": 3145728})
                    data = child.stdout.read(3145728)
                    self.assertEqual(len(data), 3145728)
                    return data[:3], data[2048:2051]

                send(site="https://store.example/Citrix/StoreWeb", user="example",
                     password="private-password", interactive=True)
                self.assertEqual(receive(), ["Editor"])
                child.stdin.write(b"0\n")
                child.stdin.flush()
                self.assertEqual(receive(), {"ready": True})
                first = frame()
                send(key=30, down=True)
                send(key=30, down=False)
                second = frame()
                self.assertNotEqual(first[0], second[0])
                self.assertEqual(first[1], second[1])
                send(x=512, y=384, buttons=1)
                send(x=512, y=384, buttons=0)
                third = frame()
                self.assertEqual(second[0], third[0])
                self.assertNotEqual(second[1], third[1])
                send(close=True)
                self.assertEqual(receive(), {"closed": True})
                self.assertEqual(child.wait(timeout=3), 0)
            finally:
                timer.cancel()
                if child.poll() is None:
                    child.kill()
