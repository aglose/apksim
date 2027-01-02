"""Storefront: a shop. Finds things, puts them into the cart, and pays after a few mistakes."""
ARGS = ["--locale", "en_US"]


def center(app, text):
    a, b, c, d = app.wait_text(text).rect
    return (a + c) // 2, (b + d) // 2


def steps(app, label, times):
    """The + of the stepper with this label."""
    for _ in range(times):
        y = center(app, label)[1]
        app.tap(710, y)


def fill(app, hint, text):
    app.tap_text(hint)
    app.type(text)


def browses(app):
    app.wait_text("Photo of Brass Pen")
    app.wait_text("No photo")  # a file that is not there
    app.wait_text("Sold out")
    app.tap_text("Kitchen")
    app.no_text("Brass Pen")
    app.tap_text("Sort")
    app.tap_text("Price")
    mug, board = center(app, "Speckled Mug"), center(app, "Oak Board")
    app.expect(mug[1] == board[1] and mug[0] < board[0], f"not by price: {mug} {board}")
    app.tap_text("Remember Oak Board")
    app.wait_text("Forget Oak Board")
    app.tap_text("All")
    app.tap_text("Products")
    app.type("wool")
    app.wait_text("Wool Blanket")
    app.no_text("Speckled Mug")
    app.type("en")
    app.wait_text("No Results for “woolen”")
    app.tap_text("Cancel")
    app.wait_text("Speckled Mug")


def buys(app):
    app.tap_text("Speckled Mug")
    app.wait_text("Holds 350 ml.")
    app.wait_text("€12.00")
    steps(app, "Quantity: 1", 1)
    app.wait_text("Quantity: 2")
    app.wait_text("€24.00")
    app.tap_text("Add to Cart")
    app.tap_text("Oak Board")  # from the row of other things
    app.wait_text("€34.00")
    app.tap_text("Add to Cart")
    app.tap_text("Add to Cart")
    app.tap_text("Add to Cart")  # no more than there are
    app.cmd("back")
    app.settle()
    app.wait_text("Holds 350 ml.")
    app.cmd("back")
    app.settle()
    app.tap_text("All")
    app.tap_text("Wall Clock")
    app.wait_text("Sold Out")
    app.tap_text("Sold Out")
    app.tap_text("Cart")
    app.wait_text("€92.00")  # 2 x 12 + 2 x 34
    app.wait_text("€5.90")
    app.wait_text("€97.90")


def changes(app):
    x, y = center(app, "Speckled Mug")
    app.tap(690, y + 16)
    app.wait_text("€104.00")
    app.wait_text("Free")
    fill(app, "Code", "spring10")
    app.cmd("key ENTER")  # the keyboard covers the sums
    app.wait_text("-€10.40")
    app.wait_text("€99.50")
    x, y = center(app, "Speckled Mug")
    app.cmd(f"swipe 600 {y} 300 {y}")
    app.tap_text("Delete")
    app.no_text("Speckled Mug")
    app.wait_text("-€6.80")
    app.wait_text("€67.10")


def pays(app):
    app.tap_text("Check Out")
    app.wait_text("Checkout")
    app.tap_text(PAY)
    for t in ("Please enter your name.", "This email address is not complete.", "A postcode has five digits.", "Please accept the terms."):
        app.wait_text(t)
    app.type("Robin")  # the name has the focus now
    app.no_text("Please enter your name.")
    fill(app, "Email", "broke@example.com")
    app.no_text("This email address is not complete.")
    fill(app, "Postcode", "12a34567")
    app.no_text("A postcode has five digits.")
    app.wait_text("12345")
    app.cmd("key enter")
    app.wait_text("Arrives in 3 to 5 days.")
    app.tap_text("Standard")
    app.tap_text("Express")
    app.wait_text("Arrives in 1 to 2 days.")
    app.tap_text("It Is a Gift")
    app.wait_text("A few words")
    app.tap_text("I accept the terms")
    app.no_text("Please accept the terms.")
    app.tap_text(PAY)
    app.wait_text("Your card was declined.")
    app.wait_text("Nothing was charged. Try another email address.")
    app.tap_text("Try Again")
    for _ in range(len("broke@example.com")):
        app.cmd("key delete")
    app.type("robin@example.com")
    app.tap_text(PAY)
    app.wait_text("Thank You")
    app.wait_text("Order 1042 for Robin comes to €67.10.")
    app.tap_text("OK")
    app.wait_text("Your Cart Is Empty")


PAY = "Pay €67.10"


def remembers(app):
    app.tap_text("Favorites")
    app.wait_text("Oak Board")
    app.relaunch()
    app.tap_text("Favorites")
    app.tap_text("Oak Board")
    app.wait_text("One piece of oak, oiled.")
    app.cmd("back")
    app.settle()
    x, y = center(app, "Oak Board")
    app.cmd(f"swipe 600 {y} 300 {y}")
    app.tap_text("Delete")
    app.wait_text("No Favorites")
    app.tap_text("Browse Products")
    app.wait_text("Storefront")


def check(app):
    for step in (browses, buys, changes, pays, remembers):
        step(app)
