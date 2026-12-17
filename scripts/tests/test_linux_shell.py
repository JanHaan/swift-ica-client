import unittest
from unittest.mock import Mock

from linux.session import Event, FrameDelivery, Session


class LinuxShellTests(unittest.TestCase):
    def test_event_order(self):
        session = Session()
        events = (Event.FRAME, Event.KEY, Event.SELECT, Event.SELECT, Event.POINTER,
                  Event.FRAME, Event.FRAME, Event.KEY, Event.POINTER, Event.KEY)
        self.assertEqual([event for event in events if session.accept(event)],
                         [Event.SELECT, Event.FRAME, Event.KEY, Event.POINTER, Event.KEY])
        self.assertEqual(session.frame, ((24, 64, 112), (248, 176, 48)))
        self.assertEqual((session.keys, session.clicks), (2, 1))

    def test_cleanup(self):
        for prefix in ((), (Event.SELECT,), (Event.SELECT, Event.FRAME)):
            with self.subTest(prefix=prefix):
                session = Session()
                for event in prefix:
                    self.assertTrue(session.accept(event))
                self.assertTrue(session.accept(Event.CLOSE))
                for event in Event:
                    self.assertFalse(session.accept(event))
                self.assertFalse(session.selected)
                self.assertIsNone(session.frame)
                self.assertEqual((session.keys, session.clicks), (0, 0))

    def test_idle_source_ownership(self):
        for close_first in (True, False):
            with self.subTest(close_first=close_first):
                loop, deliver = Mock(), Mock()
                loop.idle_add.return_value = 17
                pending = FrameDelivery(loop, deliver)
                callback, = loop.idle_add.call_args.args
                if close_first:
                    pending.cancel()
                self.assertIs(callback(), False)
                pending.cancel()
                if close_first:
                    loop.source_remove.assert_called_once_with(17)
                    deliver.assert_not_called()
                else:
                    loop.source_remove.assert_not_called()
                    deliver.assert_called_once_with()
