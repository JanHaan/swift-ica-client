"""Terminal resource picker for direct StoreFront planning."""
import getpass
import json
from pathlib import Path
import subprocess
import sys
import warnings


def plan(command, site, user, password, select):
    with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          text=True, encoding="utf-8") as child:
        try:
            def send(value):
                print(json.dumps(value), file=child.stdin, flush=True)

            send(dict(site=site, user=user, password=password))
            names = json.loads(child.stdout.readline())
            index = select(names)
            if not 0 <= index < len(names):
                raise ValueError
            send(index)
            result = json.loads(child.stdout.readline())
            if child.wait():
                raise ValueError
            return result
        finally:
            child.stdin.close()


def choose(names):
    for index, name in enumerate(names, 1):
        print(index, ascii(name))
    return int(input("Resource number > ")) - 1


def main():
    helper = Path(__file__).resolve().parents[1] / "rust/target/debug/direct"
    warnings.simplefilter("error", getpass.GetPassWarning)
    try:
        site = input("HTTPS store URL > ")
        user = input("User > ")
        plan([helper], site, user, getpass.getpass(), choose)
    except (OSError, EOFError, ValueError, getpass.GetPassWarning, KeyboardInterrupt):
        sys.exit("Direct planning failed")
    print("Direct launch plan ready")


if __name__ == "__main__":
    main()
