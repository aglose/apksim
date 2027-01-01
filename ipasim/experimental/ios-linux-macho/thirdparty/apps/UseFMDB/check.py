"""FMDB: a queue, statements with every kind of value, transactions, rollback, functions, errors; the file is read here with Python's SQLite."""
import re
import sqlite3

ARGS = ["--locale", "en_US", "--timezone", "UTC"]


def check(app):
    def rows(sql):
        db = sqlite3.connect(next(app.data.rglob("shelf.db")))
        try:
            return db.execute(sql).fetchall()
        finally:
            db.close()

    def add(title):
        app.tap_text("Add")
        app.wait_text("New Book")
        app.type(title)
        app.tap_text("Save")
        app.no_text("New Book")

    app.wait_text(re.compile("^0 books, 0 pages"))
    add("Middlemarch")
    app.wait_text("1 books, 110 pages, newest Nov 14, 2023")
    app.wait_text("M · 110 pages · 14 Nov 2023 · 22 bytes")
    add("Jane Eyre")
    app.wait_text("JE · 90 pages · 14 Nov 2023 · 18 bytes")
    app.expect(rows("select title, pages, added, rating, cover from book order by id") ==
               [("Middlemarch", 110, 1700000000.0, None, "Middlemarch".encode("utf-16le")), ("Jane Eyre", 90, 1700000000.0, None, "Jane Eyre".encode("utf-16le"))],
               str(rows("select * from book")))
    add("Jane Eyre")  # unique
    app.wait_text("19: UNIQUE constraint failed: book.title")
    app.expect(rows("select count(*) from book") == [(2,)], "the duplicate")

    app.tap_text("More")
    app.tap_text("Import Badly")
    app.wait_text(re.compile("^Rolled back\\\\n2 books"))
    app.wait_for("the reason", lambda: any("import: 19 NOT NULL constraint failed: book.title" in s for s in app.log))
    app.expect(rows("select count(*) from book") == [(2,)], "the rollback")
    app.tap_text("More")
    app.tap_text("Import 200")
    app.wait_text(re.compile("^Imported\\\\n202 books, 40100 pages, newest Nov 14, 2023$"))
    app.expect(rows("select count(*), sum(pages), max(title) from book") == [(202, 40100, "Volume 199")], str(rows("select count(*), sum(pages) from book")))

    app.tap_text("Title or initials")
    app.type("je")
    app.no_text("Middlemarch")
    app.expect(not app.find("Jane Eyre"), "je is neither in a title nor its initials")
    app.cmd("key BACKSPACE")
    app.cmd("key BACKSPACE")
    app.type("JE")
    app.wait_text("Jane Eyre")
    app.shot("search")
    app.tap_text("More")
    app.tap_text("Trials")
    app.wait_text(re.compile("^All trials pass"))

    app.relaunch()
    app.wait_text(re.compile("^202 books"))
    app.wait_text("Jane Eyre")
