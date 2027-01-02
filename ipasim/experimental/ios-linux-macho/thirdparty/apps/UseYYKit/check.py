"""YYKit: its parts without a screen, labels that Core Text lays out, its text view, and its demo's feeds;
TTTAttributedLabel."""
import re
import time


def node(app, identifier):
    return next(n for n in app.nodes() if n.id == identifier)


def still(app):
    """For screens where one is typing: YYTextView's caret fades during 0.2 s of each 0.5 s, and settle waits for 0.2 s
    without any movement, which a busy machine may never see."""
    app.cmd("settle 30000 50")


def back(app):
    app.cmd("back")
    app.settle()


def labels(app, scale):
    app.tap_text("Labels")
    app.wait_text("nothing yet")
    app.settle()
    app.shot("labels")
    left, top, right, bottom = node(app, "rich").rect
    disc = app.region(left + 270 * scale, top + 2 * scale, left + 320 * scale, top + 52 * scale)
    app.expect(not disc.get((0, 0, 0)), "text in the hole of its container")
    line = app.region(left, bottom - 22 * scale, right, bottom)
    app.expect(line.get((0, 0, 0), 0) > 200 and line.get((0, 0, 255), 0) > 50, "the last line and its token")
    app.tap(left + 82 * scale, top + 14 * scale)
    app.wait_text("tapped HERE")

    # Columns from the right: the text is in the middle, and the first column is five characters high.
    l, t, r, b = node(app, "columns").rect
    ink = [app.region(l + (r - l) * i // 10, t, l + (r - l) * (i + 1) // 10, b).get((0, 0, 0), 0) for i in range(10)]
    app.expect(not any(ink[:2] + ink[8:]) and all(ink[3:7]), f"six columns: {ink}")

    links, cut = node(app, "links").rect, node(app, "cut").rect
    app.tap(links[0] + 100 * scale, links[1] + 14 * scale)
    app.wait_text("link mailto:help@example.com")
    app.tap(links[0] + 100 * scale, links[1] + 44 * scale)
    app.wait_text("link https://example.com/docs")
    end = app.region(cut[2] - 78 * scale, cut[1] + 20 * scale, cut[2], cut[3])
    app.expect(end.get((255, 0, 0), 0) > 50, "the token that TTTAttributedLabel was given")
    app.tap(left + 325 * scale, bottom - 8 * scale)
    app.wait_text("all of it")
    app.shot("labels-open")
    back(app)


def editing(app):
    """YYTextView has its own selection and menu; the menu's bar and the pasteboard are UIKit's."""
    app.tap_text("Text")
    app.wait_text("Copy and Paste")
    app.cmd("tap-text Copy and Paste")
    app.wait_text("Done")
    still(app)
    app.cmd("tap 300 400")
    time.sleep(1)
    app.cmd("type Hi ")
    app.wait_text(re.compile("Hi"))
    for _ in range(2):
        app.cmd("tap 60 262")
    app.wait_text("Select All")
    app.cmd("tap-text Select All")
    app.wait_text("Cut")
    app.shot("editing")
    app.cmd("tap-text Cut")
    app.no_text(re.compile("Hi"))
    app.cmd("back")
    app.wait_text("Text Attributes 1")
    time.sleep(1)
    back(app)


def feeds(app, scale):
    app.tap_text("Feeds")
    app.wait_text("Weibo")
    app.cmd("tap-text Weibo")
    app.wait_text(re.compile(r"loaded:\d\d"), 30)
    app.settle()
    app.shot("weibo")
    rows = [n.rect for n in app.nodes() if n.role == "YYLabel" and len(n.desc) > 40 and n.rect[0] == round(12 * scale)]
    app.expect(rows and all(a[3] <= b[1] for a, b in zip(rows, rows[1:])), f"texts below each other: {rows}")
    for _ in range(3):
        app.cmd("swipe 393 1300 393 400 200")
    app.settle()
    app.shot("weibo-further")
    app.cmd("tap 727 161")
    app.wait_text("发微博")
    still(app)
    app.cmd("type Hello #topic# @someone ")  # the text view asked for the keyboard before it was on the screen
    still(app)
    app.shot("compose")
    app.cmd("tap-text 取消")
    app.settle()
    back(app)
    app.cmd("tap-text Twitter")
    app.wait_text(re.compile(r"loaded:\d\d"), 30)
    app.settle()
    app.shot("twitter")
    app.cmd("back")
    app.settle()
    back(app)


def check(app):
    scale = float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])
    app.tap_text("Values")
    done = app.wait_text(re.compile("right"), 60).text
    app.expect(re.fullmatch(r"(\d+) of \1 right", done), done)
    back(app)
    labels(app, scale)
    editing(app)
    feeds(app, scale)
