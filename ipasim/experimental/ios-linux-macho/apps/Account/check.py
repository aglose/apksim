"""Account: forms and their problems, tokens in the keychain, renewal on 401, cookies, a PIN, redirects, Face ID, expiry."""
import base64
import http.server
import json
import re
import threading

ARGS = ["--locale", "en_US", "--timezone", "UTC", "--biometrics", "enrolled"]
GAPS = set()
MIRA, SECRET, PIN = "mira@example.com", "Tide-Table 7", "4711"


class Server:
    def __init__(self):
        self.users = {MIRA: {"name": "Mira Holm", "email": MIRA, "plan": "Harbour Plus", "password": SECRET}}
        self.requests, self.bodies = [], {}  # (path, headers); path -> posted JSON
        self.access, self.refresh, self.serial = {}, {}, 0
        self.lock = threading.Lock()
        outer = self

        class Handler(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def do_GET(self):
                outer.requests.append((self.path, dict(self.headers)))
                outer.get(self)

            def do_POST(self):
                outer.requests.append((self.path, dict(self.headers)))
                body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                outer.bodies.setdefault(self.path, []).append(body)
                with outer.lock:
                    getattr(outer, "post_" + self.path.rsplit("/", 1)[1])(self, body)

            def log_message(self, *a):
                pass
        httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        httpd.daemon_threads = True
        httpd.handle_error = lambda *a: None
        self.port = httpd.server_address[1]
        self.base = f"http://127.0.0.1:{self.port}"
        threading.Thread(target=httpd.serve_forever, daemon=True).start()

    def reply(self, h, status, body, headers=()):
        data = json.dumps(body).encode() if isinstance(body, dict) else body.encode()
        h.send_response(status)
        h.send_header("Content-Type", "application/json" if isinstance(body, dict) else "text/plain; charset=utf-8")
        for name, value in headers:
            h.send_header(name, value)
        if status != 204:
            h.send_header("Content-Length", str(len(data)))
        h.end_headers()
        h.wfile.write(data)

    def tokens(self, email):
        self.serial += 1
        a, r = f"access-{self.serial}", f"refresh-{self.serial}"
        self.access[a] = self.refresh[r] = email
        return {"access": a, "refresh": r}

    def enter(self, h, email, status=200):
        self.reply(h, status, self.tokens(email), [("Set-Cookie", "sid=abc123; Path=/; HttpOnly"),
                                                   ("Set-Cookie", "trusted=yes; Path=/; Max-Age=86400")])

    def post_login(self, h, body):
        user = self.users.get(body["email"])
        if not user or user["password"] != body["password"]:
            return self.reply(h, 403, {"message": "The email or the password is wrong.", "field": "password"})
        self.enter(h, body["email"])

    def post_register(self, h, body):
        if body["email"] in self.users:
            return self.reply(h, 409, {"message": "This address already has an account.", "field": "email"})
        self.users[body["email"]] = {**body, "plan": "Trial"}
        self.enter(h, body["email"], 201)

    def post_refresh(self, h, body):
        email = self.refresh.pop(body["refresh"], None)  # each is good for one renewal
        if not email:
            return self.reply(h, 400, {"message": "invalid_grant"})
        self.reply(h, 200, self.tokens(email))

    def post_logout(self, h, body):
        self.refresh.pop(body["refresh"], None)
        self.reply(h, 204, "")

    def get(self, h):
        if h.path.startswith("/api/"):
            email = self.access.get((h.headers.get("Authorization") or "").removeprefix("Bearer "))
            if not email:
                return self.reply(h, 401, {"message": "invalid_token"}, [("WWW-Authenticate", 'Bearer error="invalid_token"')])
            if h.path == "/api/profile":
                return self.reply(h, 200, {k: v for k, v in self.users[email].items() if k != "password"})
            return self.reply(h, 200, {"entries": [{"what": "Password changed", "at": "2024-03-09T16:05:00Z"},
                                                   {"what": f"Login {self.serial}", "at": "2024-05-01T08:30:00Z"}]})
        if h.path == "/terms":
            return self.reply(h, 302, "", [("Location", "/legal/terms-4")])
        if h.path == "/legal/terms-4":
            return self.reply(h, 200, "Terms of service, version 4. Caf\u00e9 bills are yours.")
        if h.path == "/partner":
            return self.reply(h, 302, "", [("Location", f"http://localhost:{self.port}/elsewhere")])
        if h.path == "/statement":
            user = base64.b64decode((h.headers.get("Authorization") or "").removeprefix("Basic ")).decode()
            if user != f"{MIRA}:{PIN}":
                return self.reply(h, 401, "Who are you?", [("WWW-Authenticate", 'Basic realm="Statements", charset="UTF-8"')])
            return self.reply(h, 200, "Balance: 120.50")
        self.reply(h, 404, "Nothing here")

    def paths(self):
        return [p for p, _ in self.requests]

    def last(self, path):
        return [headers for p, headers in self.requests if p == path][-1]


def cookies(headers):
    return set(filter(None, re.split(r";\s*", headers.get("Cookie", ""))))


def check(app):
    server = Server()
    width, height = map(int, re.match(r"(\d+)x(\d+)", app.cmd("display")).groups())

    def by_id(name):
        return app.wait_for(name, lambda: next((n for n in app.nodes() if n.id == name), None))

    def tap_id(name):
        app.tap_node(by_id(name))
        app.settle()

    def fill(name, text):
        tap_id(name)
        app.type(text)

    def face(answer):
        """iOS asks whether the app may use Face ID the first time."""
        app.settle()
        if app.find(re.compile("to use Face ID")):
            app.tap_text("OK")
            app.settle()
        app.cmd(f"biometrics {answer}")
        app.settle()

    def log_in():
        app.type(SECRET)
        app.cmd("key ENTER")
        app.wait_text("Mira Holm")

    # The form: what is wrong is said when a field is left, and the button stays off.
    app.wait_text("Create an Account")
    app.tap_text("Server")
    app.wait_text("Server Address")
    app.type("example")
    app.tap_text("Use")  # disabled
    app.wait_text("Server Address")
    app.tap_text("Cancel")
    app.tap_text("Server")
    app.type(server.base)
    app.tap_text("Use")
    app.no_text("Server Address")
    fill("email", "mira@example")
    app.cmd("key ENTER")
    app.wait_text("Enter a valid email address.")
    app.type("wrong")  # in the password field: return went there
    app.no_text("wrong")
    app.tap_text("Show password")
    app.wait_text("wrong")
    tap_id("submit")
    app.expect(not server.requests, "an incomplete form was sent")
    app.shot("problem")
    fill("email", ".com")
    app.no_text("Enter a valid email address.")
    tap_id("submit")
    app.wait_text("The email or the password is wrong.")
    app.no_text("wrong")  # the field is empty and has the focus again
    app.type(SECRET)
    app.no_text("The email or the password is wrong.")
    app.shot("login")
    app.cmd("key ENTER")

    # The account. Both answers of the login's cookies are there, and go along.
    app.wait_text("Mira Holm")
    app.wait_text("Harbour Plus")
    app.wait_text("Login 1")
    app.wait_text(re.compile(r"^Mar 9, 2024(,| at) 4:05\sPM$"))
    app.wait_text("sid, trusted")
    app.expect(server.bodies["/api/login"][-1] == {"email": MIRA, "password": SECRET}, f"posted {server.bodies['/api/login']}")
    app.expect(cookies(server.last("/api/profile")) == {"sid=abc123", "trusted=yes"}, server.last("/api/profile").get("Cookie"))
    device = server.last("/api/profile")["X-Device"]
    app.shot("account")

    # An access token that is too old: two requests are refused, one renewal serves both.
    server.access.clear()
    app.tap_text("Refresh")
    app.wait_text("Login 2")
    app.expect(server.paths().count("/api/refresh") == 1, "the token was renewed more than once")
    app.expect(server.bodies["/api/refresh"] == [{"refresh": "refresh-1"}], server.bodies["/api/refresh"])
    app.expect(server.last("/api/activity")["Authorization"] == "Bearer access-2", "the new token was not used")

    # Redirects: followed on the same site, and not to another one.
    app.tap_text("Terms of Service")
    app.wait_text(re.compile("Terms of service, version 4. Caf\u00e9 bills"))
    app.tap_text("Back")
    app.tap_text("Partner Offers")
    app.wait_text(re.compile("This page has moved to localhost, which is not part of this service."))
    app.expect("/elsewhere" not in server.paths(), "went to another site")
    app.tap_text("Back")

    # A page behind HTTP basic authentication.
    app.tap_text("Statement")
    app.wait_text("Statements")
    app.wait_text("Enter your PIN.")
    app.tap_text("Cancel")
    app.wait_text("Mira Holm")
    app.tap_text("Statement")
    app.wait_text("Enter your PIN.")
    app.type("0000")
    app.tap_text("Open")
    app.wait_text("That PIN was wrong. Try again.")
    app.no_text("0000")
    app.shot("pin")
    x1, y1, x2, y2 = app.find("Open").rect  # the alert's buttons are in the window's tint, indigo, not in the system's blue
    ink = max(((r, g, b) for r, g, b in app.region(x1, y1, x2, y2) if max(r, g, b) - min(r, g, b) > 90), key=lambda c: max(c) - min(c), default=None)
    app.expect(ink and abs(ink[0] - ink[1]) < 30 and ink[2] > 150, f"the alert's button is {ink}, not indigo")
    app.type(PIN)
    app.tap_text("Open")
    app.wait_text(re.compile("Balance: 120.50"))
    app.tap_text("Back")
    app.tap_text("Statement")
    app.wait_text(re.compile("Balance: 120.50"))  # the PIN is known for the session
    app.tap_text("Back")

    # Face ID: refused, then switched on. Leaving locks.
    tap_id("biometrics")
    face("cancel")
    app.cmd("home")
    app.cmd("resume")
    app.wait_text("Mira Holm")  # still off
    tap_id("biometrics")
    face("match")
    app.cmd("home")
    app.cmd("resume")
    app.wait_text("Account Locked")
    app.no_text("Mira Holm")
    app.shot("locked")
    face("match")
    app.wait_text("Mira Holm")

    # After a relaunch: locked, logged in from the keychain, and only the lasting cookie is left.
    app.relaunch()
    app.wait_text("Account Locked")
    face("cancel")
    app.wait_text("Account Locked")
    app.tap_node(app.wait_text(re.compile("^Unlock with ")))
    face("match")
    app.wait_text("Mira Holm")
    app.expect(cookies(server.last("/api/profile")) == {"trusted=yes"}, f"cookies after a relaunch: {server.last('/api/profile').get('Cookie')}")
    app.expect(server.last("/api/profile")["Authorization"] == "Bearer access-2", f"the renewed token was not kept: {server.last('/api/profile')['Authorization']}, {server.paths()}")

    # The session ends on the server: back to the login, and nothing is left but the address.
    server.access.clear()
    server.refresh.clear()
    app.tap_text("Refresh")
    app.wait_text("Session Expired")
    app.shot("expired")
    app.tap_text("Log In Again")
    app.wait_text("Create an Account")
    app.relaunch()
    app.wait_text("Create an Account")
    app.wait_text(MIRA)
    tap_id("password")
    log_in()
    app.expect(not cookies(server.last("/api/login")), "the cookies outlived the session")
    app.cmd("home")
    app.cmd("resume")
    app.wait_text("Mira Holm")  # the lock is off again

    # Logging out.
    app.cmd(f"drag {width // 2} {height * 3 // 4} {width // 2} {height // 4} 300")  # it may be below the edge
    app.settle()
    app.tap_text("Log Out")
    app.tap_text("Log Out Now")
    app.wait_text("Create an Account")
    app.expect(server.bodies["/api/logout"] == [{"refresh": f"refresh-{server.serial}"}], server.bodies["/api/logout"])

    # A new account. Rules one after the other; a draft without the passwords survives a relaunch.
    app.tap_text("Create an Account")
    app.wait_text("New Account")
    fill("name", "Z" * 38)
    for c in "\u00eb\u0141xy":  # room for two more
        app.type(c)
    app.wait_text("Z" * 38 + "\u00eb\u0141")
    for _ in range(40):
        app.cmd("key DEL")
    app.type("Zo\u00eb \u0141ukasz")
    app.cmd("key ENTER")
    app.type(MIRA)
    app.cmd("key ENTER")
    # Typing into a password field that was left starts it afresh.
    for text, problem in (("abc", "Use at least 8 characters."), ("abcdefghi", "Use at least one capital letter."), ("abcdefghiJ", "Use at least one digit.")):
        fill("password", text)
        app.wait_text("Not good enough yet")
        app.cmd("key ENTER")
        app.wait_text(problem)
    fill("password", "abcdefghiJ1")
    app.wait_text("Fair password")
    app.no_text("Use at least one digit.")
    app.type("-%")
    app.wait_text("Strong password")
    app.cmd("key ENTER")
    app.type("abcdefghiJ")
    app.cmd("key ENTER")
    app.wait_text("The passwords are not the same.")
    app.shot("register")
    tap_id("terms")
    app.cmd("home")
    app.relaunch()
    app.wait_text("New Account")
    app.wait_text("Zo\u00eb \u0141ukasz")
    app.wait_text(MIRA)
    app.no_text("Not good enough yet")
    fill("password", "abcdefghiJ1-%")
    app.cmd("key ENTER")
    app.type("abcdefghiJ1-%")
    app.cmd("key ENTER")
    app.wait_text("This address already has an account.")
    for _ in MIRA:
        app.cmd("key DEL")
    app.type("zoe@example.org")
    app.no_text("This address already has an account.")
    for _ in range(3):  # through the passwords, which are still there
        app.cmd("key ENTER")
    app.wait_text("Trial")
    app.wait_text("Zo\u00eb \u0141ukasz")
    app.expect(server.bodies["/api/register"][-1] == {"name": "Zo\u00eb \u0141ukasz", "email": "zoe@example.org", "password": "abcdefghiJ1-%"},
               f"posted {server.bodies['/api/register'][-1]}")
    app.expect(server.last("/api/profile")["X-Device"] == device, "the device has a new number")
    app.relaunch()
    app.wait_text("Trial")
    app.cmd("appearance dark")
    app.settle()
    app.shot("dark")
    app.cmd("rotate landscape")
    app.settle()
    app.wait_text("Zo\u00eb \u0141ukasz")
    app.shot("landscape")
    app.cmd("rotate portrait")
