"""Metal's API over the software processor, and the picture that a MetalKit view and a CAMetalLayer of the app's own show."""
import time

# Texts that are not ASCII, by the first byte of what the message names, or by all of it.
ODD = {f"Metal: shader source that does not compile here: program_source:1: error: unexpected character '{c}'" for c in "Ãé\u00ef\ufeff\u00c2\u00a0\u00e2\u201c"}
GAPS = ODD | {"Metal: shader source that does not compile here: program_source:1: error: use of undeclared function 'b', or one that is not supported",
        "Metal: a command buffer failed: a shader ran without coming to an end",
        "Metal: the library data cannot be read: the compiled library is cut off",
        "MTKTextureLoader: PVR files"}


def check(app):
    app.wait_text("Checks passed", seconds=60)
    app.expect(len(app.gaps() & ODD) == 4 and app.gaps() - ODD == GAPS - ODD, app.tail())
    app.wait_text("Drawn", seconds=30)
    app.settle()
    app.keep("view")
    w, h, ch, px = app.pixels()

    def at(name, x, y):  # the colour at a part of a view
        a, b, c, d = app.find(name).rect
        row, col = int(b + (d - b) * y), int(a + (c - a) * x)
        return tuple(px[row][col * ch:col * ch + 3])

    def near(a, b):
        return all(abs(p - q) <= 6 for p, q in zip(a, b))

    for name, x, y, want in (("triangle", .5, .5, (255, 0, 0)), ("triangle", .05, .05, (0, 0, 255)), ("triangle", .95, .05, (0, 0, 255)),
                             ("cleared", .5, .5, (0, 255, 0)), ("half", .5, .5, (255, 128, 128)), ("upper half", .5, .25, (255, 204, 0)),
                             ("upper half", .5, .75, (128, 0, 128))):
        app.expect(near(at(name, x, y), want), f"{name} at {x}, {y}: {at(name, x, y)}, not {want}")
    # The view that draws by itself goes on, and stops when it is told to.
    def frames():
        return next(n.text for n in app.nodes() if n.text.startswith("Frames "))

    x, y = ((p + q) // 2 for p, q in zip(app.find("Start").rect[:2], app.find("Start").rect[2:]))
    app.cmd(f"tap {x} {y}")
    app.wait_for("it draws again and again", lambda: int(frames().split()[1]) >= 10)
    app.cmd(f"tap {x} {y}")
    app.wait_text("Stopped")
    before = frames()
    time.sleep(.5)
    app.expect(frames() == before, "it goes on drawing after it was paused")
    # What is still being drawn is waited for, though the main thread has nothing to do.
    x, y = ((p + q) // 2 for p, q in zip(app.find("Late").rect[:2], app.find("Late").rect[2:]))
    app.cmd(f"tap {x} {y}")
    app.settle()
    app.expect(app.find("Late work done"), "it settled while work for Metal was under way")
