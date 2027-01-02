"""Feed: UIKit from Swift: a table filled over the network in pages, search, an article, an error and another try."""
import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
from server import Server  # noqa: E402

ARGS = ["--locale", "en_US", "--timezone", "UTC"]
TITLES = ["Tides explained", "A bridge reopens", "Seven soups", "Bridges of the north", "Night trains return"]
broken = []


def answer(path, query):
    if broken:
        return broken.pop(), {}
    page = int(query.get("page", 1))
    first = (page - 1) * 3
    return 200, {"next": page + 1 if page < 2 else None, "articles": [
        {"id": i, "title": t, "body": f"The text of article {i}. " * (1 if i % 2 else 9), "author": {"name": ["Ada", "Bo"][i % 2]},
         "published": f"2026-03-0{i + 1}T08:00:00Z"} for i, t in list(enumerate(TITLES))[first:first + 3]]}


def check(app):
    server = Server(answer)
    app.wait_text("Feed")
    broken.append(503)
    app.cmd("open " + server.link("feedfixture"))
    app.wait_text("Not Loaded")
    app.wait_text("The server answered 503.")
    app.tap_text("Try Again")
    app.wait_text("Tides explained")
    app.wait_text(re.compile(r"^Ada, Mar 1, 2026$"))
    app.wait_text("Night trains return")  # the second page
    app.expect([r for r in server.requests if "page=2" in r], "the second page was not asked for")
    app.shot("list")
    app.tap_text("Seven soups")
    app.wait_text(re.compile("The text of article 2"))
    app.wait_text("Long read")
    app.shot("article")
    app.cmd("back")
    app.settle()
    app.wait_text("1 read")
    app.tap_text("Search")
    app.type("bridge")
    app.no_text("Seven soups")
    app.wait_text("A bridge reopens")
    app.wait_text("Bridges of the north")
