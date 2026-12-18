## Verdict: PASS for limited offline candidate publication

**Commit reviewed:** `86c0a05f8c55325406e579d7cb6a95048d18f8dc`, branch `r2-20`. Merge-base with the base you gave is `d8a219ff0d3843916fdab0b988807fc0617e5609`, as expected.

**Scope:** I read `git diff 653b375..HEAD` line by line. It touches `rust/src/bin/pipe/cgp.rs`, `rust/src/bin/pipe/interactive.rs` and `scripts/tests/test_loopback.py`. I checked it against Swift's `CGP.swift:389-394,556-559` and `ICASession.swift:1111-1122,1500`, and against the GTK client in `linux/interactive.py:121-260`. For the wider candidate (`main...86c0a05`, 30 files) I relied on the 653b375 reviews that both providers passed, and only checked that the new shutdown behaviour does not contradict the docs (`README.md`, `docs/capabilities.md`, `D-96.md`). Everything was read-only: I ran no tests, builds or writes, and made no journal entries.

This PASS covers only publishing the candidate ref to JanHaan/swift-ica-client and the synthetic NixOS gate. It does not cover promotion or completion.

### Shutdown revision: how it matches Swift
- **Server FINISH parsing** (`cgp.rs:150-165,181-187`): the flags byte is consumed before reading, so `p.first()` is the close type. That matches Swift's `readFlags` followed by `u8()` (closeType). The reason byte is ignored, as Swift ignores it on the wire.
- **Reply order** (`cgp.rs:104-109`): the client sends `04 04 00 <type> 00` (FINISH_RESPONSE) and then `04 03 00 <type> 00` (FINISH_REQUEST). That is the same as `ICASession.swift:1115-1119`, which echoes the close type with reason 0. A local close sends `04 03 00 00 00`, as Swift does at line 1500.
- **WD data before FINISH** (`cgp.rs:181-186`, `interactive.rs:200-215`): data that arrives before FINISH is returned first. WD processes it and its replies go out, then `Closed` is added and both finish packets are written. `pending.clear()` drops anything after FINISH, which is safe because the session is ending.
  - `cgp.rs:247-265` tests every split point and checks the data and the exact output bytes.
  - `test_loopback.py:156-162` sends a monitor request and FINISH in one write and checks that the WD reply comes before both finish packets.
- **Calling `session.receive(&[])` while finishing** (`interactive.rs:212`): this is safe. `wd.rs:115-128` only fails in phase New or Closed, and neither can happen here: `start()` has already run, and any earlier `Closed` has already returned.
- **TLS** (`interactive.rs:103-107`): the session result is now kept, and `close_notify` is sent on every path. The loopback test now sets `suppress_ragged_eofs=False` (`test_loopback.py:74`), so its final `recv(1)==b""` really proves a `close_notify` arrived on TLS-CGP.
- **Input EOF** (`interactive.rs:167-168`): before the session starts, EOF just closes; after it starts, EOF goes through `Action::Closed`, so CGP gets FINISH_REQUEST and TLS gets `close_notify`. The GTK client still sends `{"close":true}` (`linux/interactive.py:180`) and quits on `closed`, so its behaviour is unchanged.
- **Untrusted input bounds:** nothing new. Feeds are still capped by the 16 KiB read buffer, the 1 MiB WD chunk limit and the 4096-action output limit.
- **Authentication:** this revision does not touch it.

### Findings (none block publication)
1. **Bad input now ends the session with exit 0** (`rust/src/bin/pipe/mod.rs:8-14` with `interactive.rs:166-168`). `input()` returns `None` for EOF, but also for a read error, a line over 512 bytes, a line without a newline, or invalid JSON. Every one of these now produces `{"closed":true}` and exit 0, where before it produced an `Interrupted` error. A broken parent process therefore looks like a clean user close. The code comment says only "closed by its owner". Suggested fix: treat only EOF as a disconnect, or correct the comment and docs.
2. **WD init can be sent after the server's FINISH** (`interactive.rs:204-211`). If the CGP open response and a FINISH arrive in the same read, `started` is still false, so `session.start()` sends WD init data after the peer's FINISH and before FINISH_RESPONSE. Swift would not. This is a rare edge case.
3. **FINISH during bind/open is a failure, not a clean close** (`cgp.rs:181,188`). A FINISH before the Connected stage hits `_ => InvalidData` and exits nonzero, with no FINISH_RESPONSE. Swift answers a refusal in the resuming state (`ICASession.swift:1113-1116`). The direct path has no resume, so treating this as an error is defensible, but it should be listed as a limitation.
4. **Local close does not wait for the server's reply.** After a local FINISH_REQUEST the helper exits at once. Swift waits for FINISH_RESPONSE (`ICASession.swift:1122`). It works, but it is not the same as Swift.
5. **Coverage gap** (`test_loopback.py:170-174`). No CGP mode in the loopback test now sends an explicit `{"close":true}`. Plain CGP ends by server FINISH and TLS-CGP ends by stdin EOF, so explicit close is only exercised in the TCP and TLS modes.
6. **Docs:** nothing in the changed docs contradicts the new behaviour. `README.md` describes close-to-disconnect and network EOF in general terms, and still matches. Finding 1's behaviour is not documented.

### Live gap (stated separately)
None of this has been checked against a real Citrix server. Still missing:
- a real CGP FINISH, with its real close-type and reason values;
- a real TLS peer's handling of `close_notify`;
- a real server-initiated logoff or disconnect;
- the remaining limits carried over from the earlier reviews: strict WD commands, no ACR, unsupported V3 and graphics variants, the GDI subset, and per-read TLS/SOCKS timeouts.

Completion still needs the maintainer's live evidence, by design.
