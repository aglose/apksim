"""Fern & Clay, a shop: compositional layout, one store of state, sheets and custom transitions, child controllers,
rotation, and the same screens mirrored in Arabic."""
import re
import time


def scale(app):
    return float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])


def size(app):
    return tuple(int(v) for v in re.match(r"(\d+)x(\d+)", app.cmd("display")).groups())


def part(app, text, seconds=10):
    return app.wait_text(re.compile(re.escape(text)), seconds)


def near(a, b, by=2):
    return abs(a - b) <= by


def press(app, node, seconds=1.0):
    x, y = (node.rect[0] + node.rect[2]) // 2, (node.rect[1] + node.rect[3]) // 2
    app.cmd(f"touch down {x} {y}")
    time.sleep(seconds)
    app.cmd(f"touch up {x} {y}")
    app.settle()


def browse(app, s):
    w, h = size(app)
    vase, bud = app.wait_text("Tall Fern Vase").rect, app.wait_text("Bud Vase").rect
    app.wait_text("$64.00")
    app.wait_text("$7.00")  # half price
    app.wait_text("SALE")
    app.wait_text("7 items")
    app.expect(vase[2] <= w / 2 <= bud[0] and near(vase[1], bud[1]), f"two columns: {vase} {bud}")
    app.shot("browse")
    white = app.pixel(vase[0] - 5 * s, vase[3])
    app.expect(white == (255, 255, 255), f"a cell's background: {white}")

    # The banner turns its page by itself.
    app.wait_for("the second banner", lambda: (n := app.find("Straight from the kiln")) and 0 <= n.rect[0] < w / 2, 12)

    app.tap_text("Cups")
    app.wait_text("3 items")
    app.no_text("Tall Fern Vase")
    app.wait_text("Tea Bowl")
    app.tap_text("All")
    app.wait_text("7 items")

    # A menu on a bar button.
    app.tap_text("Featured")
    app.wait_text("Best rated")
    app.shot("sort-menu")
    app.tap_text("Lowest price")
    app.no_text("Best rated")
    first, second = app.wait_text("Espresso Cup").rect, app.wait_text("Bud Vase").rect
    app.expect(first[0] < w / 2 < second[0] and near(first[1], second[1]), f"by price: {first} {second}")
    app.tap_text("Lowest price")
    app.tap_text("Featured")
    app.wait_for("the first order", lambda: near(app.wait_text("Tall Fern Vase").rect[0], vase[0]))

    # The context menu of a product.
    press(app, app.wait_text("Tall Fern Vase"))
    app.wait_text("Add to cart")
    app.shot("context-menu")
    app.tap_text("Favourite")
    app.no_text("Add to cart")
    press(app, app.wait_text("Tall Fern Vase"))
    app.wait_text("Remove favourite")
    app.tap_text("Add to cart")
    app.no_text("Remove favourite")


def product(app, s):
    w, h = size(app)
    app.tap_text("Ramen Bowl")
    part(app, "Deep, with a foot that stays cool.")
    app.wait_text("1 item")
    app.shot("product")
    # Pulled down a little it comes back; pulled down far it goes.
    app.cmd(f"drag {w // 2} {int(h * 0.3)} {w // 2} {int(h * 0.42)} 400")
    app.settle()
    part(app, "Deep, with a foot that stays cool.")
    app.cmd(f"drag {w // 2} {int(h * 0.25)} {w // 2} {int(h * 0.85)} 500")
    app.settle()
    app.no_text(re.compile("Deep, with a foot"))
    app.wait_text("7 items")

    app.tap_text("Ramen Bowl")
    app.tap_text("Size M")
    title = app.wait_text("Size").rect
    app.expect(h * 0.4 < title[1] < h * 0.62, f"a sheet at half height: {title} of {h}")
    app.shot("size-sheet")
    app.tap_text("Size L")
    app.no_text("Size M")
    app.tap_text("Size guide")
    app.wait_text("S 12 cm · M 18 cm · L 26 cm")
    app.shot("popover")
    app.tap(w / 2, h * 0.15)  # outside of it
    app.no_text("S 12 cm · M 18 cm · L 26 cm")
    row = app.wait_text("1 item").rect
    app.tap(w - 38 * s, (row[1] + row[3]) / 2)  # the stepper's plus
    app.wait_text("2 items")
    app.tap_text("Add to cart")
    app.no_text("Size L")


def cart(app, s):
    w, h = size(app)
    app.tap_text("Cart")
    app.wait_text("S · $64.00")
    app.wait_text("L · $58.00")
    app.wait_text("$122.00")
    app.shot("cart")
    row = app.wait_text("S · $64.00").rect
    app.cmd(f"drag {int(w * 0.7)} {row[1]} {int(w * 0.4)} {row[1]} 300")
    app.settle()
    app.tap_text("Remove")
    app.no_text("Tall Fern Vase")
    app.wait_text("$58.00")

    app.tap_text("Check out")
    app.wait_text("1 of 2: Address")
    app.tap_text("Continue")
    app.wait_text("1 of 2: Address")  # disabled without an address
    caption = app.wait_text("Name").rect
    app.tap(w / 2, caption[3] + 22 * s)
    for text in ("Ines Roth", "1 Harbour Road", "Kiel"):
        app.type(text)
        app.cmd("key ENTER")
        app.settle()
    app.type("241")
    app.wait_text("A postcode has five digits.")
    app.shot("address")
    app.type("03")
    app.no_text("A postcode has five digits.")
    app.cmd("key ENTER")
    app.settle()
    app.tap_text("Continue")
    app.wait_text("2 of 2: Review")
    part(app, "2 × Ramen Bowl")
    app.wait_text("Ines Roth, 1 Harbour Road, 24103 Kiel")
    app.no_text("Postcode")
    app.shot("review")
    app.tap_text("Place order")
    app.wait_text("Thank you!")
    app.wait_text("We send it tomorrow.")
    app.tap_text("Done")
    app.wait_text("Your cart is empty")
    app.no_text("Check out")


def account(app, s):
    w, h = size(app)
    app.tap_text("Account")
    app.wait_text("Kiel")
    app.wait_text("compact × regular")
    app.wait_text("left to right")
    app.cmd("rotate landscape")
    app.settle()
    app.wait_text("compact × compact")
    app.wait_text("to landscape")
    app.shot("account-landscape")
    # The shop in landscape: four columns, the first inside the safe area.
    app.tap_text("Shop")
    tops = [app.wait_text(t).rect[1] for t in ("Tall Fern Vase", "Bud Vase", "Ramen Bowl")]
    app.expect(max(tops) - min(tops) <= 2, f"one row: {tops}")
    app.shot("browse-landscape")
    app.cmd("rotate portrait")
    app.settle()

    # A sheet that asks before it throws edits away.
    app.tap_text("Account")
    app.wait_text("to portrait")
    app.tap_text("Kiel")
    app.wait_text("Postcode")
    app.shot("address-sheet")
    caption = app.wait_text("City").rect
    app.tap(w - 60 * s, caption[3] + 22 * s)
    app.type("x")
    top = app.wait_text("Cancel").rect
    app.cmd(f"swipe {w // 2} {top[1]} {w // 2} {int(h * 0.9)} 200")
    app.settle()
    app.wait_text("Discard changes?")
    app.tap_text("Keep editing")
    app.no_text("Discard changes?")
    app.tap_text("Cancel")
    app.no_text("Postcode")
    app.wait_text("Kiel")


def arabic(app, s, english):
    w, h = size(app)
    app.wait_text("المتجر")
    vase = app.wait_text("Tall Fern Vase").rect
    bud = app.wait_text("Bud Vase").rect
    app.wait_text(re.compile("^[7٧] قطع$"))
    app.expect(near(vase[0], w - english[2]) and near(vase[2], w - english[0]), f"mirrored: {english} {vase} in {w}")
    app.expect(bud[2] <= w / 2 <= vase[0], f"the first column is on the right: {vase} {bud}")
    app.wait_for("the first banner, its text at the right",
                 lambda: (n := app.find("Spring glazes")) and near(n.rect[2], w - 36 * s, 3), 16)
    sort = app.wait_text("مميز").rect
    app.expect(sort[2] < w / 2, f"the bar's trailing button is on the left: {sort}")
    tabs = [max((n for n in app.nodes() if t in (n.text, n.desc)), key=lambda n: n.rect[1]).rect[0] for t in ("المتجر", "السلة", "الحساب")]
    app.expect(tabs == sorted(tabs, reverse=True), f"tabs from right to left: {tabs}")
    app.shot("arabic")
    app.tap_text("الحساب")
    app.wait_text("right to left")
    title, value = app.wait_text("Address").rect, app.wait_text("Kiel").rect
    app.expect(value[2] < title[0], f"the value is left of its title: {title} {value}")
    app.shot("arabic-account")
    app.tap_text("السلة")
    app.wait_text("سلتك فارغة")


def check(app):
    s = scale(app)
    browse(app, s)
    english = app.wait_text("Tall Fern Vase").rect
    product(app, s)
    cart(app, s)
    account(app, s)
    # Dark mode reaches every cell.
    app.tap_text("Shop")
    vase = app.wait_text("Tall Fern Vase").rect
    app.cmd("appearance dark")
    app.settle()
    dark = app.pixel(vase[0] - 5 * s, vase[3])
    app.expect(max(dark) < 50 and dark != (0, 0, 0), f"a cell in dark mode: {dark}")
    app.shot("dark")
    app.cmd("appearance light")
    app.relaunch("--locale", "ar")
    arabic(app, s, english)
