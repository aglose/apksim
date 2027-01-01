"""Budget: manual reference counting, German formats, input views, drawRect:, JSON and CSV files."""
import datetime
import json
import re

ARGS = ["--locale", "de_DE", "--timezone", "UTC"]
TODAY = True
MONTHS = {"de": "Januar Februar März April Mai Juni Juli August September Oktober November Dezember".split(),
          "en": "January February March April May June July August September October November December".split()}
TINT = (0, 122, 89)
CHART = "Ausgaben der letzten 6 Monate"


def euro(text):
    """A German amount as iOS writes it: a no-break space before the sign."""
    return text + "\u00a0€"


def month(back, language="de"):
    today = datetime.date.today()
    index = today.year * 12 + today.month - 1 - back
    return index // 12, index % 12 + 1, f"{MONTHS[language][index % 12]} {index // 12}"


def field(app, label, text):
    """Waits until the text field with that label holds the text."""
    app.wait_for(f"{label} = {text!r}", lambda: any(n.desc == label and n.text == text for n in app.nodes()))


def by_label(app, label):
    return app.wait_for(f"label {label!r}", lambda: next((n for n in app.nodes() if n.desc == label), None))


def saved(app):
    return json.loads(next(app.data.rglob("expenses.json")).read_text("utf-8"))


def enter_expense(app):
    app.wait_text("Haushalt")
    app.wait_text(month(0)[2])
    app.wait_text(euro("0,00"))
    app.wait_text("Keine Ausgaben in diesem Monat")
    app.shot("1-empty")

    app.tap_text("Hinzufügen")
    app.wait_text("Neue Ausgabe")
    app.tap_text("Sichern")
    app.wait_text("Kein Betrag")
    app.shot("2-no-amount")
    app.tap_text("OK")
    app.no_text("Kein Betrag")

    # Digits fill the amount from the right; the sign stays at the end.
    for digit, amount in (("1", "0,01"), ("2", "0,12"), ("3", "1,23"), ("4", "12,34"), ("5", "123,45"), ("6", "1.234,56")):
        app.type(digit)
        field(app, "Betrag", euro(amount))
    app.cmd("key DEL 2")
    field(app, "Betrag", euro("12,34"))
    app.type("x")
    field(app, "Betrag", euro("12,34"))

    app.tap_text("Weiter")
    app.wait_text("Freizeit")
    app.shot("3-category")
    app.tap_text("Verkehr")  # a tap on a visible row of the wheel selects it
    field(app, "Kategorie", "Verkehr")
    app.tap_text("Weiter")
    app.settle()
    today = datetime.date.today()
    field(app, "Datum", f"{today.day}. {MONTHS['de'][today.month - 1]} {today.year}")
    app.shot("4-date")
    app.tap_text("Weiter")
    app.type("Bahn; 2 Zonen")
    app.tap_text("Fertig")
    app.shot("5-form")
    app.tap_text("Sichern")
    app.wait_text("Bahn; 2 Zonen")
    app.wait_text(f"{today:%d.%m.%Y} · Verkehr")
    app.wait_text("Verkehr (100\u00a0%)")
    app.no_text("Keine Ausgaben in diesem Monat")

    book = saved(app)
    app.expect(book["currency"] == "EUR" and book["version"] == 2, f"the file has {book}")
    only = book["expenses"][0]
    app.expect((only["amount"], only["category"], only["date"], only["note"]) == ("12.34", "Transport", f"{today:%Y-%m-%d}", "Bahn; 2 Zonen"),
               f"the file has {only}")


def history():
    def day(back, number):
        year, index, _ = month(back)
        return f"{year}-{index:02}-{number:02}"
    return {"version": 1, "currency": "EUR", "expenses": [
        {"id": "a", "amount": "250.25", "category": "Rent", "date": day(0, 1), "note": None},
        {"id": "b", "amount": "49.75", "category": "Food", "date": day(0, 2), "note": 'Brot "dunkel"; Käse'},
        {"id": "c", "amount": 399.5, "category": "Rent", "date": day(1, 1), "note": "als Zahl"},  # version 1 had numbers
        {"id": "d", "amount": "0.5", "category": "Unknown", "date": day(1, 28), "note": "Parkuhr"},
        {"id": "e", "amount": "50", "category": "Health", "date": day(2, 15), "note": None},
        {"id": "f", "amount": "200", "category": "Leisure", "date": day(4, 28), "note": None},
        {"id": "g", "amount": "100", "category": "Food", "date": day(5, 1), "note": None},
        {"id": "h", "amount": "7", "category": "Food", "date": "2026-02-30", "note": "kein Tag"},
        {"id": "i", "category": "Food", "date": day(0, 3), "note": "ohne Betrag"},
    ]}


def months_and_chart(app):
    path = next(app.data.rglob("expenses.json"))
    app.quit()
    path.write_text(json.dumps(history()), "utf-8")
    app.launch()
    app.wait_text(euro("300,00"))
    app.wait_text("Miete (83\u00a0%)")
    app.wait_text("Lebensmittel (17\u00a0%)")
    app.wait_text(re.compile("^Kategorien$", re.I))
    app.expect(not app.find("ohne Betrag"), "an expense without an amount was loaded")
    app.shot("6-chart")

    # The last bar is the shown month's: 300 of at most 400, on 114 points.
    left, top, right, bottom = by_label(app, CHART).rect
    x = left + (right - left) * 5.5 / 6
    height = app.region(x, top, x + 1, bottom).get(TINT, 0)
    app.expect(168 <= height <= 176, f"the bar is {height} pixels high, not 172")

    app.tap(left + (right - left) * 4.5 / 6, (top + bottom) / 2)
    app.wait_text(month(1)[2])
    app.wait_text(euro("400,00"))
    app.wait_text("als Zahl")
    app.wait_text(re.compile("^Sonstiges"))  # an unknown category
    app.tap_node(by_label(app, "Voriger Monat"))
    app.tap_node(by_label(app, "Voriger Monat"))
    app.wait_text(month(3)[2])
    app.wait_text("Keine Ausgaben in diesem Monat")
    for _ in range(3):
        app.tap_node(by_label(app, "Nächster Monat"))
    app.wait_text(month(0)[2])
    app.tap_node(by_label(app, "Nächster Monat"))  # disabled: there is no future to show
    app.wait_text(month(0)[2])


def export(app):
    year, index, _ = month(0)
    name = f"Budget-{year}-{index:02}.csv"
    app.tap_text("Exportieren")
    app.wait_text("Export fertig")
    app.wait_text(f"2 Ausgaben in „{name}“")
    app.shot("7-export")
    app.tap_text("OK")
    app.no_text("Export fertig")
    want = (f'\ufeffDatum;Kategorie;Betrag;Notiz\r\n{year}-{index:02}-02;Lebensmittel;49,75;"Brot ""dunkel""; Käse"\r\n'
            f'{year}-{index:02}-01;Miete;250,25;\r\n').encode()
    have = next(app.data.rglob("Documents/" + name)).read_bytes()
    app.expect(have == want, f"the CSV file is {have!r}")


def change_and_delete(app):
    row = app.wait_text('Brot "dunkel"; Käse')
    y = (row.rect[1] + row.rect[3]) // 2
    app.cmd(f"drag 500 {y} 300 {y} 300")
    app.settle()
    app.shot("8-delete")
    app.tap_text("Löschen")
    app.wait_text("Miete (100\u00a0%)")
    app.expect({e["id"] for e in saved(app)["expenses"]} == set("acdefg"), "the file after deleting b")
    app.expect(next(app.data.rglob("expenses.bak"), None) is not None, "no backup of the file")

    app.tap_text("Miete")
    app.wait_text("Ausgabe ändern")
    field(app, "Betrag", euro("250,25"))
    app.tap_node(by_label(app, "Betrag"))
    app.type("5")
    field(app, "Betrag", euro("2.502,55"))
    app.tap_text("Sichern")
    app.wait_text("Miete (100\u00a0%)")
    app.wait_text(euro("2.502,55"))
    app.tap_text("Miete")
    app.wait_text("Ausgabe ändern")
    app.tap_text("Abbrechen")
    app.no_text("Ausgabe ändern")


def other_region(app):
    # The book stays in euros; the formats and texts follow the device.
    app.relaunch("--locale", "en_US")
    app.wait_text("Budget")
    app.wait_text(month(0, "en")[2])
    app.wait_text("€2,502.55")
    app.wait_text("Rent (100%)")
    app.wait_text("Export")
    app.cmd("rotate landscape")
    app.settle()
    app.wait_text("€2,502.55")
    app.shot("9-landscape")
    # Beside the notch, a section's title starts where the texts of its rows do.
    app.expect(app.wait_text("CATEGORIES").rect[0] == app.wait_text("Rent (100%)").rect[0] > 100, "the title is not above the rows")


def check(app):
    enter_expense(app)
    months_and_chart(app)
    export(app)
    change_and_delete(app)
    other_region(app)
