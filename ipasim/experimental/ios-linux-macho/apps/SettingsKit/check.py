"""SettingsKit: every common control, KVO on a model with made accessors, themes, dynamic type, deep links, two languages."""
import plistlib
import re

ARGS = ["--locale", "en_US", "--timezone", "UTC"]
GREEN, BLUE = (52, 199, 89), (0, 122, 255)
LIGHT, DARK = (242, 242, 247), (0, 0, 0)  # systemGroupedBackground


def size(app):
    return tuple(map(int, app.cmd("display").split()[0].split("x")))


def reveal(app, what):
    """Scrolls the form until the text or label is on screen, clear of the bars."""
    width, height = size(app)
    for distance in [0] + [-500] * 4 + [500] * 8:
        if distance:
            app.cmd(f"drag 40 {height // 2 - distance // 2} 40 {height // 2 + distance // 2} 300")
            app.settle()
        node = app.find(what)
        if node and 220 < (node.rect[1] + node.rect[3]) // 2 < height - 90:
            return node
    app.expect(False, f"{what!r} is nowhere in the form")


def tap(app, what):
    app.tap_node(reveal(app, what))


def labelled(node, label):
    return re.fullmatch(re.escape(label) + r"( \(.*\))?", node.desc) is not None


def control(app, label):
    """The control with that accessibility label (`nodes` writes its value behind it: "Sounds (1)")."""
    reveal(app, label)
    return app.wait_for(f"control {label!r}", lambda: next((n for n in app.nodes() if labelled(n, label)), None))


def count(app, node, color):
    return app.region(*node.rect).get(color, 0)


def background(app):
    node = reveal(app, re.compile("^(Sound|Ton)$", re.I))
    return app.pixel(3, (node.rect[1] + node.rect[3]) // 2)


def defaults(app):
    return plistlib.loads(next(app.data.rglob("dev.apksim.test.settingskit.plist")).read_bytes())


def switches_and_steppers(app):
    app.wait_text("Settings")
    app.wait_text("Not set")
    app.wait_text("50%")
    app.shot("1-settings")

    app.expect(count(app, control(app, "Sounds"), GREEN) > 300, "a switch that is on is green")
    app.tap_node(control(app, "Sounds"))
    app.expect(count(app, control(app, "Sounds"), GREEN) == 0, "a switch that is off is not green")
    slider = control(app, "Volume")
    x, y = (slider.rect[0] + slider.rect[2]) // 2, (slider.rect[1] + slider.rect[3]) // 2
    app.cmd(f"drag {x} {y} {slider.rect[2]} {y} 300")  # disabled: nothing moves
    app.settle()
    app.wait_text("50%")
    app.tap_node(control(app, "Sounds"))
    app.cmd(f"drag {x} {y} {slider.rect[2]} {y} 300")
    app.settle()
    app.wait_text("100%")
    app.shot("2-volume")
    app.expect(defaults(app)["volume"] == 1.0, f"the defaults are {defaults(app)}")

    reveal(app, "3 devices may connect")
    app.tap_text("Decrement")
    app.tap_text("Decrement")
    app.wait_text("1 device may connect")
    app.tap_text("Decrement")
    app.wait_text("No device may connect")  # the "zero" form of the stringsdict
    app.tap_text("Decrement")  # at its minimum
    app.wait_text("No device may connect")
    app.tap_text("Increment")
    app.wait_text("1 device may connect")


def theme_and_accent(app):
    app.expect(background(app) == LIGHT, f"the light background is {background(app)}")
    tap(app, "Dark")
    app.expect(background(app) == DARK, f"the dark background is {background(app)}")
    app.shot("3-dark")
    tap(app, "Light")
    app.cmd("appearance dark")
    app.settle()
    app.expect(background(app) == LIGHT, "the light theme overrides a dark device")
    tap(app, "System")
    app.expect(background(app) == DARK, "the system theme follows the device")
    app.cmd("appearance light")
    app.settle()

    app.expect(count(app, control(app, "Volume"), BLUE) > 100, "the slider has the blue tint")
    tap(app, "Green")
    slider = control(app, "Volume")
    app.expect(count(app, slider, GREEN) > 100 and count(app, slider, BLUE) == 0, "the slider has the green tint")
    app.expect(defaults(app)["accent"] == "green", "the accent is not saved")
    app.shot("4-green")


def text_fields(app):
    name = reveal(app, "Name")
    app.tap(size(app)[0] - 120, (name.rect[1] + name.rect[3]) // 2)
    app.type("Ana")
    app.cmd("key ENTER")
    app.settle()
    app.wait_for("the name in the defaults", lambda: defaults(app).get("userName") == "Ana")

    tap(app, "Passcode")
    app.wait_text("New Passcode")
    app.type("1234")
    app.expect(not app.find("1234"), "a secure field shows its text")
    app.tap_text("Save")  # disabled until both fields agree
    app.wait_text("New Passcode")
    app.tap_text("Repeat")
    app.type("123")
    app.tap_text("Save")
    app.wait_text("New Passcode")
    app.type("4")
    app.shot("5-passcode")
    app.tap_text("Save")
    app.no_text("New Passcode")
    app.wait_text("Set")

    app.relaunch()
    app.wait_text("Ana")
    app.wait_text("Set")
    app.wait_text("100%")


def quiet_hours(app):
    app.tap_node(control(app, "Scheduled"))
    reveal(app, "From")
    app.wait_text(re.compile(r"^10:00\sPM$"))
    app.wait_text(re.compile(r"^Calls and messages are silent from 10:00\sPM on\.$"))
    tap(app, "From")
    reveal(app, "11")
    app.shot("6-time")
    app.tap_text("11")  # the hour below the chosen one
    app.wait_text(re.compile(r"^11:00\sPM$"))
    app.wait_text(re.compile(r"^Calls and messages are silent from 11:00\sPM on\.$"))
    app.expect(defaults(app)["quietStart"] == 23 * 60, "the start of the quiet hours is not saved")
    tap(app, "From")
    app.no_text("11")
    app.tap_node(control(app, "Scheduled"))
    app.no_text("From")
    app.wait_text("Calls and messages always ring.")


def text_size(app):
    tap(app, "Text Size")
    app.wait_text("Preview")
    body = "The quick brown fox jumps over the lazy dog."

    def heights():
        return [app.wait_text(t).rect[3] - app.wait_text(t).rect[1] for t in ("Preview", body, "Aa")]
    before = heights()
    app.shot("7-text-size")
    slider = app.wait_for("the slider", lambda: next((n for n in app.nodes() if labelled(n, "Text size")), None)).rect
    y = (slider[1] + slider[3]) // 2
    app.cmd(f"drag {(slider[0] + slider[2]) // 2} {y} {slider[2]} {y} 400")
    app.settle()
    after = heights()
    app.expect(all(b > a * 1.15 for a, b in zip(before, after)), f"the preview's texts do not grow: {before}, {after}")
    app.expect(defaults(app)["textSize"] == 6, "the text size is not saved")
    app.shot("8-largest")
    app.cmd("back")
    app.settle()
    app.wait_text("Settings")


def links(app):
    app.cmd("open settingskit://account?name=Ana%20Lima")
    app.wait_text("Your Name")
    app.wait_text("Ana Lima")
    app.tap_text("Save")
    app.no_text("Your Name")
    app.wait_text("Ana Lima")

    app.cmd("open settingskit://about")
    app.wait_text(re.compile(r"Version 5\.2 \(5201\)"))
    app.settle()
    app.shot("9-about")
    app.raw("open settingskit://nowhere")  # no such screen: the app stays where it is
    app.settle()
    app.wait_text(re.compile(r"Version 5\.2 \(5201\)"))
    app.cmd("back")
    app.settle()

    app.relaunch()
    app.tap_node(control(app, "Sounds"))
    app.tap_node(control(app, "Sounds"))
    tap(app, "About SettingsKit")  # the app opens its own link
    app.wait_text(re.compile("Changes since launch: 2"))
    app.cmd("back")
    app.settle()


def reset_and_german(app):
    tap(app, "Reset All Settings")
    app.wait_text("Your name, passcode and choices are removed.")
    app.shot("10-reset")
    app.tap_text("Reset")
    app.wait_for("the registered defaults", lambda: reveal(app, "3 devices may connect"))
    reveal(app, "Not set")
    app.wait_text("50%")
    app.expect(not app.find("Ana Lima"), "the name is still there after a reset")
    app.expect(count(app, control(app, "Volume"), BLUE) > 100, "the tint is not blue again")
    reveal(app, "3 devices may connect")
    app.tap_text("Decrement")
    app.tap_text("Decrement")
    app.tap_node(control(app, "Scheduled"))

    app.relaunch("--locale", "de_DE")
    app.wait_text("Einstellungen")
    app.wait_text("Nicht gesetzt")
    app.wait_text("50\u00a0%")
    app.shot("11-german")
    reveal(app, "Anrufe und Nachrichten sind ab 22:00 stumm.")
    app.wait_text("22:00")
    reveal(app, "1 Gerät darf sich verbinden")
    tap(app, "Über SettingsKit")
    app.wait_text(re.compile(r"Build 5201, Version 5\.2"))  # the arguments in the other order


def check(app):
    switches_and_steppers(app)
    theme_and_accent(app)
    text_fields(app)
    quiet_hours(app)
    text_size(app)
    links(app)
    reset_and_german(app)
