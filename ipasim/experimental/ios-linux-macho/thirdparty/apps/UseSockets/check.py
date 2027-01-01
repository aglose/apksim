"""GCDWebServer and GCDAsyncSocket in an app: asked by the app itself, and from outside as a browser, a chat client and a UDP client would."""
import json
import re
import socket
import time
import urllib.error
import urllib.parse
import urllib.request

ARGS = ["--locale", "en_US", "--timezone", "UTC"]


def ask(url, data=None, headers=(), opener=urllib.request.build_opener(urllib.request.ProxyHandler({}))):
    """(status, headers, body), whatever the status."""
    try:
        with opener.open(urllib.request.Request(url, data=data, headers=dict(headers)), timeout=20) as r:
            return r.status, r.headers, r.read()
    except urllib.error.HTTPError as e:
        return e.code, e.headers, e.read()


def form(**fields):
    return urllib.parse.urlencode(fields).encode()


def check(app):
    ports = app.wait_for("the servers", lambda: next((m for m in (re.search(r"ports (\d+) (\d+) (\d+) (\d+)", s) for s in app.log) if m), None))
    files, pages, chat, shouts = (int(p) for p in ports.groups())

    # The app asks its own pages, which want a password.
    app.tap_text("Ask")
    app.wait_text("<html><body><p>Hello Bob & Eve</p></body></html>")
    app.wait_text("3 of red apple")
    app.wait_text("1,2,3,4,5,")
    app.expect(any("asked for NSURLAuthenticationMethodHTTPDigest in" in s for s in app.log), "the app was asked for the password")
    app.keep("asked")

    # The same pages from outside.
    base = f"http://127.0.0.1:{pages}"
    status, headers, _ = ask(base + "/hello?name=x")
    app.expect(status == 401 and headers["WWW-Authenticate"].startswith("Digest "), "no page without the password")
    keys = urllib.request.HTTPPasswordMgrWithDefaultRealm()
    keys.add_password(None, base, "ann", "secret")
    inside = urllib.request.build_opener(urllib.request.ProxyHandler({}), urllib.request.HTTPDigestAuthHandler(keys))
    app.expect(ask(base + "/hello?name=x", opener=inside)[2] == b"<html><body><p>Hello x</p></body></html>", "a page")
    app.expect(ask(base + "/nothing", opener=inside)[0] == 404, "a page that is not there")
    app.expect(json.loads(ask(base + "/form", form(a="1 2", b="ü"), opener=inside)[2]) == {"got": {"a": "1 2", "b": "ü"}}, "a form")
    status, headers, body = ask(base + "/count", opener=inside)
    app.expect(body == b"1,2,3,4,5," and headers["Transfer-Encoding"] == "chunked", f"a page in pieces: {body}")
    status, headers, body = ask(base + "/files/hello.txt", headers={"Range": "bytes=6-9"}, opener=inside)
    app.expect((status, headers["Content-Range"], body) == (206, "bytes 6-9/21", b"from"), f"a part of a file: {status} {body}")

    # Files, as the page of GCDWebUploader asks for them.
    base = f"http://127.0.0.1:{files}"
    status, headers, body = ask(base + "/")
    app.expect(status == 200 and b"<title>Phone</title>" in body and headers["Content-Type"] == "text/html; charset=utf-8", "the page of the uploader")
    app.expect(ask(base + "/js/index.js")[0] == 200, "its script")

    def names():
        return [(f["name"], f.get("size")) for f in json.loads(ask(base + "/list?path=/")[2])]
    app.expect(names() == [("hello.txt", 21)], f"the files: {names()}")
    app.expect(ask(base + "/create", form(path="/pictures"))[0] == 200, "a folder")
    data = bytes(range(256)) * 5000
    part = b'--xyz\r\nContent-Disposition: form-data; name="path"\r\n\r\n/pictures/\r\n--xyz\r\nContent-Disposition: form-data; ' \
           b'name="files[]"; filename="cat.bin"\r\nContent-Type: application/octet-stream\r\n\r\n' + data + b"\r\n--xyz--\r\n"
    app.expect(ask(base + "/upload", part, {"Content-Type": "multipart/form-data; boundary=xyz"})[0] == 200, "a file is taken")
    app.wait_text("uploaded cat.bin")
    app.expect((app.data / "Documents/pictures/cat.bin").read_bytes() == data, "the file is there")
    app.expect(ask(base + "/download?path=/pictures/cat.bin")[2] == data, "and comes back")
    app.wait_text("downloaded cat.bin")
    app.expect(ask(base + "/move", form(oldPath="/pictures/cat.bin", newPath="/dog.bin"))[0] == 200, "a file moves")
    app.expect(ask(base + "/delete", form(path="/pictures"))[0] == 200, "a folder is removed")
    app.expect(names() == [("dog.bin", len(data)), ("hello.txt", 21)], f"what is left: {names()}")
    app.wait_text("deleted pictures")
    app.keep("files")

    # The chat, with the app and a guest from outside in it.
    app.tap_text("Chat")
    app.wait_text("1 in the chat")
    app.wait_text("heard: I am the phone")
    with socket.create_connection(("127.0.0.1", chat), 10) as guest:
        lines = guest.makefile("rb")
        app.wait_text("2 in the chat")
        guest.sendall(b"hello ")
        guest.sendall("ev\u00e9ryone\r\nho".encode())
        app.expect(lines.readline() == "hello ev\u00e9ryone\r\n".encode(), "a line comes back whole")
        app.wait_text("heard: hello ev\u00e9ryone")
        guest.sendall(b"w are you\r\nbye\r\n")
        app.wait_text("heard: how are you")
        app.expect(lines.read() == b"how are you\r\nbye\r\n", "the server hangs up when everything is sent")
        app.wait_text("1 in the chat: bye")
    with socket.create_connection(("127.0.0.1", chat), 10):
        app.wait_text("2 in the chat")
    app.wait_text("1 in the chat: Socket closed by remote peer")
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.settimeout(10)
        s.sendto(b"anybody there?", ("127.0.0.1", shouts))
        app.expect(s.recv(100) == b"ANYBODY THERE?", "an answer by UDP")
    app.wait_text("127.0.0.1 shouted: anybody there?")
    app.keep("chat")

    # In the background the web servers stop, and listen again afterwards. GCDWebServer goes on for a second after its last
    # request: each try is one, so they are further apart.
    app.cmd("home")
    for _ in range(5):
        try:
            ask(base + "/")
        except urllib.error.URLError:
            break
        time.sleep(2)
    else:
        app.expect(False, "nobody listens in the background")
    app.cmd("resume")
    files = app.wait_for("the server", lambda: [s for s in app.log if "files on " in s][1:])[0].split()[-1]
    app.expect(ask(f"http://127.0.0.1:{files}/")[0] == 200, "the server is back")
