---

**PASS — offline candidate publication and synthetic NixOS gate only.**

**Commit** `12d6f7908e7a388519274cbf0a61dc2d8f04ffe1` on `r2-20`, verified against base `d8a219ff0d3843916fdab0b988807fc0617e5609`.

**Evidence** — Read-only review of the complete 30-file `git diff main...12d6f7908e7a388519274cbf0a61dc2d8f04ffe1` and corresponding Swift implementations. No publication blocker identified.

- `rust/src/wd.rs:88–114,593–621` acknowledges reset using the old cipher, clears negotiated state and bounds renegotiation. This agrees with Swift’s reset behavior.
- `rust/src/wd/modules.rs:57–85` matches Swift credential layouts. `rust/src/bin/pipe/interactive.rs:83–108` validates TLS identity and roots. Protocol and rendering paths impose explicit input, cache and drawing limits.
- `scripts/tests/test_loopback.py:81–160` covers four socket routes, certificate rejection, input, reset and shutdown. `scripts/rust-gate:48` includes these tests on both workers.
- **Nonblocking finding** — `linux/interactive.py:109–116,192–202` clears displayed state on reset, but queued input lacks a session generation. Rapid renegotiation could forward stale events once readiness returns (`rust/src/bin/pipe/interactive.rs:152–156`). Address before claiming reset-safe live interaction.

**Live gap** — `ROADMAP.md:261–270` correctly remains blocked. Real application launch, typing, clicking, resulting screen updates and clean disconnect remain unverified.

**State** — No tests, writes, journal entries, publication or promotion performed. Parent may archive this verdict for the specified commit and limited scope. No additional process friction.

**Needs maintainer** — Live Linux exit evidence before completion or promotion.
