"""OpenGL ES: with Mesa's library what the layers show, pixel by pixel; without it the refusal. APKSIM_TEST_OPENGLES=1 insists on the library."""
import os
import re

RED, GREEN, BLUE, BLACK, WHITE, YELLOW, VIOLET = (255, 0, 0), (0, 255, 0), (0, 0, 255), (0, 0, 0), (255, 255, 255), (255, 255, 0), (128, 0, 255)
GAPS = {'OpenGL ES (the plugin "opengl" is not there: PLUGINS.md)', "EAGLContext: OpenGL ES 1 is not available"}  # without the library


def check(app):
    app.wait_text(re.compile("OpenGL ES|Failed"), seconds=60)
    app.expect(not any("FAILED" in line for line in app.log), app.tail())
    if app.find("No OpenGL ES"):
        app.expect(not os.environ.get("APKSIM_TEST_OPENGLES"), "neither the plugin nor libOSMesa.so.8 is there")
        app.expect(app.gaps() == GAPS, app.gaps())
        print("CheckOpenGLES: the plugin opengl is not there; only the refusal was checked")
        return
    app.settle()
    app.cmd("tap-text Start")
    # From the log: for up to a minute the main thread answers nothing, where the processor is emulated.
    app.wait_for("what is drawn out of sight", lambda: any("] checked" in line for line in app.log), 60)
    app.wait_text("OpenGL ES works")
    app.expect(app.gaps() == set(), app.gaps())

    def looks(where, want):  # points of the screen, from its top left
        def right():
            for (x, y), colour in want.items():
                got = app.pixel(x * 2, y * 2)[:3]
                if any(abs(a - b) > 2 for a, b in zip(got, colour)):
                    return False
            return True
        app.wait_for(f"{where}: {want}, not {[app.pixel(x * 2, y * 2)[:3] for x, y in want]}", right, 30)

    # The scene lies at (40, 80), 300 x 200: the small square a quarter of it, red above green, before the black one.
    looks("version 2", {(50, 90): BLUE, (190, 165): RED, (190, 195): GREEN, (110, 180): BLACK, (190, 120): BLACK})
    looks("version 3", {(50, 330): WHITE, (115, 420): YELLOW, (265, 420): VIOLET, (190, 420): WHITE})
    looks("a view that got its size later", {(365, 105): GREEN})
    app.keep("drawn")
    app.tap_text("Change")
    looks("version 2 again", {(50, 90): BLUE, (190, 125): RED, (190, 235): GREEN, (110, 175): RED, (190, 112): BLACK})
    looks("version 3 again", {(115, 420): VIOLET, (265, 420): YELLOW})
    app.keep("changed")
    app.tap_text("Play")
    app.wait_for("the controller's frames", lambda: any("] paused" in line for line in app.log))
    looks("the controller", {(30, 30): GREEN, (300, 800): GREEN})
    app.tap_text("Close")
    app.wait_text("Play")
    app.expect(not any("FAILED" in line for line in app.log), app.tail())
