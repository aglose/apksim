"""What older Objective-C apps do beside the documented ways: private names through key-value coding, guards against crashes and methods of
UIKit exchanged in +load, bars of their own class, windows of their own, a launch image above the first screen."""
import re


GAPS = {"UIActivityViewController: a sheet with the items, Copy and the app's own activities, nothing else to share to"}


def near(a, b, by=6):
    return all(abs(x - y) <= by for x, y in zip(a, b))


RED = (220, 60, 40)


def check(app):
    def logged(line):
        app.wait_for(f"{line!r} in the log", lambda: any(line in s for s in app.log))

    def seen(rect, colour, by=6):
        l, t, r, b = rect
        return sum(n for c, n in app.region(l, t, r, b).items() if near(c, colour, by))

    def back():
        app.tap(80, 162)  # the button of the app's own
        app.settle()

    def last_field():
        return [n for n in app.nodes() if "EditText" in n.line]

    # The launch image, a view above the first screen, has faded by now.
    app.wait_text("Guards")
    app.wait_for("the launch image to go", lambda: app.find("Launch image") is None)
    app.settle()

    # A tab bar of the app's own class, set for a property that is read-only: the system's buttons make room for one in the middle.
    tabs = [app.wait_text(t).rect for t in ("Home", "Alerts", "Fade", "Keys")]
    home = [n for n in app.nodes() if n.desc == "Home"][0].rect
    app.expect(home[0] == 0 and home[2] == 157, f"a fifth of the width: {home}")
    icons = [app.region(x, 1550, x + 157, 1600) for x in (0, 157, 472, 629)]
    app.expect(all(sum(n for c, n in i.items() if near(c, k)) > 800 for i, k in zip(icons, (RED, (60, 120, 60), (60, 60, 160), (160, 60, 160)))), "each tab's picture")
    app.expect(near(app.pixel(79, 1575), RED), "in the middle of the button as it is now")
    app.expect(near(app.pixel(10, 60), RED) and near(app.pixel(300, 204), (255, 255, 0)), "the colour from the appearance proxy, and the bar's own stripe")
    app.shot("home")
    app.tap(393, 1520)  # the half that is above the bar
    app.wait_text("Close it")
    app.tap_text("Close it")
    app.no_text("Close it")

    # Guards against crashes: exchanged methods of the hidden classes behind arrays, dictionaries, strings and numbers.
    app.tap_text("Guards")
    app.settle()
    app.expect(app.find("Alerts") is None or app.find("Alerts").rect[0] < 0, "hidesBottomBarWhenPushed, set in the overridden pushViewController:")
    logged("arrays: __NSArray0 __NSSingleObjectArrayI __NSArrayI __NSArrayM")
    logged("dictionaries: __NSDictionaryI __NSDictionaryM")
    logged("strings: __NSCFConstantString __NSCFString NSTaggedPointerString __NSCFString")
    logged("numbers: __NSCFNumber __NSCFBoolean")
    for line in ("empty array: (null)", "array of one: (null)", "array: (null)", "array[]: (null)", "mutable array[]: (null)", "insert nil: 2", "literal with nil: 2",
                 "map with nil: 1", "set nil: 1", "substring: (null)", "substring of a literal: (null)", "substring of a short one: (null)", "mutable string: abc",
                 "number: 0", "null: 0", "unknown message: (null)", "guards taken: 21"):
        logged(line)
    app.expect(not [s for s in app.log if "guard: no" in s], "each class and method is there")
    app.expect(not [s for s in app.log if "raised" in s], "and nothing was raised")
    back()

    # Methods of UIKit's classes exchanged in categories, also ones that a class only inherits.
    app.tap_text("Swizzles")
    for line in ("viewDidLoad: 1", "viewWillAppear: 1", "pushViewController: 1", "layoutSubviews: 1", "inherited: 1", "dealloc: 1"):
        app.wait_text(line)
    app.tap(740, 826)  # beside the small button
    app.wait_text("tapped beside it, sent by control and app: 1")
    # The edge swipe still works with the app's own back button, once the app is its delegate.
    app.cmd("swipe 2 900 700 900 300")
    app.wait_text("Windows")
    app.settle()

    # Windows of the app's own.
    app.tap_text("Windows")
    app.wait_text("windows 1, key is the app's: 1")
    app.tap_text("Float")
    app.wait_text("windows 2, key is the app's: 1")
    ball = app.wait_text("Ball").rect
    app.expect(near(app.pixel((ball[0] + ball[2]) // 2, (ball[1] + ball[3]) // 2), (0, 160, 90)), "the ball is above")
    app.cmd(f"swipe {ball[0] + 50} {ball[1] + 50} 300 1200 300")
    app.settle()
    app.expect(abs(app.wait_text("Ball").rect[0] - 250) < 30, "dragged")
    app.tap_text("Ball")
    logged("ball tapped, key window is it: 0")
    app.raw("tap-text Toast")  # touches beside the ball reach the window below
    app.wait_text("Saved")
    app.no_text("Saved")
    app.tap_text("Sink")
    app.wait_text("windows 1, key is the app's: 1")
    app.no_text("Ball")
    app.tap_text("Cover")
    app.settle()
    app.expect(near(app.pixel(10, 60), (110, 30, 20)), "a cover on the key window dims the bar as well")
    app.tap(393, 1300)
    app.wait_for("the cover to go", lambda: near(app.pixel(10, 60), RED))
    app.tap_text("Turn")
    app.settle()
    app.wait_for("the screen on its side", lambda: app.wait_text("Windows").rect[2] > 786)
    app.shot("turned")
    app.tap_text("Turn back")
    app.wait_for("the screen upright", lambda: app.wait_text("Windows").rect[2] <= 786)
    app.settle()
    app.tap_text("Log out")
    app.wait_text("Log in")
    app.settle()
    app.no_text("Turn back")
    app.tap_text("Log in")
    app.wait_text("Guards")
    app.settle()

    # Parts of controls by their private names.
    app.tap_text("Fields")
    app.wait_text("Search it")
    app.settle()
    logged("found the search bar's background")
    field = app.wait_text("Write something").rect
    app.expect(near(field[:2], (50, 262), 4), f"the text view places the placeholder it was given where its text begins: {field}")
    app.expect(seen(app.wait_text("Search it").rect, (255, 240, 200)) > 500, "searchField")
    app.expect(seen(app.wait_text("Enough").rect, RED, 30) > 20, "cancelButton")
    name = last_field()[-1].rect
    app.expect(seen((name[2] - 50, name[1], name[2], name[3]), RED) > 300, "_clearButton has the app's picture")
    app.shot("fields")
    app.tap(300, 330)
    app.type("hey")
    app.no_text("Write something")
    app.cmd("key BACKSPACE")
    app.cmd("key BACKSPACE")
    app.cmd("key BACKSPACE")
    app.wait_text("Write something")
    back()
    app.tap_text("Pages")
    app.settle()
    app.expect(seen((250, 320, 550, 390), (0, 160, 90)) > 3 * 200 and seen((250, 320, 550, 390), RED) > 200, "dots with pictures")
    app.expect(seen((250, 440, 550, 520), (0, 90, 200)) > 3 * 200 and seen((250, 440, 550, 520), RED) > 200, "by the other names")
    app.shot("pages")
    back()

    # Cells: cards with round corners, the app's pictures in the controls of editing, and bar items at the very edge.
    app.tap_text("Cells")
    app.settle()
    white, behind = (255, 255, 255), (230, 230, 240)
    anna = app.wait_text("Anna").rect
    app.expect(near(app.pixel(26, anna[1] + 2), behind) and near(app.pixel(60, anna[1] + 2), white), "a card's corner is round")
    app.expect(app.wait_text("Return").rect[0] == 0, "the content view's margins move the items")
    app.tap_text("Pick")
    app.settle()
    signs = {n: app.wait_text(n).rect for n in ("Anna", "Ben", "Clara")}
    middle = {n: (r[1] + r[3]) // 2 for n, r in signs.items()}
    app.expect(near(app.pixel(78, middle["Ben"]), (180, 180, 180)) and near(app.pixel(718, middle["Ben"]), (255, 140, 0)), "own pictures")
    app.tap_text("Ben")
    app.settle()
    app.expect(near(app.pixel(78, middle["Ben"]), (0, 160, 90)), "and the one for a chosen row")
    app.cmd(f"swipe 718 {middle['Anna']} 718 {middle['Clara'] + 20} 900")
    app.settle()
    app.expect(app.wait_text("Anna").rect[1] > app.wait_text("Clara").rect[1], "the control still moves the row")
    app.shot("cells")
    app.tap_text("Ready")
    app.settle()
    app.tap(40, 162)
    app.settle()

    # A pull to refresh that observes the table and its pan, a picture that grows with the pull, a footer that loads more.
    app.tap_text("List")
    top = app.wait_text("Row 0").rect[1]
    app.cmd("swipe 400 700 400 1100 500")
    app.wait_text("New 1")
    app.settle()
    app.wait_for("the list to be back in its place", lambda: app.wait_text("New 1").rect[1] == top)
    line = app.wait_text("Row 0").rect[1] + (top - app.wait_text("Row 0").rect[1]) // 2
    app.expect(seen((4, line - 40, 5, line + 60), (255, 255, 255), 10) < 100, "the line begins at the edge")
    for _ in range(2):
        app.cmd("swipe 400 1500 400 300 200")
    app.wait_for("more rows", lambda: any(n.text.startswith("More") for n in app.nodes()))
    app.tap(80, 162)
    app.wait_text("Guards")
    logged("the list is gone")
    app.tap_text("Banner")
    logged("banner on page 2")  # by its timer
    app.cmd("swipe 700 300 100 300 200")
    app.cmd("swipe 700 300 100 300 200")
    logged("banner on page 1")  # round the end
    app.tap(400, 300)
    app.wait_text("tapped banner 1")
    app.tap_text("Send a code")
    app.wait_text("3 s")
    app.wait_text("Send a code")
    app.tap(80, 162)
    app.wait_text("Guards")
    app.tap_text("Drawer")
    app.wait_text("Page of News")
    app.tap_text("Sport")
    logged("moved to Sport, finished 1")
    app.no_text("Page of News")
    app.cmd("swipe 300 800 600 800 200")
    app.settle()
    app.expect(app.wait_text("Page of Sport").rect[0] == 520, "the velocity opens the drawer")
    app.shot("drawer")
    app.tap_text("Menu entry")
    logged("menu closed")
    app.expect(app.wait_text("Page of Sport").rect[0] == 40, "and it is closed again")
    app.tap(80, 162)
    app.wait_text("Guards")

    # A form: attributed placeholder, a gradient stretched behind a button, digits only and eleven at most, a popup over the
    # current context, a transition of the app's own that ends with its animation, boxes moved by their frames.
    app.tap_text("Form")
    app.wait_text("Phone number")
    app.settle()
    app.expect(seen((80, 260, 400, 330), (150, 150, 255), 30) > 100, "the placeholder has its attributes")
    app.expect(near(app.pixel(100, 530), (170, 170, 170)), "a disabled button has its own picture")
    app.tap(300, 280)
    logged("keyboard comes in 250 ms")
    app.expect(not any("bounds wrong" in s for s in app.log), "the keyboard's bounds")
    app.type("12ab5678901234")
    app.wait_text("12567890123")
    app.cmd("key ENTER")
    app.type("secret")
    app.tap_text("I agree to the terms")
    app.wait_for("the button's gradient", lambda: near(app.pixel(100, 530), (255, 140, 0)) and near(app.pixel(720, 530), (222, 68, 35), 20))
    app.tap_text("Log in now")
    app.wait_text("hello 12567890123")
    logged("keyboard goes in 250 ms")
    app.tap_text("Popup")
    app.wait_text("Second")
    app.settle()
    app.wait_text("hello 12567890123")  # still there below it
    app.expect(near(app.pixel(700, 1400), (153, 153, 153)), "the popup makes what is below darker")
    app.shot("popup")
    app.tap_text("Second")
    app.wait_text("picked Second")
    app.tap_text("Circle")
    logged("circle open")
    app.expect(near(app.pixel(400, 1500), (0, 160, 90)), "the circle's screen is over the whole form")
    app.tap_text("Shrink")
    logged("circle closed")
    app.tap_text("Move")
    app.wait_text("moved to 230")
    app.tap(80, 162)
    app.wait_text("Guards")

    # The names from before iOS 6, and local notifications, which the app's delegate hears of.
    app.tap_text("Old names")
    logged("cell old, button .SFUI-Bold, size {320, 480}, stays")
    app.expect(app.wait_text("A cell from iOS 2").rect[0] > 90, "the cell's text is beside its image")
    plain = app.pixel(60, 262)
    app.expect(seen((40, 250, 215, 275), plain) == 175 * 25, "the search bar's glass is not at its usual place")
    app.expect(seen((225, 250, 265, 275), plain) < 40 * 25, "but where the app moved it")
    # The first letter, which is 22 high at 15 points, and would be 12 if the whole line were fitted in.
    ends = [seen((40, y, 60, y + 5), (255, 0, 0), 100) for y in (487, 508)]
    app.expect(all(ends), f"a label's smallest font: {ends}")
    app.tap_text("Allow it")
    app.wait_text("“Idioms” Would Like to Send You Notifications")
    app.tap_text("Allow")
    logged("registered for 6 with 1 categories")
    app.tap_text("In a minute")
    logged("scheduled 2, then 1: Each day every 16")
    logged("scheduled 0 at the end")
    app.tap_text("Now")
    logged("local notification while active: At once")
    logged("local notification while active: Drink something")
    app.tap_text("Soon")
    logged("scheduled 1 before")
    app.wait_text("Water the plants")
    logged("local notification while active: Water the plants")
    app.tap_text("No emoji")
    app.type("abc")
    app.wait_text("abc")  # the keyboard has a language
    app.tap_text("Popover")
    logged("popover: NSInvalidArgumentException")
    app.tap_text("Share")
    app.tap_text("Close")
    logged("shared 0, tint 1")
    app.settle()
    app.tap_text("Soon")
    app.cmd("home")
    app.wait_text(re.compile("^Idioms$"))
    app.settle()
    app.shot("reminder")
    app.tap(400, 180)
    logged("local notification while inactive: Water the plants")
    app.tap(80, 162)
    app.wait_text("Guards")

    # Class methods exchanged for the whole app, a bundle of another class for another language, a picture above its title.
    app.tap_text("More")
    logged("fonts asked for: 1")
    app.wait_text("Good day")
    app.settle()
    picture, title = seen((40, 310, 240, 380), RED), seen((40, 390, 240, 440), (0, 0, 0), 60)
    app.expect(picture > 1800 and title > 60, f"the picture is above the title: {picture}, {title}")
    app.tap_text("French")
    app.wait_text("Bonjour")
    app.tap_text("Which 1")
    app.wait_text(re.compile("^row 1, 1, {{10, 60}, {373, 54}}"))
    app.tap_text("Add")
    app.wait_text("Card 2")
    app.settle()
    app.tap_text("Which 0")
    app.wait_text(re.compile("^row 0, 0, {{10, 0}, {373, 54}}"))
    app.tap(300, 640)
    app.wait_text("chose 1")
    app.tap(400, 1400)
    app.wait_text("tapped outside")
    app.tap_text("Present")
    logged("presented with 0 over 0")
    app.tap_text("Go back")
    app.wait_text("Card 2")
    app.tap(80, 162)
    app.wait_text("Guards")

    # Alerts with colours, pictures and a controller inside.
    app.tap_text("Alerts")
    logged("bounced Alerts")  # the tab's view, found through its item
    app.tap_text("Coloured alert")
    title = app.wait_text("Red title").rect
    app.settle()
    middle = (title[0] + title[2]) // 2
    app.expect(seen(title, (255, 0, 0), 40) > 30 and seen((middle, title[1], title[2], title[3]), (0, 0, 0), 40) > 30, "attributedTitle: a red word and a black one")
    app.expect(seen(app.wait_text("A message to the left, in green.").rect, (0, 140, 0), 50) > 20, "attributedMessage")
    photo = app.wait_text("Photo").rect
    app.expect(seen(photo, (255, 0, 255), 40) > 30 and seen((393, photo[1], 480, photo[3]), (255, 140, 0)) > 300, "titleTextColor, image and imageTintColor")
    app.shot("alert")
    app.tap_text("Photo")
    app.wait_text("photo chosen")
    app.tap_text("Coloured sheet")
    app.settle()
    app.expect(seen(app.wait_text("Not now").rect, (0, 120, 120), 40) > 30, "_titleTextColor")
    app.shot("sheet")
    app.tap_text("Not now")
    app.tap_text("With a picker")
    app.wait_text("When?")
    app.settle()
    app.expect(seen((160, 1290, 580, 1350), (200, 0, 0), 60) > 100, "contentViewController, with wheels in the picker's textColor")
    app.shot("picker")
    app.tap_text("Take it")
    app.wait_text("date taken")
    app.tap_text("Alert view")
    app.tap_text("Later")
    app.wait_text("alert 101: Later")
    app.tap_text("Prompt")
    app.wait_text("OK")
    app.type("Bob")
    app.tap_text("OK")
    app.wait_text("named Bob")
    app.tap_text("Action sheet")
    app.tap_text("Copy")
    app.wait_text("sheet 7: Copy 2")
    app.tap_text("With a view")
    app.wait_text("Rate it")
    app.settle()
    app.expect(seen((190, 700, 600, 1000), (255, 200, 0)) > 5 * 600, "accessoryView of an alert view: five stars")
    app.tap_text("Fine")

    # A clear bar whose background, its first subview, gets its colour as the list moves.
    app.tap_text("Fade")
    app.wait_text("A picture under the bar")
    app.settle()
    app.expect(near(app.pixel(10, 60), (60, 60, 160)), "the picture shows through")
    app.cmd("swipe 400 1000 400 930 300")
    app.settle()
    some = app.pixel(10, 60)
    app.expect(some[0] > 70 and some[2] < 150, f"on the way: {some}")
    app.cmd("swipe 400 1000 400 500 300")
    app.settle()
    app.expect(near(app.pixel(10, 60), RED), "the bar's own colour")
    app.shot("fade")

    # Private names: what is there, and what iOS 13 and later refuse.
    app.tap_text("Keys")
    for line in ("UITextView has _placeholderLabel: 1", "UIAlertAction has _titleTextColor: 1", "UIAlertController has _attributedTitle: 1", "UIPageControl has _pageImage: 1",
                 "UITextField has _placeholderLabel: 1", "UIDatePicker has textColor: 1", "UITextView has font: 1", "field _placeholderLabel.textColor: raised NSGenericException",
                 "field _clearButton: 1", "search searchField: 1", "search _searchField: raised NSGenericException", "search cancelButton: Cancel",
                 "search _cancelButton: raised NSGenericException", "search cancelButtonText: Enough", "search _cancelButtonText: raised NSGenericException", "pop targets: 1",
                 "nav _isTransitioning: 0", "tab item view: UITabBarButton", "bar item view: 1", "app statusBar: raised NSInternalInconsistencyException",
                 "bar behind: _UIBarBackground", "nav bar: IdiomNavigationBar", "tab bar: RaisedTabBar", "guarded message: not known"):
        logged(line)
    app.wait_text(re.compile("^field placeholderLabel: <UITextFieldLabel"))

    app.cmd("appearance dark")
    app.tap_text("Home")
    app.settle()
    app.shot("dark")
