"""An editor of an AttributedString, exports of items, events of all fingers, elements that nobody sees, sessions of drags, work in the background, a
scene that its delegate brings, documents that are SwiftData stores."""
import re
import time

SECONDS = 300
GAPS = {"AuthenticationServices: passkeys above the keyboard",
        "UIActivityViewController: a sheet with the items, Copy and the app's own activities, nothing else to share to"}
ARGS = ["--biometrics", "auto"]


def check(app):
    snippets(app)
    editor(app)
    others(app)
    drags(app)
    work(app)
    hosted(app)
    documents(app)


def snippets(app):
    """What an intent shows, by the runner's `intent` command."""
    def ends(answer):
        app.wait_for(answer, lambda: app.cmd("intent result") == answer)
    app.cmd("intent ShowText")
    app.wait_text("Some example text.")
    app.wait_text("Said beside it.")
    app.no_text("Said without a view.")
    app.settle()
    app.shot("snippet")
    app.tap_text("Done")
    ends("ok value: 3 dialog: Said without a view. view")
    app.no_text("Some example text.")
    app.cmd("intent ShowTwo")
    app.wait_text("what it will be")
    app.tap_text("Go")
    app.wait_text("another view")
    app.wait_text("one view")
    app.no_text("what it will be")
    app.tap_text("Done")
    ends("ok view")
    app.cmd("intent ShowLikes")
    app.wait_text("Dune has 0 likes")
    app.tap_text("Like it")
    app.wait_text("Dune has 1 likes")
    app.tap_text("Like it")
    app.wait_text("Dune has 2 likes")
    app.expect(app.cmd("intent result") == "running", "the card is still there")
    app.settle()
    app.shot("snippet-likes")
    app.tap_text("Tell")  # what a button in it answers with a view comes above it
    app.wait_text("Some example text.")
    app.tap_text("Done")
    app.no_text("Some example text.")
    app.settle()
    app.tap_text("Later")
    app.wait_text("Dune has 40 likes")
    app.tap_text("Twice")
    app.wait_text("Dune has 41 likes")
    start = len(app.log)
    app.tap_text("Finish older reload")
    app.wait_for("the older reload to finish", lambda: "Older reload finished" in app.log[start:])
    app.settle()
    app.expect(app.find("Dune has 41 likes"), "the older reload replaced the newer card")
    app.tap_text("Done")
    ends("ok dialog: Its likes. view of LikesView")
    app.cmd("intent LikesView of=Dune")  # by itself
    app.wait_text("Dune has 41 likes")
    app.tap_text("Like it")
    app.wait_text("Dune has 42 likes")
    app.tap_text("Done")
    ends("ok view")
    app.cmd("intent OnlySays")
    app.wait_text("Nothing to see.")
    app.tap_text("OK")
    ends("ok dialog: Nothing to see. view of EmptySnippetIntent")
    app.expect(app.cmd("intent").split()[:5] == ["Like", "LikeLater", "LikesView(of)", "OnlySays", "ShowLikes"], app.cmd("intent"))


def editor(app):
    def shows(text, place):
        app.wait_text(f"text {text}")
        app.wait_text(place)
    def push(name):  # the app's button; the bar over the keyboard has one of the same name
        app.wait_text(name)
        app.settle()
        app.tap_node(min((n for n in app.nodes() if n.text == name), key=lambda n: n.rect[1]))
        app.settle()
    shows("<Hello world>", "at 11")
    app.tap_text("Select world")
    shows("<Hello world>", "from 6 to 11")
    push("Bold")
    shows("<Hello >b<world>", "from 6 to 11")
    push("Underline")
    shows("<Hello >bu<world>", "from 6 to 11")
    field = next(n for n in app.nodes() if "field" in n.line)
    left, top, right, _ = field.rect
    app.tap(right - 20, top + 30)  # behind the text: what is typed there takes over what stands before it
    app.type("!")
    shows("<Hello >bu<world!>", "at 12")
    push("Bold")  # of what is typed next
    app.type("?")
    shows("<Hello >bu<world!>u<?>", "at 13")
    app.type("\N{GRINNING FACE}\N{SMILING FACE WITH OPEN MOUTH}")
    shows("<Hello >bu<world!>u<?\N{GRINNING FACE}\N{SMILING FACE WITH OPEN MOUTH}>", "at 15")
    app.cmd("key DEL")
    shows("<Hello >bu<world!>u<?\N{GRINNING FACE}>", "at 14")
    app.tap_text("Select world")
    app.settle()
    app.shot("editor")
    app.expect(any(n.text == "no find" for n in app.nodes()), "findDisabled leaves no context")
    app.wait_text("false false")
    app.tap_text("Find it")
    app.wait_text("finding")
    app.wait_text("false true")
    app.wait_for("the panel", lambda: any(n.desc == "Find Options" for n in app.nodes()))
    app.type("world")
    app.wait_text("1 of 1")
    app.shot("editor-find")
    app.tap_text("Done")
    app.wait_text("not finding")  # by the user, which the binding hears
    for word in "finding", "not finding":
        app.tap_text("Find it")
        app.wait_text(word)
    app.wait_for("the panel is gone", lambda: not any(n.desc == "Find Options" for n in app.nodes()))
    app.type("W")  # over what was selected
    shows("<Hello >bu<W!>u<?\N{GRINNING FACE}>", "at 7")
    app.type("orl")
    shows("<Hello >bu<Worl!>u<?\N{GRINNING FACE}>", "at 10")
    app.tap_text("Select all")
    app.tap_text("Swap")
    shows("<there>", "at 5")
    # A definition changes what the editor lets in, with the next letter also what is there
    app.tap_text("Select all")
    push("Underline")
    app.tap_text("Mark")
    shows("mu<there>", "from 0 to 5")
    app.tap_text("Rules")
    app.settle()
    app.shot("rules")
    left, top, right, _ = next(n for n in app.nodes() if "field" in n.line).rect
    red = sum(p[0] > 200 and p[1] < 120 and p[2] < 120 for p in app.region(left, top, right, top + 80))
    app.expect(red > 30, f"{red} red pixels of a marked word")
    app.tap_text("End")
    app.tap(right - 20, top + 30)
    app.type("s")
    shows("mr<theres>", "at 6")


def others(app):
    app.tap_text("Other")
    for ask, text in (("Export card", "wrote ann.txt: card of ann"), ("Export as JSON", 'wrote own.json: {"name":"bob"}'), ("Export cards", "wrote 2"),
                      ("Export another", 'wrote Untitled.json: {"name":"only json"}')):
        app.tap_text(ask)
        app.tap_text("Save")
        app.wait_text(text)
        app.settle()
    app.tap_text("Export twins")
    app.tap_text("Save")
    app.wait_text("wrote photo.txt, photo 2.txt, 12-25.txt, Dr. No.txt, Untitled.txt")
    app.settle()
    app.tap_text("Share twins")
    app.wait_text(re.compile(r"/12-25\.pdf$"))
    app.wait_text(re.compile(r"/12-25%202\.pdf$"))
    app.tap_text("Close")
    app.settle()
    app.tap_text("AutoFill")
    app.wait_text("autofill cancelled")
    app.tap_text("Export card")
    app.tap_text("Cancel")
    app.wait_text("cancelled")
    app.tap_text("Export bad")
    app.wait_text("failed 512")
    app.tap_text("Export nothing")
    app.wait_text("none")
    app.no_text("Save")
    # Fingers
    pad = app.find("no fingers").rect
    x, y = 393, pad[3] + 28 + 140
    app.cmd(f"touch down {x} {y}")
    app.wait_text("1 down at 150,70")
    app.cmd(f"touch move {x + 40} {y}")
    app.wait_text("1 down at 170,70")
    app.cmd(f"touch up {x + 40} {y}")
    app.wait_text("1 ended, most 1")
    app.cmd(f"pinch {x} {y} 80 160")
    app.wait_text(re.compile(r"ended, most 2"))
    # Elements
    bars = [app.find(f"bar {i}") for i in range(3)]
    app.expect(all(bars) and [b.rect[0] - bars[0].rect[0] for b in bars] == [0, 200, 400], [n.line for n in app.nodes()])
    app.expect(bars[0].rect[2] - bars[0].rect[0] == 160 and bars[0].rect[3] - bars[0].rect[1] == 120, bars[0])
    app.shot("other")


    # Passkeys of SwiftUI's environment
    app.tap_text("Passkey")
    app.tap_text("Continue")
    app.wait_text("Use a passkey for example.com?")
    app.tap_text("Continue")
    app.wait_text("signed in true 7")
    app.tap_text("Cancel")
    app.wait_text("signed in true 7, then cancelled")


def drags(app):
    def middle(text):
        a, b, c, d = app.wait_text(text).rect
        return int((a + c) / 2), int((b + d) / 2)

    def lift(text):
        app.settle()
        x, y = middle(text)
        app.cmd(f"touch down {x} {y}")
        time.sleep(0.8)

    app.tap_text("Drags")
    app.wait_text("no drag")
    # One of those that are selected takes them all with it, and a move takes them out of the list
    lift("apple")
    app.wait_text("initial active: apple+plum")
    x, y = middle("drop here")
    app.cmd(f"touch move {x} {y}")
    app.wait_text("active 2 [copy, move] in 300x100 true")
    app.settle()
    app.shot("drag-session")
    app.cmd(f"touch up {x} {y}")
    app.wait_text("basket apple plum")
    app.wait_text("initial active ending(move) ended(move) dataTransferCompleted: apple+plum")
    app.wait_text("dataTransferCompleted 2 [copy, move] in 300x100 true")
    app.no_text("apple")
    app.no_text("plum")
    # One that is not selected goes alone. Away from the destination nothing is dropped
    lift("pear")
    app.wait_text("initial active: pear")
    x, y = middle("drop here")
    app.cmd(f"touch move {x} {y}")
    app.wait_text("active 1 [copy, move] in 300x100 true")
    x, y = middle("no fruit")  # a destination that is switched off
    app.cmd(f"touch move {x} {y}")
    app.wait_text(re.compile("^exiting 1 "))
    app.cmd(f"touch up {x} {y}")
    app.wait_text("initial active ending(cancel) ended(cancel): pear")
    app.wait_text("basket apple plum")
    # An item that is in no container, whose source lets nobody move it
    lift("crate")
    x, y = middle("drop here")
    app.cmd(f"touch move {x} {y}")
    app.wait_text("active 1 [copy] in 300x100 true")
    app.cmd(f"touch up {x} {y}")
    app.wait_text("basket apple plum crate")
    app.wait_text("initial active ending(copy) ended(copy) dataTransferCompleted: crate")
    app.wait_text("crate")


def work(app):
    app.tap_text("Work")
    app.tap_text("Result")
    app.wait_text("result none")
    app.tap_text("Refresh")
    app.wait_text("started")
    app.wait_text("did, news")
    app.tap_text("Result")
    app.wait_text("result done")
    app.tap_text("Unknown")
    app.wait_text("error: no scene has a background task refresh weather")
    app.tap_text("Long")
    app.wait_text("did, news, cancelled")  # by the end of its time
    app.tap_text("Result")
    app.wait_text("result expired")
    # From UIKit: with an action the system hears of the end when that is over, without one at once
    app.tap_text("Session b1")
    app.wait_text("did, news, cancelled, session b1, completed b1")
    app.tap_text("Session c1")
    app.wait_text("did, news, cancelled, session b1, completed b1, completed c1")


def hosted(app):
    app.tap_text("Be hosted")
    app.wait_text("hosted next")
    app.settle()
    app.relaunch()
    app.wait_text("a hosted scene")
    app.no_text("the app's own window")
    app.wait_text("phase active")
    app.wait_text("delegate connected active")
    app.tap_text("Ask")
    app.wait_text("yes yes no yes no yes no")
    app.settle()
    app.shot("hosted")
    app.tap_text("Be pages")
    app.wait_text("pages next")
    app.settle()
    app.relaunch()


def documents(app):
    app.tap_text("Other")
    app.tap_text("Be documents")
    app.wait_text("documents next")
    app.settle()
    app.relaunch()
    app.tap_text("Create Document")
    app.wait_text("items first")
    app.tap_text("add")
    app.wait_text("items first more1")
    app.settle()
    app.shot("shelf")
    app.tap_text("Documents")
    app.tap_text("Create Document")
    app.wait_text("items first")
    app.no_text("items first more1")
    app.tap_text("Documents")
    app.tap_text("Untitled")
    app.wait_text("items first more1")
    app.tap_text("add")
    app.wait_text("items first more1 more2")
    app.settle()
    app.relaunch()  # saved without being closed
    app.tap_text("Untitled")
    app.wait_text("items first more1 more2")
    # A page over the document's: the document stays open, and what is changed there is kept
    app.tap_text("look inside")
    app.wait_text("inside first")
    app.settle()
    app.tap_text("restyle")  # the editor is made again under it
    app.settle()
    app.tap_text("rename")
    app.wait_text("inside first!")
    app.wait_text("one context")
    app.settle()
    app.tap_text("done")
    app.wait_text("look 1")
    app.wait_text("items first! more1 more2")
    app.tap_text("add")
    app.wait_text("items first! more1 more2 more3")
    app.tap_text("ask")  # one that the page has kept from before
    app.wait_text("items first!? more1 more2 more3")
    app.tap_text("next view")
    app.settle()
    app.tap_text("Documents")
    stored = next(app.data.glob("**/Documents/Untitled.*"))
    # One who only looks makes no documents
    app.relaunch()
    app.wait_text("Untitled")
    app.no_text("Create Document")
    was = stored.read_bytes()
    app.tap_text("Untitled")
    app.wait_text("items first!? more1 more2 more3")
    app.tap_text("next view new")
    app.settle()
    app.relaunch()
    app.no_text("Create Document")
    app.tap_text("Untitled")
    app.wait_text("new first!?/FIRST!? more1/MORE1 more2/MORE2 more3/MORE3")
    app.tap_text("next edit new")
    app.settle()
    app.tap_text("Documents")
    app.settle()
    app.expect(stored.read_bytes() == was, "a document that was only looked at has changed")
    # A document of the version before, in an app with a plan
    app.relaunch()
    app.tap_text("Untitled")
    app.wait_text("new first!?/FIRST!? more1/MORE1 more2/MORE2 more3/MORE3")
    app.tap_text("shout")
    app.wait_text("new first!?/FIRST!?! more1/MORE1 more2/MORE2 more3/MORE3")
    app.settle()
    app.relaunch()
    app.tap_text("Untitled")
    app.wait_text("new first!?/FIRST!?! more1/MORE1 more2/MORE2 more3/MORE3")
    app.tap_text("Documents")
    app.tap_text("Create Document")
    app.wait_text("new ")
