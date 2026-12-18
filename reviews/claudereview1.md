**FAIL is not warranted. The verdict is PASS for publishing the offline candidate ref `db6bde996c5f79d157e96c6526c68f3ec9567704` to JanHaan/swift-ica-client and running the synthetic NixOS gate. It is not a pass for promotion or completion.** Nothing I found blocks that.

**Scope.** I read the whole `git diff main...db6bde9` (26 files, +3608/−32) and compared it with the Swift sources in `CGP.swift` and `WDPackets.swift`. I read `bitmap.rs` only through its bounds and error paths, not its pixel decoding. I ran no tests, no gate and no `check.py`, and wrote nothing. The worktree is clean at db6bde9, and its merge base with main is d8a219f.

## What holds up
- **Matches Swift:**
  - The CGP packet length encoding, bind and channel-open bytes, keepalive `03 05 08 00` / `04 05 08 02 n`, FINISH `04 03 00 00 00` / `04 04 00 00 00`, and the flag/reliability parsing all match `Sources/ICAKit/CGP.swift:185,303-395,625-642`.
  - Pointer scaling, including the edge snapping, matches `WDPackets.swift:246`. The button bits 0x02 / 0x08 / 0x20 match `WDPackets.swift:232-236`.
  - Both sides check the same fixture (`Tests/ICAKitTests/Fixtures/direct-session.json`), and `Package.swift:20` already bundles `Fixtures`.
- **Untrusted input is bounded:**
  - CGP packets stop at 32767 bytes.
  - WD reads are capped at 1 MiB, frames at 0x3fff, packets at 64 KiB, each V3 channel at 65534 bytes, and output at 4096 actions per read.
  - Thinwire holds at most 8 MiB pending, 8 MiB cache and 8 MiB per image. It also caps drawing at 16 screens' worth per read, commands at 65536, replies at 256 and timers at 256.
  - The helper's stdin is capped at 2 MiB for arguments and 512 bytes per event.
  - Indexing on untrusted data is guarded wherever I checked (`wd.rs` connect/terminate, `modules.rs:257-301`).
  - The panic hook stays silent, and error messages are fixed text.
- **Authentication:**
  - TLS checks the planned host against the system roots with rustls 0.23.49, which was already in `Cargo.lock`, so the NixOS fetch adds no new crates.
  - SOCKS happens only inside TLS (`launch.rs:165-218`) and only without authentication.
  - Encryption levels above Basic are refused (`modules.rs` parse). The README is honest that Basic is only obfuscation.
  - Version-2 tickets are used only when both the ticket and the server support it.
  - Nothing on stderr reveals the host, ticket or password.
- **UI shutdown:**
  - Python sends input only after READY, and releases held keys and buttons on focus loss and on close.
  - Closing waits 5 s for the helper's `closed` message, then kills the helper. The finally block kills the child and joins both threads.
  - The helper sends CGP FINISH and TLS close_notify.
- **Gate fit:**
  - `scripts/rust-gate:44-48` runs `cargo test`, which includes the new tests in the `direct` binary and in the library, then `test_direct` with `ICA_TEST_WEB`, which covers `test_interactive_wire`.
  - `test_interactive.py` needs no `gi`, so it runs on the Mac under unittest discover.
  - The web example behaves as before when given no argument, so Swift's `directPlannerIntegration` and its `.exercised` marker are unaffected.
- **Docs:**
  - `SPEC.md` [0040], D-96, the capabilities entry ("Interactive evidence is synthetic only") and the README section match the code.
  - ROADMAP keeps R2.20 `active`.

## Problems (none blocks publication)
1. **The launch ticket is spent before GTK is known to work. This is the most important one.** `linux/direct.py:28-30` sends the selection, so the helper connects and logs on straight away. Only then does `linux/interactive.py:137-143` import `gi` and check for a Wayland display. If either is missing, the one-time ticket is gone and the server may keep a disconnected session. Check GTK before sending `interactive: true` or the index.
2. **A clean close can be reported as a failure.**
   - `rust/src/bin/pipe/interactive.rs:88-89`: if `tls.flush()` fails after the `closed` message (for example, the server already reset the connection), the helper exits 1. Python then raises at `child.wait` and prints "Direct session failed".
   - `linux/interactive.py:224` with `:124`: if the server closes the session while the mouse is moving, the writer can hit a broken pipe and set `failed`, so the clean close counts as a failure.
3. **An orderly TCP or TLS end is treated as an error.** `interactive.rs:158` turns `Ok(0)` into `UnexpectedEof`, so a server that just closes the socket, without a WD TERMINATE or CGP FINISH, ends with "failed". That may be acceptable, but the README should say so.
4. **Two separate ICA-file parsers.** `launch.rs` chooses the route and `modules.rs:13-30` builds the logon, each from its own reading of the file. They could disagree on how sections take precedence. I found no exploit, but a malformed file could produce a route and credentials that don't belong together.
5. **The Swift comparison is partial.** Only the CGP bind/open bytes, one key, one click and one Thinwire init plus fill are shared vectors. The WD, UI, Thinwire-module and credential layouts are checked only against Rust's own expected offsets, not against `WDModules.swift`. That is fine while Mac behaviour stays unchanged. ROADMAP R2.20 requires both paths on equivalent inputs before Mac behaviour changes.
6. **Process gaps:**
   - Only filtered runs are on record in the journal. No gate pass exists for this tree yet; that is what the publication is for.
   - AGENTS requires a fresh read-only Codex review alongside this Claude review, because the change touches authentication and untrusted protocol input. That is still owed before promotion.

## The live gap (separate from this verdict)
- **R2.20's exit evidence is entirely missing:** on the Linux workstation, a user opens a published application, types, clicks, sees the screen update and disconnects cleanly, with the route, negotiated features and limitations recorded.
- **No real server has been contacted.** Real VDAs have never exercised CGP, TLS/SOCKS, WD negotiation, Thinwire or ticket logon. In particular, a real server may require compression, a reducer other than 0 or 3, other drawing orders or extra channels; all of these end the session.
- **The closing checklist is not done:** no `Done:` paragraph, the status is not `complete`, and the cross-provider review is not recorded.
- **The R2 gate can't be claimed** until the live Linux direct workflow succeeds.

Nothing needs the maintainer for this publication step. Finding 1 should be fixed before the first live attempt, because a failed GTK start would waste a real ticket.
