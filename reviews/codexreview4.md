---

**PASS — limited offline candidate publication and synthetic NixOS gate only.**

Commit `653b375481f22e7b33863478aee4cac2f7561ae4`  
Base `d8a219ff0d3843916fdab0b988807fc0617e5609`

Reviewed all 30 changed files against main, including Swift interoperability, authentication, input bounds, GTK shutdown, fixtures, gate and documentation. No blocking finding for the requested scope.

- `rust/src/wd.rs:86–114,196–204` correctly acknowledges reset under the old cipher and clears negotiation and display state. Generation filtering in `rust/src/bin/pipe/interactive.rs:139–163` prevents stale input.
- `scripts/tests/test_loopback.py:81–168` covers certificate rejection, four socket routes, reset and disconnect. `scripts/rust-gate:48` includes the new synthetic suites.
- **Nonblocking interoperability finding:** `rust/src/bin/pipe/cgp.rs:160–170` discards preceding accumulated data when FINISH arrives in the same read and always responds with close type zero. Swift preserves ordered events and echoes the close type (`Sources/ICAKit/WD/ICASession.swift:1111–1120`). This remains a limitation for real-server shutdown.

**Live gap:** `ROADMAP.md:259–270` correctly keeps R2.20 blocked. Real Linux application launch, typing, clicking, resulting screen updates and clean disconnect remain unverified. No promotion or completion endorsement.

Read-only static review. No tests, writes, publication or live access performed.
