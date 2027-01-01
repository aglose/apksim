#!/usr/bin/env python3
"""Peers that lie, on both sides. hostile.py [client|helper] [SEEDS]: `client`: helpers that say what they must not, against client.c built with sanitizers
($APXWEB_CLIENT, tests/client_test.c). `helper`: runners that do, against the plugin ($APKSIM_WEB_PLUGIN)."""
import os, random, re, signal, socket, struct, subprocess, sys, tempfile, time
import wire
from engine import AGENT, PLUGIN, Engine, Failed, files
from protocol import below, gone
from wire import CONSTANTS as C, OPS, pack

CLIENT = os.environ.get('APXWEB_CLIENT', os.path.join(wire.HERE, '../../build/web/tests/client_test'))
failed = 0
def check(ok, what, detail=''):
    global failed
    failed += not ok
    print(f"{'ok  ' if ok else 'FAIL'} {what}{'' if ok else f': {detail}'}", flush=True)

READY = ('READY', C['API'], 'Fake 1', 0, 'none')
FRAME = lambda *a, seq=1: pack('FRAME', *a, seq, view=1)
raw = lambda op, body=b'', n=None: struct.pack('<IHIQ', 14 + len(body) if n is None else n, OPS[op][0] if isinstance(op, str) else op, 1, 0) + body

def fake(mode):
    """This program as the helper: descriptor 3 is the runner."""
    s = socket.socket(fileno=3)
    say = lambda b: s.sendall(b)
    if mode == 'silent': time.sleep(60)
    if mode == 'early': os._exit(9)
    if mode == 'api': say(pack('READY', 99, 'x', 0, 'y')); time.sleep(60)
    if mode == 'first': say(pack('PONG')); time.sleep(60)
    if mode == 'nothing': return
    if mode == 'escape': say(pack('READY', C['API'], '\x1b]0;evil\x07' + 'x' * 500, 0, 'y')); os._exit(3)
    say(pack(*READY))
    if mode == 'deaf': time.sleep(60)
    if mode == 'tidies':                    # as the launcher does: SIGTERM is its sign to clean up, and SIGKILL would leave no time for that
        def tidy(*_):
            with open(os.path.join(os.environ['TMPDIR'], 'tidied'), 'w'): pass
            os._exit(0)
        signal.signal(signal.SIGTERM, tidy)
        while True: time.sleep(60)
    if mode == 'hang': time.sleep(60)
    if mode == 'segv': os.kill(os.getpid(), signal.SIGSEGV)
    if mode in ('quit', 'pongs', 'stubborn'):
        b = b''
        if mode == 'stubborn': signal.signal(signal.SIGTERM, signal.SIG_IGN)
        while True:
            b += s.recv(65536)
            while len(b) >= 4 and len(b) >= 4 + (n := struct.unpack('<I', b[:4])[0]):
                m, b = wire.unpack(b[4:4 + n]), b[4 + n:]
                if m.op == 'PING': say(pack('PONG', id=m.id))
                if m.op == 'QUIT': os._exit(0) if mode == 'quit' else time.sleep(60)
    if mode == 'closes': s.close(); time.sleep(60)
    if mode in SAYS:
        for b in SAYS[mode]: say(b)
        time.sleep(60)
    if mode.startswith('random'):
        r = random.Random(int(mode[6:]))
        try:
            for _ in range(200): say(r.choice([mutated, lawful, noise])(r, 'r'))
        except OSError: pass
        time.sleep(0.1); os._exit(0)

SAYS = {                                    # what the helper says -> how the client ends
    'length 0': [struct.pack('<I', 0) + b'x' * 30], 'length 4 GB': [struct.pack('<I', 0xFFFFFFFF) + b'x' * 30], 'one over the limit': [struct.pack('<I', C['LIMIT'] + 1) + b'x' * 30],
    'the wrong way': [pack('LOAD', 'GET', 'x', [], b'', 0)], 'too short': [raw('FRAME', b'1234')], 'too long': [raw('PONG', b'1')],
    'text over the end': [raw('GAP', struct.pack('<I', 1 << 30) + b'abc')], 'text that is no UTF-8': [raw('GAP', struct.pack('<I', 2) + b'\xc0\x80')], 'a zero in a text': [raw('GAP', struct.pack('<I', 1) + b'\0')],
    'an odd list': [raw('REQUEST', struct.pack('<III', 0, 0, 0) + struct.pack('<II', 1, 0) + struct.pack('<II', 0, 0))], 'a list of 4 billion': [raw('HISTORY_IS', struct.pack('<II', 0, 0xFFFFFFFE))],
    'a value in 100 others': [raw('RESULT', struct.pack('<I', 0) + struct.pack('<BI', 7, 1) * 100 + b'\0' + b'\0' * 20)], 'a value of no kind': [raw('RESULT', struct.pack('<I', 0) + b'\x63' + b'\0' * 20)],
    'a number that is none': [raw('STATE', struct.pack('<IIdI', 0, 0, float('nan'), 0))],
    'a picture that is not there': [FRAME(2, 1, 80, 60, 0, 0, 80, 60)], 'a picture of another size': [FRAME(0, 1, 800, 60, 0, 0, 80, 60)],
    'damage outside': [FRAME(0, 1, 80, 60, 1, 0, 80, 60)], 'damage that wraps': [FRAME(0, 1, 80, 60, 0xFFFFFFFF, 0, 2, 60)],
}

def text(r): return ''.join(r.choice(['a', 'ü', '日', '😀', '/', '"', '\\', '\n', ' ', '%', ':']) for _ in range(r.choice([0, 1, 5, 40])))
def number(r, bits): return r.choice([0, 1, 2, 3, 100, (1 << bits) - 1, 1 << (bits - 1), r.getrandbits(bits)])
def value(r, depth=0):
    k = r.randrange(7 if depth > 3 else 9)
    return [wire.UNDEFINED, None, True, False, r.choice([0.5, float('nan'), 1e300]), text(r), 'app://localhost/'][k] if k < 7 else [value(r, depth + 1) for _ in range(r.randrange(4))] if k == 7 else {text(r): value(r, depth + 1) for _ in range(r.randrange(4))}
def lawful(r, to, avoid=()):
    """a message whose form is right and whose contents are not thought about"""
    op = r.choice([o for o, v in OPS.items() if v[1] == to and o not in avoid])
    f = []
    for k in OPS[op][2]:
        f.append(number(r, 32) if k == 'u' else r.randrange(-9, 999) if k == 'i' else number(r, 64) if k == 'q' else r.choice([0.0, -1.0, 1e308, 200.5, 3.0]) if k == 'd' else r.choice([text(r), 'app://localhost/', 'https://a.test/', 'GET', 'main'])
                 if k == 's' else r.randbytes(r.choice([0, 1, 99])) if k == 'b' else [text(r) for _ in range(r.randrange(4))] if k == 'L' else [(r.choice(['X-A', text(r)]), text(r)) for _ in range(r.randrange(4))] if k == 'P' else value(r))
    return pack(op, *f, view=r.choice([0, 1, 1, 1, 1, 2, 9]), id=r.choice([0, 1, 2, 3, 77, 1 << 63]))
def mutated(r, to):
    b = bytearray(lawful(r, to))
    for _ in range(r.randrange(1, 4)): b[r.randrange(4, len(b))] = r.randrange(256)
    return bytes(b)
def noise(r, to): b = r.randbytes(r.randrange(1, 60)); return struct.pack('<I', len(b) + r.choice([0, 0, 0, 1])) + b


def client(seeds):
    with tempfile.TemporaryDirectory() as d:
        program = os.path.join(d, 'fake')
        with open(program, 'w') as f: f.write(f"#!/bin/sh\nexport PYTHONDONTWRITEBYTECODE=1\nexec '{sys.executable}' '{os.path.abspath(__file__)}' fake \"$@\"\n")
        os.chmod(program, 0o755)
        def run(mode, *word, program=program, most=20):
            started = time.monotonic()
            p = subprocess.run([CLIENT, program, *([mode] if mode else [])], capture_output=True, text=True, timeout=60)
            out = p.stdout.strip()
            check(p.returncode == 0 and 'Sanitizer' not in p.stderr and time.monotonic() - started < most and any(out.startswith(w) for w in word) and '\x1b' not in out, f'a helper: {mode or program}: {out}', f'{p.returncode} {out} {p.stderr[-1500:]}')
        for mode, word in [('silent', 'hangs: the web engine did not begin'), ('early', 'crashed: the web engine ended with status 9'), ('nothing', 'crashed: the web engine ended with status 0'), ('api', 'other api: the plugin\'s web engine speaks version 99'), ('first', 'hostile'), ('escape', 'crashed'),
                           ('deaf', 'hangs: the web engine takes no messages'), ('hang', 'hangs: no PONG'), ('segv', 'crashed: the web engine crashed: Segmentation'), ('quit', 'quit'), ('closes', 'hangs: the web engine closed')]: run(mode, word)
        before, os.environ['TMPDIR'] = os.environ.get('TMPDIR'), d
        run('tidies', 'hangs: the web engine takes no messages'); check(os.path.exists(d + '/tidied'), 'a helper that takes nothing can still clean up')
        if before is None: del os.environ['TMPDIR']
        else: os.environ['TMPDIR'] = before
        for mode in SAYS: run(mode, 'hostile')
        run('', 'not started: /nobody: No such', program='/nobody'); run('', 'not started: ', program=__file__[:-10] + 'site/index.html')
        other = os.path.join(d, 'other')                    # the plugin for another processor: its script runs, its program does not
        with open(other, 'w') as f: f.write(f"#!/bin/sh\nexec '{d}/foreign'\n")
        with open(d + '/foreign', 'wb') as f: f.write(b'\x7fELF\x02\x01\x01' + b'\0' * 9 + struct.pack('<HHI', 2, 0x1234, 1) + b'\0' * 99)
        os.chmod(other, 0o755); os.chmod(d + '/foreign', 0o755)
        run('', "not started: the web engine's program cannot run here", program=other)
        bad = 0
        for seed in range(seeds):
            p = subprocess.run([CLIENT, program, f'random{seed}'], capture_output=True, text=True, timeout=60)
            if p.returncode or 'Sanitizer' in p.stderr or not p.stdout.startswith(('hostile', 'crashed', 'hangs')): bad += 1; print(seed, p.returncode, p.stdout, p.stderr[-800:])
        check(not bad, f'{seeds} helpers that say anything', f'{bad} of them')


def helper(seeds):
    def over(what, status, *messages, page=False, fds=(), word=''):
        e = Engine()
        if page: e.open(40, 40, 1).load('app://localhost/')
        all_, tmp = below(e.process.pid), [f for f in os.listdir('/tmp') if f.startswith('apksim-web.')]
        try:
            for m in messages: e.send_raw(m, fds)
        except OSError: pass
        why, end = '', time.monotonic() + 20
        try:
            while (m := e.next(end)): why = m[1] if m.op == 'ERROR' and not m[0] else why
        except TimeoutError: why = 'it goes on'
        try: got = e.process.wait(5)
        except subprocess.TimeoutExpired: got = 'runs'; e.process.kill()
        check(got == status and word in why, f'a runner: {what}: {why}', f'status {got}, {why!r}')
        e.socket.close(); gone(all_, tmp)
    e = lambda *a, **k: pack(*a, **k)
    size = lambda *a: e('SIZE', *a, view=1)
    start = lambda api: e('START', api, 'x', [], [])
    for what, b in [('length 0', struct.pack('<I', 0) + b'x' * 30), ('length 4 GB', struct.pack('<I', 0xFFFFFFFF)), ('the wrong way', e('PONG')), ('text over the end', raw('TEXT', struct.pack('<I', 9) + b'a')),
                    ('no UTF-8', raw('TEXT', struct.pack('<I', 1) + b'\xff')), ('an infinite number', raw('SCROLL', struct.pack('<dddd', 0, 0, 0, float('inf')))), ('values in one another', raw('EVAL', struct.pack('<IQII', 0, 0, 0, 0) + struct.pack('<BI', 7, 1) * 70 + b'\0'))]: over(what, 70, b)
    over('a second START', 70, start(1))
    r = os.memfd_create('x'); os.ftruncate(r, 4096)
    over('memory that is too small', 70, e('OPEN', 0, view=1), size(100, 100, 1.0, 1, 80000), fds=[r]); over('no memory', 70, e('OPEN', 0, view=1), size(100, 100, 1.0, 1, 80000))
    over('a view of 4 billion points', 70, e('OPEN', 0, view=1), size(1 << 31, 1 << 31, 2.0, 1, 1 << 40), fds=[r])
    with tempfile.TemporaryFile() as f: over('a wrong sum of bytes', 70, e('OPEN', 0, view=1), size(100, 100, 1.0, 1, 4096), fds=[r])
    os.close(r)
    # another version, before anything else
    x = Engine(api=7); end = time.monotonic() + 10; said = []
    while (m := x.next(end)): said.append(m)
    check(x.process.wait(5) == 70 and any('7' in m[1] for m in said if m.op == 'ERROR'), f'a runner of another version: {said[-1][1] if said else ""}', said)
    # answers to what was asked: too much, too early, twice
    def answers(what, *f):
        with Engine() as e:
            asked = []
            e.answer = lambda m: asked.append(m.id)
            v = e.open(40, 40, 1); v.load('https://a.test/', done=False)
            end = time.monotonic() + 10
            while not asked: e.pump(end)
            try:
                for m in f: e.send_raw(m(asked[0]))
            except OSError: pass
            status = e.process.wait(10)
            check(status == 70, f'a runner that answers {what}', status)
    ok = lambda i, n=(1 << 64) - 1: pack('RESPOND', 200, '', [], n, id=i)
    answers('with data first', lambda i: pack('DATA', b'x', id=i)); answers('twice', ok, ok); answers('with status 7', lambda i: pack('RESPOND', 7, '', [], 0, id=i))
    answers('with more than the window', ok, lambda i: pack('DATA', b'x' * (C['WINDOW'] + 1), id=i)); answers('with more than it said', lambda i: ok(i, 3), lambda i: pack('DATA', b'xxxx', id=i))
    # headers that would be more than headers
    with Engine() as x:
        from engine import Answer
        x.answer = lambda m: Answer('<title>fine</title>', headers=[('X-A', 'b\r\nSet-Cookie: evil=1'), ('Bad Name\n', 'x'), ('Content-Length', '1'), ('Transfer-Encoding', 'chunked'), ('X-B', 'fine')])
        v = x.open(40, 40, 1).load('https://a.test/')
        check(v.run("[document.title, document.cookie]") == ['fine', ''], 'headers with line ends, and a length of their own')
    # a runner that does not read
    x = Engine(); x.open(40, 40, 1).load('app://localhost/')
    try:
        x.socket.settimeout(20)
        for i in range(400): x.send('EVAL', '', 0, "'x'.repeat(1e6)", '', wire.UNDEFINED, view=1, id=i + 1000)
    except OSError: pass
    try: status = x.process.wait(60)
    except subprocess.TimeoutExpired: status = 'runs'
    x.socket.close(); check(status == 72, 'a runner that does not read', status)
    # anything in the right form: the helper goes on, and says of each what it cannot do
    bad, sent, ends = 0, 0, {}
    for seed in range(seeds):
        r = random.Random(seed)
        x = Engine()
        v = x.open(40, 40, 1).load('app://localhost/frames.html')
        try:
            for i in range(150):
                x.send_raw(lawful(r, 'e', ('START', 'QUIT', 'SIZE', 'OPEN', 'FRAME_DONE'))); sent += 1
                if not i % 5:
                    try:
                        while x.pump(time.monotonic() + 0.01): pass
                    except TimeoutError: pass
            m = x.ask('PING', answer='PONG', wait=20)
            x.socket.close()
        except (OSError, Failed): x.socket.close()
        try: status = x.process.wait(20)
        except subprocess.TimeoutExpired: status = 'runs'; x.process.kill()
        ends[status] = ends.get(status, 0) + 1
        if status: bad += 1; print('seed', seed, 'status', status, [m for m in x.log if m.op == 'ERROR'][-1:])
    check(not bad, f'{seeds} runners that say anything in the right form, {sent} messages; statuses {ends}', f'{bad} ended otherwise')


if __name__ == '__main__':
    if sys.argv[1:2] == ['fake']: fake(sys.argv[2]); sys.exit()
    n = int(sys.argv[2]) if len(sys.argv) > 2 else 20
    if sys.argv[1:2] != ['helper']: client(n)
    if sys.argv[1:2] != ['client']: helper(n)
    print(f'{failed} failed' if failed else 'all passed'); sys.exit(bool(failed))
