"""Require both platform results for this tree before the Swift gate."""

import subprocess
import sys
from pathlib import Path


def require_pass(record, platform, tree):
    expected = f"rust {platform} {tree} passed\n".encode()
    if record != expected:
        raise SystemExit(f"Missing or invalid {platform} evidence for {tree}. "
                         "See README.md for the cross-platform gate.")
    print(expected.decode(), end="", flush=True)


if __name__ == "__main__":
    candidate = subprocess.check_output(["git", "rev-parse", "HEAD^{tree}"], text=True).strip()
    lane = "hosted" if sys.argv[1:] == ["--hosted"] else "linux"
    path = Path(f".scratch/{lane}.pass")
    require_pass(path.read_bytes() if path.is_file() else None, lane, candidate)
    require_pass(subprocess.check_output(["scripts/rust-gate", "mac"]), "mac", candidate)
