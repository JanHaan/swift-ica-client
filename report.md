RESULT: partly done

Promoted `1bcfc1900b4dae24a399d2684cb5d0b87e35fe63` to public `main`. ClipboardFileWaitTests now drive synthetic arrivals and errors from the wait callback, removing delayed global queue work and polling. Production code is unchanged.

EVIDENCE:

- Run 50066508330 logged three unexpected timeouts and a nil failure reason, consistent with delayed updates.
- FILTERED `swift test --filter ClipboardFileWaitTests` passed both tests in 0.023 seconds (`test.log`). Codex and Claude passed the change (`reviews/1.md`, `reviews/2.md`).
- `python3 scripts/item.py gate hosted-clipboard` passed document checks, 56 Python tests, Linux and Mac Rust checks, Swift build and 999 + 95 Swift tests (`runs/gate-1bcfc1900b4d-1.log`).

NOT DONE:

Hosted macOS verification is pending. [Attempt 3](https://github.com/JanHaan/swift-ica-client/actions/runs/50070945838/attempts/3) acquired a runner and Linux passed. The manager took over monitoring. The tests cover ready, partial, host failure and expired timeout outcomes. They do not measure cross-thread wake-up or deadline latency.

STATE:

Finished and safe to archive. Report, logs and `attempt3-at-handoff.json` are under `/Users/jan/src/ica-roadmap-public/.git/items/done/hosted-clipboard/`.

FRICTION:

GitHub cancelled attempts 1 and 2 before assigning a macOS arm64 runner. Both attempts’ annotations are saved. No rows filed.

NEEDS MAINTAINER:

Nothing.
