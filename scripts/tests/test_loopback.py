"""Exercise the actual socket connector against a local, synthetic WD peer."""
from contextlib import contextmanager, ExitStack
import json
import os
from pathlib import Path
import socket
import ssl
import subprocess
import tempfile
import threading
import unittest

VECTORS = Path(__file__).resolve().parents[2] / "Tests/ICAKitTests/Fixtures/direct-session.json"
DETECT = b"\x7f\x7fICA\0"


def exact(sock, count):
    data = bytearray()
    while len(data) < count:
        part = sock.recv(count - len(data))
        if not part:
            raise EOFError("short loopback message")
        data.extend(part)
    return bytes(data)


def le(n):
    return n.to_bytes(2, "little")


@unittest.skipUnless(os.environ.get("ICA_TEST_WEB"), "requires Rust web example")
class Loopback(unittest.TestCase):
    @contextmanager
    def connection(self, mode, *, name="127.0.0.1", trusted=True):
        with ExitStack() as stack:
            env = dict(os.environ)
            if mode.startswith("tls"):
                root = Path(stack.enter_context(tempfile.TemporaryDirectory()))
                cert, key = root / "test.pem", root / "key.pem"
                subprocess.run(["openssl", "req", "-x509", "-newkey", "ec",
                                "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes",
                                "-days", "1", "-subj", "/CN=loopback.invalid",
                                "-addext", "subjectAltName=IP:" + name,
                                "-addext", "basicConstraints=critical,CA:FALSE",
                                "-keyout", key, "-out", cert],
                               check=True, capture_output=True, timeout=10)
                server = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
                server.load_cert_chain(cert, key)
                env["SSL_CERT_FILE"] = str(cert) if trusted else os.devnull
                env.pop("SSL_CERT_DIR", None)
            listener = stack.enter_context(socket.socket())
            listener.bind(("127.0.0.1", 0))
            listener.listen(1)
            listener.settimeout(8)
            command = [env["ICA_TEST_WEB"], "loopback", str(listener.getsockname()[1]), mode]
            child = stack.enter_context(subprocess.Popen(
                command, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                stderr=subprocess.PIPE))
            timer = threading.Timer(15, child.kill)
            timer.start()
            try:
                def send(data):
                    child.stdin.write(json.dumps(data).encode() + b"\n")
                    child.stdin.flush()

                send(dict(site="https://store.example/Citrix/StoreWeb", user="example",
                          password="private-password", interactive=True))
                self.assertEqual(json.loads(child.stdout.readline()), ["Editor"])
                send(0)
                sock = stack.enter_context(listener.accept()[0])
                sock.settimeout(5)
                if mode.startswith("tls"):
                    sock = stack.enter_context(server.wrap_socket(
                        sock, server_side=True, do_handshake_on_connect=False, suppress_ragged_eofs=False))
                yield sock, child, send
            finally:
                timer.cancel()
                if child.poll() is None:
                    child.kill()

    def test_tls_rejects_untrusted_and_wrong_identity(self):
        for name, trusted in [("127.0.0.1", False), ("127.0.0.2", True)]:
            with self.subTest(name=name), self.connection("tls", name=name, trusted=trusted) as conn:
                sock, child, _ = conn
                with self.assertRaises((ssl.SSLError, ConnectionError)):
                    sock.do_handshake()
                self.assertNotEqual(child.wait(timeout=4), 0)
                self.assertEqual(child.stdout.read(), b"")
                self.assertNotIn(b"synthetic", child.stderr.read())

    def test_desktop_over_direct_sockets(self):
        vectors = {k: bytes(v) for k, v in json.loads(VECTORS.read_text()).items()}
        for mode in ("tcp", "cgp", "tls", "tls-cgp"):
            with self.subTest(mode=mode), self.connection(mode) as conn:
                sock, child, send = conn
                if mode.startswith("tls"):
                    sock.do_handshake()
                if mode == "tls":
                    self.assertEqual(exact(sock, 3), bytes([5, 1, 0]))
                    sock.sendall(bytes([5, 0]))
                    self.assertEqual(exact(sock, 16), bytes([5, 1, 0, 3, 9]) + b"127.0.0.1\x05\xd6")
                    sock.sendall(bytes([5, 0, 0, 1]) + bytes(6))
                if mode.endswith("cgp"):
                    self.assertEqual(exact(sock, len(vectors["bind"])), vectors["bind"])
                    sock.sendall(b"\x1aCGP/01" + bytes([5, 2, 0, 0, 0, 0]))
                    self.assertEqual(exact(sock, len(vectors["open"])), vectors["open"])
                    sock.sendall(bytes([5, 7, 0, 0, 0, 0]))

                def transmit(data):
                    if mode.endswith("cgp"):
                        data = bytes([len(data) + 1, 10]) + data
                    sock.sendall(data[:1])
                    sock.sendall(data[1:])

                def read_packet():
                    if mode.endswith("cgp"):
                        n = exact(sock, 1)[0]
                        if n & 128:
                            n = (n & 127) + 128 * exact(sock, 1)[0]
                        self.assertEqual(exact(sock, 1), b"\x0a")
                        return exact(sock, n - 1)
                    head = exact(sock, 3)
                    return head + exact(sock, int.from_bytes(head[1:], "little"))

                for generation in range(2 if mode == "tcp" else 1):
                    transmit((DETECT if generation == 0 else b"") + bytes([0, 1, 0, 7]))
                    if generation == 0:
                        self.assertEqual(read_packet() if mode.endswith("cgp") else exact(sock, 6), DETECT)
                    for module in [2, 5, 4, 4, 3, 0]:
                        self.assertEqual(read_packet()[6], module)
                    pd = bytes([12, 0, 1, 4, 0, 0, 0, 0, 11, 0, 0, 0])
                    wd = bytes([40, 0, 0, 2]) + bytes(28) + bytes([4, 0, 36, 0, 0, 0, 4, 0])
                    transmit(b"\x02" + le(12) + pd + b"\x02" + le(40) + wd)
                    self.assertEqual(read_packet(), bytes([4, 0, 0]))
                    draw = vectors["init"] + vectors["fill"]
                    body = bytes([0, 48, len(draw) + 1, 9]) + draw
                    transmit(le(len(body)) + body)
                    self.assertEqual(json.loads(child.stdout.readline()), {"ready": True})
                    self.assertEqual(json.loads(child.stdout.readline()), {"frame": 3145728})
                    pixels = child.stdout.read(3145728)
                    offset = 4 * (15 * 1024 + 15)
                    self.assertEqual(pixels[offset:offset+3], b"\x00\x00\xff")
                    if generation:
                        # Simulate a delayed key from before the reset. It must not
                        # be delivered to the newly negotiated desktop.
                        send({"key": 31, "down": True, "generation": 0})
                    send({"key": 30, "down": True, "generation": generation})
                    for opcode in (58, 6, 10):
                        if mode.endswith("cgp"):
                            packet = read_packet()
                        else:
                            size = exact(sock, 2)
                            packet = size + exact(sock, int.from_bytes(size, "little"))
                        self.assertEqual(packet[3], opcode)
                    self.assertEqual(packet[3:], vectors["key"])
                    if mode == "cgp":
                        # A final framed monitor request and CGP FINISH in one
                        # write. Its WD reply must precede both finish packets.
                        sock.sendall(bytes([7, 10, 4, 0, 0, 63, 1, 1, 4, 3, 0, 2, 99]))
                        self.assertEqual(read_packet(), bytes([4, 0, 0, 63, 1, 2]))
                        self.assertEqual(exact(sock, 10), bytes([4, 4, 0, 2, 0, 4, 3, 0, 2, 0]))
                        break
                    if generation:
                        break
                    # An in-band reset must clear readiness even without another INIT.
                    transmit(bytes([4, 0, 0, 5, 1, 0]))
                    self.assertEqual(json.loads(child.stdout.readline()), {"reset": True})
                    self.assertEqual(read_packet() if mode.endswith("cgp") else exact(sock, 6),
                                     bytes([4, 0, 0, 5, 1, 2]))
                if mode == "tls-cgp":
                    child.stdin.close()
                    self.assertEqual(exact(sock, 5), bytes([4, 3, 0, 0, 0]))
                elif mode != "cgp":
                    send({"close": True})
                self.assertEqual(json.loads(child.stdout.readline()), {"closed": True})
                self.assertEqual(child.wait(timeout=4), 0)
                self.assertEqual(sock.recv(1), b"")
