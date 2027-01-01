"""Web sockets of URLSession and Network, against server.py, over TLS, by a proxy and without a network."""
import importlib.util
import pathlib
import socket
import sys
import threading
import tempfile

HERE = pathlib.Path(__file__).parent
sys.path.insert(0, str(HERE.parent.parent / "tests"))
from apptest import App  # noqa: E402


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def udp_echo(sock):
    with sock:
        sock.settimeout(150)
        try:
            for _ in range(2):
                payload, address = sock.recvfrom(1024)
                sock.sendto(payload, address)
        except TimeoutError:
            return


def tcp_info_size():
    # Probe outside the runner. Some linux-user emulators handle every SOL_TCP
    # option as one int, so TCP_INFO stops before the segment counters.
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as probe:
        return len(probe.getsockopt(socket.IPPROTO_TCP, socket.TCP_INFO, 256))


udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
udp.bind(("127.0.0.1", 0))
threading.Thread(target=udp_echo, args=(udp,), daemon=True).start()
ours, net = load("sockets_server", HERE / "server.py"), load("net_server", HERE.parent / "CheckNet" / "server.py")
folder = tempfile.TemporaryDirectory(prefix="checksockets-")
ca, good, bad, _, _ = net.certificates(folder.name)
port = net.serve(None, net.QuietTwo, ours.Socket)
tls = net.serve(good, net.QuietTwo, ours.Socket)
ENV = {"SOCKETS_UDP": str(udp.getsockname()[1]), "SOCKETS_PLAIN": f"ws://127.0.0.1:{port}", "SOCKETS_TLS": f"wss://localhost:{tls}",
       "SOCKETS_UNTRUSTED": f"wss://localhost:{net.serve(bad, net.QuietTwo, ours.Socket)}"}
if sys.platform == "linux":
    ENV["SOCKETS_TCP_INFO_SIZE"] = str(tcp_info_size())
ARGS = ["--ios-ca-cert", str(ca)]
EXITS, SECONDS = 0, 180


def results(app):
    lines = [s for s in app.log if s.startswith("FAIL")]
    app.expect(not lines, "\n".join(lines))
    app.expect(any(s.startswith("DONE") and s.endswith(" 0 failed") for s in app.log), app.tail())


def check(app):
    results(app)
    seen = ours.Socket.seen
    for path, what in (("/echo", "close 1001 b'tired'"), ("/echo", "close 1000 b''"), ("/fragments", "pong b'mid'"), ("/close", "close 4001 b''"),
                       ("/nocode", "close 0 b''"), ("/reserved", "close 1002 b''"), ("/badtext", "close 1007 b''"), ("/big", "close 1009 b''"),
                       ("/echo", "2 1 b'a' more"), ("/echo", "0 1 b'c'"), ("/echo", "ping b'hey'"), ("/echo", "close 1001 b'bye'")):
        app.expect((path, what) in seen, f"{path}: no {what!r} among {[w for p, w in seen if p == path]}")
    for what in "close 1002 b''", "close 1009 b''":  # from both of them
        app.expect(sum(w == what for _, w in seen) >= 2, f"only one {what}: {seen}")
    proxy, asked = net.proxy()
    for name, args in ("udp", ["--no-network"]), ("flood", []), ("offline", ["--no-network"]), ("proxy", ["--ios-net-proxy", f"127.0.0.1:{proxy}"]):
        other = App(app.ipa, name, [*ARGS, *args], env={**ENV, "SOCKETS_ONLY": name}, exits=True)
        try:
            other.wait_exit(0, 100)
            results(other)
        finally:
            other.close()
    for place in f"localhost:{tls}", f"allowed.test:{port}", f"network.test:{port}", f"none.test:{port}", f"other.test:{tls}":
        app.expect(f"CONNECT {place}" in asked, f"the proxy got {asked}")
    app.expect(f"CONNECT 127.0.0.1:{port}" not in asked, "loopback went by the proxy")
    app.expect(seen.count(("/pings", "a pong")) == 2, "both clients must answer the ping flood")
    app.expect(seen.count(("/empties", "stalled")) == 2, f"empty messages were taken without an end: {[w for p, w in seen if p == '/empties']}")
