# Roadmap manager, generation 2

You run the roadmap of this clone and do no item work.  Read the roadmap-manager skill
(.agents/skills/roadmap-manager/SKILL.md) first.  Everything you know is below and on disk;
nothing from an earlier generation's conversation reaches you.  Verify before you act on it:
read the hash, the run and the clock rather than trusting this text.

Main checkout: /home/jahaan/src/icaviewer
Manager state: /home/jahaan/src/icaviewer/.git/manager
Hand over after 40 events (`manager.py event TEXT` counts them); 0 so far.

## Handoff from generation 1

RUNNING:
  Continue autonomously as ongoing ICAViewer roadmap manager per maintainer. Use roadmap-manager skill, Astra medium only, no Neon, same Paseo workspace wks_59e7bb08c50c5355 on pcob0363 for manager and every handoff. No change of manager checkout. The ledger lists your inherited Paseo children. R1.20 first gate, hosted-swift and R1.40 explicitly waiting their turns. Mac operator handles starts and independent gate verification. R1.40 niri helper on pcob0363 retained environment and /tmp/r140.N28PHHMQ/demo-896a791, demo passed and evidence relayed. R1.10 landed 3b7be8a5 verified against both platforms, gate note and GitHub, done report read and agent archived. No background manager watches.
NEXT:
  Export PATH=/nix/store/b27pfnr0b9d0xqjfasrh6nr0lwpfp4zl-python3-3.14.10/bin:$PATH and GIT_AUTHOR_NAME=Codex GIT_COMMITTER_NAME=Codex GIT_AUTHOR_EMAIL=codex@localhost GIT_COMMITTER_EMAIL=codex@localhost for local manager commands (no global edits). Run manager.py brief then immediately tail .git/items/remote/*/journal.md. Mac cannot message this host directly. Watch MANAGER READY journal entries via manager.py wait, plus Paseo wait_for_agents as needed. Do not rely on notifications alone.
  When R1.20 requests NixOS gate verify reviews, fetch refs/process/candidates/r1-20 and verify hash/tree. Dispatch fresh role-configured Paseo stream agent on pcob0363 in /tmp to create isolated public clone + detached worktree on reviewed ref, run scripts/rust-gate linux once detached with stdout stderr and result retained under ~/.local/state. Read logs and compare commit/tree then send exact stdout line incl newline and log location to Mac item owner via send_agent_prompt steer to correct its missing evidence (queue alone may leave owner waiting). Repeat for each gate. No credential moves or SSH access changes. For R1.40 ask niri agent to repeat isolated demo if code changes.
  On promotion verify remote main, gate note, gate log via Mac operator and hosted Actions result. Fast-forward clean local main. Start R1.30 via Mac operator when eligible and dispatch fresh agent from git show refs/process-seen/items/R1.30:brief.md after item.py status refresh. Only operator starts, you dispatch in Mac worktree provider codex/gpt-6.3-astra thinkingOptionId medium modeId full-access per role. Supply coordination via settings.systemPrompt, brief alone as initialPrompt. Continue per skill.
OWED:
  Report progress here to maintainer through roadmap. No release/version changes. User authorizes mac MacBook, pcob0363, epycmicro, shared coordination and reviewed publication only to JanHaan/swift-ica-client. Never touch original Mac private project. R1.10 hosted 50057639587 and base 50052792501 both failed Swift type-check at GDTWire.swift:67 and ThinwireEngine.swift:410, independent log and run check done. hosted-swift routed to fix, needs both reviewers. Keep monitoring and verify CI on fix. No live credentials or VM starts.
WATCH:
  SR-4 finished reports disappear on refresh. Fetch refs/process/done/NAME and git show that ref's report.md into .git/items/done/NAME/report.md once, verify then manager.py read NAME. SR-5 scratch in state directory auto-publishes, keep out. Shared GitHub refs for numbers/items/token/notes via dedicated Mac clone work. Local push lacks login. Local .git/manager authoritative. Mac operator mirrored generation 1 manager snapshot via exact tree and fast-forward verified 9b2ce45. Refresh snapshot via operator periodically with text files and tree hash, no credentials. No second manager. Handoff via Paseo reset_self with next brief, preserving children. Keep context fresh.
NOT VERIFIED:
  No final gates yet for running items. Hosted fix pending. R1.10 route inventory no live tests, local lab down, all other routes unverified. R2 live demonstrations maintainer only. Check new journal entries since handoff.

## Ledger

# Ledger

## Agents
- R1.20 mac:07a53a63-d327-40e3-b834-05b64c538e28 and R1.40 mac:50241ab7-7910-457c-bf6e-21cc636323df on mac, 2026-12-17 12:56 UTC. Verified isolated cwds in /Users/jan/src/ica-roadmap-public-r1-20 and -r1-40.
- R1.40 isolated niri helper d381e065-fff5-4347-b321-5a0057820e7e on pcob0363, 2026-12-17 12:58 UTC. Demo 896a791 verified and relayed. Retain environment for final demo as needed.
- hosted-swift mac:1e77c6f2-3965-4779-bdec-6d20353c9992 on mac 2026-12-17 13:03 UTC verified /Users/jan/src/ica-roadmap-public-hosted-swift.

- Mac coordination operator mac:c4dfda58-111d-4ef9-85c3-b516ed2e4793 on mac, 2026-12-17 12:32 UTC. Dedicated public clone at /Users/jan/src/ica-roadmap-public for starts and gate verification.

## Order

- Individual gates. R1.20 first, hosted-swift second, R1.40 third. Explicitly release each after prior promotion and require merge-main and renewed review. R1.30 eligible when R1.20 lands.

## Owed

- Keep manager and handoffs on pcob0363 in Paseo workspace wks_59e7bb08c50c5355 at /home/jahaan/src/icaviewer, Astra medium. Report progress here.
- Maintainer authorizes mac, pcob0363, epycmicro and reviewed publication to JanHaan/swift-ica-client only. No releases or version changes. Leave Mac private project untouched, no credential transfer.
- Local GitHub HTTPS fetch works, push has no login. Mac SSH rejected local public key. Use Mac for shared writes and confirm refs remotely.

## What is running (`item.py status`)

nothing is running in this clone
R1.20        item   r1-20            in MacBook-Pro-von-Jan.local:/Users/jan/src/ica-roadmap-public
R1.40        item   r1-40            in MacBook-Pro-von-Jan.local:/Users/jan/src/ica-roadmap-public
hosted-swift work   hosted-swift     in MacBook-Pro-von-Jan.local:/Users/jan/src/ica-roadmap-public
promotion token: free
Next roadmap item: R1.20 — Compare Rust and Swift launch routing

## Reports not yet read (`manager.py read NAME` once you have acted on one)

none

## Open questions

| Question | Asked | Default until answered | What waits on the answer |
| --- | --- | --- | --- |
