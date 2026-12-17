RESULT: done
R1.20 landed on public main at `56d5cc6cf647`. The Rust launch planner and unchanged Swift planner agree on 30 synthetic cases in `rust/tests/launch.txt`.

EVIDENCE:
- FILTERED `cargo test --locked --manifest-path rust/Cargo.toml --test launch` and `swift test --filter sharedLaunchRouting` passed. Both rejected a deliberately changed route for `plain` and passed after restoration.
- Fresh Codex and Claude reviews passed. See `reviews/6.md` and `reviews/7.md`.
- `scripts/rust-gate linux` passed on pcob0363. Logs remain in `/home/jahaan/.local/state/r1-20-nixos.0DSXlzAy/`.
- `python3 scripts/item.py gate R1.20` passed on tree `c833281d63198af6a9356bb05a76becbb0e1a853`. See `runs/gate-56d5cc6cf647-1.log` for document checks, 53 script tests, both Rust results, Swift build and 996 plus 95 Swift tests. Verified remote main and the gate note.

NOT DONE:
No live connections, app integration or hosted CI verification. Rust uses locked Unicode segmentation to match Swift character boundaries. Unicode versions may differ on newly assigned characters.

STATE:
Report, reviews and Mac log remain in `/Users/jan/src/ica-roadmap-public/.git/items/done/R1.20/`. Branch and worktree removed. Safe to archive.

FRICTION:
The first NixOS fetch failed because the gate cleared the required proxy. Fixed and tested by preserving `https_proxy` only for the locked fetch and suppressing proxy diagnostics. No new rows.

NEEDS MAINTAINER:
Nothing.
