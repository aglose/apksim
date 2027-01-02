"""SwiftUI's data: @AppStorage, @SceneStorage, @FetchRequest, @SectionedFetchRequest and @Query, and changes that come from elsewhere."""


def check(app):
    app.wait_text("greeting from the scene")
    defaults(app)
    scene(app)
    fetch(app)
    sections(app)
    models(app)
    observed(app)
    app.tap_text("Models")
    app.settle()
    app.relaunch()
    again(app)


def rows(app, start):
    return [n.text for n in sorted(app.nodes(), key=lambda n: n.rect[1]) if n.text and n.text.startswith(start)]


def defaults(app):
    app.wait_text("flag false, count 3, ratio 0.50, name nobody")
    app.wait_text("maybe nil, nil, size small, level nil")
    app.wait_text("page a, data 2, mine 0")
    app.tap_text("write")
    app.wait_text("flag true, count 4, ratio 0.75, name somebody")
    app.wait_text("maybe this, 7, size large, level 2")
    app.wait_text("page b, data 3, mine 9")
    app.tap_text("take back")
    app.wait_text("maybe nil, nil, size large, level nil")
    app.tap_text("elsewhere")
    app.wait_text("flag true, count 40, ratio 0.75, name somebody")
    app.wait_text("page b, data 3, mine 41")
    app.tap_text("another thread")
    app.wait_text("flag true, count 40, ratio 0.75, name thread")
    app.tap_text("child 40")
    app.wait_text("child 50")
    app.wait_text("flag true, count 50, ratio 0.75, name thread")
    app.tap_text("wrong value")
    app.wait_text("flag true, count 3, ratio 0.75, name thread")
    app.wait_text("maybe nil, nil, size small, level nil")
    app.tap_text("row two: 0")
    app.wait_text("row two: 1")
    app.wait_text("row one: 0")
    app.shot("defaults")


def scene(app):
    app.tap_text("Scene")
    app.wait_text("n 0, in the suite 0, not standard 0")
    app.wait_text("draft nil, tab 1")
    app.tap_text("n + 1")
    app.wait_text("n 1, in the suite 1, not standard 0")
    app.tap_text("draft")
    app.wait_text("draft x, tab 2")


def fetch(app):
    app.tap_text("Fetch")
    app.wait_text("4 entries, total 1,596, some 4")
    app.wait_text("food Bread Milk")
    app.wait_text("first is Salary 2,500")
    app.shot("fetch")
    app.tap_text("insert")
    app.wait_text("5 entries, total 1,616, some 5")
    app.wait_text("food Bread Gift Milk")
    app.tap_text("change")
    app.wait_text("first is Salary 2,501")
    app.wait_text("5 entries, total 1,617, some 5")
    app.tap_text("delete")
    app.wait_text("4 entries, total 2,517, some 4")
    app.tap_text("background")
    app.wait_text("5 entries, total 2,522, some 5")
    app.tap_text("least -10,000")
    app.wait_text("5 entries, total 2,522, some 3")
    app.tap_text("expenses")
    app.wait_text("2 entries, total -4, some 3")
    app.tap_text("expenses")
    app.wait_text("5 entries, total 2,522, some 3")
    app.tap_text("by title")
    app.wait_text("first is Salary 2,501")
    app.tap_text("by binding")
    app.wait_text("first is Bread -3")
    app.tap_text("other context")
    app.wait_text("1 entries, total 1, some 1")
    app.tap_text("insert")
    app.wait_text("2 entries, total 21, some 2")
    app.tap_text("other context")
    app.wait_text("5 entries, total 2,522, some 3")
    app.tap_text("show")
    app.no_text("insert")
    app.tap_text("show")
    app.wait_text("5 entries, total 2,522, some 3")


def sections(app):
    app.tap_text("Sections")
    app.wait_text("[food] 3")
    app.expect(rows(app, "[") == ["[food] 3", "[work] 2"], f"the sections in order, not {rows(app, '[')}")
    app.expect(rows(app, "- ") == ["- Bread", "- Gift", "- Milk", "- Late", "- Salary"], f"their entries in order, not {rows(app, '- ')}")
    app.tap_text("without food")
    app.no_text("[food] 3")
    app.tap_text("each its own")
    app.wait_text("[Late] 1")
    app.wait_text("[Salary] 1")


def models(app):
    app.wait_for("one container", lambda: [s for s in app.log if s.startswith("container made, autosave true")])
    app.tap_text("Models")
    app.wait_text("0 notes, 0 pinned, 0 of the part, error no")
    app.tap_text("add")
    app.wait_text("2 notes, 0 pinned, 2 of the part, error no")
    app.expect(rows(app, "Apples")[:1] == ["Apples 0"], "the notes are there")
    app.tap_text("pin Apples 0")
    app.wait_text("2 notes, 1 pinned, 2 of the part, error no")
    app.wait_text("edit Apples 0, pinned")
    app.shot("models")
    app.tap_text("edit Apples 0, pinned")
    app.wait_text("edit Pears 0, free")  # which is first now
    app.wait_text("Zz Apples 0")
    app.tap_text("part ''")
    app.wait_text("2 notes, 1 pinned, 1 of the part, error no")
    app.tap_text("from another")
    app.wait_text("3 notes, 1 pinned, 1 of the part, error no")
    app.tap_text("remove")
    app.wait_text("2 notes, 1 pinned, 1 of the part, error no")
    app.tap_text("local")
    app.wait_text("0 notes, 0 pinned, 0 of the part, error no")
    app.tap_text("add")
    app.wait_text("2 notes, 0 pinned, 1 of the part, error no")
    app.tap_text("local")
    app.wait_text("2 notes, 1 pinned, 1 of the part, error no")
    app.expect(len([s for s in app.log if s.startswith("container made")]) == 1, "the scene's container is made once")


def observed(app):
    app.tap_text("Observed")
    app.wait_text("volume 5 and 5")
    app.tap_text("louder")
    app.wait_text("volume 6 and 6")
    app.tap_text("row 6")
    app.wait_text("volume 12 and 12")
    app.tap_text("quiet")
    app.wait_text("volume 0 and 0")


def again(app):
    """After a relaunch: the page of the scene, the saved notes, the defaults."""
    app.wait_text("2 notes, 1 pinned, 2 of the part, error no")
    app.tap_text("Scene")
    app.wait_text("n 1, in the suite 1, not standard 0")
    app.wait_text("draft x, tab 2")
    app.tap_text("Defaults")
    app.wait_text("flag true, count 3, ratio 0.75, name thread")
