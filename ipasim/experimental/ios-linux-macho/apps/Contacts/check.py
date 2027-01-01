"""Contacts: indexed table, search with scopes, split view on a phone, a form, action sheets, user defaults.

The app's people come from a small random generator, which is repeated here to know what has to be on screen.
"""
import plistlib
import time
import unicodedata

ARGS = ["--locale", "en_US"]
FIRST = "Ana Ben Chloé Dmitri Emma Farid Grace Hiro Inés Jonas Kira Liam Maya Noah Olga Pablo Quinn Rosa Sam Tara Uma Victor Wanda Xavier Yara Zoe".split()
LAST = ("Åberg|Adams|Bianchi|Brown|Carter|Chen|de la Cruz|Dubois|Émond|Evans|Fischer|Garcia|Haddad|Hughes|Ivanov|Jensen|Kowalski|Kumar|Lopez|"
        "Martin|Moreau|Nakamura|Novak|Okafor|Özdemir|Patel|Quist|Rossi|Sato|Šimić|Smith|Tanaka|Underwood|van Dijk|Weber|Wilson|Young|Zhang").split("|")
LONG = "The International Institute for Long and Winding Department Names, Division of Unreasonably Detailed Signage"
COMPANIES = ["Northwind", "Blue Fern Studio", "Harbor & Sons", "Quiet Machines", LONG]
GARAGE = "3rd Street Garage"
SEARCH = "Name, company or number"


def generate():
    people = []
    for index in range(499):
        seed, picks = index * 7919 + 17, []
        for names in (FIRST, LAST, COMPANIES):
            seed = (seed * 1103515245 + 12345) & 0x7fffffff
            picks.append(names[(seed >> 16) % len(names)])
        people.append(picks)
    return people


def fold(text):
    return "".join(c for c in unicodedata.normalize("NFD", text) if not unicodedata.combining(c)).lower()


PEOPLE = generate()
NAMES = [f"{first} {last}" for first, last, _ in PEOPLE]
BY_LAST = [f"{f} {l}" for f, l, _ in sorted(PEOPLE, key=lambda p: (fold(p[1]), fold(p[0])))]
BY_FIRST = [f"{f} {l}" for f, l, _ in sorted(PEOPLE, key=lambda p: (fold(p[0]), fold(p[1])))]


def listed(app):
    """The names on screen, from top to bottom."""
    known = {*NAMES, GARAGE}
    return [t for _, t in sorted((n.rect[1], n.text) for n in app.nodes() if n.text in known)]


def field(app, label, text=None):
    return app.wait_for(f"{label} = {text!r}", lambda: next(
        (n for n in app.nodes() if n.desc == label and (text is None or n.text == text)), None))


def search(app, text, scope=None):
    app.tap_text(SEARCH)
    app.type(text)
    if scope:
        app.tap_text(scope)
    app.settle()


def index_and_cells(app):
    app.wait_text("Contacts")
    app.wait_text(BY_LAST[0])
    shown = listed(app)
    app.expect(len(shown) >= 6 and shown == BY_LAST[:len(shown)], f"sorted by last name: {shown}")
    app.wait_text("A")
    app.shot("1-list")
    # The rows are as high as their texts: the long company name takes several lines.
    heights = {n.text: n.rect[3] - n.rect[1] for n in app.nodes() if n.text in COMPANIES}
    short = [h for c, h in heights.items() if c != LONG]
    if LONG in heights and short:
        app.expect(heights[LONG] >= 2 * min(short), f"the long company name does not wrap: {heights}")

    # The index at the right edge: A at its top, # at its bottom.
    width, height = map(int, app.cmd("display").split()[0].split("x"))
    app.cmd(f"drag {width - 14} {height // 2} {width - 14} {height - 40} 400")
    app.settle()
    app.wait_text(GARAGE)
    app.expect(listed(app)[-1] == GARAGE, "a name that starts with a digit is in the last section")
    app.shot("2-end")
    app.cmd(f"drag {width - 14} {height // 2} {width - 14} 300 400")
    app.settle()
    app.wait_text(BY_LAST[0])


def searching(app):
    search(app, "dijk harbor")
    want = [f"{f} {l}" for f, l, c in sorted(PEOPLE, key=lambda p: (fold(p[1]), fold(p[0]))) if l == "van Dijk" and c.startswith("Harbor")]
    app.expect(listed(app)[:5] == want[:5], f"both words have to match: {listed(app)}, not {want}")
    app.shot("3-search")
    app.tap_text("Cancel")
    app.wait_text("Contacts")

    search(app, "garage")
    app.wait_text(GARAGE)
    app.wait_text("1 contact")
    app.tap_text("Favourites")
    app.wait_text("No contacts found")
    app.shot("4-no-favourites")
    app.tap_text("Company")
    app.wait_text("1 contact")
    app.tap_text("Cancel")
    app.wait_text(BY_LAST[0])
    # The accent of the name does not have to be typed.
    search(app, "ozdemir")
    app.expect(listed(app) and all(n.endswith("Özdemir") for n in listed(app)), f"ozdemir finds {listed(app)}")
    app.tap_text("Cancel")


def detail_and_form(app):
    first, last, company = PEOPLE[3]
    search(app, "013-0039")  # a number that only this person has
    app.tap_text(NAMES[3])
    field(app, "First name", first)
    field(app, "Last name", last)
    field(app, "Email", f"{fold(first)}.{fold(last).replace(' ', '')}@example.com")
    app.wait_text("Remove from Favourites")  # a registered default, that nobody has chosen
    app.shot("5-detail")

    app.tap_node(field(app, "Phone", "(555) 013-0039"))
    app.wait_text("Call")
    app.shot("6-sheet")
    app.tap_text("Copy Number")
    app.no_text("Copy Number")
    app.expect(app.cmd("clipboard") == "(555) 013-0039", "the number was not copied")

    app.tap_text("Edit")
    app.wait_text("Done")
    app.tap_node(field(app, "Last name"))
    app.type("son")
    app.tap_text("Cancel")
    field(app, "Last name", last)

    app.tap_text("Edit")
    app.tap_node(field(app, "Last name"))
    app.cmd("key DEL 20")
    field(app, "Last name", "")
    app.type("Zyx")
    app.tap_node(field(app, "Phone"))
    app.type("ab")  # letters are refused
    app.type("9")
    field(app, "Phone", "(555) 013-00399")
    app.shot("7-form")
    app.tap_text("Done")
    app.wait_text(f"{first} Zyx")
    app.tap_text("Remove from Favourites")
    app.wait_text("Add to Favourites")

    app.relaunch()
    search(app, "zyx")
    app.tap_text(f"{first} Zyx")
    field(app, "Phone", "(555) 013-00399")
    app.wait_text("Add to Favourites")


def favourites_and_options(app):
    app.relaunch()
    search(app, "garage")
    row = app.wait_text(GARAGE)
    x, y = (row.rect[0] + row.rect[2]) // 2, (row.rect[1] + row.rect[3]) // 2
    app.cmd(f"touch down {x} {y}")
    time.sleep(1)
    app.cmd(f"touch up {x} {y}")
    app.settle()
    app.wait_text("Copy Number")
    app.shot("8-menu")
    app.tap_text("Make Favourite")
    app.wait_text("Favourite")  # the star's label
    app.tap_text("Cancel")

    app.tap_text("Options")
    app.wait_text("Sort by First Name")
    app.tap_text("Hide Companies")
    app.wait_text(BY_LAST[0])
    app.expect(not any(n.text in COMPANIES for n in app.nodes()), "the companies are still shown")
    app.tap_text("Options")
    app.tap_text("Sort by First Name")
    app.wait_text(BY_FIRST[0])

    app.relaunch()
    shown = listed(app)
    app.expect(len(shown) >= 8 and shown == BY_FIRST[:len(shown)], f"sorted by first name after a relaunch: {shown}")
    app.expect(not any(n.text in COMPANIES for n in app.nodes()), "the companies are back after a relaunch")
    app.tap_text(SEARCH)
    app.tap_text("Favourites")
    app.wait_text("1 contact")
    app.expect(listed(app) == [GARAGE], f"favourites: {listed(app)}")
    stored = plistlib.loads(next(app.data.rglob("dev.apksim.test.contacts.plist")).read_bytes())
    app.expect(stored["favourites"] == [499] and stored["showsCompanies"] is False, f"the defaults are {stored}")
    app.cmd("appearance dark")
    app.settle()
    app.shot("9-dark")


def check(app):
    index_and_cells(app)
    searching(app)
    detail_and_form(app)
    favourites_and_options(app)
