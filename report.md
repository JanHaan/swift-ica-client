**RESULT — partly done**

R2.20 passed its offline gate and remains **blocked on the maintainer’s Linux demonstration**. The reviewed candidate is `refs/process/candidates/r2-20` in JanHaan/swift-ica-client, commit `3fb491863e4528ab5ad867f1b41d5dd5db00f762`, tree `be45dad222e03e5e5623421ab5585d3c41e4764e`.

The picker still plans by default. `--connect` opens a 1024 × 768 Wayland session with GDI Thinwire, keyboard, mouse and disconnect. Native Mac behavior is unchanged.

**EVIDENCE**

- `python3 scripts/item.py gate R2.20` passed. See `runs/gate-3fb491863e45-1.log` for document checks, Python discovery (72 tests, 4 skipped), Mac and NixOS platform passes, Swift build and both Swift suites (1,001 and 95 tests).
- Synthetic loopback covered raw TCP, CGP, TLS with SOCKS and TLS with CGP. Swift and Rust shared wire vectors passed.
- The manager verified Wayland repaint, focus, clean exit and eight reset scenarios with zero stale held-key events. Evidence is on pcob0363 under `~/.local/state/stream-verify.WNm5B90u/`.
- Fresh offline reviews passed. See `reviews/claudereview6.md` and `reviews/codexreview6.md`.

**NOT DONE**

No live session, promotion, finish or phase claim. Compression, video and reconnect remain unsupported. Local CGP close flushes FINISH without waiting for acknowledgement.

**STATE**

The clean `r2-20` worktree remains at `/Users/jan/src/ica-roadmap-public-r2-20`. State and report are in `/Users/jan/src/ica-roadmap-public/.git/items/R2.20`. The promotion token is free.

**FRICTION**

Shared journal permissions required explicit access for streams, already covered by SR-3.

**NEEDS MAINTAINER**

Run `nix develop .#wayland -c python3 linux/direct.py --connect` on the prepared workstation. Open a published app, type, click, verify both screen updates and close. Record only the route, negotiated features, limitations and outcome.
