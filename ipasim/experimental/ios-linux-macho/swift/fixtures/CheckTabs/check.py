"""The bar of tabs at the top of an iPad, and the sidebar that it turns into, with UIKit and with SwiftUI; on an iPhone the same tabs at the bottom."""
import time


def go(app, where):
    app.cmd("open checktabs://" + where)
    app.settle()


def said(app, what):
    app.wait_for(f"`{what}` in the log", lambda: any(f"tabs: {what}" in l for l in app.log))


def ask(app, how, what, page="Kit"):
    app.log.clear()
    go(app, f"{page}/{how}")
    said(app, what)


def at(app, name):
    app.wait_text(f"This is {name}")
    app.settle()


def press(app, x, y):
    app.cmd(f"touch down {int(x)} {int(y)}")
    time.sleep(1.2)
    app.cmd(f"touch up {int(x)} {int(y)}")
    app.settle()


def seen(app, text):
    """On an iPad the bar at the bottom is there too, below the screen."""
    return any(text in (n.text, n.desc) and "offscreen" not in n.line for n in app.nodes())


def gone(app, text):
    app.wait_for(f"no {text!r}", lambda: not seen(app, text))


def carry(app, a, b, hold=0.8):
    app.cmd(f"touch down {int(a[0])} {int(a[1])}")
    time.sleep(hold)
    for i in range(1, 9):
        app.cmd(f"touch move {int(a[0] + (b[0] - a[0]) * i / 8)} {int(a[1] + (b[1] - a[1]) * i / 8)}")
        time.sleep(0.05)
    time.sleep(0.3)
    app.cmd(f"touch up {int(b[0])} {int(b[1])}")
    app.settle()


def guide(app, *place):
    """Where the content of the page has its room, for an app that can ask."""
    ask(app, "guide", "guide")
    line = next(l for l in app.log if "tabs: guide" in l)
    app.expect(line.endswith(" none") or line.endswith("guide " + " ".join(map(str, place))), f"{line} for {place}")


def turn(app, how):
    app.cmd("rotate " + how)
    app.settle()


def center(n):
    return (n.rect[0] + n.rect[2]) / 2, (n.rect[1] + n.rect[3]) / 2


def check(app):
    app.wait_text("page none")
    go(app, "Views")  # on an iPhone the tabs of a section stand by themselves, and one is under More
    app.wait_text("bar bottom sections no")
    app.shot("phone")
    app.expect(not seen(app, "Kinds"), "no section on an iPhone")
    app.tap_text("Fruit")
    at(app, "fruit")
    go(app, "Kit")
    at(app, "Home")
    app.tap_text("Shelf")
    at(app, "Shelf")
    ask(app, "state", "at shelf index 2 side hidden false")
    app.tap_text("Rest")
    at(app, "Old")
    app.shot("phone-kit")
    app.relaunch("--device", "iPad")
    app.wait_text("page none")
    for f in (old, six, kit, stays, sidebar, arranged, views, side_views, arranged_views, plain, some):
        f(app)


def old(app):
    go(app, "Old")
    at(app, "One")
    app.shot("old")
    one, two = app.wait_text("One"), app.wait_text("Two")
    app.expect(one.rect[1] < 150 and abs(one.rect[1] - two.rect[1]) < 2, "the tabs are at the top")
    app.expect(app.find("This is One").rect[1] > one.rect[3], "the page is below them")
    app.tap_node(two)
    app.wait_text("This is Two")
    app.settle()
    add = app.wait_text("Add")
    app.expect(abs(center(add)[1] - center(two)[1]) < 6, "buttons of a page are in the same row")


def numbers(app):
    """Those of Xcode, where it built the app, against those of our headers."""
    theirs = {l.split()[1]: [int(n) for n in l.split()[2:]] for l in app.log if l.startswith("NUMBERS ")}
    app.expect(len(theirs) == 4, f"{theirs}")
    app.expect(all(v == list(range(len(v))) for v in theirs.values()), f"numbers in the order of the names: {theirs}")


def kit(app):
    app.log.clear()
    go(app, "Kit")
    opens = any("tabs: search opens" in l for l in app.log)
    at(app, "Home")
    app.shot("top")
    ask(app, "state", "at home index 0 side hidden true")
    ask(app, "numbers", "numbers told")
    numbers(app)
    guide(app, 0, 68, 820)
    app.log.clear()
    app.tap_text("Inbox")
    at(app, "Inbox")
    said(app, "picked inbox after home")
    app.tap_text("Shelf")
    at(app, "Shelf")
    go(app, "Kit/bread")  # a tab below the group, by the app: on the stack over what the group shows
    at(app, "Bread")
    app.shot("bread")
    bread = min((n for n in app.nodes() if n.text == "Bread"), key=lambda n: n.rect[2] - n.rect[0])  # the bar has the title as its name
    home = app.wait_text("Home")
    app.expect(bread.rect[2] < home.rect[0] and abs(center(bread)[1] - center(home)[1]) < 8, f"the title is before the tabs, in one row with them: {bread.rect}, {home.rect}")
    app.log.clear()
    app.tap_text("Shelf")  # the user goes back by the button of the bar
    app.settle()
    said(app, "picked shelf after bread")
    at(app, "Shelf")
    go(app, "Kit/hide")
    app.expect(not seen(app, "Inbox"), "no bar")
    go(app, "Kit/show")
    app.wait_text("Inbox")
    go(app, "Kit/rename")
    app.wait_text("House")
    app.expect(not seen(app, "3"), "no badge")
    app.tap_text("Search")
    at(app, "Find")
    if opens:
        app.type("pear")
        app.wait_text("pear")
        app.tap_text("Cancel")
        at(app, "Shelf")  # the tab before the search is there again


def stays(app):
    """What was pushed below a tab of a group is there when the user comes back to it."""
    go(app, "Kit")
    app.tap_text("Shelf")
    at(app, "Shelf")
    go(app, "Kit/bread")
    at(app, "Bread")
    go(app, "Kit/push")
    at(app, "Slice")
    app.tap_text("Inbox")
    at(app, "Inbox")
    go(app, "Kit/bread")
    at(app, "Slice")
    ask(app, "slide", "slid")
    app.wait_text("Inbox")
    app.settle()
    ask(app, "blink", "blinked false 1.0")
    app.wait_text("Inbox")
    app.settle()
    # Back twice, from the pushed page and from the bread, and on from the shelf: the new page is the shelf's.
    go(app, "Kit/pop")
    at(app, "Bread")
    go(app, "Kit/pop")
    at(app, "Shelf")
    go(app, "Kit/push")
    at(app, "Slice")
    go(app, "Kit/bread")
    at(app, "Bread")
    app.tap_text("Home")
    at(app, "Home")


def six(app):
    """An iPad's bar at the top shows every tab; narrow, the last two are behind More, and come back when it is wide."""
    go(app, "Six")
    at(app, "One")
    app.shot("six")
    app.expect(not seen(app, "More"), "there is room for all")
    app.tap_text("Six")
    at(app, "Six")
    app.tap_text("Five")
    at(app, "Left")
    at(app, "Five")
    bar, left = app.wait_text("Two"), app.find("This is Left")
    app.expect(left.rect[1] >= bar.rect[3], f"the columns begin below the tabs: {left.rect}, {bar.rect}")
    go(app, "Six/narrow")
    app.wait_text("More")
    app.shot("six-narrow")
    app.tap_text("One")
    at(app, "One")
    app.tap_text("More")
    at(app, "Five")  # More opens where it was left; once more, and it shows its list
    app.tap_text("More")
    app.settle()
    app.tap_text("Six")
    at(app, "Six")
    go(app, "Six/wide")
    gone(app, "More")
    at(app, "Six")
    app.tap_text("Five")
    at(app, "Five")
    app.tap_text("One")
    at(app, "One")


def some(app):
    """Tabs that a condition takes away and brings back, and a label that is said in the body of a view."""
    go(app, "Some")
    at(app, "first")
    app.tap_text("Count 0")
    app.tap_text("Second")
    at(app, "second")
    for there in (False, True, False, True):
        go(app, "Some/third")
        if there:
            app.wait_text("Third")
        else:
            gone(app, "Third")
        at(app, "second")
    app.tap_text("Third")
    at(app, "third")
    app.tap_text("Fourth")
    at(app, "fourth")
    app.tap_text("Show Sidebar")
    app.settle()
    app.shot("some-side")
    app.wait_text("Second")
    app.tap_text("First")
    at(app, "first")
    app.wait_text("Count 1")


def sidebar(app):
    go(app, "Kit")
    at(app, "Home")
    app.log.clear()
    app.tap_text("Show Sidebar")
    said(app, "side shown")
    app.wait_text("The shop")
    app.shot("side")
    app.expect(app.find("This is Home").rect[0] > 640, "in portrait the sidebar lies over the page, whose content keeps out of its way")
    for t in ("All rights", "Account", "Add a kind", "New mail", "cold"):
        app.wait_text(t)
    app.expect(not seen(app, "Older"), "a group that begins closed")
    app.tap_text("Bread")
    at(app, "Bread")
    app.wait_text("warm")
    app.tap_text("Add a kind")
    said(app, "add")
    app.tap_text("Rest")
    app.wait_text("Older")
    x, y = center(app.wait_text("Fruit"))
    press(app, x, y)
    app.tap_text("Eat Fruit")
    said(app, "eat fruit")
    x, y = center(app.wait_text("Fruit"))
    app.cmd(f"swipe {int(x + 200)} {int(y)} {int(x)} {int(y)} 250")
    app.settle()
    app.tap_text("Drop")
    said(app, "drop fruit")
    app.log.clear()
    app.tap_text("Hide Sidebar")
    said(app, "side hidden")
    app.expect(not seen(app, "The shop"), "no sidebar")
    turn(app, "landscape")
    app.tap_text("Show Sidebar")
    app.wait_text("The shop")
    app.shot("side-wide")
    guide(app, 320, 24, 860)
    go(app, "Kit")  # a new one: in landscape the sidebar is there from the start
    app.wait_text("The shop")


def arranged(app):
    app.log.clear()
    app.tap_text("Edit")
    said(app, "editing")
    app.shot("editing")
    app.tap_text("Milk")
    app.settle()
    grips = sorted(center(n)[::-1] for n in app.nodes() if n.desc == "Reorder")
    app.expect(len(grips) == 3, f"the three tabs of the group that allows it can be moved: {grips}")
    carry(app, (grips[0][1], grips[0][0]), (grips[1][1], grips[1][0] + 20), hold=0.1)
    app.shot("edited")
    app.tap_text("Done")
    said(app, 'visibility ["milk true"]')
    said(app, 'order ["bread", "fruit", "milk"]')
    said(app, "edited")
    app.expect(not seen(app, "Milk"), "the user has hidden it")
    go(app, "Kit")  # another one with the same name has what the user arranged
    app.wait_text("Bread")
    app.expect(not seen(app, "Milk"), "it is hidden there too")
    app.expect(app.find("Bread").rect[1] < app.find("Fruit").rect[1], "the user's order")
    turn(app, "portrait")


def views(app):
    go(app, "Views")
    at(app, "home")
    app.wait_text("bar top sections no")
    app.shot("views")
    app.expect(not seen(app, "Closed") and not seen(app, "Fruit"), "only what stands at the top level is in the bar")
    app.tap_text("Count 0")
    app.tap_text("Inbox")
    at(app, "inbox")
    app.wait_text("Letters")
    app.shot("views-inbox")
    app.expect(abs(center(app.wait_text("New"))[1] - center(app.wait_text("Inbox"))[1]) < 6, "the page's button is in one row with the tabs")
    app.tap_text("New")
    app.tap_text("Kinds")
    at(app, "fruit")
    app.tap_text("Search")
    at(app, "find")
    app.tap_text("Home")
    app.wait_text("Count 1")


def side_views(app):
    app.tap_text("Show Sidebar")
    app.wait_text("bar side sections yes")
    app.wait_text("Said new")
    app.shot("views-side")
    app.wait_text("Count 1")
    for button, text in (("Tidy", "tidy"), ("Account", "account"), ("Add a kind", "add")):
        app.tap_text(button)
        app.wait_text("Said " + text)
    app.tap_text("Closed")
    at(app, "home")
    app.tap_text("Bread")
    at(app, "bread")
    x, y = center(app.wait_text("Inbox"))
    press(app, x, y)
    app.tap_text("Read all")
    app.wait_text("Said read all")
    app.cmd(f"swipe {int(x + 200)} {int(y)} {int(x)} {int(y)} 250")
    app.settle()
    app.tap_text("Mute")
    app.wait_text("Said mute")
    app.tap_text("Tip")
    app.wait_text("A tip")
    app.shot("tip")
    app.tap(1300, 2000)
    gone(app, "A tip")


def arranged_views(app):
    app.expect(not seen(app, "Milk"), "hidden by default")
    app.tap_text("Edit")
    app.tap_text("Milk")
    app.tap_text("Done")
    app.wait_text("Milk")
    ask(app, "custom", "custom [] milk visible", "Views")
    go(app, "Views/hidebread")
    gone(app, "Bread")
    go(app, "Views/reset")
    app.wait_text("Bread")
    gone(app, "Milk")


def plain(app):
    go(app, "Views/home")
    go(app, "Plain")
    at(app, "home")
    app.wait_text("Kinds")
    app.expect(not seen(app, "Show Sidebar"), "no sidebar without the style for it")
