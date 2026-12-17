import unittest

from linux.session import Event, Session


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
