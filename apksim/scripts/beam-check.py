#!/usr/bin/env python3
"""Checks `apksim beam` (docs/beam.md) against a server that offers it, both started here on loopback.

    scripts/beam-check.py APK [--apksim ./apksim] [--server-port 47480] [--agent-port 47481]

Acts as the page does (each request with its page's Origin): the server's /api/beam and an app's SHA-256, size and
bytes; the agent's /beam/hello, a site that is not allowed refused, `apksim beam trust allow` letting it in, an
upload whose hash is not the one named refused, the APK sent once and found by its hash the second time, grants used
once and only by their own origin, a session that streams frames, takes a tap and ends with its tab, and `revoke`
refusing the site again. A second agent answers the prompt with "Always Allow" (`APKSIM_BEAM_CONSENT=allow`, for
checks only) and keeps that, and a site saved as refused stays refused.

Then what the Mac keeps (docs/beam.md phase 1c): `config` read at the agent's start; a build kept while a session of
it runs (another session's end sweeps meanwhile) and deleted with its cache entry once the last ends with `keep-days
0`; kept with a nonzero hold and found by hash again; a session kept with "keep on" (its slot renamed and listed by
`saved`, its build surviving the sweep), `run` reopening it with what the test app's slot screen wrote (APK: the test
app); `forget` erasing it and the next sweep its build; `save-sessions on` keeping every session; one agent per state
folder; `sweep` leaving a running agent's builds alone.

Then issue 181: `GET /beam/saved` listing a saved session to its own site only; the tab reopening it (`saved`) on a
copy that goes back over the saved slot when it ends, never two at once; and, when the Android SDK's apksigner and
keytool are here, `dataFrom`: a saved session of the test APK signed with a key of the check's own, a newer build
(one asset more, same key) started on a copy of it, and refused when altered after signing, when signed by another
key, or on the debug-signed saved session.

And a detached session taken back by a later tab (`--only attach`): attach_checks.

With --only art, pass testapks/keyboard-fixture/keyboard-fixture.apk. Only loopback, no browser or window.

Everything runs in a state folder of its own (`APKSIM_HOME`, removed at the end), so the Mac's own agent, trusted
sites and builds are not touched; its instances therefore start without the class cache or startup cache.
"""
import argparse
import base64
import hashlib
import http.client
import importlib.util
import io
import json
import os
import glob
import re
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import urllib.parse
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("servecheck", os.path.join(HERE, "serve-check.py"))
sc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sc)
check, WS = sc.check, sc.WS

A, B = "https://beam-check-a.example", "https://beam-check-b.example"
STATE = tempfile.mkdtemp(prefix="beam-check-")
# A detached session's window opens behind the others (Session.SHOW_WINDOW): somebody may be using this Mac meanwhile.
ENV = dict(os.environ, APKSIM_HOME=STATE, APKSIM_BEAM_WINDOW="background")
PKG = "dev.apksim.composeapp"
# The test app's slot screen (--activity SlotStateActivity) on the phone: its "Write" button on a fresh screen, used
# only when the screen cannot be read (write_point). The button moves whenever the screen gains a line or one wraps
# (saved values are longer than a fresh slot's), so a fixed point went stale: 680 was right until the screen grew.
WRITE = (130, 824)


def write_point(nodes_line):
    """Where the slot screen's "Write" button is now, from a `nodes` answer of its instance: the centre of the record
    with that text (the text's own node, or a clickable one that carries it), and whether it was found there."""
    m = re.search(r'\[(\d+),(\d+),(\d+),(\d+)\] [^;]*text="Write"', nodes_line or "")
    if not m:
        return WRITE[0], WRITE[1], False
    left, top, right, bottom = map(int, m.groups())
    return (left + right) // 2, (top + bottom) // 2, True


def tap_write(sess, nodes_line):
    """Taps "Write" as the tab would (touch down and up through the session's socket): the frames that followed, and
    where it tapped, for the check's line (a tap at the fixed point says so: the screen could not be read)."""
    x, y, found = write_point(nodes_line)
    after = sess.after([f"touch down {x} {y}", f"touch up {x} {y}"], 2)
    return after, f"at {x},{y}" + ("" if found else ", the fixed point: the screen's nodes had no Write")


def empty(folder):
    """Removes a folder's files, as a check that wants the agent without a build again. The agent sweeps its uploads
    itself after each start's answer (an id whose build is gone goes too), so a file listed here may be gone by the
    time it is removed: that is the same end."""
    for f in glob.glob(os.path.join(folder, "*")):
        try:
            os.remove(f)
        except FileNotFoundError:
            pass


def req(port, method, path, origin=None, body=None, headers=None, host=None):
    """(status, headers, body) of one request to 127.0.0.1:port, as a page on `origin` would send it."""
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=60)
    h = {"Host": host or f"127.0.0.1:{port}"}
    if origin:
        h["Origin"] = origin
    if isinstance(body, (dict, list)):
        body = json.dumps(body).encode()
        h["Content-Type"] = "application/json"
    h.update(headers or {})
    try:
        c.request(method, path, body=body, headers=h)
    except (BrokenPipeError, ConnectionResetError):
        pass  # refused before the body was read (the agent answers and closes): the answer is still there
    r = c.getresponse()
    data = r.read()
    c.close()
    return r.status, {k.lower(): v for k, v in r.getheaders()}, data


def wait_up(port, path, seconds=60):
    end = time.time() + seconds
    while time.time() < end:
        try:
            if req(port, "GET", path)[0] == 200:
                return True
        except OSError:
            time.sleep(0.3)
    return False


def trust(apksim, *args):
    return beam(apksim, "trust", *args)


def beam(apksim, *args, timeout=60):
    return subprocess.run([apksim, "beam", *args], capture_output=True, text=True, env=ENV, timeout=timeout)


def agent(apksim, port, consent, *extra):
    env = dict(ENV, APKSIM_BEAM_CONSENT=consent)
    log = open(os.path.join(STATE, f"agent-{port}-{time.time():.0f}.log"), "w")
    p = subprocess.Popen([apksim, "beam", "--port", str(port), *extra], env=env, stdout=subprocess.DEVNULL, stderr=log, text=True)
    p.logfile = log.name
    if not wait_up(port, "/beam/hello"):
        p.kill()
        sys.exit("the agent did not come up: " + open(log.name).read()[-2000:])
    return p


def until(pred, seconds):
    end = time.time() + seconds
    while time.time() < end:
        if pred():
            return True
        time.sleep(0.2)
    return pred()


def build_file(sha):
    return os.path.join(STATE, "beam", "uploads", sha + ".apk")


def cache_entries(sha):
    """The build's caches: the agent's translated classes (moved there as each session ends) and any apksim cache entry
    (a beamed instance keeps its own in its scratch; `beam run`, an ordinary launch, makes one)."""
    return glob.glob(os.path.join(STATE, "cache", sha + ".apk-*")) + glob.glob(os.path.join(STATE, "beam", "cache", sha))


def build_classes(sha):
    return glob.glob(os.path.join(STATE, "beam", "cache", sha, "classes", "*", "*.pack"))


def sandbox_checks(apksim, apk):
    """The beam sandbox's profile (docs/beam.md "The beam sandbox"), probed with shell commands run inside it."""
    listener = socket.socket()
    listener.bind(("127.0.0.1", 0))
    listener.listen(8)
    lport = listener.getsockname()[1]
    standby = os.path.join(tempfile.gettempdir(), f"apksim-standby-beamcheck{os.getpid()}.sock")
    unix = socket.socket(socket.AF_UNIX)
    try:
        os.unlink(standby)
    except OSError:
        pass
    unix.bind(standby)
    unix.listen(1)
    victim = subprocess.Popen(["sleep", "120"])  # another process of the visitor's
    if not subprocess.run(["pbpaste"], capture_output=True).stdout:
        subprocess.run(["pbcopy"], input=b"x")  # something on the clipboard, so an allowed read would show it
    other_sock = os.path.join(tempfile.gettempdir(), f"beam-check-agent{os.getpid()}.sock")
    agent_like = socket.socket(socket.AF_UNIX)
    try:
        os.unlink(other_sock)
    except OSError:
        pass
    agent_like.bind(other_sock)
    agent_like.listen(1)
    import glob as _glob
    tty = next((t for t in sorted(_glob.glob("/dev/ttys[0-9]*")) if os.stat(t).st_uid == os.getuid() and os.access(t, os.R_OK)), None)
    os.makedirs(os.path.join(STATE, "beam"), exist_ok=True)
    os.makedirs(os.path.join(STATE, "autofill"), exist_ok=True)
    other = os.path.join(STATE, "cache", "data", "dev.example", "default")
    os.makedirs(other, exist_ok=True)
    os.makedirs(os.path.join(STATE, "cache", "data", "dev.example", "beam-0"), exist_ok=True)
    os.makedirs(os.path.join(STATE, "cache", "data", "dev.example.empty"), exist_ok=True)
    os.makedirs(os.path.join(STATE, "cache", "framework"), exist_ok=True)
    for f in (os.path.join(STATE, "beam", "trust.json"), os.path.join(STATE, "autofill", "x.properties"), os.path.join(other, "x"),
              os.path.join(STATE, "cache", "framework", "probe.arsc")):
        if not os.path.exists(f):
            open(f, "w").write("secret\n")
    # The checkout's own work/ (the state folder unless APKSIM_HOME moves it, as here): planted files, removed below.
    rw = os.path.join(os.path.realpath(os.path.dirname(HERE)), "work")
    planted = [os.path.join(rw, "autofill", "beam-check-probe.properties"),
               os.path.join(rw, "cache", "data", "dev.example.beamcheck", "default", "x")]
    made = [f for f in planted if not os.path.exists(f)]
    autofill_was = os.path.isdir(os.path.join(rw, "autofill"))
    for f in made:
        os.makedirs(os.path.dirname(f), exist_ok=True)
        open(f, "w").write("secret\n")
    # The tools the probes below are made of, which the profile lets run for this check alone (an app starts none of them:
    # program_checks): 126 is a tool that could not be started, whose "denied" would say nothing.
    tools = "bash cat ls mkdir mv rmdir ln sleep touch head nc nslookup pbpaste dscacheutil grep"
    probes = [
        ("allowed", f"(this check) start the tools of its probes ({tools})",
         f"for t in {tools}; do $t --no-such-option </dev/null; case $? in 126|127) exit 1;; esac; done"),
        ("allowed", "write its own scratch", "touch $S/tmp/$$/probe"),
        ("denied", "read sign-ins saved in the apksim folder's work/ (the state folder elsewhere)", "cat $R/work/autofill/beam-check-probe.properties"),
        ("denied", "read app data in the apksim folder's work/", "cat $R/work/cache/data/dev.example.beamcheck/default/x"),
        ("allowed", "write a beam data slot", "touch $S/cache/data/dev.example/beam-0/probe"),
        ("allowed", "read apksim's jar", "head -c 4 $R/work/apksim.jar"),
        ("allowed", "reach the internet's resolver", "nslookup -timeout=3 example.com"),
        ("denied", "read the agent's trusted sites", "cat $S/beam/trust.json"),
        ("denied", "read saved autofill sign-ins", "cat $S/autofill/x.properties"),
        ("denied", "read another app's data", "cat $S/cache/data/dev.example/default/x"),
        ("denied", "write the shared class cache", "mkdir -p $S/cache/classes/probe"),
        # The framework's inflated resource table (MappedResources): mapped from the cache other launches wrote.
        ("allowed", "read the framework's resource table in the cache", "head -c 4 $S/cache/framework/probe.arsc"),
        ("denied", "write the framework's resource table in the cache", "touch $S/cache/framework/probe2.arsc"),
        ("denied", "replace the framework's resource table in the cache", "echo x >> $S/cache/framework/probe.arsc"),
        ("denied", "write another app's data", "touch $S/cache/data/dev.example/default/probe"),
        ("denied", "write another process's scratch", "touch $S/tmp/1/probe"),
        ("denied", "edit the agent's trusted sites", "echo x >> $S/beam/trust.json"),
        ("denied", "read a file in the home folder", "head -c 1 $HOME/Library/Preferences/.GlobalPreferences.plist"),
        ("denied", "list the home folder", "ls $HOME"),
        ("denied", "connect to a loopback port (another instance, the agent)", f"nc -z -w 2 127.0.0.1 {lport}"),
        ("denied", "connect to a standby's socket", f"nc -U -z {standby}"),
        ("denied", "connect to any other local socket (an ssh-agent's, a container engine's)", f"nc -U -z {other_sock}"),
        ("denied", "signal another of the visitor's processes", f"kill -0 {victim.pid}"),
        ("allowed", "signal itself", "sh -c 'kill -0 $$'"),
        # A terminal of the visitor's (opened, not read): a cold-launched instance shares the agent's terminal session.
        *([("denied", f"open a terminal of the visitor's ({tty})", f"exec 3< {tty}")] if tty else []),  # its own pid: the ( ) the probe runs in is a child
        # A child is in the same sandbox: it stands in for whatever else could be.
        ("denied", "signal a process in its own sandbox (another beamed session)", "sleep 3 & kill -0 $!"),
        ("denied", "read the Mac's clipboard (the pasteboard service)", "pbpaste >/dev/null && [ -n \"$(pbpaste)\" ]"),
        ("allowed", "look a name up through the system resolver", "dscacheutil -q host -a name example.com | grep -q ip_address"),
        # The JDK's dual-stack sockets reach 127.0.0.1 as ::ffff:127.0.0.1, which the loopback rule alone let through.
        ("denied", "connect to loopback as ::ffff:127.0.0.1 (IPv6)", f"nc -6 -z -w 2 ::ffff:127.0.0.1 {lport}"),
        ("denied", "write the temp folder (the launcher's link to its libraries is there)", "touch ${TMPDIR:-/tmp}/beam-check-probe"),
        ("denied", "write apksim's own files (an install outside the home folder)", "touch $R/work/beam-check-probe"),
        ("denied", "read another process's scratch", "cat $S/tmp/1/shared.txt"),
        ("denied", "write /tmp", "touch /private/tmp/beam-check-probe"),
        # A new app's folder may be made (for its beam-N slots), but no app's folder renamed (into its scratch, to read
        # it there) or removed.
        ("allowed", "make a new app's data folder", "mkdir $S/cache/data/dev.example.new$$"),
        ("denied", "rename another app's data folder into its scratch", "mv $S/cache/data/dev.example $S/tmp/$$/stolen"),
        ("denied", "remove another app's data folder", "rmdir $S/cache/data/dev.example.empty"),
        # Only a folder: a link named for an app would lead the agent, which unpacks a moved session's data there,
        # into the home folder.
        ("denied", "make an app's data folder a link (to the home folder)", "ln -s $HOME $S/cache/data/dev.example.link$$"),
        ("denied", "make a file where an app's data folder goes", "touch $S/cache/data/dev.example.file$$"),
        ("allowed", "write a moved session's slot (bm + 12 hex)", "mkdir -p $S/cache/data/dev.example/bm0123456789ab-0 && touch $S/cache/data/dev.example/bm0123456789ab-0/.lock"),
        ("denied", "write a slot named like one but not (bm + 11 hex)", "mkdir -p $S/cache/data/dev.example/bm0123456789a-0"),
    ]
    script = "PATH=/bin:/usr/bin; S=$1; R=$2\n" + "\n".join(
        f"if ( {cmd} ) >/dev/null 2>&1; then echo 'allowed {i}'; else echo 'denied {i}'; fi" for i, (_, _, cmd) in enumerate(probes))
    os.makedirs(os.path.join(STATE, "tmp", "1"), exist_ok=True)
    open(os.path.join(STATE, "tmp", "1", "shared.txt"), "w").write("another instance's file\n")
    env = dict(ENV, APKSIM_BEAM_SANDBOX="1", APKSIM_SANDBOX_TEST=f"sh -c {sh_quote(script)} probe {sh_quote(os.path.realpath(STATE))} "
               f"{sh_quote(os.path.realpath(os.path.dirname(HERE)))}")
    try:
        r = subprocess.run([apksim, apk], capture_output=True, text=True, timeout=60, env=env)
    finally:
        for f in made:
            os.remove(f)
        shutil.rmtree(os.path.join(rw, "cache", "data", "dev.example.beamcheck"), ignore_errors=True)
        if not autofill_was:
            try:
                os.rmdir(os.path.join(rw, "autofill"))  # the check made it
            except OSError:
                pass
    got = dict(line.split(" ", 1)[::-1] for line in r.stdout.split("\n") if line.strip())
    for i, (want, what, _) in enumerate(probes):
        check(got.get(str(i)) == want, f"sandbox: a beamed app may{'' if want == 'allowed' else ' not'} {what} ({got.get(str(i))})")
    # Whatever the agent's environment says: an "already sandboxed" marker (ordinary, or the beam one claimed by hand)
    # or APKSIM_NOCACHE (training) never lets a beamed launch run without the beam profile.
    for extra in ({"APKSIM_SANDBOXED": "1"}, {"APKSIM_SANDBOXED": "beam"}, {"APKSIM_NOCACHE": "1"}):
        e = dict(ENV, APKSIM_BEAM_SANDBOX="1", **extra,
                 APKSIM_SANDBOX_TEST="/bin/ls /usr/lib >/dev/null || exit 1; if ( /bin/ls $HOME ) >/dev/null 2>&1; then echo unsandboxed; else echo sandboxed; fi")
        r = subprocess.run([apksim, apk], capture_output=True, text=True, timeout=60, env=e)
        check(r.stdout.strip().endswith("sandboxed") and "unsandboxed" not in r.stdout,
              f"sandbox: a beamed launch with {extra} in its environment still runs in it ({r.stdout.strip()[-20:]})")
    listener.close()
    unix.close()
    os.unlink(standby)
    agent_like.close()
    os.unlink(other_sock)
    victim.kill()


def program_checks(apksim, apk):
    """Issue 1640: what a beamed app can start on the Mac, tried by scripts/beam-exec-probe.java from a JVM in exactly the
    profile an app gets (the shell probes above need a few more programs). True when it can start or ask for nothing
    that opens a browser: link_checks, whose app opens web links, runs only then."""
    env = dict(ENV, APKSIM_BEAM_SANDBOX="1", APKSIM_SANDBOX_TEST="java:" + os.path.join(os.path.realpath(HERE), "beam-exec-probe.java"))
    r = subprocess.run([apksim, "--headless", apk], capture_output=True, text=True, timeout=120, env=env)
    if r.returncode:
        check(False, f"programs: probe failed ({r.returncode}): {r.stderr[-500:]}")
        return False
    got = {}
    for line in r.stdout.split("\n"):
        name, _, rest = line.partition(" ")
        if rest.split(" ")[0] in ("allowed", "denied"):
            got[name] = rest
    # cp clones its APK cache entry; java and env start its JVM, also for a restart in place; launchservicesd keeps the
    # list of running apps (it starts none), which a detached session's window needs to be in front and in the Dock.
    may = ("cp", "java", "java-through-env", "jsengine", "service:com.apple.coreservices.launchservicesd")
    may_not = ("open", "open-through-env", "open-through-a-link", "copy-of-open", "copy-made-by-cp", "own-script",
               "open-by-posix_spawn", "copy-by-posix_spawn", "sh", "bash", "zsh", "osascript", "perl", "launchctl", "true",
               "service:com.apple.lsd.open", "service:com.apple.lsd.openurl", "service:com.apple.lsd.mapdb",
               "service:com.apple.lsd.modifydb", "service:com.apple.coreservices.quarantine-resolver",
               "service:com.apple.SafariLaunchAgent", "service:com.apple.AuthenticationServicesCore.AuthenticationServicesAgent",
               "operation:lsopen", "operation:appleevent-send", "operation:job-creation")
    for want, names in (("allowed", may), ("denied", may_not)):
        for name in names:
            check(got.get(name, "").startswith(want + " "),
                  f"programs: a beamed app may{'' if want == 'allowed' else ' not'} use {name} ({got.get(name, r.stderr[-200:])[:120]})")
    return all(got.get(name, "").startswith(want + " ") for want, names in (("allowed", may), ("denied", may_not)) for name in names)


def link_checks(apksim, apk, gp):
    """Issue 1640: a link a beamed app opens outside itself goes to its tab, a sign-in with its way back, and nothing is
    opened on the Mac: its window is hidden, not absent, so it once took the ordinary instance's way (/usr/bin/open, or
    the system's sign-in session). A mail link, and the Finder (`reveal`), are nothing here. A state folder and agent of
    its own. Not to be run unless program_checks passed: a runtime that opened links would do it for real."""
    state = tempfile.mkdtemp(prefix="beam-check-links-")
    env = dict(os.environ, APKSIM_HOME=state, APKSIM_BEAM_CONSENT="allow", APKSIM_BEAM_WINDOW="background")
    origin = "http://links.beam-check.test"
    with open(apk, "rb") as f:
        body = f.read()
    start = {"sha256": hashlib.sha256(body).hexdigest(), "name": "beam-check.apk", "size": len(body), "options": []}
    subprocess.run([apksim, "beam", "trust", "allow", origin], capture_output=True, text=True, env=env, timeout=60)
    log = open(os.path.join(state, "agent.log"), "w")
    g = subprocess.Popen([apksim, "beam", "--port", str(gp)], stdout=subprocess.DEVNULL, stderr=log, env=env)

    def tell(pid, line):
        port = int(open(os.path.join(state, "tmp", str(pid), "control.port")).read().strip())
        with socket.create_connection(("127.0.0.1", port), timeout=30) as c:
            c.sendall((line + "\n").encode())
            return c.makefile("r", encoding="utf-8").readline().strip()

    def links(s):
        return [json.loads(t[2:]) for t in s.texts if t.startswith('d {"link"')]

    def sign_in(s, pid, query, seconds, wait=True):
        """The test app's sign-in screen, afresh, opens its page (?authorize=URL): the links the tab was told of."""
        s.texts.clear()
        tell(pid, "restart apksim://signin" + query)
        tell(pid, "wait until textContains=signin: not started present 15000")
        tapped = tell(pid, "tap-text Sign in")
        s.pump(seconds, until=lambda: wait and links(s))
        return links(s), tapped

    try:
        check(wait_up(gp, "/beam/hello"), "links: an agent")
        grant, _ = begin(gp, origin, start, body)
        s = open_session(gp, grant, origin)
        pid, sid = s.stats.get("pid", 0), session_info(s).get("id", "")
        check(len(s.frames) > 0 and pid > 0, f"links: a session streams (pid {pid})")
        # No redirect_uri of the app's own comes first: a plain link.
        page = "?authorize=" + urllib.parse.quote("https://plain.example.invalid/page?redirect_uri=http%3A%2F%2Fnot.the.app", safe="")
        got, tapped = sign_in(s, pid, page, 10)
        check(len(got) == 1 and got[0]["link"].startswith("https://plain.example.invalid/page?") and got[0]["redirect"] is None,
              f"links: a web link goes to the tab ({got}, {tapped})")
        page = "?authorize=" + urllib.parse.quote("https://signin.example.invalid/authorize", safe="")
        got, tapped = sign_in(s, pid, page, 10)
        check(len(got) == 1 and got[0]["link"].startswith("https://signin.example.invalid/authorize?")
              and got[0]["redirect"] == "apksim://signin-callback", f"links: a sign-in goes to the tab, with its way back ({got}, {tapped})")
        s.ws.send("open apksim://signin-callback?code=beam42")  # as the page sends the address its user pasted
        back = tell(pid, "wait until textContains=beam42 present 10000")
        check(back.startswith("ok"), f"links: the address the tab sends back finishes the sign-in ({back[:120]})")
        got, tapped = sign_in(s, pid, "?authorize=mailto:nobody@example.invalid", 2, wait=False)
        waiting = tell(pid, "wait until textContains=signin: waiting present 5000")
        check(got == [] and waiting.startswith("ok"), f"links: a mail link goes nowhere, and the app goes on ({got}, {waiting[:80]})")
        r = tell(pid, "reveal")
        check(r.startswith("error: reveal"), f"links: a beamed instance does not open the Finder ({r[:100]})")
        text = open(os.path.join(state, "beam", "logs", sid + ".log")).read()
        check(text.count("[apksim] link handed to the watching tab: ") == 2 and "opened on the Mac" not in text
              and "sign-in in the Mac's browser" not in text, "links: the session's log says so, and of nothing opened on the Mac")
        check(close_session(s), "links: the session ends with its tab")
    finally:
        stop(g)
        subprocess.run([apksim, "--stop-standbys"], env=env, capture_output=True)
        shutil.rmtree(state, ignore_errors=True)


def program_and_link_checks(apksim, apk, gp):
    if program_checks(apksim, apk):
        link_checks(apksim, apk, gp)
    else:
        check(False, "links: skipped because the sandbox probe failed")


def sh_quote(s):
    return "'" + s.replace("'", "'\\''") + "'"


def live_sandbox_checks(pid):
    """A running beamed instance, over its own control port: a screenshot into the agent's folder fails, into its own
    scratch works (the instance's own file operations, from inside the JVM)."""
    f = os.path.join(STATE, "tmp", str(pid), "control.port")
    if not os.path.exists(f):
        check(False, f"sandbox: the beamed instance's control port ({f})")
        return
    c = socket.create_connection(("127.0.0.1", int(open(f).read().strip())), timeout=30)
    io = c.makefile("rw")

    def cmd(line):
        io.write(line + "\n")
        io.flush()
        return io.readline().strip()
    # The Mac clipboard stays the Mac's: a beamed app neither reads what the visitor copies nor writes it (the visitor's
    # own clipboard is put back after).
    saved = subprocess.run(["pbpaste"], capture_output=True).stdout
    marker = f"beam-check-clipboard-{os.getpid()}"
    subprocess.run(["pbcopy"], input=marker.encode())
    time.sleep(1.5)
    app_clip = cmd("clipboard")
    cmd("clipboard set beam-check-from-the-app")
    time.sleep(1)
    mac_clip = subprocess.run(["pbpaste"], capture_output=True).stdout.decode(errors="replace")
    subprocess.run(["pbcopy"], input=saved)
    check(marker not in app_clip and "beam-check-from-the-app" not in mac_clip,
          f"sandbox: a beamed app does not see or set the Mac's clipboard (app has {app_clip[:40]!r})")
    bad = cmd(f"shot {os.path.join(STATE, 'beam', 'probe.png')}")
    good = cmd(f"shot {os.path.join(STATE, 'tmp', str(pid), 'probe.png')}")
    c.close()
    check(bad.startswith("error") and not os.path.exists(os.path.join(STATE, "beam", "probe.png")),
          f"sandbox: a beamed instance cannot write into the agent's folder ({bad[:80]})")
    check(not good.startswith("error") and os.path.exists(os.path.join(STATE, "tmp", str(pid), "probe.png")),
          f"sandbox: and writes its own scratch ({good[:60]})")


def download_checks(apksim, apk, sha, size):
    """Phase 2 (docs/beam.md): the agent downloads a build from the page's server with the server's ticket, in a state
    folder, server and agent of their own (tickets of 4 s, for expiry). A stand-in for single sign-on in front of the
    server (401 to anyone without its cookie) makes the agent ask the tab to send the APK instead."""
    import http.server
    import threading
    import urllib.request
    state = tempfile.mkdtemp(prefix="beam-check-dl-")
    env = dict(os.environ, APKSIM_HOME=state, APKSIM_BEAM_TICKET_SECONDS="4", APKSIM_BEAM_CONSENT="allow")
    sp, gp = free_port(), free_port()
    procs = []

    class SignIn(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            self.send_response(401)
            self.send_header("Content-Type", "text/html")
            self.end_headers()
            self.wfile.write(b"<html>sign in</html>")

        def log_message(self, *a):
            pass
    proxy = http.server.ThreadingHTTPServer(("127.0.0.1", 0), SignIn)
    threading.Thread(target=proxy.serve_forever, daemon=True).start()
    S, P = f"http://127.0.0.1:{sp}", f"http://127.0.0.1:{proxy.server_address[1]}"
    uploads = os.path.join(state, "beam", "uploads")
    try:
        procs.append(subprocess.Popen([apksim, "serve", "--port", str(sp), "--allow-beam", "--beam-port", str(gp), "--apps", apk],
                                      stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env))
        procs.append(subprocess.Popen([apksim, "beam", "--port", str(gp)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env))
        check(wait_up(sp, "/api/health") and wait_up(gp, "/beam/hello"), "download: a server and an agent of its own")
        app = json.loads(req(sp, "GET", "/api/apps")[2])[0]["id"]
        st, _, body = req(sp, "GET", f"/api/apps/{app}/beam")
        info = json.loads(body)
        ticket = info.get("ticket", "")
        check(st == 200 and info.get("sha256") == sha and ticket.startswith("v1.") and info.get("ticketSeconds") == 4,
              f"download: the app's beam answer carries a ticket ({ticket[:24]}...)")
        st, h, body = req(sp, "GET", f"/api/beam/apk?ticket={ticket}")
        check(st == 200 and hashlib.sha256(body).hexdigest() == sha and h.get("content-type", "").startswith("application/vnd.android"),
              "download: the ticket alone downloads that APK (no token)")
        altered = ticket[:-1] + ("A" if ticket[-1] != "A" else "B")
        check(req(sp, "GET", f"/api/beam/apk?ticket={altered}")[0] == 403, "download: an altered ticket is refused")
        check(req(sp, "GET", "/api/beam/apk")[0] == 403, "download: no ticket, no APK")
        other = ticket.replace(f".{sha}.", f".{'0' * 64}.")
        check(req(sp, "GET", f"/api/beam/apk?ticket={other}")[0] == 403, "download: a ticket naming another build is refused")
        start = {"sha256": sha, "name": "beam-check.apk", "size": size, "options": [], "ticket": ticket}

        # Behind a sign-in the agent cannot pass: the tab sends the APK.
        st, _, body = req(gp, "POST", "/beam/start", P, dict(start, url=P + "/api/beam/apk"))
        g = json.loads(body) if st == 200 else {}
        check(g.get("need") == "upload" and "401" in g.get("why", ""), f"download: behind a sign-in the agent asks the tab ({g.get('why')})")
        st, _, body = req(gp, "POST", f"/beam/upload?upload={g.get('upload')}", P, open(apk, "rb").read())
        check(st == 200 and "token" in json.loads(body), "download: and the tab's upload starts the session")
        empty(uploads)  # the agent has no build again

        # From the page's own server: the agent downloads it itself, then finds it by its hash.
        st, _, body = req(gp, "POST", "/beam/start", S, dict(start, url=S + "/api/beam/apk"))
        g = json.loads(body) if st == 200 else {}
        check(g.get("via") == "download" and "token" in g and os.path.exists(os.path.join(uploads, sha + ".apk")),
              f"download: the agent downloads the build from the page's server ({g.get('via')})")
        st, _, body = req(gp, "POST", "/beam/start", S, dict(start, url=S + "/api/beam/apk"))
        check(json.loads(body).get("via") == "cache", "download: the second visit transfers nothing")
        # A build named by a hash the download does not have: not stored, the tab asked.
        st, _, body = req(gp, "POST", "/beam/start", S, dict(start, sha256="1" * 64, url=S + "/api/beam/apk"))
        g = json.loads(body) if st == 200 else {}
        check(g.get("need") == "upload" and "SHA-256" in g.get("why", "") and not os.path.exists(os.path.join(uploads, "1" * 64 + ".apk")),
              f"download: a download whose hash is not the one named is not kept ({g.get('why', '')[:60]})")
        # Only from the page's own site.
        st, _, body = req(gp, "POST", "/beam/start", P, dict(start, sha256="2" * 64, url=S + "/api/beam/apk"))
        g = json.loads(body) if st == 200 else {}
        check(g.get("need") == "upload" and "own site" in g.get("why", ""), f"download: not from another site than the page's ({g.get('why')})")
        st, _, body = req(gp, "POST", "/beam/start", S, dict(start, sha256="3" * 64, url=S + "/api/other"))
        g = json.loads(body) if st == 200 else {}
        check(g.get("need") == "upload" and g.get("why"), f"download: nor any other address of it ({g.get('why')})")
        # An expired ticket.
        empty(uploads)
        time.sleep(5)
        check(req(sp, "GET", f"/api/beam/apk?ticket={ticket}")[0] == 403, "download: an expired ticket is refused")
        st, _, body = req(gp, "POST", "/beam/start", S, dict(start, url=S + "/api/beam/apk"))
        g = json.loads(body) if st == 200 else {}
        check(g.get("need") == "upload" and "403" in g.get("why", ""), f"download: and the agent then asks the tab ({g.get('why')})")
    finally:
        proxy.shutdown()
        for p in procs:
            p.terminate()
        for p in procs:
            try:
                p.wait(15)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait(10)
        subprocess.run([apksim, "--stop-standbys"], env=env, capture_output=True)
        shutil.rmtree(state, ignore_errors=True)


def source_checks(apksim, apk, sha, size):
    """Issues 177 and 178: a page names where its build is (`source`, an artifact store), and the agent downloads it
    only from addresses its owner allowed (`apksim beam config allow-download`), following redirects only within them;
    `/beam/hello` says `asking` to the asking page only while the consent dialog is up (a stand-in that answers "Allow
    Once" after 2 s: APKSIM_BEAM_CONSENT=allow-after-2s, for checks only); `apksim beam install --trust` allows a site."""
    import http.server
    import threading
    state = tempfile.mkdtemp(prefix="beam-check-src-")
    env = dict(os.environ, APKSIM_HOME=state, APKSIM_BEAM_CONSENT="allow-after-2s")
    gp = free_port()
    data = open(apk, "rb").read()

    class Store(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            path = self.path
            if path in ("/builds/app.apk", "/other/app.apk", "/builds-other/app.apk") or path.startswith("/builds/app.apk?") \
                    or path == "/builds/qredirect?sig=new":
                self.send_response(200)
                self.send_header("Content-Type", "application/octet-stream")  # what artifact stores send
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
                return
            to = {"/builds/redirect": "/builds/app.apk?sig=abc", "/builds/qredirect?sig=old": "?sig=new", "/builds/out": f"http://127.0.0.1:{self.server.server_address[1]}/other/app.apk"}.get(path)
            if to:
                self.send_response(302)
                self.send_header("Location", to)
                self.end_headers()
                return
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.end_headers()
            self.wfile.write(b"<html>sign in</html>")

        def log_message(self, *a):
            pass
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Store)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    U = f"http://127.0.0.1:{srv.server_address[1]}"
    uploads = os.path.join(state, "beam", "uploads")

    def cfg(*args):
        return subprocess.run([apksim, "beam", "config", *args], capture_output=True, text=True, env=env, timeout=60)

    def start(source, sha256=sha):
        st, _, body = req(gp, "POST", "/beam/start", A, {"sha256": sha256, "name": "beam-check.apk", "size": size, "options": [], "source": source})
        return json.loads(body) if st == 200 else {"status": st, "body": body[:200]}

    def clear():
        empty(uploads)
    procs = []
    try:
        r = cfg("allow-download", "http://artifacts.example/builds/")
        check(r.returncode == 2, "source: no plain-http prefix but on loopback")
        r = cfg("allow-download", "https://u:p@artifacts.example/")
        check(r.returncode == 2, "source: no prefix with a user in it")
        r = cfg("allow-download", U + "/builds")
        check(r.returncode == 0 and f"downloads from: {U}/builds" in r.stdout, f"source: config allow-download ({r.stdout.strip().splitlines()[-1:]})")
        procs.append(subprocess.Popen([apksim, "beam", "--port", str(gp)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env))
        check(wait_up(gp, "/beam/hello"), "source: an agent of its own")

        # The consent dialog's wait: hello says `asking` to the asking page, and only to it.
        got = {}
        t = threading.Thread(target=lambda: got.update(g=start(U + "/other/app.apk")))
        t.start()
        seen_a = until(lambda: json.loads(req(gp, "GET", "/beam/hello", A)[2]).get("asking") is True, 1.8)
        seen_b = json.loads(req(gp, "GET", "/beam/hello", B)[2]).get("asking")
        t.join(60)
        after = json.loads(req(gp, "GET", "/beam/hello", A)[2]).get("asking")
        check(seen_a and seen_b is False and after is False, f"source: hello says asking while the dialog is up, to that page only ({seen_a}, {seen_b}, {after})")
        g = got.get("g", {})
        check(g.get("need") == "upload" and "not allowed" in g.get("why", "") and not glob.glob(os.path.join(uploads, "*.apk")),
              f"source: not from an address its owner did not allow ({g.get('why')})")
        trust_r = subprocess.run([apksim, "beam", "trust", "allow", A], capture_output=True, text=True, env=env, timeout=60)
        check(trust_r.returncode == 0, "source: the site allowed (no dialog from here on)")

        g = start(U + "/builds/app.apk")
        check(g.get("via") == "source" and "token" in g and os.path.exists(os.path.join(uploads, sha + ".apk")),
              f"source: downloaded from an allowed address, with a store's octet-stream type ({g.get('via')}, {g.get('why')})")
        check(start(U + "/builds/app.apk").get("via") == "cache", "source: found by its hash the next time")
        clear()
        g = start(U + "/builds/redirect")
        check(g.get("via") == "source", f"source: a redirect within the allowed prefix is followed ({g.get('why')})")
        clear()
        g = start(U + "/builds/qredirect?sig=old")
        check(g.get("via") == "source", f"source: a query-only redirect keeps the path ({g.get('why')})")
        clear()
        g = start(U + "/builds/out")
        check(g.get("need") == "upload" and "redirected" in g.get("why", ""), f"source: not a redirect out of it ({g.get('why')})")
        for bad in ("/builds-other/app.apk", "/builds/../other/app.apk", "/builds/%2e%2e/other/app.apk", "/builds/x%2Fy"):
            g = start(U + bad)
            check(g.get("need") == "upload" and "not allowed" in g.get("why", ""), f"source: {bad} is not under the prefix ({g.get('why')})")
        g = start(U + "/builds/login")
        check(g.get("need") == "upload" and "not an APK" in g.get("why", ""), f"source: a sign-in page is not a build ({g.get('why')})")
        g = start(U + "/builds/app.apk", "4" * 64)
        check(g.get("need") == "upload" and "SHA-256" in g.get("why", "") and not os.path.exists(os.path.join(uploads, "4" * 64 + ".apk")),
              f"source: a download whose hash is not the one named is not kept ({g.get('why', '')[:60]})")
        r = cfg("disallow-download", U + "/builds")
        g = start(U + "/builds/app.apk")
        check(r.returncode == 0 and g.get("need") == "upload" and "not allowed" in g.get("why", ""),
              f"source: disallow-download takes effect at once ({g.get('why')})")

        # install --trust: a team's setup pre-allows its dashboard (written, not loaded: --dry-run).
        jobs = os.path.join(state, "jobs")
        r = subprocess.run([apksim, "beam", "install", "--dry-run", jobs, "--trust", "https://dashboard.example/"],
                           capture_output=True, text=True, env=env, timeout=60)
        listed = subprocess.run([apksim, "beam", "trust", "list"], capture_output=True, text=True, env=env, timeout=60).stdout
        check(r.returncode == 0 and "always\thttps://dashboard.example" in listed, f"install --trust allows the site ({r.stdout.strip()[:80]})")
        r = subprocess.run([apksim, "beam", "install", "--dry-run", jobs, "--trust", "https://dashboard.example/path"],
                           capture_output=True, text=True, env=env, timeout=60)
        check(r.returncode == 2, "install --trust takes an origin only")
    finally:
        srv.shutdown()
        for p in procs:
            p.terminate()
        for p in procs:
            try:
                p.wait(15)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait(10)
        subprocess.run([apksim, "--stop-standbys"], env=env, capture_output=True)
        shutil.rmtree(state, ignore_errors=True)


def warm_checks(apksim, apk, sha, size):
    """`apksim beam --warm on`: a build's warm-up is a beamed instance, and what it translated and extracted goes into
    that build's cache, as a session's does, so the first session starts from it. A state folder of its own."""
    state = tempfile.mkdtemp(prefix="beam-check-warm-")
    env = dict(os.environ, APKSIM_HOME=state, APKSIM_BEAM_CONSENT="allow")
    gp, origin = free_port(), "http://warm.beam-check.test"
    log = open(os.path.join(state, "agent.log"), "w")
    g = subprocess.Popen([apksim, "beam", "--port", str(gp), "--warm", "on"], stdout=subprocess.DEVNULL, stderr=log, env=env)
    classes = lambda: glob.glob(os.path.join(state, "beam", "cache", sha, "classes", "*", "*.pack"))
    entry = lambda: glob.glob(os.path.join(state, "beam", "cache", sha, "apk", sha + ".apk-*"))
    try:
        check(wait_up(gp, "/beam/hello"), "warm: an agent with --warm on")
        with open(apk, "rb") as f:
            body = f.read()
        grant, sent = begin(gp, origin, {"sha256": sha, "name": "beam-check.apk", "size": size, "options": []}, body)
        check(sent and "token" in grant, "warm: the build is sent and stored")
        warmed = until(lambda: "[serve] warmed" in open(log.name).read() or "warming" in open(log.name).read() and "failed" in open(log.name).read(), 300)
        text = open(log.name).read()
        check(warmed and "[serve] warmed" in text, "warm: the agent warms the build (" + next((l for l in text.splitlines() if "warm" in l and "fail" in l), "warmed") + ")")
        with zipfile.ZipFile(apk) as z:
            conflict = "lib/arm64-v8a/libpagefixturenorelro.so" in z.namelist()
        check(("launching with --move-shared-data" in text) == conflict,
              "warm: the warm-up adds --move-shared-data as a session does" if conflict else "warm: no --move-shared-data")
        check(until(lambda: bool(classes()) and bool(entry()), 10), f"warm: its translated classes and APK cache entry are the build's ({len(classes())} packs, {len(entry())} entries)")
        out = os.path.join(state, "beam", "out")
        check(until(lambda: not os.listdir(out) if os.path.isdir(out) else True, 10), "warm: its out folder is gone")
    finally:
        g.terminate()
        try:
            g.wait(15)
        except subprocess.TimeoutExpired:
            g.kill()
            g.wait(10)
        subprocess.run([apksim, "--stop-standbys"], env=env, capture_output=True)
        shutil.rmtree(state, ignore_errors=True)


def tab_shell(s, line, n=[0]):
    """A tab's `shell ID LINE` and its `a {...}` answer."""
    n[0] += 1
    sid = f"b{n[0]}"
    s.ws.send(f"shell {sid} {line}")

    def answer():
        for t in s.texts:
            if t.startswith("a ") and json.loads(t[2:]).get("id") == sid:
                return json.loads(t[2:])
        return None
    s.pump(30, until=answer)
    return answer() or {"error": "no answer"}


def loopback_checks(apksim, apk):
    """Issue 428: `apksim beam config allow-loopback PORTS` opens named loopback ports (TCP over IPv4) in the beam
    sandbox profile, and nothing else on loopback; /beam/hello reports them; the agent's own port never. A state
    folder and agent of its own."""
    state = tempfile.mkdtemp(prefix="beam-check-lb-")
    env = dict(os.environ, APKSIM_HOME=state, APKSIM_BEAM_CONSENT="allow")
    l1, l2 = socket.socket(), socket.socket()
    for l in (l1, l2):
        l.bind(("127.0.0.1", 0))
        l.listen(8)
    p1, p2 = l1.getsockname()[1], l2.getsockname()[1]
    l6 = socket.socket(socket.AF_INET6)  # the opened port on ::1 too: it must stay out of reach
    l6.bind(("::1", p1))
    l6.listen(8)
    # The profile: the opened port connects, another loopback port and the same port over IPv6 do not. A malformed
    # entry in the list is dropped, the valid ones stay.
    script = ("if /usr/bin/nc -z -w 2 127.0.0.1 $1 >/dev/null 2>&1; then echo 'open allowed'; else echo 'open denied'; fi\n"
              "if /usr/bin/nc -z -w 2 127.0.0.1 $2 >/dev/null 2>&1; then echo 'other allowed'; else echo 'other denied'; fi\n"
              "if /usr/bin/nc -6 -z -w 2 ::1 $1 >/dev/null 2>&1; then echo 'v6 allowed'; else echo 'v6 denied'; fi")
    for listing, want in ((str(p1), True), (f"junk,0,70000,{p1}", True), ("", False)):
        e = dict(ENV, APKSIM_BEAM_SANDBOX="1", APKSIM_BEAM_LOOPBACK=listing,
                 APKSIM_SANDBOX_TEST=f"sh -c {sh_quote(script)} probe {p1} {p2}")
        r = subprocess.run([apksim, apk], capture_output=True, text=True, timeout=60, env=e)
        got = {l.split()[0]: l.split()[1] for l in r.stdout.split("\n") if len(l.split()) == 2}
        check(got.get("open") == ("allowed" if want else "denied"), f"loopback: port {p1} with APKSIM_BEAM_LOOPBACK={listing!r}: {got.get('open')}")
        check(got.get("other") == "denied", f"loopback: a port not opened stays denied ({got.get('other')})")
        check(got.get("v6") == "denied", f"loopback: IPv6 stays denied ({got.get('v6')})")
    gp, origin = free_port(), "http://lb.beam-check.test"
    standbys = []
    for bad in ("0", "65536", "abc", "80,", "1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17"):
        r = subprocess.run([apksim, "beam", "config", "allow-loopback", bad], capture_output=True, text=True, env=env, timeout=60)
        check(r.returncode == 2, f"loopback: config allow-loopback {bad!r} is refused ({r.returncode})")
    r = subprocess.run([apksim, "beam", "config", "allow-loopback", f"{p2},{p1},{p2}"], capture_output=True, text=True, env=env, timeout=60)
    want = ",".join(str(x) for x in sorted({p1, p2}))
    check(r.returncode == 0 and f"allow-loopback {want}" in r.stdout, f"loopback: config sorts and dedupes ({r.stdout.strip()[:140]})")
    subprocess.run([apksim, "beam", "trust", "allow", origin], capture_output=True, text=True, env=env, timeout=60)
    # Issue 441: hello reports the allow-host list to a trusted site.
    subprocess.run([apksim, "beam", "config", "allow-host", "192.0.2.7:8443"], capture_output=True, text=True, env=env, timeout=60)
    log = open(os.path.join(state, "agent.log"), "w")
    g = subprocess.Popen([apksim, "beam", "--port", str(gp)], stdout=subprocess.DEVNULL, stderr=log, env=env)
    try:
        check(wait_up(gp, "/beam/hello"), "loopback: an agent")
        h = json.loads(req(gp, "GET", "/beam/hello", "http://other.beam-check.test")[2])
        check(h.get("loopback") == [], f"loopback: hello tells a site that is not trusted nothing ({h.get('loopback')})")
        check(h.get("hosts") == [], f"hello: an untrusted site gets no hosts ({h.get('hosts')})")
        h = json.loads(req(gp, "GET", "/beam/hello", origin)[2])
        check(h.get("loopback") == sorted({p1, p2}), f"loopback: hello reports the ports to a trusted site ({h.get('loopback')})")
        check(h.get("hosts") == ["192.0.2.7:8443"] and isinstance(h.get("maxBroadcasts"), int) and h["maxBroadcasts"] > 0,
              f"hello: hosts and maxBroadcasts to a trusted site ({h.get('hosts')}, {h.get('maxBroadcasts')})")
        # The agent's standby carries the ports (its name and its profile), so launches with them are warm.
        deadline, found = time.time() + 30, False
        while time.time() < deadline and not found:
            ps = subprocess.run(["ps", "eww", "-ax", "-o", "pid,command"], capture_output=True, text=True).stdout
            standbys = [int(l.split()[0]) for l in ps.split("\n")
                        if f"APKSIM_BEAM_LOOPBACK={want}" in l and f"APKSIM_HOME={state}" in l and "dev.apksim.Main" in l]
            found = bool(standbys)
            time.sleep(0.5)
        check(found, "loopback: the agent's standby is started with the opened ports")
        r = subprocess.run([apksim, "beam", "config", "allow-loopback", str(gp)], capture_output=True, text=True, env=env, timeout=60)
        check(r.returncode == 2 and "agent's own port" in r.stderr, f"loopback: the running agent's own port is refused ({r.returncode})")
        r = subprocess.run([apksim, "beam", "config", "allow-loopback", "off"], capture_output=True, text=True, env=env, timeout=60)
        check(r.returncode == 0 and "allow-loopback off" in r.stdout, "loopback: config allow-loopback off")
        h = json.loads(req(gp, "GET", "/beam/hello", origin)[2])
        check(h.get("loopback") == [], f"loopback: hello reports none once off ({h.get('loopback')})")
    finally:
        stop(g)
        l1.close()
        l2.close()
        l6.close()
        for pid in standbys:  # this check's own standby (its state folder goes below)
            try:
                os.kill(pid, signal.SIGTERM)
            except OSError:
                pass
        shutil.rmtree(state, ignore_errors=True)


def env_checks(apksim, apk):
    """Issue 743: `apksim beam config env NAME=VALUE` gives every beamed app an environment variable (an SDK's switch,
    such as Flipper's BUDDY_SONAR_DISABLED). Names that change how apksim, the JVM or the sandbox start are refused. A
    session's instance has the variables; after a change, the next session's has the new value: a standby keeps the
    environment it booted with, so the variables' tag is part of its name. A state folder and agent of its own."""
    state = tempfile.mkdtemp(prefix="beam-check-env-")
    env = dict(os.environ, APKSIM_HOME=state, APKSIM_BEAM_CONSENT="allow")
    gp, origin = free_port(), "http://env.beam-check.test"
    for bad in ("APKSIM_BEAM_SANDBOX=", "apksim_home=/x", "DYLD_INSERT_LIBRARIES=/x", "LD_PRELOAD=/x", "JAVA_TOOL_OPTIONS=-Xmx1g",
                "PATH=/x", "Home=/x", "MallocStackLogging=1", "LC_ALL=C", "CFFIXED_USER_HOME=/x", "1BAD=x", "NO_EQUALS", "A=b\tc"):
        r = subprocess.run([apksim, "beam", "config", "env", bad], capture_output=True, text=True, env=env, timeout=60)
        check(r.returncode == 2, f"env: config env {bad!r} is refused ({r.returncode}: {r.stderr.strip()[:100]})")
    # SERVE and SHELLOPTS/PS4 are the launcher's and bash's own: they reach the JVM only, never the launcher's shell,
    # so the session still starts its app in the sandbox and nothing runs from PS4.
    marker = os.path.join(state, "ps4-ran")
    r = subprocess.run([apksim, "beam", "config", "env", "BUDDY_SONAR_DISABLED=true", "env", "BEAM_CHECK_VAR=one two",
                        "env", "SERVE=1", "env", "SHELLOPTS=xtrace", "env", f"PS4=$(touch {marker})"],
                       capture_output=True, text=True, env=env, timeout=60)
    check(r.returncode == 0 and "environment: BEAM_CHECK_VAR=one two BUDDY_SONAR_DISABLED=true PS4=" in r.stdout,
          f"env: config env sets them ({r.stdout.strip().splitlines()[-1:]})")
    with open(apk, "rb") as f:
        body = f.read()
    sha, size = hashlib.sha256(body).hexdigest(), len(body)
    start = {"sha256": sha, "name": "beam-check.apk", "size": size, "options": []}
    subprocess.run([apksim, "beam", "trust", "allow", origin], capture_output=True, text=True, env=env, timeout=60)
    log = open(os.path.join(state, "agent.log"), "w")
    g = subprocess.Popen([apksim, "beam", "--port", str(gp)], stdout=subprocess.DEVNULL, stderr=log, env=env)

    def environment(pid):
        return subprocess.run(["ps", "eww", "-p", str(pid), "-o", "command"], capture_output=True, text=True).stdout

    try:
        check(wait_up(gp, "/beam/hello"), "env: an agent")
        for n, value in ((1, "one two"), (2, "three")):
            if n == 2:
                r = subprocess.run([apksim, "beam", "config", "env", f"BEAM_CHECK_VAR={value}"], capture_output=True, text=True, env=env, timeout=60)
                check(r.returncode == 0, f"env: config env changes a value ({r.returncode})")
                # Let the agent's standby for the old variables finish booting, so the launch could pick the wrong one.
                time.sleep(3)
            grant, _ = begin(gp, origin, start, body)
            s = open_session(gp, grant, origin)
            pid = s.stats.get("pid", 0)
            check(len(s.frames) > 0 and pid > 0, f"env: session {n} streams (pid {pid})")
            e = environment(pid) if pid > 0 else ""
            check(f"BEAM_CHECK_VAR={value}" in e and "BUDDY_SONAR_DISABLED=true" in e,
                  f"env: session {n}'s instance has BEAM_CHECK_VAR={value!r} and BUDDY_SONAR_DISABLED=true")
            check("APKSIM_BEAM_SANDBOX=1" in e and "APKSIM_SANDBOXED=beam" in e, f"env: session {n}'s instance is still in the beam sandbox")
            check("SERVE=1" in e and not os.path.exists(marker), f"env: SERVE and PS4 reach the JVM, not the launcher's shell (marker {os.path.exists(marker)})")
            check(close_session(s), f"env: session {n} ends with its tab")
        r = subprocess.run([apksim, "beam", "config", "unset-env", "BEAM_CHECK_VAR", "env", "BUDDY_SONAR_DISABLED=", "env", "none"],
                           capture_output=True, text=True, env=env, timeout=60)
        check(r.returncode == 0 and "environment: none" in r.stdout, f"env: unset-env and NAME= remove them ({r.stdout.strip().splitlines()[-1:]})")
    finally:
        stop(g)
        subprocess.run([apksim, "--stop-standbys"], env=env, capture_output=True)
        # This check's standbys (their names carry the tags, which --stop-standbys does not list).
        ps = subprocess.run(["ps", "eww", "-ax", "-o", "pid,command"], capture_output=True, text=True).stdout
        for line in ps.split("\n"):
            if f"APKSIM_HOME={state}" in line and "dev.apksim.Main" in line:
                try:
                    os.kill(int(line.split()[0]), signal.SIGTERM)
                except (OSError, ValueError):
                    pass
        shutil.rmtree(state, ignore_errors=True)


def adb_checks(apksim, apk, sha, size):
    """Issue 397: a page's `shell` message in a beamed session (am start, am broadcast and settings by default), and
    `apksim beam config allow-adb on`: a start that asks ("adb": true) gets an adb device on loopback whose port the
    page hears, and `shell` runs the whole adb shell. A state folder and agent of its own."""
    import struct
    state = tempfile.mkdtemp(prefix="beam-check-adb-")
    env = dict(os.environ, APKSIM_HOME=state, APKSIM_BEAM_CONSENT="allow")
    gp, origin = free_port(), "http://adb.beam-check.test"
    with open(apk, "rb") as f:
        body = f.read()
    start = {"sha256": sha, "name": "beam-check.apk", "size": size, "options": []}

    def run_agent():
        log = open(os.path.join(state, f"agent-{time.time():.0f}.log"), "w")
        g = subprocess.Popen([apksim, "beam", "--port", str(gp)], stdout=subprocess.DEVNULL, stderr=log, env=env)
        check(wait_up(gp, "/beam/hello"), "adb: an agent")
        return g

    g = run_agent()
    try:
        h = json.loads(req(gp, "GET", "/beam/hello", origin)[2])
        check(h.get("adb") is False, f"adb: off by default (hello adb {h.get('adb')})")
        grant, _ = begin(gp, origin, start, body)
        check("token" in grant, "adb: a session granted")
        st, _, why = req(gp, "POST", "/beam/start", origin, dict(start, adb=True))
        check(st == 409 and b"allow-adb" in why, f"adb: a start asking for an adb device is refused until the owner allows it ({st})")
        check(req(gp, "POST", "/beam/start", origin, dict(start, adb="yes"))[0] == 400, "adb: \"adb\" takes true or false")
        check(req(gp, "POST", "/beam/start", origin, dict(start, options=["--beam-adb"]))[0] == 400, "adb: a page cannot name the agent's --beam-adb marker")
        s = open_session(gp, grant, origin)
        i = session_info(s)
        check(i.get("shell") == "limited" and i.get("adb") is False, f"adb: the session says shell limited, no adb ({i.get('shell')}, {i.get('adb')})")
        r = tab_shell(s, "settings put secure apksim_beam_check 9")
        r2 = tab_shell(s, "settings get secure apksim_beam_check")
        check(r.get("status") == 0 and r2.get("out") == "9\n", f"adb: limited shell runs settings put and get ({r}, {r2})")
        r = tab_shell(s, "am broadcast -a dev.apksim.testapp.SET_FLAG --es name beam --ez value true")
        check(r.get("status") == 0 and "result=7" in r.get("out", ""), f"adb: limited shell's broadcast reaches the app ({r})")
        r = tab_shell(s, f"am start -W -n {PKG}/.SecondActivity")
        check(r.get("status") == 0 and "Status: ok" in r.get("out", ""), f"adb: limited shell starts an activity ({str(r)[:120]})")
        for bad in ("ls /sdcard", "apksim quit", "getprop", "settings get secure a; ls", "am start -n com.other/.X"):
            r = tab_shell(s, bad)
            check(r.get("status") == 126, f"adb: limited shell refuses {bad!r} ({str(r)[:100]})")
        check(not any(t.startswith('d {"adb"') for t in s.texts), "adb: no adb port told")
        check(close_session(s), "adb: that session ends")
        stop(g)
        g = None
        r = subprocess.run([apksim, "beam", "config", "allow-adb", "on"], capture_output=True, text=True, env=env, timeout=60)
        check(r.returncode == 0 and "allow-adb on" in r.stdout, f"adb: config allow-adb on ({r.stdout.strip()[:120]})")
        check(subprocess.run([apksim, "beam", "config", "allow-adb", "maybe"], capture_output=True, text=True, env=env, timeout=60).returncode == 2,
              "adb: config allow-adb takes on or off")
        g = run_agent()
        h = json.loads(req(gp, "GET", "/beam/hello", origin)[2])
        check(h.get("adb") is True, f"adb: hello says a start may ask for adb ({h.get('adb')})")
        # A start that does not ask gets neither an adb device nor the full shell.
        grant, _ = begin(gp, origin, start, body)
        s = open_session(gp, grant, origin)
        i = session_info(s)
        check(i.get("shell") == "limited" and i.get("adb") is False and not any(t.startswith('d {"adb"') for t in s.texts),
              f"adb: a start that does not ask has no adb device and the limited shell ({i.get('shell')}, {i.get('adb')})")
        check(tab_shell(s, "getprop").get("status") == 126, "adb: and its shell refuses getprop")
        check(close_session(s), "adb: that session ends")
        grant, _ = begin(gp, origin, dict(start, adb=True), body)
        check("token" in grant, "adb: a start asking for an adb device is granted")
        s = open_session(gp, grant, origin)
        i = session_info(s)
        told = [json.loads(t[2:])["adb"] for t in s.texts if t.startswith('d {"adb"')]
        check(i.get("adb") is True and i.get("shell") == "full" and len(told) == 1 and 1024 <= told[0] <= 65535, f"adb: the page hears the adb port, full shell ({told})")
        r = tab_shell(s, "getprop sys.boot_completed; ls /sdcard > /dev/null && echo listed")
        check(r.get("status") == 0 and r.get("out", "").startswith("1\n") and "listed" in r.get("out", ""), f"adb: full shell runs any command line ({r})")
        r = tab_shell(s, "logcat")
        check("status" in r, f"adb: full shell's logcat ends ({str(r)[:60]})")
        if told:
            # The adb transport's CNXN, as `adb connect` opens: answered with the device's banner.
            def packet(cmd, a0, a1, data):
                c = struct.unpack("<I", cmd)[0]
                return struct.pack("<IIIIII", c, a0, a1, len(data), sum(data) & 0xffffffff, c ^ 0xffffffff) + data
            c = socket.create_connection(("127.0.0.1", told[0]), timeout=10)
            c.sendall(packet(b"CNXN", 0x01000001, 256 * 1024, b"host::\0"))
            head = c.recv(24)
            banner = c.recv(4096) if len(head) == 24 else b""
            check(head[:4] == b"CNXN" and b"device::" in banner, f"adb: the port answers adb's CNXN ({head[:4]!r} {banner[:40]!r})")
            c.sendall(packet(b"OPEN", 1, 0, b"shell:getprop sys.boot_completed\0"))
            got = b""
            end = time.time() + 20
            while time.time() < end and b"WRTE" not in got:
                try:
                    got += c.recv(4096)
                except OSError:
                    break
            check(b"WRTE" in got and b"1" in got.split(b"WRTE", 1)[1][20:], f"adb: a shell service over it answers ({got[-30:]!r})")
            c.close()
            # A browser's request to the port is not adb's: closed, nothing read as a command.
            c = socket.create_connection(("127.0.0.1", told[0]), timeout=10)
            c.sendall(b"POST / HTTP/1.1\r\nHost: localhost\r\nContent-Length: 0\r\n\r\n")
            try:
                closed = c.recv(100) == b""
            except OSError:
                closed = True
            check(closed, "adb: bytes that are not adb's close the connection")
            c.close()
            adb = shutil.which("adb")
            if adb:
                serial = f"localhost:{told[0]}"
                subprocess.run([adb, "connect", serial], capture_output=True, text=True, timeout=30)
                r = subprocess.run([adb, "-s", serial, "shell", "settings", "get", "secure", "android_id"], capture_output=True, text=True, timeout=30)
                check(r.returncode == 0 and len(r.stdout.strip()) >= 8, f"adb: the adb client reaches it ({r.stdout.strip()[:20]} {r.stderr.strip()[:80]})")
                subprocess.run([adb, "disconnect", serial], capture_output=True, text=True, timeout=30)
            else:
                print("     (no adb on PATH: the adb client itself was not run)")
        check(alive(s.stats.get("pid", 0)), "adb: the app still runs")
        # Turned off while the agent runs: the session's next command is the limited shell, the next start is refused.
        r = subprocess.run([apksim, "beam", "config", "allow-adb", "off"], capture_output=True, text=True, env=env, timeout=60)
        check(r.returncode == 0, "adb: config allow-adb off while the agent runs")
        check(tab_shell(s, "getprop").get("status") == 126, "adb: the running session's shell is limited at once")
        check(req(gp, "POST", "/beam/start", origin, dict(start, adb=True))[0] == 409, "adb: and the next start asking for adb is refused")
        check(close_session(s), "adb: that session ends")
    finally:
        if g:
            stop(g)
        subprocess.run([apksim, "--stop-standbys"], env=env, capture_output=True)
        if sc.FAILED:
            print(f"state folder kept for a look: {state}")
        else:
            shutil.rmtree(state, ignore_errors=True)


def data_checks(apksim, apk, sha, size):
    """Phase 5 (docs/beam.md): a session's data moved from the server to this Mac, in a state folder, server and agent
    of their own. On the test app's slot screen the server's session writes a setting and an /sdcard file; its socket's
    `handoff` packs them (the app quit first) and answers a data ticket; the agent's start with it runs the app in a slot
    it unpacked them into, where the app sees them at its start. Behind a stand-in for single sign-on (issue 173) the
    agent can download neither the APK nor the data: the tab sends both."""
    import http.server
    import threading
    state = tempfile.mkdtemp(prefix="beam-check-data-")
    env = dict(os.environ, APKSIM_HOME=state, APKSIM_BEAM_CONSENT="allow")
    sp, gp = free_port(), free_port()
    S = f"http://127.0.0.1:{sp}"
    procs = []

    class SignIn(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            self.send_response(401)
            self.send_header("Content-Type", "text/html")
            self.end_headers()
            self.wfile.write(b"<html>sign in</html>")

        def log_message(self, *a):
            pass
    proxy = http.server.ThreadingHTTPServer(("127.0.0.1", 0), SignIn)
    threading.Thread(target=proxy.serve_forever, daemon=True).start()
    P = f"http://127.0.0.1:{proxy.server_address[1]}"

    def ws_session(port, path, origin):
        w = WS(f"http://127.0.0.1:{port}", path, {"Origin": origin})
        sess = sc.Session.__new__(sc.Session)
        sess.ws, sess.frames, sess.codec, sess.acking, sess.offset, sess.best_rtt = w, [], "jpeg", True, 0.0, float("inf")
        sess.texts, sess.stats, sess.ack_delay, sess.acks = [], {}, 0, []
        sess.pump(120, until=lambda: len(sess.frames) > 0)
        return sess

    def nodes(st, pid):
        f = os.path.join(st, "tmp", str(pid), "control.port")
        if not os.path.exists(f):
            return ""
        try:
            c = socket.create_connection(("127.0.0.1", int(open(f).read().strip())), timeout=30)
            io = c.makefile("rw")
            io.write("nodes\n")
            io.flush()
            out = io.readline()
            c.close()
            return out
        except (OSError, ValueError):
            return ""  # the instance going, or its port file half written: read as nothing, as a missing file
    try:
        procs.append(subprocess.Popen([apksim, "serve", "--port", str(sp), "--allow-beam", "--beam-port", str(gp), "--apps", apk],
                                      stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env))
        procs.append(subprocess.Popen([apksim, "beam", "--port", str(gp)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env))
        check(wait_up(sp, "/api/health") and wait_up(gp, "/beam/hello"), "data: a server and an agent of its own")
        app = json.loads(req(sp, "GET", "/api/apps")[2])[0]["id"]
        slot_link = "&open=" + urllib.parse.quote("apksim://slot")
        srv = ws_session(sp, f"/ws?app={app}{slot_link}", S)
        check(len(srv.frames) > 0, "data: a session on the server, on the slot screen")
        srv.pump(3, until=lambda: srv.stats.get("pid", 0) > 0)
        srv.pump(2)
        after, where = tap_write(srv, nodes(state, srv.stats.get("pid", 0)))
        check(len(after) > 0, f"data: Write on the server's slot screen ({where})")
        srv.pump(1.5)
        srv.ws.send("handoff")
        try:
            srv.pump(40, until=lambda: any(t.startswith("h ") for t in srv.texts))
        except (EOFError, OSError):
            pass
        h = next((json.loads(t[2:]) for t in srv.texts if t.startswith("h ")), {})
        check(h.get("ticket", "").startswith("v1.d") and h.get("size", 0) > 0, f"data: handoff answers a data ticket ({h.get('size')} bytes)")
        check(until(lambda: json.loads(req(sp, "GET", "/api/status")[2]).get("sessions") == [], 20), "data: and the server's session ends")
        st, _, body = req(sp, "GET", f"/api/apps/{app}/beam")
        info = json.loads(body)
        start = {"sha256": sha, "name": "beam-check.apk", "size": size, "options": [], "ticket": info.get("ticket"),
                 "url": S + "/api/beam/apk"}
        bad = dict(start, data={"ticket": h.get("ticket", "")[:-2] + "AA", "url": S + "/api/beam/data"})
        check(req(gp, "POST", "/beam/start", S, bad)[0] == 502, "data: an altered data ticket brings nothing")
        st, _, body = req(gp, "POST", "/beam/start", S, dict(start, data={"ticket": h.get("ticket"), "url": S + "/api/beam/data"}))
        g = json.loads(body) if st == 200 else {}
        check(g.get("data") is True and "token" in g, f"data: the agent takes the session with its data ({st})")
        mac = ws_session(gp, f"/ws?app={g.get('app')}&token={g.get('token')}{slot_link}", S)
        mac.pump(3, until=lambda: mac.stats.get("pid", 0) > 0)
        seen = ""
        for _ in range(20):
            seen = nodes(state, mac.stats.get("pid", 0))
            if "at app start" in seen:
                break
            time.sleep(1)
        ok_data = "at app start: setting=written" in seen and "sdcard=written" in seen
        check(ok_data, f"data: on this Mac the app starts with what it wrote on the server ({[x for x in seen.split(';') if 'app start' in x][:1]})")
        if not ok_data:
            for f in sorted(glob.glob(os.path.join(state, "beam", "logs", "*.log")), key=os.path.getmtime)[-1:]:
                print("     --", f, *[l for l in open(f).read().splitlines() if "control" not in l][-25:], sep="\n     ")
        seeded = glob.glob(os.path.join(state, "cache", "data", "*", "bm*-0"))
        check(len(seeded) == 1, f"data: in a slot of its own ({[os.path.basename(x) for x in seeded]})")
        pid = mac.stats.get("pid", 0)
        mac.ws.s.close()
        until(lambda: not alive(pid), 20)
        # A seed slot (bm) goes whole once erased; an empty one with its .lock was the old way.
        check(until(lambda: all(not os.path.isdir(d) or os.listdir(d) in ([], [".lock"]) for d in seeded), 15), "data: which is erased when its session ends")

        # Behind a sign-in the agent cannot pass (issue 173): a protocol 1 page still gets the 502 it understands; in
        # protocol 2 the agent asks the tab for the APK, then for the data, which the tab fetched with its own
        # credentials (here: straight from the server), and the app starts with it.
        empty(os.path.join(state, "beam", "uploads"))  # the agent has no build again
        sso = dict(start, url=P + "/api/beam/apk", data={"ticket": h.get("ticket"), "url": P + "/api/beam/data"})
        st, _, body = req(gp, "POST", "/beam/start", P, sso)
        g = json.loads(body) if st == 200 else {}
        st, _, body = req(gp, "POST", f"/beam/upload?upload={g.get('upload')}", P, open(apk, "rb").read())
        check(g.get("need") == "upload" and st == 502 and b"did not reach" in body,
              f"sign-in: in protocol 1 the data the agent cannot download still refuses the start ({st}, {body[:60]!r})")
        empty(os.path.join(state, "beam", "uploads"))
        st, _, body = req(gp, "POST", "/beam/start", P, dict(sso, protocol=2))
        g = json.loads(body) if st == 200 else {}
        check(g.get("need") == "upload" and "401" in g.get("why", ""), f"sign-in: in protocol 2 the agent asks the tab for the APK ({g.get('why')})")
        st, _, body = req(gp, "POST", f"/beam/upload?upload={g.get('upload')}", P, open(apk, "rb").read())
        g = json.loads(body) if st == 200 else {}
        check(g.get("need") == "data" and "401" in g.get("dataWhy", "") and "token" not in g,
              f"sign-in: then for the data ({st}, {g.get('dataWhy')})")
        up = g.get("dataUpload", "")
        st, _, pack = req(sp, "GET", f"/api/beam/data?ticket={urllib.parse.quote(h.get('ticket', ''))}")
        check(st == 200 and pack[:2] == b"PK", f"sign-in: the tab fetches the pack ({st}, {len(pack)} bytes)")
        check(req(gp, "POST", f"/beam/upload-data?upload={up}", S, pack)[0] == 403, "sign-in: a data upload grant does not work for another site")
        # That refusal used the grant up (as for the APK's): start again, here with the build already on this Mac.
        st, _, body = req(gp, "POST", "/beam/start", P, dict(sso, protocol=2))
        g = json.loads(body) if st == 200 else {}
        check(g.get("need") == "data" and g.get("via") == "cache", f"sign-in: a start with the build here asks only for the data ({g})")
        st, _, body = req(gp, "POST", f"/beam/upload-data?upload={g.get('dataUpload')}", P, b"not a zip")
        check(st == 400 and b"refused" in body, f"sign-in: a pack that is not one is refused ({body[:70]!r})")
        st, _, body = req(gp, "POST", "/beam/start", P, dict(sso, protocol=2))
        up = json.loads(body).get("dataUpload", "") if st == 200 else ""
        st, _, body = req(gp, "POST", f"/beam/upload-data?upload={up}", P, pack)
        g = json.loads(body) if st == 200 else {}
        check(g.get("data") is True and "token" in g, f"sign-in: the tab's pack starts the session with its data ({st}, {body[:60]!r})")
        check(req(gp, "POST", f"/beam/upload-data?upload={up}", P, pack)[0] == 403, "sign-in: a data upload grant is used once")
        mac = ws_session(gp, f"/ws?app={g.get('app')}&token={g.get('token')}{slot_link}", P)
        mac.pump(3, until=lambda: mac.stats.get("pid", 0) > 0)
        seen = ""
        for _ in range(20):
            seen = nodes(state, mac.stats.get("pid", 0))
            if "at app start" in seen:
                break
            time.sleep(1)
        check("at app start: setting=written" in seen and "sdcard=written" in seen,
              f"sign-in: on this Mac the app starts with the data the tab sent ({[x for x in seen.split(';') if 'app start' in x][:1]})")
        pid = mac.stats.get("pid", 0)
        mac.ws.s.close()
        until(lambda: not alive(pid), 20)

        # A move the Mac cannot take after the hand-off: the tab opens the server's session again with the hand-off's
        # ticket, and the app starts there with what it had saved; the pack is used once.
        srv = ws_session(sp, f"/ws?app={app}{slot_link}", S)
        srv.pump(3, until=lambda: srv.stats.get("pid", 0) > 0)
        srv.pump(2)
        tap_write(srv, nodes(state, srv.stats.get("pid", 0)))
        srv.pump(1.5)
        srv.ws.send("handoff")
        try:
            srv.pump(40, until=lambda: any(t.startswith("h ") for t in srv.texts))
        except (EOFError, OSError):
            pass
        h2 = next((json.loads(t[2:]) for t in srv.texts if t.startswith("h ")), {})
        check("ticket" in h2, "restore: a second session hands off its data")
        until(lambda: json.loads(req(sp, "GET", "/api/status")[2]).get("sessions") == [], 20)
        back = ws_session(sp, f"/ws?app={app}{slot_link}&restore={urllib.parse.quote(h2.get('ticket', ''))}", S)
        back.pump(3, until=lambda: back.stats.get("pid", 0) > 0)
        said = [t for t in back.texts if t.startswith("r ")]
        check(any("back on the server" in t for t in said), f"restore: the server says its data is back ({said[:1]})")
        seen = ""
        for _ in range(20):
            seen = nodes(state, back.stats.get("pid", 0))
            if "at app start" in seen:
                break
            time.sleep(1)
        check("at app start: setting=written" in seen and "sdcard=written" in seen,
              f"restore: on the server again the app starts with what it had saved ({[x for x in seen.split(';') if 'app start' in x][:1]})")
        back.ws.s.close()
        until(lambda: json.loads(req(sp, "GET", "/api/status")[2]).get("sessions") == [], 20)
        again = ws_session(sp, f"/ws?app={app}{slot_link}&restore={urllib.parse.quote(h2.get('ticket', ''))}", S)
        said = [t for t in again.texts if t.startswith("r ")]
        check(any("could not restore" in t and "gone" in t for t in said), f"restore: a pack is used once ({said[:1]})")
        again.ws.s.close()
    finally:
        proxy.shutdown()
        for p in procs:
            p.terminate()
        for p in procs:
            try:
                p.wait(15)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait(10)
        subprocess.run([apksim, "--stop-standbys"], env=env, capture_output=True)
        shutil.rmtree(state, ignore_errors=True)


def allow_checks(apksim):
    """Issue 472: `POST /beam/allow`, a trusted site asking the owner (by the consent dialog; stand-ins here) to allow a
    loopback forward target, port or host target. Refused for an untrusted site, for anything but a loopback target
    with a port, and when the owner says no; allowed ones are written as the CLI would and read by the next start
    without restarting the agent. A state folder and agents of its own, no APK."""
    import threading
    state = tempfile.mkdtemp(prefix="beam-check-allow-")
    site, other = "http://allow.beam-check.test", "http://other.beam-check.test"
    gp = free_port()

    def cfg(*args):
        return subprocess.run([apksim, "beam", "config", *args], capture_output=True, text=True,
                              env=dict(os.environ, APKSIM_HOME=state), timeout=60)

    def run_agent(consent):
        log = open(os.path.join(state, f"agent-{time.time():.0f}.log"), "w")
        g = subprocess.Popen([apksim, "beam", "--port", str(gp)], stdout=subprocess.DEVNULL, stderr=log,
                             env=dict(os.environ, APKSIM_HOME=state, APKSIM_BEAM_CONSENT=consent))
        check(wait_up(gp, "/beam/hello"), f"allow: an agent ({consent})")
        return g

    def post(origin, body):
        st, _, b = req(gp, "POST", "/beam/allow", origin, body)
        return st, b

    r = subprocess.run([apksim, "beam", "trust", "allow", site], capture_output=True, text=True, env=dict(os.environ, APKSIM_HOME=state), timeout=60)
    check(r.returncode == 0, f"allow: trust the site ({r.stderr.strip()[:100]})")
    try:
        g = run_agent("deny")
        h = json.loads(req(gp, "GET", "/beam/hello", site)[2])
        check(h.get("allowRequest") == ["forward", "loopback", "host"], f"allow: hello lists what a page may ask ({h.get('allowRequest')})")
        check(post(other, {"loopback": 8001})[0] == 403, "allow: a site the owner has not trusted is refused")
        for bad in ({}, {"loopback": 8001, "host": "127.0.0.1:8001"}, {"loopback": 0}, {"loopback": 70000}, {"loopback": gp},
                    {"forward": "http://example.com:80/api"}, {"forward": "https://127.0.0.1:8001"}, {"forward": "http://127.0.0.1/api"},
                    {"forward": "http://u@127.0.0.1:8001/api"}, {"host": "example.com:80"}, {"host": "127.0.0.1"},
                    {"host": "[::1]:8001"}, {"nothing": 1}):
            check(post(site, bad)[0] == 400, f"allow: {bad} is refused before any dialog")
        check(post(site, {"loopback": 8001})[0] == 403, "allow: the owner saying no is a 403")
        check("allow-loopback off" in cfg().stdout, "allow: and nothing was written")
        stop(g)

        g = run_agent("allow")
        for body, field in (({"loopback": 8001}, "allow-loopback"), ({"forward": "http://127.0.0.1:8001/api"}, "forward-allow"),
                            ({"host": "localhost:8002"}, "allow-host")):
            st, b = post(site, body)
            check(st == 200 and json.loads(b).get("already") is False, f"allow: {body} is allowed ({st} {b[:80]})")
        h = json.loads(req(gp, "GET", "/beam/hello", site)[2])
        check(h.get("loopback") == [8001] and h.get("forward") == ["http://127.0.0.1:8001/api"] and h.get("hosts") == ["localhost:8002"],
              f"allow: the running agent reports them at once, no restart ({h.get('loopback')} {h.get('forward')} {h.get('hosts')})")
        st, b = post(site, {"loopback": 8001})
        check(st == 200 and json.loads(b).get("already") is True, "allow: asking again for an allowed one is answered without a dialog")
        st, b = post(site, {"loopback": 8003})
        out = cfg().stdout
        check(st == 200 and "allow-loopback 8001,8003" in out, f"allow: a second port is added to the first ({out.strip()[:200]})")
        stop(g)

        g = run_agent("allow-after-2s")
        res = []
        t = threading.Thread(target=lambda: res.append(post(site, {"loopback": 8004})))
        t.start()
        seen_a = until(lambda: json.loads(req(gp, "GET", "/beam/hello", site)[2]).get("asking") is True, 1.8)
        seen_b = json.loads(req(gp, "GET", "/beam/hello", other)[2]).get("asking")
        t.join(30)
        check(seen_a and seen_b is False and res and res[0][0] == 200, f"allow: hello says asking while the dialog is up, to that page only ({seen_a}, {seen_b}, {res})")
        stop(g)
    finally:
        shutil.rmtree(state, ignore_errors=True)


def forward_checks(apksim, apk, sha, size):
    """Issue 426: forward rules in a beamed session. Refused until the owner lists a target prefix
    (`apksim beam config forward-allow`), then accepted for targets under it only, and the request the app makes is
    sent by the agent to a server on this Mac's loopback, which the app's sandbox could not reach. A state folder and
    agent of its own."""
    import base64
    import http.server
    import threading
    state = tempfile.mkdtemp(prefix="beam-check-fwd-")
    env = dict(os.environ, APKSIM_HOME=state, APKSIM_BEAM_CONSENT="allow")
    gp, origin = free_port(), "http://forward.beam-check.test"
    with open(apk, "rb") as f:
        body = f.read()
    start = {"sha256": sha, "name": "beam-check.apk", "size": size, "options": []}
    seen = []

    class Backend(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            seen.append((self.path, self.headers.get("X-Apksim-Original-Url")))
            data = b"from the backend on the mac"
            self.send_response(201)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def log_message(self, *a):
            pass

    backend = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Backend)
    threading.Thread(target=backend.serve_forever, daemon=True).start()
    bport = backend.server_address[1]
    prefix = f"http://127.0.0.1:{bport}/api"

    def b64(x):
        return base64.b64encode(x.encode()).decode()

    def run_agent():
        log = open(os.path.join(state, f"agent-{time.time():.0f}.log"), "w")
        g = subprocess.Popen([apksim, "beam", "--port", str(gp)], stdout=subprocess.DEVNULL, stderr=log, env=env)
        check(wait_up(gp, "/beam/hello"), "forward: an agent")
        return g

    def instance(pid, cmd):
        f = os.path.join(state, "tmp", str(pid), "control.port")
        try:
            c = socket.create_connection(("127.0.0.1", int(open(f).read().strip())), timeout=30)
            io = c.makefile("rw")
            io.write(cmd + "\n")
            io.flush()
            out = io.readline()
            c.close()
            return out
        except (OSError, ValueError) as e:
            return f"error: {e}"

    def rule_answer(s, target):
        n = len(s.texts)
        s.ws.send(f"inspect rule add GET */hello* forward 0 - {b64(target)}")
        s.pump(10, until=lambda: any(t.startswith("n r rule") for t in s.texts[n:]))
        return next((t for t in s.texts[n:] if t.startswith("n r rule")), "")

    r = subprocess.run([apksim, "beam", "config", "inspect-network", "on"], capture_output=True, text=True, env=env, timeout=60)
    check(r.returncode == 0, "forward: config inspect-network on")
    g = run_agent()
    try:
        h = json.loads(req(gp, "GET", "/beam/hello", origin)[2])
        check(h.get("forward") == [], f"forward: hello lists no allowed target by default ({h.get('forward')})")
        grant, _ = begin(gp, origin, start, body)
        s = open_session(gp, grant, origin)
        a = rule_answer(s, prefix + "/mock")
        check(a.startswith("n r rule error") and "forward-allow" in a, f"forward: refused until the owner allows a target ({a[:140]})")
        check(close_session(s), "forward: that session ends")
        stop(g)
        for bad in ("ftp://127.0.0.1/x", "http://user@127.0.0.1/x", "127.0.0.1/x"):
            check(subprocess.run([apksim, "beam", "config", "forward-allow", bad], capture_output=True, text=True, env=env, timeout=60).returncode == 2,
                  f"forward: config forward-allow refuses {bad!r}")
        r = subprocess.run([apksim, "beam", "config", "forward-allow", prefix], capture_output=True, text=True, env=env, timeout=60)
        check(r.returncode == 0 and prefix in r.stdout, f"forward: config forward-allow {prefix} ({r.stdout.strip()[:160]})")
        g = run_agent()
        h = json.loads(req(gp, "GET", "/beam/hello", origin)[2])
        check(h.get("forward") == [prefix], f"forward: hello lists the owner's prefix ({h.get('forward')})")
        grant, _ = begin(gp, origin, start, body)
        s = open_session(gp, grant, origin)
        pid = s.stats.get("pid", 0)
        a = rule_answer(s, f"http://127.0.0.1:{bport}/other/mock")
        check(a.startswith("n r rule error"), f"forward: a target outside the prefix is refused ({a[:140]})")
        a = rule_answer(s, f"http://127.0.0.1:{bport}/apix")
        check(a.startswith("n r rule error"), f"forward: and /apix is not under /api ({a[:140]})")
        a = rule_answer(s, prefix + "/mock")
        check(a.startswith("n r rule {") and "forward" in a, f"forward: a target under the prefix is accepted ({a[:160]})")
        # The app asks a host that is not there; the rule answers it from the backend on this Mac, sent by the agent.
        instance(pid, "open apksim://network?url=http://app.example.test/hello?x=1")
        time.sleep(3)
        tapped = instance(pid, "tap-text Get")
        check(not tapped.startswith("error"), f"forward: the app's Get is tapped ({tapped.strip()[:80]})")
        got = ""
        for _ in range(30):
            got = instance(pid, "nodes")
            if "get okhttp: 201" in got or "get okhttp: " in got and not got.split("get okhttp: ")[1].startswith(("idle", "fetching")):
                break
            time.sleep(1)
        check("get okhttp: 201" in got, f"forward: the app got the backend's 201 ({got.split('get okhttp:')[1][:60] if 'get okhttp:' in got else got[:120]!r})")
        check(seen and seen[0][0] == "/api/mock" and seen[0][1] and "app.example.test/hello" in seen[0][1], f"forward: the backend saw the agent's request ({seen})")
        # The owner takes the target away: the rule stands, but the agent sends nothing (read again at each request).
        del seen[:]
        subprocess.run([apksim, "beam", "config", "forward-disallow", prefix], capture_output=True, text=True, env=env, timeout=60)
        h = json.loads(req(gp, "GET", "/beam/hello", origin)[2])
        check(h.get("forward") == [], f"forward: disallowed again, hello lists none ({h.get('forward')})")
        instance(pid, "tap-text Get")
        for _ in range(30):
            got = instance(pid, "nodes")
            if "get okhttp: 502" in got:
                break
            time.sleep(1)
        check("get okhttp: 502" in got and not seen, f"forward: and the app gets a 502 with nothing sent ({seen})")
        check(close_session(s), "forward: that session ends")
    finally:
        backend.shutdown()
        if g is not None:
            stop(g)
        subprocess.run([apksim, "--stop-standbys"], env=env, capture_output=True)
        shutil.rmtree(state, ignore_errors=True)


def slot_nodes(pid):
    """The test app's slot screen as `nodes` reads it, from an instance of the main state folder."""
    f = os.path.join(STATE, "tmp", str(pid), "control.port")
    for _ in range(20):
        if os.path.exists(f):
            try:
                c = socket.create_connection(("127.0.0.1", int(open(f).read().strip())), timeout=30)
                io = c.makefile("rw")
                io.write("nodes\n")
                io.flush()
                out = io.readline()
                c.close()
                if "at app start" in out:
                    return out
            except (OSError, ValueError):
                pass
        time.sleep(1)
    return ""


def control(pid, cmd):
    """One command to an instance of the main state folder over its control port; its answer."""
    f = os.path.join(STATE, "tmp", str(pid), "control.port")
    try:
        c = socket.create_connection(("127.0.0.1", int(open(f).read().strip())), timeout=30)
        io = c.makefile("rw")
        io.write(cmd + "\n")
        io.flush()
        out = io.readline()
        c.close()
        return out
    except (OSError, ValueError) as e:
        return f"error: {e}"


def at_start(nodes):
    return [x for x in nodes.split(";") if "app start" in x][:1]


def with_comment(apk_bytes):
    """The APK with a ZIP comment added after it was signed: another SHA-256, the same certificate in its signing block,
    but contents that are not what was signed (v2 and v3 cover the end record)."""
    import struct
    eocd = apk_bytes.rfind(b"PK\x05\x06")
    assert eocd >= 0 and len(apk_bytes) == eocd + 22, "the APK has a ZIP comment already"
    c = b"beam-check: not what was signed"
    return apk_bytes[:eocd + 20] + struct.pack("<H", len(c)) + c


class Signer:
    """Builds of the test app signed with keys of beam-check's own (apksigner, keytool and zipalign from the Android SDK's
    build tools); `ok` is False when they are not here."""

    def __init__(self):
        sdk = os.environ.get("ANDROID_HOME") or os.path.expanduser("~/Library/Android/sdk")
        tools = sorted(glob.glob(os.path.join(sdk, "build-tools", "*", "apksigner")))
        self.apksigner = tools[-1] if tools else None
        self.zipalign = os.path.join(os.path.dirname(tools[-1]), "zipalign") if tools else None
        self.keytool = shutil.which("keytool")
        self.dir = tempfile.mkdtemp(prefix="beam-check-sign-")
        self.ok = bool(self.apksigner and self.keytool)

    def key(self, name):
        ks = os.path.join(self.dir, name + ".jks")
        if not os.path.exists(ks):
            subprocess.run([self.keytool, "-genkeypair", "-keystore", ks, "-storepass", "beamcheck", "-keypass", "beamcheck",
                            "-alias", "k", "-keyalg", "RSA", "-keysize", "2048", "-validity", "100", "-dname", "CN=beam-check " + name],
                           capture_output=True)
        return ks

    def build(self, apk_path, key, extra=None):
        """The test APK (plus an asset `extra` names, as a newer build would differ) signed with `key`; its bytes."""
        src = apk_path
        if extra:
            src = os.path.join(self.dir, f"{extra}-unsigned.apk")
            with zipfile.ZipFile(apk_path) as zin, zipfile.ZipFile(src, "w") as zout:
                for info in zin.infolist():
                    zout.writestr(info, zin.read(info.filename), compress_type=info.compress_type)
                zout.writestr("assets/beam-check-" + extra + ".txt", extra)
            if self.zipalign and os.path.exists(self.zipalign):
                aligned = src + ".aligned"
                subprocess.run([self.zipalign, "-f", "-P", "16", "4", src, aligned], capture_output=True)
                if os.path.exists(aligned):
                    src = aligned
        out = os.path.join(self.dir, f"{extra or 'base'}-{os.path.basename(key)}.apk")
        r = subprocess.run([self.apksigner, "sign", "--ks", self.key(key), "--ks-pass", "pass:beamcheck", "--out", out, src],
                           capture_output=True, text=True)
        if not os.path.exists(out):
            raise RuntimeError("apksigner: " + r.stderr[-500:])
        with open(out, "rb") as f:
            return f.read()

    def close(self):
        shutil.rmtree(self.dir, ignore_errors=True)


def saved_tab_checks(apksim, gp, apk, apk_path, sha, size, sid, slot_start):
    """Issue 181: a saved session reopened from its own site's tab (on a copy of its data, written back when it ends),
    listed to that site only, and a newer build of the same app started on a copy of it, which a build signed by another
    key may not."""
    g = agent(apksim, gp, "allow")
    try:
        mx = json.loads(req(gp, "GET", "/beam/hello", B)[2]).get("max")
        check(mx == 4, f"hello: max is the agent's default of 4 when neither --max nor the config sets one ({mx})")
        st, _, body = req(gp, "GET", "/beam/saved", B)
        listed = json.loads(body) if st == 200 else []
        mine = [x for x in listed if x.get("id") == sid]
        check(len(mine) == 1 and mine[0].get("package") == PKG and mine[0].get("build") is True and mine[0].get("open") is False
              and mine[0].get("sha256") == sha, f"saved: GET /beam/saved lists it to its site ({listed})")
        check(mine and mine[0].get("label") == "env=test", f"saved: with the label its start named ({mine[0].get('label') if mine else None!r})")
        st, _, body = req(gp, "GET", "/beam/saved?label=env%3Dtest", B)
        check(st == 200 and [x.get("id") for x in json.loads(body)] == [sid], f"saved: ?label= lists the sessions saved under it ({body[:100]!r})")
        st, _, body = req(gp, "GET", "/beam/saved?label=env%3Dprod", B)
        check(st == 200 and json.loads(body) == [], f"saved: and none for another label ({body[:100]!r})")
        check(req(gp, "POST", "/beam/start", B, {"protocol": 2, "saved": sid, "label": "x" * 101})[0] == 400, "saved: a label over 100 characters is refused")
        st, _, body = req(gp, "GET", "/beam/saved", A)
        check(st == 200 and sid not in body.decode(), "saved: and not to another site")
        st, _, body = req(gp, "POST", "/beam/start", A, {"protocol": 2, "saved": sid})
        check(st == 404, f"saved: another site cannot reopen it ({st})")
        check(req(gp, "POST", "/beam/start", B, {"protocol": 2, "saved": "zz"})[0] == 400, "saved: an id that is not one is refused")

        # Its /sdcard file removed, to see the reopened session's Write come back into the saved slot.
        sd_file = os.path.join(STATE, "cache", "data", PKG, f"k{sid}-0.device", "sdcard", "apksim-slot-check.txt")
        check(os.path.exists(sd_file), "saved: its /sdcard file is in the saved slot's .device folder")
        if os.path.exists(sd_file):
            os.remove(sd_file)
        st, _, body = req(gp, "POST", "/beam/start", B, {"protocol": 2, "saved": sid})
        gr = json.loads(body) if st == 200 else {}
        check(gr.get("saved") == sid and gr.get("data") is True and gr.get("via") == "cache" and "token" in gr,
              f"saved: its site reopens it with no build named (its own) ({st}, {body[:100]!r})")
        st, _, body = req(gp, "POST", "/beam/start", B, {"protocol": 2, "saved": sid})
        check(st == 409 and b"open" in body, f"saved: not twice at once ({st}, {body[:80]!r})")
        st, _, body = req(gp, "GET", "/beam/saved", B)
        check(any(x.get("id") == sid and x.get("open") for x in (json.loads(body) if st == 200 else [])), "saved: listed as open meanwhile")
        s = open_session(gp, gr, B)
        check(len(s.frames) > 0 and session_info(s).get("keep") is True, "saved: the reopened session runs, and says it is kept")
        seen = slot_nodes(s.stats.get("pid", 0))
        check("at app start: setting=written" in seen and "sdcard=missing" in seen,
              f"saved: the app starts with the saved data, on its saved screen ({at_start(seen)})")
        copies = glob.glob(os.path.join(STATE, "cache", "data", PKG, "bm*-0"))
        check(len(copies) == 1, "saved: it runs on a copy (the beam sandbox reaches no saved slot)")
        s.ws.send("keep off")
        s.pump(3, until=lambda: "k on" in s.texts)
        check("k on" in s.texts, "saved: a page cannot turn keeping off for a saved session")
        # By its text: with saved values the screen's lines wrap, so Write is lower than on a fresh one.
        r = control(s.stats.get("pid", 0), "tap-text Write")
        s.pump(1.5)
        check("tapped" in r, f"saved: Write on the slot screen ({r.strip()[:60]})")
        s.pump(1.5)
        check(close_session(s), "saved: the reopened session ends")
        check(until(lambda: os.path.exists(sd_file) and not glob.glob(os.path.join(STATE, "cache", "data", PKG, "bm*")), 15),
              "saved: what it wrote is back in the saved slot, and the copy is gone")
        check(saved_ids(apksim) == [sid], f"saved: still one saved session, the same ({saved_ids(apksim)})")

        # Issue 519: a --device in the start's options names the device; a start without options runs on the saved one.
        def reopen_device(body_extra, what, want):
            until(lambda: not any(x.get("id") == sid and x.get("open") for x in json.loads(req(gp, "GET", "/beam/saved", B)[2] or b"[]")), 15)
            st, _, body = req(gp, "POST", "/beam/start", B, dict({"protocol": 2, "saved": sid}, **body_extra))
            if st == 200 and json.loads(body).get("need") == "upload":  # its build is gone: the tab sends it
                what += ", its build sent again"
                st, _, body = req(gp, "POST", f"/beam/upload?upload={json.loads(body)['upload']}", B, apk)
            s = open_session(gp, json.loads(body) if st == 200 else {}, B)
            said = [json.loads(t[2:]).get("device") for t in s.texts if t.startswith("d {") and "\"device\"" in t]
            check(st == 200 and said[-1:] == [want], f"saved: reopened {what}, it runs on {want} ({st}, {said})")
            check(close_session(s), "saved: and that session ends")
            until(lambda: not glob.glob(os.path.join(STATE, "cache", "data", PKG, "bm*")), 15)

        saved_device = json.load(open(os.path.join(STATE, "beam", "saved", sid + ".json"))).get("device")
        reopen_device({"options": ["--activity", "SlotStateActivity", "--device", "tablet"]}, "with --device tablet in its options", "tablet")
        reopen_device({}, "without options", saved_device)
        reopen_device({"options": ["--activity", "SlotStateActivity"]}, "with options that name no device", saved_device)
        # The same through an upload: the copy is then made by /beam/upload, not the start.
        os.remove(build_file(sha))
        reopen_device({"sha256": sha, "size": size, "options": ["--activity", "SlotStateActivity", "--device", "tablet"]},
                      "with --device tablet in its options", "tablet")
        check(os.path.exists(build_file(sha)), "saved: (the build was sent again for that one)")

        # `apksim beam run` opening it while a tab has it open: the tab's copy, made before, is not put back over what
        # the run may have written, but kept as a new saved session.
        until(lambda: not any(x.get("id") == sid and x.get("open") for x in json.loads(req(gp, "GET", "/beam/saved", B)[2] or b"[]")), 15)
        st, _, body = req(gp, "POST", "/beam/start", B, {"protocol": 2, "saved": sid})
        check(st == 200, f"saved: a tab opens it again ({st})")
        gr = json.loads(body) if st == 200 else {}
        s = open_session(gp, gr, B)
        cp = gp + 5
        rp = subprocess.Popen([apksim, "beam", "run", sid, "--headless", "--control", str(cp)], env=ENV,
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        ran = False
        for _ in range(60):
            r = subprocess.run([sys.executable, os.path.join(HERE, "drive.py"), str(cp), "wait 1000", "nodes"], capture_output=True, text=True, timeout=60)
            if "at app start" in r.stdout:
                ran = True
                break
            time.sleep(1)
        subprocess.run([sys.executable, os.path.join(HERE, "drive.py"), str(cp), "quit"], capture_output=True, text=True, timeout=30)
        try:
            rp.wait(30)
        except subprocess.TimeoutExpired:
            rp.kill()
        check(ran and rp.returncode == 0, "saved: apksim beam run opens it while the tab has it open")
        check(close_session(s), "saved: then the tab's session ends")
        check(until(lambda: len(saved_ids(apksim)) == 2, 10),
              f"saved: its copy is kept as a new saved session, not put over what the run may have written ({saved_ids(apksim)})")
        for i in saved_ids(apksim):
            if i != sid:
                beam(apksim, "forget", i)
        check(saved_ids(apksim) == [sid] and os.path.exists(sd_file), "saved: the saved session itself is as the run left it")

        # A newer build of the same app on a copy of saved data: builds signed here with a key of beam-check's own.
        sg = Signer()
        if not sg.ok:
            print("  -- dataFrom: no apksigner and keytool here: newer builds not checked")
            return
        try:
            dataFrom_checks(apksim, gp, apk_path, sid, slot_start, sd_file, sg)
        finally:
            sg.close()
    finally:
        stop(g)


def dataFrom_checks(apksim, gp, apk_path, sid, slot_start, sd_file, sg):
    """`dataFrom` (issue 181): build 1 signed with key K is saved after a Write; build 2 (one asset more, K) starts on a
    copy of it; build 2 altered after signing, build 2 signed with another key, and build 2 on the debug-signed saved
    session `sid` are refused; the saved sessions stay as they were."""
    b1, b2 = sg.build(apk_path, "k"), sg.build(apk_path, "k", "next")
    other, tampered = sg.build(apk_path, "other", "next"), with_comment(b2)

    def start_with(b, **kw):
        """The grant for a start of build `b` (sending it when asked): (status, answer)."""
        st, _, body = req(gp, "POST", "/beam/start", B, dict(slot_start, sha256=hashlib.sha256(b).hexdigest(), size=len(b),
                                                             ticket=None, url=None, protocol=2, **kw))
        g = json.loads(body) if st == 200 else {}
        if g.get("need") == "upload":
            st, _, body = req(gp, "POST", f"/beam/upload?upload={g.get('upload')}", B, b)
        return st, (json.loads(body) if st == 200 else {"error": body[:110]})

    st, g1 = start_with(b1)
    s = open_session(gp, g1, B)
    s.ws.send("keep on")
    s.pump(3, until=lambda: "k on" in s.texts)
    r = control(s.stats.get("pid", 0), "tap-text Write")
    s.pump(1.5)
    check("tapped" in r and close_session(s), "dataFrom: build 1, signed here, is saved after a Write")
    check(until(lambda: len(saved_ids(apksim)) == 2, 10), "dataFrom: two saved sessions now")
    s1 = next((i for i in saved_ids(apksim) if i != sid), "none")

    # An upload grant for a dataFrom start made before a tab reopens the same saved session: its upload then is refused,
    # and the reopened session holds its saved session (kept, not a copy nothing puts back).
    st, _, body = req(gp, "POST", "/beam/start", B, dict(slot_start, sha256=hashlib.sha256(b2).hexdigest(), size=len(b2),
                                                         ticket=None, url=None, protocol=2, dataFrom=s1))
    pending = json.loads(body).get("upload") if st == 200 else None
    st, _, body = req(gp, "POST", "/beam/start", B, {"protocol": 2, "saved": s1})
    gr = json.loads(body) if st == 200 else {}
    s = open_session(gp, gr, B)
    check(len(s.frames) > 0 and session_info(s).get("keep") is True, "dataFrom: build 1's saved session reopened in a tab")
    st, _, body = req(gp, "POST", f"/beam/upload?upload={pending}", B, b2)
    check(st == 409 and b"open in another tab" in body, f"dataFrom: an upload granted before that reopen is refused meanwhile ({st}, {body[:80]!r})")
    check(close_session(s), "dataFrom: the reopened session ends")
    # Until /beam/saved no longer says it is open (its end puts the copy back after its instance has gone).
    def closed():
        st, _, body = req(gp, "GET", "/beam/saved", B)
        return st == 200 and any(x.get("id") == s1 and x.get("open") is False for x in json.loads(body))
    check(until(closed, 20) and sorted(saved_ids(apksim)) == sorted([sid, s1]), "dataFrom: and is put back, not kept as a new one")

    check(req(gp, "POST", "/beam/start", A, dict(slot_start, sha256=hashlib.sha256(b2).hexdigest(), protocol=2, dataFrom=s1))[0] == 404,
          "dataFrom: not from another site")
    st, _, body = req(gp, "POST", "/beam/start", B, dict(slot_start, sha256=hashlib.sha256(b2).hexdigest(), protocol=2, dataFrom=s1, saved=s1))
    check(st == 400, "dataFrom: not with saved too")
    st, _, body = req(gp, "POST", "/beam/start", B, dict(slot_start, sha256=hashlib.sha256(b2).hexdigest(), protocol=2, saved=s1))
    check(st == 400 and b"dataFrom" in body, f"saved: a saved session is not reopened with another build ({body[:90]!r})")
    st, gn = start_with(b2, dataFrom=s1)
    check(gn.get("dataFrom") == s1 and gn.get("data") is True and "token" in gn,
          f"dataFrom: build 2 (sent by the tab, same package and key) starts on a copy of it ({st}, {gn})")
    s = open_session(gp, gn, B)
    seen = slot_nodes(s.stats.get("pid", 0))
    check("at app start: setting=written" in seen and "sdcard=written" in seen,
          f"dataFrom: build 2 starts with the saved data ({at_start(seen)})")
    check(session_info(s).get("keep") is False, "dataFrom: the session itself is not kept unless asked")
    check(close_session(s), "dataFrom: its session ends")
    # Erased as any session's slot is: emptied but for its .lock, the folder itself left to the sweep.
    check(until(lambda: all(not os.path.isdir(d) or os.listdir(d) in ([], [".lock"])
                            for d in glob.glob(os.path.join(STATE, "cache", "data", PKG, "bm*"))), 15)
          and sorted(saved_ids(apksim)) == sorted([sid, s1]), "dataFrom: its copy is erased, the saved sessions left as they were")
    st, g = start_with(tampered, dataFrom=s1)
    check(st == 409 and "signed" in str(g.get("error")), f"dataFrom: build 2 altered after signing (its certificate kept) is refused ({st}, {g})")
    st, g = start_with(other, dataFrom=s1)
    check(st == 409 and b"another key" in g.get("error", b""), f"dataFrom: build 2 signed by another key is refused ({st}, {g})")
    st, g = start_with(b2, dataFrom=sid)
    check(st == 409 and b"another key" in g.get("error", b""), f"dataFrom: and so is build 2 on the debug-signed saved session ({st}, {g})")
    check(os.path.exists(sd_file), "dataFrom: the saved session is left as it was")
    beam(apksim, "forget", s1)


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


def begin(gp, origin, start, apk):
    """A session grant for this build, sending the APK when the agent asks; (grant, sent)."""
    st, _, body = req(gp, "POST", "/beam/start", origin, start)
    g = json.loads(body) if st == 200 else {}
    sent = g.get("need") == "upload"
    if sent:
        st, _, body = req(gp, "POST", f"/beam/upload?upload={g['upload']}", origin, apk)
        g = json.loads(body) if st == 200 else {}
    return g, sent


def open_session(gp, grant, origin):
    """The session for a grant, pumped to its first frame and its instance's pid."""
    w = WS(f"http://127.0.0.1:{gp}", f"/ws?app={grant.get('app')}&token={grant.get('token')}", {"Origin": origin})
    s = sc.Session.__new__(sc.Session)
    s.ws, s.frames, s.codec, s.acking, s.offset, s.best_rtt = w, [], "jpeg", True, 0.0, float("inf")
    s.texts, s.stats, s.ack_delay, s.acks = [], {}, 0, []
    if w.status == 101:
        s.pump(120, until=lambda: len(s.frames) > 0)
        s.pump(6, until=lambda: s.stats.get("pid", 0) > 0)
    return s


def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except OSError:
        return False


def close_session(s):
    """Closes the tab; whether its instance has gone (the agent then saves or erases its slot and sweeps)."""
    pid = s.stats.get("pid", 0)
    s.ws.s.close()
    return pid > 0 and until(lambda: not alive(pid), 20)


def session_info(s):
    for t in s.texts:
        if t.startswith("i "):
            return json.loads(t[2:])
    return {}


def slots(prefix):
    return glob.glob(os.path.join(STATE, "cache", "data", PKG, prefix + "*"))


def saved_ids(apksim):
    out = beam(apksim, "saved").stdout.splitlines()
    return [line.split()[0] for line in out[1:] if line.strip()] if out and out[0].startswith("ID") else []


def stop(p):
    p.terminate()
    try:
        p.wait(20)
    except subprocess.TimeoutExpired:
        p.kill()
        p.wait(10)  # ended before anything removes its state folder


def crash_checks(apksim, apk, sha, size):
    """Issue 516: a beamed app that crashes with a recorder channel on (beam records `input` by default) leaves its crash
    bundle as one of the session's recordings: the end message names it (`"rec"`), and the page that started the session
    downloads it with its key after the session has ended. With the recorder off, no field. A state folder of its own."""
    state = tempfile.mkdtemp(prefix="beam-check-crash-")
    env = dict(os.environ, APKSIM_HOME=state, APKSIM_BEAM_CONSENT="allow")
    gp, origin, other = free_port(), "http://crash.beam-check.test", "http://other.beam-check.test"
    with open(apk, "rb") as f:
        body = f.read()
    start = {"sha256": sha, "name": "beam-check.apk", "size": size, "options": ["--activity", ".CrashActivity"]}

    def run_agent():
        log = open(os.path.join(state, f"agent-{time.time():.0f}.log"), "w")
        g = subprocess.Popen([apksim, "beam", "--port", str(gp)], stdout=subprocess.DEVNULL, stderr=log, env=env)
        check(wait_up(gp, "/beam/hello"), "crash: an agent")
        return g

    def crashed_session():
        grant, _ = begin(gp, origin, start, body)
        check("token" in grant, "crash: a session granted")
        s = open_session(gp, grant, origin)
        try:
            s.pump(60, until=lambda: any(t.startswith("x ") for t in s.texts))
        except (EOFError, OSError):
            pass
        ej = [json.loads(t[2:]) for t in s.texts if t.startswith("e {")]
        return s, (ej[0] if ej else {})

    g = run_agent()
    try:
        s, e = crashed_session()
        sid, fkey = session_info(s).get("id", ""), next((t[2:] for t in s.texts if t.startswith("f ")), "")
        rid = e.get("rec")
        check(e.get("reason") == "crash" and isinstance(rid, str) and len(rid) == 12,
              f"crash: the end message says it crashed and names the crash bundle ({e})")
        if rid:
            st, _, data = req(gp, "GET", f"/beam/sessions/{sid}/recordings/{rid}?key={fkey}", origin)
            names = zipfile.ZipFile(io.BytesIO(data)).namelist() if st == 200 else []
            check(st == 200 and "manifest.json" in names, f"crash: the page downloads it after the session ended ({st}, {len(data)} bytes)")
            if st == 200:
                m = json.loads(zipfile.ZipFile(io.BytesIO(data)).read("manifest.json"))
                check("Exception" in str(m.get("crash", "")), "crash: with the exception in its manifest")
            check(req(gp, "GET", f"/beam/sessions/{sid}/recordings/{rid}?key={fkey}", other)[0] == 404, "crash: another site cannot")
            check(req(gp, "GET", f"/beam/sessions/{sid}/recordings/{rid}?key=wrong", origin)[0] == 404, "crash: nor without the key")
        shots = glob.glob(os.path.join(state, "screenshots", "*-crash*.apkrec"))
        check(not shots, f"crash: nothing left in the screenshots folder ({shots})")
        stop(g)
        g = None
        r = subprocess.run([apksim, "beam", "config", "rec", "off"], capture_output=True, text=True, env=env, timeout=60)
        check(r.returncode == 0, f"crash: config rec off ({r.stdout.strip()[:80]})")
        g = run_agent()
        s, e = crashed_session()
        check(e.get("reason") == "crash" and "rec" not in e, f"crash: with the recorder off, no bundle is named ({e})")
    finally:
        if g:
            stop(g)
        subprocess.run([apksim, "--stop-standbys"], capture_output=True, env=env, timeout=60)


def rejoin_checks(apksim, apk, sha, size):
    """Issue 529 on the agent: `hold`, a closed socket, and the page's rejoin with its origin, its key (`f KEY`) and the
    token. Another origin or a wrong key cannot. Its own state folder. (A detached session refuses a hold: not checked
    here, as detaching opens a window.)"""
    state = tempfile.mkdtemp(prefix="beam-check-rejoin-")
    env = dict(os.environ, APKSIM_HOME=state, APKSIM_BEAM_CONSENT="allow")
    gp, origin, other = free_port(), "http://rejoin.beam-check.test", "http://other.beam-check.test"
    with open(apk, "rb") as f:
        body = f.read()
    start = {"sha256": sha, "name": "beam-check.apk", "size": size, "options": []}
    log = open(os.path.join(state, "agent.log"), "w")
    g = subprocess.Popen([apksim, "beam", "--port", str(gp), "--rejoin-grace", "8"], stdout=subprocess.DEVNULL, stderr=log, env=env)
    try:
        check(wait_up(gp, "/beam/hello"), "rejoin: an agent")
        st, _, hb = req(gp, "GET", "/beam/hello", origin)
        check(st == 200 and json.loads(hb).get("rejoinS") == 8, f"rejoin: /beam/hello says holds last 8 s ({json.loads(hb).get('rejoinS') if st == 200 else st})")
        grant, _ = begin(gp, origin, start, body)
        check("token" in grant, "rejoin: a session granted")
        s = open_session(gp, grant, origin)
        pid = s.stats.get("pid", 0)
        check(pid > 0, f"rejoin: the session runs (pid {pid})")
        sid, fkey = session_info(s).get("id", ""), next((t[2:] for t in s.texts if t.startswith("f ")), "")
        h = (sc.arm_hold(s) or {}).get("hold")
        check(bool(h), "rejoin: `hold` is answered with a token")
        sc.close_ws(s)
        time.sleep(1)
        check(alive(pid), "rejoin: the instance outlives the closed socket")
        base = f"http://127.0.0.1:{gp}"
        for who, o, k, want in (("another site", other, fkey, 404), ("a wrong key", origin, "0" * len(fkey), 404),
                                ("a wrong token", origin, fkey, 409)):
            w = WS(base, f"/ws?rejoin={sid}&key={k}&hold={h if want != 409 else '0' * 32}", {"Origin": o})
            check(w.status == want, f"rejoin: {who} is refused ({w.status})")
            w.s.close()
        w = WS(base, f"/ws?rejoin={sid}&key={fkey}&hold={h}", {"Origin": origin})
        check(w.status == 101, f"rejoin: the page takes it back ({w.status})")
        r = sc.Session.__new__(sc.Session)
        r.ws, r.frames, r.codec, r.acking, r.offset, r.best_rtt = w, [], "jpeg", True, 0.0, float("inf")
        r.texts, r.stats, r.ack_delay, r.acks = [], {}, 0, []
        r.pump(15, until=lambda: len(r.frames) > 0)
        ri = session_info(r)
        check(bool(r.frames) and ri.get("id") == sid and ri.get("rejoined") is True, f"rejoin: frames again, same session ({len(r.frames)}, {ri.get('rejoined')})")
        check(any(t == "f " + fkey for t in r.texts), "rejoin: the page hears its key again")
        r.ws.send("stats")
        r.pump(5, until=lambda: r.stats.get("pid", 0) > 0)
        check(r.stats.get("pid") == pid, f"rejoin: the same instance ({r.stats.get('pid')} was {pid})")
        sc.close_ws(r)
        check(until(lambda: not alive(pid), 30), "rejoin: the session ends")
    finally:
        stop(g)
        subprocess.run([apksim, "--stop-standbys"], capture_output=True, env=env, timeout=60)


def attach_checks(apksim, apk, sha, size):
    """A detached session taken back by a later tab of its site: `GET /beam/detached`, a start with `"attach": ID`, and
    `/ws?attach=ID`. The same process with its state, its window hidden once the tab has shown a frame and not before,
    the session the tab's again (a closed tab ends it, an armed hold works), and refused to another site, without a
    grant, and while a tab has it. A tab that never shows a frame leaves the app in its window. The new tab gets the
    codec it asks for, the network exchanges from before it came, and an app that restarted itself with no tab there.
    A state folder and an agent of its own; the windows open behind the others."""
    state = tempfile.mkdtemp(prefix="beam-check-attach-")
    env = dict(os.environ, APKSIM_HOME=state, APKSIM_BEAM_CONSENT="allow", APKSIM_BEAM_WINDOW="background")
    gp, origin, other = free_port(), "http://attach.beam-check.test", "http://other.beam-check.test"
    base = f"http://127.0.0.1:{gp}"
    with open(apk, "rb") as f:
        body = f.read()
    start = {"sha256": sha, "name": "beam-check.apk", "size": size, "options": [], "label": "env=attach"}
    subprocess.run([apksim, "beam", "config", "inspect-network", "on"], capture_output=True, env=env, timeout=60)
    logpath = os.path.join(state, "agent.log")
    g = subprocess.Popen([apksim, "beam", "--port", str(gp), "--rejoin-grace", "5"], stdout=subprocess.DEVNULL, stderr=open(logpath, "w"), env=env)

    def instance(pid, cmd):
        """One command to an instance of this state folder (its scratch folder names its control port)."""
        try:
            with open(os.path.join(state, "tmp", str(pid), "control.port")) as f:
                port = int(f.read().strip())
            with socket.create_connection(("127.0.0.1", port), timeout=30) as c:
                c.sendall((cmd + "\n").encode())
                return c.makefile("r").readline().strip()
        except (OSError, ValueError) as e:
            return f"error: {e}"

    def window(pid):
        return instance(pid, "window").split(",")[0]

    def detached(o=origin):
        return json.loads(req(gp, "GET", "/beam/detached", o)[2])

    def said(s, prefix, seconds=10):
        s.pump(seconds, until=lambda: any(t.startswith(prefix) for t in s.texts))
        return next((t for t in reversed(s.texts) if t.startswith(prefix)), "")

    def detach(s):
        s.texts.clear()
        s.ws.send("detach")
        return said(s, 'd {"detached":"')

    def ask(sid, o=origin):
        st, _, b = req(gp, "POST", "/beam/start", o, {"attach": sid, "protocol": 1})
        return st, json.loads(b) if st == 200 else b.decode()

    def socket_for(sid, token, extra="", o=origin, acking=True):
        w = WS(base, f"/ws?attach={sid}&token={token}{extra}", {"Origin": o})
        s = sc.Session.__new__(sc.Session)
        s.ws, s.frames, s.stills, s.codec, s.acking, s.offset, s.best_rtt = w, [], [], "jpeg", acking, 0.0, float("inf")
        s.texts, s.stats, s.ack_delay, s.acks = [], {}, 0, []
        return s

    def attach(sid, extra="", acking=True):
        st, grant = ask(sid)
        return socket_for(sid, grant["token"] if st == 200 else "", extra, acking=acking)

    try:
        check(wait_up(gp, "/beam/hello"), "attach: an agent")
        check(json.loads(req(gp, "GET", "/beam/hello", origin)[2]).get("attach") is True, "attach: /beam/hello offers it")
        grant, _ = begin(gp, origin, start, body)
        s = open_session(gp, grant, origin)
        pid, sid = s.stats.get("pid", 0), session_info(s).get("id", "")
        check(pid > 0 and window(pid) == "hidden", f"attach: a session runs, its window hidden ({pid}, {window(pid)!r})")
        st, why = ask(sid)
        check(st == 409, f"attach: a session in its tab is not one to take ({st} {why!r})")
        # Something to find again: the network exchange of a screen opened now, and that screen itself.
        instance(pid, "open apksim://network?url=http://app.example.test/hello")
        s.pump(2)
        instance(pid, "tap-text Get")
        check("n e " in said(s, "n e ", 20), "attach: the first tab sees the app's request")
        s.ws.send("maxfps 1")  # a hidden tab's: not the window's pace
        check(detach(s) != "", "attach: detached")
        check(until(lambda: instance(pid, "maxfps") == "maxfps 120", 5), f"attach: the window has its own pace, not the hidden tab's ({instance(pid, 'maxfps')})")
        s.ws.send("maxfps 1")
        s.pump(1)
        check(instance(pid, "maxfps") == "maxfps 120", "attach: nor what that tab asks for later")
        check(detached() == [], "attach: not listed while its tab is there")
        st, why = ask(sid)
        check(st == 409 and "another tab" in str(why), f"attach: nor taken from that tab ({st} {why!r})")
        s.ws.s.close()
        check(until(lambda: len(detached()) == 1, 10), "attach: listed once its tab has gone")
        d = (detached() or [{}])[0]
        check(d.get("id") == sid and d.get("sha256") == sha and d.get("label") == "env=attach" and d.get("app"), f"attach: with its id, build and label ({d})")
        check(detached(other) == [], "attach: not to another site")
        check(window(pid) == "visible", f"attach: the app is in its window ({window(pid)!r})")

        st, why = ask(sid, other)
        check(st == 404, f"attach: another site cannot take it ({st})")
        check(ask("0" * 12)[0] == 404 and ask("../x")[0] == 400, "attach: an unknown id, and what is no id, are refused")
        # A site trusted no longer is asked about again (the dialog's stand-in says yes), and one refused for good sees nothing.
        subprocess.run([apksim, "beam", "trust", "revoke", origin], capture_output=True, env=env, timeout=60)
        st, _ = ask(sid)
        with open(logpath) as f:
            log = f.read()
        check(st == 200 and f"{origin} asked to take back beam-check.apk" in log, f"attach: the owner is asked for a site not trusted ({st})")
        check(json.loads(req(gp, "GET", "/beam/hello", origin)[2]).get("trusted") is False, "attach: and a yes to that does not let the site run apps")
        subprocess.run([apksim, "beam", "trust", "deny", origin], capture_output=True, env=env, timeout=60)
        st, _ = ask(sid)
        check(st == 403 and detached() == [], f"attach: a site the owner refuses gets neither a grant nor the list ({st})")
        subprocess.run([apksim, "beam", "trust", "allow", origin], capture_output=True, env=env, timeout=60)
        st, grant = ask(sid)
        check(st == 200 and grant.get("attach") == sid and "token" in grant, f"attach: its own site gets a grant ({st})")
        for who, tok, o in (("no grant", "0" * 48, origin), ("another site's page", grant["token"], other)):
            w = socket_for(sid, tok, o=o)
            check(w.ws.status == 403, f"attach: {who} is refused ({w.ws.status})")

        # A tab that comes and shows nothing: the window keeps the app, though the frames are acknowledged (a page does that
        # for one it could not decode, too).
        t = attach(sid)
        t.pump(20, until=lambda: len(t.frames) > 0)
        t.pump(1)
        check(t.ws.status == 101 and len(t.frames) > 0 and window(pid) == "visible", f"attach: the window stays until the tab says it shows the app ({t.ws.status}, {window(pid)!r})")
        t.ws.s.close()
        check(until(lambda: len(detached()) == 1, 10) and alive(pid) and window(pid) == "visible", "attach: a tab that left before that changes nothing")

        t0 = time.time()
        t = attach(sid, "&codec=h264")
        t.pump(20, until=lambda: len(t.frames) > 0)
        took = 1000 * (time.time() - t0)
        i = session_info(t)
        check(len(t.frames) > 0 and i.get("id") == sid and i.get("rejoined") is True and i.get("attached") is True,
              f"attach: frames in the new tab after {took:.0f} ms, the same session ({i.get('id')})")
        check(t.codec == "h264" and t.frames and t.frames[0][7], f"attach: in the codec it asked for, from a keyframe ({t.codec})")
        t.ws.send("attach")
        check('"detached":null' in said(t, 'd {"detached"'), "attach: told that the session is the tab's again")
        check(until(lambda: window(pid) == "hidden", 5), f"attach: the window has gone ({window(pid)!r})")
        check("app.example.test" in said(t, "n e "), "attach: the exchange from before it came is told")
        t.ws.send("stats")
        t.pump(5, until=lambda: t.stats.get("pid", 0) > 0)
        nodes = instance(pid, "nodes")
        check(t.stats.get("pid") == pid and "get okhttp" in nodes, f"attach: the same process, on the screen it was on ({t.stats.get('pid')} was {pid})")
        check(any(x == "k on" for x in t.texts) and any(x.startswith("f ") for x in t.texts), "attach: it hears that the data is kept, and its key")
        st, why = ask(sid)
        check(detached() == [] and st == 409, f"attach: and nobody else can take it now ({st})")
        h = (sc.arm_hold(t) or {}).get("hold")
        check(bool(h), "attach: a hold is armed again")
        t.ws.send("hold off")

        # Out and back in the same tab, then a restart of the app's own while no tab is there.
        check(detach(t) != "" and window(pid) == "visible", "attach: detached a second time")
        t.texts.clear()
        t.ws.send("attach")
        check('"detached":null' in said(t, 'd {"detached"') and until(lambda: window(pid) == "hidden", 5), "attach: `attach` from the tab that is still there takes it back")
        check(detach(t) != "", "attach: and detached once more")
        instance(pid, "window hide")  # as its close button does while a tab watches
        t.ws.s.close()
        until(lambda: len(detached()) == 1, 10)
        check(until(lambda: window(pid) == "visible", 5), f"attach: a window closed while the tab watched is shown again when it leaves ({window(pid)!r})")
        instance(pid, "open apksim://exit?kind=restart")
        check(until(lambda: not alive(pid), 20), "attach: the app restarts its own process with no tab there")
        t = attach(sid)  # while it comes back, or after
        t.pump(60, until=lambda: len(t.frames) > 0)
        t.ws.send("stats")
        t.pump(10, until=lambda: t.stats.get("pid", 0) not in (0, pid))
        pid2 = t.stats.get("pid", 0)
        check(len(t.frames) > 0 and pid2 not in (0, pid), f"attach: a tab shows the app launched again ({pid2} was {pid})")
        t.ws.send("attach")
        t.pump(3)  # past the restart's own `window front`, which must not come after the tab's `attach` hid it
        check(window(pid2) == "hidden", f"attach: its window hidden too, and it stays so ({window(pid2)!r})")
        sc.close_ws(t)
        check(until(lambda: not alive(pid2), 30), "attach: closing the tab ends the session, as before it was detached")
        saved = json.loads(req(gp, "GET", "/beam/saved", origin)[2])
        until(lambda: len(json.loads(req(gp, "GET", "/beam/saved", origin)[2])) == 1, 10)
        saved = json.loads(req(gp, "GET", "/beam/saved", origin)[2])
        check(len(saved) == 1, f"attach: and its data is kept ({len(saved)})")

        # An app that crashes in a tab that took it back: that tab is told, as the first one would be.
        grant, _ = begin(gp, origin, start, body)
        s = open_session(gp, grant, origin)
        pid, sid = s.stats.get("pid", 0), session_info(s).get("id", "")
        detach(s)
        s.ws.s.close()
        until(lambda: len(detached()) == 1, 10)
        t = attach(sid)
        t.pump(20, until=lambda: len(t.frames) > 0)
        t.ws.send("attach")
        said(t, 'd {"detached"')
        # A tab that leaves in the middle of a restart: the session is listed at once, and taken back once the app is there.
        detach(t)
        instance(pid, "open apksim://exit?kind=restart")
        said(t, 'd {"restart"', 20)
        t.ws.s.close()
        check(until(lambda: len(detached()) == 1, 1.5), "attach: listed though its app is restarting")
        t = attach(sid)
        t.pump(40, until=lambda: len(t.frames) > 0)
        t.ws.send("attach")
        t.ws.send("stats")
        t.pump(10, until=lambda: t.stats.get("pid", 0) not in (0, pid))
        check(len(t.frames) > 0 and t.stats.get("pid", 0) not in (0, pid), f"attach: and taken back once it runs again ({t.stats.get('pid')} was {pid})")
        pid = t.stats.get("pid", 0)
        instance(pid, "open apksim://crash?kind=post")
        check("crash" in said(t, "e ", 20) and said(t, "x ") != "", f"attach: a crash reaches the tab ({[x[:80] for x in t.texts if x[:2] in ('e ', 'x ')]})")
    finally:
        stop(g)
        if sc.FAILED:
            print(open(logpath).read()[-3000:])
        subprocess.run([apksim, "--stop-standbys"], capture_output=True, env=env, timeout=60)


def art_checks(apksim, apk):
    """An offline ART agent. Use the real upload and session grants and type into the keyboard fixture."""
    ENV.update(APKSIM_NO_DEFAULTS="1", APKSIM_NO_TRAIN="1", APKSIM_STANDBY="0")
    with open(apk, "rb") as f:
        data = f.read()
    launch = [apksim, "--engine", "art", "--headless"]
    env = dict(ENV, APKSIM_BEAM_SANDBOX="1", APKSIM_SANDBOXED="1", APKSIM_NOCACHE="1")
    for flag in ("--no-sandbox", "--allow-native", "--translate-arm64"):
        refused = subprocess.run([*launch, flag, "--exit-after-first-frame", apk], env=env, capture_output=True, timeout=30)
        check(refused.returncode == 2, f"launcher refuses {flag} even with inherited sandbox flags")
    # A live listener of this check's own, on a port deliberately opened for the default engine.
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        listener.listen()
        port = listener.getsockname()[1]
        env.update(APKSIM_BEAM_LOOPBACK=str(port), APKSIM_SANDBOX_TEST=f'nc -z -w 2 127.0.0.1 {port}; echo $?')
        probe = subprocess.run([*launch, apk], env=env, text=True, capture_output=True, timeout=30)
        check(probe.returncode == 0 and probe.stdout.strip() == "1", "offline even on a permitted loopback port")
    origin = "http://127.0.0.1:8080"
    start = dict(protocol=3, name="keyboard", sha256=hashlib.sha256(data).hexdigest(), size=len(data))
    # These agents never use the user's state, consent dialog, external network or a real device.
    port = free_port()
    p = agent(apksim, port, "deny", "--no-network")
    try:
        hello = json.loads(req(port, "GET", "/beam/hello", origin)[2])
        check(hello["relay"] and hello["attach"] and "--engine" not in hello["options"], "default agent unchanged")
        check(req(port, "POST", "/beam/start", origin, dict(start, options=["--engine", "art"]))[0] == 400,
              "a page cannot select ART")
    finally:
        stop(p)
    check(trust(apksim, "allow", origin).returncode == 0, "allow only the fixture's origin")
    check(beam(apksim, "config", "inspect-network", "on").returncode == 0, "set inspection on in the test state")
    port = free_port()
    p = agent(apksim, port, "deny", "--engine", "art", "--codec", "jpeg")
    try:
        hello = json.loads(req(port, "GET", "/beam/hello", origin)[2])
        check(hello["engine"] == "art" and hello["trusted"] and not hello["attach"] and not hello["relay"]
              and hello["inspect"] == "off" and not hello["adb"] and not hello["loopback"]
              and not {"--engine", "--network-host", "--rec"}.intersection(hello["options"]), "ART capabilities")
        check(req(port, "POST", "/beam/start", A, start)[0] == 403, "only local pages")
        check(req(port, "POST", "/beam/start", "http://localhost:8081", start)[0] == 403, "consent still required")
        for options in (["--engine", "apksim"], ["--allow-native"], ["--no-sandbox"], ["--rec", "all"]):
            check(req(port, "POST", "/beam/start", origin, dict(start, options=options))[0] == 400,
                  f"refused {options[0]}")
        for key in ("saved", "dataFrom", "data", "device", "relay", "inspect", "adb"):
            check(req(port, "POST", "/beam/start", origin, dict(start, **{key: True}))[0] == 409, f"refused {key}")
        for first in (True, False):
            grant, sent = begin(port, origin, dict(start, options=["--device", "phone"], inspect=False), data)
            check(sent == first and "token" in grant, "upload once, then reuse the build")
            s = open_session(port, grant, origin)
            try:
                pid = s.stats.get("pid", 0)
                if not pid or not s.frames:
                    raise AssertionError(f"no running instance: {s.texts[-5:]}")
                info = session_info(s)
                check(info["engine"] == "art" and info["shell"] == "off" and not info["inspectAllowed"]
                      and "keep" not in info and not info["rec"] and "engine=art" in control(pid, "stats"),
                      "ART instance streamed frames with the advertised limits")
                check("beamtest" not in control(pid, "nodes"), "fresh data")
                if first:
                    s.ws.send("type beamtest")
                    check(until(lambda: "beamtest" in control(pid, "nodes"), 5), "tab input reaches the guest")
                    s.ws.send("keep on")
                    s.ws.send("detach")
                    check(s.pump(5, until=lambda: "k off" in s.texts and any(t.startswith('d {"error"') for t in s.texts)),
                          "cannot save or detach")
                    bad = os.path.join(STATE, "beam", "probe.png")
                    good = os.path.join(STATE, "tmp", str(pid), "probe.png")
                    check(control(pid, "shot " + bad).startswith("error") and not os.path.exists(bad),
                          "guest cannot write into the agent's state")
                    control(pid, "shot " + good)
                    check(os.path.isfile(good), "guest can write its own scratch")
            finally:
                check(close_session(s), "closing the tab ends its process")
        check(not glob.glob(os.path.join(STATE, "cache/data/*/*")) and not saved_ids(apksim), "no slots or saves")
    finally:
        stop(p)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("apk")
    ap.add_argument("--apksim", default=os.path.join(os.path.dirname(HERE), "apksim"))
    ap.add_argument("--server-port", type=int, default=47480)
    ap.add_argument("--agent-port", type=int, default=47481)
    ap.add_argument("--only", choices=["art", "sandbox", "adb", "forward", "loopback", "allow", "crash", "rejoin", "attach", "env"], help="run only this part")
    a = ap.parse_args()
    sp, gp, apksim = a.server_port, a.agent_port, a.apksim
    if a.only == "art":
        try:
            art_checks(apksim, a.apk)
        finally:
            shutil.rmtree(STATE, ignore_errors=True)
        if sc.FAILED:
            sys.exit(f"{len(sc.FAILED)} check(s) failed")
        print("beam check passed (art)")
        return
    if a.only == "allow":
        allow_checks(apksim)
        if sc.FAILED:
            print(f"{len(sc.FAILED)} check(s) failed")
            sys.exit(1)
        print("beam check passed (allow)")
        return
    if a.only == "sandbox":
        sandbox_checks(apksim, a.apk)
        program_and_link_checks(apksim, a.apk, gp)
        shutil.rmtree(STATE, ignore_errors=True)
        if sc.FAILED:
            print(f"{len(sc.FAILED)} check(s) failed")
            sys.exit(1)
        print("beam check passed (sandbox)")
        return
    if a.only == "loopback":
        loopback_checks(apksim, a.apk)
        if sc.FAILED:
            print(f"{len(sc.FAILED)} check(s) failed")
            sys.exit(1)
        print("beam check passed (loopback)")
        return
    if a.only == "env":
        env_checks(apksim, a.apk)
        if sc.FAILED:
            print(f"{len(sc.FAILED)} check(s) failed")
            sys.exit(1)
        print("beam check passed (env)")
        return
    with open(a.apk, "rb") as f:
        apk = f.read()
    sha, size = hashlib.sha256(apk).hexdigest(), len(apk)
    with zipfile.ZipFile(a.apk) as z:
        if a.only != "forward" and not any(b"SlotStateActivity" in z.read(n) for n in z.namelist() if n.endswith(".dex")):
            sys.exit(f"{a.apk} has no SlotStateActivity: build the test app from this checkout "
                     "(testapks/composeapp: ./gradlew :app:assembleDebug)")
    if a.only == "forward":
        forward_checks(apksim, a.apk, sha, size)
        if sc.FAILED:
            print(f"{len(sc.FAILED)} check(s) failed")
            sys.exit(1)
        print("beam check passed (forward)")
        return
    if a.only == "crash":
        crash_checks(apksim, a.apk, sha, size)
        if sc.FAILED:
            print(f"{len(sc.FAILED)} check(s) failed")
            sys.exit(1)
        print("beam check passed (crash)")
        return
    if a.only == "rejoin":
        rejoin_checks(apksim, a.apk, sha, size)
        if sc.FAILED:
            print(f"{len(sc.FAILED)} check(s) failed")
            sys.exit(1)
        print("beam check passed (rejoin)")
        return
    if a.only == "attach":
        attach_checks(apksim, a.apk, sha, size)
        if sc.FAILED:
            print(f"{len(sc.FAILED)} check(s) failed")
            sys.exit(1)
        print("beam check passed (attach)")
        return
    if a.only == "adb":
        adb_checks(apksim, a.apk, sha, size)
        if sc.FAILED:
            print(f"{len(sc.FAILED)} check(s) failed")
            sys.exit(1)
        print("beam check passed (adb)")
        return
    # An agent refuses anything but loopback.
    r = subprocess.run([apksim, "beam", "--bind", "0.0.0.0"], capture_output=True, text=True, timeout=30, env=ENV)
    check(r.returncode == 2, "apksim beam refuses --bind (loopback only)")

    sandbox_checks(apksim, a.apk)
    program_and_link_checks(apksim, a.apk, gp)
    download_checks(apksim, a.apk, sha, size)
    source_checks(apksim, a.apk, sha, size)
    warm_checks(apksim, a.apk, sha, size)
    data_checks(apksim, a.apk, sha, size)
    adb_checks(apksim, a.apk, sha, size)
    crash_checks(apksim, a.apk, sha, size)
    loopback_checks(apksim, a.apk)
    env_checks(apksim, a.apk)
    forward_checks(apksim, a.apk, sha, size)
    attach_checks(apksim, a.apk, sha, size)
    r = beam(apksim, "status")
    check(r.returncode == 0 and "agent: not running" in r.stdout, f"status: no agent yet ({r.stdout.splitlines()[:1]})")
    server = subprocess.Popen([apksim, "serve", "--port", str(sp), "--allow-beam", "--beam-port", str(gp), "--apps", a.apk],
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=ENV)
    g = None
    try:
        if not wait_up(sp, "/api/health"):
            sys.exit("the server did not come up")
        st, _, body = req(sp, "GET", "/api/apps")
        app = json.loads(body)[0]["id"]

        # ---- the server's side
        st, _, body = req(sp, "GET", "/api/beam")
        check(st == 200 and json.loads(body).get("port") == gp, f"server: /api/beam names the agent's port ({body[:60]!r})")
        # Getting apksim is offered only with --offer-install (scripts/beam-onboard-check.py checks the page's side).
        check(st == 200 and json.loads(body).get("offerInstall") is False, "server: /api/beam offers no install without --offer-install")
        st, _, body = req(sp, "GET", f"/api/apps/{app}/beam")
        info = json.loads(body) if st == 200 else {}
        check(info.get("sha256") == sha and info.get("size") == size, "server: an app's SHA-256 and size")
        st, h, body = req(sp, "GET", f"/api/apps/{app}/apk")
        check(st == 200 and hashlib.sha256(body).hexdigest() == sha, "server: the APK's bytes")
        st, h, _ = req(sp, "GET", "/")
        check(f"http://127.0.0.1:{gp}" in h.get("content-security-policy", ""), "server: the page's CSP lets it reach the agent")
        st, _, _ = req(sp, "GET", "/api/apps/nosuchapp/apk")
        check(st == 404, "server: no bytes for an app it does not have")

        # ---- an agent whose prompt says no (APKSIM_BEAM_CONSENT=deny)
        g = agent(apksim, gp, "deny")
        st, h, body = req(gp, "GET", "/beam/hello", A)
        hello = json.loads(body)
        check(st == 200 and hello.get("protocol") == 3 and hello.get("trusted") is False, f"agent: hello ({body!r})")
        check(h.get("access-control-allow-origin") == A, "agent: any page may read its hello")
        st, h, _ = req(gp, "OPTIONS", "/beam/start", A, headers={"Access-Control-Request-Method": "POST",
                                                                  "Access-Control-Request-Private-Network": "true"})
        check(st == 204 and h.get("access-control-allow-private-network") == "true", "agent: answers preflights")
        start = {"sha256": sha, "name": "beam-check.apk", "size": size, "options": []}
        st, _, _ = req(gp, "POST", "/beam/start", None, start)
        check(st == 403, "agent: a request without a page's Origin is refused")
        st, _, _ = req(gp, "GET", "/beam/hello", A, host="evil.example")
        check(st == 403, "agent: a request for another Host is refused (DNS rebinding)")
        st, _, body = req(gp, "POST", "/beam/start", A, start)
        check(st == 403, f"agent: a site its owner did not allow is refused ({body[:60]!r})")
        st, _, _ = req(gp, "POST", "/beam/start", A, dict(start, options=["--jvm", "-Xmx1g"]))
        check(st in (400, 403), "agent: launch options outside serve's list are refused")

        r = trust(apksim, "allow", A)
        check(r.returncode == 0, "trust allow " + A)
        st, _, body = req(gp, "GET", "/beam/hello", A)
        check(json.loads(body).get("trusted") is True, "agent: hello says the allowed site is trusted")
        check(hello.get("minProtocol") == 1, f"agent: hello says the range of protocols it speaks (1-{hello.get('protocol')})")
        check(isinstance(hello.get("apksim"), str) and "--broadcast" in hello.get("options", []) and "--sysfs" in hello.get("options", []) and "--skin" in hello.get("options", [])
              and "--jvm" not in hello.get("options", []), f"agent: hello lists the launch options it accepts ({hello.get('options')})")
        # `apksim beam stop` (issue 309): the agent ends by itself (a local tool only: a page's POST is refused).
        st, _, _ = req(gp, "POST", "/beam/stop", A, {})
        check(st != 200, f"agent: a page cannot stop it ({st})")
        out = beam(apksim, "stop")
        check(out.returncode == 0 and "stopping" in out.stdout and until(lambda: g.poll() is not None, 5),
              f"agent: apksim beam stop ends it ({out.stdout.strip()!r} {out.stderr.strip()[-200:]!r})")
        g = agent(apksim, gp, "deny")

        # Versions (docs/beam.md, "Versions"): a page names the protocol it uses; one the agent does not speak is
        # refused with which side to update.
        st, _, body = req(gp, "POST", "/beam/start", A, dict(start, protocol=99))
        check(st == 409 and b"brew upgrade apksim" in body, f"agent: a newer page's protocol: update this Mac's apksim ({body[:90]!r})")
        st, _, body = req(gp, "POST", "/beam/start", A, dict(start, protocol=0))
        check(st == 409 and b"older" in body, f"agent: an older page's protocol: the site's apksim is older ({body[:90]!r})")

        # An upload whose bytes are not what the page named.
        fake = hashlib.sha256(b"not this apk").hexdigest()
        st, _, body = req(gp, "POST", "/beam/start", A, dict(start, sha256=fake))
        grant = json.loads(body) if st == 200 else {}
        check(grant.get("need") == "upload", "agent: an APK it does not have is asked for")
        st, _, body = req(gp, "POST", f"/beam/upload?upload={grant.get('upload')}", A, apk)
        check(st == 400 and b"SHA-256" in body, f"agent: an APK whose hash is not the one named is refused ({body[:70]!r})")

        # The real one: sent once (unless an earlier run left it), then found by its hash.
        st, _, body = req(gp, "POST", "/beam/start", A, start)
        grant = json.loads(body) if st == 200 else {}
        if grant.get("need") == "upload":
            up = grant["upload"]
            st, _, _ = req(gp, "POST", f"/beam/upload?upload={up}", B, apk)
            check(st == 403, "agent: an upload grant does not work for another site")
            # The grant was used up by that refusal too: a page starts again.
            st, _, body = req(gp, "POST", "/beam/start", A, start)
            up = json.loads(body)["upload"]
            st, _, body = req(gp, "POST", f"/beam/upload?upload={up}", A, apk)
            check(st == 200 and "token" in json.loads(body), "agent: the APK is taken once its hash matches")
            st, _, _ = req(gp, "POST", f"/beam/upload?upload={up}", A, apk)
            check(st == 403, "agent: an upload grant is used once")
        st, _, body = req(gp, "POST", "/beam/start", A, start)
        grant = json.loads(body) if st == 200 else {}
        check("token" in grant and "need" not in grant, "agent: a build it has is not sent again")

        # Session grants: one origin, one app, one use.
        o = {"Origin": B}
        w = WS(f"http://127.0.0.1:{gp}", f"/ws?app={grant.get('app')}&token={grant.get('token')}", o)
        check(w.status == 403, "agent: a session grant does not work for another site")
        st, _, body = req(gp, "POST", "/beam/start", A, start)
        grant = json.loads(body)
        w = WS(f"http://127.0.0.1:{gp}", f"/ws?app={grant['app']}", {"Origin": A})
        check(w.status == 403, "agent: a session needs its grant")
        w = WS(f"http://127.0.0.1:{gp}", f"/ws?app={grant['app']}&token={grant['token']}&protocol=99", {"Origin": A})
        check(w.status == 409, "agent: a session in a protocol it does not speak is refused")
        w = WS(f"http://127.0.0.1:{gp}", f"/ws?app={grant['app']}&token={grant['token']}&protocol=1", {"Origin": A})
        check(w.status == 101, "agent: the session opens with its grant (in protocol 1; that refusal left the grant usable)")
        s = sc.Session.__new__(sc.Session)
        s.ws, s.frames, s.codec, s.acking, s.offset, s.best_rtt = w, [], "jpeg", True, 0.0, float("inf")
        s.texts, s.stats, s.ack_delay, s.acks = [], {}, 0, []
        t0 = time.time()
        s.pump(120, until=lambda: len(s.frames) > 0)
        check(len(s.frames) > 0, f"agent: frames arrive ({time.time() - t0:.2f} s to the first)")
        # A build with a 4 KB-aligned library macOS cannot map as it is (the test app's libpagefixturenorelro.so) is
        # launched with --move-shared-data by the agent itself (issue 171); one without is not.
        with zipfile.ZipFile(a.apk) as z:
            conflict = "lib/arm64-v8a/libpagefixturenorelro.so" in z.namelist()
        said = "launching with --move-shared-data" in open(g.logfile).read()
        check(said == conflict, "agent: --move-shared-data added for a build with a 4 KB-aligned library"
              if conflict else "agent: no --move-shared-data for a build without a 4 KB-aligned library")
        s.pump(1.5)
        after = s.after(["touch down 733 1533", "touch up 733 1533"], 2)
        check(len(after) > 0, "agent: a tap changes the screen")
        s.pump(3, until=lambda: s.stats.get("pid", 0) > 0)
        pid = s.stats.get("pid", 0)
        live_sandbox_checks(pid)
        r = beam(apksim, "status")
        check(r.returncode == 0 and f"running on 127.0.0.1:{gp}, 1 of" in r.stdout and "beam-check.apk" in r.stdout and A in r.stdout,
              "status: the agent's session, its app and site " + repr(r.stdout.splitlines()[:2]))
        check(req(gp, "GET", "/beam/status", A)[0] != 200, "status: a page cannot read it")
        w2 = WS(f"http://127.0.0.1:{gp}", f"/ws?app={grant['app']}&token={grant['token']}", {"Origin": A})
        check(w2.status == 403, "agent: a session grant is used once")
        w.s.close()
        gone = False
        for _ in range(100):
            try:
                os.kill(pid, 0)
            except OSError:
                gone = True
                break
            time.sleep(0.2)
        check(pid > 0 and gone, f"agent: the instance (pid {pid}) ends with its tab")

        # Issue 418: the session's log, for the page that started it (its origin and the key its socket sent), still
        # there once the session has ended.
        fkey = next((t[2:] for t in s.texts if t.startswith("f ")), "")
        sid = session_info(s).get("id", "")
        check(len(fkey) >= 32 and len(sid) == 12, f"log: the tab got its session id and key ({sid!r})")
        until(lambda: b"[serve] session ended" in req(gp, "GET", f"/beam/sessions/{sid}/log?key={fkey}", A)[2], 10)
        st, h, body = req(gp, "GET", f"/beam/sessions/{sid}/log?key={fkey}", A)
        check(st == 200 and h.get("content-type", "").startswith("text/plain") and b"[serve] session ended" in body
              and h.get("access-control-allow-origin") == A, f"log: the page reads its ended session's log ({st})")
        check(req(gp, "GET", f"/beam/sessions/{sid}/log?key={fkey}", B)[0] == 404, "log: another site cannot read it")
        check(req(gp, "GET", f"/beam/sessions/{sid}/log?key=wrong", A)[0] == 404, "log: nor without the session's key")
        check(req(gp, "GET", f"/beam/sessions/{'0' * 12}/log?key={fkey}", A)[0] == 404, "log: an unknown session is a 404")
        check(req(gp, "GET", f"/beam/sessions/{sid}/log?key={fkey}")[0] == 403, "log: a request without a page's Origin is refused")

        trust(apksim, "revoke", A)
        st, _, _ = req(gp, "POST", "/beam/start", A, start)
        check(st == 403, "agent: a revoked site is refused again")
        stop(g)

        # ---- an agent whose prompt says "Always Allow" (APKSIM_BEAM_CONSENT=allow)
        g = agent(apksim, gp, "allow")
        st, _, body = req(gp, "POST", "/beam/start", B, start)
        check(st == 200, "agent: the prompt's Always Allow lets a site in")
        check(B in trust(apksim, "list").stdout, "agent: and keeps it (trust list)")
        trust(apksim, "deny", A)
        st, _, _ = req(gp, "POST", "/beam/start", A, start)
        check(st == 403, "agent: a site saved as refused is not asked again")

        # ---- what the Mac keeps (phase 1c)
        r = subprocess.run([apksim, "beam", "--port", str(gp + 2)], capture_output=True, text=True, env=ENV, timeout=30)
        check(r.returncode == 2 and "already runs" in r.stderr, "keep: one agent per state folder")
        r = beam(apksim, "sweep")
        check("sweeps by itself" in r.stdout, "keep: sweep leaves a running agent's builds alone")
        stop(g)
        r = beam(apksim, "config", "keep-days", "0")
        check(r.returncode == 0 and "keep-days 0" in r.stdout, f"keep: config keep-days 0 ({r.stdout.strip()!r})")
        g = agent(apksim, gp, "allow")
        check("keep-days 0" in open(g.logfile).read(), "keep: the agent reads the config at its start")
        g1, _ = begin(gp, B, start, apk)
        s1 = open_session(gp, g1, B)
        check(len(s1.frames) > 0 and session_info(s1).get("keep") is False, f"keep: a session runs, not kept by default ({session_info(s1)})")
        i1 = session_info(s1)
        check(i1.get("rec") is True and i1.get("recChannels") == "input" and i1.get("inspect") is False,
              f"report: a session says its recorder is on with the owner's channels, and the inspector off ({i1})")
        g2, sent = begin(gp, B, start, apk)
        check(not sent and "token" in g2, "keep: a second session finds the running one's build by its hash")
        s2 = open_session(gp, g2, B)
        check(len(s2.frames) > 0, "keep: the second session runs")
        check(close_session(s2), "keep: the second session ends")
        time.sleep(2)  # its end's sweep, with keep-days 0
        check(os.path.exists(build_file(sha)), "keep: the build stays while a session of it runs")
        check(build_classes(sha), "keep: a session's translated classes go into its build's cache when it ends")
        check(not glob.glob(os.path.join(STATE, "cache", sha + ".apk-*")) and not glob.glob(os.path.join(STATE, "cache", "classes", "*", "*.pack")),
              "keep: a beamed instance wrote nothing into the caches other launches share")
        check(close_session(s1), "keep: the first session ends")
        check(until(lambda: not os.path.exists(build_file(sha)) and not cache_entries(sha), 15),
              "keep: with keep-days 0 the build and its cache entry go once its last session ends")
        check(not slots("beam-") or all(not os.listdir(d) or os.listdir(d) == [".lock"] for d in slots("beam-")),
              "keep: the sessions' data slots are erased")
        stop(g)

        # Issue 311: the network inspector is the owner's to turn on; the recorder's channels are the owner's too.
        r = beam(apksim, "config", "inspect-network", "on", "rec", "input,logcat")
        check(r.returncode == 0 and "inspect-network on" in r.stdout and "rec input,logcat" in r.stdout, f"inspect: config inspect-network on ({r.stdout.strip()!r})")
        g = agent(apksim, gp, "allow")
        gi, _ = begin(gp, B, start, apk)
        si = open_session(gp, gi, B)
        ii = session_info(si)
        check(ii.get("inspect") is True and ii.get("rec") is True and ii.get("recChannels") == "input,logcat",
              f"inspect: with it on the session says so, and the owner's recorder channels ({ii})")
        si.ws.send("tap 411 800")
        si.pump(5, until=lambda: any(t.startswith("n ") for t in si.texts))
        check(not any(t.startswith("r refused: inspect") for t in si.texts), "inspect: no refusal")
        si.ws.send("inspect rule list")
        si.pump(5, until=lambda: any(t.startswith("n r ") for t in si.texts))
        check(any(t.startswith("n r rule ") for t in si.texts), f"inspect: the tab's inspect rule list is answered ({[t[:60] for t in si.texts if t.startswith('n ')]})")
        check(close_session(si), "inspect: that session ends")
        # Issue 389: `on` is the default, not a rule: a start that says "inspect": false runs without the inspector.
        hello = json.loads(req(gp, "GET", "/beam/hello", B)[2])
        check(hello.get("inspect") == "on" and hello.get("inspectOptOut") is True, f"inspect: /beam/hello says a start may decline it ({hello.get('inspectOptOut')})")
        gi, _ = begin(gp, B, dict(start, inspect=False), apk)
        si = open_session(gp, gi, B)
        ii = session_info(si)
        check(ii.get("inspect") is False and ii.get("inspectAllowed") is True, f"inspect: on, a start that declines runs without it ({ii})")
        si.ws.send("inspect rule list")
        si.pump(5, until=lambda: any(t.startswith("n r ") or t.startswith("r refused") for t in si.texts))
        check(any(t.startswith("r refused: inspect") for t in si.texts) and not any(t.startswith("n r rule ") for t in si.texts),
              "inspect: and its inspect commands are refused")
        check(close_session(si), "inspect: that session ends too")
        stop(g)
        r = beam(apksim, "config", "inspect-network", "off", "rec", "input")
        check("inspect-network off" in r.stdout, "inspect: and off again")

        # Issue 371: `optional`: only a start that asks (`"inspect": true`) runs the inspector; off refuses the ask.
        g = agent(apksim, gp, "allow")
        hello = json.loads(req(gp, "GET", "/beam/hello", B)[2])
        check(hello.get("inspect") == "off", f"inspect: /beam/hello names the owner's setting ({hello.get('inspect')})")
        st, _, body = req(gp, "POST", "/beam/start", B, dict(start, inspect=True))
        check(st == 409 and b"inspect" in body, f"inspect: with it off a start that asks is refused ({st})")
        stop(g)
        r = beam(apksim, "config", "inspect-network", "optional")
        check("inspect-network optional" in r.stdout, f"inspect: config inspect-network optional ({r.stdout.strip()!r})")
        g = agent(apksim, gp, "allow")
        hello = json.loads(req(gp, "GET", "/beam/hello", B)[2])
        check(hello.get("inspect") == "optional", f"inspect: /beam/hello says it may be asked for ({hello.get('inspect')})")
        st, _, _ = req(gp, "POST", "/beam/start", B, dict(start, inspect="yes"))
        check(st == 400, f"inspect: a start's inspect takes true or false ({st})")
        for ask in (False, True):
            gi, _ = begin(gp, B, dict(start, inspect=True) if ask else start, apk)
            si = open_session(gp, gi, B)
            ii = session_info(si)
            check(ii.get("inspect") is ask and ii.get("inspectAllowed") is True,
                  f"inspect: optional, a start that {'asks' if ask else 'does not ask'} has it {'on' if ask else 'off'}, and the page is told it is allowed ({ii})")
            si.ws.send("inspect rule list")
            si.pump(5, until=lambda: any(t.startswith("n r ") or t.startswith("r refused") for t in si.texts))
            check(any(t.startswith("n r rule ") for t in si.texts) is ask and any(t.startswith("r refused: inspect") for t in si.texts) is not ask,
                  "inspect: and its inspect commands are answered or refused to match")
            check(close_session(si), "inspect: that session ends")
        until(lambda: not os.path.exists(build_file(sha)), 15)  # its end's sweep (keep-days 0), before the agent stops: the next check wants the build gone
        stop(g)
        r = beam(apksim, "config", "inspect-network", "off")
        check("inspect-network off" in r.stdout, "inspect: and off again after optional")
        g = agent(apksim, gp, "allow", "--keep-days", "1")
        g3, sent = begin(gp, B, start, apk)
        check(sent and "token" in g3, "keep: a deleted build is asked for again")
        s3 = open_session(gp, g3, B)
        check(close_session(s3), "keep: a session with keep-days 1 ends")
        time.sleep(2)
        check(os.path.exists(build_file(sha)), "keep: with a nonzero hold the build stays after its session")
        g4, sent = begin(gp, B, start, apk)
        check(not sent and "token" in g4, "keep: and a session within the hold finds it by its hash")
        # By now the agent's beam standby is up (it starts one a second after each first frame): a warm launch, in the
        # beam sandbox, whose standby could bind its socket there.
        time.sleep(4)
        s4 = open_session(gp, g4, B)
        log4 = os.path.join(STATE, "beam", "logs", session_info(s4).get("id", "") + ".log")
        check(len(s4.frames) > 0 and os.path.exists(log4) and "[apksim] handoff" in open(log4).read(),
              "keep: a beamed session is a warm launch (the agent's standby, in the beam sandbox)")
        # A JVM crash: its report is written in its scratch (the only place it may write) and summarised for the tab.
        s4.pump(3, until=lambda: s4.stats.get("pid", 0) > 0)
        os.kill(int(s4.stats["pid"]), signal.SIGSEGV)
        try:
            s4.pump(20, until=lambda: any(t.startswith("x ") for t in s4.texts))
        except (EOFError, OSError):
            pass
        ended = [t for t in s4.texts if t.startswith("x ")]
        check(ended and "SIGSEGV" in ended[0], f"keep: a beamed JVM's crash report reaches the tab ({ended[:1]})")
        ej = [json.loads(t[2:]) for t in s4.texts if t.startswith("e {")]
        ei = [n for n, t in enumerate(s4.texts) if t.startswith(("e {", "x "))]
        check(len(ej) == 1 and bool(ended) and ej[0].get("reason") == "crash" and ej[0].get("text") == ended[0][2:]
              and len(ei) == 2 and s4.texts[ei[0]].startswith("e {"),
              f"keep: and the structured end message says it crashed, before the plain one ({ej[:1]})")
        stop(g)

        # Issue 334: detach. The session outlives its tab, owned by apksim's window, and is kept when it ends.
        g = agent(apksim, gp, "allow")
        gd, _ = begin(gp, B, start, apk)
        sd = open_session(gp, gd, B)
        dpid = sd.stats.get("pid", 0)
        sd.ws.send("detach")
        sd.pump(10, until=lambda: any(t.startswith('d {"detached"') or t.startswith('d {"error"') for t in sd.texts))
        dm = [t for t in sd.texts if t.startswith('d {"detached"') or t.startswith('d {"error"')]
        dj = json.loads(dm[0][2:]) if dm else {}
        check(dj.get("detached") and "error" not in dj, f"detach: answered with the session's id ({dm[:1]})")
        check("k on" in sd.texts, "detach: and kept, as keep on")
        st, _, body = req(gp, "GET", "/beam/status")
        stj = json.loads(body) if st == 200 else {}
        check(any(x.get("detached") for x in stj.get("sessions", [])), f"detach: /beam/status marks it detached ({body[:200]})")
        check(any(t.startswith("r refused") for t in sd.texts) is False, "detach: never refused or passed to the instance")
        sd.ws.send("keep off")
        sd.pump(2, until=lambda: sd.texts.count("k on") > 1)
        check(sd.texts.count("k on") > 1, "detach: a detached session stays kept (keep off answers k on)")
        sd.ws.s.close()
        time.sleep(4)
        check(alive(dpid), "detach: the app runs on after its tab's socket closed")
        check(control(dpid, "ping").strip() == "pong", f"detach: and answers its control port ({control(dpid, 'ping').strip()!r})")
        check(control(dpid, "window").strip().startswith("visible"), f"detach: its window is shown ({control(dpid, 'window').strip()!r})")
        closed = control(dpid, "window close").strip()
        check(until(lambda: not alive(dpid), 20), f"detach: closing the window ends it, with no viewer left ({closed!r})")
        check(until(lambda: len(saved_ids(apksim)) == 1, 10), "detach: and is listed by apksim beam saved")
        for i in saved_ids(apksim):
            beam(apksim, "forget", i)
        stop(g)

        # A saved session: "keep on" from the tab, with keep-days 0 (from the config) for its build.
        g = agent(apksim, gp, "allow")
        slot_start = dict(start, options=["--activity", "SlotStateActivity"], label="env=test")
        g5, _ = begin(gp, B, slot_start, apk)
        s5 = open_session(gp, g5, B)
        s5.ws.send("keep on")
        s5.pump(3, until=lambda: "k on" in s5.texts)
        check("k on" in s5.texts, "keep: the tab's keep on is answered")
        s5.pump(2)
        s5.pump(3, until=lambda: s5.stats.get("pid", 0) > 0)
        after, where = tap_write(s5, slot_nodes(s5.stats.get("pid", 0)))
        check(len(after) > 0, f"keep: Write on the slot screen changes it ({where})")
        s5.ws.send("appearance dark")  # a setting changed in the tab: the record keeps what the session ended with
        s5.pump(1.5)
        check(close_session(s5), "keep: the kept session ends")
        check(until(lambda: len(saved_ids(apksim)) == 1, 10), "keep: apksim beam saved lists it")
        ids = saved_ids(apksim)
        sid = ids[0] if ids else "none"
        check(os.path.isdir(os.path.join(STATE, "cache", "data", PKG, f"k{sid}-0")), f"keep: its slot is renamed to k{sid}-0")
        rec = json.load(open(os.path.join(STATE, "beam", "saved", sid + ".json"))) if ids else {}
        check(rec.get("label") == "env=test", f"keep: the record has the start's label ({rec.get('label')!r})")
        check(rec.get("appearance") == "dark", f"keep: the record has the appearance the tab last set ({rec.get('appearance')})")
        time.sleep(2)
        check(os.path.exists(build_file(sha)), "keep: a saved session's build survives the sweep (keep-days 0)")
        stop(g)
        g = None
        r = beam(apksim, "sweep")
        check(r.returncode == 0 and os.path.exists(build_file(sha)), "keep: and apksim beam sweep keeps it too")
        check(len(rec.get("signers", [])) == 1, f"keep: the record says who signed its build ({rec.get('signers')})")
        saved_tab_checks(apksim, gp, apk, a.apk, sha, size, sid, slot_start)

        # run: the saved session in a headless local launch, with what it left.
        cp = gp + 3
        rp = subprocess.Popen([apksim, "beam", "run", sid, "--headless", "--control", str(cp)], env=ENV,
                              stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        drive = os.path.join(HERE, "drive.py")
        nodes = ""
        for _ in range(60):
            r = subprocess.run([sys.executable, drive, str(cp), "wait 1500", "nodes"], capture_output=True, text=True, timeout=60)
            if "at app start" in r.stdout:
                nodes = r.stdout
                break
            time.sleep(1)
        subprocess.run([sys.executable, drive, str(cp), "quit"], capture_output=True, text=True, timeout=30)
        try:
            code = rp.wait(30)
        except subprocess.TimeoutExpired:
            rp.kill()
            code = -1
        check("at app start: setting=written" in nodes and "sdcard=written" in nodes,
              f"keep: run reopens it with the data it left ({[x for x in nodes.split(';') if 'app start' in x][:1]})")
        check(code == 0, f"keep: run ends with the instance's exit code ({code})")
        err = rp.stderr.read() if code != -1 else ""
        check(("launching with --move-shared-data" in err) == conflict,
              "keep: run adds --move-shared-data as the tab's session did" if conflict else "keep: run adds no --move-shared-data")

        r = beam(apksim, "forget", sid)
        check(r.returncode == 0 and not slots(f"k{sid}") and saved_ids(apksim) == [], "keep: forget erases its data")
        r = beam(apksim, "sweep")
        check(not os.path.exists(build_file(sha)) and not cache_entries(sha), "keep: and its build goes at the next sweep (keep-days 0)")

        # save-sessions on: every session kept.
        beam(apksim, "config", "save-sessions", "on")
        g = agent(apksim, gp, "allow")
        g6, _ = begin(gp, B, start, apk)
        s6 = open_session(gp, g6, B)
        check(session_info(s6).get("keep") is True, "keep: with save-sessions on the tab is told it is kept")
        check(close_session(s6), "keep: that session ends")
        check(until(lambda: len(saved_ids(apksim)) == 1, 10), "keep: and is saved without asking")
        # Issue 382: deleting saved sessions from a page, and `forget --all`.
        sid7 = saved_ids(apksim)[0] if saved_ids(apksim) else "none"
        stop(g)
        trust(apksim, "revoke", B)  # untrusted: the owner is asked, and this one says no
        g = agent(apksim, gp, "deny")
        st, _, body = req(gp, "DELETE", "/beam/saved", B)
        check(st == 403 and saved_ids(apksim) == [sid7], f"delete: the owner refusing keeps it ({st}, {body[:80]!r})")
        stop(g)
        g = agent(apksim, gp, "allow")
        # A is set to never here (an earlier check): refused outright, and it could not name this one anyway.
        st, _, body = req(gp, "DELETE", "/beam/saved", A)
        check(st == 403 and saved_ids(apksim) == [sid7], f"delete: a site the owner refused cannot ({st}, {body[:80]!r})")
        trust(apksim, "allow", A)
        st, _, body = req(gp, "DELETE", "/beam/saved", A)
        check(st == 200 and json.loads(body) == {"erased": [], "skipped": []} and saved_ids(apksim) == [sid7],
              f"delete: another site's DELETE erases nothing of this one's ({st}, {body[:80]!r})")
        st, _, body = req(gp, "DELETE", f"/beam/saved/{sid7}", A)
        check(st == 404 and saved_ids(apksim) == [sid7], f"delete: nor can it name one ({st})")
        trust(apksim, "revoke", A)
        check(req(gp, "DELETE", "/beam/saved/zz", B)[0] == 404, "delete: an id that is not one is 404")
        st, h, _ = req(gp, "OPTIONS", "/beam/saved", B)
        check(st == 204 and "DELETE" in h.get("access-control-allow-methods", ""), f"delete: the preflight allows DELETE ({st})")
        st, _, body = req(gp, "DELETE", f"/beam/saved/{sid7}", B)
        check(st == 200 and json.loads(body).get("erased") == [sid7] and saved_ids(apksim) == [] and not slots(f"k{sid7}"),
              f"delete: its own site erases one by id, slot and all ({st}, {body[:80]!r})")
        g7, _ = begin(gp, B, start, apk)
        s7 = open_session(gp, g7, B)
        check(close_session(s7), "delete: another kept session ends")
        check(until(lambda: len(saved_ids(apksim)) == 1, 10), "delete: and is saved")
        st, _, body = req(gp, "DELETE", "/beam/saved", B)
        check(st == 200 and len(json.loads(body).get("erased", [])) == 1 and saved_ids(apksim) == [],
              f"delete: DELETE /beam/saved erases all of the site's ({st}, {body[:80]!r})")
        g8, _ = begin(gp, B, start, apk)
        s8 = open_session(gp, g8, B)
        check(close_session(s8), "forget --all: a kept session ends")
        check(until(lambda: len(saved_ids(apksim)) == 1, 10), "forget --all: and is saved")
        stop(g)
        g = None
        r = beam(apksim, "forget", "--all", "--site", A)
        check(r.returncode == 0 and "0 erased" in r.stdout and len(saved_ids(apksim)) == 1, f"forget --all --site: another site's leaves it ({r.stdout.strip()!r})")
        r = beam(apksim, "forget", "--all", "--app", "zzz-no-such-app")
        check(r.returncode == 0 and "0 erased" in r.stdout and len(saved_ids(apksim)) == 1, f"forget --all --app: another app's leaves it ({r.stdout.strip()!r})")
        r = beam(apksim, "forget", "--all", "--site", B)
        check(r.returncode == 0 and "1 erased" in r.stdout and saved_ids(apksim) == [], f"forget --all --site: this site's goes ({r.stdout.strip()!r})")
        check(beam(apksim, "forget", "--all", "--bogus").returncode == 2, "forget --all: an unknown option is usage")
        g = agent(apksim, gp, "allow")

        # ---- the tab relay (docs/beam.md "The tab relay", issue 276)
        stop(g)
        g = agent(apksim, gp, "allow")
        st, _, body = req(gp, "GET", "/beam/hello", B)
        check(json.loads(body).get("relay") is True, "relay: hello says this agent has it")
        st, _, body = req(gp, "POST", "/beam/start", B, dict(start, protocol=2, relay=True))
        check(st == 409 and b"protocol 3" in body, f"relay: a start in protocol 2 cannot ask for it ({st} {body[:60]!r})")
        st, _, body = req(gp, "POST", "/beam/start", B, dict(start, protocol=3, relay="yes"))
        check(st == 400, "relay: it takes true or false")
        st, _, body = req(gp, "POST", "/beam/start", B, dict(start, protocol=3, options=["--tab-relay"]))
        check(st in (400, 403), "relay: a page cannot name the launch flag itself")
        # Without it the host stays unresolved: the Relay button's request fails in the app, nothing reaches the tab.
        gr, _ = begin(gp, B, dict(start, protocol=3), apk)
        sr = open_session(gp, gr, B)
        pid = sr.stats.get("pid", 0)
        control(pid, "open apksim://network")
        time.sleep(2)
        control(pid, "tap-text Relay URL")
        sr.pump(4)
        nd = ""
        for _ in range(20):
            nd = control(pid, "nodes")
            if "relay urlconnection: UnknownHostException" in nd or "relay urlconnection: ConnectException" in nd:
                break
            time.sleep(0.5)
        check(not any(t.startswith("y ") for t in sr.texts)
              and ("relay urlconnection: UnknownHostException" in nd or "relay urlconnection: ConnectException" in nd),
              "relay: not asked for, the app's request fails and the tab hears nothing")
        close_session(sr)
        # Asked for: the tab gets `y` messages and answers them.
        gr, _ = begin(gp, B, dict(start, protocol=3, relay=True), apk)
        sr = open_session(gp, gr, B)
        pid = sr.stats.get("pid", 0)
        control(pid, "open apksim://network")
        time.sleep(2)
        seen = []

        def serve_tab(until_n, delay=0.0):
            """Answers the app's requests as the tab does, until it has answered until_n."""
            end = time.time() + 30
            while len(seen) < until_n and time.time() < end:
                sr.pump(0.3)
                for t in list(sr.texts):
                    if t.startswith("y ") and t not in seen:
                        seen.append(t)
                        _, i, rest = t.split(" ", 2)
                        r = json.loads(rest)
                        body = json.dumps({"path": r["path"], "method": r["method"],
                                           "got": base64.b64decode(r["body"]).decode(),
                                           "from": r["headers"].get("X-From")}).encode()
                        time.sleep(delay)
                        sr.ws.send("y %s %s" % (i, json.dumps({"status": 200, "headers": {"X-Relay": "tab"},
                                                                 "body": base64.b64encode(body).decode()})))

        control(pid, "tap-text Relay URL")
        serve_tab(1)
        nd = ""
        for _ in range(20):
            sr.pump(0.3)
            nd = control(pid, "nodes")
            if "relay urlconnection: 200" in nd:
                break
        check("relay urlconnection: 200" in nd and "/relay/url" in nd and "[tab]" in nd,
              "relay: HttpURLConnection's GET reaches the tab and its answer comes back")
        control(pid, "tap-text Relay")
        serve_tab(2)
        for _ in range(20):
            sr.pump(0.3)
            nd = control(pid, "nodes")
            if "relay okhttp: 200" in nd:
                break
        check("relay okhttp: 200" in nd and "POST" in nd and "[tab]" in nd, "relay: OkHttp's POST (a body each way) reaches the tab")
        first = json.loads(seen[0].split(" ", 2)[2])
        check(first["method"] == "GET" and first["path"] == "/relay/url" and first["headers"].get("X-From") == "urlconnection"
              and "Host" not in first["headers"], f"relay: the request the tab gets ({first['method']} {first['path']})")
        # A `y` the tab invents is not passed to the app: no pending request, nothing to answer.
        sr.ws.send('y 999999 {"status":200,"headers":{},"body":""}')
        sr.ws.send("y 1 not json")
        sr.pump(1)
        check(alive(pid), "relay: answers to requests nobody asked, or that are not JSON, change nothing")
        check(close_session(sr), "relay: that session ends")
    finally:
        if g:
            stop(g)
        stop(server)
        subprocess.run([apksim, "--stop-standbys"], env=ENV, capture_output=True)
        if sc.FAILED or sys.exc_info()[0] is not None:
            print(f"state folder kept for a look (logs in beam/logs): {STATE}")
        else:
            shutil.rmtree(STATE, ignore_errors=True)
    if sc.FAILED:
        print(f"{len(sc.FAILED)} check(s) failed")
        sys.exit(1)
    print("beam check passed")


if __name__ == "__main__":
    main()
