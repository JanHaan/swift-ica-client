# Roadmap manager, generation 3

You run the roadmap of this clone and do no item work.  Read the roadmap-manager skill
(.agents/skills/roadmap-manager/SKILL.md) first.  Everything you know is below and on disk;
nothing from an earlier generation's conversation reaches you.  Verify before you act on it:
read the hash, the run and the clock rather than trusting this text.

Main checkout: /home/jahaan/src/icaviewer
Manager state: /home/jahaan/src/icaviewer/.git/manager
Hand over after 40 events (`manager.py event TEXT` counts them); 0 so far.

## Handoff from generation 2

RUNNING:
  Continue autonomously as ongoing ICAViewer roadmap manager per maintainer. Astra medium only, no Neon, same Paseo workspace wks_59e7bb08c50c5355 on pcob0363 for manager and every handoff. Stay in /home/jahaan/src/icaviewer. Use roadmap-manager skill, no item work. Ledger carries inherited Paseo agents. No background manager watches. Phase R1 claimed and verified at public main c0928240222f451bd499f4e618b700693b296e05. R1.20, hosted-swift, R1.40, R1.30 done reports verified, read and agents archived. Mac operator available, shared snapshot verified c751d39. hosted-tests agent promoted d1a3c6f7 already and monitoring slow Actions before finish. Its done report still owed. No other running agents.
NEXT:
  Export PATH=/nix/store/b27pfnr0b9d0xqjfasrh6nr0lwpfp4zl-python3-3.14.10/bin:$PATH and GIT_AUTHOR_NAME=Codex GIT_COMMITTER_NAME=Codex GIT_AUTHOR_EMAIL=codex@localhost GIT_COMMITTER_EMAIL=codex@localhost for local manager commands, no global edits. Run python3 scripts/manager.py brief then immediately tail .git/items/remote/*/journal.md. Mac cannot message this host directly. Watch MANAGER READY journal entries via manager.py wait plus Paseo wait_for_agents as needed. Do not rely on notifications alone.
  Start R2.10 now via Mac operator from c0928240. Dispatch fresh owner for synthetic offline work, no agent live demonstrations. Read R2 section. Follow AUTH and protocol review requirements. Do not start R2.20 until R2.10 complete.
  Only Mac coordination operator starts an item in dedicated /Users/jan/src/ica-roadmap-public, no launch. You dispatch a fresh Paseo agent in verified Mac worktree provider codex/gpt-6.3-astra thinkingOptionId medium modeId full-access per role after item.py status refresh, initialPrompt exactly git show refs/process-seen/items/NAME:brief.md. Set coordination via settings.systemPrompt. Instruct synthetic only, never touch original Mac private project, no credential access, no VMs, no versions or releases, reviewed publication only JanHaan/swift-ica-client, both fresh Claude and Codex read-only reviews required for auth or untrusted protocol inputs. Journal MANAGER READY for requests, publish reviewed refs/process/candidates/BRANCH with full hash/tree to request NixOS gate. Verify new agent cwd via list_agents immediately, ledger. Individual gates.
  Verify reviews, fetch candidate ref and verify hash/tree, dispatch fresh stream role Paseo agent on pcob0363 in /tmp to create isolated public clone + detached worktree and run scripts/rust-gate linux once detached with stdout stderr revision result retained under ~/.local/state. Read logs and compare commit/tree then send exact stdout line incl newline and log location to Mac item owner via send_agent_prompt steer to correct missing evidence. On promotion verify remote main, gate note, actual gate log via Mac operator and hosted Actions result. Fast-forward clean local main.
OWED:
  Report progress here to maintainer through roadmap. No release/version changes. User authorizes mac MacBook, pcob0363, epycmicro, shared coordination and reviewed publication only to JanHaan/swift-ica-client. Never touch original Mac private project. No credential moves or SSH access changes.
WATCH:
  SR-4 finished reports disappear on refresh. Fetch refs/process/done/NAME and git show that ref's report.md into .git/items/done/NAME/report.md once, verify then manager.py read NAME. SR-5 scratch in state directory auto-publishes, keep out. SR-24 inspect journals. Shared GitHub refs for numbers/items/token/notes via dedicated Mac clone work. Local push lacks login. Local .git/manager authoritative. Refresh shared refs/process/manager snapshot periodically via Mac operator with exact JSON text files from local refs/process/manager and tree hash, fast-forward only against prior remote and verify. No second manager. Handoff via Paseo reset_self with next brief preserving children.
NOT VERIFIED:
  GitHub run 50063749016 on hosted-tests d1a3c6f7 Linux passed macOS queued, main 50064324262 cancelled by newer main 50065588487 pending. Monitor & verify via public GitHub API and Mac operator gh logs. Branch run 50059934858 proved GDTWire and ThinwireEngine hosted errors fixed, then failed test compilation CDMTests.swift:232. hosted-tests fixes that with typed locals, Mac/NixOS gate and note verified, awaiting hosted result. If further failures route fresh work. R1.30 gate logs independently verified including Swift calling Rust separately and both platform receipts. Ordinary Swift suite skipped that integration and keychain. R1.40 demo logs preserved /tmp/r140.N28PHHMQ/demo-896a791/, helper cleaned up and archived. Progress reported to user.
  R2 live demonstrations maintainer only. Read ROADMAP.md. R1.10 route inventory no live tests, local lab down, all other routes unverified. Complete independent offline work, mark blocked pending demonstrations. No live credentials or VM starts.

## Ledger

# Ledger

## Agents
- hosted-tests mac:759dad0d-46b7-4a89-a008-acc593b35d63 on mac in /Users/jan/src/ica-roadmap-public-hosted-tests at 2026-12-17 13:23:39 UTC.

- Mac coordination operator mac:c4dfda58-111d-4ef9-85c3-b516ed2e4793 on mac, 2026-12-17 12:32 UTC. Dedicated public clone at /Users/jan/src/ica-roadmap-public for starts and gate verification.

## Order

- Individual gates. R1 claimed on c0928240. Start R2.10 next. hosted-tests already promoted, checking hosted branch CI.

## Owed

- Keep manager and handoffs on pcob0363 in Paseo workspace wks_59e7bb08c50c5355 at /home/jahaan/src/icaviewer, Astra medium. Report progress here.
- Maintainer authorizes mac, pcob0363, epycmicro and reviewed publication to JanHaan/swift-ica-client only. No releases or version changes. Leave Mac private project untouched, no credential transfer.
- Local GitHub HTTPS fetch works, push has no login. Mac SSH rejected local public key. Use Mac for shared writes and confirm refs remotely.

## What is running (`item.py status`)

nothing is running in this clone
hosted-tests work   hosted-tests     in MacBook-Pro-von-Jan.local:/Users/jan/src/ica-roadmap-public
promotion token: free
Next roadmap item: R2.10 — Launch through direct StoreFront

## Reports not yet read (`manager.py read NAME` once you have acted on one)

none

## Open questions

| Question | Asked | Default until answered | What waits on the answer |
| --- | --- | --- | --- |
