"""Hammer runs ten benches on the platform; each checks its own results and shows numbers. This adds up the verdicts."""
import re

BENCHES = ["Auto Layout", "Autorelease pools", "Locks", "Operations", "Predicates", "Sorting", "Strings", "Table of 10000 rows", "Timers",
           "View controllers"]


def run(app, seconds=180):
    start = len(app.log)
    app.wait_text("Run all")
    app.cmd("tap-text Run all")  # nothing settles until the last bench
    app.wait_text(re.compile(r"^Running \d+ of 10$"))
    app.wait_for("the last bench", lambda: app.find(re.compile(r"^\d+ of 10 passed$")), seconds)
    app.settle()
    lines = app.log[start:]
    failures = [line for line in lines if "FAIL" in line]
    app.expect(not failures, f"{len(failures)} failures:\n" + "\n".join(failures[:40]))
    app.wait_text("10 of 10 passed")
    for bench in BENCHES:
        app.expect(any(f"{bench}: " in line for line in lines), f"{bench} did not report")


def check(app):
    app.wait_text("Not run yet")
    titles = [t for t in BENCHES if app.find(t)]
    app.expect(titles[:6] == BENCHES[:6], f"found by the runtime and sorted: {titles}")
    app.shot("idle")
    run(app)
    app.shot("done")
    # The numbers which do not depend on the machine.
    app.wait_text(re.compile(r"2000 views: made in \d+ ms, laid out in \d+ ms"))
    app.wait_text(re.compile(r"100000 objects: one pool \d+ ms, 1000 pools \d+ ms"))
    app.wait_text(re.compile(r"50 operations, 10 cancelled, [2-8] at once: \d+ ms"))
    app.wait_text(re.compile(r"11 filters over 20000 items: \d+ hits in \d+ ms"))
    display = app.cmd("display")
    w, h = map(int, re.match(r"(\d+)x(\d+)", display).groups())
    app.cmd(f"swipe {w // 2} {int(h * .8)} {w // 2} {int(h * .2)}")
    app.settle()
    app.wait_text("View controllers")
    app.wait_text("6 opened and closed, 0 leaked")
    # The benches put everything back: the same again, in one process.
    run(app)
    app.expect(app.find("Hammer"), "the dashboard is back")
