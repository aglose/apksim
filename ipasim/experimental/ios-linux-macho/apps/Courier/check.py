"""Courier: a mail app used as a person would. Reads, swipes, searches with tokens, selects several, writes with focus; then the same on a tablet."""
ARGS = ["--locale", "en_US"]


def row(app, subject):
    x1, y1, x2, y2 = app.wait_text(subject).rect
    return (y1 + y2) // 2


def swipe(app, subject, x1, x2):
    y = row(app, subject)
    app.cmd(f"swipe {x1} {y} {x2} {y}")
    app.settle()


def field(app, hint):
    return next(n for n in app.nodes() if n.role in ("EditText", "UITextField", "UISearchTextField") and (f'hint="{hint}"' in n.line or n.desc.startswith(hint)))


def reads(app):
    app.wait_text("4 Unread")
    app.tap_text("Trail map")
    app.wait_text("Mar 14, 2026")
    app.tap_text("Details")
    app.wait_text("ada@example.com")
    app.tap_text("Flag")
    app.wait_text("Unflag")
    app.cmd("back")
    app.settle()
    app.wait_text("3 Unread")
    app.wait_text("Flagged")
    app.tap_text("Printer")
    app.wait_text("It is out of toner again.")
    app.tap_text("Delete")
    app.wait_text("2 Unread")  # the message is gone, and its page
    app.no_text("Printer")


def swipes(app):
    swipe(app, "Your tickets", 120, 330)
    app.tap_text("Read")
    app.wait_text("1 Unread")
    swipe(app, "Your tickets", 700, 400)
    app.wait_text("Archive")
    app.tap_text("Archive")
    app.no_text("Your tickets")
    swipe(app, "Re: Dinner", 760, 60)  # all the way: the first action
    app.no_text("Re: Dinner")
    app.wait_text("Quarterly numbers")
    app.tap(500, row(app, "Quarterly numbers") + 0)
    app.wait_text("The draft is attached. Page four still needs a look.")
    app.cmd("back")
    app.settle()
    app.wait_text("0 Unread")
    w, h = app.pixels()[:2]
    app.cmd(f"swipe {w // 2} 500 {w // 2} 1200")  # pull to refresh
    app.wait_text("Welcome aboard")
    app.wait_text("1 Unread")


def mailboxes(app):
    app.cmd("back")
    app.settle()
    app.wait_text("Mailboxes")
    app.tap_text("Archive")
    app.wait_text("Your tickets")
    y = row(app, "Your tickets")
    app.cmd(f"tap 300 {y} 900")  # held: the menu
    app.tap_text("Move To")
    app.tap_text("Inbox")
    app.wait_text("No Mail")
    app.cmd("back")
    app.settle()
    app.tap_text("Inbox")
    app.wait_text("Your tickets")


def searches(app):
    app.tap_node(field(app, "Search Mail"))
    app.wait_text("All Mail")
    app.type("ada")
    app.tap_text("From Ada Moss")
    app.wait_text("Trail map")
    app.no_text("Quarterly numbers")
    app.tap_text("All Mail")
    app.wait_text("Re: Dinner")  # from the trash
    app.type("zebra")
    app.wait_text("No Results for “zebra”")
    app.tap_text("Cancel")
    app.wait_text("Quarterly numbers")


def selects(app):
    app.tap_text("Select")
    app.tap_text("Trail map")
    app.tap_text("Quarterly numbers")
    app.wait_text("2 Selected")
    app.tap_text("Trail map")
    app.wait_text("1 Selected")
    app.tap_text("Welcome aboard")
    app.tap_text("Mark Read")
    app.wait_text("0 Unread")
    app.tap_text("Select")
    app.tap_text("Welcome aboard")
    app.tap_text("Trash")
    app.wait_text("Delete 1 messages?")
    app.tap_text("Move to Trash")
    app.no_text("Welcome aboard")
    app.wait_text("Select")


def writes(app):
    app.tap_text("Compose")
    app.wait_text("New Message")
    app.wait_text("Recipients of the message")
    app.type("cleo")
    app.cmd("key enter")
    app.settle()
    app.wait_text("What it is about")
    app.wait_text("This is not an address.")
    app.type("Hello there")
    app.wait_text("Hello there")
    app.tap_text("Cancel")
    app.wait_text("Delete Draft")
    app.no_text("Keep this draft?")  # a phone does not show the title unless the app asks for it
    app.tap_text("Save Draft")
    app.no_text("Delete Draft")
    app.tap_text("Trail map")
    app.tap_text("Reply")
    app.tap_text("Reply to Sender")
    app.wait_text("Re: Trail map")
    app.wait_text("84 characters")
    app.type("See you.")
    app.wait_text("92 characters")
    app.tap_text("Send")
    app.no_text("Re: Trail map")
    app.cmd("back")
    app.settle()
    app.cmd("back")
    app.settle()
    app.tap_text("Drafts")
    app.wait_text("Hello there")
    app.cmd("back")
    app.settle()
    app.tap_text("Sent")
    app.wait_text("Re: Trail map")


def tablet(app):
    app.relaunch("--device", "ipad")
    app.wait_text("Mailboxes")
    app.wait_text("No Message Selected")
    app.tap_text("Trail map")
    app.wait_text("Mar 14, 2026")
    app.wait_text("Printer")
    app.tap_text("Your tickets")
    app.wait_text("Mar 13, 2026")
    app.no_text("Mar 14, 2026")
    app.tap_text("Select")
    app.tap_text("Trail map")
    app.tap_text("Printer")
    app.wait_text("2 Messages Selected")


def check(app):
    for step in (reads, swipes, mailboxes, searches, selects, writes, tablet):
        step(app)
