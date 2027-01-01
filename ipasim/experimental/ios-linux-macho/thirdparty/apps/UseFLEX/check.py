"""FLEX in a small shop: its toolbar, what it finds of views, objects, classes, requests, files, defaults and the log."""
import http.server
import json
import struct
import threading
import zlib

ARGS = ["--locale", "en_US", "--timezone", "UTC"]
# What it asks before it shows a text file in a text view.
GAPS = ['web pages (the plugin "web" is not there: PLUGINS.md)']
# Its button "Unsafe Explore" takes any number for an object, and says that this may crash the app. Its editor of a field whose value has no JSON takes
# the address that is typed there in the same way.
OWN_CRASHES = ["-[UITableViewController(FLEXAddressExploration) tryExploreAddress:safely:]", "-[FLEXArgumentInputObjectView inputValue]"]


def png(width, height, colour):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = b"".join(b"\0" + bytes(colour) * width for _ in range(height))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def answer(self, status, data, kind="application/json"):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/prices.json":
            self.answer(200, json.dumps({"Apples": 1, "Bread": 2}).encode())
        elif self.path == "/apple.png":
            self.answer(200, png(40, 30, (200, 30, 30)), "image/png")
        else:
            self.answer(404, b"nothing here", "text/plain")

    def do_POST(self):
        self.answer(201, json.dumps({"got": json.loads(self.rfile.read(int(self.headers["Content-Length"])))}).encode())

    def log_message(self, *a):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
ENV = {"SHOP_URL": f"http://127.0.0.1:{server.server_port}"}


def info(app, text):
    """The (i) at the end of the row with this text."""
    r = app.wait_text(text).rect
    n = min((n for n in app.nodes() if n.desc == "More Info" and n.rect[1] <= (r[1] + r[3]) / 2 + 30 and n.rect[3] >= r[1]), key=lambda n: abs(n.rect[1] - r[1]))
    app.tap_node(n)


def reach(app, text):
    for _ in range(25):
        if any((n.text or n.desc) == text and 340 < n.rect[1] < 1500 for n in app.nodes()):
            return
        app.cmd("drag 393 1400 393 700 300")
        app.settle()
    raise AssertionError(f"no {text!r}")


def check(app):
    app.wait_text("Ann has 42 points")
    app.tap_text("Load")
    app.wait_text("loaded")
    app.tap_text("Explore")
    app.wait_text("menu")
    app.keep("toolbar")

    # What is below a finger, and the views around it.
    app.tap_text("select")
    app.tap_text("Bread")
    app.wait_text("UITableViewLabel {(16, 11.5), (46, 20.5)} \u00b7 Bread")
    app.keep("selected")
    app.tap_text("views")
    app.wait_text("Views at Tap")
    app.wait_text("UITableViewCellContentView")
    app.tap_text("Full Hierarchy")
    app.wait_text("UITableViewLabel \u00b7 Apples")
    app.wait_text("_UITableViewCellSeparatorView")
    app.keep("views")

    # The same views as layers in SceneKit, by the button without words at the top left, and back.
    app.tap(53, 162)

    def orange():  # the names of the classes stand on it
        return sum(n for c, n in app.region(0, 200, 786, 800).items() if c[0] > 220 and 130 < c[1] < 190 and c[2] < 110)
    app.wait_for("layers with their names", lambda: orange() > 20000)
    app.keep("layers")
    app.tap(53, 162)
    app.wait_text("Full Hierarchy")
    app.tap_text("Done")

    # An object: every kind of property, one of them set, and a method called with arguments.
    app.tap_text("menu")
    app.tap_text("Account")
    for line in ("PROPERTIES (13)", "NSString *owner", "CGFloat price", "12.5", "CGRect badge", "NSRect: {{1, 2}, {30, 40}}", "SEL action", "discountBy:", "Class kind"):
        app.wait_text(line)
    app.keep("object")
    info(app, "NSInteger points")
    app.wait_text("@property (nonatomic, assign, readwrite) NSInteger points")
    app.tap_text("42")
    app.type("7")
    app.tap_text("Set")
    app.tap_text("Account")
    greet = "- (id)greet:(id)  times:(NSInteger) "
    reach(app, greet)
    app.keep("methods")
    app.tap_text(greet)
    app.wait_text("Call")
    app.keep("method")
    app.tap(393, app.wait_text("times:(NSInteger) ").rect[3] + 40)
    app.type("2")
    app.tap_text("Done")  # above the keyboard
    app.settle()
    app.tap_text("Value")
    app.tap(393, app.wait_text("Value").rect[3] + 60)
    app.type('"Bob"')
    app.keep("arguments")
    app.tap_text("Call")
    app.wait_text("Bob!Bob!")
    app.keep("called")
    app.cmd("drag 393 700 393 1300 300")  # a swipe down brings the bars back
    app.settle()
    app.tap_text("Done")
    app.wait_text("Ann has 427 points")

    # Classes by name, and the methods of one.
    app.tap_text("menu")
    app.tap_text("\U0001f4da  Runtime Browser")
    app.wait_text("5 BUNDLES")  # the app, FLEX, SceneKit, which FLEX links for its view of layers, the rest of the kit, and libc++
    app.type("UseFLEX.Acc")
    app.wait_text("1 CLASS")
    app.wait_text("Account")
    app.type("ount.-dis")
    app.wait_text("-discountBy:")
    app.keep("classes")
    app.tap_text("Back")

    # What the app asked for.
    app.tap_text("\U0001f4e1  Network History")
    app.wait_text("4 Requests (165 bytes received)")
    app.wait_text("missing")
    app.keep("requests")
    app.tap_text("order?id=7")
    for line in ("Request Method: POST", "Request Body Size: 18 bytes", "Status Code: 201 created", "MIME Type: application/json", "Content-Type: application/json"):
        app.wait_text(line)
    app.keep("request")
    app.tap_text("Back")
    app.tap_text("Back")

    # The app's files: one is read, renamed by the menu of a long press, and removed.
    app.tap_text("\U0001f4c1  Browse Container Directory")
    app.tap_text("Documents")
    app.wait_text("2 FILES (4 KB)")
    app.tap_text("notes.txt")
    app.wait_text("remember the milk\\n")
    app.tap_text("Documents")

    def menu(name, item):
        r = app.wait_text(name).rect
        app.cmd(f"drag 393 {r[3]} 393 {r[3]} 900")
        app.settle()
        app.keep("file-menu")
        app.tap_text(item)
    menu("notes.txt", "Rename")
    app.wait_text("Rename notes.txt?")
    app.type(".old")
    app.tap_text("Rename")
    app.wait_text("notes.txt.old")
    app.expect((app.data / "Documents" / "notes.txt.old").read_text() == "remember the milk\n", "the file has its new name")
    menu("notes.txt.old", "Delete")
    app.tap_text("Delete")
    app.wait_text("1 FILES (4 KB)")
    app.expect(not (app.data / "Documents" / "notes.txt.old").exists(), "the file is gone")
    app.tap_text("data")
    app.tap_text("Back")

    # The defaults, in the dark and sideways.
    app.cmd("appearance dark")
    app.tap_text("\U0001f4be  Preferences")
    app.wait_text("newsletter")
    app.wait_text("basket")
    app.keep("dark")
    app.cmd("rotate landscape")
    app.settle()
    app.wait_text("DEFAULTS")
    app.keep("sideways")
