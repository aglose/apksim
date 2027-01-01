"""The smaller system frameworks: assertions at launch (main.m), and what needs a finger or a control command."""
import re
import time

GAPS = {
    "CLGeocoder (there is no geocoding service, and the request ends with kCLErrorNetwork; the command `map` gives places)",
    "AVCaptureSession (this phone has no camera)",
    "Core Data (stores do not load, fetches and saves fail)",
    "StoreKit: payments (they fail)",
    'web pages (the plugin "web" is not there: PLUGINS.md)',
    "MKMapView draws no map (a grid of coordinates with the app's annotations and overlays)",
    "constant AVCaptureDeviceTypeOfTomorrow",  # Constants.m: what the loader makes of a name that nothing defines
    "constant CNLabelOfTomorrow",
    "constant UTTypeOfTomorrow",
    "constant CPSceneRoleOfTomorrow",
    "function CPFunctionOfTomorrow",
    "constant CPCallbackOfTomorrow",
    "function CPCallbackOfTomorrow",
    "function UTTypeCopyDeclaration",
    "class SceneOfTomorrowView",
    "-[SceneOfTomorrowView setAllowsCameraControl:]",
    "class TomorrowViewController",
    "class SceneOfTomorrow",
    "-[SceneOfTomorrow backgroundColor]",
    "-[OwnScene backgroundColor]",
}


def assertions(app, after=0):
    done = app.wait_for("the assertions", lambda: next((s for s in app.log[after:] if s.startswith("DONE")), None), 60)
    failed(app, after)
    app.expect(done.endswith(" 0 failed"), done)


def failed(app, after=0):
    lines = [s for s in app.log[after:] if s.startswith("FAIL")]
    app.expect(not lines, "\n".join(lines))


def order(app, after, *lines):
    """Those lines are in the log since `after`, in that order."""
    def there():
        rest = iter(app.log[after:])
        return all(any(line == got for got in rest) for line in lines)
    app.wait_for("in the log: " + ", ".join(lines), there)


def notifications(app):
    at = len(app.log)
    app.tap_text("Ask")
    app.wait_text("“System” Would Like to Send You Notifications")
    app.shot("1-permission")
    app.tap_text("Allow")
    app.wait_text("granted")
    order(app, at, "app resigns", "app active")
    app.tap_text("Schedule")
    app.wait_text("scheduled")

    app.tap_text("Soon")
    app.wait_text("It is time")
    app.settle()
    app.shot("2-banner")
    app.tap_text("Meeting")
    app.wait_text(re.compile("^default value .*badge 3"))
    app.no_text("It is time")

    # In the background it shows by itself, and a tap opens the app.
    app.tap_text("Soon")
    app.cmd("home")
    at = len(app.log)
    app.wait_text("It is time")
    app.settle()
    app.tap_text("Meeting")
    order(app, at, "app enters", "did receive default", "app active")
    app.expect("will present soon" not in app.log[at:], "the delegate was asked in the background")

    # A long press shows the actions, one of them with text.
    app.tap_text("Soon")
    title = app.wait_text("Meeting")
    app.settle()
    x, y = title.rect[0] + 20, title.rect[1] + 10
    app.cmd(f"tap {x} {y} 800")
    app.settle()
    app.wait_text("Snooze")
    app.shot("3-actions")
    app.tap_text("Reply")
    app.type("on my way")
    app.tap_text("Send")
    app.wait_text(re.compile("^REPLY value on my way"))

    # Swiping down expands the banner without choosing its default action.
    app.tap_text("Soon")
    title = app.wait_text("Meeting")
    app.settle()
    x, y = title.rect[0] + 20, title.rect[1] + 10
    app.cmd(f"swipe {x} {y} {x} {y + 360} 180")
    app.wait_text("Snooze")
    app.tap_text("Snooze")
    app.wait_text(re.compile("^SNOOZE value"))

    app.tap_text("Drop")
    title = app.wait_text("Meeting")
    app.settle()
    app.cmd(f"tap {title.rect[0] + 20} {title.rect[1] + 10} 800")
    app.settle()
    app.tap_text("Reply")
    app.wait_text("keyboard gone")


def expanded(app, button):
    """A banner of that button's category, with the view of its extension."""
    app.tap_text(button)
    title = app.wait_text(f"{button} news")
    app.settle()
    app.cmd(f"tap {title.rect[0] + 20} {title.rect[1] + 10} 800")
    app.settle()
    return app.wait_text(f"{button} news 1")  # the extension's label


def extensions(app):
    """Notification content extensions: Resources/PlugIns and CardController in Notifications.m."""
    # All options. The extension answers for its actions, and changes them.
    at = len(app.log)
    expanded(app, "Card")
    app.wait_text("Card title")
    app.no_text("It is time")
    app.shot("3-extension")
    order(app, at, "card: Card news 1", "card: appears")
    before = app.wait_text("Stay").rect
    app.tap_text("Bigger")
    app.wait_text("bigger")
    app.expect(app.wait_text("Stay").rect[1] > before[1], "the actions did not make room for a higher view")
    app.tap_text("Play")
    app.tap_text("Pause")
    app.wait_text("Play")
    order(app, at, "card: plays", "card: pauses")
    app.tap_text("Stay")
    app.wait_text("Later")
    app.no_text("Shut")
    app.expect(not any(s.startswith("did receive") for s in app.log[at:]), "the app heard of what stays in the extension")
    app.expect("card: disappears" not in app.log[at:], "the view was taken out for a change of the banner")
    app.tap_text("Again")
    app.wait_text("More news 2")  # the same controller got it, and the actions of the category are back
    app.wait_text("Shut")
    app.expect("card: disappears" not in app.log[at:], "a second notification did not go to the controller that was there")
    app.tap_text("Stay")
    bg = len(app.log)
    app.cmd("home")
    app.wait_for("app resigns", lambda: "app resigns" in app.log[bg:], 5)
    app.tap_text("Later")
    app.wait_text(re.compile("^LATER value"))
    order(app, bg, "app resigns", "card: LATER", "app enters", "did receive LATER", "card: disappears")
    app.expect(app.log[at:].count("did receive LATER") == 1, "the second answer counted as well")

    # Closed by the extension's answer: nothing for the app.
    at = len(app.log)
    expanded(app, "Card")
    app.tap_text("Shut")
    app.no_text("Card title")
    order(app, at, "card: CLOSE", "card: disappears")
    app.expect(not any(s.startswith("did receive") for s in app.log[at:]), "the app heard of an action that was not forwarded")

    # Text, once to the extension alone and once to both.
    expanded(app, "Card")
    app.tap_text("Answer")
    app.type("more")
    app.tap_text("Send")
    app.wait_text("ANSWER more")
    app.tap_text("Answer")
    app.type("enough")
    app.tap_text("Send")
    app.wait_text(re.compile("^ANSWER value enough"))

    # What it asks of its context.
    expanded(app, "Card")
    app.tap_text("Open")
    app.wait_text(re.compile("^default value"))
    app.no_text("Card title")
    at = len(app.log)
    expanded(app, "Card")
    app.tap_text("Play")
    app.tap_text("Leave")
    app.no_text("Card title")
    order(app, at, "card: plays", "card: pauses", "card: disappears")

    # No options: the usual text is there too, actions go to the app, and a touch on the view is one on the notification.
    at = len(app.log)
    label = expanded(app, "Plain")
    app.wait_text("It is time")
    app.wait_text("System")
    app.shot("3-extension-plain")
    app.tap_text("Pass")
    app.wait_text(re.compile("^PASS value"))
    label = expanded(app, "Plain")
    app.tap(label.rect[0] + 20, label.rect[1] + 20)
    app.wait_text(re.compile("^default value"))


def another_launch(app):
    """What is kept, and "Allow Once", which is not: the app asks again, also when a command answered for the rest."""
    app.cmd("permission deny all, allow notifications, reset location")
    app.tap_text("Start")
    app.tap_text("Allow Once")
    app.wait_text("started")
    app.tap_text("Miss")
    app.wait_text("leave now")
    app.quit()
    time.sleep(1.5)
    after = len(app.log)
    app.launch()
    assertions(app, after)
    app.tap_text("Start")
    app.wait_text("Allow “System” to use your location?")
    app.tap_text("Don’t Allow")


def face(app):
    at = len(app.log)
    app.tap_text("Face")
    app.wait_text("asking")
    app.cmd("biometrics match")
    app.wait_text("face matched, type 2")
    order(app, at, "app resigns", "app active")
    app.cmd("biometrics nomatch")  # before its prompt
    app.tap_text("Face")
    app.wait_text("face error -1")
    app.tap_text("Face")
    app.wait_text("asking")
    app.cmd("biometrics cancel")
    app.wait_text("face error -2")
    app.cmd("biometrics unenroll")
    app.tap_text("Face")
    app.wait_text("cannot -7 type 2")
    app.cmd("biometrics enroll")
    app.tap_text("Withdraw")
    app.wait_text("withdrawn 0 -9")
    app.tap_text("Vault")
    app.cmd("biometrics cancel")
    app.wait_text("vault -128 -")
    app.tap_text("Vault")
    app.cmd("biometrics match")
    app.wait_text("vault 0 gold")


def location(app):
    at = len(app.log)
    app.tap_text("Where")
    app.wait_text("Allow “System” to use your location?")
    app.wait_text("To find you")
    order(app, at, "authorization 0")
    app.shot("4-location")
    app.tap_text("Allow While Using App")
    app.wait_text("location error 0")  # allowed, but this phone does not know where it is
    order(app, at, "authorization 0", "authorization 4")
    app.cmd("location 37.33 -122.03")
    app.wait_text("at 37.33 -122.03")
    app.cmd("location 51.5,-0.12")
    app.wait_text("at 51.50 -0.12")
    app.tap_text("Once")
    app.wait_text("at 51.50 -0.12")
    app.cmd("location 1 2")
    app.settle()
    app.no_text("at 1.00 2.00")
    app.cmd("permission revoke location")
    order(app, at, "authorization 4", "authorization 2")
    app.tap_text("Once")
    app.wait_text("location error 1")

    # "Allow Once" is an answer that a command takes back, and an app that starts when it may gets one place.
    app.cmd("permission reset location")
    at = len(app.log)
    app.tap_text("Start")
    app.tap_text("Allow Once")
    app.wait_text("started")
    app.settle()
    app.expect(app.log[at:].count("started") == 1, "the same place came more than once")
    app.cmd("permission reset location")
    app.tap_text("Start")
    app.wait_text("Allow “System” to use your location?")
    app.tap_text("Don’t Allow")


def network(app):
    app.cmd("network offline")
    app.tap_text("Network")
    app.wait_text("reports: 0, path 2")
    app.cmd("network online")
    app.tap_text("Network")
    app.wait_text("reports: 2, path 1 wifi")


def media(app):
    app.tap_text("Camera")
    app.wait_text("“System” Would Like to Access the Camera")
    app.tap_text("Don’t Allow")
    app.wait_text("camera 0 2")
    app.tap_text("Video")
    app.settle()
    app.shot("5-video")
    app.tap_text("Close")
    app.wait_text("video 2 NSURLErrorDomain -1004")


def libraries(app):
    app.tap_text("Photos")
    app.wait_text("“System” Would Like to Access Your Photo Library")
    app.wait_text("To look at them")
    app.settle()
    app.shot("6-photos")
    app.tap_text("Limit Access…")
    app.wait_text("photos 4 main 0 old 3")
    app.tap_text("Contacts")
    app.wait_text("“System” Would Like to Access Your Contacts")
    app.tap_text("Don’t Allow")
    app.wait_text("contacts 0 100")
    app.tap_text("Calendar")
    app.wait_text("To plan")
    app.tap_text("Allow")
    app.wait_text("calendar 1 3")
    rights(app)
    app.tap_text("Track")
    app.wait_text(re.compile("^Allow “System” to track your activity"))
    app.tap_text("Allow")
    app.wait_text("tracking 3 zeros 0")
    app.tap_text("Pick")
    app.wait_text("No Photos")
    app.tap_text("Cancel")
    app.wait_text("picked 0")
    app.tap_text("Person")
    app.wait_text("No Contacts")
    app.tap_text("Cancel")
    app.wait_text("no contact")


def rights(app):
    """Commands one after the other, the same one again, and the rights to add only."""
    def now(photos, add, calendar, reminders, contacts):
        app.tap_text("Rights")
        app.wait_text(f"photos {photos} add {add} calendar {calendar} reminders {reminders} contacts {contacts}")
    now(4, 3, 3, 0, 2)
    app.cmd("permission reset photos")
    app.cmd("permission allow contacts")
    app.cmd("permission reset calendar")
    now(0, 0, 0, 0, 3)

    app.tap_text("Add photo")
    app.wait_text("To keep one")
    app.tap_text("Allow")
    app.wait_text("1 photos 0 add 3 calendar 0 reminders 0 contacts 3")
    app.cmd("permission reset photos")
    now(0, 0, 0, 0, 3)

    app.tap_text("Add event")
    app.wait_text("To add to it")
    app.tap_text("Allow")
    app.wait_text("1 photos 0 add 0 calendar 4 reminders 0 contacts 3")
    app.tap_text("All events")
    app.wait_text("To see it all")
    app.tap_text("Allow")
    app.wait_text("1 photos 0 add 0 calendar 3 reminders 0 contacts 3")
    app.cmd("permission reset calendar")
    app.cmd("permission reset calendar")
    app.tap_text("Reminders")
    app.wait_text("To remind you")
    app.tap_text("Allow")
    app.wait_text("1 photos 0 add 0 calendar 0 reminders 3 contacts 3")
    app.cmd("permission deny calendar")
    app.tap_text("Add event")
    app.wait_text("0 photos 0 add 0 calendar 2 reminders 3 contacts 3")
    app.cmd("permission deny photos, deny contacts")
    now(2, 2, 2, 3, 2)


def pages(app):
    at = len(app.log)
    app.tap_text("Safari")
    app.wait_text("127.0.0.1")
    app.wait_text(re.compile("http://127.0.0.1:9/page"))
    app.wait_for("the page to fail", lambda: any("safari loaded 0" in s for s in app.log[at:]))
    app.settle()
    app.shot("7-safari")
    app.tap_text("Done")
    app.wait_text("safari done")

    app.tap_text("Web")
    app.settle()
    app.shot("8-web")
    app.tap_text("a link")
    app.wait_text("policy 0 https://example.com/dir/two.html")


def atlas(app):
    app.tap_text("Map")
    app.settle()
    app.tap_text("Paris, France")  # the pin
    app.wait_text("France")
    app.shot("9-map")
    at = len(app.log)
    app.tap_text("Details")
    app.wait_for("the accessory", lambda: any("accessory Paris" in s for s in app.log[at:]))
    before = app.wait_text("France").rect
    app.cmd("swipe 200 1200 200 900 300")
    app.settle()
    after = app.wait_text("France").rect
    app.expect(after[0] == before[0] and before[1] - 340 < after[1] < before[1] - 240, f"the pin went from {before} to {after}")
    app.shot("10-map-moved")
    app.tap(100, 1500)
    app.no_text("France")


def check(app):
    assertions(app)
    face(app)
    location(app)
    network(app)
    media(app)
    libraries(app)
    pages(app)
    notifications(app)
    extensions(app)
    another_launch(app)
    atlas(app)
    failed(app)
