"""One fixed-size BGRX desktop. Only the GTK thread touches widgets."""
import json
import os
import queue
import sys
import threading
import time

WIDTH, HEIGHT = 1024, 768
SIZE = WIDTH * HEIGHT * 4


def send(stream, value):
    stream.write(json.dumps(value, separators=(",", ":")).encode("ascii") + b"\n")
    stream.flush()


def line(stream, limit):
    data = stream.readline(limit)
    if not data.endswith(b"\n"):
        raise ValueError
    return json.loads(data.decode("utf-8"))


def receive(stream):
    header = line(stream, 128)
    if not isinstance(header, dict) or len(header) != 1:
        raise ValueError
    for event in ("ready", "reset", "closed"):
        if header.get(event) is True:
            return event
    if type(header.get("frame")) is not int or header["frame"] != SIZE:
        raise ValueError
    pixels = stream.read(SIZE)
    if len(pixels) != SIZE:
        raise ValueError
    return pixels


# Wayland GDK keycodes are XKB codes (evdev + 8). The ordinary PC keys
# share set 1 numbers. Translate the separate keypad/navigation modifiers.
EXTENDED = {
    96: 0x11C, 97: 0x11D, 98: 0x135, 100: 0x138,
    102: 0x147, 103: 0x148, 104: 0x149, 105: 0x14B, 106: 0x14D,
    107: 0x14F, 108: 0x150, 109: 0x151, 110: 0x152, 111: 0x153,
    125: 0x15B, 126: 0x15C, 127: 0x15D,
}


class Input:
    def __init__(self, emit):
        self.emit = emit
        self.ready = False
        self.keys = set()
        self.suppressed = set()
        self.buttons = self.x = self.y = 0

    def reset(self):
        # Auto-repeat produces more key-downs with the same physical code.
        # The next desktop must not receive them, or the matching release.
        self.ready = False
        self.suppressed.update(self.keys)
        self.keys.clear()
        self.buttons = 0

    def key(self, code, down):
        evdev = code - 8
        scan = evdev if 1 <= evdev <= 83 or evdev in (86, 87, 88) else EXTENDED.get(evdev)
        if scan is None:
            return
        if down:
            if not self.ready:
                self.suppressed.add(scan)
                return
            if scan in self.suppressed:
                return
            self.keys.add(scan)
        else:
            self.suppressed.discard(scan)
            if scan not in self.keys:
                return
            self.keys.remove(scan)
        self.emit(dict(key=scan, down=down))

    def pointer(self, width, height, x, y, button=0, down=False):
        if not self.ready or width <= 0 or height <= 0:
            return
        mask = {0: 0, 1: 1, 2: 4, 3: 2}.get(button)
        if mask is None:
            return
        self.buttons = self.buttons | mask if down else self.buttons & ~mask
        self.x = max(0, min(WIDTH - 1, int(x * WIDTH / width)))
        self.y = max(0, min(HEIGHT - 1, int(y * HEIGHT / height)))
        self.emit(dict(x=self.x, y=self.y, buttons=self.buttons))

    def release(self):
        for scan in sorted(self.keys):
            self.emit(dict(key=scan, down=False))
        self.keys.clear()
        # The compositor can deliver the release to another window.
        self.suppressed.clear()
        self.release_buttons()

    def release_buttons(self):
        if self.buttons:
            self.buttons = 0
            self.emit(dict(x=self.x, y=self.y, buttons=0))


class Pipes:
    """Drain full images even while minimized. Only the latest needs painting."""
    def __init__(self, child):
        self.child = child
        self.events = queue.Queue(maxsize=256)
        self.lock = threading.Lock()
        self.frame = None
        self.ready = self.closed = False
        self.generation = 0
        self.failed = threading.Event()
        self.stop = threading.Event()

    def read(self):
        try:
            while not self.stop.is_set():
                message = receive(self.child.stdout)
                with self.lock:
                    if message == "closed":
                        self.closed = True
                        return
                    if message == "reset":
                        self.generation += 1
                        self.ready = False
                        self.frame = None
                    elif message == "ready":
                        self.ready = True
                    else:
                        self.frame = message
        except (ValueError, OSError):
            self.failed.set()

    def write(self):
        try:
            while not self.stop.is_set():
                event = self.events.get()
                if event is None:
                    return
                send(self.child.stdin, event)
        except BrokenPipeError:
            # The reader distinguishes a clean remote close from unexpected EOF.
            return
        except (ValueError, OSError):
            self.failed.set()

    def emit(self, event):
        try:
            self.events.put_nowait(event)
        except queue.Full:
            # Dropping a release could leave a remote key held.
            self.failed.set()


def wayland():
    os.environ["GDK_BACKEND"] = "wayland"
    import gi
    gi.require_version("Gtk", "4.0")
    gi.require_version("Gdk", "4.0")
    gi.require_foreign("cairo")
    import cairo
    from gi.repository import Gdk, GLib, Gtk

    if sys.byteorder != "little" or not Gtk.init_check() or Gdk.Display.get_default() is None:
        raise ValueError
    return cairo, GLib, Gtk


def run(child, display):
    cairo, GLib, Gtk = display
    loop = GLib.MainLoop()
    pipes = Pipes(child)
    generation = 0
    inputs = Input(lambda event: pipes.emit(dict(event, generation=generation)))
    window = Gtk.Window(title="ICAViewer — Connecting")
    window.set_default_size(WIDTH, HEIGHT)
    canvas = Gtk.DrawingArea()
    window.set_child(canvas)
    surface = None
    deadline = None

    def draw(area, context, width, height):
        if surface is not None:
            context.scale(width / WIDTH, height / HEIGHT)
            context.set_source_surface(surface, 0, 0)
            context.paint()

    def close(widget):
        nonlocal deadline
        if deadline is None:
            inputs.release()
            inputs.ready = False
            pipes.emit(dict(close=True))
            deadline = time.monotonic() + 5
            window.set_title("ICAViewer — Disconnecting")
        return True

    def tick():
        nonlocal surface, generation
        with pipes.lock:
            ready, closed = pipes.ready, pipes.closed
            frame, pipes.frame = pipes.frame, None
            current = pipes.generation
        if closed or pipes.failed.is_set() or (deadline and time.monotonic() >= deadline):
            loop.quit()
        elif deadline is None:
            if current != generation:
                generation = current
                inputs.reset()
                surface = None
                canvas.queue_draw()
                window.set_title("ICAViewer — Connecting")
            if ready and frame is not None and not inputs.ready:
                inputs.ready = True
                window.set_title("ICAViewer")
                print("READY", flush=True)
            if frame is not None:
                surface = cairo.ImageSurface.create_for_data(
                    bytearray(frame), cairo.FORMAT_RGB24, WIDTH, HEIGHT, WIDTH * 4)
                canvas.queue_draw()
        return True

    def key(controller, keyval, code, modifiers, down):
        inputs.key(code, down)
        return True

    def pointer(x, y, button=0, down=False):
        inputs.pointer(canvas.get_width(), canvas.get_height(), x, y, button, down)

    def focus(widget, prop):
        if not widget.is_active():
            inputs.release()

    canvas.set_draw_func(draw)
    keys = Gtk.EventControllerKey()
    keys.set_propagation_phase(Gtk.PropagationPhase.CAPTURE)
    keys.connect("key-pressed", key, True)
    keys.connect("key-released", key, False)
    window.add_controller(keys)
    motion = Gtk.EventControllerMotion()
    motion.connect("motion", lambda controller, x, y: pointer(x, y))
    canvas.add_controller(motion)
    clicks = Gtk.GestureClick(button=0)
    clicks.connect("pressed", lambda g, n, x, y: pointer(x, y, g.get_current_button(), True))
    clicks.connect("released", lambda g, n, x, y: pointer(x, y, g.get_current_button()))
    clicks.connect("cancel", lambda g, sequence: inputs.release_buttons())
    canvas.add_controller(clicks)
    window.connect("notify::is-active", focus)
    window.connect("close-request", close)

    workers = [threading.Thread(target=job) for job in (pipes.read, pipes.write)]
    timer = GLib.timeout_add(16, tick)
    try:
        for worker in workers:
            worker.start()
        window.present()
        loop.run()
        if not pipes.closed or pipes.failed.is_set():
            raise ValueError
        if child.wait(timeout=5):
            raise ValueError
    finally:
        GLib.source_remove(timer)
        window.destroy()
        pipes.stop.set()
        pipes.emit(None)
        if child.poll() is None:
            child.kill()  # Unblock both pipes on timeout or local failure.
        for worker in workers:
            if worker.ident is not None:
                worker.join()
