# Specification

The normative statement of what the product does. Where this file and any
other document could be read differently, this one decides. It says what
holds, not how it came about: a rule that was a choice has its reasoning
in a decision under [docs/decisions/](docs/decisions.md), and every rule
names or is named by the test that pins it.

Paragraphs are numbered `[0010]`, `[0020]` and so on, in steps of ten so
that a rule can be inserted between two others. A number is a stable
citation anchor: it is never reused or renumbered, and the document is
arranged by subject, so the numbers need not ascend down the page. A
paragraph begins with its number, and `check.py` refuses a number defined
twice.

[0010] The seamless window model must track remote window creation, late title changes, ownership and destruction. See `createLateTitleOwnerPopupDestroy` in `Tests/ICAKitTests/TWIWindowModelTests.swift`.

[0020] In the offline Wayland demo, selecting the colour bars resource
opens a window and delivers one synthetic blue and amber frame. The
session counts key presses and pointer clicks after delivery. Closing
discards the frame and ends input. See `test_event_order`,
`test_cleanup` and `test_idle_source_ownership` in `scripts/tests/test_linux_shell.py`.

[0030] The direct terminal planners use one shared Rust conversation
to sign in, list launchable resources and plan the selected application.
They accept HTTPS stores with a single standard ExplicitForms password
form. They refuse redirects and gateway plans. Errors omit credentials,
tickets and server messages. See `direct_store` and
`failures_stop_without_echo_or_resubmission` in `rust/tests/store.rs`.

[0040] On Linux, only an explicit `--connect` requests a session from
the direct store picker. The helper uses the selected direct route,
honours TLS when requested, negotiates the winstation driver and
Thinwire, and sends a 1024 × 768 image to the Wayland window. It forwards
physical keys and pointer events and closes the transport on disconnect.
Unsupported negotiation fails without starting another route. Session
failures after planning have a separate diagnostic of at most 192 ASCII
bytes, with fixed protocol and error labels and an optional command
opcode. It omits server messages, addresses, identifiers, packet bodies
and user input. See
`test_interactive_wire` in `scripts/tests/test_direct.py`,
`test_pre_frame_failures_are_distinct_and_private`,
`test_desktop_over_direct_sockets` and
`test_tls_rejects_untrusted_and_wrong_identity` in
`scripts/tests/test_loopback.py`, and
`directSessionWireParity` in `Tests/ICAKitTests/DirectSessionTests.swift`.
