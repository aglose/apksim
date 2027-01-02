"""JSON to objects and back with JSONModel and MJExtension, archives with SSZipArchive, and what a page of WebViewJavascriptBridge can do here."""
import zipfile

ARGS = ["--locale", "en_US", "--timezone", "UTC"]
# The bridge lives from the page's scripts, and none runs here: the page shows, and neither side hears of the other.
GAPS = ['web pages (the plugin "web" is not there: PLUGINS.md)']


def check(app):
    app.tap_text("Order")
    for line in ("\u00c4pfel: 1.50, 12 left, fresh #c81e1e", "Bread: 2.25, 3 left", "http://example.com/a%20b?q=%C3%A4 since 2020-02-29 12:30:00 +0000",
                 "the same again: 1", "out of the archive: 1", "1 (\\n    products\\n)"):
        app.wait_text(line)
    app.keep("order")
    app.tap_text("Clear")
    app.tap_text("People")
    for line in ("Ann is number 5, has 12345678901234567890.12, big", "born 642902400", "Bob and Eve work for Ann",
                 "archived: Ann, 12345678901234567890.12, 2"):
        app.wait_text(line)
    app.expect(any('{"id":"6","names":[{"full":"Bob"}],"size":0}' == n.text.replace("\\", "") for n in app.nodes()), "an object as JSON")
    app.keep("people")
    app.tap_text("Clear")
    app.tap_text("Zip")
    for line in ("zipped: 1, wants a password: 1", "with a wrong one: 0, failed to open file in zip file", "file 2 of 2",
                 "unzipped: 1, order.json sub sub/Gr\u00f6\u00dfe.json"):
        app.wait_text(line)
    # Another program reads the archive too.
    with zipfile.ZipFile(app.data / "Documents/catalogue.zip") as z:
        app.expect(sorted(z.namelist()) == ["order.json", "sub/Gr\u00f6\u00dfe.json"], f"the names in the archive: {z.namelist()}")
    app.cmd("appearance dark")
    app.settle()
    app.keep("zip-dark")
    app.tap_text("Page")
    app.wait_for("the page", lambda: any("page loaded" in s for s in app.log))
    app.expect(any("no price yet" in n.text for n in app.nodes()), "the page's text")
    app.keep("page")
