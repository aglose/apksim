"""Wayfarer: Combine models, links from outside, UIKit inside SwiftUI and back, and three languages."""
ARGS = ["--locale", "en_US"]


def names(app):
    all = ("Silver Lake", "Mount Harrow", "Oldbridge", "Lake Arden", "Needle Peak", "Port Selby")
    seen = {n.text for n in app.nodes()}
    return [n for n in all if n in seen]


def shows(app, *want):
    app.wait_for(f"only {want}", lambda: names(app) == list(want))


def lists(app):
    app.wait_text("6 places")
    app.wait_text("87.5 km")
    app.tap_text("Lake")
    shows(app, "Silver Lake", "Lake Arden")
    app.wait_text("2 places")
    app.tap_text("All")
    app.tap_text("Search places")
    app.type("peak")
    shows(app, "Needle Peak")
    app.wait_text("1 place")
    app.wait_text("Searches: 1")  # for one word, not one for each letter
    app.tap_text("Cancel")
    app.wait_text("6 places")


def visits(app):
    app.tap_text("Oldbridge")
    app.wait_text("Touch the line")
    a, b, c, d = next(n.rect for n in app.nodes() if "HeightProfileControl" in n.role)
    app.tap(a + (c - a) * 3 // 4, (b + d) // 2)
    app.wait_text("Point 4 is at 130 m")
    app.cmd(f"swipe {c - 10} {(b + d) // 2} {a + 10} {(b + d) // 2}")
    app.wait_text("Point 1 is at 110 m")
    app.wait_text("Fact 1 of 3")
    app.tap_text("Next Fact")
    app.wait_text("Fact 2 of 3")
    app.wait_text("113,750 steps away")
    a, b, c, d = app.wait_text("113,750 steps away").rect
    app.cmd(f"swipe 700 {b} 100 {b}")
    app.settle()
    app.wait_text("Fact 3 of 3")
    app.wait_text("Founded in 1254")
    app.tap_text("Visited")
    note = app.wait_for("the note", lambda: next((n for n in app.nodes() if n.id == "note"), None))
    app.tap_node(note)
    app.type("A bridge, and it is old")
    app.tap_text("Done")
    app.cmd("back")
    app.settle()
    app.wait_text("6 places")
    app.wait_text("Visited")
    y = app.wait_text("Lake Arden").rect[1]
    app.cmd(f"swipe 150 {y} 420 {y}")
    app.settle()
    app.tap_node([n for n in app.nodes() if n.text == "Visited"][-1])


def journal(app):
    app.tap_text("Journal")
    app.wait_text("228 kilometers travelled")  # 87.5 + 140, rounded to even
    app.wait_text("A bridge, and it is old")
    app.wait_text("No note")
    app.tap_text("Oldbridge")
    app.wait_text("Height profile")
    app.cmd("back")
    app.settle()
    app.wait_text("6 places")


def settings(app):
    app.tap_text("Settings")
    app.wait_text("English")
    app.tap_text("Unit")
    app.tap_text("miles")
    app.wait_text("About")
    app.tap_text("Our Favorite")
    app.wait_text("Oldbridge")
    app.wait_text("Fact 1 of 3")
    app.tap_text("Settings")
    app.tap_text("Find Lakes")
    shows(app, "Silver Lake", "Lake Arden")
    app.wait_text("7.7 mi")


def links(app):
    app.cmd("open wayfarer://places/99")
    app.wait_text("No such place")
    app.wait_text("There is no place with number 99.")
    app.cmd("open wayfarer://nowhere")
    app.wait_text("This link leads nowhere")
    app.wait_text("wayfarer://nowhere")
    app.tap_text("OK")
    app.cmd("open wayfarer://journal")
    app.wait_text("A bridge, and it is old")


def speaks(app):
    app.relaunch("--locale", "de_DE")
    app.wait_text("6 Orte")
    app.wait_text("Alle")
    app.wait_text("7,7 mi")
    app.tap_text("Tagebuch")
    app.wait_text("141 Meilen gereist")
    app.wait_text("A bridge, and it is old")
    app.tap_text("Einstellungen")
    app.wait_text("Deutsch")
    app.relaunch("--locale", "fr_FR")
    app.wait_text("6 lieux")
    app.tap_text("Oldbridge")
    app.wait_text("Profil d'altitude")
    app.wait_text("Fait 1 sur 3")


def check(app):
    for step in (lists, visits, journal, settings, links, speaks):
        step(app)
