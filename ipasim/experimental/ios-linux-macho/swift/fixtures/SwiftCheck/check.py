"""SwiftCheck: the Swift libraries' groups of assertions (Checks.swift). A line of the screen that says FAILED names what is wrong."""
import re


def check(app):
    app.wait_text(re.compile(r"^(All checks passed|\d+ checks failed)$"), 60)
    wrong = [n.text for n in app.nodes() if "FAILED" in n.text]
    app.expect(not wrong, "\n".join(wrong))
    app.wait_text(re.compile(r"^Bridging: \d+ ok$"))
