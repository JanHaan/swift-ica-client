# Orientation

Everything a fresh reader, or a fresh session, needs before touching
anything. How work is done and checked is in
[docs/process.md](docs/process.md); what is left to do is in
[ROADMAP.md](ROADMAP.md).

## What this is

ICAViewer presents published Windows apps as native macOS windows. See [README](README.md) for setup and limitations.

## The design, in one page

ICAKit implements the protocol, ICAViewer presents windows and AppHostKit supports per-app Dock identities. See Package.swift for target boundaries.

The migration starts at 0.11.5 (e2f1b16). See the [architecture guide](docs/architecture.md) and [historical decision index](docs/legacy-decisions.md) for the original evidence and its limits.
