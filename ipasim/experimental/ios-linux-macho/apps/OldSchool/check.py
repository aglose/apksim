"""FuelLog: a 2010 app without ARC or scenes. Fill-ups by vehicle, alert views, action sheets, an exporter on its own thread."""
import re


def scale(app):
    return float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])


def part(app, text, seconds=10):
    """The node that holds `text`, alone or in a cell's joined label."""
    return app.wait_text(re.compile(re.escape(text)), seconds)


def gone(app, text):
    app.no_text(re.compile(re.escape(text)))


def near(a, b, by=3):
    return all(abs(x - y) <= by for x, y in zip(a, b))


def check(app):
    s = scale(app)
    # The list: vehicles in alphabetical order, newest first, numbers through NSNumberFormatter and NSDecimalNumber.
    app.wait_text("Fuel Log")
    part(app, "Golf – 7.1 l/100 km")
    part(app, "Transporter – 9.0 l/100 km")
    part(app, "Mar 11, 2010, 610 km")
    app.expect(part(app, "Mar 19, 2010, 478 km").rect[1] < part(app, "Mar 2, 2010, 512 km").rect[1], "newest first")
    app.wait_text("Never exported")
    app.shot("list")

    # The graph in the table's header, drawn with Core Graphics: a green bar and a red one.
    graph = app.wait_text("Economy of 2 vehicles")
    x, y = graph.rect[0], graph.rect[1]
    app.expect(near(app.pixel(x + 3 * s, y + 15 * s), (0, 153, 51)), "Golf's bar is green")
    app.expect(near(app.pixel(x + 3 * s, y + 37 * s), (204, 26, 26)), "Transporter's bar is red")
    app.expect(near(app.pixel(graph.rect[2] - 3 * s, y + 37 * s), (242, 242, 242)), "the graph's background")

    # Sorted by economy.
    app.tap_text("Economy")
    app.wait_for("the order by economy", lambda: part(app, "Mar 2, 2010").rect[1] < part(app, "Mar 19, 2010").rect[1])
    app.tap_text("Date")
    app.wait_for("the order by date", lambda: part(app, "Mar 19, 2010").rect[1] < part(app, "Mar 2, 2010").rect[1])

    # A new entry: a refused character, an alert view for a missing number, fields one after the other with Return.
    app.tap_text("Add")
    app.wait_text("Fill-up")
    part(app, "Economy is only exact between two full tanks.")
    app.type("x")
    app.tap_text("Save")
    app.wait_text("Incomplete Entry")
    app.wait_text("The distance must be a number above zero.")
    app.shot("alert")
    app.tap_text("OK")
    app.no_text("Incomplete Entry")
    for text in ("500", "40", "1.5"):
        app.type(text)
        app.cmd("key ENTER")
        app.settle()
    app.type("Test; note")
    app.shot("editor")
    app.tap_text("Save")
    app.no_text("Fill-up")
    part(app, "8.0 l/100 km")
    part(app, "Golf – 7.4 l/100 km")
    part(app, ", 500 km")
    app.tap_text("Undo")
    gone(app, ", 500 km")
    part(app, "Golf – 7.1 l/100 km")

    # Swipe to delete, and back.
    row = part(app, "Mar 19, 2010, 478 km").rect
    w = int(app.cmd("display").split("x")[0])
    middle = (row[1] + row[3]) // 2
    app.cmd(f"drag {int(w * 0.8)} {middle} {int(w * 0.5)} {middle} 300")
    app.settle()
    app.shot("swiped")
    app.tap_text("Delete")
    gone(app, "Mar 19, 2010")
    part(app, "Golf – 7.0 l/100 km")
    app.tap_text("Undo")
    part(app, "Mar 19, 2010, 478 km")

    # An action sheet whose buttons are added one by one.
    app.tap_text("Clear")
    app.wait_text("Delete all 3 fill-ups?")
    app.wait_text("Delete All")
    app.wait_text("Only Transporter")
    app.shot("sheet")
    app.tap_text("Only Golf")
    gone(app, "Golf")
    part(app, "Transporter – 9.0 l/100 km")
    app.tap_text("Undo")
    app.expect(part(app, "Mar 19, 2010, 478 km").rect[1] < part(app, "Mar 2, 2010, 512 km").rect[1], "undone in order")
    app.tap_text("Clear")
    app.tap_text("Cancel")
    app.no_text("Delete all 3 fill-ups?")
    app.tap_text("Clear")
    app.tap_text("Delete All")
    part(app, "No fill-ups yet.")
    app.tap_text("Undo")
    part(app, "Mar 11, 2010, 610 km")

    # The exporter's thread, and what it leaves in memory: every copied entry was freed by its pool.
    app.tap_text("Export")
    app.wait_text("Exported 6000 rows", 60)
    app.tap_text("About")
    app.wait_text("1.4.2 (87)")
    app.wait_text("Golf;2010-03-02;512;35.80;50.08")
    app.wait_text("OK, 3")
    rows = [n.text for n in app.nodes()]
    app.expect("3" in rows, f"entries in memory: {rows}")
    app.shot("about")
    app.cmd("back")
    app.settle()

    # Details; an alert view with a text field whose button wakes up with the first character.
    app.tap_node(part(app, "Mar 19, 2010, 478 km"))
    app.wait_text("48.81 €")
    app.wait_text("34.40 l")
    app.wait_text("478 km")
    app.shot("detail")
    app.tap_text("Delete Fill-up")
    app.wait_text("Delete this fill-up?")
    app.tap_text("Keep")
    app.no_text("Delete this fill-up?")
    app.wait_text("48.81 €")
    app.cmd("back")
    app.settle()
    app.tap_node(part(app, "Mar 11, 2010, 610 km"))
    app.wait_text("Moving house & back; two stops")
    app.wait_text("Partial")
    app.wait_text("69.50 €")
    app.tap_text("Rename Vehicle…")
    app.wait_text("Rename Vehicle")
    app.tap_text("Rename")
    app.wait_text("All of its fill-ups are renamed.")  # disabled: the alert stays
    app.type("Bus")
    app.shot("rename")
    app.tap_text("Rename")
    app.no_text("All of its fill-ups are renamed.")
    app.wait_text("Bus")
    app.cmd("back")
    app.settle()
    part(app, "Bus – 9.0 l/100 km")
    app.expect(part(app, "Bus –").rect[1] < part(app, "Golf –").rect[1], "sorted by the new name")
    app.tap_node(part(app, "Mar 2, 2010, 512 km"))
    app.tap_text("Delete Fill-up")
    app.tap_text("Delete")
    app.wait_text("Fuel Log")
    gone(app, "Mar 2, 2010")

    # Rotation: springs and struts in the header.
    width = app.wait_text("Economy of 2 vehicles").rect
    app.cmd("rotate landscape")
    app.settle()
    wide = app.wait_text("Economy of 2 vehicles").rect
    app.expect(wide[2] - wide[0] > width[2] - width[0] + 100 * s, f"the graph grows: {width} {wide}")
    app.shot("landscape")
    app.cmd("rotate portrait")
    app.settle()

    # Kept in a property list; then the same data in German.
    app.relaunch()
    part(app, "Bus – 9.0 l/100 km")
    part(app, "Golf – 7.2 l/100 km")
    gone(app, "Mar 2, 2010")
    app.tap_text("About")
    app.wait_text("OK, 2")
    app.expect(sum(n.text == "2" for n in app.nodes()) == 2, "second launch, two entries in memory")
    app.relaunch("--locale", "de_DE")
    app.wait_text("Tankbuch")
    app.wait_text("Verbrauch")
    app.wait_text("Noch nie exportiert")
    part(app, "Golf – 7,2 l/100 km")
    part(app, "19.03.2010, 478 km")
    app.shot("german")
    app.tap_node(part(app, "19.03.2010, 478 km"))
    app.wait_text("34,40 l")
    app.wait_text("48,81 €")
