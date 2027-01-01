#!/usr/bin/env python3
"""Checks `apksim mcp` (docs/mcp.md): speaks the protocol to the server over stdio (both eras), runs a journey on the
test app, and measures an action's answer against a full nodes dump.

  mcp-check.py [--apk APK] [--keep DIR | --bench]

Journey: tap the FAB and read the new count from the answer, rename a trip on Trips, dark appearance, save a recording,
and the refusals (an APK outside the allowed folders, a launch option off the allow-list, a path in a record name).
"""
import argparse, json, os, re, subprocess, sys, tempfile, time, zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
ap = argparse.ArgumentParser()
ap.add_argument("--apk", default=os.path.join(ROOT, "testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk"))
mode = ap.add_mutually_exclusive_group()
mode.add_argument("--keep", help="output folder to keep (default: a temporary one)")
mode.add_argument("--bench", action="store_true", help="measure ComposeApp tool calls instead of running the checks")
args = ap.parse_args()
apk = os.path.realpath(args.apk)


def bench(folder):
    """Time the server's tool handlers directly so we can count control commands without logging their contents."""
    import mcp
    from unittest.mock import patch

    server = mcp.Server(argparse.Namespace(apps=[os.path.dirname(apk)], out=folder, max=1, window=False, apksim=None))
    send = mcp.Instance.cmd
    commands = 0

    def counted(*args, **kwargs):
        nonlocal commands
        commands += 1
        return send(*args, **kwargs)

    def measure(screen, tool, **params):
        nonlocal commands
        commands = 0
        mcp.DEADLINE[0] = time.time() + mcp.LIMITS["launch" if tool == "launch" else "call"]
        start = time.monotonic()
        reply = server.action(tool, params) if tool in mcp.ACTIONS else getattr(server, "t_" + tool)(params)
        elapsed = (time.monotonic() - start) * 1000
        # Launch and diffs can be truncated. Count just the rows delivered, including removals.
        rows = len(re.findall(r"^(?:[+~-] )?e\d+\b", reply, re.M))
        print("%s\t%s\t%d\t%d\t%d\t%.1f" % (screen, tool, rows, len(reply.encode()), commands, elapsed), flush=True)
        return reply

    def visit(screen, expected, tool, **params):
        measure(screen, tool, **params)
        full = measure(screen, "nodes")
        if expected not in full:
            raise SystemExit("did not reach %s (missing %r)" % (screen, expected))
        return full

    print("screen\ttool\tnodes\tbytes\tcommands\tms")
    try:
        with patch.object(mcp.Instance, "cmd", counted):
            visit("Home", "FAB clicks: 0", "launch", apk=apk)
            home = visit("Counter", "FAB clicks: 1", "tap", x=733, y=1533)
            scrolled = visit("List", "Item ", "swipe", direction="up")
            if not set(re.findall(r"Item \d+", scrolled)) - set(re.findall(r"Item \d+", home)):
                raise SystemExit("swipe did not reveal another item")
            visit("Menu", "Reset counter", "tap", text="More options")
            visit("Dialog", "About ComposeApp", "tap", text="About")
            visit("List", "Item ", "tap", text="Close")
            visit("Trips", "Italian vacation", "tap", text="Trips")
            visit("Note", "packing", "type", tap_text="Trip note", text="packing")
            visit("Settings", "Preferences", "tap", text="Settings")
            # The shader draws pixels only. Its tab label is also present on the other three screens.
            shader = visit("Shader", "Shader", "tap", text="Shader")
            if any(text in shader for text in ("Preferences", "Item ", "Italian vacation")):
                raise SystemExit("did not reach Shader")
    except mcp.Fail as e:
        raise SystemExit(str(e))
    finally:
        server.shutdown()


if args.bench:
    with tempfile.TemporaryDirectory(prefix="mcp-bench-") as folder:
        bench(os.path.realpath(folder))
    sys.exit(0)

out = os.path.realpath(args.keep or tempfile.mkdtemp(prefix="mcp-check-"))
os.makedirs(out, exist_ok=True)
fails = []


def check(ok, what):
    print(("ok   " if ok else "FAIL ") + what, flush=True)
    if not ok:
        fails.append(what)


def start():
    return subprocess.Popen([os.path.join(ROOT, "apksim"), "mcp", "--apps", os.path.dirname(apk), "--out", out],
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)


class Client:
    def __init__(self, proc, modern):
        self.p, self.n, self.modern = proc, 0, modern

    def rpc(self, method, params=None):
        self.n += 1
        params = dict(params or {})
        if self.modern and "_meta" not in params:
            params["_meta"] = {"io.modelcontextprotocol/protocolVersion": "2026-07-28",
                               "io.modelcontextprotocol/clientInfo": {"name": "mcp-check", "version": "1"},
                               "io.modelcontextprotocol/clientCapabilities": {}}
        self.p.stdin.write(json.dumps({"jsonrpc": "2.0", "id": self.n, "method": method, "params": params}) + "\n")
        self.p.stdin.flush()
        line = self.p.stdout.readline()
        if not line:
            raise SystemExit("server closed stdout")
        r = json.loads(line)
        assert r["id"] == self.n, r
        return r

    def tool(self, _tool, **a):
        r = self.rpc("tools/call", {"name": _tool, "arguments": a})
        if "error" in r:
            return json.dumps(r["error"]), {"isError": True, "content": [], "protocolError": r["error"]}
        res = r["result"]
        return "".join(x.get("text", "") for x in res["content"] if x["type"] == "text"), res

    def ok(self, _tool, **a):
        t, res = self.tool(_tool, **a)
        if res.get("isError"):
            raise SystemExit("%s failed: %s" % (_tool, t))
        return t


# --- legacy era: initialize handshake
p = start()
c = Client(p, False)
r = c.rpc("initialize", {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "x", "version": "1"}})
check(r["result"]["protocolVersion"] == "2025-11-25" and "tools" in r["result"]["capabilities"], "legacy initialize")
p.stdin.write(json.dumps({"jsonrpc": "2.0", "method": "notifications/initialized"}) + "\n")
check(len(c.rpc("tools/list")["result"]["tools"]) > 10, "legacy tools/list")
p.stdin.close()
p.wait(20)

# A branch restores saved state, loses process-only state and leaves its source alone.
p = start()
c = Client(p, True)
try:
    check(c.ok("checkpoints") == "none", "a new server has no checkpoints")
    c.ok("launch", apk=apk)
    c.ok("open_url", url="apksim://faults")
    c.ok("tap", text="Add to saved")
    c.ok("tap", text="Add to count")
    check(c.ok("checkpoint").startswith("checkpoint c1 from a1 "), "checkpoint without starting a recording")
    check(c.ok("record").startswith("rec: off"), "a checkpoint leaves the recorder off")
    c.ok("tap", text="Add to saved")
    check("c1 from a1" in c.ok("checkpoints"), "saved checkpoint listed")
    for bad in ({"checkpoint": "../c1"}, {"checkpoint": "c1", "apk": apk}):
        check(c.tool("restore", **bad)[1].get("isError"), "restore takes only a checkpoint ID")
    restored = c.ok("restore", checkpoint="c1")
    check("launched a2 " in restored and "restored from c1" in restored, "restore identifies the new branch")
    branch = c.ok("nodes", instance="a2")
    check("saved: 1" in branch and "count: 0" in branch, "branch restored saveable state only")
    check(c.tool("restore", checkpoint="c1")[1].get("isError"), "restore respects the live instance limit")
    c.ok("tap", instance="a2", text="Add to count")
    check("saved: 2" in c.ok("nodes", instance="a1"), "source still has its later state")
    c.ok("quit", instance="a1")
    c.ok("restore", checkpoint="c1")
    check("count: 1" in c.ok("nodes", instance="a2") and "count: 0" in c.ok("nodes", instance="a3"),
          "independent branches after the source exits")
    c.ok("quit", instance="a2")
    c.ok("drop_checkpoint", checkpoint="c1")
    check(c.ok("checkpoints") == "none" and c.tool("restore", checkpoint="c1")[1].get("isError"),
          "dropped checkpoint cannot be restored")
    check("saved: 1" in c.ok("nodes"), "dropping leaves the running branch alone")

    # Selection covers bc in abcd. Rebinding the same text on resume resets it
    # to 0. A deliberate move or a new value should keep the app's caret.
    for mode, expected in [("rebind", "azd"), ("move", "zabcd"), ("change", "zwxyz")]:
        c.ok("open_url", url="apksim://edittext?resume=" + mode)
        check('"abcd" hint="Type here" field' in c.ok("nodes"), mode + " editor is ready")
        cid = c.ok("checkpoint").split()[1]
        c.ok("type", text="z")
        check(f'"{expected}" hint="Type here" field' in c.ok("nodes"), mode + " selection after capture")
        restored = c.ok("restore", checkpoint=cid).split()[1]
        c.ok("type", text="z", instance=restored)
        check(f'"{expected}" hint="Type here" field' in c.ok("nodes", instance=restored), mode + " selection after restore")
        c.ok("quit", instance=restored)
        c.ok("drop_checkpoint", checkpoint=cid)
        c.ok("back")
finally:
    p.stdin.close()
    p.wait(30)

# --- modern era
p = start()
c = Client(p, True)
r = c.rpc("server/discover")["result"]
check("2026-07-28" in r["supportedVersions"] and r["resultType"] == "complete", "server/discover")
bad = c.rpc("tools/list", {"_meta": {"io.modelcontextprotocol/protocolVersion": "1900-01-01"}})
check(bad.get("error", {}).get("code") == -32022 and "supported" in bad["error"]["data"], "unsupported version error")
tl = c.rpc("tools/list")["result"]
size = len(json.dumps(tl["tools"], separators=(",", ":")))
print("tools/list: %d tools, %d bytes (~%d tokens)" % (len(tl["tools"]), size, size // 4))
check(c.rpc("tools/call", {"name": "nope", "arguments": {}}).get("error", {}).get("code") == -32602,
      "unknown tool is a protocol error")

# refusals
t, res = c.tool("launch", apk="/etc/hosts")
check(res.get("isError"), "apk outside the allowed folders refused")
t, res = c.tool("launch", apk=apk, options=["--jvm", "-Dx=y"])
check(res.get("isError") and "not allowed" in t, "launch option off the allow-list refused")
t, res = c.tool("launch", apk=apk, options=["--locale", "--config"])
check(res.get("isError") and "bad value for --locale" in t, "option in a value refused before launch")
t, res = c.tool("nodes")
check(res.get("isError"), "action with no instance is an error")
t, res = c.tool("launch", apk=apk, options=["--camera", "fake=/etc/hosts"])
check(res.get("isError"), "--camera with a file path refused")
p.stdin.write('{"jsonrpc":"2.0","id":99,"method":"tools/list","params":[1]}\n')
p.stdin.flush()
check(json.loads(p.stdout.readline()).get("error", {}).get("code") == -32602, "params that are not an object: an error, server lives")

t = c.ok("launch", apk=apk)
print("launch answer:", len(t), "bytes")
check("MainActivity" in t and "FAB clicks: 0" in t, "launch answers with the screen")
# The FAB can come after the launch reply's line limit. Read the full list to find it.
history = json.loads(c.ok("events"))
check(any(e["kind"] == "activity" and e["detail"].endswith("MainActivity") for e in history["events"])
      and not json.loads(c.ok("events", since=history["next"]))["events"], "events since the last answer")
check(c.tool("events", since=-1)[1].get("isError"), "invalid event sequence refused")
check(c.ok("claim") == c.ok("claim", action="status") == "owned", "acquire a write lease")
check(c.ok("cursor", value="on") == c.ok("cursor") == "cursor on", "cursor enabled")
check(c.ok("cursor", value="off") == "cursor off", "cursor disabled")
check(c.ok("claim", action="release") == "ok" and c.ok("claim", action="status") == "free", "release the lease")
state, result = c.tool("state", screenshot=True, bounds=True, since=history["next"])
check("MainActivity" in state and "UI rev " in state and "FAB clicks: 0" in state and "\nevents " in state
      and re.search(r"^e\d+ .* @-?\d+,", state, re.M) and any(x["type"] == "image" for x in result["content"]),
      "state returns the activity, UI revision, visible refs with bounds, events and requested image")
screen = c.ok("nodes")
fab = [l.split()[0] for l in screen.splitlines() if l.endswith(" click") and l.split(" ", 1)[1] == '"Add" click']
if not fab:
    fab = [l.split()[0] for l in screen.splitlines() if l.endswith(" click") and '"' not in l]
check(len(fab) == 1, "the FAB is one clickable entry: " + " ".join(fab))
c.ok("record", action="start")
c.ok("tap", text="Trips")
note = "a  b \n\n café"
t = c.ok("type", tap_text="Trip note", text=note)
check(t.startswith("typed %d chars ok" % len(note)) and json.dumps(note, ensure_ascii=False) in c.ok("nodes"),
      "Trip note keeps spaces, a blank line and Unicode")
check(c.tool("type", selector="field=true", clear="false", text="oops")[1].get("isError"),
      "non-boolean clear refused")
c.ok("type", tap_text="Trip note", clear=True, text="replacement")
check('"replacement"' in c.ok("nodes"), "replace the focused multiline note by its label")
c.ok("type", clear=True, text=note)
check(json.dumps(note, ensure_ascii=False) in c.ok("nodes"), "replacement preserves blank lines, spaces and Unicode")
c.ok("type", clear=True, text="")
check(json.dumps(note, ensure_ascii=False) not in c.ok("nodes"), "clear the focused note without typing")
c.ok("tap", text="Home")

t = c.ok("tap", ref=fab[0])
print("tap answer:\n" + t)
check('"FAB clicks: 0" -> "FAB clicks: 1"' in t, "tap the FAB, read the new count from the change")
t2 = c.ok("tap", ref=fab[0])
check('"FAB clicks: 1" -> "FAB clicks: 2"' in t2, "the reference stays valid: second tap")
action_bytes = len(t2)
t = c.ok("nodes", selector="resId=fab")
check(t.splitlines()[1:] and t.splitlines()[1].split()[0] == fab[0] and "#fab" in t, "nodes by selector: the FAB by its test tag, with its ref: " + t)
t, res = c.tool("tap", selector="resId=fab", read="colour=red")
check(res.get("isError") and "unknown selector key" in t and "FAB clicks: 2" in c.ok("nodes"),
      "invalid read selector refused before tapping")
t = c.ok("tap", selector="resId=fab", until="text=FAB clicks: 3", read="resId=fab")
check("waited " in t and "#fab" in t, "conditional tap reads the FAB")
check('"FAB clicks: 2" -> "FAB clicks: 3"' in t, "tap by selector")

t, res = c.tool("steps", steps=[
    dict(action="tap", selector="resId=fab", until="text=FAB clicks: 3 absent"),
    dict(action="tap", selector="resId=fab", until="text=Never here", timeout_ms=150),
    dict(action="tap", selector="resId=fab")])
check(res.get("isError") and "1. tap" in t and "2. tap failed" in t and "ran, do not repeat" in t
      and "timed out" in t and "screen:" in t and "3. tap" not in t, "trace stops at failed wait: " + t)
check("FAB clicks: 5" in c.ok("nodes"), "neither repeated the failed action nor ran the next")
t = c.ok("tap", ref=fab[0], count=2, until="text=FAB clicks: 7", read="resId=fab")
check('"FAB clicks: 5" -> "FAB clicks: 7"' in t and t.count("waited ") == 1 and "#fab" in t,
      "a double tap waits and reads once, with one diff for both taps")
t = c.ok("steps", steps=[dict(action="tap", text="Trips", until="text=Italian vacation", read="desc=Rename")])
check("waited " in t and "#rename-0" in t, "steps returns selected nodes")
c.ok("tap", text="Home")
t = c.ok("tap", sequence=[dict(text="Trips"), dict(text="Italian vacation")], delay_ms=0)
check('"Roman vacation"' in t, "a sequence with no delay taps the row its first tap revealed: " + t)
c.ok("tap", selector="resId=rename-0")
c.ok("tap", text="Home")
t = c.ok("tap", text="Trips")
check("Italian vacation" in t and "Tokyo weekend" in t, "tap by text switches tab")
t = c.ok("tap", text="Italian vacation")
check('"Roman vacation"' in t and "Italian" in t, "rename a trip: the answer shows the new name")
# Three "Rename" icons share a label: a selector that names them all is refused with each one; their test tags tell them apart.
t, res = c.tool("tap", selector="desc=Rename")
check(res.get("isError") and "3 nodes match" in t and "#rename-2" in t, "an ambiguous selector names its matches, taps none: " + t)
# The SQLite database must come from the checkpoint even if the source keeps writing.
c.ok("checkpoint")
t = c.ok("tap", selector="desc=Rename resId=rename-0")
check('"Roman vacation" -> "Italian vacation"' in t, "the first trip's icon by its tag renames it back")
c.ok("restore", checkpoint="c1")
check("Roman vacation" in c.ok("nodes", instance="a2"), "checkpoint restores the renamed database row")
c.ok("tap", instance="a2", selector="resId=rename-1")
# Read the source database again, rather than its remembered list.
c.ok("tap", instance="a1", text="Home")
c.ok("tap", instance="a1", text="Trips")
check("Tokyo weekend" not in c.ok("nodes", instance="a2") and "Tokyo weekend" in c.ok("nodes", instance="a1"),
      "database writes in the branch leave the source alone")
c.ok("quit", instance="a2")
c.ok("drop_checkpoint", checkpoint="c1")
# After leaving and returning to Trips, re-query Rename nodes and act on a fresh unique selector (#1024).
c.ok("tap", text="Home")
c.ok("tap", text="Trips")
t, res = c.tool("tap", selector="desc=Rename")
check(res.get("isError") and "3 nodes match" in t, "ambiguous Rename still refused after returning to screen: " + t)
after_ambig = c.ok("nodes")
check("Italian vacation" in after_ambig and "Tokyo weekend" in after_ambig and "Alps ski trip" in after_ambig,
      "ambiguous Rename left all trip names unchanged")
matches = c.ok("nodes", selector="desc=Rename")
check("#rename-0" in matches and "#rename-1" in matches and "#rename-2" in matches,
      "fresh Rename query lists all three tags: " + matches)
t = c.ok("tap", selector="desc=Rename resId=rename-1")
check('"Tokyo weekend" -> "Kyoto weekend"' in t or "Tokyo weekend" in t,
      "unique selector renamed second trip after screen return: " + t)
after_one = c.ok("nodes")
check("Italian vacation" in after_one and "Alps ski trip" in after_one and "Tokyo weekend" not in after_one,
      "only the targeted trip changed")
c.ok("tap", selector="desc=Rename resId=rename-1")
t = c.ok("type", selector="field=true", text="z")
check("typed 1 chars" in t, "type into the field a selector names: " + t.splitlines()[0])
check(c.tool("nodes", selector="colour=red")[1].get("isError"), "a selector with an unknown key is an error")
full = c.ok("nodes", bounds=True)
print("action answer %d bytes, nodes dump %d bytes (%.0f%%)" % (action_bytes, len(full), 100.0 * action_bytes / len(full)))
print("rename answer %d bytes" % len(t))
check(action_bytes < len(full) / 2, "a typical answer is under half a full dump")

# The inspection outline: views and Compose layout nodes, then names and call sites after `names on`.
t = c.ok("inspect")
check("AndroidComposeView" in t and "DecorView" in t and re.search(r"^\s+c\d+ ", t, re.M) is not None, "inspect: an outline with views and Compose nodes")
some = re.search(r"^\s+(c\d+) .*\[(\d+),(\d+),(\d+),(\d+)\]", t, re.M)
t = c.ok("inspect", action="node", id=some.group(1))
check('"modifiers"' in t or '"semantics"' in t, "inspect node: a layout node's details")
t = c.ok("inspect", action="names", value="on")
check(t.startswith("names on"), "inspect names on: " + t)
t = c.ok("inspect", text=".kt:")
check(re.search(r"\(\w+\.kt:\d+\)", t) is not None, "inspect: composables carry their file and line once names are on")
t = c.ok("inspect", action="at", x=411, y=900)
check("path: w" in t, "inspect at: the node at a point and its path")
check(c.tool("inspect", action="node", id="../x")[1].get("isError"), "inspect node: an id that is not one is refused")
c.ok("inspect", action="names", value="off")

t = c.ok("device", setting="appearance", value="dark")
check("appearance dark" in t, "dark appearance")
r = c.tool("screenshot")[1]
img = [x for x in r["content"] if x["type"] == "image"]
check(len(img) == 1 and len(img[0]["data"]) > 100, "screenshot returns an image")
print("screenshot (640 px): %d bytes base64" % len(img[0]["data"]))
check(c.tool("device", setting="appearance", value="; rm -rf")[1].get("isError"), "device value validated")
check(c.tool("record", action="save", name="../evil")[1].get("isError"), "record name cannot hold a path")
t = c.ok("record", action="save", name="journey")
path = os.path.join(out, "journey.apkrec")
check(os.path.exists(path) and zipfile.is_zipfile(path), "recording saved to the output folder: " + t)
check(c.ok("activity").endswith("MainActivity"), "activity")
check("[apksim]" not in c.ok("logcat", lines=5), "logcat tail has app lines only")
check("not on screen" in c.tool("tap", ref="e999")[0], "stale ref reports itself")
check(c.tool("open_url", url="file:///etc/hosts")[1].get("isError"), "file: links refused")
# A new JVM keeps the port but starts with no lease, feed or cursor. Never repeat the restart action.
c.ok("record", action="stop")
for move, target, prefix in (("clear", {"tap_text": "Original"}, ""), ("clear", {}, ""),
                             ("letter", {"tap_text": "Original"}, "a"), ("line", {}, "a\n")):
    c.ok("open_url", url="apksim://edittext?move=" + move)
    t, result = c.tool("type", clear=True, text=prefix + "private", **target)
    screen = c.ok("nodes")
    check(result.get("isError") and "editor changed" in t and "private" not in t
          and ' "Other field" hint=' in screen and json.dumps(prefix or "Type here") in screen and "private" not in screen,
          "stop replacement when focus moves on %s (%s)" % (move, "targeted" if target else "focused"))
    c.ok("back")
c.ok("open_url", url="apksim://edittext")
c.ok("type", text="earlier" * 24, until="field=true")
c.ok("type", clear=True, text="later")
check('"later"' in c.ok("nodes"), "an already true until cannot let a replacement overtake queued text")
c.ok("back")
for strip in (0, 4, 5):
    c.ok("open_url", url="apksim://edittext?strip=%d" % strip)
    visible = strip > 4
    count = int(visible)
    check("| %d nodes" % count in c.ok("nodes", selector="field=true"), "editor viewport, %d px" % strip)
    t = c.ok("key", key="DPAD_LEFT", until="field=true" + ("" if visible else " absent"), read="field=true", timeout_ms=500)
    check("read: %d visible" % count in t, "wait and read agree on a %d px strip" % strip)
    t, result = c.tool("type", clear=True, text="")
    check(bool(result.get("isError")) != visible, "untargeted clear checks a %d px strip" % strip)
    c.ok("back")
c.ok("tap", text="Trips")
c.ok("type", tap_text="Trip note", text="unfinished draft")
check("unfinished draft" in c.ok("nodes"), "unsaved draft visible before death")
c.ok("device", setting="home")
c.ok("cursor", value="on")
c.ok("claim")
t = c.ok("device", setting="process-death")
screen = c.ok("nodes")
check("new JVM" in t and "Trip note" in screen and "unfinished draft" not in screen,
      "restored saveable tab, lost remember-only draft")
check(c.ok("claim", action="status") == "free" and c.ok("cursor") == "cursor on", "new JVM lost lease, kept cursor")
c.ok("open_url", url="apksim://faults")
c.ok("tap", text="Add to saved")
c.ok("tap", text="Views version")
c.ok("device", setting="process-death")
check(c.ok("activity").endswith("FaultsViewsActivity"), "repeat from foreground restores top activity")
c.ok("back")
check("saved: 1" in c.ok("nodes"), "Back reveals restored state in the activity underneath")
c.ok("cursor", value="on")
c.ok("claim")
c.tool("open_url", url="apksim://exit?kind=restart")
end = time.monotonic() + 20
while time.monotonic() < end:
    t, res = c.tool("claim", action="status")
    if not res.get("isError") and t == "free":
        break
    time.sleep(0.1)
else:
    raise SystemExit("MCP did not recover after restart: " + t)
check(any(e["detail"].endswith("MainActivity") for e in json.loads(c.ok("events"))["events"] if e["kind"] == "activity")
      and c.ok("cursor") == "cursor on", "reconnect restores events and cursor without reclaiming writes")
c.ok("quit")
p.stdin.close()
p.wait(30)
check(p.returncode == 0, "server exits cleanly")
# --- no call blocks for ever: a stand-in launcher whose instance goes quiet (needs the timeouts to pass)
import signal, textwrap
FAKE = textwrap.dedent("""\
    #!/usr/bin/env python3
    import json, os, socket, sys, threading, time
    mode = os.environ["FAKE_MODE"]
    srv = socket.socket(); srv.bind(("127.0.0.1", 0)); srv.listen(8)
    print("[apksim] control port %d" % srv.getsockname()[1], file=sys.stderr, flush=True)
    def serve(c):
        f = c.makefile("rw")
        commands = []
        for line in f:
            w = line.split()[0]
            if mode == "burst":
                if w in ("tap", "settle"):
                    commands.append(line.strip() if w == "tap" else w)
                if w == "activity":
                    f.write("|".join(commands) + "\\n"); f.flush(); continue
            if w == "ui-tree" and mode != "silent":
                records = [[0, "View", "", "v", [0, 0, 10, 10], "Hello", "", "", "v1"]]
                if mode == "dup":
                    records.append([0, "View", "", "v", [0, 20, 10, 30], "Hello", "", "", "v2"])
                # The tap is only queued: until a settle, Next is still at its old place.
                if mode == "burst" and "tap 7 9" in commands[-2:]:
                    box = [10, 20, 20, 30] if commands[-1] == "settle" else [50, 60, 60, 70]
                    records = [[0, "View", "", "v", box, "Next", "", "", "v3"]]
                if mode == "visible" and len(line.split()) > 2 and "visible=true" not in line.split():
                    f.write("error: offscreen match\\n")
                else:
                    f.write(json.dumps(["x.Main", 822, 1782, records]) + "\\n")
                f.flush(); continue
            if mode == "silent" or (mode == "hangtap" and w == "tap") or (mode == "hangwait" and w == "wait"):
                time.sleep(3600)
            if mode == "visible" and w in ("wait", "ui"):
                if "visible=true" not in line.split():
                    f.write("error: offscreen match\\n")
                else:
                    f.write(('{"count":0,"nodes":[]}' if w == "ui" else "ok 1") + "\\n")
                f.flush(); continue
            if mode == "err" and w in ("type64", "replace64"):
                f.write("error: rejected " + line); f.flush(); continue
            if mode == "err" and w not in ("nodes", "activity", "config", "settle", "quit", "events"):
                f.write("error: nope\\n"); f.flush(); continue
            if w == "quit":
                f.write("ok\\n"); f.flush(); os._exit(0)
            f.write({"nodes": '[0,0,10,10] text="Hello" ; ' + ('[0,20,10,30] text="Hello" ; ' if mode == "dup" else ''), "activity": "x.Main", "config": "mBounds=Rect(0, 0 - 822, 1782)"}.get(w, "ok") + "\\n"); f.flush()
    while True:
        c, _ = srv.accept(); threading.Thread(target=serve, args=(c,), daemon=True).start()
""")
fake = os.path.join(out, "fake-apksim")
open(fake, "w").write(FAKE)
os.chmod(fake, 0o755)


def stuck(mode, call, launch=4):
    os.environ["FAKE_MODE"] = mode
    q = subprocess.Popen([sys.executable, os.path.join(ROOT, "scripts/mcp.py"), "--apps", os.path.dirname(apk), "--out", out,
                          "--apksim", fake, "--call-timeout", str(call), "--launch-timeout", str(launch)],
                         stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    signal.alarm(60)  # without the bound these would wait for ever: the check fails
    return q, Client(q, True)


t0 = time.time()
q, qc = stuck("silent", 3)
t, res = qc.tool("launch", apk=apk)
check(res.get("isError") and time.time() - t0 < 20, "launch whose instance never answers ends in an error (%.0f s)" % (time.time() - t0))
q.stdin.close(); q.wait(30)
t0 = time.time()
q, qc = stuck("hangtap", 3)
qc.ok("launch", apk=apk)
t, res = qc.tool("tap", x=5, y=5)
check(res.get("isError") and "did not answer" in t and time.time() - t0 < 20, "a tap the app never answers ends in an error")
check("Hello" in qc.ok("nodes"), "the next call works on a new connection")
q.stdin.close(); q.wait(30)
q, qc = stuck("visible", 5)
qc.ok("launch", apk=apk)
check("0 visible" in qc.ok("back", until="text=Clipped absent", read="text=Clipped"),
      "until and read both filter out clipped nodes")
q.stdin.close(); q.wait(30)
q, qc = stuck("hangwait", 2)
qc.ok("launch", apk=apk)
t0 = time.monotonic()
t, res = qc.tool("steps", steps=[dict(action="back", until="text=Missing", timeout_ms=60000)] * 3)
check(res.get("isError") and "1. back failed" in t and "ran, do not repeat" in t and "2. back" not in t
      and time.monotonic() - t0 < 6, "one call deadline bounds even a stalled wait")
q.stdin.close(); q.wait(30)
# --- tap bursts: the stand-in's activity lists taps and settles, including the launch settle
q, qc = stuck("burst", 1)
qc.ok("launch", apk=apk)
point = dict(x=7, y=9)
for bad in (dict(count=0), dict(count=11), dict(count=True), dict(count=2, ref="e1"), dict(delay_ms=-1), dict(delay_ms=1001)):
    check(qc.tool("tap", **point, **bad)[1].get("isError"), "refused before tapping: %s" % bad)
for bad in (dict(sequence=[]), dict(sequence=[point] * 51), dict(sequence=[point], count=2),
            dict(sequence=[point], ref="e1"), dict(sequence=[point, dict(point, ref="e1")]),
            dict(sequence=[point, dict(x=3)]), dict(sequence=[point, dict(text=4)]), dict(sequence=[point, dict(ref="bad")])):
    check(qc.tool("tap", **bad)[1].get("isError"), "invalid tap sequence refused: %s" % str(bad)[:80])
check(qc.ok("activity") == "settle", "validated the whole sequence before sending any input")
t, res = qc.tool("tap", sequence=[dict(ref="e1"), point, dict(text="Next")], delay_ms=0)
check(not res.get("isError") and qc.ok("activity") == "settle|tap 5 5|tap 7 9|settle|tap 15 25|settle",
      "a sequence looks up a label once the tap before it is drawn, and waits for nothing before a point")
qc.ok("tap", ref="e1", count=10, delay_ms=0)
check(qc.ok("activity").endswith("|settle" + "|tap 5 5" * 10 + "|settle"), "ten taps at one point, one settle")
t, res = qc.tool("tap", sequence=[point, dict(ref="e999"), point])
check(res.get("isError") and "2 of 3" in t and "e999" in t and qc.ok("activity").endswith("|settle|tap 7 9|settle"),
      "a stale ref stops the sequence and reports progress")
t, res = qc.tool("steps", steps=[dict(action="tap", x=1, y=2, count=10, delay_ms=1000), dict(action="tap", **point)])
check(res.get("isError") and "timed out" in t and "1 confirmed" in t and qc.ok("activity").endswith("|tap 7 9|settle|tap 1 2"),
      "a delay beyond the call deadline stops both the burst and the remaining steps")
q.stdin.close(); q.wait(30)
# A delay can leave less than 200 ms for the next reply. Check the socket budget without timing the scheduler.
import mcp
from unittest.mock import Mock, patch
conn = Mock()
conn.rf.readline.return_value = "ok\n"
with patch.object(mcp, "left", return_value=0.05):
    mcp.Instance.cmd(conn, "tap 3 4")
check(conn.sock.settimeout.call_args[0] == (0.05,), "a late tap gets only the remaining 50 ms")

# Change the screen between handing out refs and dispatching input. Keep the real parsing and diff.
def changed_screen(before, after, refresh=False):
    server = mcp.Server.__new__(mcp.Server)
    inst = Mock(id="a1", tree=mcp.Tree(), engine="apksim", last_activity="Main", ios=False, flat_nodes=False)
    server.inst = {inst.id: inst}
    inst.tree.update(mcp.parse_tree(before, (100, 100)))
    if refresh:
        inst.tree.update(mcp.parse_tree(after, (100, 100)))
    commands = []

    def cmd(text):
        commands.append(text)
        return {"ui-tree mcp": json.dumps(["x.Main", 100, 100, after]), "settle 2500 150": "settled"}.get(text, "ok")

    inst.cmd = cmd
    try:
        reply = server.t_tap({"ref": "e1"})
    except mcp.Fail as error:
        reply = str(error)
    return reply, [c for c in commands if c.startswith("tap ")]


def node(depth, box, flags="v", text="", tag="", role="View", desc="", uid="v1"):
    return [depth, role, tag, flags, box, text, desc, "", uid]


def rename(y, tag):
    return [node(0, [0, y, 40, y + 20], "cv", tag=tag), node(1, [2, y, 10, y + 10], desc="Rename")]


screen = [node(0, [-10, 0, 90, 80], "sv"), node(1, [-10, 20, 100, 100], "sv"),
          node(2, [-50, -10, 140, 130], "cv", tag="row"), node(3, [5, 20, 20, 40]),
          node(3, [30, 20, 60, 40], text="Row"), node(2, [0, 76, 100, 90], "cv", text="Sliver"),
          node(0, [0, 10, 45, 70], "cv", text="Check"), node(1, [1, 10, 15, 30], text="Check"),
          node(1, [2, 20, 25, 50], "kvS", text="Check", role="Switch")]
rows = mcp.parse_tree(screen, (70, 100))
check(len(rows) == 3 and rows[0]["box_id"] == "row" and mcp.center(rows[0]) == (35, 50)
      and rows[2]["selected"] and rows[2]["duplicate"] and all(n["click"] for n in rows),
      "clip nested scroll areas, fold a decorative sibling and keep a duplicate-labelled switch")
rows = mcp.parse_tree([node(0, [0, 0, 50, 40], "ckv", tag="save"),
                       node(1, [2, 2, 30, 35], desc="Save"), node(1, [0, 0, 50, 40], role="CheckBox")], (100, 100))
check(len(rows) == 1 and mcp.label(rows[0]) == "Save" and rows[0]["id"] == "save",
      "a passive role node adds no second checkbox beside the real control")
captions = []
for number, y in [(1, 0), (10, 30)]:
    captions += [node(0, [0, y, 80, y + 25], "cv"),
                 node(1, [0, y, 30, y + 10], text="Item %d" % number, role="TextView"),
                 node(1, [0, y + 12, 30, y + 22], text="Day trip", role="TextView"),
                 node(1, [60, y, 80, y + 20], "ckv", text="Save")]
server = mcp.Server.__new__(mcp.Server)
inst = Mock(id="a1", tree=mcp.Tree(), engine="apksim", last_activity="Main", ios=False, flat_nodes=False)
inst.cmd.return_value = json.dumps(["x.Main", 100, 100, captions])
rows = server.nodes(inst)
check(len(rows) == 4 and [mcp.label(n) for n in rows[1::2]] == ["Save", "Save"]
      and server.tap_point(inst, {"text": "Item 1"}) == (40, 12),
      "a compact row keeps exact text targeting and its separate Save control")
editor = [node(0, [0, 0, 40, 20], "eFv", text="Note")]
inst = Mock(id="a1", tree=mcp.Tree(), engine="apksim", last_activity="Main", ios=False, flat_nodes=False)
server.inst = {inst.id: inst}
inst.tree.update(mcp.parse_tree(editor, (100, 100)))
inst.cmd.side_effect = lambda cmd: json.dumps(["x.Main", 100, 100, editor]) if cmd == "ui-tree mcp" else "ok"
server.t_type(dict(ref="e1", clear=True, text="a"))
check([c.args[0] for c in inst.cmd.call_args_list] ==
      ["ui-tree mcp", "replace64 YQ== v1", "settle 2500 150", "ui-tree mcp"],
      "focused type verifies the editor and skips the tap and focus settle")
inst.cmd.reset_mock()
inst.cmd.side_effect = lambda cmd: "error: changed focus" if cmd.startswith("clear-text") else json.dumps(["x.Main", 100, 100, editor])
try:
    server.t_type(dict(ref="e1", clear=True, text=""))
except mcp.Fail as err:
    check("changed focus" in str(err) and len(inst.cmd.call_args_list) == 2, "a failed clear stops before typing")
else:
    check(False, "a failed clear must stop before typing")
for uid, hint in (("v2", "Amount"), ("v1", "Quantity"), ("v2", "Quantity")):
    original = node(0, [0, 0, 40, 20], "eFv", text="7", role="EditText")
    original[7] = "Amount"
    replacement = original[:7] + [hint, uid]
    inst.tree = mcp.Tree()
    inst.tree.update(mcp.parse_tree([original], (100, 100)))
    inst.cmd.reset_mock()
    inst.cmd.side_effect = lambda cmd: json.dumps(["x.Main", 100, 100, [replacement]])
    try:
        server.t_type(dict(ref="e1", clear=True, text="8"))
    except mcp.Fail:
        check([c.args[0] for c in inst.cmd.call_args_list] == ["ui-tree mcp"],
              "a new editor with the same value gets no tap, clear or typing")
    else:
        check(False, "a replacement field must invalidate the ref")
    inst.tree.update(mcp.parse_tree([replacement], (100, 100)))
    check(inst.tree.nodes[0]["ref"] != "e1", "a refresh retires a replaced editor ref")
inst.cmd.reset_mock()
inst.tree.update([])
server.t_tap(dict(x=1, y=2))
check([c.args[0] for c in inst.cmd.call_args_list] == ["tap 1 2", "settle 2500 150", "ui-tree mcp"],
      "coordinate tap takes three commands even with an empty previous tree")

first, second = rename(0, "row-1"), rename(40, "row-2")
t, taps = changed_screen(first + second, rename(0, "row-2") + rename(40, "row-1"))
check(taps == ["tap 20 50"] and "e1 shifted from 20,10 to 20,50" in t and "no change" in t,
      "the ref follows its folded box's id when two identical icons trade places")
t, taps = changed_screen(first, rename(0, "row-2"))
check(not taps and "occupied" in t, "a replacement icon with the same label and position gets no tap")
t, taps = changed_screen(first, first + [node(0, [0, 0, 50, 35], "cv", text="Confirm")])
check(not taps and "occupied" in t and "Confirm" in t, "a new control overlapping a still visible target blocks input")
duplicates = rename(0, "") + rename(40, "")
t, taps = changed_screen(duplicates, duplicates)
check(taps == ["tap 20 10"], "two rows with the same label stay tappable on an unchanged screen")
t, taps = changed_screen(duplicates, rename(40, ""))
check(not taps and "ambiguous" in t, "a vanished row does not redirect a tap to its sibling")
for y in (0, 40):
    t, taps = changed_screen(duplicates, rename(y, ""), refresh=True)
    check(not taps and "not on screen" in t, "a refresh retires both duplicate refs when only y=%d remains" % y)
t, taps = changed_screen([node(0, [0, 0, 40, 20], "cv", tag="delete")], [node(0, [0, 40, 40, 60], "cv", tag="delete")])
check(not taps and "no longer" in t, "a repeated resource id alone cannot move an unlabelled target")
t, taps = changed_screen(first, [node(0, [0, 60, 20, 80], text="Closed"), node(0, [0, 80, 20, 90], "ev", text="draft")])
check(not taps and "no longer on screen" in t and "Closed" in t and "draft" not in t,
      "a missing target reports fresh labels without field contents")

# --- an instance's `error:` answer is the tool's error; a targeted swipe names one node; a fractional density passes
q, qc = stuck("err", 5)
qc.ok("launch", apk=apk)
for bad in ("", "a\nb\rquit", "a\tb", "a\n\ud800"):
    t, res = qc.tool("type", text=bad, ref="e1")
    check(res.get("isError") and t.startswith("text:"), "invalid text rejected before tapping")
t, res = qc.tool("type", text="abc")
check(res.get("isError") and "line 1" in t and "YWJj" not in t and "abc" not in t,
      "a failed type hides even the encoded text")
t, res = qc.tool("type", clear=True, text="abc")
check(res.get("isError") and "replacement" in t and "YWJj" not in t and "abc" not in t,
      "a failed replacement hides even the encoded text")
for tool, kw in (("tap", dict(x=5, y=5)), ("key", dict(key="ENTER")), ("back", {}), ("swipe", dict(direction="up")),
                 ("device", dict(setting="appearance", value="dark")), ("open_url", dict(url="apksim://x"))):
    t, res = qc.tool(tool, **kw)
    check(res.get("isError") and "error: nope" in t, "%s: the instance's error is the tool's error" % tool)
q.stdin.close(); q.wait(30)
q, qc = stuck("dup", 5)
qc.ok("launch", apk=apk)
t, res = qc.tool("swipe", text="Hello", direction="up")
check(res.get("isError") and "2 nodes match" in t, "a swipe at a text two nodes share is refused, not sent to the first")
t, res = qc.tool("device", setting="device", value="1080x2400@2.625")
check(not res.get("isError"), "a fractional density is accepted: " + t.splitlines()[0])
q.stdin.close(); q.wait(30)
signal.alarm(0)
print("output folder:", sorted(os.listdir(out)))
print("FAILED: %d" % len(fails) if fails else "all checks passed")
sys.exit(1 if fails else 0)
