RESULT: partly done
  Promoted d1a3c6f7589d to main. CDMTests.swift now computes expected DOS date and time as UInt16 constants before #expect. All assertions remain intact. No production changes.

EVIDENCE:
  Fresh Claude and Codex reviews passed for publication. swift test --filter cdmDosTime passed (FILTERED, 1 test).
  python3 scripts/item.py gate hosted-tests passed on tree 3ef719b256395de3ad04a3d30a871fe15fc3ba90. check.py, 56 Python tests, NixOS and Mac Rust checks, swift build and 1,093 Swift tests passed. See runs/gate-d1a3c6f7589d-1.log.

NOT DONE:
  [Actions run 50063749016](https://github.com/JanHaan/swift-ica-client/actions/runs/50063749016) passed hosted Linux. macOS job 154341295525 was queued at handoff. The manager took over verification for history repair.

STATE:
  Removed the hosted-tests branch and worktree. Report, reviews and logs are under /Users/jan/src/ica-roadmap-public/.git/items/done/hosted-tests. This session can be archived.

FRICTION:
  The first detached build left no result. Restarting in a new session worked. Bracing the SHA fixed zsh refspec expansion. No rows filed.

NEEDS MAINTAINER:
  Nothing.
