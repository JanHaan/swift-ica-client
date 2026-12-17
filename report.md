RESULT: done
R1.10 landed on public main at `3b7be8a58acd`. The gate requires clean Rust builds and tests on NixOS and macOS for the same tree, plus the Mac Swift suite.

EVIDENCE:
- Claude passed the final commit. See `reviews/3.md` and `git notes --ref=gate show 3b7be8a58acd`.
- `python3 scripts/item.py gate R1.10` passed on tree `bd9338685ef98588507d97f9030f63ea6432ec1b`. `runs/gate-3b7be8a58acd-2.log` records document checks, 52 script tests including missing and stale evidence controls, both Rust results, `swift build` and `swift test` with 995 and 95 tests.
- `scripts/rust-gate linux` exited 0 on pcob0363. Logs remain in `/home/jahaan/.local/state/icaviewer-r110/3b7be8a5-linux.hHIUg3R3/`.

NOT DONE:
[Hosted CI](https://github.com/JanHaan/swift-ica-client/actions/runs/50057639587) passed both Rust checks. Swift compilation failed at `GDTWire.swift:67` and `ThinwireEngine.swift:410`, matching the [base run](https://github.com/JanHaan/swift-ica-client/actions/runs/50052792501). Hosted Swift tests didn’t run. I flagged this post-promotion finding for the manager.

No live routes verified. The lab was powered off and five other paths remain unverified in `roadmap/inputs/routes-2026-12-17.md`. No VMs started. Linux records rely on trusted transfer without signatures.

STATE:
Mac logs, reviews and report remain under `/Users/jan/src/ica-roadmap-public/.git/items/done/R1.10/`. Branch and worktree removed. Safe to archive.

FRICTION:
- Product links broke fixture checks in `runs/gate-761366a7bfad-1.log`. Fixed. Review 3 flags possible template conflicts in `docs/process.md`.
- SR-4 covers finished reports disappearing from remote manager views. Fetch `refs/process/done/R1.10` directly.
- SR-5 covers automatic scratch publication. I briefly published the workstation hostname and public SSH key and removed that snapshot from the item ref. No credentials were involved.

NEEDS MAINTAINER:
Nothing.
