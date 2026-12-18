**Verdict: PASS.** Candidate `d26395a78035528c5da5c5af09c389a7e0c0b9ce` is ready to publish as a limited candidate ref to JanHaan/swift-ica-client and to run through the synthetic NixOS gate. It is not ready for promotion or completion: there is no live evidence, by design.

**Scope.** I read `git diff main...d26395a` (26 files, +3652/−36), `AGENTS.md` and `docs/process.md` (the loop, closing, gate, review). I compared the Rust code with the Swift sources it claims to match. The worktree is `/Users/jan/src/ica-roadmap-public-r2-20`, branch `r2-20`, and the merge-base is `d8a219ff…` as briefed. I made no writes, journal notes or commits, ran no tests, builds or `check.py`, and started no subagents.

## Match with Swift
I compared these by hand against the Swift code, and all match:
- **CGP handshake:** the bind and channel-open bytes (`rust/src/bin/pipe/cgp.rs:20-81`) match the fixture that both languages read (`Tests/ICAKitTests/Fixtures/direct-session.json`). The finish packet `[4,3,0,0,0]`, its reply `[4,4,0,0,0]` and the keepalive (`cgp.rs:106-112`, `169`) match `Sources/ICAKit/CGP.swift:380-394`.
- **Credential replies:** version 1 and version 2 (`rust/src/wd/modules.rs:57-85`) match `WDPackets.swift:279-308`. One oddity is copied from Swift: the version 1 offsets put the high byte at `at+2` (`modules.rs:79-80` and `WDPackets.swift:285`). That only matters for offsets above 255, which need long strings and capability 9.
- **Mouse input:** position scaling and edge snapping (`rust/src/wd.rs:314-333`) match `WDPackets.swift:246-253`. The button bits 0x02/0x08/0x20 match Swift's mouse states, and the Python button mapping (`linux/interactive.py:73`) agrees with them.
- **V3 channels:** sending channels 9 and 0x3D both to Thinwire (`rust/src/wd/wire.rs:180-197`) matches `WDV3Framing.swift:121`.
- **Shared fixture:** it is consumed by `directSessionWireParity` in `Tests/ICAKitTests/DirectSessionTests.swift`, `cgp.rs:189`, `wd.rs:422` and the synthetic peer.

The parity check is byte vectors only. The UI module layout, the module handshake and V3 framing have no shared vectors.

## Untrusted input bounds
These are all bounded and fail closed. Every error makes the session terminal (`wd.rs:76-82`, `thinwire.rs:333-364`).
- **WD layer:** 1 MiB per chunk and 4096 output actions (`wd.rs:111-123`). Packet headers allow at most a 16-bit length (`wire.rs:206-232`). Unknown packet types are refused, and so are handshake packets after connect, bad sequence counts, compression and video framing (`wd.rs:235-282`).
- **V3:** compressed and recompressed segments are refused, and each channel's pending data is capped at 65534 bytes (`wire.rs:142-201`).
- **Thinwire:**
  - Input is capped at 8 MiB, 65536 commands and 256 replies per call.
  - Drawing is charged against a budget of 16 screens per socket read.
  - All drawing is clipped to 1024×768.
  - Points are checked against i32 range.
  - The cache is checked on handle window, slot count, byte limit and purge.
  - Run-length decoding refuses runs past the bitmap.
  - Image totals are capped at 8 MiB.
  - 256 timers at most. (`thinwire.rs`, `thinwire/bitmap.rs:118-177`)
- **CGP:** holds at most one 32 KiB packet and refuses packets out of order (`cgp.rs:114-182`).
- **SOCKS:** reply lengths are bounded (`interactive.rs:21-49`).
- **Pipes:** helper stdin lines are capped at 2 MiB for arguments, 64 bytes for the selection and 512 bytes per event (`pipe/mod.rs:8-15`). The Python side checks every message header and the exact frame size (`interactive.py:18-37`).

## Authentication and data handling
- Logon strings come only from the ICA file. The store password is never passed into the session (`modules.rs:13-55`).
- RC5 encryption is refused; Basic is labelled as obfuscation only in `wire.rs:1` and the README.
- The ticket and launch data stay in the helper (D-96). Log lines give only categories, and errors are mapped without text (`interactive.rs:52-57`, `218`).
- TLS checks the planned host against the system roots. The 20 s timeout covers the TLS handshake and SOCKS; the 16 ms read tick is set only after them (`interactive.rs:67-87`).
- The diff contains only synthetic hosts and secrets (`app.example`, `store.example`, `private-password`, `synthetic`) and nothing under `.scratch/`.

## Shutdown
- **Local close in Rust:** the release events go first, then `{close}`, which yields the Closed action. Over CGP the helper sends a finish request, flushes, writes `{"closed":true}`, sends the TLS close_notify and exits 0 (`interactive.rs:88-91`, `233-240`).
- **Remote endings:** a WD terminate or a CGP finish request is a clean close. A plain EOF fails the session, as the README says.
- **Helper stdin EOF:** stops the helper with an error.
- **Python:** it checks Wayland before starting the helper (`linux/direct.py:18-20`, tested). Closing the window sets a 5 s deadline. The `finally` block stops the workers, kills the helper if needed and joins.
- **Abbreviated options:** `--c` is refused (tested).

## Findings (none block publication)
1. **TLS path never runs in a test.** `rust/src/bin/pipe/interactive.rs:51-96`. The TLS, SOCKS-over-TLS and CGP-over-TCP paths through `connect` are never run. Only SOCKS and CGP have unit tests, and the end-to-end test uses raw framing over an in-memory peer. `SPEC.md` [0040] says "honours TLS when requested" but cites only tests that use raw framing. This should be listed under the live gap, or covered later by a loopback TLS test.
2. **GTK window code has never run.** `linux/interactive.py:151-245`. `run()` has not run anywhere: the Mac lacks `gi`, the tests replace `wayland` and `run` with mocks, and the NixOS gate does not open a window. The handler signatures look right to me for GTK 4 and PyGObject, but the window, input and close behaviour are unverified until the manual `--synthetic` run on Linux.
3. **The synthetic peer only checks itself.** `rust/tests/support/peer.rs`. The same change wrote it, and it acts as an in-memory server for the Rust code. It shows the pipeline works, not that it works with a real server. The docs say this accurately (README, `docs/capabilities.md` "synthetic only").
4. **Nit: keyboard layout default is undocumented.** `rust/src/wd/modules.rs:44`. When `KeyboardLayout` is missing or not hex, the code falls back to German (0x407) without saying so.
5. **Nit: DNS lookup has no timeout.** `interactive.rs:58-62`. Up to 4 addresses × 20 s connect timeout.
6. **Process note: earlier reviews are stale.** The earlier Codex and Claude reviews covered `db6bde9`. `d26395a` changes code, so it needs its own fresh verdicts: this one plus the required read-only Codex review for authentication and untrusted input. `R2.20` is still `active`, which is correct.

## Live gap (separate from this verdict)
Nothing has run against a real StoreFront and server. Untested end to end:
- the raw, CGP, TLS and SOCKS routes;
- the real server handshake, including the version 2 ticket and the deferred logon UI;
- real Thinwire traffic;
- any GTK or Wayland window, even the synthetic one;
- servers that require compression, H.264 or extra channels (the session will end).

A Linux synthetic GTK run is still needed, and live exit evidence for R2.20 is still needed before closing the item.
