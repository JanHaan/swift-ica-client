# swift-ica-client

ICAViewer is an independent, native macOS client for published Windows apps delivered over the ICA
protocol (Citrix), written in Swift. Each remote window becomes a real Mac window, with its own Dock
icon and Cmd-Tab entry, so window switchers, Mission Control and Spaces treat it like a local app.

This is a personal interoperability project, built for and tested against one kind of environment
(StoreFront, optionally behind a NetScaler Gateway with nFactor, and Windows VDAs). It is not a
product and not a replacement for the official client. Expect gaps; see [Status](#status).

> **Not affiliated with Citrix.** Citrix, ICA, HDX, NetScaler and StoreFront are trademarks of
> Cloud Software Group, Inc. They are used here only to describe what this software
> interoperates with. This project contains no code from any Citrix product.

<p align="center">
  <img src="manual/images/desktop.png" width="720" alt="Remote Windows apps as native Mac windows">
</p>

## User manual

**[Read the user manual](manual/README.md)**, with screenshots, from installation to troubleshooting
(a PDF is attached to every release):

[Installation](manual/01-installation.md) ·
[Signing in](manual/02-signing-in.md) ·
[The launcher](manual/03-launcher.md) ·
[Remote apps](manual/04-remote-apps.md) ·
[Clipboard](manual/05-clipboard.md) ·
[Client drives](manual/06-drives.md) ·
[Printing](manual/07-printing.md) ·
[Audio, microphone, webcam](manual/08-audio-video.md) ·
[Displays](manual/09-displays.md) ·
[Connection Center](manual/10-connection-center.md) ·
[Reconnect](manual/11-reliability.md) ·
[Settings](manual/12-settings.md) ·
[Report a Problem](manual/13-report-a-problem.md) ·
[Troubleshooting](manual/14-troubleshooting.md) ·
[Shortcuts](manual/15-shortcuts.md) ·
[Privacy and security](manual/16-privacy-security.md)

| Launcher | Settings | Connection Center |
|---|---|---|
| <img src="manual/images/launcher.png" width="300" alt="Launcher"> | <img src="manual/images/settings-devices.png" width="330" alt="Settings, Devices pane"> | <img src="manual/images/center.png" width="330" alt="Connection Center"> |

The screenshots come from a test lab (macOS VM, example user and apps).

## What it does (0.11.5)

- **Sign in** through a gateway (user name, password, one-time code) or to a StoreFront store
  directly; optional Keychain storage with Touch ID; Sign Out.
- **Seamless apps** as native windows with square corners, as on Windows, several apps in one session, a
  published desktop in one window, the launcher on ⌃⌥⌘L.
- **Sessions survive trouble:** short network drops, automatic reconnect after longer ones, a sign-in
  kept alive while a session is connected, a Connection Center to reconnect, disconnect or log off, and a notice for features the server blocks.
- **Clipboard:** text, images, rich text, and files and folders both ways (large copies with progress).
- **Client drive, PDF printing, audio playback, the microphone and the webcam** (both on by default; used
  only while a remote app records or uses the camera, after macOS asks once), Retina-sharp display, keyboard
  layout of the Mac with dead keys and the emoji picker.
- **Links** in remote apps open in the Mac's browser, the session follows the **Mac's time zone**, full colour
  (YUV 4:4:4) on Apple silicon, and **HDX over UDP** (EDT) on direct connections, each as the server's
  settings allow.
- A Mac-style interface (Settings panes, menus, VoiceOver), English and German, and a scrubbed
  **Report a Problem** (Help menu): nothing is sent unless you submit it, and you see exactly what it
  contains first.

## Status

Verified live means run against a test lab. See [FEATURES.md](FEATURES.md) for the comparison with
the official clients.

- **Not verified by hand:** the automatic reconnect after a long outage has
  not been tried on a real Wi-Fi drop, and a keyboard layout switch has been checked in a test
  VM, not by hand.
- **Limits:** a published desktop has a fixed size and one screen; HTML on the clipboard is filtered by
  the server; large copies are slow where the server paces file transfers; HDX over UDP works on direct
  connections only, not through a gateway.
- **Not implemented:** SAML, smart card and FIDO2 sign-in, USB devices, links from the Mac into the session,
  Teams optimization, press-and-hold accents and Mac input methods (Chinese, Japanese, Korean).

## Requirements

- macOS 14 or later (Swift 6 toolchain, Xcode 16 or newer, to build from source).
- A StoreFront store, directly or behind a NetScaler Gateway with an ExplicitForms nFactor policy.

## Install

Download `swift-ica-client-<version>.dmg` from the
[Releases](https://github.com/JanHaan/swift-ica-client/releases) page, open it and drag ICAViewer
to Applications. It is a universal binary (Apple silicon and Intel), signed with a Developer ID and
notarized by Apple. Each release lists the DMG's SHA-256.

Or install it with [Homebrew](https://brew.sh):

```sh
brew install --cask janhaan/tap/icaviewer
brew upgrade --cask icaviewer             # update (quit ICA Viewer first)
brew uninstall --zap --cask icaviewer     # remove the app, settings, logs and caches
```

ICA Viewer does not check for updates by itself. The manual's
[installation chapter](manual/01-installation.md) has the details.

## Reporting problems

Use **Help > Report a Problem…** in the app ([how it works](manual/13-report-a-problem.md)). Issues are
public, so check the preview before you submit. ICAViewer also keeps a local log in
`~/Library/Logs/ICAViewer`, readable only by you and not scrubbed; set `ICA_LOG_FILE=0` to turn it off.

## Cross-platform gate

The Swift app still builds with Xcode alone. The shared core under
`rust/` includes a pure launch planner. Use Nix with flakes
on both hosts. The repository locks nixpkgs and Cargo dependencies.
The gate needs crates.io access for HTTPS, XML, JSON and Unicode segmentation, which lets Rust
count ticket characters like Swift even when they contain combining marks.
For a clean local Rust build and test of the committed tree, run
`scripts/rust-gate mac` on macOS or `scripts/rust-gate linux` on NixOS.

The Mac worker also builds a temporary Rust library and runs
`rustPlannerIntegration` against it in the exported source tree. Swift
owns both buffers and compares Rust results byte for byte with ICAKit.
Only the test loads the library. Ordinary `swift test` skips this check
without the worker's `ICA_TEST_PLANNER` path.

Compare routing with `swift test --filter sharedLaunchRouting` on macOS
and `cargo test --locked --manifest-path rust/Cargo.toml --test launch`
in the Nix shell. Both check `rust/tests/launch.txt`. Each row supplies
unique comma-separated launch fields, explicit environment switches (empty
for baseline), and one expected result. Use synthetic data only. Test
failures can display ticket and password fields. To check the comparison,
change the expected route for `plain` to `gateway`, rerun both commands
and restore the row. Both tests should fail on `plain`.

On NixOS the worker preserves a nonempty `https_proxy` for the locked
Cargo fetch. It suppresses download diagnostics to keep proxy details out
of logs, then unsets the variable and builds and tests offline. Configure
the proxy on the worker only. The Mac and hosted lanes keep their usual
isolated environment.

For promotion, check out the reviewed candidate on a trusted NixOS
worker and run `scripts/rust-gate linux > linux.pass 2> linux.log`
with both files outside the checkout (use absolute paths). Keep the
log and transfer the successful command's single stdout line unchanged (including its final LF)
to `.scratch/linux.pass` in the Mac worktree. Create that directory with
`mkdir -p .scratch`. The record relies on trusted transport and operator
identity. It has no signature. Compare the tree with
`git rev-parse 'HEAD^{tree}'` on both hosts. Run `python3 scripts/item.py gate ITEM`
on the Mac. Missing or different tree evidence stops the gate.
GitHub Actions runs the same Rust build on hosted Linux and macOS.
Its separate hosted result is ineligible for local promotion.

## Build and run

```sh
swift build
swift test
scripts/bundle.sh            # release build wrapped as .build/ICAViewer.app
open .build/ICAViewer.app
```

`bundle.sh` signs ad hoc by default. With a provisioning profile at
`signing/ICAViewer.provisionprofile` it signs with your Apple Development identity and the
Keychain entitlements, which enables Keychain-enforced Touch ID protection
(`scripts/fetch-profile.sh` describes how to obtain one; profiles never go into git). Set your own
team in `signing/project.yml`.

The app version comes from the `VERSION` file (`ICA_VERSION` overrides it); the build number is the git
commit count, and the About panel also shows the short commit hash.

On first start ICAViewer asks for the gateway URL and your credentials.

`scripts/make-dmg.sh [version]` builds a universal release DMG into `.build/dist/` (ad hoc signed by
default; with `ICA_SIGN=developer-id ICA_NOTARY_PROFILE=<notarytool keychain profile>` it signs with
your Developer ID, notarizes and staples).

## Command-line tool

`icactl` drives the same library without a UI, mainly for testing:

```sh
swift run icactl login                  # gateway logon, cookies saved in .session/
swift run icactl session "<resource>"   # headless session, captures channel data to .session/
swift run icactl droptest "<resource>"  # session with one forced link drop and a resume
```

Configuration for automated runs comes from a `.env` file in the package root (git-ignored):

```sh
CITRIX_GATEWAY_URL=https://gateway.example.com
CITRIX_USERNAME=...
CITRIX_PASSWORD=...
CITRIX_TOTP_SECRET=...      # base32; optional, otherwise you are prompted for the passcode
CITRIX_DOMAIN=...           # optional
```

`.session/` holds cookies, launch files and captures. It is git-ignored and must never be shared:
it contains session tickets and screen content.

## Direct store planning

Build the helper in the pinned shell with
`cargo build --locked --manifest-path rust/Cargo.toml --bin direct`
using the default target directory. From this trusted checkout, run
`python3 linux/direct.py` on Linux or `swift run icactl direct-plan` on Mac.
Enter the full HTTPS Receiver for Web site URL with its store path,
the username (use `DOMAIN\user` for a domain selector) and the password
at the terminal prompts. Select a resource by number. The command confirms
a direct plan and exits before session setup. Existing Mac sign-in and
gateway paths are unchanged.

This experimental path requires a trusted certificate, a standard single
password form and relative Resources launch paths. The maintainer verified
sign-in, resource selection and launch planning against a live store on
Linux. Mac direct planning has synthetic coverage only. The platform worker
builds a scripted Rust store and tests the Python picker on both platforms
and the Swift picker on Mac.

## Experimental Linux interactive session

On a trusted network, build the helper as above and run
`nix develop .#wayland -c python3 linux/direct.py --connect`.
The same prompts now lead to a single GTK window. Type and click in the
window once the first image arrives. Close it to disconnect. This does
not request Windows logoff. A network EOF without a protocol close is
reported as a failed session.

The helper follows the direct ICA file. It supports raw TCP, a fresh CGP
channel, and TLS with CGP or unauthenticated SOCKS5. TLS validates the
planned host against system roots. A store can also request **plain TCP**.
Basic ICA encryption is only obfuscation. An HTTPS store alone does not
protect that session.

The current subset uses a fixed 1024 × 768 GDI Thinwire surface, physical
PC keys and three mouse buttons. If the launch file omits a usable
keyboard layout, the helper assumes German. A WD reset blanks the window
and suspends input until a new image arrives. The helper allows up to
three resets, with 20 seconds to renegotiate and 90 seconds for the
first image after negotiation. It handles uncompressed WD traffic and
zero-power V3 framing. Servers requiring compression, video, other
drawing orders or extra channels can end the session. There is no
reconnect, seamless integration, clipboard or audio on this path.
Raw indexed bitmaps, cached regions and palette changes are supported.
Pattern brushes use their first pixel as a solid colour. Compressed
indexed bitmaps remain unsupported. A live Linux retry reached Thinwire
drawing and stopped at a cached bitmap (0xA1) before the first image.
Synthetic tests now match Swift when a final RLE fill or copy extends
past the bitmap edge. Live display and input remain unverified.

If the helper reports `Direct session failure`, share only that line
and whether `READY` appeared. The line gives the phase, protocol progress,
layer and reason. It may include a protocol command opcode and WD framing.
For example, `phase=first-image` with `progress=thinwire-draw` means
Thinwire accepted its initialization and the helper still awaited pixels.
`peer-eof` indicates that the peer closed the stream without a protocol
close. Do not send the terminal transcript, ICA file or any session data.

For a network-free check, build
`cargo build --locked --manifest-path rust/Cargo.toml --example web` in
the pinned shell. Then run
`nix develop .#wayland -c python3 linux/direct.py --synthetic`.
This selects the synthetic Editor automatically. Its in-memory peer
decodes input from the helper and sends Thinwire updates. A letter key
changes the left half and a click changes the right half. Close the
window and check for `Direct session closed`. This exercises the session
pipeline without testing a real server or network.

The platform worker also tests real sockets on loopback with synthetic
peers. Its pinned shell uses OpenSSL to create temporary certificates
for the test process. The tests cover TCP and TLS, with and without CGP,
including rejection of untrusted and mismatched certificates. They
exercise the GTK message and input code without opening a window.

## Offline Wayland demo

On Linux with a Wayland compositor, run
`nix develop .#wayland -c python3 linux/shell.py` from the repository root.
Choose **Open colour bars** with Space or a click. A second window replaces
the picker. Check for blue on the left and amber on the right, tap a
lowercase letter once and click the bars. The counters should each read one. Escape or
the window close button exits. Repeats and modifier presses count too.
The terminal prints event names and DRAW for each repaint of the frame.
The demo uses synthetic data and needs no account or running server.

Run `python3 -m unittest discover -s scripts/tests -p test_linux_shell.py`
to check ordering and teardown without GTK or a display.

## Layout

| Path | Contents |
|---|---|
| `Sources/ICAKit` | Gateway/store client, TLS, CGP, Winstation driver, Thinwire, TWI |
| `Sources/ICAViewer` | AppKit app: login, settings, remote windows, input |
| `Sources/icactl` | Command-line tool |
| `Tests/ICAKitTests` | Unit tests and offline end-to-end tests |
| `scripts`, `signing` | App bundling and code signing |

## How this was made

The protocol knowledge was obtained for interoperability under Art. 6 of Directive 2009/24/EC
(§69e of the German Copyright Act), from a lawfully obtained client, from public documentation, and
from observing the author's own sessions. The implementation was written independently from
those notes. The notes themselves are not published.

## License

Dual-licensed under [MIT](LICENSE-MIT) or [Apache-2.0](LICENSE-APACHE), at your option. See
[LICENSE](LICENSE).
