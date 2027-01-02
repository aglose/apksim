"""Mantle: models from JSON and back, every kind of transformer, class clusters, equality, copies, NSCoding, validation, errors."""
import json

ISSUES = [
    {"title": "Crash at launch", "url": "https://example.com/1", "number": 1, "state": "closed", "user": {"login": "ann", "site_admin": True},
     "assignees": [{"login": "bob", "site_admin": False}, {"login": "cho", "site_admin": False}], "times": {"updated_at": "2024-02-29T12:30:00Z"},
     "width": 3, "height": 4.5, "weight": 0.25, "place": {"name": "Zürich"}},
    {"title": "Typo", "number": 2, "state": "closed", "user": {"login": "bob", "site_admin": False}, "assignees": [],
     "times": {}, "width": 0, "height": 0, "weight": 0, "place": {"name": None}},
]


def check(app):
    app.wait_text("Issues")
    app.wait_text("#1 open by ann, for bob and cho")
    app.wait_text("#2 closed by bob")
    app.tap_text("Trials")
    app.wait_text("All trials pass")
    app.tap_text("Crash at launch")
    app.wait_text("#1 closed by ann, for bob and cho")
    got = json.loads(next(app.data.rglob("issues.json")).read_text())
    app.expect(got == ISSUES, str(got))
    app.relaunch()
    app.wait_text("Kept Issues")
    app.wait_text("#1 closed by ann, for bob and cho")
