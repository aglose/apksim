"""5,000-row UITableView scroll, System Material, Liquid Glass, and frametimes smoke check."""
import re


def check(app):
    app.wait_text("5,000 Rows Benchmark")
    app.wait_text("Liquid Glass Bar")
    app.wait_text("Item #0")
    app.cmd("frametimes reset")
    # Flick down across the 5,000 rows and render frames with Material bar + Liquid Glass pill active.
    for _ in range(3):
        app.cmd("swipe 380 1300 380 320 140")
        app.cmd("redraw")
        app.settle()
    app.cmd("redraw")
    app.expect(app.find("Item #0") is None or "offscreen" in app.find("Item #0").line, "scrolled down past Item #0")
    ft = app.cmd("frametimes")
    m = re.search(r"count=(\d+) p50Ms=([0-9.]+) p95Ms=([0-9.]+) maxMs=([0-9.]+)", ft)
    app.expect(m and int(m[1]) >= 3, f"frametimes reply: {ft}")
    st = app.cmd("stats")
    app.expect("p50Ms=" in st and "p95Ms=" in st and "maxMs=" in st, f"stats reply: {st}")
    app.cmd("open benchscroll://mode/clear")
    app.settle()
    app.cmd("redraw")
    app.cmd("open benchscroll://mode/plain")
    app.settle()
    app.cmd("redraw")
