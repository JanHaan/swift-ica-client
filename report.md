RESULT: done

Promoted `64cae042ccea` to `main`. The hosted Swift build now compiles GDT word decoding and Thinwire RGB palette handling.

EVIDENCE:

- [Actions 50059934858](https://github.com/JanHaan/swift-ica-client/actions/runs/50059934858) passed `swift build` on `5f13b14` in 140.69 seconds. **Hosted `swift test` failed** compiling the existing DOS date assertion at `CDMTests.swift:232`.
- Local `swift test --filter 'wordsIgnoreIncompleteTailAndRespectPrefix|lineHasHeaderWordsTotalAndCappedHex|thinwireCachedRGBPalette'` passed all three tests (FILTERED).
- Claude and fresh Codex passed the merged commit. `python3 scripts/item.py gate hosted-swift` passed document checks, 53 Python tests, platform checks, Swift build and 1,093 Swift tests. See `reviews/3.md`, `reviews/4.md` and `runs/gate-64cae042ccea-1.log` in the archived state.
- NixOS `scripts/rust-gate linux` passed on pcob0363. Logs remain in `/home/jahaan/.local/state/hosted-swift-linux.WZflvquA/`.

NOT DONE:

The manager assigned the separate compiler failure to `hosted-tests`. The hosted suite remains unverified. [Main run 50062224384](https://github.com/JanHaan/swift-ica-client/actions/runs/50062224384) was pending at handoff.

STATE:

Archived at `/Users/jan/src/ica-roadmap-public/.git/items/done/hosted-swift/`. Worktree and branch removed. Agent may be archived.

FRICTION:

Per manager direction, the reviewed SR-34 draft remains unpublished at `/Users/jan/src/ica-roadmap-public/.git/hosted-swift-drafts/SR-34.patch`.

NEEDS MAINTAINER:

Nothing.
