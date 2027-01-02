#!/usr/bin/env python3
"""Writes one file of an artifact of this workflow run to stdout while it downloads, in parallel ranges, or all of them
into a folder.

    scripts/ci-fetch-artifact.py ARTIFACT MEMBER | zstd -dc | docker load
    scripts/ci-fetch-artifact.py ARTIFACT --into DIR

actions/download-artifact fetches the zip over one connection (the 600 MB Linux image took it 8 to 60 s), writes it out,
and only then can a step read it. This reads the zip's directory from its end, then the member's bytes in 8 MB ranges, a
few at a time, in order (scripts/ci-load-image.sh). Needs GH_TOKEN with actions: read; GitHub Actions sets
GITHUB_REPOSITORY, GITHUB_RUN_ID and GITHUB_API_URL. `--self-test` runs it against a server of its own.
"""
import concurrent.futures, http.client, io, json, os, sys, time, urllib.error, urllib.request, zipfile

CHUNK, WORKERS, TRIES = 8 << 20, 8, 4


def tried(what):
    """what(), again after a pause when the network or the server failed."""
    for attempt in range(TRIES):
        try:
            return what()
        except (OSError, http.client.HTTPException):  # URLError and timeouts are OSErrors; a cut body is not
            if attempt == TRIES - 1:
                raise
            time.sleep(1 + attempt)


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None


def signed_url(artifact):
    """The newest artifact of that name: its zip's address, which needs no token (and must not be sent ours)."""
    api = os.environ.get("GITHUB_API_URL", "https://api.github.com") + "/repos/" + os.environ["GITHUB_REPOSITORY"]
    head = {"Authorization": "Bearer " + os.environ["GH_TOKEN"], "Accept": "application/vnd.github+json"}
    with urllib.request.urlopen(urllib.request.Request(
            f"{api}/actions/runs/{os.environ['GITHUB_RUN_ID']}/artifacts?name={artifact}&per_page=100", headers=head), timeout=30) as r:
        found = [x for x in json.load(r)["artifacts"] if not x["expired"]]
    if not found:  # an OSError: `tried` asks again, for one uploaded a moment ago
        raise FileNotFoundError(f"this run has no artifact {artifact}")
    newest = max(found, key=lambda x: x["id"])
    try:
        urllib.request.build_opener(NoRedirect).open(
            urllib.request.Request(f"{api}/actions/artifacts/{newest['id']}/zip", headers=head), timeout=30)
    except urllib.error.HTTPError as e:
        if e.code in (301, 302, 307) and e.headers.get("Location"):
            return e.headers["Location"]
        raise
    sys.exit("ci-fetch-artifact.py: GitHub gave no address for the artifact")


class Ranges(io.RawIOBase):
    """A file behind an HTTP address that serves ranges, read ahead WORKERS chunks at a time once it is read in order."""

    def __init__(self, url):
        self.url, self.pos, self.ahead = url, 0, {}
        self.pool = concurrent.futures.ThreadPoolExecutor(WORKERS)
        self.size = int(self.get(0, 1, True))

    def get(self, start, end, want_size=False):
        def once():
            req = urllib.request.Request(self.url, headers={"Range": f"bytes={start}-{end - 1}"})
            with urllib.request.urlopen(req, timeout=30) as r:
                if r.status != 206:
                    raise OSError(f"no ranges: status {r.status}")
                data = r.read()
                if len(data) != end - start:
                    raise OSError(f"{len(data)} bytes of {end - start}")
                return r.headers["Content-Range"].rsplit("/", 1)[1] if want_size else data
        return tried(once)

    def seekable(self):
        return True

    def readable(self):
        return True

    def tell(self):
        return self.pos

    def seek(self, offset, whence=0):
        self.pos = offset + (0, self.pos, self.size)[whence]
        return self.pos

    def chunk(self, n):
        if n not in self.ahead:
            self.ahead[n] = self.pool.submit(self.get, n * CHUNK, min((n + 1) * CHUNK, self.size))
        return self.ahead[n]

    def readinto(self, buf):
        if self.pos >= self.size:
            return 0
        n, at = divmod(self.pos, CHUNK)
        data = self.chunk(n).result()
        got = data[at:at + len(buf)]
        buf[:len(got)] = got
        self.pos += len(got)
        if at + len(got) >= len(data):  # read to its end: in order from here on, so fetch what follows
            for k in range(n + 1, n + 1 + WORKERS):
                if k * CHUNK < self.size:
                    self.chunk(k)
        for old in [k for k in self.ahead if k < n]:
            del self.ahead[old]
        return len(got)


def copy(url, member, out):
    start = time.time()
    with zipfile.ZipFile(io.BufferedReader(Ranges(url), 1 << 20)) as z, z.open(member) as f:  # zipfile checks the CRC
        total = 0
        while data := f.read(1 << 20):
            out.write(data)
            total += len(data)
    out.flush()
    print(f"{member}: {total / 1e6:.0f} MB in {time.time() - start:.1f} s", file=sys.stderr)


def extract(url, into):
    start = time.time()
    with zipfile.ZipFile(io.BufferedReader(Ranges(url), 1 << 20)) as z:
        z.extractall(into)
        total = sum(i.file_size for i in z.infolist())
    print(f"{into}: {total / 1e6:.0f} MB in {time.time() - start:.1f} s", file=sys.stderr)


def self_test():
    import http.server, random, re, tempfile, threading
    rnd = random.Random(4)
    want = {"image.bin": rnd.randbytes(3 * CHUNK + 12345), "small.bin": b"x" * 10, "app/build/app.apk": b"y" * 20}
    blob = io.BytesIO()
    with zipfile.ZipFile(blob, "w", zipfile.ZIP_STORED) as z:
        for name, data in want.items():
            z.writestr(name, data)
    blob = blob.getvalue()
    drops = [2]  # requests to answer short, as a dropped connection does
    errors = ["/artifacts?", "/zip"]  # the API's first answer to each is a 502
    unlisted = [1]  # then a listing without the artifact, as one just uploaded can have

    class H(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            if errors and errors[0] in self.path:
                errors.pop(0)
                self.send_response(502)
                body = b""
            elif "/artifacts?" in self.path and unlisted:
                unlisted.pop()
                body = b'{"artifacts": []}'
                self.send_response(200)
            elif "/artifacts?" in self.path:
                body = json.dumps({"artifacts": [{"id": 5, "expired": True}, {"id": 3, "expired": False}, {"id": 4, "expired": False}]}).encode()
                self.send_response(200)
            elif self.path.endswith("/actions/artifacts/4/zip"):
                assert self.headers["Authorization"] == "Bearer t"
                self.send_response(302)
                self.send_header("Location", f"http://127.0.0.1:{port}/blob")
                body = b""
            else:
                assert "Authorization" not in self.headers, "the token went to the storage server"
                a, b = map(int, re.match(r"bytes=(\d+)-(\d+)", self.headers["Range"]).groups())
                body = blob[a:b + 1]
                self.send_response(206)
                self.send_header("Content-Range", f"bytes {a}-{b}/{len(blob)}")
                if a and drops[0]:
                    drops[0] -= 1
                    self.send_header("Content-Length", str(len(body)))
                    self.end_headers()
                    self.wfile.write(body[:len(body) // 2])
                    return
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *a):
            pass

    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
    port = srv.server_address[1]
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    os.environ.update(GITHUB_API_URL=f"http://127.0.0.1:{port}", GITHUB_REPOSITORY="o/r", GITHUB_RUN_ID="1", GH_TOKEN="t", no_proxy="*")
    for name, data in want.items():
        out = io.BytesIO()
        copy(tried(lambda: signed_url("image")), name, out)
        assert out.getvalue() == data, name
    with tempfile.TemporaryDirectory() as into:
        extract(tried(lambda: signed_url("image")), into)
        for name, data in want.items():
            assert open(os.path.join(into, name), "rb").read() == data, name
    assert drops[0] == 0 and not errors and not unlisted
    print("ci-fetch-artifact.py: all checks passed")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        self_test()
    elif sys.argv[2] == "--into":
        extract(tried(lambda: signed_url(sys.argv[1])), sys.argv[3])
    else:
        copy(tried(lambda: signed_url(sys.argv[1])), sys.argv[2], sys.stdout.buffer)
