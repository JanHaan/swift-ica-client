# What the product does today

The maintained inventory of what a user can do with the product now. It is
derived from the implementation and its tests and decides nothing:
[SPEC.md](../SPEC.md) does. An item that changes a capability edits the
entry it changes rather than appending one, so that this page never
becomes a history.

See the [feature matrix](../FEATURES.md) for supported environments and limitations and the [manual](../manual/README.md) for connection and window workflows. Run `swift test --filter createLateTitleOwnerPopupDestroy` to exercise the seamless window lifecycle.

The [offline Wayland demo](../README.md#offline-wayland-demo) opens a
synthetic resource in a native GTK window and displays input counts.
It makes no ICA connection.

The [direct terminal planners](../README.md#direct-store-planning) use
Rust to select a resource and prepare a launch plan on Mac and Linux.
Both stop before connecting by default. Linux also offers an experimental
[interactive mode](../README.md#experimental-linux-interactive-session)
with a single Wayland window, GDI Thinwire, keyboard and pointer input,
disconnect and bounded session diagnostics. The maintainer reached WD
connection on Linux. Display and input have synthetic evidence only.
The maintainer verified the Linux planner against a live store. Both
planners passed synthetic checks. Live Mac direct planning remains unverified.
