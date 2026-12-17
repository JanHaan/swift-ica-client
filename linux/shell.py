"""Wayland presentation for the offline colour bars resource."""

import os
import sys

from session import Event, Session

os.environ["GDK_BACKEND"] = "wayland"
import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
gi.require_foreign("cairo")
from gi.repository import Gdk, Gio, GLib, Gtk


class Shell(Gtk.Application):
    def __init__(self):
        super().__init__(flags=Gio.ApplicationFlags.NON_UNIQUE)
        self.session = Session()
        self.pending = None

    def emit_event(self, event):
        if not self.session.accept(event):
            return False
        print(event.name, flush=True)
        return True

    def do_activate(self):
        picker = Gtk.ApplicationWindow(application=self, title="Offline resources")
        button = Gtk.Button(label="Open colour bars")
        button.connect("clicked", self.open_fixture, picker)
        picker.set_child(button)
        picker.set_default_size(320, 120)
        picker.connect("close-request", self.close_session)
        picker.present()
        button.grab_focus()

    def open_fixture(self, button, picker):
        if not self.emit_event(Event.SELECT):
            return
        window = Gtk.ApplicationWindow(application=self, title="Colour bars")
        window.set_default_size(640, 400)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        self.canvas = Gtk.DrawingArea(vexpand=True)
        self.canvas.set_draw_func(self.draw)
        self.status = Gtk.Label(label="Click the bars or press a key • Escape closes")
        box.append(self.canvas)
        box.append(self.status)
        window.set_child(box)

        keys = Gtk.EventControllerKey()
        keys.connect("key-pressed", self.key)
        window.add_controller(keys)
        clicks = Gtk.GestureClick()
        clicks.connect("pressed", self.click)
        self.canvas.add_controller(clicks)
        window.connect("close-request", self.close_session)
        window.present()
        picker.destroy()
        self.pending = GLib.idle_add(self.deliver_frame)

    def deliver_frame(self):
        self.pending = None
        if self.emit_event(Event.FRAME):
            self.canvas.queue_draw()
        return GLib.SOURCE_REMOVE

    def draw(self, area, context, width, height):
        if self.session.frame is None:
            return
        middle = width // 2
        for rgb, x, end in zip(self.session.frame, (0, middle), (middle, width)):
            context.set_source_rgb(*(channel / 255 for channel in rgb))
            context.rectangle(x, 0, end - x, height)
            context.fill()
        print("DRAW", flush=True)

    def key(self, controller, keyval, code, modifiers):
        if keyval == Gdk.KEY_Escape:
            self.get_active_window().close()
        elif self.emit_event(Event.KEY):
            self.update_status()
        return True

    def click(self, gesture, count, x, y):
        if self.emit_event(Event.POINTER):
            self.update_status()

    def update_status(self):
        self.status.set_text(
            f"Keys {self.session.keys} • Clicks {self.session.clicks} • Escape closes"
        )

    def close_session(self, window):
        if self.pending is not None:
            GLib.source_remove(self.pending)
            self.pending = None
        self.emit_event(Event.CLOSE)
        return False  # Let GTK destroy the last window.


if __name__ == "__main__":
    sys.exit(Shell().run())
