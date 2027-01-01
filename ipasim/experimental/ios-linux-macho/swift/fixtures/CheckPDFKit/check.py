"""PDFKit: the numbers of its kinds as Xcode has them, documents, text, annotations and forms by the app itself, then the view under a finger."""
import pathlib
import re
import time

SECONDS = 90
HEADER = pathlib.Path(__file__).resolve().parents[3] / "sdk" / "include" / "PDFKit" / "PDFKit.h"


def numbers():
    """What our header has for each kind, without the names for nothing and anything."""
    kinds = {}
    for name, body in re.findall(r"typedef NS_(?:ENUM|OPTIONS)\(\w+, (\w+)\) \{(.*?)\};", HEADER.read_text(), re.S):
        n, all_ = -1, []
        for word, _, value in re.findall(r"(\w+)( = ([^,\n]+))?(?=[,\s])", re.sub(r"//.*", "", body)):
            n = eval(value.replace("NSIntegerMax", "-1")) if value else n + 1
            if word not in ("kPDFNoArea", "kPDFAnyArea"):
                all_.append(n)
        kinds[name] = all_
    return kinds


def check(app):
    app.expect(not [s for s in app.log if s.startswith("FAIL")], "\n".join(s for s in app.log if s.startswith("FAIL")))
    app.expect(any(s.startswith("DONE") and s.endswith(" 0 failed") for s in app.log), app.tail())
    theirs = {s.split()[1]: [int(n) for n in s.split()[2:]] for s in app.log if s.startswith("NUMBERS ")}
    app.expect(len(theirs) >= 15, f"{len(theirs)} kinds")  # one more from iOS 18
    ours = numbers() if HEADER.exists() else theirs  # an image with the runner has no headers
    app.expect(not (other := {k: (v, ours.get(k)) for k, v in theirs.items() if v != ours.get(k)}), f"other numbers than Xcode's: {other}")


    def status(text):
        app.wait_text(re.compile(text))

    status(r"page 1 of 3, \d+%, nothing")
    app.keep("sample")
    app.wait_text("has three lines")  # each line is there for a reader

    # The buttons
    app.tap_text("Next")
    status(r"page 2 of 3.* back ")
    app.tap_text("Above")  # a view of the app's over the second page
    app.wait_text("pressed above")
    app.tap_text("Last")
    status("page 3 of 3")
    app.tap_text("Back")
    status(r"page 2 of 3.*backforward")
    app.tap_text("Forward")
    status("page 3 of 3")
    app.tap_text("Previous")
    status("page 2 of 3")
    fit = int(re.search(r"(\d+)%", app.find(re.compile("^page ")).text)[1])
    app.tap_text("Larger")
    status(f" {round(fit * 2 ** .5)}%| {round(fit * 2 ** .5) + 1}%| {round(fit * 2 ** .5) - 1}%")
    app.tap_text("Fit")
    status(f" {fit}%")
    app.keep("fit")

    # A tap on a link, a word pressed for long, its end dragged on, and copied
    app.tap_text("Previous")
    status("page 1 of 3")
    line = app.wait_text("has three lines").rect
    middle, letter = (line[1] + line[3]) // 2, (line[2] - line[0]) / 15
    app.cmd(f"touch down {line[0] + 6 * letter:.0f} {middle}")
    time.sleep(1)
    app.cmd(f"touch up {line[0] + 6 * letter:.0f} {middle}")
    app.settle()
    status("three, found")
    app.keep("selected")
    end = int(line[0] + 9 * letter)
    app.cmd(f"drag {end} {line[3] + 8} {line[2] + 10} {line[3] + 10} 300")
    app.settle()
    status("three lines, found")
    app.tap_text("Copy")
    app.expect(app.cmd("clipboard") == "three lines", app.cmd("clipboard"))
    app.tap((line[0] + line[2]) / 2, line[3] + 300)
    status("nothing, found")
    first = app.wait_text("The first page").rect
    app.tap((first[0] + first[2]) / 2, (first[1] + first[3]) / 2)
    status(r"page 3 of 3.*hits 1 back")

    # The document's search and the system's
    app.tap_text("Search")
    status(r"page, found 2")
    app.tap_text("Back")
    app.keep("found")
    app.tap_text("Find")
    app.type("words")
    app.wait_text("2 of 2")  # from what is selected on
    status("page 3 of 3")
    app.tap_text("Find Next")
    app.wait_text("1 of 2")
    status("page 1 of 3")
    app.keep("finding")
    app.tap_text("Done")

    # One page at a time, two beside one another, and pages that are swiped
    app.tap_text("Single")
    status("page 1 of 3")
    app.expect(not app.find("Another page is"), "one page alone")
    app.tap_text("Next")
    status("page 2 of 3")
    app.expect(not app.find("The first page") and app.find("Another page is"), "and the next one")
    app.tap_text("Double")
    one, two = app.wait_text("The first page").rect, app.wait_text("Another page is").rect
    app.expect(two[0] > one[2] and abs(two[1] - one[1]) < 60, f"side by side: {one} {two}")
    app.keep("double")
    app.tap_text("Column")
    app.tap_text("Swipe")
    app.tap_text("Previous") if app.find(re.compile("^page 2")) else None
    status("page 1 of 3")
    app.cmd("swipe 700 900 80 900 200")
    app.settle()
    status("page 2 of 3")
    app.keep("swiped")
    app.tap_text("Swipe")
    status("page 2 of 3")

    # A small page, and two fingers
    app.tap(230, 1560)
    status("page 3 of 3")
    app.tap(50, 1560)
    status("page 1 of 3")
    app.cmd("touch down 350 900 0")
    app.cmd("touch down 450 900 1")
    for i in range(1, 11):
        app.cmd(f"touch move {350 - 10 * i} 900 0")
        app.cmd(f"touch move {450 + 10 * i} 900 1")
    app.cmd("touch up 250 900 0")
    app.cmd("touch up 550 900 1")
    app.settle()
    scale = int(re.search(r"(\d+)%", app.find(re.compile("^page ")).text)[1])
    app.expect(scale > 2 * fit, f"{scale}% after two fingers")
    app.keep("near")
    app.tap_text("Fit")

    # A form: text, a box, two sizes, a choice, and the button that clears them
    app.tap_text("Form")
    status(r"page iv of 1.* Ann,off,on,off,g,off,-$")
    app.keep("form")
    app.tap_text("Your name")
    app.type(" and all the others")  # twelve letters fit
    app.wait_text(re.compile("Ann"))
    app.tap_text("agree")
    status(r"on,on,off,g")
    app.tap_text("size")
    large = [n for n in app.nodes() if n.text == "size"][-1]
    app.tap_node(large)
    status(r"on,off,on,g")
    app.tap_node(large)  # one of them stays on
    status(r"on,off,on,g")
    app.tap_text("colour")
    app.tap_text("Red")
    app.tap_text("Fit")  # so that the app looks again
    status(r"on,off,on,r")
    app.keep("filled")
    app.tap_text("Clear")
    status(r"Nobody,off,off,off,-")
    app.tap_text("https://example.com/a")
    app.wait_text(re.compile("link https://example.com/a$"))
    app.tap_text("Look here")
    app.wait_text("Bea")
    app.tap_text("Done")
    app.no_text("Bea")
    app.expect(not app.gaps(), app.gaps())
