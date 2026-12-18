**RESULT — partly done**

R2.20 passed its individual offline gate and remains **blocked pending a live Linux retry**. JanHaan/swift-ica-client has reviewed candidate `refs/process/candidates/r2-20` at `d01d1078ad11838ab7cf016e3130082323e4a98d`, tree `a46afd8f36f6703f5658eae1a592225ecdf30ef2`.

The picker still plans by default. `--connect` now handles resumed WD writes, additional CGP keepalives, cached clipping and indexed Thinwire graphics. Bounded diagnostics distinguish peer closure, I/O, timeout and unsupported commands without session data. Mac behavior is unchanged.

**EVIDENCE**

- `python3 scripts/item.py gate R2.20` passed. See `runs/gate-d01d1078ad11-2.log` for document checks, Python discovery (74 tests, six skipped), Mac and Linux platforms, Swift build and both Swift suites (1,001 and 95 tests), including shared wire parity.
- On pcob0363, `scripts/rust-gate linux` passed 39 Rust and 18 Python tests. The manager verified synthetic Wayland repaint after typing and clicking, focus, clean exit, eight reset scenarios and four loopback tests under `~/.local/state/stream-verify.OBtHmmt3/`.
- Fresh offline reviews passed in `reviews/claudereview8.md` and `reviews/codexreview8.md`.

**NOT DONE**

On `3fb4918`, the maintainer reached WD over plain TCP/CGP with PDCRYPT1 and CTXTW, then failed within seconds without reported READY. Cause unknown. No agent live access, promotion or finish. Compression, video and reconnect remain unsupported.

**STATE**

Clean `r2-20` worktree retained at `/Users/jan/src/ica-roadmap-public-r2-20`. State and report are in `/Users/jan/src/ica-roadmap-public/.git/items/R2.20`. Token free. Keep available for follow-up.

**FRICTION**

Fixed misleading store Transport errors. Shared journal permissions remain covered by SR-3.

**NEEDS MAINTAINER**

Run `nix develop .#wayland -c python3 linux/direct.py --connect`. Open a published app, type, click, verify both updates and disconnect. If it fails, share only the `Direct session failure` line and whether `READY` appeared.
