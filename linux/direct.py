"""Terminal resource picker for direct StoreFront planning and launch."""
import argparse
import getpass
from pathlib import Path
import subprocess
import sys
import warnings

if __package__:
    from . import interactive
else:
    import interactive


def pick(command, site, user, password, select, *, connect):
    request = dict(site=site, user=user, password=password)
    if connect:
        display = interactive.wayland()
        request["interactive"] = True
    with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
        try:
            interactive.send(child.stdin, request)
            names = interactive.line(child.stdout, 8 << 20)
            if not isinstance(names, list) or not all(isinstance(n, str) for n in names):
                raise ValueError
            index = select(names)
            if type(index) is not int or not 0 <= index < len(names):
                raise ValueError
            interactive.send(child.stdin, index)
            if connect:
                return interactive.run(child, display)
            result = interactive.line(child.stdout, 65536)
            if child.wait(timeout=5):
                raise ValueError
            return result
        finally:
            if child.poll() is None:
                child.kill()


def plan(command, site, user, password, select):
    return pick(command, site, user, password, select, connect=False)


def choose(names):
    for index, name in enumerate(names, 1):
        print(index, ascii(name))
    return int(input("Resource number > ")) - 1


def main():
    parser = argparse.ArgumentParser(allow_abbrev=False, description="Plan a direct launch and exit by default.")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--connect", action="store_true", help="open a Wayland session")
    mode.add_argument("--synthetic", action="store_true", help="use the offline Wayland test peer")
    args = parser.parse_args()
    helper = Path(__file__).resolve().parents[1] / "rust/target/debug/direct"
    warnings.simplefilter("error", getpass.GetPassWarning)
    try:
        if args.synthetic:
            pick([helper.parent / "examples/web", "session"],
                 "https://store.example/Citrix/StoreWeb", "example", "private-password",
                 lambda names: 0, connect=True)
        else:
            site = input("HTTPS store URL > ")
            user = input("User > ")
            pick([helper], site, user, getpass.getpass(), choose, connect=args.connect)
    except (OSError, EOFError, ValueError, RecursionError, ImportError, subprocess.TimeoutExpired,
            getpass.GetPassWarning, KeyboardInterrupt):
        sys.exit("Direct session failed" if args.connect or args.synthetic else "Direct planning failed")
    print("Direct session closed" if args.connect or args.synthetic else "Direct launch plan ready")


if __name__ == "__main__":
    main()
