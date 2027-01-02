import os
import pathlib
import sys
import tempfile

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import server  # noqa: E402
from apptest import App  # noqa: E402

folder = tempfile.TemporaryDirectory(prefix="checknet-")
ca, good, bad, padded, two = server.certificates(folder.name)
port, tls, untrusted = server.serve(), server.serve(good), server.serve(bad)
ENV = {"CHECKNET_HTTP": f"http://127.0.0.1:{port}", "CHECKNET_TLS": f"https://localhost:{tls}", "CHECKNET_UNTRUSTED": f"https://localhost:{untrusted}",
       "CHECKNET_PADDED": f"https://localhost:{server.serve(padded)}", "CHECKNET_CERTIFICATES": folder.name,
       "CHECKNET_LATER": str(server.later(good)),
       "CHECKNET_TWO": f"https://localhost:{server.serve(two, server.QuietTwo, server.Two)}/two"}
ARGS = ["--ios-ca-cert", str(ca)]
EXITS, SECONDS = 0, 240
only = os.environ.get("CHECKNET_ONLY", "")
if "bonjour" in only:
    ARGS += ["--permissions", "allow"]


def results(app):
    for line in app.log:
        if line.startswith(("PASS", "FAIL")):
            print("  " + line, flush=True)


def check(app):
    results(app)
    if only and "proxy" not in only:
        return
    proxy, seen = server.proxy()
    for name, args in ("bonjour", ["--permissions", "allow"]), ("offline", ["--no-network"]), ("proxy", ["--ios-net-proxy", f"127.0.0.1:{proxy}"]):
        other = App(app.ipa, name, [*ARGS, *args], env={**ENV, "CHECKNET_ONLY": name}, exits=True)
        try:
            other.wait_exit(0, 60)
            results(other)
        finally:
            other.close()
    app.expect("GET http://allowed.test/through?a=b" in seen, f"the proxy got {seen}")
    app.expect(f"CONNECT localhost:{tls}" in seen, f"the proxy got {seen}")
