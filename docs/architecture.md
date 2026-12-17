# How ICAViewer 0.11.5 works

This is a historical guide to the Swift implementation at `e2f1b16`.
The [decision index](legacy-decisions.md) preserves the old numbering.
The current [specification](../SPEC.md) governs changes. Turn numbers below
refer to Hubbish session `8bbfcbd1-7dde-4c0d-9001-4838f6ff8157`.
The Hubbish transcript and original Mac revision are private sources outside
this Git history. The reports there describe past observations. They are not fresh test runs.

## Follow one application launch

1. **Discover and launch.** [NativeStore](../Sources/ICAKit/NativeStore.swift)
   and [StoreFrontLogon](../Sources/ICAKit/StoreFrontLogon.swift) support direct
   StoreFront. [Gateway](../Sources/ICAKit/Gateway.swift) handles the gateway path.
   Keep the store login separate from the connection selected by the returned
   [ICA file](../Sources/ICAKit/ICAFile.swift). A direct login alone does not
   determine session framing. See [direct store tests](../Tests/ICAKitTests/StoreFrontDirectTests.swift).
2. **Select the transport.** [ConnectPlan](../Sources/ICAKit/WD/ConnectPlan.swift)
   distinguishes the destination, TLS and framing. Direct sessions can use raw
   ICA or CGP for session reliability. Gateway connections can use CGP or SOCKS.
   Preserve the distinction between an opaque ticket and a host address.
   [EDT policy tests](../Tests/ICAKitTests/EDTPolicyTests.swift) cover the UDP choice.
3. **Reuse a session when appropriate.** A second app launch exposed a failure
   when a second connection was attempted (turn 36, D51).
   [SessionSharing](../Sources/ICAKit/Control/SessionSharing.swift) compares the
   endpoint, exact TWI mode and nonempty opaque sharing key. Desktops never
   share. Keep the key out of logs. A failed shared launch must not blindly
   open a second connection. See [control tests](../Tests/ICAKitTests/ControlTests.swift).
4. **Negotiate and dispatch.** Follow [ICASession](../Sources/ICAKit/WD/ICASession.swift),
   [WinstationDriver](../Sources/ICAKit/WD/WinstationDriver.swift) and
   [Channels](../Sources/ICAKit/Channels.swift). Compare the negotiated modules,
   outgoing messages and event order with [WD tests](../Tests/ICAKitTests/WDTests.swift).
   A successful connection alone says little about an individual channel.

## State that survives individual messages

| Area | Behavior worth preserving | Evidence |
| --- | --- | --- |
| Recovery | A short interruption can resume CGP. Once reliability gives up, the tested deployment could reconnect by relaunching the resource through the store. Keep that site-specific finding separate from universal protocol rules. | [CGP resume](../Tests/ICAKitTests/CGPResumeEndToEndTests.swift), [AutoReconnect](../Sources/ICAKit/AutoReconnect.swift) (D18, D84, D86). Turn 177 traced a misleading failure to a stale disconnected lab session. |
| Graphics | Thinwire INIT establishes size, depth, cache limits and capabilities. H.264 frames may coexist with lossless overlays. Preserve ordered cache and framebuffer updates across commands. | [Engine](../Sources/ICAKit/Thinwire/ThinwireEngine.swift), [graphics tests](../Tests/ICAKitTests/ThinwireTests.swift), [H.264 tests](../Tests/ICAKitTests/ThinwireH264Tests.swift). |
| Windows | A remote window can acquire its title or owner late. Distinguish popup ownership, visibility and destruction from the local process that presents it. | [Window model tests](../Tests/ICAKitTests/TWIWindowModelTests.swift), [gesture tests](../Tests/ICAKitTests/TWILocalGestureTests.swift). |
| Application identity | A reconnect re-announces running apps. Guessing that the first one was just launched mislabels Dock entries. Remembered mappings take precedence. | Turn 52 describes helper handover. Turn 182 reports twelve restart cycles after D172. See [naming tests](../Tests/AppHostKitTests/AppNamingTests.swift) and `55cbb6d`. |
| Clipboard | A local copy unseen by polling when the remote list arrives is older. A local copy made during the fetch wins. A file offer and image data are distinct even when the file is a screenshot. | Turns 41 and 90, [ordering tests](../Tests/ICAKitTests/ClipboardOrderingTests.swift), [file bridge tests](../Tests/ICAKitTests/ClipboardFileBridgeTests.swift). |

## Two display regressions that look similar

**Unclickable top bars** (turn 205, D197, `94aa3fe`). A full-screen remote
window could put its controls behind the Mac menu bar. Advertise the usable
monitor geometry to Windows. The desktop backend knows about reserved space.

**Windows stranded after a resolution change** (turn 207, D199, `78d197d`).
Fitting new monitors inside a stale session could squeeze one to a sliver.
When the layout cannot fit, renegotiate session size. The monitor capability
in the resize request matters even with one monitor. Omitting it produced an
INIT with the old size. Compare [geometry tests](../Tests/ICAKitTests/ScalingTests.swift),
[wire tests](../Tests/ICAKitTests/WDTests.swift) and [module encoding](../Sources/ICAKit/WD/WDModules.swift).

## Reading the evidence for a port

A useful comparison boundary is the ordered sequence of input messages,
outbound messages, state changes and presentation events. Keep platform
effects such as the Mac helper process, keyboard layout, display work area
and video decoder on the other side of that boundary. This is a porting
suggestion, not a claim that ICAKit is already platform independent.

[Thinwire replay](../Tests/ICAKitTests/ThinwireReplayTests.swift) returns
without exercising a capture when private files are absent. Record whether
a replay actually consumed data. Use synthetic inputs for shared fixtures.
Keep session files, tokens, screenshots and clipboard contents private.
