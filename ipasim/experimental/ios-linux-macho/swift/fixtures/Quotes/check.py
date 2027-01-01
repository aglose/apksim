"""Quotes: async/await in SwiftUI: an actor, a task group, a stream of ticks, Combine behind a search field, an error."""
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
from server import Server  # noqa: E402

ARGS = ["--locale", "en_US"]
NAMES = {"ZED": "Zedco", "ACME": "Acme Works", "AMP": "Amperage"}
broken = [500]


def answer(path, query):
    if path == "/quotes":
        if broken:
            return broken.pop(), {}
        return 200, [{"symbol": s, "price": 10.5 * (i + 1), "change": (-1) ** i / 50} for i, s in enumerate(NAMES)]
    symbol = path.removeprefix("/details/")
    return 200, {"name": NAMES[symbol], "history": [1, 99, 42.5]}


def check(app):
    server = Server(answer)
    app.wait_text("No server yet")
    app.cmd("open " + server.link("quotesfixture"))
    app.wait_text("The server failed")
    app.tap_text("Try Again")
    app.wait_text("ZED")
    app.wait_text("10.50")
    app.wait_text("-2.0%")
    app.wait_text("Acme Works, high 99")
    app.expect(app.find("ACME").rect[1] < app.find("AMP").rect[1] < app.find("ZED").rect[1], "the quotes are not in order")
    asked = [r for r in server.requests if r.startswith("/details/")]
    app.expect(sorted(asked) == ["/details/ACME", "/details/AMP", "/details/ZED"], f"asked for {asked}")
    app.wait_text("The clock runs")
    app.shot("quotes")
    app.tap_text("Search")
    app.type("am")
    app.no_text("ZED")
    app.wait_text("AMP")
    app.no_text("ACME")
