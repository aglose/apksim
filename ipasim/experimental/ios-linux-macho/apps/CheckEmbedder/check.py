"""An engine that draws its own screen, as Flutter's does: frames from a thread of its own, touches, hidden text input, and words for VoiceOver."""


def check(app):
    app.wait_text("Ready")
    scale = 2
    top = 100 * scale

    def is_at(x, y, want):
        def look():
            w, h, ch, px = app.pixels()
            return tuple(px[y][x * ch:x * ch + 3]) == want
        app.wait_for(f"{want} at {x}, {y}", look)

    # A square follows the finger.
    is_at(300, top + 500, (255, 255, 255))
    app.tap(300, top + 500)
    is_at(300, top + 500, (255, 0, 0))
    app.cmd(f"drag 300 {top + 500} 600 {top + 700} 300")
    is_at(600, top + 700, (255, 0, 0))
    is_at(300, top + 500, (255, 255, 255))
    app.expect(app.find("1 snapshots"), "the layer drew itself, and not only before it had a picture")
    # A bar grows with the text.
    app.type("hello")
    is_at(5 * 40 - 10, top + 20, (0, 0, 255))
    is_at(5 * 40 + 10, top + 20, (255, 255, 255))
    app.cmd("key backspace")
    is_at(5 * 40 - 10, top + 20, (255, 255, 255))
    is_at(4 * 40 - 10, top + 20, (0, 0, 255))
    # The view is asked first: return makes it "ok" there, and the first letter cannot be deleted.
    app.cmd("key enter")
    is_at(2 * 40 + 10, top + 20, (255, 255, 255))
    is_at(2 * 40 - 10, top + 20, (0, 0, 255))
    app.cmd("key backspace")
    is_at(1 * 40 + 10, top + 20, (255, 255, 255))
    app.cmd("key backspace")
    app.settle()
    is_at(1 * 40 - 10, top + 20, (0, 0, 255))
    # A character is deleted whole, and the view is asked about all of it.
    app.type("\U0001F600")
    app.cmd("key backspace")
    app.settle()
    is_at(1 * 40 + 10, top + 20, (255, 255, 255))
    app.expect(any("asked to delete {1, 2}" in l for l in app.log), "asked about the whole emoji")
    app.keep("view")
    app.cmd("type repeat")
    is_at(7 * 40 - 10, top + 20, (0, 0, 255))
    app.expect(app.settle(3000) == "settled", "repeated identical frames did not settle")
    reply = app.raw("settle 1000 50 90000")
    app.expect(reply.startswith("error: not settled within 1000 ms:"), f"ignored a pending one-shot during repeated frames: {reply}")
    app.cmd("key backspace")
    is_at(7 * 40 - 10, top + 20, (255, 255, 255))
    # What it says of its screen, and only when someone listens.
    app.no_text("Send the letter")
    app.expect(app.cmd("voiceover") == "off", "voiceover")
    app.cmd("voiceover on")
    app.wait_text("Drawn by an engine")
    app.tap_text("Send the letter")
    is_at(150 * scale, top + 320 * scale, (255, 0, 0))
    app.cmd("voiceover off")
    app.no_text("Send the letter")
    # UITextInteraction touch selection on a custom UITextInput view (10 pt/char at y=620..680)
    app.tap(35 * scale, 650 * scale)
    app.wait_text("sel:3,0")
    app.cmd(f"drag {15 * scale} {650 * scale} {55 * scale} {650 * scale} 300")
    app.wait_text("sel:1,4")
    app.expect(app.gaps() == set(), app.tail())
