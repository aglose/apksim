"""What tests ask of httpbin.org, answered here: `Server(files).base`. files: more answers, path -> bytes or (bytes, content type)."""
import base64
import email.parser
import email.policy
import http.server
import json
import threading
import time
import urllib.parse


class Server:
    def __init__(self, files=(), images=(b"", b"")):
        files, (png, jpeg) = dict(files), images
        self.requests, outer = [], self

        class Handler(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def answer(self, status, data=b"", kind="application/json", **headers):
                data = data if isinstance(data, bytes) else json.dumps(data).encode()
                self.send_response(status)
                self.send_header("Content-Type", kind)
                if status != 204:
                    self.send_header("Content-Length", str(len(data)))
                for k, v in headers.items():
                    self.send_header(k.replace("_", "-"), v)
                self.end_headers()
                if self.command != "HEAD" and status != 204:
                    for i in range(0, len(data), 1 << 18):  # a large one takes its time, as from the internet
                        if i:
                            time.sleep(.02)
                        self.wfile.write(data[i:i + (1 << 18)])

            def body(self):
                if self.headers.get("Transfer-Encoding") != "chunked":
                    return self.rfile.read(int(self.headers.get("Content-Length") or 0))
                data = b""
                while n := int(self.rfile.readline(), 16):
                    data += self.rfile.read(n)
                    self.rfile.readline()
                self.rfile.readline()
                return data

            def handle_any(self):
                url, body = urllib.parse.urlsplit(self.path), self.body()
                outer.requests.append((self.command, self.path, dict(self.headers), body))
                what, _, rest = url.path.strip("/").partition("/")
                kind = self.headers.get("Content-Type", "").split(";")[0]
                echo = {"args": dict(urllib.parse.parse_qsl(url.query)), "headers": {k.title(): v for k, v in self.headers.items()},
                        "url": outer.base + self.path, "data": "" if kind.startswith("application/x-www") else body.decode("latin-1"),
                        "form": dict(urllib.parse.parse_qsl(body.decode("latin-1"))) if kind.startswith("application/x-www") else {},
                        "json": json.loads(body) if kind == "application/json" and body else None, "method": self.command}
                if kind.startswith("multipart/form-data"):
                    whole = email.parser.BytesParser(policy=email.policy.HTTP).parsebytes(b"Content-Type: " + self.headers["Content-Type"].encode() + b"\r\n\r\n" + body)
                    echo.update(data="", files={})
                    for part in whole.iter_parts():
                        name = part.get_param("name", header="content-disposition")
                        echo["files" if part.get_filename() else "form"][name] = (part.get_payload(decode=True) or b"").decode("latin-1")
                if self.path in files or url.path in files:
                    found = files.get(self.path, files.get(url.path))
                    data, kind = found if isinstance(found, tuple) else (found, "application/octet-stream")
                    self.answer(200, data, kind)
                elif what == "avatar":
                    self.answer(200, png, "image/png")
                elif what in ("get", "post", "put", "patch", "delete", "headers", "anything"):
                    self.answer(200, echo)
                elif what == "status":
                    self.answer(int(rest))
                elif what == "delay":
                    time.sleep(float(rest))
                    self.answer(200, echo)
                elif what in ("redirect", "absolute-redirect", "relative-redirect"):
                    self.answer(302, kind="text/html", Location="/get" if rest == "1" else f"/redirect/{int(rest) - 1}")
                elif what == "image":
                    want = rest or ("png" if "image/png" in self.headers.get("Accept", "") or "*/*" in self.headers.get("Accept", "*/*") else "jpeg")
                    self.answer(200, png if want == "png" else jpeg, "image/" + want)
                elif what == "bytes":
                    self.answer(200, bytes(i * 7 % 256 for i in range(int(rest or 1024))), "application/octet-stream")
                elif what in ("basic-auth", "hidden-basic-auth"):
                    right = "Basic " + base64.b64encode(rest.replace("/", ":").encode()).decode()
                    if self.headers.get("Authorization") == right:
                        self.answer(200, {"authenticated": True, "user": rest.split("/")[0]})
                    elif what == "basic-auth":
                        self.answer(401, WWW_Authenticate='Basic realm="Fake Realm"')
                    else:
                        self.answer(404)
                elif what in ("", "html"):
                    self.answer(200, b"<!DOCTYPE html><html><body><h1>Herman Melville</h1></body></html>", "text/html; charset=utf-8")
                elif what == "xml":
                    self.answer(200, b"<?xml version='1.0'?><slideshow><slide/></slideshow>", "application/xml")
                else:
                    self.answer(404, b"<h1>Not Found</h1>", "text/html")
            do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = do_HEAD = handle_any

            def log_message(self, *a):
                pass
        httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        httpd.daemon_threads = True
        httpd.handle_error = lambda *a: None
        self.base = f"http://127.0.0.1:{httpd.server_address[1]}"
        threading.Thread(target=httpd.serve_forever, daemon=True).start()
