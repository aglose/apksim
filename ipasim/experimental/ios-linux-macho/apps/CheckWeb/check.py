"""Web views: without the plugin `web` the text of a page and the gap that names it; with it (APKSIM_WEB_PLUGIN=folder) full pages from a site of our own. The
program checks itself and ends. APKSIM_TEST_WEB=1 insists on the plugin."""
import os
import pathlib
import signal
import socket
import subprocess
import sys
import tempfile

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import server  # noqa: E402
from apptest import App  # noqa: E402

folder = tempfile.TemporaryDirectory(prefix="checkweb-")
ca, contexts = server.certificates(folder.name)
plugin = os.environ.get("APKSIM_WEB_PLUGIN")
# Keep this port bound without listening while the app checks the connection refusal.
refused = socket.socket()
refused.bind(("127.0.0.1", 0))
closed = refused.getsockname()[1]
ENV = {"CHECKWEB_CLOSED": f"http://127.0.0.1:{closed}", "CHECKWEB_HTTP": f"http://127.0.0.1:{server.serve()}", **{f"CHECKWEB_{name.upper()}": f"https://localhost:{server.serve(c)}" for name, c in contexts.items()}}
ARGS = ["--ios-ca-cert", str(ca)] + (["--plugin", plugin] if plugin else [])
GAPS = set() if plugin else {'web pages (the plugin "web" is not there: PLUGINS.md)'}
EXITS, SECONDS = 0, 300


def done(app, what):
    for line in app.log:
        if line.startswith("FAIL"):
            print("  " + line, flush=True)
    app.expect(any(s.startswith("DONE") and s.endswith(" 0 failed") for s in app.log), f"{what}: {app.tail()}")


def check_interactive(app):
    live = App(app.ipa, "interactive", ARGS, env={**ENV, "CHECKWEB_ONLY": "interactive"})
    try:
        live.settle()
        live.wait_text("Interactive Page", 30)
        live.wait_text("ready", 10)
        # Keyboard input via tap-text + type + key BACKSPACE
        live.tap_text("Your name")
        live.wait_for("keyboard focused", lambda: live.cmd("type helox") == "ok", 10)
        live.expect(live.cmd("key BACKSPACE") == "ok", "backspace in web field")
        live.wait_text("typed:helo", 10)
        live.tap_text("Go")
        live.wait_text("clicked:helo", 10)
        # Scroll to offscreen button via tap-text reveal + swipe/wheel
        live.tap_text("Deep Button")
        live.wait_text("far-clicked", 10)
        # Crash only this app's own web engine helper process and verify webViewWebContentProcessDidTerminate + reload recovery
        def descendants(root_pid):
            children = {}
            for pid in os.listdir("/proc"):
                if not pid.isdigit():
                    continue
                try:
                    stat = pathlib.Path(f"/proc/{pid}/stat").read_text()
                    ppid = int(stat[stat.rfind(")") + 2:].split()[1])
                    children.setdefault(ppid, []).append(int(pid))
                except OSError:
                    pass
            seen, stack = set(), [root_pid]
            while stack:
                p = stack.pop()
                for c in children.get(p, ()):
                    if c not in seen:
                        seen.add(c)
                        stack.append(c)
            return seen

        helper_pids = []
        for pid in descendants(live.proc.pid):
            try:
                cmdline = pathlib.Path(f"/proc/{pid}/cmdline").read_bytes()
                if b"apksim-web-helper" in cmdline:
                    helper_pids.append(pid)
            except OSError:
                pass
        live.expect(bool(helper_pids), "found apksim-web-helper")
        # Hang test: freeze helper with SIGSTOP and verify runner stays responsive, then resume with SIGCONT
        for pid in helper_pids:
            os.kill(pid, signal.SIGSTOP)
        try:
            live.expect(live.cmd("ping") == "pong", "runner responsive while web helper is hung")
        finally:
            for pid in helper_pids:
                os.kill(pid, signal.SIGCONT)
        # Crash test: SIGKILL helper and verify webViewWebContentProcessDidTerminate + reload recovery
        start = len(live.log)
        for pid in helper_pids:
            os.kill(pid, signal.SIGKILL)
        live.wait_for("web content termination callback", lambda: any("Web content terminated" in line for line in live.log[start:]))
        live.tap_text("Recover")
        live.wait_text("recovered:1", 30)
        live.expect(not live.gaps(), f"interactive gaps: {live.gaps()}")
    finally:
        live.close()


def check(app):
    refused.close()  # the app has exited
    done(app, "with the network")
    if not plugin:
        app.expect(not os.environ.get("APKSIM_TEST_WEB"), "the plugin web is not there")
        app.expect(app.gaps() == GAPS, app.gaps())
        print("CheckWeb: the plugin web is not there; only the text view was checked")
        return
    other = App(app.ipa, "offline", [*ARGS, "--no-network"], env={**ENV, "CHECKWEB_ONLY": "offline"}, exits=True)
    try:
        other.wait_exit(0, 120)
        done(other, "offline")
    finally:
        other.close()
    check_interactive(app)
