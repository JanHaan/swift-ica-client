**RESULT — partly done**

R2.20 passed its individual offline gate and remains **blocked pending a live Linux retry**. The reviewed candidate is `JanHaan/swift-ica-client` ref `refs/process/candidates/r2-20`, commit `3fe0812bb3b629344ec1cdd7c87988a3f0416a3f`, tree `5fa9dce813fa787fcdfa301c9f0850148799554c`.

Rust now clips terminal Thinwire RLE fills and copies to the bitmap edge like Swift. Literal, input, allocation and work limits remain enforced. The picker still plans by default. Mac behavior is unchanged.

**EVIDENCE**

- The maintainer’s `d01d107` retry reached Thinwire drawing over plain TCP/CGP with PDCRYPT1, CTXTW and WD V3. It failed before the first image with `excessive Thinwire run` at `0xA1`.
- Three synthetic cached bitmaps reproduced that diagnostic. Swift `directCachedRLEBoundaries` and Rust helper loopback `test_v3_cached_rle_first_image` now agree on pixels across V1 and V2.
- `python3 scripts/item.py gate R2.20` passed. See `runs/gate-3fe0812bb3b6-3.log` for document checks, Python discovery (75 tests, seven skipped), Mac and Linux platforms, Swift build and suites (1,002 and 95 tests).
- On pcob0363, `scripts/rust-gate linux` passed 40 Rust and 19 Python tests. Wayland repaint, focus, clean close and eight reset scenarios passed under `~/.local/state/stream-verify.5WoLkf6s/`.
- Fresh offline reviews passed in `reviews/claudereview9.md` and `reviews/codexreview9.md`.

**NOT DONE**

Live resolution remains unverified. Rust rejects run codes larger than the bitmap area. No agent live access, promotion or finish.

**STATE**

Clean `r2-20` worktree retained at `/Users/jan/src/ica-roadmap-public-r2-20`. State and report are in `/Users/jan/src/ica-roadmap-public/.git/items/R2.20`. Token free. Keep available for follow-up.

**FRICTION**

The old error combined literal and run overflow. Diagnostics now distinguish them.

**NEEDS MAINTAINER**

Run `nix develop .#wayland -c python3 linux/direct.py --connect`. Open a published app, type, click, verify both updates and disconnect. On failure, share only the `Direct session failure` line and whether `READY` appeared.
