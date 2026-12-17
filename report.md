RESULT: done
R1.40 landed on main at 7152e33fdfe7. The offline GTK 4 Wayland picker and simulator live in `linux/`, separate from the planner.

EVIDENCE:
The manager ran `nix develop .#wayland -c python3 linux/shell.py` on isolated niri at 896a791. Space opened the window. Blue #184070 and amber #f8b030 matched. A letter, click and Escape produced KEY POINTER CLOSE after SELECT FRAME DRAW. Exit 0. Linux source and flake files were unchanged at promotion.

Claude Opus 5.5 passed the merged change. `python3 scripts/item.py gate R1.40` passed document checks, 56 Python tests, Rust checks on NixOS and macOS, Swift build and Swift runs of 998 and 95 tests. See `runs/gate-7152e33fdfe7-1.log` and pcob0363 `/home/jahaan/.local/state/r1-40-linux.2C0xzb7r/`.

NOT DONE:
No live account used. GTK wiring and trace output were verified in niri. Automated coverage checks ordering, cleanup and callback cancellation.

STATE:
`/Users/jan/src/ica-roadmap-public/.git/items/done/R1.40` retains the report, reviews and Mac gate log. Safe to archive.

FRICTION:
SR-24 records how remote worker requests can be missed when direct Paseo messaging fails.

NEEDS MAINTAINER:
nothing
