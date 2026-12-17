"""One offline resource. No display, transport or account dependencies."""

from enum import Enum, auto


class Event(Enum):
    SELECT = auto()
    FRAME = auto()
    KEY = auto()
    POINTER = auto()
    CLOSE = auto()


# Left and right halves in sRGB.
BANDS = ((24, 64, 112), (248, 176, 48))


class Session:
    def __init__(self):
        self.selected = False
        self.frame = None
        self.closed = False
        self.keys = self.clicks = 0

    def accept(self, event):
        """Return whether the event took effect. Late callbacks are harmless."""
        if self.closed:
            return False
        if event is Event.CLOSE:
            self.closed = True
            self.selected = False
            self.frame = None
        elif event is Event.SELECT and not self.selected:
            self.selected = True
        elif event is Event.FRAME and self.selected and self.frame is None:
            self.frame = BANDS
        elif event is Event.KEY and self.frame:
            self.keys += 1
        elif event is Event.POINTER and self.frame:
            self.clicks += 1
        else:
            return False
        return True
