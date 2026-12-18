**Verdict: PASS for limited offline candidate publication** of `12d6f7908e7a388519274cbf0a61dc2d8f04ffe1` (branch r2-20, base `d8a219ff0d3843916fdab0b988807fc0617e5609`): pushing the candidate ref to JanHaan/swift-ica-client and running the synthetic NixOS gate only. This is not approval to promote or complete the item.

I reviewed the whole `git diff main...12d6f79`: 30 files, +3914/−39. I only read code and diffs. I ran no tests, `check.py` or builds, and wrote nothing.

## What holds
- **Swift interop:** the Rust side reproduces the Swift wire formats.
  - CGP bind/open, key and click bytes, Thinwire init/fill and the RLE literal decode all match Swift through the shared fixture. `cgp.rs:189-228`, `wd.rs:430-443` and `DirectSessionTests.swift` check this.
  - The odd `[lo,0,hi,0]` offset layout of the V1 credential reply (`modules.rs:75-83`) matches Swift `WDPackets.swift:283-289`.
  - The V3 expander's channel mapping (0x3F → stream; 0x3D and 9 → virtual channel 9) matches `WDV3Framing.swift:118-127`.
- **Untrusted input bounds:**
  - **WD:** reads over 1 MiB rejected, at most 4096 actions and 1024 virtual writes per read, frames capped at 0x3fff, V3 writes at 65534 bytes.
  - **Thinwire:** 8 MiB input limit, a pixel budget per read, i32 point checks, overrun checks on runs and cache, and after any error the stream stays closed.
  - **CGP:** keeps at most one incomplete packet (≤32 KiB).
  - **SOCKS:** reply size bounded.
  - **JSON lines:** 512 bytes per input event, 2 MiB for the opening request (Rust `input()`), 8 MiB for the name list (Python). A frame must be exactly 3 MiB.
- **Authentication and TLS:**
  - rustls checks the planned host against native roots. Tests inject trust only through `SSL_CERT_FILE`, with no special test path in the product.
  - A failed route never falls back to another one. RC5 encryption is refused.
  - SOCKS is unauthenticated only, so proxy credentials are never sent.
  - stderr carries only fixed strings, and a test asserts the ticket does not appear (`test_loopback.py:89`). The ticket stays in the helper, as D-96 says.
- **Revised WD reset:**
  - Limited to 3 resets (`wd.rs:95`). Each reset is acknowledged with the old cipher, then the driver goes back to the unframed handshake.
  - `Reset` clears readiness and input. The deadlines are 20 s to renegotiate and 90 s for the first image (`interactive.rs:143,205-210`). Python blanks the window and clears its key and button state (`interactive.py:192-198`).
  - This closes the earlier "UI stays ready / timeout lost" gap.
- **UI shutdown:** closing the window releases held keys and buttons, sends close, and waits at most 5 s before killing the helper. The worker threads join without hanging. The GTK check now runs before the resource is selected.
- **Evidence and docs:**
  - SPEC [0040]'s citations name tests that exist.
  - README, capabilities and D-96 match the code: German default layout, 3 resets / 20 s / 90 s, zero-power V3, SOCKS without authentication.
  - ROADMAP shows R2.20 as `blocked`, waiting for live evidence.
  - `Cargo.lock` only adds rustls and rustls-native-certs, which were already locked.
  - `rust-gate` and `test_platform_gate.py` agree on the new test modules.

## Non-blocking findings
1. `rust/src/wd.rs:206-215,228` — **live risk.** The Rust driver is stricter than Swift:
   - Any 0x44 other than the expected credential request ends the session.
   - An ACR 0x41 query gets no answer. Swift replies (`WinstationDriver.swift:336-345`).
   - A real server could therefore stall or end the session. The README only says "no reconnect".
2. `rust/src/wd/wire.rs:110-138` — **live risk.** In V3, the client sends every packet on channel 63 with its full WD header, including the Thinwire 0x3a replies. Swift's `WDV3Reducer.segment` puts virtual-channel writes on their own channel. The decoder's design suggests this is valid, but no real server has confirmed it.
3. `rust/src/thinwire.rs:128-146` — **nit.** `Cache::get` masks the handle with the slot count. A purged or out-of-window handle can therefore match a live object instead of being refused, as the comment says it should be. The worst case is wrong pixels, not memory unsafety.
4. `wd.rs:161-166` vs `WinstationDriver.swift:223-230` — **nit.** After a TERMINATE 0 during the handshake, Rust keeps parsing the remaining bytes as handshake; Swift drops them. The Rust behaviour looks more sensible, but it is unverified.
5. **Test gap.** The loopback test (`test_loopback.py:150-154`) stops at the reset acknowledgement.
   - A second handshake through to Ready and a new frame after a reset is only shown by an action count (`wd.rs:607-610`).
   - The 20 s and 90 s deadlines have no test.
6. `interactive.py:173-181` and `interactive.rs:51-112` — **UX nit.** If the user closes the window during DNS, TCP or TLS setup, the helper is not yet reading its input. The UI waits 5 s, kills it, and prints "Direct session failed".
7. `scripts/rust-gate:54` — **gate scope.** `directSessionWireParity` is in no gate filter and does not run on NixOS. Swift parity for this candidate rests only on the item session's own local run.
8. **Process.** AGENTS asks for a fresh read-only Codex review alongside this one, because the change touches authentication and untrusted protocol input. The Codex reviews in the journal cover earlier commits, not `12d6f79`.

## Live gap (expected, still open)
No real VDA, Windows logon, network or GTK/Wayland window has been used. Still unproven against a real server:
- deferred logon
- V3, Thinwire and ACR behaviour
- resets
- German keyboard default
- TLS through real roots or a proxy
- interactive use of a real application on the Linux workstation

R2.20 has to stay blocked until the maintainer provides that live evidence.

**For item state:** reviews: `12d6f7908e7a388519274cbf0a61dc2d8f04ffe1` — Claude Opus 5.5, read-only — PASS for offline candidate publication and synthetic NixOS gate only. No promotion or completion review. Findings 1–8 are non-blocking. Live evidence is still missing.
