"""The runner's side for tests: starts the plugin's helper and talks to it. Answers its requests from a folder, from a function, or from a server."""
import collections, fcntl, http.client, mimetypes, mmap, os, select, signal, socket, struct, subprocess, sys, time, urllib.parse, zlib
import wire

PLUGIN = os.environ.get('APKSIM_WEB_PLUGIN') or os.path.join(wire.HERE, '../../build/web/plugin-amd64')
SITE = os.path.join(wire.HERE, 'site')
AGENT = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148'


class Failed(AssertionError): pass


class Engine:
    def __init__(self, *args, schemes=('app',), api=None, start=True, program=None, wait=None, languages=('en-US',)):
        self.socket, theirs = socket.socketpair()
        self.errors = open(os.devnull, 'w') if not os.environ.get('APXWEB_DEBUG') else None
        self.process = _spawn(program or os.path.join(PLUGIN, 'bin/start'), args, theirs.fileno(), self.errors)
        theirs.close()
        self.buffer, self.inbox, self.log = b'', collections.deque(), []
        self.time = wait or float(os.environ.get('APKSIM_WEB_WAIT', 30))
        self.last_id = 0
        self.answer = files            # Request -> None, or an Answer
        self.allow = lambda m: 1       # POLICY -> 0 or 1
        self.requests, self.policies = [], []
        self.bodies = {}               # id -> the start of a long body
        self.pending = {}              # id -> [bytes left, window]
        self.views = {}
        if start:
            self.ready = self.expect('READY')
            self.send('START', wire.CONSTANTS['API'] if api is None else api, AGENT, list(languages), list(schemes))

    def send(self, op, *fields, view=0, id=0, fds=()):
        self.send_raw(wire.pack(op, *fields, view=view, id=id), fds)

    def send_raw(self, b, fds=()):
        if fds: n = socket.send_fds(self.socket, [b], list(fds)); b = b[n:]
        self.socket.sendall(b)

    def next(self, until):
        """One message, or None at the end of the connection."""
        while True:
            if len(self.buffer) >= 4:
                n = struct.unpack('<I', self.buffer[:4])[0]
                if len(self.buffer) >= 4 + n:
                    m, self.buffer = wire.unpack(self.buffer[4:4 + n]), self.buffer[4 + n:]
                    self.log.append(m)
                    del self.log[:-400]
                    return m
            left = until - time.monotonic()
            if left <= 0 or not select.select([self.socket], [], [], left)[0]: raise TimeoutError
            try: b = self.socket.recv(1 << 20)
            except ConnectionResetError: b = b''
            if not b: return None
            self.buffer += b

    def pump(self, until):
        """The next message that is for the test; the questions of the engine are answered here."""
        m = self.next(until)
        if m is None: return None
        if m.op == 'BODY': self.bodies[m.id] = self.bodies.get(m.id, b'') + m[0]
        elif m.op == 'REQUEST':
            m.fields[4] = self.bodies.pop(m.id, b'') + m[4]
            self.requests.append(m)
            a = self.answer(m)
            if a: self.reply(m.id, a)
        elif m.op == 'TAKEN':
            if m.id in self.pending: self.pending[m.id][1] += m[0]; self.feed(m.id)
        elif m.op == 'REQUEST_STOP': self.pending.pop(m.id, None)
        elif m.op == 'POLICY':
            self.policies.append(m)
            a = self.allow(m)
            if a is not None: self.send('DECIDE', a, 0, id=m.id)
        elif m.op == 'FRAME':
            v = self.views.get(m.view)
            if v and m[1] == v.generation: v.took(m)
        return m

    def expect(self, op, test=lambda m: True, wait=None, id=None):
        until = time.monotonic() + (wait or self.time)
        for m in list(self.inbox):
            if m.op == op and (id is None or m.id == id) and test(m): self.inbox.remove(m); return m
        while True:
            try: m = self.pump(until)
            except TimeoutError: raise Failed(f'no {op} in {wait or self.time:g} s; last: ' + '; '.join(map(repr, self.log[-8:]))) from None
            if m is None: raise Failed(f'the helper ended (status {self.process.wait(5)}) while {op} was awaited; last: ' + '; '.join(map(repr, self.log[-4:])))
            if m.op == op and (id is None or m.id == id) and test(m): return m
            if m.op not in ('REQUEST', 'BODY', 'TAKEN', 'POLICY', 'FRAME', 'STATE'): self.inbox.append(m)

    def ask(self, op, *fields, view=0, answer='RESULT', wait=None):
        self.last_id += 1
        id = self.last_id
        self.send(op, *fields, view=view, id=id)
        until = time.monotonic() + (wait or self.time)
        m = self.expect(answer, lambda m: m.id == id, wait)
        return m

    def reply(self, id, a):
        if a.error: self.send('FAIL', a.error[0], a.error[1], id=id); return
        self.send('RESPOND', a.status, a.reason, a.headers, len(a.body) if a.length is None else a.length, id=id)
        self.pending[id] = [a.body, wire.CONSTANTS['WINDOW'], a.part, a.hold]
        self.feed(id)

    def feed(self, id):
        p = self.pending[id]
        while p[0] and p[1]:
            b = p[0][:min(p[1], p[2])]
            self.send('DATA', b, id=id)
            p[0], p[1] = p[0][len(b):], p[1] - len(b)
        if not p[0] and not p[3]: self.send('END', id=id); del self.pending[id]

    def open(self, width=390, height=844, scale=2.0, opener=0):
        n = max(self.views, default=0) + 1
        self.views[n] = v = View(self, n)
        self.send('OPEN', opener, view=n)
        v.size(width, height, scale)
        return v

    def quit(self):
        """Ends it in the orderly way; gives the exit status."""
        try: self.send('QUIT')
        except OSError: pass
        try: return self.process.wait(10)
        finally: self.socket.close()

    def __enter__(self): return self
    def __exit__(self, *_):
        self.socket.close()
        try: self.process.wait(10)
        except subprocess.TimeoutExpired: self.process.kill(); raise Failed('the helper did not end when its socket was closed')


def _spawn(program, args, fd, out):
    return subprocess.Popen([program, *args], pass_fds=(3, fd), preexec_fn=lambda: os.dup2(fd, 3), stdout=out, stderr=out)


class Answer:
    def __init__(self, body=b'', type='text/html', status=200, headers=(), reason='', error=None, length=None, part=1 << 16, hold=False):
        self.body = body.encode() if isinstance(body, str) else body
        self.status, self.reason, self.error, self.length, self.part, self.hold = status, reason, error, length, part, hold
        self.headers = ([('Content-Type', type)] if type else []) + list(headers)


def files(m):
    """The test site, for any address."""
    path = urllib.parse.unquote(urllib.parse.urlsplit(m[2]).path)
    file = os.path.normpath(os.path.join(SITE, path.lstrip('/') or 'index.html'))
    if not file.startswith(SITE) or not os.path.isfile(file): return Answer('<title>404</title>not here', status=404)
    with open(file, 'rb') as f: return Answer(f.read(), {'.js': 'text/javascript', '.html': 'text/html; charset=utf-8'}.get(os.path.splitext(file)[1]) or mimetypes.guess_type(file)[0] or 'text/plain')


def network(m):
    """The real thing, as the runner's network would do it: no redirects followed, the answer as it is."""
    u = urllib.parse.urlsplit(m[2])
    c = http.client.HTTPConnection(u.hostname, u.port or 80, timeout=10)
    try:
        c.request(m[1], u.path + ('?' + u.query if u.query else ''), m[4] or None, dict(m[3]))
        r = c.getresponse()
        return Answer(r.read(), None, r.status, r.getheaders(), r.reason)
    except OSError as e: return Answer(error=(-1004, f'Could not connect to the server. ({e.__class__.__name__})'))
    finally: c.close()


class View:
    def __init__(self, engine, id): self.e, self.id, self.generation, self.memory, self.frames, self.last, self.hold = engine, id, 0, None, 0, None, False

    def size(self, width, height, scale):
        self.w, self.h = round(width * scale), round(height * scale)
        self.generation += 1
        n = self.w * self.h * 4 * wire.CONSTANTS['PICTURES']
        fd = os.memfd_create('picture', os.MFD_ALLOW_SEALING)
        os.ftruncate(fd, n)
        fcntl.fcntl(fd, 1033, 1 | 2 | 4)        # F_ADD_SEALS: its size cannot change
        self.memory = mmap.mmap(fd, n)
        self.e.send('SIZE', width, height, scale, self.generation, n, view=self.id, fds=[fd])
        os.close(fd)
        self.last = None

    def took(self, m):
        self.frames += 1
        before, self.last = self.last, m
        if before is not None and not self.hold: self.e.send('FRAME_DONE', before[0], before[1], view=self.id)

    def fence(self): return self.e.ask('FENCE', view=self.id, answer='FENCED')[0]
    def pixels(self):
        n = self.w * self.h * 4
        return self.memory[n * self.last[0]:n * (self.last[0] + 1)]
    def pixel(self, x, y):
        i = self.w * self.h * 4 * self.last[0] + (int(y) * self.w + int(x)) * 4
        b, g, r, a = self.memory[i:i + 4]
        return r, g, b
    def png(self, file):
        import array
        b = bytearray(self.pixels())
        b[0::4], b[2::4] = b[2::4], b[0::4]
        rows = b''.join(b'\0' + b[y * self.w * 4:(y + 1) * self.w * 4] for y in range(self.h))
        chunk = lambda t, d: struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))
        with open(file, 'wb') as f:
            f.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', self.w, self.h, 8, 6, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(rows, 6)) + chunk(b'IEND', b''))

    def load(self, address, method='GET', headers=(), body=b'', wait=None, done=True, kept=0):
        self.e.send('LOAD', method, address, headers, body, kept, view=self.id)
        if done: self.finished(wait)
        return self
    def finished(self, wait=None):
        def ended(m): return m.view == self.id and m[0] == wire.CONSTANTS['LOAD_FINISHED']
        return self.e.expect('LOAD_STATE', ended, wait)
    def run(self, source, world='', frame=0, args=wire.UNDEFINED, address='', wait=None):
        r = self.e.ask('EVAL', world, frame, source, address, args, view=self.id, wait=wait)
        if r[0]: raise JavaScript(*r)
        return r[1]
    def nodes(self): return [Node(*n[:7], *map(int, n[7:])) for n in self.e.ask('NODES', view=self.id)[1]]
    def node(self, name, role=None):
        for n in self.nodes():
            if name in (n.name, n.value) and role in (None, n.role): return n
        raise Failed(f'no {name!r} on the page: {[n[:3] for n in self.nodes()]}')
    def tap(self, x, y=None):
        if y is None: x, y = x.x + x.w / 2, x.y + x.h / 2
        t = int(time.monotonic() * 1000) & 0xFFFFFFFF
        self.e.send('TOUCH', 0, 0, x, y, t, view=self.id)
        self.e.send('TOUCH', 2, 0, x, y, (t + 50) & 0xFFFFFFFF, view=self.id)
    def tap_text(self, name, role=None): self.tap(self.node(name, role))
    def until(self, source, wait=None, frame=0):
        end = time.monotonic() + (wait or self.e.time)
        while True:
            v = self.run(source, frame=frame)
            if v: return v
            if time.monotonic() > end: raise Failed(f'not true in time: {source}')
            time.sleep(0.02)


Node = collections.namedtuple('Node', 'role name value x y w h flags frame')


class JavaScript(Exception):
    def __init__(self, kind, _, text, line, column, address): super().__init__(text); self.kind, self.text, self.line, self.column, self.address = kind, text, line, column, address


if __name__ == '__main__':          # engine.py ADDRESS FILE.png [WIDTH HEIGHT SCALE]: what the design calls --shot; http by this machine's network, app:// by tests/site
    started = time.monotonic()
    with Engine() as e:
        e.answer = lambda m: network(m) if m[0] == 'http' else files(m)
        size = [float(a) for a in sys.argv[3:6]] or [390, 844, 2]
        v = e.open(int(size[0]), int(size[1]), size[2])
        v.load(sys.argv[1])
        v.fence()
        v.png(sys.argv[2])
        print(f'{e.ready[1]}; {e.ready[3]}; {time.monotonic() - started:.2f} s')
