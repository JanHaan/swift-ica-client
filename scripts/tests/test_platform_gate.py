import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "platform_gate.py"


class PlatformGateTests(unittest.TestCase):
    def test_requires_matching_linux_and_mac_passes(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            subprocess.run(["git", "-c", "user.name=test", "-c", "user.email=test@example.invalid",
                            "commit", "-qm", "candidate", "--allow-empty"], cwd=root, check=True)
            tree = subprocess.check_output(["git", "rev-parse", "HEAD^{tree}"], cwd=root, text=True).strip()
            worker = root / "scripts/rust-gate"
            worker.parent.mkdir()
            worker.write_text(f'#!/bin/sh\necho "rust $1 {tree} passed"\n')
            worker.chmod(0o755)
            record = root / ".scratch/linux.pass"
            record.parent.mkdir()

            def run(*args):
                return subprocess.run([sys.executable, SCRIPT, *args], cwd=root,
                                      text=True, capture_output=True)

            for line in (None, "", f"rust mac {tree} passed", f"rust hosted {tree} passed",
                         f"rust linux {tree} failed", f"rust linux {'b' * 40} passed"):
                with self.subTest(line=line):
                    if line is not None:
                        record.write_text(line + "\n")
                    result = run()
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("invalid linux evidence", result.stderr)
            record.write_text(f"rust linux {tree} passed\n")
            self.assertEqual(run().returncode, 0)
            self.assertNotEqual(run("--hosted").returncode, 0)
            record.with_name("hosted.pass").write_text(f"rust hosted {tree} passed\n")
            self.assertEqual(run("--hosted").returncode, 0)
            worker.write_text('#!/bin/sh\necho "rust mac stale passed"\n')
            self.assertIn("invalid mac evidence", run().stderr)

    def test_worker_limits_https_proxy_to_linux_fetch(self):
        import os

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            subprocess.run(["git", "-c", "user.name=test", "-c", "user.email=test@example.invalid",
                            "commit", "-qm", "candidate", "--allow-empty"], cwd=root, check=True)

            def stub(name, body):
                path = root / name
                path.write_text("#!/bin/sh\nset -eu\n" + body)
                path.chmod(0o755)

            stub("grep", "exit 0")
            stub("rustc", 'test -z "${https_proxy:-}"')
            stub("nix", """
                keep=no
                while [ "$1" != -c ]; do
                    case "$1" in
                        --keep)
                            shift
                            case "$1" in
                                HOME|TMPDIR) ;;
                                https_proxy) keep=yes ;;
                                *) exit 2 ;;
                            esac ;;
                        *sentinel*) exit 3 ;;
                    esac
                    shift
                done
                shift
                if [ "$keep" = no ]; then unset https_proxy; fi
                exec "$@"
            """)
            stub("python3", 'test "$*" = "-m unittest scripts.tests.test_direct scripts.tests.test_interactive scripts.tests.test_loopback" && test -n "$ICA_TEST_WEB"')
            stub("swift", """
                test "$*" = "test --filter rustPlannerIntegration|directPlannerIntegration"
                if [ -z "${SKIP_TEST:-}" ]; then
                    mkdir -p "$(dirname "$ICA_TEST_PLANNER")"
                    touch "$ICA_TEST_PLANNER.exercised" "$ICA_TEST_WEB.exercised"
                fi
            """)
            stub("cargo", """
                if [ "$1" = fetch ]; then
                    echo "$https_proxy" >&2
                    echo "$https_proxy"
                    test "$https_proxy" = sentinel || exit 4
                    touch fetched
                else
                    test -z "${https_proxy:-}"
                    if [ "$EXPECT_FETCH" = yes ]; then
                        test -f fetched && test "$CARGO_NET_OFFLINE" = true || exit 5
                    else
                        test ! -f fetched
                    fi
                fi
            """)
            for lane, proxy in (("linux", "sentinel"), ("linux", ""), ("hosted", "sentinel"),
                                ("mac", "sentinel"), ("linux", "sentinel-fail")):
                with self.subTest(lane=lane, proxy=proxy):
                    stub("uname", "echo Darwin" if lane == "mac" else "echo Linux")
                    env = dict(os.environ, PATH=f"{root}:{os.environ['PATH']}", https_proxy=proxy,
                               EXPECT_FETCH="yes" if lane == "linux" and proxy else "no")
                    result = subprocess.run([SCRIPT.with_name("rust-gate"), lane], cwd=root,
                                            env=env, text=True, capture_output=True)
                    self.assertNotIn("sentinel", result.stdout + result.stderr)
                    if proxy == "sentinel-fail":
                        self.assertNotEqual(result.returncode, 0)
                        self.assertEqual(result.stdout, "")
                        self.assertIn("fetch via HTTPS proxy failed", result.stderr)
                    else:
                        self.assertEqual(result.returncode, 0, result.stderr)
                        self.assertIn(f"rust {lane} ", result.stdout)
                    if lane == "mac":
                        skipped = subprocess.run([SCRIPT.with_name("rust-gate"), lane], cwd=root,
                                                 env=dict(env, SKIP_TEST="yes"), text=True,
                                                 capture_output=True)
                        self.assertNotEqual(skipped.returncode, 0)
                        self.assertEqual(skipped.stdout, "")
                        self.assertIn("did not exercise", skipped.stderr)
