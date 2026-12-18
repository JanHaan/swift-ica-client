---

**PASS — limited offline candidate publication and synthetic NixOS gate only.**

Reviewed `d01d1078ad11838ab7cf016e3130082323e4a98d` against `main` at `d8a219ff0d3843916fdab0b988807fc0617e5609`, including both requested incremental ranges. No blocking findings for this scope.

- **Authentication:** `rust/src/wd/modules.rs:322–333` and `rust/src/wd.rs:264–285` enforce legacy credential limits even after a V2 offer. Boundary regression coverage starts at `wd.rs:732`.
- **Peer closure:** `rust/src/bin/pipe/interactive.rs:154–157,265–286` tracks actual image delivery independently of resets. `scripts/tests/test_loopback.py:196–212` covers premature closure after reset.
- **Privacy:** `rust/src/bin/pipe/diagnostic.rs:26–65` confines diagnostics to static labels, error classes and optional command opcodes, with a 192-byte printable ASCII bound.
- **Interop and bounds:** Reviewed WD framing, credential layouts, resumed virtual writes, Thinwire decoding and shared Swift fixtures. No additional blocking discrepancy identified within the documented subset.
- **UI shutdown:** `linux/interactive.py:196–223,264–278` bounds disconnect waiting and terminates the helper to unblock workers.

**Evidence and scope:** Static, read-only review. No tests, writes, publication, live access or gate execution. No new friction identified.

**Live gap remains open.** `README.md:244–245` and `ROADMAP.md:259–270` accurately preserve the failed first-image attempt and blocked status. The previous plain TCP/CGP failure remains unexplained. Maintainer evidence of READY, visible application updates after typing and clicking, and clean disconnect is still required. No promotion or completion verdict.
