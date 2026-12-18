# Roadmap

## Authority and scope

`SPEC.md` decides what the product does. This file is the sole authority
for open work: its phases, items, dependencies and gates. A work item
cannot overrule the specification; a change to what the product does
updates `SPEC.md`, the tests that pin it and this file together.

There is no second list. Work is not tracked in issue files, in `TODO`
comments, in the specification or in a chat: an idea that is not an item
here, a row under `roadmap/register/` or a question under
`roadmap/questions/` is not planned. Item, row and question identities are
cited in this file and under `roadmap/` and nowhere else; `check.py`
refuses one anywhere else, outside a code span.

Migrate the Swift protocol core incrementally to Rust. Preserve the native
Mac experience and develop a Linux frontend alongside it. The first usable
Linux target is a published app through direct StoreFront on NixOS with
niri. Keep platform APIs out of the core so Windows remains possible.
A Windows frontend is outside the current scope.

Releases and version designations are outside every item: each needs the
maintainer's explicit decision.

## Mechanics

**Identities.** Phases are `R1`, `R2` and so on, in order, and each ends in
one gate. Items are `R1.10`, `R1.20`, spaced in tens; work found between
two items takes a unit identity, the earlier item's number plus one, so 21
after 20. An identity is never reused or renumbered. An item that will not
be done keeps its heading with the title marked `(retired)` and a
paragraph saying why, and no status, dependency, promotion or review line; a phase
retired before it started keeps its heading the same way, with no item and
no gate. Every live item has one status line, one dependency line and its
exit evidence:

```text
### R2.10 — Title

Status: planned
Depends on: R1.20

What the item does, in a paragraph or two.
Exit evidence: what will exist, and the test or run that shows it.
```

A status is `planned`, `active`, `blocked` or `complete`. `blocked`
carries one `Blocked because:` line, which no other status keeps. An item
is `active` or `complete` only when its dependencies are complete; several
may be active at once. There are no dates, estimates or versions here.

**Order.** Items are worked in the order they stand in this file. The
current item is the first that is `active`, or `planned` with its
dependencies complete; `python3 scripts/item.py status` names it, and no
document stores it (D-3). An item whose dependencies are complete may run
beside it.

**Completion.** An item is complete when its exit evidence exists. It then
gets a `Done:` paragraph of a few lines, which `check.py` holds to a byte
budget: what now exists and the evidence for it, by name. The reasoning
goes in the commits and in the decisions under `docs/decisions/`; the
roadmap does not narrate. The gate's pass on the promoted tree is recorded
as a note on the promoted commit (D-2), `git notes --ref=gate show COMMIT`.
A phase's gate is claimed when all its items have their exit evidence:
the change that completes the last item adds one line under the gate's
heading, `Claimed: ` and the commit or date.

**Authority.** An item's agent decides everything inside its item, checks
it with the exact tests for what it touches, commits it complete on its
branch and removes its worktree and branch once it has landed, without
asking again. Who gates and promotes is `process.toml`'s to say: alone, the
item's agent on its own passed gate; in batches, the batch's integrator,
and an item does not push, gate or promote alone. An item opts out with
one line, `Promotion: maintainer`, which returns promotion of any
candidate holding it to the maintainer, whose own word for that candidate
lets it be promoted with `--maintainer`. An item whose change needs a
second judgement says `Review: required`, and `process.toml`'s
`review.level` says whether that line, every item or none is held to a
passed review before promotion. What the product does, anything
breaking for its users, an exception to a rule here and every release or
version are the maintainer's, asked as questions.

**The register.** A row is only for what outlives the item that met it and
waits for a trigger. A finding the item fixes is named in its commit
message and its `Done:` paragraph, not filed. Each row is one file under
`roadmap/register/`, its identity the file name, `SR-1` onward: a front
matter block of `key: value` lines, then a body of a few lines saying what
stands and what would complete it. The keys are `kind` (`limit`, `watch`,
`defect`, `proposal` or `usability`), `family` (one of `process.toml`'s),
`status` (`open`, or `scheduled: R2.10` with the items that take it on,
each of whose text names the row), `opened` (a date), `activation` (what
triggers it), `effort` and `impact` (each `S`, `M` or `L`) and `count`
(the number of complete items when it was filed or last kept).
`python3 scripts/next_id.py --row --file` writes one. A settled or retired
row has no file: it is deleted in the commit that says why, and the
history keeps it. `roadmap/register.md` is generated and never edited.

The register holds at most 60 open rows; at the cap an item cannot close
until it has brought the count under it. An open row that has stood
through more than ten completed items is reviewed: scheduled on an item,
put to the maintainer for retirement, or kept with a body line `Kept:` and
one sentence saying why, which restarts its count. An item's agent may
delete a row its change fixed or one that duplicates another, naming the
evidence in the commit; retiring a row as not worth doing is the
maintainer's.

**Questions.** A decision only the maintainer can take is a question, one
file under `roadmap/questions/`, `Q-1` onward, never a register row and
never asked only in a report or a chat. The file begins with the question
as its heading, then `Asked by WHO on DATE.`, then what the maintainer
needs to decide it, and four paragraphs each opening with its label in
bold: `Options:`, a list numbered from 1 with at least two;
`Recommendation:`; `Default until answered:`, in words and not by an
option's number alone; and `What waits on the answer:`, the work it holds
up or `nothing`. The asker carries on with the default and with everything
the answer cannot change; a stated default is not approval for an action
that needs the answer. A question closes with one paragraph, `**Answer
(YYYY-MM-DD, the maintainer):**`, in the maintainer's words (or naming
whoever the maintainer had answer it), and where the
answer is a rule, a decision under `docs/decisions/`. A decision reopened
is a new question. `roadmap/register.md` lists the open ones with their
defaults.

**Inputs.** A measurement, inventory or review that a decision item cites
is a file under `roadmap/inputs/`, dated in its name when it is a
measurement.

The gate is a safety net rather than a verdict: green says a tree passed
there, and no item claims more.

## R1 — Prove the shared core on both desktops

Use the [architecture guide](docs/architecture.md) and
[historical decisions](docs/legacy-decisions.md) as evidence. Existing Swift
behavior is the comparison point. Keep live credentials and captures out
of fixtures. The items below use synthetic data.

### R1.10 — Establish the cross-platform gate

Status: complete
Depends on: none

Provide reproducible Rust builds and tests on NixOS and macOS. Run the
existing Swift gate on the Mac. Verify that machine-specific checks run
against the same candidate and that a missing host cannot count as a pass.
Record which direct and gateway routes are actually available on the Linux workstation,
Mac and Linux lab host without recording private addresses or starting lab VMs.
Exit evidence: a clean Rust build and test on both platforms, the Mac Swift
suite, and a negative control for missing or stale platform evidence.

Done: The gate requires a clean build and test of the locked Rust smoke
crate on NixOS and macOS. The Mac gate requires the Linux result for its own tree
and runs Swift build and test. scripts/tests/test_platform_gate.py rejects
missing, failed, wrong-platform and stale results. README.md covers the
handoff without SSH access. The process guide avoids product links that
broke fixture validation. The [route inventory](roadmap/inputs/routes-2026-12-17.md)
separates unavailable and unverified paths.

### R1.20 — Compare Rust and Swift launch routing

Status: complete
Depends on: R1.10

Port the pure connection planning rules in ICAConnectPlan and EDTPolicy.choose,
including EDTMode parsing. Clear ICA_DIRECT_CGP and ICA_DIRECT_TLS_SOCKS
for baseline runs and test each override explicitly.
Use synthetic launch fields and stable outputs for route, framing and
transport. Keep the Swift implementation available for comparison.
Exit evidence: both implementations agree on shared direct, gateway,
raw ICA, CGP, TLS and UDP policy cases, including missing and invalid
fields. A deliberately changed expectation fails the comparison.

Done: The Rust launch planner and unchanged Swift planner share 30
synthetic cases in `rust/tests/launch.txt`. The tests `shared_launch_routing`
and `sharedLaunchRouting` check endpoints, framing, TLS, encryption,
requested and effective EDT modes, targets and failures with isolated
switches. The markedColon and canonicalTicket cases pin Swift character
boundaries and semicolon equivalence. Both rejected a changed route for
`plain` and passed on restore. The NixOS gate now keeps the HTTPS proxy
for the locked fetch. `test_worker_limits_https_proxy_to_linux_fetch`
checks isolation and failure output.

### R1.30 — Exercise Rust from the Mac app

Status: complete
Depends on: R1.20

Bind the planner to Swift behind a narrow interface with explicit ownership
and errors. Compare plans without changing the production connection path.
Exit evidence: a Mac integration test covers repeated calls, invalid input
and cleanup. The app builds and the existing Swift suite passes.

Done: The Mac worker runs `rustPlannerIntegration` on a temporary Rust
library. It compares all shared cases with ICAKit twice, checks malformed
input and short buffers, and closes each handle. A worker control rejects
a skipped test. Swift build and the full Swift suite passed. Production
connections still use Swift.

### R1.40 — Exercise the Linux shell on Wayland

Status: complete
Depends on: R1.10

Build a native Linux window with a synthetic resource picker and simulated
session events. Keep window presentation separate from protocol state.
Exit evidence: on niri, selecting a fixture opens a window, renders a known
frame, receives keyboard and pointer input and closes cleanly. Automated
tests cover event ordering and cleanup without a live account.

Done: The offline GTK picker and simulated session live in `linux/`.
On isolated niri at 896a791, Space opened the window. Pixels (190,500)
and (536,500) matched #184070 and #f8b030. A letter, click and Escape
produced KEY POINTER CLOSE after SELECT FRAME DRAW and exited 0.
`scripts/tests/test_linux_shell.py` checks ordering, teardown and idle
callback cancellation. Escape targets its own window. The README
explains redraws and repeated keys.

### R1 gate

Claimed: 2026-12-17

Claim when the same revision passes both platform checks, Swift exercises
the Rust planner, and the Linux shell demonstration is recorded. This
phase proves integration only.

## R2 — Use one published app on Linux

The maintainer must demonstrate direct StoreFront access on Linux against
the existing internal deployment and gateway access on Mac. The earlier
Mac gateway success counts for that live requirement (D-86). Live Mac
direct access is optional. Exercise it on the local test farm when available.

The maintainer selects the target, signs in locally and reports the result.
Agents use synthetic inputs only. No credentials enter project records.
If a required demonstration cannot run, complete offline work and mark the
affected item blocked until the missing evidence is available.

### R2.10 — Launch through direct StoreFront

Status: complete
Depends on: R1.30, R1.40

Implement direct sign-in, enumeration and launch in Rust. Exercise the
same core from both frontends. Preserve the existing Mac gateway route.
Exit evidence: synthetic sign-in and failure tests pass on both platforms.
A direct store lists resources and returns a launch plan on the Linux workstation
without exposing credentials or tickets in diagnostics.

Done: Both terminal clients use Rust for direct sign-in, enumeration and
launch planning. The store tests cover domain selection and ICA section
precedence. `directPlannerIntegration` and `test_direct` exercise success
and failure. On 2026-12-18 the maintainer signed in on Linux with a
domain-qualified account, listed resources and selected one. The client
confirmed a direct launch plan and stopped before session setup. The earlier
Mac gateway success counts under D-86. Both Mac routes passed synthetic
checks. Live Mac direct was not exercised.

### R2.20 — Complete an interactive session

Status: blocked
Depends on: R2.10
Blocked because: The maintainer has yet to demonstrate a real interactive application on the Linux workstation.

Connect to the selected application, negotiate the required channels,
render the remote image and forward input. Exercise the Swift and Rust
paths against equivalent synthetic inputs before switching Mac behavior.
Exit evidence: on the Linux workstation a user opens a published application, types,
clicks, sees the resulting screen updates and disconnects cleanly.
Record the route, negotiated features and limitations without session data.

### R2 gate

Claim only after the live Linux direct workflow succeeds, the live Mac
gateway requirement is met and synthetic Mac regression tests pass for
both direct and gateway routes. Record missing coverage explicitly.
Only the optional live Mac direct demonstration may be absent.
