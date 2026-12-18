---

**RESULT — PASS for offline candidate publication only.** No blocking findings in `d01d107..3fe0812`. Publishing the candidate ref to `JanHaan/swift-ica-client` for the synthetic NixOS gate is reasonable.

**EVIDENCE**

- `rust/src/thinwire/bitmap.rs:195–259` bounds literals and encoded runs before expansion, clips terminal fills and copies to remaining pixels, and preserves break-pixel behavior. This matches the relevant Swift behavior in `Sources/ICAKit/Thinwire/TWBitmap.swift:277–297,442–465`.
- `rust/src/thinwire/bitmap.rs:89–125` retains dimension checks, work accounting and exact payload consumption.
- `Tests/ICAKitTests/DirectSessionTests.swift:43–72` and `scripts/tests/test_loopback.py:196–228` exercise shared synthetic `0xA1` vectors covering V1 fill, V2 copy and RGB555 break pixels.
- `rust/src/thinwire.rs:890–910` checks malformed input rejection and opcode attribution. Diagnostic propagation remains intact at `rust/src/wd.rs:294–299` and `rust/src/bin/pipe/interactive.rs:249–260`.

**NONBLOCKING LIMITS**

Rust still rejects encoded run counts exceeding the entire bitmap (`bitmap.rs:217–219`), whereas Swift clips them. The previous live diagnostic cannot establish which count caused rejection. The synthetic cases therefore do not establish that the live failure is resolved. An end-to-end malformed V3 cached-bitmap diagnostic assertion would strengthen coverage.

**NOT DONE** — Static review only. No tests, modifications, journal, network, live use or publication.

**STATE** — Verified dedicated worktree, branch `r2-20`, HEAD `3fe0812bb3b629344ec1cdd7c87988a3f0416a3f` and requested merge base.

**FRICTION** — None.

**NEEDS MAINTAINER** — Live display and input acceptance remain outstanding. R2.20 stays blocked. No promotion or completion approval.
