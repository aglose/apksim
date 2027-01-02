"""UIKit from Swift, driven: actions that are closures, menus, tables and grids of values, tasks, URLSession; and Assertions.swift."""
import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent.parent / "swift" / "fixtures"))
from server import Server  # noqa: E402


def answer(path, query):
    name = path.strip("/")
    return (404, {}) if name == "missing" else (200, {"name": name, "tags": ["a", "b"]})


def check(app):
    app.wait_text("Assertions")
    app.wait_text("screen 5")
    app.expect(any("launched with 0 options, bounds 4" in line or "launched with 0 options, bounds 3" in line for line in app.log), "no line of the logger's")

    app.tap_text("Actions")
    app.wait_text("Loaded In A Group")
    app.tap_text("Add")
    app.wait_text("Count 1")
    app.tap_text("Ten")
    app.wait_text("Count 11")
    app.tap_text("Options")
    app.wait_text("Ask")
    app.tap_text("Reset")
    app.wait_text("Count 0")
    app.tap_text("Options")
    app.settle()
    app.tap_text("Ask")
    app.wait_text("Sure?")
    app.tap_text("Yes")
    app.wait_text("Count 5050")
    app.tap_text("Name")
    app.type("Zoë")
    app.wait_text("Hello Zoë")
    app.shot("actions")
    app.cmd("back")
    app.settle()

    app.tap_text("Table")
    app.wait_text("4 cities")
    app.tap_text("Oslo")
    app.settle()
    names = lambda: [n.text for n in sorted(app.nodes(), key=lambda n: n.rect[1]) if n.text in ("Lima", "Oslo", "Pune", "Quito", "Rome", "Planned", "Visited", "PLANNED", "VISITED")]
    app.expect([n.title() for n in names()] == ["Planned", "Lima", "Pune", "Visited", "Oslo", "Quito"], f"the table has {names()}")
    app.expect(sum(n.text == "been there" for n in app.nodes()) == 2, "Oslo was not configured again")
    app.shot("table")

    # Seed 54: deleting a lower ID must not let the next insert take Quito's ID.
    width = int(app.cmd("display").split("x")[0])
    _, top, _, bottom = app.wait_text("Lima").rect
    y = (top + bottom) // 2
    app.cmd(f"drag {width - 20} {y} 20 {y} 300")
    app.wait_text("3 cities")
    app.no_text("Lima")
    app.tap_text("Add")
    app.wait_text("4 cities")
    app.tap_text("Rome")
    app.expect([n.title() for n in names()] == ["Planned", "Pune", "Visited", "Rome", "Oslo", "Quito"], f"the table has {names()}")
    app.cmd("back")
    app.settle()

    app.tap_text("Grid")
    app.wait_text("№7")
    app.tap_text("№5")
    app.wait_text("Chose 5")
    app.shot("grid")
    app.cmd("back")
    app.settle()

    server = Server(answer)
    app.cmd("open " + server.link("checkswiftuikit"))
    app.tap_text("Network")
    app.wait_text(re.compile(r"^one: a,b \| The server said 404 \| true$"))
    app.cmd("back")
    app.settle()

    app.tap_text("Assertions")
    app.wait_text(re.compile(r"^\d+ passed, \d+ failed$"), 60)
    wrong = [s for s in app.log if "FAIL" in s]
    app.expect(not wrong, "\n".join(wrong))
    app.expect(any(s.endswith(" 0 failed") for s in app.log), app.tail())
