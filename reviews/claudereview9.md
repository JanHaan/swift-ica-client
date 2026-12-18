**Verdict: PASS.** This covers only publishing the limited offline candidate ref `3fe0812` to JanHaan/swift-ica-client for the synthetic NixOS gate. It is not promotion and not completion. R2.20 stays blocked until a live Linux retry is accepted.

**Scope.** I checked that the worktree is clean, the branch is `r2-20` at `3fe0812bb3b6`, and the merge-base is `d8a219f`. I read the whole `d01d107..HEAD` diff. I compared it with the Rust decoder `rust/src/thinwire/bitmap.rs:147-260` and with Swift's `TWRLEDecoder` (`Sources/ICAKit/Thinwire/TWBitmap.swift:228-465`), `decodeObject` (`:67-80`) and `extendedCount` (`TWPrimitives.swift:205-211`). I made no changes and ran no tests or builds. I relied on the journal for the test results and checked one fixture by hand.

## Blocking findings
None.

## What I checked
- **Swift parity for the terminal run, the cause of the live 0xA1 failure.**
  - The old check at `bitmap.rs:211` (pre-fix) rejected any run with `run >= left - lit`. That covered a last fill or copy that runs past the bitmap end, which Swift clips at `TWBitmap.swift:444` and `:453`.
  - The new code clips only the implicit output, at `bitmap.rs:243`: `(run+1).min(n - out.len())`.
  - The break pixel after a non-explicit fill or copy is only emitted while pixels remain (`:246`), as in Swift `:446` and `:463`.
  - The break at `:240` after literals that end exactly at the boundary matches Swift: its fill returns at `pos >= count`, and the state change in its copy has no effect once decoding is over.
- **Hand-decoded fixture.** `terminalFill` is 0xA6, length 8, type 1, format 0x15, size 6×2 (36 bytes, above the 32-byte literal threshold). It has header 0x63 (explicit, 1 literal, extended run 11) and a BGR literal 0x112233. That gives 1 literal plus a 12-pixel run against 11 pixels left. The old code rejects this, the new code clips it, and the length bytes add up. The `rows` expectations in the Swift test (`DirectSessionTests.swift:43-71`) and the Python test (`test_loopback.py:196-228`) agree with it.
- **Bounds on untrusted input.**
  - Literals are checked against the remaining pixels (`:211`) before any literal bytes are read.
  - The encoded run is limited to the bitmap area (`:217`), so `run + 1` cannot overflow.
  - Every loop pass reads at least one header byte and pushes at least one pixel or exits, so a pass cannot run with no progress.
  - Memory is charged (`canvas.charge(n)`, `:90`) before `with_capacity(n)`, and dimensions are checked against WIDTH and HEIGHT (`:8-16`).
  - Truncated input fails through `Reader::take`, and extra bytes fail at `:124`.
  - Escape operands are read literal first, then run, in both decoders (`:160-176` and Swift `:301-322`). Rust's `extended` matches Swift's `extendedCount`.
- **Diagnostics.** The old message is split into "excessive Thinwire literals" and "excessive Thinwire run code". `failed_opcode` still reports 0xA1 (`thinwire.rs:400`, and the test at `:908`). No code or test refers to the old string any more, so the next live report will show which check failed.
- **V1/V2.** Not changed by this diff. Previous `prev`/`cur` handling after V2 literals (`:222-227`) matches Swift `:369-370`, and the delta start pixel `out.last()` matches Swift `pos > 0 ? last : 0`.
- **README** (`README.md:244-247`). Says only that the synthetic tests match Swift for the terminal run and that live display and input are unverified. It does not overclaim.

## Nonblocking limits: Rust stricter than Swift, with live risk
In each case below Swift accepts the input and Rust ends the session.
1. **Extra bytes after the last pixel** (`bitmap.rs:124-126`, "trailing bitmap bytes"). Swift's `decodeObject` (`TWBitmap.swift:67-80`) never checks `remaining`, so it silently ignores bytes after a full bitmap. This is the most likely next live failure if the server pads cache objects or encodes further after the bitmap is full. It was already there before this diff, but this diff now tests it as an error (`thinwire.rs:901`).
2. **Run code larger than the bitmap area** (`bitmap.rs:217`). Swift clips any run (`:444` and `:453`). An encoder that overshoots by more than the bitmap's area, for example with tiny bitmaps or a padded stride, would be rejected by Rust.
3. **Literals past the end** (`bitmap.rs:211`). Swift clamps alternating literals (`:328`), and for explicit V1/V2 literals it reads the bytes and drops the pixels (`:255`, `:337` and `:355`).
4. **Unsupported formats.** Packed RLE for 1, 4 and 8 bpp (0x11, 0x12, 0x13, 0x21–0x23) and JPEG (0x3x) are rejected by `dimensions` (`:12`). README documents this, and it would show up as a different error from the one in the live report.
5. **Hidden state differences.** After the final pixel, Rust skips the swap that Swift's copy does on the last copy (`:247` vs Swift `:459-462`). Swift can also emit one pixel past the end in alternating literals. Neither changes output, because the decoder's state is thrown away.

## Not done or not run
I ran no Swift, Rust or Python tests and no build. Only `terminalFill` was decoded by hand; `terminalCopy` and `terminalBreak` were not. Nobody knows what the live server actually sends, so there is still no proof that this fixes the live failure: the old check matching the reported message is a strong hint, not evidence.

## For the maintainer
- Publishing is allowed for the synthetic NixOS gate only; promotion still needs live acceptance.
- If the live retry fails again, the sharpened messages will tell whether it is limit 1, 2 or 3. You may want to decide ahead of time whether Rust should match Swift's tolerance for extra bytes (limit 1); that is a policy call I have not made.
