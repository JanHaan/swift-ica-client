**Verdict: PASS.** Candidate `3fb491863e4528ab5ad867f1b41d5dd5db00f762` (branch `r2-20`, merge-base `d8a219ff0d3843916fdab0b988807fc0617e5609`, checked) is ready for limited publication as a candidate ref to JanHaan/swift-ica-client and for the synthetic NixOS gate only. It is not ready for promotion or completion.

I only read: diffs and source, no edits, no tests run, no journal entries, no subagents.

**Scope**
- In detail: `git diff 86c0a05..3fb4918`. Only `linux/interactive.py` (+25/−7) and `scripts/tests/test_interactive.py` (+35) changed.
- Rest of `main...3fb4918` (30 files): I relied on the earlier two-provider PASS of 86c0a05 (`reviews/claudereview5.md`, `reviews/codexreview5.md`). Nothing outside the GTK input layer moved, so the Swift interop, untrusted-input bounds, authentication and shutdown findings still apply unchanged.

**What the revision does**
- `Input.reset()` (`linux/interactive.py:58-64`) moves every key held at reset into `suppressed`, clears `keys` and `buttons`, and drops `ready`. A second reset keeps keys already suppressed (`update`, not replace).
- `key()` (`:66-83`):
  - A key-down while blank adds the key to `suppressed` and sends nothing.
  - A key-down for a suppressed key is dropped after ready too. This covers the observed case: GTK repeats a held D, with the same scan code, after the WD reset.
  - A release always clears suppression. It is sent only if the key is in `keys`, so the new desktop never gets an unpaired release.
  - The next real press is sent normally, and ordinary repeats then work.
- Focus loss: `release()` (`:96-102`) sends releases for keys in `keys` and clears `suppressed`, because the compositor may deliver the release to another window.
- The gesture `cancel` signal now calls `release_buttons()` (`:253`) instead of `release()`. A cancelled click no longer releases keyboard keys or clears suppression.
- `tick()` (`:214-216`) updates `generation` before calling `reset()`, and `reset()` sends nothing, so nothing goes out tagged with the wrong generation. `suppressed` holds only scan codes from a fixed table, so it stays small.

**Tests** (read, not run; the item journal records a filtered pass of 12 in `scripts.tests.test_interactive`)
- `test_held_keys_need_release_after_reset` (`scripts/tests/test_interactive.py:128-146`) covers D held across reset, A first pressed while blank, a repeated reset, 29 repeats of each key, release, then a fresh press with normal repeat.
- `test_release_while_blank_and_focus_recovery` (`:148-160`) covers release while blank and recovery after focus loss.
- `test_key_and_focus` gains `:164` (release of a key pressed before ready). This keeps the original assertions valid under the new rule and does not weaken them.

**Findings** (none blocking)
1. Nit, test gap: the focus-recovery test (`:153-157`) never sends a repeat of A between ready and `release()`, so it does not show A was suppressed before focus loss. The first test covers that path already.
2. Nit, test gap: nothing tests the `cancel → release_buttons` wiring or the `tick → reset` call (`:216`, `:253`). The unit tests don't load GTK, so only the synthetic Wayland gate exercises this wiring.
3. Limitation, by design: a modifier held across a reset (for example Shift) is also suppressed until released, so the new desktop doesn't see it held. This matches the manager's requirement and is safer than inventing a key-down.
4. Unverified assumption: clearing `suppressed` on focus loss is safe only if GTK4 on Wayland does not synthesise key-pressed or restart repeat for keys still held when focus returns. I believe that holds but haven't checked it here. If it doesn't, a held key could resume repeating after a focus round-trip. The synthetic Wayland check or live testing would show this.
5. Docs: `docs/capabilities.md:17-20` and D-96 describe the interactive input at a level this change doesn't affect, so no update is needed.

**Live gap (separate from the PASS):** there is still no live evidence, by design. Nothing here is exercised against a real ICA server or a real Wayland session: the GTK reset and repeat behaviour, the shutdown handling, and Swift-equivalent interop beyond the fixtures. The manager's re-run of the reset scenario on pcob0363 (the 29-repeat observation, `RESET-RESULT`), the synthetic `scripts/rust-gate linux` and the isolated Wayland `--synthetic` check still need to run on this commit before it can be considered for the gate.

**Report**
- Role: read-only reviewer
- Model and effort: Claude, Opus 5.5 (`claude-opus-5-5`), effort inherited from the session
- Subagents, retries, failures, null results: none
