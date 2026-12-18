RESULT: done
Commit e511508809b1c133e4a1d03595f0868b100482fe landed on JanHaan/swift-ica-client main. Q-62 preserves the original question and verbatim answer. D-86 and ROADMAP.md interpret the reply as counting earlier Mac gateway success. Live Linux direct, live Mac gateway and synthetic Mac regressions on both routes remain mandatory. Live Mac direct is optional on the farm when available.

EVIDENCE:
The exported question matched its supplied SHA-256. Fresh read-only Claude and Codex reviews passed. Individual `python3 scripts/item.py gate mac-acceptance` passed on tree 0b2646076bec076ec3507ca3005ae8e31fea1356. See `runs/gate-e511508809b1-1.log` and `git notes --ref=gate show e511508809b1` for document checks, 56 Python tests, Linux and Mac Rust checks, Swift build and Swift tests.

NOT DONE:
No new live tests, product changes or R2 completion claims. The regular Swift run skipped keychainRoundTrip and rustPlannerIntegration. The latter passed in the FILTERED platform check. The manager tracks hosted CI.

STATE:
The report, reviews, journal and gate log are in `.git/items/done/mac-acceptance/`. The item branch and worktree were removed. Safe to archive.

FRICTION:
None.

NEEDS MAINTAINER:
Nothing.
