**Verdict: PASS for publishing the offline candidate.** The scope is limited to publishing the candidate ref to JanHaan/swift-ica-client and running the synthetic NixOS gate. This is not a promotion or completion review. None of the findings below blocks that publication.

**What was reviewed**
- Candidate `653b375481f22e7b33863478aee4cac2f7561ae4` on branch `r2-20`, in `/Users/jan/src/ica-roadmap-public-r2-20`.
- `git merge-base` prints base `d8a219ff0d3843916fdab0b988807fc0617e5609`, which is the brief's base and `main`.
- I read all 30 files in `git diff main...653b375`: 3,935 lines added, 39 removed.
- Read-only throughout. I ran no tests and wrote nothing.

**What holds up**
- **Swift interop:** Rust uses the same byte vectors as Swift, from `Tests/ICAKitTests/Fixtures/direct-session.json`. That covers the CGP bind and channel open, key and click input, and the Thinwire init, fill and RLE bitmap. Both Rust (`cgp.rs` and `wd.rs` tests) and Swift `directSessionWireParity` check them. The credential layouts match Swift `WDPackets.swift:279-308`, including the odd 4-byte offset slots in version 1.
- **Untrusted input bounds:** Every buffer has a limit:
  - CGP packets: about 32 KB
  - WD frames: 16 KB; WD packets: 64 KB
  - each V3 channel: 65,534 bytes
  - Thinwire input: 8 MB + 128
  - cache: geometry checked; handles only within the live window
  - drawing: about 16 screens per socket read
  - commands: 64K per read, and at most 256 replies
  - WD output: 4,096 actions; virtual writes: 1,024 per read
  - RLE runs are checked against the space left in the bitmap
  - points must fit in i32; `copy` keeps the source inside the screen
  - stdin lines: 2 MB for the request, 64 bytes for the selection, 512 bytes per event; the UI reads 128-byte headers and exact frame sizes
  - name lookup: 20 s and at most 4 addresses
- **Negotiation:** Unsupported negotiation is refused and ends the session: compression power, any reducer other than V3, capability IDs 0x10/0x31, video profiles, duplicate WD modules, and a wrong INIT_CONNECT order.
- **Revised WD reset:**
  - Each reset bumps a generation number in both the helper and the UI. After a reset the session state, cipher and display start fresh, and readiness drops until a new image arrives.
  - Input is accepted only when the session is ready and its generation matches. Close is always accepted.
  - At most three resets are allowed. Renegotiation has 20 s, and the first image after negotiation has 90 s.
  - Bytes left over after a terminate inside a frame are rejected.
- **Authentication and secrets:**
  - TLS checks the planned host against system roots with rustls, including IP names.
  - A SOCKS5 server is accepted only if it asks for no authentication.
  - Errors and stderr never carry the ticket or password. The loopback test checks that `synthetic` stays out of stderr.
  - The README states plainly that Basic encryption is only obfuscation.
- **UI shutdown:**
  - The Wayland check runs before the helper starts.
  - Closing releases held keys, sends close and waits up to 5 s; the helper is killed if it does not exit.
  - Both worker threads are joined.
  - A network EOF without a protocol close counts as a failed session.
- **Tests and docs:**
  - The loopback tests use real sockets for raw TCP, CGP, TLS with SOCKS, and TLS with CGP. They reject an untrusted certificate and a wrong identity. On raw TCP they run a second handshake through to pixels and check that a key from before the reset is dropped.
  - The platform gate and its stub add the interactive and loopback test modules.
  - README, SPEC [0040], D-96 and capabilities agree with the code. ROADMAP marks the item blocked, with the reason given.

**Findings (all non-blocking)**
1. `rust/src/bin/pipe/interactive.rs:96-101`: the TLS handshake and SOCKS exchange have a 20 s limit per read but no overall deadline. A server that trickles bytes slowly could keep them going past 20 s.
2. `rust/src/bin/pipe/interactive.rs:166`: if the UI's stdin closes, the helper exits with an error without sending the CGP close or a TLS close_notify. The connection is just dropped.
3. `linux/interactive.py:185-241`: if `tick` ever raised an exception, PyGObject would remove the timer. The close button only sets a deadline that `tick` checks, so the window could then hang. This is theoretical; I found no path that raises today.
4. The UI half of the generation scheme (`linux/interactive.py:161, 185-205`) has no test. The README sentence at `README.md:258`, "exercise the GTK message and input code without opening a window", covers the `Pipes` and `Input` classes but not `run`/`tick`. The only Wayland result on a real compositor is the preliminary one on `d26395a`, which predates the reset and generation changes.
5. `scripts/rust-gate:56`: the Mac gate filters Swift tests to `rustPlannerIntegration|directPlannerIntegration`, so Swift `directSessionWireParity` runs only in a full `swift test`. The gate does run the Rust half of the shared vectors.
6. `rust/src/wd/modules.rs:44`: if the keyboard layout is missing or not hex, it defaults to German (0x407). This is documented, but ICA files often hold names such as `(User Profile)`. A finding from earlier rounds, still open.
7. Closing the window sends no WD-level logoff or disconnect, only CGP FINISH or a transport close. The README says so.

**Live gap (by design, not part of this verdict)**
No real VDA, StoreFront launch or network was used. None of the following has been run against real servers:
- strict server WD command sets, ACR or reconnect, compression and H.264, other drawing orders or channels;
- TLS against a real gateway or real certificate chains;
- non-German layouts;
- a real Linux application session with GTK on Wayland after the reset change.

The Swift side has wire parity only, not an interactive session. The item cannot be promoted or completed until the maintainer shows a real interactive application on the Linux workstation, as ROADMAP's blocking reason says.
