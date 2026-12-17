#!/usr/bin/env python3
"""Run checks and commands on other machines over SSH from one host.

    remote.py list
    remote.py check HOST
    remote.py sync HOST [--name TAG] [--rev REV]
    remote.py run HOST [--sync] [--name TAG] [--rev REV] [--cwd DIR] [--timeout SEC] -- CMD ...
    remote.py clean HOST [--name TAG | --all]

Agents stay on one host; other machines (macOS, a board rig, another
architecture) are configured under `[hosts.<name>]` in the untracked
`process.local.toml` and reached over plain SSH.  `--sync` pushes the
local commit to a temporary ref on the remote checkout using Git's delta
packfile transfer, checks it out detached in a sibling worktree there,
verifies the commit hash, and runs the command inside it with the remote
exit status preserved.
"""

from __future__ import annotations

import argparse
import os
import re
import shlex
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import projectlib as lib  # noqa: E402
from projectlib import git  # noqa: E402


class RemoteError(RuntimeError):
    """A configuration, SSH or remote-sync failure."""


def main_checkout(cwd: Path) -> Path:
    return Path(git("worktree", "list", "--porcelain", cwd=cwd).splitlines()[0].split(" ", 1)[1])


def load_hosts(cwd: Path) -> tuple[Path, dict]:
    root = main_checkout(cwd)
    config = lib.load_config(root, local=True)
    hosts = config.get("hosts", {})
    if not isinstance(hosts, dict):
        raise RemoteError("[hosts] in process.local.toml must be a table of named hosts")
    return root, hosts


def get_host(hosts: dict, name: str) -> dict:
    if name not in hosts or not isinstance(hosts[name], dict):
        known = ", ".join(sorted(hosts)) or "none"
        raise RemoteError(
            f"unknown host `{name}` (configured in process.local.toml: {known}); "
            "copy process.local.toml.example to configure [hosts.<name>]"
        )
    host = dict(hosts[name])
    if not host.get("ssh"):
        raise RemoteError(f"[hosts.{name}] lacks `ssh` (the SSH destination or ~/.ssh/config alias)")
    return host


def ssh_argv(host: dict) -> list[str]:
    binary = shlex.split(host.get("ssh_command", "ssh"))
    extra = host.get("ssh_args", [])
    if isinstance(extra, str):
        extra = shlex.split(extra)
    return [*binary, "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", *extra]


def expand_tilde_sh(path: str) -> str:
    """Shell snippet assigning `$p` with leading `~` expanded on the remote host."""
    return (
        f"p={shlex.quote(path)}; "
        "case \"$p\" in '~/'*) p=\"$HOME/${p#'~/'}\" ;; '~') p=\"$HOME\" ;; esac"
    )


def sanitize_tag(raw: str) -> str:
    tag = re.sub(r"[^a-zA-Z0-9._-]+", "-", raw).strip("-")
    if not tag:
        raise RemoteError(f"invalid remote worktree tag: {raw!r}")
    return tag


def default_tag(cwd: Path, commit: str) -> str:
    branch = git("branch", "--show-current", cwd=cwd, check=False)
    return sanitize_tag(branch) if branch else f"detached-{commit[:12]}"


def run_ssh(host: dict, remote_script: str, *, capture: bool = False, timeout: float | None = None) -> subprocess.CompletedProcess:
    cmd = [*ssh_argv(host), host["ssh"], remote_script]
    try:
        return subprocess.run(cmd, text=True, capture_output=capture, timeout=timeout)
    except subprocess.TimeoutExpired:
        raise RemoteError(f"SSH command on {host['ssh']} timed out after {timeout:g}s") from None
    except OSError as exc:
        raise RemoteError(f"failed to start SSH ({cmd[0]}): {exc}") from None


def require_checkout(name: str, host: dict) -> str:
    checkout = host.get("checkout", "")
    if not checkout:
        raise RemoteError(f"[hosts.{name}] lacks `checkout` (the repository path on {host['ssh']})")
    return checkout


def sync_commit(cwd: Path, name: str, host: dict, rev: str, tag: str | None) -> tuple[str, str, str]:
    """Push `rev` to `refs/remote-run/<tag>` on `host:checkout` and check it out
    detached in `<checkout>-remote-<tag>`.  Returns `(commit, tag, remote_worktree)`."""
    checkout = require_checkout(name, host)
    commit = git("rev-parse", "--verify", f"{rev}^{{commit}}", cwd=cwd)
    tag = sanitize_tag(tag) if tag else default_tag(cwd, commit)
    ref = f"refs/remote-run/{tag}"

    env = os.environ.copy()
    env["GIT_SSH_COMMAND"] = " ".join(shlex.quote(part) for part in ssh_argv(host))
    target = f"{host['ssh']}:{checkout}"
    pushed = subprocess.run(
        ["git", "push", "--force", "--no-verify", target, f"{commit}:{ref}"],
        cwd=cwd, text=True, capture_output=True, env=env,
    )
    if pushed.returncode != 0:
        detail = (pushed.stderr or pushed.stdout).strip()
        raise RemoteError(f"git push to {target} ({ref}) failed: {detail}")

    script = (
        "set -eu; "
        f"{expand_tilde_sh(checkout)}; "
        f"wt=\"${{p}}-remote-{tag}\"; "
        "if [ ! -d \"$p/.git\" ] && [ ! -f \"$p/.git\" ]; then "
        "echo \"remote checkout is not a git repository: $p\" >&2; exit 2; fi; "
        "if [ -d \"$wt\" ]; then "
        f"git -C \"$wt\" checkout --detach --force {shlex.quote(commit)} >/dev/null 2>&1; "
        "git -C \"$wt\" clean -fdx >/dev/null 2>&1; "
        "else "
        f"git -C \"$p\" worktree add --detach \"$wt\" {shlex.quote(commit)} >/dev/null 2>&1; "
        "fi; "
        "got=$(git -C \"$wt\" rev-parse HEAD); "
        f"if [ \"$got\" != {shlex.quote(commit)} ]; then "
        f"echo \"remote HEAD $got does not match {commit}\" >&2; exit 3; fi; "
        "printf '%s\\n' \"$wt\""
    )
    result = run_ssh(host, script, capture=True)
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip()
        raise RemoteError(f"remote worktree setup on {name} failed: {detail}")
    remote_wt = result.stdout.strip().splitlines()[-1]
    return commit, tag, remote_wt


def cmd_list(cwd: Path, _args) -> int:
    _root, hosts = load_hosts(cwd)
    if not hosts:
        print("no remote hosts configured; copy process.local.toml.example to process.local.toml and add [hosts.<name>]")
        return 0
    for name in sorted(hosts):
        host = hosts[name]
        if not isinstance(host, dict):
            continue
        ssh = host.get("ssh", "(missing ssh)")
        checkout = host.get("checkout", "(no checkout)")
        print(f"{name:<14} {ssh:<24} {checkout}")
    return 0


def cmd_check(cwd: Path, args) -> int:
    _root, hosts = load_hosts(cwd)
    host = get_host(hosts, args.host)
    checkout = host.get("checkout", "")
    if checkout:
        script = (
            "set -eu; "
            f"{expand_tilde_sh(checkout)}; "
            "if [ ! -d \"$p\" ]; then echo \"missing checkout: $p\" >&2; exit 2; fi; "
            "head=$(git -C \"$p\" rev-parse --short HEAD 2>/dev/null || echo 'not-a-git-repo'); "
            "printf '%s %s\\n' \"$p\" \"$head\""
        )
    else:
        script = "printf 'ok\\n'"
    result = run_ssh(host, script, capture=True, timeout=args.timeout)
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip()
        raise RemoteError(f"check {args.host} ({host['ssh']}) failed: {detail}")
    print(f"{args.host} ({host['ssh']}): {result.stdout.strip()}")
    return 0


def cmd_sync(cwd: Path, args) -> int:
    _root, hosts = load_hosts(cwd)
    host = get_host(hosts, args.host)
    commit, tag, remote_wt = sync_commit(cwd, args.host, host, args.rev, args.name)
    print(f"{args.host}: synced {commit[:12]} (tag {tag}) into {remote_wt}")
    return 0


def cmd_run(cwd: Path, args) -> int:
    _root, hosts = load_hosts(cwd)
    host = get_host(hosts, args.host)
    command_parts = list(args.cmd)
    if command_parts and command_parts[0] == "--":
        command_parts = command_parts[1:]
    if not command_parts:
        raise RemoteError("no command given; pass `-- COMMAND ...`")
    command = command_parts[0] if len(command_parts) == 1 else " ".join(shlex.quote(c) for c in command_parts)

    remote_cwd = args.cwd
    if args.sync:
        commit, _tag, remote_wt = sync_commit(cwd, args.host, host, args.rev, args.name)
        print(f"remote.py: synced {commit[:12]} to {args.host}:{remote_wt}", file=sys.stderr)
        if not remote_cwd:
            remote_cwd = remote_wt
    elif not remote_cwd:
        remote_cwd = host.get("checkout", "")

    parts = []
    if remote_cwd:
        parts.append(f"{expand_tilde_sh(remote_cwd)} && cd \"$p\"")
    if host.get("env"):
        parts.append(host["env"])
    parts.append(command)
    script = " && ".join(parts)

    try:
        result = run_ssh(host, script, capture=False, timeout=args.timeout)
    except RemoteError as err:
        if "timed out" in str(err):
            print(f"remote.py: {err}", file=sys.stderr)
            return 124
        raise
    return result.returncode


def cmd_clean(cwd: Path, args) -> int:
    _root, hosts = load_hosts(cwd)
    host = get_host(hosts, args.host)
    checkout = require_checkout(args.host, host)
    if args.all:
        script = (
            "set -eu; "
            f"{expand_tilde_sh(checkout)}; "
            "for ref in $(git -C \"$p\" for-each-ref --format='%(refname)' refs/remote-run/); do "
            "  tag=${ref#refs/remote-run/}; "
            "  wt=\"${p}-remote-${tag}\"; "
            "  if [ -d \"$wt\" ]; then git -C \"$p\" worktree remove --force \"$wt\" >/dev/null 2>&1 || rm -rf \"$wt\"; fi; "
            "  git -C \"$p\" update-ref -d \"$ref\"; "
            "  printf 'removed %s\\n' \"$tag\"; "
            "done; "
            "git -C \"$p\" worktree prune"
        )
    else:
        commit = git("rev-parse", "HEAD", cwd=cwd)
        tag = sanitize_tag(args.name) if args.name else default_tag(cwd, commit)
        script = (
            "set -eu; "
            f"{expand_tilde_sh(checkout)}; "
            f"wt=\"${{p}}-remote-{tag}\"; "
            "if [ -d \"$wt\" ]; then git -C \"$p\" worktree remove --force \"$wt\" >/dev/null 2>&1 || rm -rf \"$wt\"; fi; "
            f"git -C \"$p\" update-ref -d {shlex.quote('refs/remote-run/' + tag)} >/dev/null 2>&1 || true; "
            "git -C \"$p\" worktree prune; "
            f"printf 'removed %s\\n' {shlex.quote(tag)}"
        )
    result = run_ssh(host, script, capture=True)
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip()
        raise RemoteError(f"clean on {args.host} failed: {detail}")
    out = result.stdout.strip()
    print(out or f"{args.host}: nothing to clean")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("list", help="list configured SSH hosts from process.local.toml")

    p = sub.add_parser("check", help="verify SSH reachability and remote checkout")
    p.add_argument("host")
    p.add_argument("--timeout", type=float, default=30.0)

    p = sub.add_parser("sync", help="push a commit and check it out in a detached remote worktree")
    p.add_argument("host")
    p.add_argument("--name", help="remote worktree tag (default: current branch name)")
    p.add_argument("--rev", default="HEAD", help="local revision to sync (default: HEAD)")

    p = sub.add_parser("run", help="run a command on a remote host over SSH")
    p.add_argument("host")
    p.add_argument("--sync", action="store_true", help="sync local commit into a detached remote worktree first")
    p.add_argument("--name", help="remote worktree tag when using --sync")
    p.add_argument("--rev", default="HEAD", help="local revision when using --sync (default: HEAD)")
    p.add_argument("--cwd", help="working directory on the remote host")
    p.add_argument("--timeout", type=float, default=None, help="timeout in seconds")
    p.add_argument("cmd", nargs="*", help="command to run (pass after --)")

    p = sub.add_parser("clean", help="remove temporary remote worktree(s) and refs")
    p.add_argument("host")
    p.add_argument("--name", help="remote worktree tag to remove (default: current branch)")
    p.add_argument("--all", action="store_true", help="remove every remote-run worktree and ref")

    argv = sys.argv[1:]
    trailing: list[str] = []
    if "--" in argv:
        idx = argv.index("--")
        argv, trailing = argv[:idx], argv[idx + 1:]
    args = parser.parse_args(argv)
    if args.command == "run" and trailing:
        args.cmd = [*args.cmd, *trailing]
    try:
        return globals()["cmd_" + args.command](Path.cwd(), args)
    except (RemoteError, lib.GitError, lib.ConfigError) as err:
        print(f"remote.py: {err}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
