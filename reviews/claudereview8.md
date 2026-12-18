**Verdict: PASS** for publishing the offline candidate `d01d1078ad11838ab7cf016e3130082323e4a98d` as a limited candidate ref to JanHaan/swift-ica-client, for the synthetic NixOS gate only. This does not approve promotion or completion.

**What I checked.** Branch `r2-20`, HEAD `d01d107…`, merge-base `d8a219ff…`. I read the diffs `0d72cbc..HEAD` in full and `3fb4918..HEAD` across WD, wire, Thinwire, bitmap, CGP, the diagnostic module, the interactive helper, the Swift test and fixture, and the docs. I compared the Rust against the Swift sources `WDPackets.swift`, `WDV3Framing.swift` and `WinstationDriver.swift:300-313`. I did not build or run any tests, as instructed. The only command with a pass/fail result was `git diff --check main...d01d107`, which was clean.

**0d72cbc..HEAD: both addressed findings are correct**
- **V1 fallback limits** (`rust/src/wd/modules.rs:322-332`, `rust/src/wd.rs:265-269`): `legacy_allowed` is true when the server offered capability 9 or all three fields fit the 20/17/14 limits. A V1 request (`01 01`) after a V2 offer is now refused when the fields are too long, instead of sending them past the limits. The test `wd.rs:731-753` covers each field at its limit and one past it. Without a V2 offer, the earlier refusal at negotiation is unchanged.
- **Peer close after a reset** (`rust/src/bin/pipe/interactive.rs:154,266,286`): `delivered_image` replaces the old `!ready && generation == 0` test, which wrongly counted a close after a reset as success. Frames only come from the receive loop, so updating the flag only there is enough. A close before any image, including after a reset, now exits with the fixed reason "peer closed before first image" (`test_loopback.py:196-209`). A close after an image counts as a clean close.

**3fb4918..HEAD**
- **Private, fixed error lines** (`diagnostic.rs`, `pipe/mod.rs`): every label is a static string. The line is limited to 192 printable ASCII bytes, falling back to a fixed text otherwise. No I/O error text, packet body, address or launch field is ever formatted. A socket EOF (`interactive.rs:211`) now reports `layer=socket-read reason=peer-eof` with phase and progress, instead of the generic `Transport` error from the live attempt. `D-97` matches the code.
- **Opcodes**: an opcode is reported only at a command boundary (WD packet type, V3 command, CGP command, Thinwire op). It is cleared on reset, on a successful start and for stream-limit errors.
- **WD compatibility with Swift**:
  - Matches Swift: `0x43` is read with a 16-bit length (Swift table entry L16) and routed as a virtual write. Key and seed are non-zero, as in Swift. Unrelated `0x44` commands are skipped, as Swift does. The reset check now rejects trailing bytes before acting on the reset (`wd.rs:253-255`).
- **Thinwire compatibility with Swift**: cached region `0x95` is capped at 256 clips and charged to the drawing budget. Pattern brush `0x97` uses its first pixel as a solid colour, like Swift, and rejects unknown flags. Palette change `0x9b` and the 1/4/8-bit indexed formats are bounds-checked: palette index is checked, rows use `take()`, and trailing bytes are rejected. `complete()` turns "need more data" inside a delimited object into a terminal error. Drawing with several clips charges per clip. Copy uses the screen as its outer bound and then applies each clip.
- **Docs** (`README.md:242-253`, `SPEC.md:36-42`, `docs/capabilities.md:20-23`): they claim only that WD connection was reached live and that display and input have synthetic evidence. There are no unsupported live claims.

**Findings (all nits, none blocking)**
1. `wd.rs:265-269` vs `WinstationDriver.swift:310-312`: Swift cuts long V1 fields short; Rust refuses them. This is a deliberate fail-closed difference, noted in a code comment but not in a decision. A live server asking for V1 with long credentials will fail with a clear reason.
2. `wire.rs:158-163`: Rust rejects V3 DEFINE with zero arguments and ASSIGN with fewer than two, which Swift silently ignores. It is stricter, bounded and reported with the V3 opcode.
3. `interactive.rs:266-283`: a peer close during renegotiation after an image was delivered exits 0 as a clean close. Acceptable, but it would hide a failed renegotiation.

**Live gap (separate from this PASS)**: nothing on this branch shows why the maintainer's `--connect` failed (plain TCP CGP, WD connected, no `READY`). HEAD only makes the next failure diagnosable. Completion still needs a live run that delivers a first image, or a shared diagnostic line pointing to the cause. Live input and display remain unverified.

**Not done**: no `swift build`/`swift test`, `cargo test`, Python tests or `check.py` by me. I relied on the gate and the journal's results for those.
