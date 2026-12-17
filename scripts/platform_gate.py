"""Require both platform results for this tree before the Swift gate."""

import subprocess
from pathlib import Path


def require_pass(path, platform, tree):
    expected = f"rust {platform} {tree} passed\n".encode()
    if not path.is_file() or path.read_bytes() != expected:
        raise SystemExit(f"Missing or invalid {platform} evidence for {tree} at {path}. "
                         "See README.md for the cross-platform gate.")
    print(expected.decode(), end="", flush=True)


if __name__ == "__main__":
    candidate = subprocess.check_output(["git", "rev-parse", "HEAD^{tree}"], text=True).strip()
    require_pass(Path(".scratch/linux.pass"), "linux", candidate)
    subprocess.run(["scripts/rust-gate", "mac"], check=True)
