"""The date that a test chooses (`--clock`, `clock`): who reads it in C and Objective-C, what comes due, and what must not hang (main.m).
CheckClockSwift has Swift's side and SwiftUI's."""
import datetime
import http.server
import os
import pathlib
import re
import subprocess
import threading
import time

import apptest

ARGS = ["--clock", "freeze 2026-03-14T09:26:53.500Z", "--timezone", "America/New_York", "--permissions", "allow"]
FROZEN = 1773480413500
GAPS = {'decoders for video and sound (the plugin "video" is not there: PLUGINS.md)'}
SLOWLY = 0.25  # seconds that the server below thinks about each request


class Films(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_GET(self):
        body = (pathlib.Path(__file__).resolve().parents[1] / "CheckVideo/Resources/hls" / os.path.basename(self.path)).read_bytes()
        time.sleep(SLOWLY)
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Films)
threading.Thread(target=server.serve_forever, daemon=True).start()
ENV = {"CHECKCLOCK_STREAM": f"http://127.0.0.1:{server.server_port}/ts.m3u8"}
DAY, SIGNIFICANT, SET = "SAID NSCalendarDayChangedNotification 01", "SAID UIApplicationSignificantTimeChangeNotification 01", "SAID NSSystemClockDidChangeNotification 01"


def lines(app, after, word, count=1, seconds=10):
    """The first `count` lines of the log from `after` on that begin with the word."""
    def there():
        found = [s for s in app.log[after:] if s.startswith(word + " ") or s == word]
        return found if len(found) >= count else None
    return app.wait_for(f"{count} lines of {word}", there, seconds)


def read(app):
    after = len(app.log)
    app.tap_text("Read")
    dates, other, trust = (dict(re.findall(r"(\w+)=(-?\d+)", lines(app, after, w)[0])) for w in ("READ", "ALSO", "TRUST"))
    return ({k: int(v) for k, v in d.items()} for d in (dates, other, trust))


def says(app, command, reply):
    got = app.cmd(command)
    app.expect(got == reply, f"`{command}` answered {got}, not {reply}")


def check(app):
    says(app, "clock", "2026-03-14T09:26:53.500Z (frozen)")
    frozen(app)
    same_picture(app)
    waits(app)
    due(app)
    app.relaunch()  # Leave the repeating timer and dispatch source behind before later jumps check what fired.
    days(app)
    transfers(app)
    nested(app)
    pair(app)
    chain(app)
    midnight(app)
    held(app)
    restart(app)
    running(app)
    words(app)
    ends(app)


def frozen(app):
    app.wait_text("Saturday 14 March 2026 05:26:53.500")
    a, was, trust = read(app)
    time.sleep(0.3)
    b, now, _ = read(app)
    want = {k: FROZEN - FROZEN % 1000 if k in ("time", "sqlite") else FROZEN for k in a}
    app.expect(len(a) == 9 and a == b == want, f"every reader tells {want}: {a}, {b}")
    app.expect(all(now[k] - was[k] >= 300 for k in ("uptime", "monotonic", "media", "processinfo")), f"uptime goes on: {was}, {now}")
    app.expect(abs(now["uptime"] - now["monotonic"]) < 1000, f"{now}")
    # A certificate is checked by the machine's own date unless the app names one.
    app.expect(trust["now"] == 1 and trust["then"] == 0 and abs(trust["when"] / 1000 - time.time()) < 60, f"{trust}")


def same_picture(app):
    first = app.screenshot()
    app.relaunch()
    app.wait_text("Saturday 14 March 2026 05:26:53.500")
    app.expect(app.screenshot() == first, "two launches at one frozen date give the same picture")
    app.shot("frozen")


def waits(app):
    after = len(app.log)
    app.tap_text("Wait")  # and `settle` ends
    took = {k: int(v) for k, v in (s.split()[1:] for s in lines(app, after, "TOOK", 14))}
    app.expect(all(280 <= t < 5000 * apptest.SLOW for t in took.values()) and took["request"] >= 990, f"every wait ends in its time: {took}")


def due(app):
    after = len(app.log)
    app.tap_text("Arm")
    lines(app, after, "ARMED")
    app.expect(lines(app, after, "BEAT") == [f"BEAT {FROZEN + 1000000}"], "a timer's fire date while the date stands")
    says(app, "clock advance 16m", "2026-03-14T09:42:53.500Z (frozen)")
    time.sleep(0.3)
    app.expect(not [s for s in app.log[after:] if s.startswith("FIRED")], f"nothing is due after 16 minutes: {app.tail(8)}")
    says(app, "clock advance 44m", "2026-03-14T10:26:53.500Z (frozen)")
    fired = lines(app, after, "FIRED", 11)
    time.sleep(0.3)
    fired = [s[6:] for s in app.log[after:] if s.startswith("FIRED")]
    want = ["timer", f"beat 1 next {FROZEN + 4000000}", "firedate", "perform", "thread", "wall main", "wall global", "source 3", "kevent",
            "notification interval", "notification calendar"]
    app.expect(sorted(fired) == sorted(want), f"what was due once after an hour: {sorted(fired)}, not {sorted(want)}")
    app.expect([s for s in app.log[after:] if s.startswith("SAID")] == [SET, SIGNIFICANT, "SAID delegate"] * 2, app.tail(30))


def said(app, after, *want):
    app.wait_for(f"{want}", lambda: len([s for s in app.log[after:] if s.startswith("SAID")]) >= len(want))
    time.sleep(0.2)
    got = [s for s in app.log[after:] if s.startswith("SAID")]
    app.expect(got == list(want), f"{got}, not {list(want)}")


def days(app):
    # Documented: one notification however many days went by.
    after = len(app.log)
    app.cmd("clock freeze 2026-03-18T03:59:59Z")
    said(app, after, SET, DAY, SIGNIFICANT, "SAID delegate")
    after = len(app.log)
    app.cmd("clock advance 999ms")
    said(app, after, SET, SIGNIFICANT, "SAID delegate")
    after = len(app.log)
    says(app, "clock run", "2026-03-18T03:59:59.999Z (set)")  # and midnight comes by itself
    said(app, after, DAY, SIGNIFICANT, "SAID delegate")
    # The end of daylight saving time.
    after = len(app.log)
    app.cmd("clock 2026-11-01T05:59:58Z")
    said(app, after, SET, DAY, SIGNIFICANT, "SAID delegate", SIGNIFICANT, "SAID delegate")
    # Documented: an app that is not in the foreground hears of the last change when it is again.
    app.cmd("home")
    after = len(app.log)
    app.cmd("clock 2026-11-02T12:00:00Z")
    app.cmd("clock 2026-11-03T12:00:00Z")
    said(app, after, SET, DAY, SET, DAY)
    app.cmd("resume")
    said(app, after, SET, DAY, SET, DAY, SIGNIFICANT, "SAID delegate")


def restart(app):
    app.cmd("clock freeze 2027-01-01T04:59:30+00:00")
    app.cmd("restart")
    app.settle(20000)
    says(app, "clock", "2027-01-01T04:59:30Z (frozen)")
    app.wait_text("Thursday 31 December 2026 23:59:30.000")
    dates, _, _ = read(app)
    app.expect(set(dates.values()) == {1798779570000}, f"{dates}")
    app.cmd("clock 2027-01-01T04:59:30Z")
    app.cmd("restart")
    app.settle(20000)
    app.expect(re.fullmatch(r"2027-01-01T(04:59:[345]|05:0[0-4]:).*Z \(set\)", app.cmd("clock")), app.cmd("clock"))


def running(app):
    app.cmd("clock 2030-06-01T12:00:00.250+02:00")
    a, was, _ = read(app)
    time.sleep(0.5)
    b, now, _ = read(app)
    app.expect(a["nsdate"] >= 1906538400250 and a["nsdate"] - 1906538400250 < 30000 * apptest.SLOW, f"it goes on from there: {a}")
    app.expect(abs((b["nsdate"] - a["nsdate"]) - (now["uptime"] - was["uptime"])) <= 100, f"as fast as the uptime: {a}, {b}, {was}, {now}")
    app.expect(abs(b["nsdate"] - b["gettimeofday"]) < 1000 and abs(now["boot"] + now["uptime"] - b["nsdate"]) < 2000, f"{b}, {now}")
    app.cmd(f"clock {FROZEN}")
    app.expect(read(app).__next__()["nsdate"] // 60000 == FROZEN // 60000, "milliseconds since 1970, and back in time")
    got = app.cmd("clock real")
    app.expect(got.endswith("Z (real)"), got)
    app.expect(abs(datetime.datetime.fromisoformat(got.split()[0][:19] + "+00:00").timestamp() - time.time()) < 5, got)
    app.expect(abs(read(app).__next__()["time"] / 1000 - time.time()) < 5, "the machine's own date again")


def words(app):
    app.cmd("clock freeze 2026-03-14T09:26Z")
    for wrong in ("tomorrow", "2026-03-14", "2026-03-14T09:26:53", "2026-02-30T00:00:00Z", "2026-03-14T24:00:00Z", "1969-12-31T23:59:59Z", "2100-01-02T00:00:00Z", "999999999999999999",
                  "advance", "advance 5 m", "advance -5m", "advance 5w", "advance 99999d", "freeze now", "run 5", "real now", "2026-03-14T09:26:53.Z"):
        got = app.raw(f"clock {wrong}")
        app.expect(got.startswith("error: usage: clock "), f"`clock {wrong}` answered {got}")
    says(app, "clock", "2026-03-14T09:26:00Z (frozen)")
    says(app, "clock advance 1d2h3m4s5ms", "2026-03-15T11:29:04.005Z (frozen)")
    says(app, "clock advance 995", "2026-03-15T11:29:05Z (frozen)")
    r = subprocess.run([apptest.RUNNER, "--clock", "noon", app.ipa], text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    app.expect(r.returncode == 2 and "--clock: usage: clock" in r.stdout, f"{r.returncode} {r.stdout}")


def transfers(app):
    """How long a request took is no difference of two dates."""
    app.cmd("clock freeze")
    after = len(app.log)
    app.tap_text("Play")
    log = {k: int(v) for k, v in re.findall(r"(\w+)=(-?\d+)", lines(app, after, "LOG", seconds=20)[0])}
    each = log["took"] / log["requests"]
    app.expect(SLOWLY * 1000 <= each < 5000 * apptest.SLOW and log["bitrate"] < 9600 * 8 / SLOWLY, f"while the date stands: {log}")


def nested(app):
    """A block of the main queue that runs the loop holds back the rest of the queue, and neither a notification nor midnight."""
    app.cmd("clock 2026-03-20T03:59:58.500Z")
    after = len(app.log)
    app.tap_text("Nested")
    came = {k: int(v) for k, v in re.findall(r"(\w+)=(-?\d+)", lines(app, after, "NESTED", seconds=20)[0])}
    app.expect(990 <= came["notification"] < 5000 * apptest.SLOW and 0 <= came["day"] < 5000 * apptest.SLOW, f"within a block: {came}")


def pair(app):
    """A notification waits for its own date, also when the one before it was taken back."""
    says(app, "clock freeze 2026-03-20T12:00:00Z", "2026-03-20T12:00:00Z (frozen)")
    after = len(app.log)
    app.tap_text("Pair")
    lines(app, after, "REMOVED")
    app.cmd("clock advance 10s")
    time.sleep(0.3)
    app.expect(not [s for s in app.log[after:] if s.startswith("FIRED")], f"nothing is due: {app.tail(5)}")
    app.cmd("clock advance 60ms")
    app.expect(lines(app, after, "FIRED", seconds=3) == ["FIRED notification second"], app.tail(5))


def chain(app):
    """A delegate that runs the loop gets the next ones meanwhile, and each of them once."""
    app.cmd("clock run")
    after = len(app.log)
    app.tap_text("Chain")
    app.expect(lines(app, after, "CHAIN", seconds=20) == ["CHAIN 3"], f"{app.tail(8)}")
    time.sleep(0.5)
    fired = [s for s in app.log[after:] if s.startswith("FIRED")]
    app.expect(sorted(fired) == [f"FIRED notification {n}" for n in ("after it", "chain", "with it")] and fired[0] != "FIRED notification after it", f"{fired}")


def midnight(app):
    """The day ends while the app is busy, and the clock is set before it can hear of that: it hears once."""
    app.cmd("clock 2026-03-20T03:59:58Z")
    after = len(app.log)
    app.tap_text("Block")
    lines(app, after, "BLOCKED")
    time.sleep(1.2)
    app.cmd("clock advance 10m")
    said(app, after, SET, DAY, SIGNIFICANT, "SAID delegate")


def held(app):
    """A timer that waits for a finger to let go hears of every change of the clock meanwhile."""
    says(app, "clock freeze 2026-03-21T12:00:00Z", "2026-03-21T12:00:00Z (frozen)")
    at = 1774094400000
    after = len(app.log)
    app.tap_text("Hold")
    lines(app, after, "HOLDING")
    x, y = 400, 1400  # in the scroll view
    app.cmd(f"touch down {x} {y}")
    for i in range(1, 6):
        app.cmd(f"touch move {x} {y - i * 20}")
    app.cmd("clock advance 1100s")
    time.sleep(0.3)
    app.expect(not [s for s in app.log[after:] if s.startswith("HELD")], f"the scroll view follows the finger: {app.tail(5)}")
    app.cmd("clock freeze 2026-03-21T12:00:00Z")
    app.cmd(f"touch up {x} {y - 100}")
    app.expect(lines(app, after, "HELD") == [f"HELD 1 {at + 900000}"], f"it comes when the finger lets go: {app.tail(5)}")
    app.cmd("clock advance 1s")
    time.sleep(0.3)
    app.expect(len(lines(app, after, "HELD")) == 1, f"once: {app.tail(5)}")
    app.cmd("clock advance 899s")
    app.expect(lines(app, after, "HELD", 2)[1] == f"HELD 2 {at + 1900000}", f"and in its rhythm: {app.tail(5)}")


def ends(app):
    """The first and the last instant, and beyond them, where a product of seconds would no longer fit."""
    for at in ("1970-01-02T00:00:00Z", "2100-01-01T00:00:00Z"):
        says(app, f"clock freeze {at}", f"{at} (frozen)")
    for wrong in ("clock advance 1ms", "clock advance 9223372036855s", "clock freeze 1970-01-01T23:59:59.999Z", "clock freeze 2100-01-01T00:00:00.001Z", "clock 2100-01-01T00:00:00-00:01",
                  "clock 0000-01-01T00:00:00Z", "clock 1385-06-13T00:00:00Z", "clock 2262-04-12T00:00:00Z", "clock 2555-01-01T00:00:00Z", "clock freeze 3139-06-01T00:00:00Z",
                  "clock 9999-12-31T23:59:59Z", "clock 86399999", "clock 4102444800001"):
        got = app.raw(wrong)
        app.expect(got.startswith("error: usage: clock "), f"`{wrong}` answered {got}")
    says(app, "clock", "2100-01-01T00:00:00Z (frozen)")
    says(app, "clock freeze 86400000", "1970-01-02T00:00:00Z (frozen)")
    says(app, "clock freeze 4102444800000", "2100-01-01T00:00:00Z (frozen)")
    # A notification of the years beyond 2096 waits as others do.
    app.cmd("clock 2099-12-31T22:00:00Z")
    after = len(app.log)
    app.tap_text("Hour")
    lines(app, after, "ASKED")
    before = busy(app)
    time.sleep(1.5)
    app.expect(busy(app) - before < 0.7, f"{busy(app) - before} s of work in 1.5 s of nothing to do")
    app.cmd("clock advance 1h")
    lines(app, after, "FIRED notification")


def busy(app):
    """Seconds that the runner's process has worked."""
    of = pathlib.Path(f"/proc/{app.proc.pid}/stat").read_text().rsplit(")", 1)[1].split()
    return (int(of[11]) + int(of[12])) / os.sysconf("SC_CLK_TCK")
