# Historical ICAViewer decisions

The original Mac checkout at `00c2beaa021894a33d74061464a7354e03293723`
contains the private `DECISIONS.md` and architecture notes for 0.11.5.
This index summarizes all 205 headings from November 5 through December 10,
2026. Titles are condensed or redacted. See the [architecture guide](architecture.md)
for the corresponding public implementation and Hubbish observations.

These are historical records, including failed experiments and release approvals.
They grant no permissions today. The template's [decision register](decisions.md)
uses a separate numbering scheme. D1 and D-1 are different records.

The original log skips D165 deliberately (see D167). There is no D3d heading.
D136 corrected a duplicate D134. The five lettered headings and D-ICON
are separate from the 199 numeric entries. D200 records the last release.

## Original Mac source map

All paths are relative to the original repository root at the revision above.

```text
DECISIONS.md
README.md
FEATURES.md
RELEASING.md
Package.swift
docs/00-prior-art.md
docs/10-launch.md
docs/15-native-store-launch.md
docs/16-direct-mode.md
docs/20-transport.md
docs/30-winstation.md
docs/40-thinwire.md
docs/50-twi.md
docs/55-session-sharing.md
docs/56-url-redirection.md
docs/60-feature-parity.md
docs/70-clipboard.md
docs/75-clipboard-files.md
docs/76-gdt.md
docs/80-edt.md
docs/80-scaling.md
docs/90-connection-center.md
docs/95-file-transfer.md
docs/97-printing.md
docs/98-audio.md
docs/98b-webcam.md
docs/99-dock-identity.md
docs/security/asvs-review.md
docs/ux/audit.md
```

Primary implementation boundaries identified by the original project:

```text
Sources/ICAKit/
Sources/ICAKit/Channels.swift
Sources/ICAKit/WD/
Sources/ICAKit/TWI/
Sources/ICAViewer/
Sources/icactl/
Tests/ICAKitTests/
```

## Architectural constraints and rejected approaches for porting

| Decision IDs | Constraint or finding to preserve |
|---|---|
| D1–D4, D3b, D7a | Independent interoperability implementation. Document each layer before implementation. Exclude leaked proprietary source. Historical testing authorization does not transfer to a port. |
| D4–D8 | Separate the protocol library, native window application and CLI. Keep channel contracts independent of the GUI. Original platform choices include Swift, AppKit, Network.framework and VideoToolbox. |
| D6–D9, D83 | Preserve negotiated transport, Winstation initialization, virtual channel dispatch and graphics decoding as distinct layers. Server-to-client compression became the default. |
| D8–D14, D20 | Thinwire supplies desktop pixels and TWI supplies window semantics. Share the framebuffer and crop per window. Preserve window identity across updates and perform local move/resize without waiting for network round trips. |
| D12, D18–D19, D34 | Window disappearance alone cannot establish session termination. Distinguish disconnect, logoff, reconnect and transient logon UI. Reconstruct the remote window model after reconnect. |
| D13–D14, D25 | Avoid duplicate captions and unnecessary idle redraw work. Preserve responsiveness when input resumes. |
| D22, D29, D33, D44 | Client pixel density and remote Windows DPI are independent. Automatic scaling follows display density, with explicit handling of unsupported layouts. |
| D197, D199 | Exclude menu-bar space. When the display arrangement outgrows the existing session, negotiate a live resize and commit the new layout on matching graphics initialization. Reconnect was rejected as the primary resize mechanism. |
| D36, D48, D58, D63–D69 | One native application identity per remote application. Its process must own the real windows. Windowless identity helpers were rejected because switchers and accessibility tools associate windows with their owning process. Maintain a fallback when a helper fails. |
| D63, D91–D92, D170, D172 | Quitting a remote app applies to that app alone. Prefer stable published identities and remembered mappings. Re-announced applications must not acquire speculative names after reconnect. |
| D189 | Square borderless remote windows supersede the original titled-window design. Preserve accessibility, switcher visibility, close, minimize, zoom and window-menu behavior. Private corner-radius overrides proved ineffective. |
| D51, D56 | Share compatible seamless sessions using matching session key, connection characteristics and seamless mode. Launch subsequent apps through the control channel. Duplicate connections and repeated launch retries caused early drops. Desktop sessions remain separate. |
| D11, D23, D26, D106–D107 | Separate account authentication and launch from the session transport. Support gateway and direct StoreFront modes independently. Generate native login fields from the authentication form. |
| D84, D86, D122 | Use session reliability for temporary interruptions, then bounded store relaunch for eligible longer failures. Reference automatic reconnect failed at Windows logon. Avoid automatic relaunch following intentional disconnect, logoff, quit or terminal server events. |
| D184, D190–D193 | Coordinate a single renewal per account across concurrent requests. A missing resource is insufficient evidence of expiry. Background polling must not initiate interactive renewal. Keep the web session alive while a remote session is connected. |
| D117, D130, D132, D135, D148, D177 | The launch file controls EDT. Off uses TCP, Preferred races supported transports, On requires EDT on eligible routes. Direct CGP routes support EDT, including DTLS. Gateway, non-CGP and IPv6 routes retain TCP. Preserve pacing, congestion handling and resume behavior. |
| D32, D35, D57, D112 | Client drive mapping and clipboard file transfer are separate features. Keep drive access constrained to the selected sharing boundary. |
| D59, D62, D64, D67–D82 | CTXGDT negotiation depended on its virtual-driver module data. User-agent changes, native launch identity, broad capability changes and policy hypotheses did not solve it. Preserve the final negotiated contract. |
| D85, D88–D95, D100, D103, D113, D130, D140 | Preserve independent text, image, rich-text and file clipboard handling. File clipboard uses GDT. Respect host filtering and transfer pacing. Mixed-content failures may originate in the application or server. |
| D186 | Background file transfers must survive clipboard ownership changes and leave the downloaded files accessible. |
| D114, D115, D118, D123 | Printing depends on negotiated capabilities and server policy. Refused features should degrade gracefully with a subtle visible indication. |
| D37, D41, D43, D138, D145, D149, D158–D159, D163 | Audio playback and microphone capture have different flows. Preserve per-device credits, permission-aware opening and frame pacing. Earlier format hypotheses were superseded by consent and flow-control findings. |
| D49, D166, D168–D169 | Generic webcam redirection worked without additional plug-and-play emulation. Handle replacement contexts after an application exits. Camera and microphone defaults remain subject to local permission. |
| D139, D143, D150 | Full desktops use one native window. Multi-monitor desktop support remained unverified. Keep desktop behavior separate from seamless application windows. |
| D151, D154–D155, D176 | Preserve lossless graphics alongside H.264. Still content may take the lossless path. Full-color 4:4:4 requires negotiated capability support. H.265 remained unverified. |
| D141, D160, D167 | Synchronize keyboard layout at logon. Preserve native composition and dead keys, distinguish composed text from modifier taps, and send shortcuts with correct remote key semantics. |
| D124–D129, D131, D133, D175, D180 | Treat host input as untrusted. Bound parsing and allocation, prohibit XML entity expansion and HTTPS downgrade, constrain authentication forms to the account origin, require protected gateway transport, and use platform secret storage. Retain helper, logging and document-handling safeguards. |
| D144, D146, D148 | Additional trust anchors supplement system trust. Preserve certificate verification for direct TLS and DTLS. |
| D178, D180 | Host-to-client URL redirection is restricted to validated HTTP(S) destinations. Reject unsupported schemes and preserve remote handling when local opening is refused. |
| D179 | Negotiate the client's time zone separately from display and input settings. |
| D96, D100, D108–D111, D122, D152–D153, D161–D162, D183, D194 | Separate offline protocol tests, integration tests, GUI scenarios and interruption tests. Verify the intended target and session state before classifying a failure as a product defect. |
| D54, D87, D121, D137, D147, D157 | Validate the actual distributable source tree, regenerate release documentation, and isolate concurrent changes. Historical publication choices are distinct from architectural requirements. |

## Remaining gaps and interpretation

- **Numbering:** D165 is intentionally absent. D3d is unaccounted for. Preserve existing IDs without filling either gap.
- **Historical scope:** D1–D200 includes implementation decisions, temporary hypotheses, experiments, releases and coordination records. The inventory preserves all categories.
- **Supersession:** Later decisions take precedence over earlier proposals, especially D177 for transport, D172 for application naming, D189 for window chrome and D199 for display changes.
- **Evidence limits:** Multi-monitor full desktops, H.265, unrestricted HTML clipboard interoperability and some real-world reconnect conditions remained incomplete or environment-dependent.
- **Porting boundary:** Preserve behavior, protocol contracts and security invariants. Platform-specific APIs, historical environment assumptions, test permissions and deployment arrangements require independent evaluation.

## Decision inventory

The evidence column samples explicit ID mentions in Swift sources, tests
and commit subjects through `e2f1b16`. A dash means no such mention was
indexed. A mention helps locate context and does not prove a decision
still applies. Line numbers refer to that snapshot.

| ID | Historical subject | Public references |
| --- | --- | --- |
| D1 | Reference material: Citrix Workspace for ChromeOS/HTML5 engine | — |
| D2 | Legal basis: interoperability exception | — |
| D3 | Live testing authorised | — |
| D3a | Entry point: public NetScaler Gateway [redacted] | — |
| D3b | Leaked Citrix source is off limits | — |
| D3c | Launch path verified live | — |
| D3e | Transport verified live | — |
| D4 | Spec first, then implementation | — |
| D5 | Phase 2: implementation split and ownership | [Channels](../Sources/ICAKit/Channels.swift#L4) |
| D6 | Logon works live; consequences | — |
| D7 | Thinwire classic decodes real captures | — |
| D7a | No VDA policy changes | — |
| D8 | App layer v1 design | [RemoteWindow](../Sources/ICAViewer/RemoteWindow.swift#L7) |
| D9 | ICAViewer v1 live; flicker analysis | — |
| D10 | User acceptance of v1 with [redacted] | [ICASession](../Sources/ICAKit/WD/ICASession.swift#L1309), [CGPResumeEndToEndTests](../Tests/ICAKitTests/CGPResumeEndToEndTests.swift#L34) |
| D11 | Gateway session renewal fixes | [Gateway](../Sources/ICAKit/Gateway.swift#L159) |
| D12 | Multi-monitor and logoff policy | — |
| D13 | [redacted] accepted; next: single caption, adaptive FPS | — |
| D14 | Single caption done; live runs paused | [HelperMessages](../Sources/AppHostKit/HelperMessages.swift#L48) |
| D15 | Backlog: Connection Center | — |
| D16 | Backlog: audio out, microphone, webcam | — |
| D17 | Backlog: file copying (and clipboard) | — |
| D18 | Bug: reconnecting to a disconnected session shows no windows | [AutoReconnect](../Sources/ICAKit/AutoReconnect.swift#L6), [ACRTests](../Tests/ICAKitTests/ACRTests.swift#L246) |
| D19 | Logon windows replaced by a native progress HUD | — |
| D20 | Local move/resize without round trips | [HelperMessages](../Sources/AppHostKit/HelperMessages.swift#L59), [TWIHitBandsTests](../Tests/ICAKitTests/TWIHitBandsTests.swift#L5) |
| D21 | Font smoothing matches macOS (greyscale) | [AppDelegate](../Sources/ICAViewer/AppDelegate.swift#L6) |
| D22 | Backlog: separate Windows scaling and client scaling | — |
| D23 | Backlog: native login window generated from nFactor XML | — |
| D24 | Backlog: device redirection (printing, USB, smart card, serial, scanner) | [PrintDocument](../Sources/ICAKit/Printing/PrintDocument.swift#L198) |
| D25 | Outlook idle with governor; process hygiene | — |
| D26 | Login window and settings done (123 tests) | — |
| D27 | Next phase: resume, clipboard, scaling (from commit 4bdf8c1, 125 tests) | [CGPResumeEndToEndTests](../Tests/ICAKitTests/CGPResumeEndToEndTests.swift#L517) |
| D28 | Publishing on GitHub (prepared, not pushed) | — |
| D29 | Scaling (step 3) and follow-up round | [Scaling](../Sources/ICAKit/Scaling.swift#L29) |
| D30 | Overnight run (the user is away) | [Sessions](../Sources/ICAKit/Sessions.swift#L6) |
| D31 | Backlog specs overnight (Connection Center, printing) | — |
| D32 | File copying: client drive mapping (spec) | [CDMSettings](../Sources/ICAKit/CDM/CDMSettings.swift#L3) |
| D33 | Scaling implemented (D29), review | — |
| D34 | Connection Center implemented (D15/D31) | — |
| D35 | CDM implemented (D32), security review, first live test | — |
| D36 | Design: one Dock/Cmd-Tab entry per remote app (docs/99) | — |
| D37 | Audio (D16): spec and playback implementation | [WebcamEncoder](../Sources/ICAKit/Webcam/WebcamEncoder.swift#L105) |
| D38 | End of the overnight run (summary for the user) | — |
| D39 | The user's answers to D38 | — |
| D40 | Published v0.2.0 | — |
| D41 | Audio playback verified live [redacted] | — |
| D42 | The user is away (daytime) | — |
| D43 | Microphone implemented; paused [redacted] | [WebcamEngineTests](../Tests/ICAKitTests/WebcamEngineTests.swift#L544) |
| D44 | Tests with the user (two Retina screens) | [HelperMenu](../Sources/AppHostKit/HelperMenu.swift#L6) |
| D45 | More tests with the user; UI fixes | — |
| D46 | Published v0.3.0 | — |
| D47 | Next: webcam (spec first) and Dock phase 0 | — |
| D48 | Dock phase 0 verified; roadmap notes from the user | — |
| D49 | Webcam: spec, user decision, implementation | — |
| D50 | Roadmap round before the next release | [CGPResumeEndToEndTests](../Tests/ICAKitTests/CGPResumeEndToEndTests.swift#L517) |
| D51 | Bug: a second app in the same session (session sharing) | [SessionSharing](../Sources/ICAKit/Control/SessionSharing.swift#L98) |
| D52 | "Report a Problem" dialog (for the next release) | — |
| D53 | Joint test round with the user (commit 53ff584) | — |
| D54 | Published v0.4.0; test failure in the public tree (orchestrator mistake) | — |
| D55 | Backlog round | [ClipRichTest](../Sources/icactl/ClipRichTest.swift#L13) |
| D56 | Early-drop analysis (notes/early-drop-analysis.md) | — |
| D57 | Black-box log of the stock client: file copy goes over CTXGDT | [GDTWire](../Sources/ICAKit/GDT/GDTWire.swift#L3) |
| D58 | Dock identity spike verified live | — |
| D59 | CTXGDT discovery I1 | — |
| D60 | The user's decisions on the open points | — |
| D61 | HANDOFF (the user refreshes the orchestrator session) | — |
| D62 | GDT: values from the stock log; CTXCTL suspected | — |
| D63 | Dock apps phase 1 built; the user's decisions | [HelperLifecycle](../Sources/AppHostKit/HelperLifecycle.swift#L7) |
| D64 | GDT round 3 and the key finding: module NAMES | [HelperLifecycle](../Sources/AppHostKit/HelperLifecycle.swift#L79) |
| D65 | Dock apps phase 1 verified live by the user | — |
| D66 | Dock apps phase 2 verified live by the user | — |
| D67 | GDT probes exhausted; native store launch; Dock phase 3 built | — |
| D68 | Dock apps phase 3 verified live; naming fixes; native launch built | — |
| D69 | Naming recheck and new icon accepted live | `3c7a87d` |
| D70 | GDT via UA-only and native store: first live findings | — |
| D71 | Native store launch works, but GDT stays silent; hypothesis D67 falsified | `3c7a87d` |
| D72 | Site policies read [redacted]: not the gate | `438e7ef` |
| D73 | GDT round 6 (handshake gap analysis): nothing opens; next is gateway SmartControl | [main](../Sources/icactl/main.swift#L387) |
| D74 | Broker view: our sessions are classified as HTML5; SmartAccess identical | [WinstationDriver](../Sources/ICAKit/WD/WinstationDriver.swift#L41) |
| D75 | v0.5.0 release on the user's request | — |
| D76 | Mac identity confirmed by the broker, still no GDT; GDT Syn is a connect-time decision | [WinstationDriver](../Sources/ICAKit/WD/WinstationDriver.swift#L41) |
| D77 | GDT round 7 (client address/name, cap bisection): 0 GDT in V29–V38 | — |
| D78 | GDT round 8 (module bodies, stock-built caps): 0 GDT in V39–V43 | — |
| D79 | Black-box recording of the stock client's own session [redacted] | [PacketCapture](../Sources/ICAKit/Capture/PacketCapture.swift#L5) |
| D80 | GDT round 9 [redacted]: CTXGDT opens; the GDT module's VD data decides | [GDTEngine](../Sources/ICAKit/GDT/GDTEngine.swift#L4), [GDTTests](../Tests/ICAKitTests/GDTTests.swift#L28), `438e7ef` |
| D81 | CTXGDT defaults to the stock module data and answers the opening exchange | `c86830b` |
| D82 | GDT header known; GetData reply guesses (4 runs) inconclusive; stock-paste recording prepared | `b6ffea0` |
| D83 | Server → client compression on by default | [ICASession](../Sources/ICAKit/WD/ICASession.swift#L615), [CompressionOfferTests](../Tests/ICAKitTests/CompressionOfferTests.swift#L5), `08d6a0f` |
| D84 | Auto client reconnect tried live: ticket and cookie accepted, Windows logon blocks it; not in ICAViewer | [AutoReconnect](../Sources/ICAKit/AutoReconnect.swift#L5), [ACRTests](../Tests/ICAKitTests/ACRTests.swift#L130), `270d308` |
| D85 | Clipboard beyond text verified live: images both ways; HTML/RTF blocked (Word test app unavailable) | `e0fe3fc` |
| D86 | Automatic reconnect after an SR give-up: the store relaunch, by itself (built, not verified live) | [AutoReconnect](../Sources/ICAKit/AutoReconnect.swift#L3), [AutoReconnectTests](../Tests/ICAKitTests/AutoReconnectTests.swift#L5), `9b124b3` |
| D87 | 0.5.0 broken, 0.6.0 prepared; stock paste recorded; About dialog built | — |
| D88 | Clipboard files over CTXGDT both ways (icactl), from the stock paste recording | [FetchFile](../Sources/icactl/FetchFile.swift#L4), `b15c27f` |
| D89 | 0.6.0 published | — |
| D90 | Clipboard file copy in ICAViewer, both ways (built, live check in the app pending) | [RedirectionStatus](../Sources/ICAKit/RedirectionStatus.swift#L27), [ClipboardFileBridgeTests](../Tests/ICAKitTests/ClipboardFileBridgeTests.swift#L5), `5ac8a55` |
| D91 | Dock names from the farm-internal app name; helper About icon | `5ac8a55` |
| D92 | File copy through the clipboard verified live in ICAViewer; Dock naming fix verified | `89c2c38` |
| D93 | Text/images with GDT on; mixed content gap; 0.7.0 on the user's go | `89c2c38` |
| D94 | 0.7.0 published | — |
| D95 | The Pages "mixed content" case is a Pages limitation, not ours | — |
| D96 | Test automation plan; [redacted] approved for headless clipboard tests | [ClipWordTest](../Sources/icactl/ClipWordTest.swift#L6), `03b371f` |
| D97 | Test lab proposal: a Citrix farm [redacted] plus a macOS test VM | — |
| D98 | No self sign-up for Citrix accounts | — |
| D99 | [redacted] host module for the lab ready (not deployed) | `03b371f` |
| D100 | Live suite (layer 1 of D96); rich text with an image into Word and back, verified headless | `03b371f` |
| D101 | CVAD 2305 ISO of unknown origin checked offline: no sign of tampering | — |
| D102 | Prod farm version; no hourly NetScaler/CVAD; no NetScaler image in AWS Marketplace | — |
| D103 | icactl fetch-file; large clipboard file transfers in ICAViewer (built, offline only) | `a873b9b` |
| D104 | CVAD 2402 media [redacted]: checked, no sign of tampering | — |
| D105 | [redacted] host module deployed; lab build started [redacted] | `1015f5c` |
| D106 | Direct mode: StoreFront and VDA without a gateway (built, offline only) | `1015f5c` |
| D107 | Direct mode live against the lab: logon fixed, CGP and raw ICA work | [Gateway](../Sources/ICAKit/Gateway.swift#L80), [StoreFrontDirectTests](../Tests/ICAKitTests/StoreFrontDirectTests.swift#L118), `ead56ea` |
| D108 | Lab roadmap | — |
| D109 | ICAViewer runs against the lab; lab autopilot with standing permissions | — |
| D110 | Lab suite and the store check for fresh logons (backlog 0.1) | [TestApps](../Sources/ICAKit/TestApps.swift#L3), [FreshLogonAttestationTests](../Tests/ICAKitTests/FreshLogonAttestationTests.swift#L5), `6dbc510` |
| D111 | ICA Viewer GUI smoke against the lab; helpers in automated runs (backlog 0.2) | [main](../Sources/icactl/main.swift#L80), `f52f8bb` |
| D112 | Client drive mapping verified in the lab; READ_CONDITIONAL reply fixed (backlog 1.1) | [CDMWire](../Sources/ICAKit/CDM/CDMWire.swift#L449), [CDMTests](../Tests/ICAKitTests/CDMTests.swift#L500), `64c5bd8` |
| D113 | Clipboard RTF/HTML with WordPad and LibreOffice Writer (backlog 1.3) | [ClipRichTest](../Sources/icactl/ClipRichTest.swift#L136), `f4757ed` |
| D114 | Printing from WordPad: blocked on the lab's PDF printer policy (backlog 1.2) | [PrintTestGate](../Sources/ICAKit/Printing/PrintTestGate.swift#L47), [PrintingTests](../Tests/ICAKitTests/PrintingTests.swift#L583), `7b3473c` |
| D115 | The restricted user degrades cleanly but silently (backlog 1.9) | [RedirectionStatus](../Sources/ICAKit/RedirectionStatus.swift#L3), `7b3473c` |
| D116 | The "stale copy of Paint's frame" (backlog 1.11) is the pasted test image, not a rendering bug | — |
| D117 | pcap reader, stock-client lab references, EDT first look (backlog 0.3 reader, 0.4, 2.1) | `13db236` |
| D118 | Refused-feature indicator in ICA Viewer (the user's "Subtle indicator", backlog 1.13) | [RedirectionStatus](../Sources/ICAKit/RedirectionStatus.swift#L3), [RedirectionStatusTests](../Tests/ICAKitTests/RedirectionStatusTests.swift#L4), `819682d` |
| D119 | UX/design agent with a goalpost | — |
| D120 | Standards from the user; security review agent | — |
| D121 | User manual, regenerated per release | — |
| D122 | Session reliability and the automatic reconnect under lab fault injection (backlog 1.7) | [AppDelegate](../Sources/ICAViewer/AppDelegate.swift#L256), `f787879` |
| D123 | Printing from WordPad to the Mac verified in the lab (backlog 1.2) | [PrinterWire](../Sources/ICAKit/Printing/PrinterWire.swift#L89), [PrintingTests](../Tests/ICAKitTests/PrintingTests.swift#L613), `f787879` |
| D124 | Security review: host input must never end the viewer (ASVS V1.4/V5.2/V15.2) | `4035b35` |
| D125 | Security review: no HTTPS → HTTP downgrade, logon forms stay on the account origin (ASVS 12.2.1, 3.3) | `f0865db` |
| D126 | Security review: a gateway account never connects a session in plain TCP (ASVS 12.3.1) | [RefusedFeatures](../Sources/ICAViewer/RefusedFeatures.swift#L47), `ade98c5` |
| D127 | Security review: release builds without a profile keep secrets in the login keychain | `c9554f6` |
| D128 | Security review: server XML never expands entities (ASVS 1.5.1) | `2666bc6` |
| D129 | Security review done; logon paths verified live after the fixes | — |
| D130 | HTML clipboard: the VDA filters it (stock client too); repeated host lists fixed; EDT skeleton | [ClipboardEngine](../Sources/ICAKit/Clipboard/ClipboardEngine.swift#L40), [ClipboardTests](../Tests/ICAKitTests/ClipboardTests.swift#L823), `a17721d` |
| D131 | Security lows before the release: publish scrub, test switches, helper reuse, host sizes | [EDTPolicyTests](../Tests/ICAKitTests/EDTPolicyTests.swift#L32) |
| D132 | EDT data path: a real ICA session over EDT from the host; measured against TCP; HTML closed | [EDTConnection](../Sources/ICAKit/EDT/EDTConnection.swift#L3), `0436d75` |
| D133 | Security: the remaining lows (sign-out, "not encrypted" line, helper broker, logs, PDFs, ad-hoc runtime) | — |
| D134 | H.264 rendering probe (backlog 1.4, blocked on the lab policies) and audio end to end (backlog 1.6) | [AudioProbe](../Sources/icactl/AudioProbe.swift#L4), `46d8e4a` |
| D135 | EDT: bulk test, path MTU, pacing, congestion control, start race; EDT beats TCP under delay and loss | [EDTConnection](../Sources/ICAKit/EDT/EDTConnection.swift#L9), [EDTTests](../Tests/ICAKitTests/EDTTests.swift#L272), `8d7808e` |
| D136 | Gateway sign-out verified live [redacted] (renumbered from a duplicate D134) | — |
| D137 | User manual with screenshots, regenerated per release | — |
| D138 | Microphone: what the stock client does differently (backlog 1.6), from references | [AudioEngine](../Sources/ICAKit/Audio/AudioEngine.swift#L159) |
| D139 | Full desktop sessions in one window (backlog 1.5) | [WindowModel](../Sources/ICAKit/TWI/WindowModel.swift#L457), [DesktopWindowTests](../Tests/ICAKitTests/DesktopWindowTests.swift#L5), `523e226` |
| D140 | GDT throughput: the 0.2 MB/s is the VDA's pacing, not a bandwidth policy; one Read in flight (backlog 1.8) | [ClipboardFiles](../Sources/ICAViewer/ClipboardFiles.swift#L73), `3d5d887` |
| D141 | Keyboard layout sync: the Mac's input source at logon, text for printable keys after a switch; HTML final | [KeyMap](../Sources/ICAKit/KeyMap.swift#L4), [KeyTranslatorTests](../Tests/ICAKitTests/KeyTranslatorTests.swift#L5), `e8ac414` |
| D142 | Four client bugs from VM scenarios | — |
| D143 | H.264 vs lossless Thinwire verified in the lab; full-screen desktop seen (backlogs 1.4, 1.5) | `1d781f0` |
| D144 | Additional CA trust alongside the system store (backlog 1.12) | [ExtraTrust](../Sources/ICAKit/ExtraTrust.swift#L5), [ExtraTrustTests](../Tests/ICAKitTests/ExtraTrustTests.swift#L6), `1d781f0` |
| D145 | Microphone: CTXCAM version 4 tried; the session's input device exists but cannot be opened (backlog 1.6) | [AudioEngine](../Sources/ICAKit/Audio/AudioEngine.swift#L156), [AudioTests](../Tests/ICAKitTests/AudioTests.swift#L865), `79ed035` |
| D146 | TLS straight to the VDA verified with CGP (backlog 1.12) | — |
| D147 | Shared git index reset; commit hygiene rule for all agents | — |
| D148 | EDT over DTLS works against the VDA; 4.6–8 × TLS over TCP under delay and loss; inputsource guard | [EDTPolicy](../Sources/ICAKit/EDT/EDTPolicy.swift#L60), [EDTPolicyTests](../Tests/ICAKitTests/EDTPolicyTests.swift#L51), `e72194d` |
| D149 | Microphone: PCM capture offered; the device appears in the session but the VDA never opens it (backlog 1.6) | [AudioCapture](../Sources/ICAKit/Audio/AudioCapture.swift#L87), [AudioTests](../Tests/ICAKitTests/AudioTests.swift#L874), `77db8bf` |
| D150 | Multi-monitor desktop untestable here; reconnect test port proposed (backlogs 1.5, 1.7) | — |
| D151 | YUV 4:4:4: only the regions combination could be set; 4:4:4 H.264 not exercised yet (backlog 1.4) | — |
| D152 | First scheduled nightly; lab fault-injection cleared; open items for the morning | — |
| D153 | Three app bugs from the nightly: stale "Disconnected" row, notice app name, hold quit | — |
| D154 | YUV 4:4:4 with the entire-screen codec: the VDA sends still content losslessly, not as video (backlog 1.4) | — |
| D155 | 4:4:4 needs a client capability we do not send; 4:2:0 H.264 decode verified on moving content (backlog 1.4) | [ChromaMetric](../Sources/ICAKit/ChromaMetric.swift#L4), [ChromaMetricTests](../Tests/ICAKitTests/ChromaMetricTests.swift#L5), `7ce247b` |
| D156 | 0.8.0 prepared (RELEASING.md steps 1 to 4; not pushed) | — |
| D157 | 0.8.0 published; the public history rewritten once (the user's decision) | — |
| D158 | Microphone works: the VDA's per-user privacy consent was the blocker; version-4 per-device credits (backlog 1.6) | [AudioEngine](../Sources/ICAKit/Audio/AudioEngine.swift#L253), [AudioTests](../Tests/ICAKitTests/AudioTests.swift#L281), `dc14bad` |
| D159 | Microphone: the capture OPEN waits for the macOS prompt; uplink paced at the frame interval (backlog 1.6) | [AudioCaptureTests](../Tests/ICAKitTests/AudioCaptureTests.swift#L201), `ae337d6` |
| D160 | Keyboard: a composed Option is no Alt tap; shortcuts stay keys, letters by the session layout (S17) | [KeyTranslator](../Sources/ICAKit/KeyTranslator.swift#L45), [KeyTranslatorTests](../Tests/ICAKitTests/KeyTranslatorTests.swift#L5), `3eac30a` |
| D161 | The "stale Connection Center row" after Log Off was a test bug, not an app bug (S11) | — |
| D162 | Reconnect [redacted] instead of [redacted] was a test bug too: the script pressed the first Reconnect button (S11) | — |
| D163 | Microphone on by default from 0.9.0 (the user's decision); 0.9.0 prepared (RELEASING.md steps 1 to 4; not pushed) | [AudioSettings](../Sources/ICAKit/Audio/AudioSettings.swift#L4), [AudioTests](../Tests/ICAKitTests/AudioTests.swift#L785), `f44da69` |
| D164 | 0.9.0 published (the user's go) | — |
| D166 | Webcam works end to end: virtual camera in the VM, VDA checker, stock reference; no protocol fix needed (backlog 1.10, S19) | [WebcamSettings](../Sources/ICAKit/Webcam/WebcamSettings.swift#L4), `7bd789b` |
| D167 | Keyboard: dead keys composed by the Mac layout, + - , . shortcuts by Windows' virtual key, Emoji & Symbols inserts (S17) | [HelperMessages](../Sources/AppHostKit/HelperMessages.swift#L183), [KeyTranslatorTests](../Tests/ICAKitTests/KeyTranslatorTests.swift#L126), `1badf7b` |
| D168 | Webcam: 64-bit apps and Edge work with our generic camera; no PnP needed; the newest context wins after an app dies; camera default proposed (backlog 1.10, S19) | [WebcamEngine](../Sources/ICAKit/Webcam/WebcamEngine.swift#L27), [WebcamEngineTests](../Tests/ICAKitTests/WebcamEngineTests.swift#L235), `633487d` |
| D169 | Camera on by default (the user's decision on D168's proposal) (backlog 1.10, S19) | [WebcamSettings](../Sources/ICAKit/Webcam/WebcamSettings.swift#L3), [WebcamWireTests](../Tests/ICAKitTests/WebcamWireTests.swift#L132), `8bf4c34` |
| D170 | 0.10.0 prepared (RELEASING.md steps 1 to 4; not pushed); a reconnect can name Explorer after the launched app | — |
| D171 | 0.10.0 published (the user's go) | — |
| D172 | Dock names after a restart reconnect: re-announced apps are no guess, a guess never beats a remembered mapping | [AppNaming](../Sources/AppHostKit/AppNaming.swift#L162), [AppNamingTests](../Tests/AppHostKitTests/AppNamingTests.swift#L69), `8499e06`, `55cbb6d` |
| D173 | 0.10.1 fix release published (the user's go; manual and screenshots unchanged on request) | — |
| D174 | Homebrew tap [redacted], cask icaviewer (the user's go) | `4f4b2d8` |
| D175 | Security delta review 0.8.0 → 0.10.1 (OWASP ASVS, docs/security/asvs-review.md §8) | — |
| D176 | YUV 4:4:4 H.264 built and verified; H.265 not observable in the lab (backlog 2.2) | `d60e7bf`, `466185b` |
| D177 | EDT follows the ICA file (Off/Preferred/On), no setting; robustness for daily use | [EDTPolicy](../Sources/ICAKit/EDT/EDTPolicy.swift#L3), [EDTPolicyTests](../Tests/ICAKitTests/EDTPolicyTests.swift#L6), `466185b`, `69ff4bb` |
| D178 | Links from the session open in the Mac's default browser (host-to-client URL redirection, 0.11.0) | `06b0816`, `d74bfec` |
| D179 | The Mac's time zone in the session (caps 0x08/0x26) and the TLS version/cipher in the log (0.11.0) | `d60e7bf`, `06b0816` |
| D180 | Security delta review round 2 (D176–D179) and L-18 implemented (asvs-review §10) | — |
| D181 | 0.11.0 prepared (RELEASING.md steps 1 to 4; not pushed); cask ready for release-cask.sh | — |
| D182 | 0.11.0 published (the user's go) | — |
| D183 | Nightly S16 "no Notepad window": a leftover desktop session in its logon, not EDT; VM logoff checks the VDA | — |
| D184 | An expired sign-in is renewed silently, once for all requests; a 404 is no expiry; no accidental logoff | [SessionKeepAlive](../Sources/ICAKit/SessionKeepAlive.swift#L8), [SignInRenewalTests](../Tests/ICAKitTests/SignInRenewalTests.swift#L295), `092441f`, `da7b20d` |
| D185 | 0.11.1 fix release published (the user's go; no new screenshots) | — |
| D186 | Result panel of a background file download was dead; files now go to the Downloads folder when the clipboard changed | `dda2a06`, `2260ed9` |
| D187 | 0.11.2 fix release published (the user's go; no new screenshots) | — |
| D188 | Sign-in window title names the host; Tab walks the fields again | `dbd213f` |
| D189 | Remote app windows are borderless and square; switchers see them as before | [RemoteAppWindow](../Sources/AppHostKit/RemoteAppWindow.swift#L3), [RemoteAppWindowTests](../Tests/AppHostKitTests/RemoteAppWindowTests.swift#L5), `9e52e3a` |
| D190 | The gateway's web sign-in times out on idle time, not from the sign-in | [SessionKeepAlive](../Sources/ICAKit/SessionKeepAlive.swift#L5) |
| D191 | Keep-alive while a remote session is connected (the user's option B for D190) | [SessionKeepAlive](../Sources/ICAKit/SessionKeepAlive.swift#L3), `316781a` |
| D192 | Nightly edt "exit 1" with all checks passing: cleanup failure [redacted] | — |
| D193 | The keep-alive tested in the real app (VM scenario S32) [redacted] | `9549903` |
| D194 | Nightly S28 failure of 2026-11-21: a VDA reconnect stall, not D189; S28 made robust | — |
| D195 | 0.11.3 prepared (RELEASING.md steps 1 to 4 with new screenshots; not pushed) | — |
| D196 | 0.11.3 published (the user's go) | — |
| D197 | Session monitors start below the Mac menu bar | [ScalingTests](../Tests/ICAKitTests/ScalingTests.swift#L82), `ce2249f`, `94aa3fe` |
| D198 | 0.11.4 fix release published (the user's go; no new screenshots) | — |
| D199 | A screen that does not fit the session resizes it (Thinwire 0x1E), as the stock client does | [WDModules](../Sources/ICAKit/WD/WDModules.swift#L497), [ScalingTests](../Tests/ICAKitTests/ScalingTests.swift#L289), `e2f1b16`, `78d197d` |
| D200 | 0.11.5 fix release published (the user's go; no new screenshots) | — |
| D-ICON | App icon (from a forked side session; numbered apart to avoid a clash) | — |
