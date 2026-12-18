---

**PASS — limited offline candidate publication and synthetic NixOS gate only.**

Reviewed `git diff main...db6bde996c5f79d157e96c6526c68f3ec9567704` on `r2-20`. Verified HEAD and base `d8a219ff0d3843916fdab0b988807fc0617e5609`. No publication blocker identified for this scope.

**Findings to address before live acceptance**

- `rust/src/wd.rs:273–279`, `linux/interactive.py:179–182` — READY enables input before credential exchange and Thinwire initialization. The synthetic peer rejects early input at `rust/tests/support/peer.rs:96–104`. The integration test waits for a frame, masking this race.
- `rust/src/thinwire/bitmap.rs:133–135` — Rust rejects literal runs that exactly fill the remaining bitmap. Swift accepts those through its bounded fill implementation at `Sources/ICAKit/Thinwire/TWBitmap.swift:284–296,442–450`. Add a shared regression vector.
- `linux/direct.py:51–54` — Default argparse abbreviation permits `--c` to initiate connection despite SPEC `[0040]` requiring explicit `--connect`.

**Evidence and scope**

Static inspection covered Swift wire layouts, CGP, WD authentication, framing, bounded Thinwire decoding, TLS verification, GTK shutdown and synthetic evidence. Shared Swift vectors cover selected wire operations. The synthetic peer exercises ticket exchange and interactive updates. Documentation accurately identifies experimental coverage.

**Live gap**

R2.20 remains active. Published-application launch, typing, clicking, resulting display updates and clean disconnect on the Linux workstation remain unverified. No completion or promotion verdict.

**State**

Strictly read-only. No tests, writes, journal entries, commits, publication, live access or subagents. Findings returned for parent archival.

**Needs maintainer**

Nothing for this limited review.
