"""UIKit's core. The app checks itself first; then every screen is opened by URL and played on, and its output compared.

Points below are the app's; the commands take pixels, two to a point.
"""
import json
import re
import time

GAPS = {"CALayer.compositingFilter"}
marks = 0


def events(app, *commands, settle=True):
    """What the app printed because of the commands."""
    global marks
    start = len(app.log)
    for c in commands:
        app.cmd(c)
    if settle:
        app.settle()
    marks += 1
    app.cmd(f"open checkcore://sync/{marks}")
    app.wait_for("the app's output", lambda: any(f"ev: sync/{marks}" in l for l in app.log[start:]))
    return [l.split("ev: ", 1)[1] for l in app.log[start:] if "ev: " in l and "ev: sync" not in l]


def screen(app, name):
    app.cmd(f"open checkcore://screen/{name}")
    app.settle()


def squeeze(all):
    """Repeated lines once: a finger moves in as many steps as it likes."""
    return [e for i, e in enumerate(all) if not i or all[i - 1] != e]


def pause():
    """Longer than two taps may be apart, so that the next one counts as a first one."""
    time.sleep(0.45)


def printed(app, start):
    return [l.split("ev: ", 1)[1] for l in app.log[start:] if "ev: " in l]


def quiet(app, command, count):
    """The next `count` things printed after a command, for those after which opening a URL would change things."""
    start = len(app.log)
    app.cmd(command)
    app.wait_for(f"{count} events after {command}", lambda: len(printed(app, start)) >= count, 10)
    time.sleep(0.2)
    return printed(app, start)


def twice(app, command):
    """Two taps close enough together to count as two; on a busy machine that may take more than one attempt."""
    for _ in range(10):
        pause()
        events(app)
        start, began = len(app.log), time.time()
        app.cmd(command)
        app.cmd(command)
        if time.time() - began < 0.3:
            break
    events(app)
    return [e for e in printed(app, start) if not e.startswith("sync")]


def px(*points):
    return " ".join(str(int(p * 2)) for p in points)


def check_virtual_fields(app, editing):
    def walk(node):
        yield node
        for child in node[11]:
            yield from walk(child)

    tree = json.loads(app.cmd("xcui tree"))
    fields = {n[1]: (n[0], n[9] & 20) for n in walk(tree) if n[1].startswith("virtual-")}
    # TextView = 52, Other = 1. Flags 4 (typing target) and 16 (keyboard focus) must agree.
    app.expect(fields == {
        "virtual-0": (52, 20 if editing else 0), "virtual-1": (52, 0),
        "virtual-2": (1, 0), "virtual-3": (1, 0),
    }, f"virtual text views, editing={editing}: {fields}")


def check(app):
    bad = []

    def same(what, got, want):
        if got != want:
            bad.append(f"{what}:\n    got  {got}\n    want {want}")

    app.cmd("open checkcore://run")
    app.wait_for("the app's own checks", lambda: any("CheckUIKitCore:" in l for l in app.log), 90)
    bad += [l for l in app.log if "FAIL " in l and "FAIL CheckUIKitCore" not in l and "checks" not in l]
    app.settle()

    # Controls. Events of one moment arrive in the order in which their targets were added.
    screen(app, "controls")
    tap = events(app, f"tap {px(150, 225)}")
    same("tap on a control", tap, ["down highlighted=1", "upInside"])
    same("two taps on a control", twice(app, f"tap {px(150, 225)}"),
         ["down highlighted=1", "upInside", "down highlighted=1", "downRepeat", "upInside"])
    pause()
    out = squeeze(events(app, f"swipe {px(150, 225, 150, 600)} 400"))
    same("dragged out of a control", out, ["down highlighted=1", "dragInside", "dragOutside", "dragExit", "dragOutside",
                                           "upOutside"])
    pause()
    back = events(app, f"touch down {px(150, 225)}", f"touch move {px(150, 260)}", f"touch move {px(150, 500)}",
                  f"touch move {px(150, 230)}", f"touch up {px(150, 230)}")
    same("out and in again", back, ["down highlighted=1", "dragInside", "dragOutside", "dragExit", "dragInside",
                                    "dragEnter", "upInside"])
    pause()
    same("a cancelled touch", events(app, f"touch down {px(150, 225)}", f"touch cancel {px(150, 225)}"),
         ["down highlighted=1", "cancel"])

    # Touches.
    screen(app, "touches")
    same("a touch", events(app, f"touch down {px(100, 150)}", f"touch move {px(110, 160)}", f"touch up {px(110, 160)}"),
         ["one began 50,50 taps=1", "one moved 60,60 taps=1", "one ended 60,60 taps=1"])
    pause()
    two = events(app, f"tap {px(100, 150)}", f"tap {px(100, 150)}", settle=False)
    same("two taps", two, ["one began 50,50 taps=1", "one ended 50,50 taps=1", "one began 50,50 taps=2",
                           "one ended 50,50 taps=2"])
    pause()
    same("a second finger without multipleTouchEnabled",
         events(app, f"touch down {px(100, 150)} 1", f"touch down {px(150, 150)} 2", f"touch up {px(150, 150)} 2",
                f"touch up {px(100, 150)} 1"), ["one began 50,50 taps=1", "one ended 50,50 taps=1"])
    same("two fingers", events(app, f"pinch {px(150, 500, 40, 40)} 32"),
         ["many began 80,100 120,100 taps=1", "many ended 80,100 120,100 taps=1"])

    # The app ignores events from the middle of a touch on: the finger that is down ends its touch, new ones do nothing.
    for last in ("up", "cancel"):
        pause()
        same(f"ignoring events before touch {last}",
             events(app, f"touch down {px(100, 150)} 1", "open checkcore://ignore", f"touch move {px(120, 150)} 1",
                    f"touch down {px(150, 500)} 2", f"touch up {px(150, 500)} 2", f"touch {last} {px(120, 150)} 1",
                    "open checkcore://heed"), ["one began 50,50 taps=1", "one cancelled 70,50 taps=1"])
        same("the next touch goes where the finger is",
             events(app, f"touch down {px(100, 500)} 1", f"touch up {px(100, 500)} 1"),
             ["many began 50,100 taps=1", "many ended 50,100 taps=1"])
    screen(app, "leaving")
    for name, y in ("off", 200), ("gone", 450):
        pause()
        got = events(app, f"tap {px(100, y)}")
        same(f"a view that is {name} during its touch", [" ".join(e.split()[:2]) for e in got],
             [f"{name} began", f"{name} ended"])
        pause()
        same("the next touch goes to the view behind", events(app, f"tap {px(100, y)}"),
             [f"under {name} began 50,100 taps=1", f"under {name} ended 50,100 taps=1"])
    pause()
    same("what has changed is laid out before the next touch", events(app, f"tap {px(100, 650)}"), ["asked 1, laid out 1"])

    # Gestures. Whether a recognizer's action or the cancelling of the view's touch comes first is not checked.
    screen(app, "gestures")
    same("one tap where two are possible", sorted(events(app, f"tap {px(100, 150)}")),
         ["single ended", "taps began 100,90 taps=1", "taps cancelled 100,90 taps=1"])
    double = twice(app, f"tap {px(100, 150)}")
    same("two taps", [e for e in double if e.startswith(("single", "double"))], ["double ended"])
    start = len(app.log)
    app.cmd(f"touch down {px(300, 150)}")
    app.wait_for("a long press", lambda: "long began" in printed(app, start), 10)
    events(app, f"touch up {px(300, 150)}")
    held = [e for e in printed(app, start) if not e.startswith("sync")]
    same("a long press", (held[:1], sorted(held[1:3]), held[3:]),
         (["hold began 100,90 taps=1"], ["hold cancelled 100,90 taps=1", "long began"], ["long ended"]))
    pause()
    same("a tap where a long press is possible", sorted(events(app, f"tap {px(300, 150)}")),
         ["hold began 100,90 taps=1", "hold cancelled 100,90 taps=1", "tap ended"])
    pan = [e for e in squeeze(events(app, f"swipe {px(50, 300, 150, 400)} 400")) if "moved" not in e]
    same("a pan ends with all of its translation", pan[-1:], ["pan ended 100,100"])
    app.expect(any(e.startswith("pan cancelled") for e in pan), f"the pan takes the view's touch: {pan}")
    app.expect("pan changed" in pan, f"a pan changes: {pan}")
    left = [e for e in events(app, f"swipe {px(350, 350, 220, 350)} 150") if e.startswith(("left", "right"))]
    same("a swipe to the left", left, ["left ended"])
    right = [e for e in events(app, f"swipe {px(220, 350, 350, 350)} 150") if e.startswith(("left", "right"))]
    same("a swipe to the right", right, ["right ended"])
    slow = [e for e in events(app, f"swipe {px(350, 350, 220, 350)} 2000") if e.startswith(("left", "right"))]
    same("too slow for a swipe", slow, [])
    # The view is called like its recognizer; its lines have coordinates and taps.
    pinch = [e for e in squeeze(events(app, f"pinch {px(195, 550, 100, 200)} 400")) if "taps=" not in e]
    app.expect(pinch[:2] == ["pinch began", "pinch changed"], f"a pinch begins: {pinch}")
    scale = float(pinch[-1].split()[2]) if pinch[-1].startswith("pinch ended") else 0
    app.expect(1.7 < scale < 2.05, f"a pinch to twice the size: {pinch}")
    a = [f"touch down {px(100, 755)} 1", f"touch down {px(300, 755)} 2"]
    for x1, y1 in ((102, 735), (107, 717), (113, 705), (129, 684)):
        a += [f"touch move {px(x1, y1)} 1", f"touch move {px(400 - x1, 1510 - y1)} 2"]
    a += [f"touch up {px(129, 684)} 1", f"touch up {px(271, 826)} 2"]
    turn = [e for e in squeeze(events(app, *a)) if "taps=" not in e]
    app.expect(turn[:1] == ["turn began"] and turn[-1].startswith("turn ended") and
               0.6 < float(turn[-1].split()[2]) < 0.9, f"two fingers turning by 45 degrees: {turn}")

    # Recognizers of the app's own kind.
    screen(app, "own")
    strokes = events(app, f"tap {px(100, 150)}")
    pause()
    strokes += events(app, f"tap {px(100, 150)}")
    same("two strokes", (strokes[:3], sorted(strokes[3:])),
         (["strokes began 100,90 taps=1", "strokes ended 100,90 taps=1", "strokes began 100,90 taps=1"],
          ["strokes cancelled 100,90 taps=1", "two strokes ended"]))
    for name, x, y in ("tap", 300, 150), ("delayed", 200, 750):
        start = len(app.log)
        app.cmd(f"tap {px(x, y)}")
        app.wait_for(f"the {name}", lambda: f"{name} ended" in printed(app, start))
        same(f"a {name} waits until the other recognizer gives up",
             [e for e in printed(app, start) if "taps=" not in e], ["late gives up", f"{name} ended"])
    for _ in range(2):
        pause()
        same("a button under a recognizer that never decides", events(app, "tap-text Under"),
             ["watched", "button Under"])
    # A tap elsewhere, which needs that one to fail, does not wait for it: it has no part in the touch.
    for _ in range(2):
        pause()
        same("a tap beside a recognizer that never decided", sorted(events(app, f"tap {px(300, 350)}")),
             ["beside began 100,90 taps=1", "beside cancelled 100,90 taps=1", "tap beside ended"])
    # The deeper view's recognizer hears of a touch first, also where the outer one waits since a touch before and where
    # that one has another finger as well.
    for held in False, True:
        pause()
        events(app, f"tap {px(100, 550)}", *[f"touch down {px(50, 550)} 2"] * held, settle=False)
        pause()
        same(f"a tap in a view whose recognizer has one of two strokes, held={held}",
             sorted(events(app, f"tap {px(300, 550)}", settle=False)),
             ["inner began 100,90 taps=1", "inner cancelled 100,90 taps=1", "tap inside ended"])
    app.cmd(f"touch up {px(50, 550)} 2")
    screen(app, "touches")

    def freed():
        events(app, f"tap {px(300, 700)}")
        return "watcher freed" in printed(app, start)
    app.wait_for("the recognizer to go with its view", freed)

    # Gestures around and under each other.
    screen(app, "nested")
    same("a button in a view with a tap recognizer", events(app, "tap-text Inside"), ["button Inside"])
    same("beside the button", events(app, f"tap {px(300, 350)}"), ["card ended"])
    same("a control without a default action", sorted(events(app, f"tap {px(290, 175)}")),
         ["cancel", "card ended", "down highlighted=1"])
    both = squeeze(events(app, f"swipe {px(200, 600, 200, 500)} 300"))
    same("two pans together", sorted({e.split()[0] for e in both if "began" in e}), ["inner", "outer"])

    screen(app, "defaults")
    for name, x, y in (("UISwitch", 65, 115), ("UIStepper", 110, 175), ("UISegmentedControl", 200, 240),
                       ("UIPageControl", 220, 300), ("field editing", 100, 360)):
        pause()
        same(f"a tap on {name} is its own", events(app, f"tap {px(x, y)}"), [name])
    app.cmd("key ESCAPE")
    app.settle()
    same("a tap on a slider is not", events(app, f"tap {px(150, 420)}"), ["card ended"])
    pause()
    same("a swipe of its thumb is", squeeze(events(app, f"swipe {px(55, 420, 200, 420)} 100")), ["UISlider"])
    same("a swipe beside it", events(app, f"swipe {px(250, 180, 360, 180)} 100"), ["swipe ended"])
    same("the thumb of a switch in a view that pans", events(app, f"swipe {px(55, 535, 80, 535)} 300"), ["UISwitch"])

    # Scrolling.
    screen(app, "scroll")
    flick = events(app, f"swipe {px(200, 600, 200, 300)} 120")
    same("a flick", flick[:-1], ["willBeginDragging", "willEndDragging moving=1", "didEndDragging 1",
                                 "willBeginDecelerating", "didEndDecelerating"])
    at = int(flick[-1].split(",")[1])
    app.expect(at > 600, f"a flick goes on after the finger: {at}")
    drag = events(app, f"drag {px(200, 300, 200, 400)} 300")
    same("a drag that stops", drag, ["willBeginDragging", "willEndDragging moving=0", "didEndDragging 0"])
    top = events(app, f"swipe {px(200, 200, 200, 690)} 100", f"swipe {px(200, 200, 200, 690)} 100", settle=True)
    app.wait_text("Row 0")
    same("back at the top it comes to rest", top[-1:], ["at 0,0"])
    same("a tap on a row", events(app, "tap-text Row 2"), ["button Row 2"])
    far = [e for e in events(app, "tap-text Row 25") if "scroll" not in e]
    same("a row out of sight is scrolled to", far, ["button Row 25"])
    app.expect("not found" in app.raw("tap-text Row 99"), "a row that is not there")
    screen(app, "timers")
    start = len(app.log)
    app.cmd(f"swipe {px(200, 600, 200, 300)} 400")
    app.wait_for("the timers' count", lambda: any("while scrolling" in e for e in printed(app, start)))
    same("a default timer waits while one of the common modes goes on",
         [e for e in printed(app, start) if "while" in e], ["while scrolling: default 0, common yes"])
    screen(app, "followed")
    same("a scroll view is followed", events(app, f"swipe {px(200, 600, 200, 300)} 200"),
         [f"{how}: told often, observed as often, set as often" for how in ("dragged", "flicked")])
    screen(app, "endless")
    slow = events(app, f"drag {px(200, 650, 200, 150)} 400")
    app.expect(len(slow) == 1 and 470 < int(slow[0].split()[2]) <= 500, f"a drag goes on after a jump: {slow}")
    fast = events(app, f"swipe {px(200, 650, 200, 250)} 100")
    app.expect(len(fast) == 2 and int(fast[1].split()[1]) - int(fast[0].split()[2]) > 700, f"so does a flick: {fast}")
    screen(app, "endlessEarly")
    fast = events(app, f"swipe {px(200, 650, 200, 450)} 200")
    app.expect(len(fast) == 2 and 100 < int(fast[1].split()[1]) - int(fast[0].split()[2]) < 1000,
               f"and one that jumps when the finger lets go: {fast}")
    screen(app, "room")
    same("room at the top while something loads", events(app, f"swipe {px(200, 200, 200, 600)} 300"),
         ["loads at -60", "loaded at 0"])
    screen(app, "pulled")
    same("pull to refresh, twice", [events(app, f"swipe {px(200, 200, 200, 600)} 300") for _ in range(2)],
         [["refreshes 1"]] * 2)
    screen(app, "pages")
    page = events(app, f"swipe {px(300, 400, 150, 400)} 150")
    same("a page", page[-1:], ["at 393,0"])
    same("not far enough for a page", events(app, f"drag {px(300, 400, 260, 400)} 300")[-1:], ["at 393,0"])

    # One in another that goes the same way: at its end, a new drag is for the other.
    left, right = f"swipe {px(300, 300, 100, 300)} 150", f"swipe {px(100, 300, 300, 300)} 150"
    screen(app, "inside")
    same("one in another", [events(app, way)[-1] for way in (left, left, right, right, left)],
         ["at 207,0", "at 393,0", "at 0,0", "at 0,0", "at 207,0"])
    screen(app, "insideKeeps")
    same("one that keeps what is beyond its end", [events(app, left)[-1] for _ in range(2)], ["at 207,0"] * 2)
    screen(app, "insideAlone")
    same("one in another that no finger moves", [events(app, left)[-1:] for _ in range(2)], [["at 207,0"]] * 2)

    screen(app, "zoom")
    zoomed = events(app, f"pinch {px(196, 400, 80, 240)} 300")
    app.expect(zoomed[:1] == ["willBeginZooming"] and zoomed[-1].startswith("didEndZooming ") and
               2.4 < float(zoomed[-1].split()[1]) < 3.05, f"zooming with two fingers: {zoomed}")

    # The wheel, the clock of animations, and a spinner that never stops.
    screen(app, "scroll")
    app.cmd(f"wheel {px(200, 400)} -5")
    app.wait_text("Row 7")
    app.expect(app.find("Row 0") is None or "offscreen" in app.find("Row 0").line, "the wheel scrolls down")
    screen(app, "spinner")
    app.expect(app.raw("settle 20000") == "settled", "settle next to a spinner")
    slow = events(app, f"tap {px(100, 325)}")
    app.expect(slow[0] == "animating" and float(slow[1].split()[1]) > 0.9, f"an animation of a second: {slow}")
    app.cmd("animscale 0")
    fast = events(app, f"tap {px(100, 325)}")
    app.expect(fast[0] == "animating" and float(fast[1].split()[1]) < 0.9, f"with animscale 0: {fast}")
    app.cmd("animscale 1")

    # The keyboard.
    screen(app, "keys")
    check_virtual_fields(app, False)
    same("a key command", events(app, "key UP"), ["command up"])
    same("one with modifiers", events(app, "key n meta"), ["command new"])
    same("the same key without them", events(app, "key n"), ["press n 17 began", "press n 17 ended"])
    same("several times", events(app, "key SPACE 2"), ["press space 44 began", "press space 44 ended"] * 2)
    app.expect("error" in app.raw("key NOSUCHKEY"), "a key that does not exist")
    app.expect(app.raw("type x").startswith("error: no focused text input"), "typing without a text field")
    same("a tap on the text field", events(app, "tap-text Name"), ["field editing"])
    check_virtual_fields(app, True)
    typed = events(app, "type Hello")
    same("typing", typed[-1:], ["field Hello"])
    same("backspace", events(app, "key DEL 2")[-1:], ["field Hel"])
    same("typing at the caret", events(app, "key LEFT", "type X")[-1:], ["field HeXl"])
    same("select all and cut", events(app, "key a meta", "key x meta")[-1:], ["field "])
    app.expect(app.cmd("clipboard") == "HeXl", "what was cut: " + app.cmd("clipboard"))
    app.cmd("clipboard set pasted")
    same("paste", events(app, "key v meta")[-1:], ["field pasted"])
    same("a command with priority over the text field", events(app, "key DOWN"), ["command down"])
    same("escape ends editing", events(app, "key ESCAPE")[-1:], ["field done"])
    check_virtual_fields(app, False)

    # What the tools read.
    screen(app, "controls")
    flat = app.cmd("nodes")
    app.expect('[200,400,400,500] clickable id="control" role="UIControl" actions="click" ; ' in flat, flat)
    tree = [r.split("\t") for r in app.cmd("nodes tree ids").split("\x1e") if r]
    record = next((r for r in tree if r[2] == "control"), None)
    same("nodes tree", record and record[1:8], ["UIControl", "control", "cv", "200,400,400,500", "", "", ""])
    app.expect(record and re.fullmatch(r"v\d+", record[8]), f"an id at the end: {record}")
    app.expect("UIControl #control @200,400 200x100 click" in app.cmd("viewtree"), app.cmd("viewtree"))
    same("activity", app.cmd("activity"), "Screen")

    # The application.
    same("home", quiet(app, "home", 4), ["resign:0", "nResign:0", "background:2", "nBackground:2"])
    same("resume", quiet(app, "resume", 4), ["foreground:2", "nForeground:2", "active:0", "nActive:0"])
    same("a URL", events(app, "open checkcore://other/path?q=1"), ["open checkcore://other/path?q=1"])
    screen(app, "turn")
    turned = events(app, "rotate left")
    same("rotate left", [re.sub(r"( safe .*|(?<=otate) .)", "", e) for e in turned],
         ["will 852x393 from 393", "willRotate", "size 852x393", "alongside 852", "done 0", "didRotate"])
    app.expect(app.cmd("stats").count("width=1704") == 1, "the screen is turned: " + app.cmd("stats"))
    back = events(app, "rotate portrait")
    same("rotate back", [e for e in back if e.startswith("size")][-1:], ["size 393x852 safe 59,0,34,0"])
    screen(app, "thrown")
    same("a view that is thrown", events(app, "swipe 200 700 400 700 150"), ["at 200, fast, observed 1 2 3"])
    same("and one that is put down", events(app, "drag 400 700 200 700 300"), ["at 100, still, observed 1 2 3"])
    same("and one that is let go in the middle", events(app, "swipe 200 700 760 700 300"), ["cancelled, observed 4"])
    screen(app, "upright")
    same("a turn that the window's controller does not allow", events(app, "rotate left"), ["held 3"])
    same("one that covers the screen decides", events(app, "tap 300 300")[-1:], ["upright 852x393"])
    app.expect("width=1704" in app.cmd("stats"), "and turns it: " + app.cmd("stats"))
    app.cmd("rotate portrait")
    app.expect("width=1704" in app.cmd("stats"), "it stays so in an upright device: " + app.cmd("stats"))
    after = events(app, "tap 300 300")
    same("and the screen turns back after it", [e for e in after if e.startswith("upright")][-1:], ["upright 393x852"])
    same("turned by the app", events(app, "tap 300 500")[-1:], ["upright 852x393"])
    same("and no longer allowed", events(app, "tap 300 700")[-1:], ["upright 393x852"])
    app.cmd("rotate portrait")
    events(app, "tap 500 1500")
    same("the key window does not decide when it only lies above", events(app, "rotate left"), ["held 3"])
    app.expect("width=786" in app.cmd("stats"), "and the screen stays: " + app.cmd("stats"))
    app.cmd("rotate portrait")
    screen(app, "wide")
    app.expect("width=1704" in app.cmd("stats"), "a new root controller that is wide: " + app.cmd("stats"))
    screen(app, "turn")
    app.expect("width=786" in app.cmd("stats"), "and one that does not: " + app.cmd("stats"))
    for width, name in ((1704, "a second window that is wide"), (786, "which is hidden again")):
        app.cmd("open checkcore://second")
        app.settle()
        app.expect(f"width={width}" in app.cmd("stats"), f"{name}: " + app.cmd("stats"))
    app.cmd("size 320x568")
    app.settle()
    app.expect("width=640 height=1136" in app.cmd("stats"), "size: " + app.cmd("stats"))
    app.expect(app.raw("device No Such Phone").startswith("error: unrecognized device"), "a device that does not exist")
    app.cmd("size 393x852")
    app.settle()
    dark = [e for e in events(app, "appearance dark") if e.startswith("style")]
    same("dark", dark, ["style 2", "style 2 later"])
    same("light", [e for e in events(app, "appearance light") if e.startswith("style")], ["style 1", "style 1 later"])
    app.expect(app.gaps() == GAPS, f"what is not drawn is logged: {app.gaps()}")
    app.expect(not bad, "\n".join(bad))
