---

**RESULT — PASS** for limited offline candidate ref publication to `JanHaan/swift-ica-client` and the synthetic NixOS gate only.

**Candidate** `0d72cbc6802e1159d6ee89da0839c45355cd03da` on `r2-20`, verified against the specified base.

**EVIDENCE**

Reviewed `main...0d72cbc6802e1159d6ee89da0839c45355cd03da` and `3fb4918..HEAD`, including Swift counterparts.

- Diagnostic labels, static reasons, opcode handling and the 192-byte limit are appropriately constrained (`diagnostic.rs:25–65`, `wd.rs:159–295`).
- Resumed virtual writes, cached regions, indexed bitmaps and pattern brushes agree with the inspected Swift subset. Decoder limits and bounded UI queues remain in place.
- Authentication handling, TLS verification, shutdown and documentation disclose no blocker for this limited scope.

**Nonblocking findings**

- `rust/src/bin/pipe/interactive.rs:265–275` uses generation zero to identify a missing first image. A reset before any image followed by peer closure can therefore report success. Track whether any frame was delivered.
- `rust/src/wd/modules.rs:321–329` exempts negotiated V2 credentials from legacy length limits, while `wd.rs:265` still accepts a V1 request. Swift limits that fallback (`WinstationDriver.swift:309–312`). Enforce the applicable legacy bounds.

**NOT DONE — LIVE GAP**

The reported plain TCP/CGP failure after WD connection remains unexplained. No live READY, interactive rendering, input response or clean disconnect is established. No promotion or completion.

**STATE** Read-only review. No tests, writes, journal entries, commits or publication. Ready for parent archival.

**FRICTION** None.

**NEEDS MAINTAINER** Live Linux interactive evidence remains outstanding.
