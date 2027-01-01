"""Ledger: Core Data: a model made in code, saving on another thread, @FetchRequest with an order and a predicate, money."""

ARGS = ["--locale", "en_US"]


def check(app):
    app.wait_text("Total \u20ac0.00")
    app.tap_text("Import")
    app.wait_text("Total \u20ac1,596.60")
    app.wait_text("-\u20ac3.40")
    rows = [app.wait_text(t).rect[1] for t in ("Salary", "Bread", "Rent")]
    app.expect(rows == sorted(rows), "the entries are not in order")
    app.tap_text("Only Expenses")
    app.no_text("Salary")
    app.wait_text("Total -\u20ac903.40")
    app.shot("expenses")
    app.relaunch()
    app.wait_text("Total \u20ac1,596.60")
