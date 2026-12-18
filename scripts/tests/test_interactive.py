"""Synthetic terminal and GTK boundary tests. No graphical imports needed."""
from io import BytesIO
import sys
import unittest
from unittest.mock import patch

from linux import direct, interactive as ui


class PickerTests(unittest.TestCase):
    def test_no_launch_abbreviation(self):
        with patch.object(sys, "argv", ["direct.py", "--c"]), patch("sys.stderr"), \
                patch.object(direct, "pick") as pick, self.assertRaises(SystemExit) as error:
            direct.main()
        self.assertEqual(error.exception.code, 2)
        pick.assert_not_called()

    def test_cli_modes(self):
        for args in ([], ["--connect"], ["--synthetic"]):
            with self.subTest(args=args), patch.object(sys, "argv", ["direct.py", *args]), \
                    patch("builtins.input", side_effect=["site", "user"]) as prompt, \
                    patch.object(direct.getpass, "getpass", return_value="fake") as password, \
                    patch.object(direct, "pick") as pick, patch("builtins.print"):
                direct.main()
                command, site, user, secret, choose = pick.call_args.args
                self.assertEqual(pick.call_args.kwargs, {"connect": bool(args)})
                if args == ["--synthetic"]:
                    prompt.assert_not_called()
                    password.assert_not_called()
                    self.assertEqual(command[0].parts[-2:], ("examples", "web"))
                    self.assertEqual(command[1:], ["session"])
                    self.assertEqual(choose(["Editor"]), 0)
                    self.assertEqual((site, user, secret),
                                     ("https://store.example/Citrix/StoreWeb", "example", "private-password"))
                else:
                    self.assertEqual(command[0].name, "direct")
                    self.assertIs(choose, direct.choose)

    def test_binary_picker_and_plan_compatibility(self):
        command = [sys.executable, "-c", """
import json, sys
request = json.loads(input())
assert request in (dict(site='s', user='u', password='p'),
                   dict(site='s', user='u', password='p', interactive=True))
print('["Editor"]', flush=True)
assert json.loads(input()) == 0
if "interactive" in request:
    print('{"ready":true}', flush=True)
    assert json.loads(input()) == {"close":True}
    print('{"closed":true}')
else:
    print('{"port":1494}')
"""]
        args = (command, "s", "u", "p", lambda names: names.index("Editor"))
        self.assertEqual(direct.plan(*args), {"port": 1494})

        def session(child, display):
            self.assertEqual(ui.receive(child.stdout), "ready")
            ui.send(child.stdin, {"close": True})
            self.assertEqual(ui.receive(child.stdout), "closed")
            self.assertEqual(child.wait(timeout=3), 0)

        with patch.object(ui, "wayland", side_effect=ValueError), patch("subprocess.Popen") as launch:
            with self.assertRaises(ValueError):
                direct.pick(*args, connect=True)
            launch.assert_not_called()
        with patch.object(ui, "wayland"), patch.object(ui, "run", side_effect=session):
            direct.pick(*args, connect=True)
        with patch.object(ui, "wayland"), self.assertRaises(ValueError):
            direct.pick(*args[:-1], lambda names: -1, connect=True)


class PipeTests(unittest.TestCase):
    def test_latest_frame_and_clean_close(self):
        header = b'{"frame":3145728}\n'
        stream = BytesIO(b'{"ready":true}\n' + header + bytes(ui.SIZE)
                         + header + b"x" * ui.SIZE + b'{"closed":true}\n')
        pipes = ui.Pipes(type("Child", (), {"stdout": stream}))
        pipes.read()
        self.assertTrue(pipes.ready and pipes.closed)
        self.assertFalse(pipes.failed.is_set())
        self.assertEqual(pipes.frame, b"x" * ui.SIZE)

    def test_reset_discards_old_frame_and_readiness(self):
        stream = BytesIO(b'{"ready":true}\n{"frame":3145728}\n' + bytes(ui.SIZE)
                         + b'{"reset":true}\n{"closed":true}\n')
        pipes = ui.Pipes(type("Child", (), {"stdout": stream})())
        pipes.read()
        self.assertEqual(pipes.generation, 1)
        self.assertTrue(pipes.closed)
        self.assertFalse(pipes.ready)
        self.assertIsNone(pipes.frame)

    def test_binary_frame_boundary(self):
        pixels = b"\xff\n\x00\r" * (1024 * 768)
        stream = BytesIO(b'{"ready": true}\n{"frame":3145728}\n' + pixels + b'{"closed":true}\n')
        self.assertEqual(ui.receive(stream), "ready")
        self.assertEqual(ui.receive(stream), pixels)
        self.assertEqual(ui.receive(stream), "closed")

    def test_reject_bad_messages(self):
        for bad in (b"", b'{"ready":true}', b'{"closed":1}\n', b'{"frame":1}\nx',
                    b'{"frame":3145728}\nx', b'{"frame":3145728.0}\n',
                    b'{"ready":true,"closed":true}\n', b" " * 128 + b'{"ready":true}\n'):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                ui.receive(BytesIO(bad))

    def test_queue_limits_and_eof(self):
        child = type("Child", (), {"stdout": BytesIO(), "stdin": BytesIO()})
        pipes = ui.Pipes(child)
        pipes.emit(dict(close=True))
        pipes.emit(None)
        pipes.write()
        self.assertEqual(child.stdin.getvalue(), b'{"close":true}\n')
        pipes.read()
        self.assertTrue(pipes.failed.is_set())
        pipes = ui.Pipes(child)
        for _ in range(pipes.events.maxsize + 1):
            pipes.emit(dict(key=30, down=True))
        self.assertTrue(pipes.failed.is_set())


class InputTests(unittest.TestCase):
    def setUp(self):
        self.events = []
        self.inputs = ui.Input(self.events.append)

    def test_held_keys_need_release_after_reset(self):
        self.inputs.ready = True
        self.inputs.key(40, True)  # D held across reset
        self.inputs.reset()
        self.inputs.key(40, True)
        self.inputs.key(38, True)  # A first pressed while blank
        self.inputs.reset()  # repeated reset must preserve both
        self.inputs.ready = True
        self.inputs.release_buttons()  # cancelled pointer gesture
        for _ in range(29):
            self.inputs.key(40, True)
            self.inputs.key(38, True)
        self.inputs.key(40, False)
        self.inputs.key(38, False)
        self.assertEqual(self.events, [dict(key=32, down=True)])
        self.inputs.key(40, True)
        self.inputs.key(40, True)  # ordinary repeat still works
        self.inputs.key(40, False)
        self.assertEqual(self.events[1:], [dict(key=32, down=v) for v in (True, True, False)])

    def test_release_while_blank_and_focus_recovery(self):
        self.inputs.ready = True
        self.inputs.key(40, True)
        self.inputs.reset()
        self.inputs.key(40, False)
        self.inputs.key(38, True)
        self.inputs.ready = True
        self.inputs.key(40, True)
        self.inputs.release()  # A may be released in a different window
        self.inputs.key(38, True)
        self.inputs.key(38, False)
        self.assertEqual(self.events, [dict(key=k, down=d) for k, d in
                                      [(32, True), (32, True), (32, False), (30, True), (30, False)]])

    def test_key_and_focus(self):
        self.inputs.key(38, True)
        self.inputs.key(38, False)
        self.inputs.pointer(100, 100, 10, 10)
        self.inputs.ready = True
        self.inputs.key(999, True)
        self.inputs.key(38, True)
        self.inputs.key(38, False)
        self.inputs.key(113, True)
        self.inputs.release()
        self.inputs.key(113, False)
        self.assertEqual(self.events, [dict(key=30, down=True), dict(key=30, down=False),
                                       dict(key=0x14b, down=True), dict(key=0x14b, down=False)])

    def test_pointer_drag_scale_and_focus(self):
        self.inputs.ready = True
        for button in (1, 3, 2):
            self.inputs.pointer(640, 480, 320, 240, button, True)
        self.inputs.pointer(640, 480, -10, 510)
        self.inputs.pointer(640, 480, 640, 0, 3, False)
        self.inputs.release()
        self.assertEqual(self.events, [dict(x=512, y=384, buttons=b) for b in (1, 3, 7)] + [
            dict(x=0, y=767, buttons=7), dict(x=1023, y=0, buttons=5),
            dict(x=1023, y=0, buttons=0)])
