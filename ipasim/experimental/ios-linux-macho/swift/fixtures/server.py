"""The small JSON servers of the network fixtures' checks: a function gets (path, query) and returns (status, object or bytes)."""
import http.server
import json
import threading
import urllib.parse


class Server:
    def __init__(self, answer):
        self.requests = []
        outer = self

        class Handler(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def do_GET(self):
                url = urllib.parse.urlsplit(self.path)
                outer.requests.append(self.path)
                status, body = answer(url.path, dict(urllib.parse.parse_qsl(url.query)))
                kind = "image/png" if isinstance(body, bytes) else "application/json"
                data = body if isinstance(body, bytes) else json.dumps(body).encode()
                self.send_response(status)
                self.send_header("Content-Type", kind)
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

            def do_POST(self):
                self.rfile.read(int(self.headers.get("Content-Length", 0)))
                self.do_GET()

            def log_message(self, *a):
                pass
        httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        httpd.daemon_threads = True
        self.base = f"http://127.0.0.1:{httpd.server_address[1]}"
        threading.Thread(target=httpd.serve_forever, daemon=True).start()

    def link(self, scheme):
        """The address that tells a fixture app where this server is."""
        return f"{scheme}://open?server=" + urllib.parse.quote(self.base, safe="")
