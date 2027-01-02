"""Weather: pages of cities from an XML feed, their local times, units, search with a typing pause, location."""
import http.server
import re
import threading
import time
import urllib.parse
from xml.sax.saxutils import escape, quoteattr

ARGS = ["--locale", "en_US", "--timezone", "America/New_York", "--location", "38.7223,-9.1393"]
GAPS = set()

# id: name, country, time zone, temperature, low, high (Celsius)
CITIES = {
    "lis": ("Lisbon", "Portugal", "Europe/Lisbon", 21.4, 15.2, 24.1),
    "tyo": ("Tokyo", "Japan", "Asia/Tokyo", 26.8, 21.0, 29.3),
    "ktm": ("Kathmandu", "Nepal", "Asia/Kathmandu", 23.1, 18.2, 27.7),
    "ush": ("Ushuaia", "Argentina", "America/Argentina/Ushuaia", -0.4, -3.6, 2.2),
    "stp": ("S\u00e3o Tom\u00e9", "S\u00e3o Tom\u00e9 & Pr\u00edncipe", "Africa/Sao_Tome", 27.0, 23.0, 30.0),
    "lon": ("London", "United Kingdom", "Europe/London", 17.0, 11.0, 19.0),
    "ldb": ("Londrina", "Brazil", "America/Sao_Paulo", 16.0, 9.0, 22.0),
}


class Server:
    def __init__(self):
        self.queries, self.forecasts, self.broken, self.gate = [], [], {"ktm"}, threading.Event()
        self.gate.set()
        outer = self

        class Handler(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def do_GET(self):
                url = urllib.parse.urlsplit(self.path)
                q = dict(urllib.parse.parse_qsl(url.query))
                body = outer.answer(url.path, q)
                self.send_response(200 if body else 404)
                self.send_header("Content-Type", "application/xml; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                try:
                    self.wfile.write(body)
                except OSError:
                    pass

            def log_message(self, *a):
                pass
        httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        httpd.daemon_threads = True
        self.base = f"http://127.0.0.1:{httpd.server_address[1]}"
        threading.Thread(target=httpd.serve_forever, daemon=True).start()

    def answer(self, path, q):
        if path == "/cities.xml":
            self.queries.append(q.get("q", ""))
            found = [k for k, c in CITIES.items() if q["q"].lower() in c[0].lower()]
            return self.xml("<cities>" + "".join(self.city(k) for k in found) + "</cities>")
        if path != "/forecast.xml":
            return b""
        self.forecasts.append(q)
        self.gate.wait(30)
        key, name = q.get("city", "lis"), None if "city" in q else "Alfama"
        if key in self.broken:
            self.broken.discard(key)
            return b"<?xml version='1.0'?><forecast><current temp='1'></forecast>"
        _, _, _, now, low, high = CITIES[key]
        hours = "".join(f'<hour time="2026-06-{12 + (12 + h) // 24}T{(12 + h) % 24:02d}:00:00Z" temp="{now + h * 0.5:.1f}" condition="{"sun" if h % 3 else "cloud"}"/>' for h in range(24))
        days = "".join(f'<day date="2026-06-{12 + d}" low="{low - d:.1f}" high="{high - d:.1f}" condition="rain"/>' for d in range(5))
        return self.xml(f'<forecast version="2">{self.city(key, name)}<!-- updated hourly --><updated>2026-06-12T12:00:00Z</updated>'
                        f'<current temp="{now}" condition="partly" humidity="63" wind="4.2"/>'
                        "<summary><![CDATA[Wind from the west & <few> clouds.]]></summary>"
                        f"<hourly>{hours}</hourly><daily>{days}</daily></forecast>")

    @staticmethod
    def city(key, name=None):
        c = CITIES[key]
        spelled = "".join(ch if ord(ch) < 128 else f"&#{ord(ch)};" for ch in escape(name or c[0]))
        return f"<city id={quoteattr(key)} tz={quoteattr(c[2])}>\n  <name>{spelled}</name>\n  <country>{escape(c[1])}</country>\n</city>"

    @staticmethod
    def xml(body):
        return ('<?xml version="1.0" encoding="UTF-8"?>\n' + body).encode()


def clock(h, m, half):
    """iOS 17 and later put a narrow no-break space before AM and PM."""
    return re.compile(rf"{h}:{m:02d}[ \u00a0\u202f]{half}")


def check(app):
    server = Server()
    width, height, scale = map(float, re.match(r"(\d+)x(\d+) @([\d.]+)x", app.cmd("display")).groups())

    def add_city(typed, name):
        app.tap_text("Add")
        app.wait_for("the search field", lambda: app.find("City") or next((n for n in app.nodes() if "search" in n.role.lower()), None))
        app.settle()
        app.type(typed)
        app.tap_node(app.wait_text(re.compile(rf"^{re.escape(name)}\b")))
        app.wait_text(re.compile("^Cities$"))
        app.wait_text(re.compile(re.escape(name)))
        app.settle()

    def turn_page(forward=True):
        y, a, b = height * 0.72, width * 0.85, width * 0.15
        app.cmd(f"swipe {a if forward else b:.0f} {y:.0f} {b if forward else a:.0f} {y:.0f} 200")
        app.settle()

    # First start: no question before the user asks for something that needs the answer.
    app.wait_text("See the weather where you are.")
    app.expect(not app.find("Allow While Using App"), "asked for the location at launch")
    app.cmd("open weather://settings?feed=" + urllib.parse.quote(server.base, safe=""))
    app.settle()
    app.shot("welcome")

    # Search: one request for a word typed quickly, none for its beginnings.
    app.tap_text("Cities")
    app.wait_text("Tap + to add a city.")
    app.tap_text("Add")
    app.settle()
    for letter in "lon":
        app.cmd("type " + letter)
    app.wait_text(re.compile("^London"))
    app.wait_text(re.compile("^Londrina"))
    app.expect(server.queries == ["lon"], f"typing lon sent {server.queries}")
    app.shot("search")
    # The search field is in the title's place, beside the upper one of two "Cities"; the other is behind the sheet.
    back = min((n for n in app.nodes() if "Cities" in (n.text, n.desc)), key=lambda n: n.rect[1])
    field = next(n for n in app.nodes() if "lon" == n.text)
    off = (field.rect[1] + field.rect[3] - back.rect[1] - back.rect[3]) / 2 / scale
    app.expect(abs(off) <= 1.5, f"the search field is {off:.1f} points off the middle of the bar")
    app.expect(field.rect[0] > back.rect[2], f"the search field at {field.rect} covers the back button at {back.rect}")
    for _ in "lon":
        app.cmd("key DEL")
    app.no_text(re.compile("^London"))
    app.type("zzz")
    app.wait_text("No city matches \u201czzz\u201d.")
    for _ in "zzz":
        app.cmd("key DEL")
    app.type("lis")
    app.tap_node(app.wait_text(re.compile("^Lisbon")))
    app.wait_text(re.compile("Portugal"))
    app.settle()
    app.shot("cities")

    # A page: units of the locale, the city's own time, not the device's.
    app.tap_node(app.wait_text(re.compile("^Lisbon")))
    app.wait_text("71\u00b0F")
    app.wait_text("H:75\u00b0  L:59\u00b0")
    app.wait_text("Partly Cloudy")
    app.wait_text(clock(1, 0, "PM"))
    app.wait_text("Wind from the west & <few> clouds.")
    app.wait_text("Humidity 63%")
    app.wait_text("Wind 9 mph")
    for day in ("Friday", "Saturday", "Sunday", "Monday", "Tuesday"):
        app.expect(app.find(day), f"no row for {day}")
    now = app.wait_text("Now")
    app.wait_text(re.compile("^2[ \u00a0\u202f]PM$"))
    app.shot("lisbon")
    app.tap_text("\u00b0F")
    app.wait_text("21\u00b0C")
    app.wait_text("H:24\u00b0  L:15\u00b0")
    app.wait_text("Wind 15 km/h")

    # The hours scroll by themselves; the page stays.
    y = (now.rect[1] + now.rect[3]) / 2 + 30 * scale
    app.cmd(f"drag {width * 0.85:.0f} {y:.0f} {width * 0.25:.0f} {y:.0f} 300")
    app.settle()
    app.no_text("Now")
    app.wait_text("21\u00b0C")
    app.shot("hours")

    # More cities. The skeleton shimmers until the answer comes.
    app.tap_text("Cities")
    server.gate.clear()
    add_city("tok", "Tokyo")
    app.cmd("tap-text Tokyo")  # without waiting for a quiet screen, which comes with the answer
    app.wait_text("Loading forecast")
    time.sleep(0.7)
    first = app.screenshot()
    app.shot("skeleton")
    time.sleep(0.25)
    app.expect(app.screenshot() != first, "the skeleton does not move")
    server.gate.set()
    app.wait_text("27\u00b0C")
    app.no_text("Loading forecast")
    app.wait_text("Tokyo")
    app.wait_text(clock(9, 0, "PM"))
    turn_page(forward=False)
    app.wait_text("21\u00b0C")
    app.wait_text("Lisbon")
    turn_page(forward=False)
    app.wait_text("See the weather where you are.")
    turn_page(forward=False)  # nothing before the first page
    app.wait_text("See the weather where you are.")
    turn_page()
    app.wait_text("Lisbon")

    # A quarter-hour zone and a damaged document; below zero, and no minus before a zero.
    app.tap_text("Cities")
    add_city("kath", "Kathmandu")
    add_city("ushu", "Ushuaia")
    add_city("tom", "S\u00e3o Tom\u00e9")
    app.wait_text(re.compile("S\u00e3o Tom\u00e9 & Pr\u00edncipe"))
    app.tap_node(app.wait_text(re.compile("^Kathmandu")))
    app.wait_text("The weather service sent something this app cannot read.")
    app.shot("unreadable")
    app.tap_text("Try Again")
    app.wait_text("23\u00b0C")
    app.wait_text(clock(5, 45, "PM"))
    turn_page()
    app.wait_text("Ushuaia")
    app.wait_text("0\u00b0C")
    app.wait_text("H:2\u00b0  L:-4\u00b0")
    app.wait_text(clock(9, 0, "AM"))
    app.shot("ushuaia")

    # The page control's leading half goes one page back.
    dots = next((n for n in app.nodes() if n.id == "pages"), None)
    app.expect(dots, "the page control is not among the nodes")
    app.tap(dots.rect[0] + (dots.rect[2] - dots.rect[0]) * 0.1, (dots.rect[1] + dots.rect[3]) / 2)
    app.wait_text("Kathmandu")

    # Order and removal in the list.
    app.tap_text("Cities")
    app.tap_text("Edit")
    row = app.wait_text(re.compile("^Ushuaia"))
    target = app.wait_text(re.compile("^Lisbon"))
    app.shot("editing")
    x = width - 40 * scale
    app.cmd(f"drag {x:.0f} {(row.rect[1] + row.rect[3]) / 2:.0f} {x:.0f} {target.rect[1] - 4 * scale:.0f} 700")
    app.settle()
    app.tap_text("Done")
    app.wait_text("Edit")
    app.expect(app.wait_text(re.compile("^Ushuaia")).rect[1] < app.wait_text(re.compile("^Lisbon")).rect[1], "Ushuaia was not moved to the top")
    row = app.wait_text(re.compile("^Tokyo"))
    y = (row.rect[1] + row.rect[3]) / 2
    app.cmd(f"drag {width * 0.75:.0f} {y:.0f} {width * 0.45:.0f} {y:.0f} 300")
    app.settle()
    app.shot("delete")
    app.tap_text("Delete")
    app.no_text(re.compile("^Tokyo"))

    # The current location, asked for when wanted.
    app.tap_node(app.wait_text(re.compile("^Current Location")))
    app.tap_text("Use My Location")
    app.wait_text(re.compile("Your location is used to show the forecast where you are."))
    app.shot("permission")
    app.tap_text("Allow While Using App")
    app.wait_text("Alfama")
    app.expect(any(f.get("lat") == "38.722" and f.get("lon") == "-9.139" for f in server.forecasts), f"asked for {server.forecasts[-1]}")
    app.shot("here")

    # Everything is remembered: the cities, their order, the unit and the permission.
    app.relaunch()
    app.wait_text("Alfama")
    app.wait_text("21\u00b0C")
    turn_page()
    app.wait_text("Ushuaia")
    turn_page()
    app.wait_text("Lisbon")
    turn_page()
    app.wait_text("Kathmandu")
    app.cmd("appearance dark")
    app.cmd("rotate landscape")
    app.settle()
    app.wait_text("Kathmandu")
    app.shot("landscape")
