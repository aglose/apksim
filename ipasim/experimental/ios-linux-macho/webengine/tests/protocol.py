#!/usr/bin/env python3
"""Tests of the web engine's helper by itself: no app, no emulation, no outside network. protocol.py [NAME...]; $APKSIM_WEB_PLUGIN is the plugin."""
import datetime, http.server, json, math, os, shutil, signal, socket, struct, subprocess, sys, tempfile, threading, time, urllib.parse
import wire
from engine import AGENT, PLUGIN, Answer, Engine, Failed, JavaScript, files, network
from wire import CONSTANTS as C, UNDEFINED

def same(a, b, what=''):
    if a != b and not (isinstance(a, float) and isinstance(b, float) and math.isnan(a) and math.isnan(b)): raise Failed(f'{what}: {a!r} is not {b!r}')
def raises(f, kind, *words):
    try: v = f()
    except JavaScript as e:
        same(e.kind, C[kind], str(e))
        for w in words:
            if w not in str(e): raise Failed(f'{w!r} is not in {e}')
        return e
    raise Failed(f'no error, but {v!r}')


def page():
    """a page by the app's own scheme: module, title, state, a POST with its body, what can be read"""
    with Engine() as e:
        e.answer = lambda m: Answer(m[1] + ' ' + m[4].decode() + ' ' + dict(m[3]).get('X-A', ''), 'text/plain', 201, [('X-B', 'b')], 'Made') if 'post' in m[2] else files(m)
        v = e.open().load('app://localhost/')
        v.until('window.module')
        same(v.run('[module, document.title, location.origin, isSecureContext, navigator.userAgent, devicePixelRatio, innerWidth, innerHeight]'),
             ['hello you', 'Test site', 'app://localhost', True, AGENT, 2, 390, 844])
        same(v.run("const r = await fetch('/post?a=1', {method: 'POST', headers: {'X-A': 'x'}, body: text}); return [r.status, r.statusText, r.headers.get('X-B'), await r.text()]",
                   args={'text': 'körper'}), [201, 'Made', 'b', 'POST körper x'])
        r = e.requests[0]
        same([r[0], r[1], r[2], r[5], r.view], ['app', 'GET', 'app://localhost/', 1, v.id])
        n = {(a.role, a.name): a for a in v.nodes()}
        for k in [('heading', 'Sign in'), ('link', 'the second page'), ('textbox', 'Name'), ('textbox', 'Password'), ('button', 'Sign in now'), ('checkbox', 'Keep me signed in'), ('text', '日本語 العربية עברית 😀')]:
            if k not in n: raise Failed(f'{k} is not among {list(n)}')
        b = n['button', 'Sign in now']
        same([b.x, b.w, b.flags], [32, 326, C['NODE_PRESSABLE']])


def values():
    """every kind of value both ways, errors with their line, async functions, worlds"""
    with Engine() as e:
        v = e.open().load('app://localhost/')
        when = datetime.datetime(2026, 1, 2, 3, 4, 5, tzinfo=datetime.timezone.utc)
        for source, out in [('undefined', UNDEFINED), ('null', None), ('true', True), ('1.5', 1.5), ('NaN', math.nan), ('-Infinity', -math.inf), ("'a\\0ü😀'", 'a\0ü😀'), ("'\\ud800x'", '\ufffdx'),
                            ('new Date(1767323045000)', when), ('[1,[2],,{a:{b:[]}}]', [1, [2], UNDEFINED, {'a': {'b': []}}]), ('({})', {}), ('new Date(NaN)', 'Invalid Date')]:
            same(v.run(source), out, source)
            if source != 'new Date(NaN)': same(v.run('return x', args={'x': out}), out, source + ' and back')
        for source in ['document', '(function(){})', 'Promise.resolve(1)', "Symbol('a')", '[document.body]', 'const a=[];a.push(a);a', 'window']: raises(lambda: v.run(source), 'RESULT_UNSUPPORTED')
        x = raises(lambda: v.run('let q = 1;\n\n  nope.x', address='app://localhost/my.js'), 'RESULT_EXCEPTION', "Can't find variable: nope")
        same([x.line, x.address], [3, 'app://localhost/my.js'])
        same(raises(lambda: v.run('1 +'), 'RESULT_EXCEPTION', 'SyntaxError').line, 1)
        raises(lambda: v.run("throw new TypeError('mine')"), 'RESULT_EXCEPTION', 'TypeError: mine')
        raises(lambda: v.run('({get a() { throw 1 }})'), 'RESULT_UNSUPPORTED')
        same(v.run('await new Promise(r => setTimeout(r, 20)); return a + b.c[1]', args={'a': 'x', 'b': {'c': [0, 'y']}}), 'xy')
        same(raises(lambda: v.run('await null;\nthrow new Error("later")', args={}), 'RESULT_EXCEPTION', 'later').line, 2)
        raises(lambda: v.run('return 1', args={'a b': 1}), 'RESULT_EXCEPTION', 'identifier')
        same(v.run('var mine = 1; typeof module', world='other'), 'undefined')
        same([v.run('mine', world='other'), v.run('typeof mine'), v.run('document.title', world='other')], [1, 'undefined', 'Test site'])
        same(v.run("typeof tell + typeof window.webkit"), 'undefinedundefined', 'what the page can see of us')
        m = e.ask('EVAL', 'apksim', 0, '1', '', UNDEFINED, view=v.id, answer='ERROR')
        same(m[0], wire.OPS['EVAL'][0])


def messages():
    """message handlers: which frame speaks, from where, in which world; user scripts"""
    with Engine() as e:
        v = e.open()
        e.send('HANDLERS', ['bridge', '', '', 'secret', 'mine', ''], view=v.id)
        e.send('SCRIPT', '', C['SCRIPT_ALL_FRAMES'], "webkit.messageHandlers.bridge.postMessage(['start', location.href, document.readyState])", view=v.id)
        e.send('SCRIPT', 'mine', C['SCRIPT_AT_END'], "webkit.messageHandlers.secret.postMessage(document.title)", view=v.id)
        v.load('app://localhost/frames.html')
        got = {}
        for _ in range(4): m = e.expect('MESSAGE'); got[m[0], m[4]] = m
        main, inner, other = got['bridge', 'app://localhost/frames.html'], got['bridge', 'app://localhost/inner.html?same'], got['bridge', 'app://other/inner.html?other']
        same([(m[3], m[5]) for m in (main, inner, other)], [(1, 'app://localhost'), (0, 'app://localhost'), (0, 'app://other')])
        same(len({m[2] for m in (main, inner, other)}), 3, 'ids')
        for m in (main, inner, other): same(m[6], ['start', m[4], 'loading'])
        secret = got['secret', 'app://localhost/frames.html']
        same([secret[1], secret[6]], ['mine', 'Frames'])
        same(v.run('Object.keys(webkit.messageHandlers)'), ['bridge'])
        # a page cannot speak for another frame, whatever it changes
        v.run("Object.prototype.main = 1; self.origin = 'app://evil'; webkit.messageHandlers.bridge.postMessage({origin: 'app://localhost', main: true, a: new Date(5), b: NaN, c: undefined})", frame=other[2])
        m = e.expect('MESSAGE')
        same([m[2], m[3], m[5]], [other[2], 0, 'app://other'])
        same(math.isnan(m[6]['b']) and m[6]['c'] is UNDEFINED and m[6]['a'].timestamp() == 0.005, True, repr(m[6]))
        same(v.run("try { webkit.messageHandlers.bridge.postMessage(() => 1) } catch (e) { e.name }", frame=inner[2]), 'DataCloneError')
        same(v.run('b.textContent', frame=other[2]), 'Inner button?other')
        raises(lambda: v.run('1', frame=99999), 'RESULT_GONE')
        # a promise whose page goes before it settles
        x = e.open(); x.load('app://localhost/')
        e.send('EVAL', '', 0, 'window.kept = new Promise(yes => { window.go = yes }); return kept', '', {}, view=x.id, id=901)
        x.load('app://localhost/second.html'); m = e.expect('RESULT', id=901); same([m[0], 'no longer reachable' in m[2]], [C['RESULT_EXCEPTION'], True])
        same(v.run("[...Object.getOwnPropertyNames(self), ...Object.getOwnPropertyNames(frames[0])].filter(n => /apksim|webkit$/i.test(n))"), ['webkit', 'webkit'], 'what a page can see of us')
        # new handlers reach the pages that are there, and pages in a new process
        e.send('HANDLERS', ['late', '', ''], view=v.id)
        same(v.run('Object.keys(webkit.messageHandlers)'), ['late'])
        e.send('SCRIPTS_CLEAR', view=v.id)
        v.load('http://site.test/')
        same(v.run("webkit.messageHandlers.late.postMessage('x'); Object.keys(webkit.messageHandlers)"), ['late'])
        same(e.expect('MESSAGE')[5], 'http://site.test')


def forging():
    """a page that speaks for another site, from a frame that it removes, or with a click that goes nowhere"""
    with Engine() as e:
        site = lambda m: Answer('<title>t</title><script>onmessage=e=>eval(e.data)</script><h1>' + m[2] + '</h1><iframe id=f src="' + ('/inner' if '//evil' in m[2] and 'inner' not in m[2] else 'about:blank') + '"></iframe>')
        e.answer = site
        v = e.open()
        e.send('HANDLERS', ['login', '', '', 'login', 'mine', ''], view=v.id)
        v.load('http://evil.test/')
        v.run("pm = f.contentWindow.webkit.messageHandlers.login.postMessage; f.src = 'http://bank.test/?a'; 1")
        v.until("(() => { try { return !f.contentDocument } catch (e) { return true } })()")
        v.run("pm('forged'); 1")
        m = e.expect('MESSAGE'); same(m[4:7], ['http://evil.test/inner', 'http://evil.test', 'forged'], 'a function kept from the document before')
        # its own address may change, and is then told
        v.load('http://evil.test/'); v.run("history.pushState(0, '', '/pushed'); webkit.messageHandlers.login.postMessage(1); 1")
        same(e.expect('MESSAGE')[4:6], ['http://evil.test/pushed', 'http://evil.test'])
        v.run("webkit.messageHandlers.login.postMessage(2); 1", world='mine'); same(e.expect('MESSAGE')[4:6], ['http://evil.test/pushed', 'http://evil.test'])
        v.run("f.removeAttribute('src'); f.srcdoc = '<script>webkit.messageHandlers.login.postMessage(3)</' + 'script>'; 1"); same(e.expect('MESSAGE')[4:6], ['about:srcdoc', 'http://evil.test'])
        # getters that take the frame away while a message is read, and while the handlers are put in
        for _ in range(5):
            v.load('http://evil.test/')
            v.run("h = f.contentWindow.webkit.messageHandlers.login; h.postMessage({get x() { f.remove(); for (let i = 0; i < 60; i++) new ArrayBuffer(3e7); return 1 }, y: 2}); 1")
            m = e.expect('MESSAGE'); same(m[4:7], ['http://evil.test/inner', 'http://evil.test', {'x': 1, 'y': 2}], 'the frame is gone')
            v.load('http://evil.test/')
            v.run("Object.defineProperty(f.contentWindow, 'webkit', {get() { window.got = 1; f.remove(); for (let i = 0; i < 60; i++) new ArrayBuffer(3e7); return {} }}); 1")
            e.send('HANDLERS', ['login', '', '', 'login', 'mine', '', 'login', 'third', ''], view=v.id); same(v.run('document.title'), 't')
        same([m for m in e.log if m.op == 'ENDED'], [], 'the page lives')
        # a frame that is gone, but not all of it
        v.load('http://evil.test/'); inner = next(n.frame for n in v.nodes() if '/inner' in n.name)
        v.run('kept = [f, f.contentWindow, f.contentDocument]; f.remove(); 1'); raises(lambda: v.run('1', frame=inner), 'RESULT_GONE')
        # clicks: what is told of the frames is either true or ASSUMED, and nothing gets into the main frame that was not asked as that
        def attack(what, script, tap=False):
            v.load('http://evil.test/'); v.until("frames.length && f.contentDocument.title == 't'")
            inner = next(n.frame for n in v.nodes() if '/inner' in n.name)
            v.run(script, frame=inner); e.policies.clear()
            if tap: v.fence(); v.tap_text('Tap me')
            end = time.monotonic() + e.time
            while not any(m[0] == C['POLICY_RESPONSE'] and '?b' in m[4] and m[2] & C['POLICY_TARGET_MAIN'] for m in e.policies):
                if time.monotonic() > end: raise Failed(f'{what}: the page did not come: {e.policies}')
                v.run('1')
            asked = [m for m in e.policies if '?b' in m[4] and m[0] == C['POLICY_NAVIGATION']]
            lies = [m[2] for m in asked if not m[2] & C['POLICY_TARGET_MAIN'] and not m[2] & C['POLICY_ASSUMED'] and m[2] & C['POLICY_TARGET']]
            same([lies, any(m[2] & C['POLICY_TARGET_MAIN'] for m in asked)], [[], True], what)
            v.finished()
        link = "{let a = document.createElement('a'); a.id = 'a'; a.href = '/top?b'; a.textContent = 'Tap me'; document.body.prepend(a)}"
        away = "{let d = document.createElement('a'); d.href = '/top?b'; d.target = '_top'; d.click()}"
        attack('a click event', link + "a.onclick = e => e.preventDefault(); top.location.href = '/top?b'; a.dispatchEvent(new Event('click', {cancelable: true})); 1")
        attack('a click event first', link + "a.onclick = e => e.preventDefault(); a.click(); top.location.href = '/top?b'; 1")
        attack('a location in a tap', link + "a.onclick = e => { e.preventDefault(); top.location.href = '/top?b' }; 1", tap=True)
        attack('a link that is nowhere, in a tap', link + 'a.onclick = e => { e.preventDefault(); ' + away + ' }; 1', tap=True)
        attack('a target that changes in a tap', link + "a.onclick = e => { a.target = '_top' }; 1", tap=True)
        attack('a form that is not sent', "{let g = document.createElement('form'); g.action = '/top?b'; document.body.append(g); new FormData(g)}" + away + '1')
        # the user's own tap is sure
        v.load('http://evil.test/'); v.until("frames.length && f.contentDocument.title == 't'"); v.run(link + '1'); v.fence(); e.policies.clear(); v.tap_text('Tap me')
        end = time.monotonic() + e.time
        while not e.policies and time.monotonic() < end: v.run('1')
        same(e.policies[0][2], C['POLICY_GESTURE'] | C['POLICY_SOURCE'] | C['POLICY_TARGET'] | C['POLICY_TARGET_MAIN'], 'a tap')
        # what the runner refused for the main frame does not come in as another's
        e.allow = lambda m: 0 if m[2] & C['POLICY_TARGET_MAIN'] and '?b' in m[4] else 1
        v.finished(); e.allow = lambda m: 1; v.load('http://evil.test/'); v.until("frames.length && f.contentDocument.title == 't'")
        e.allow = lambda m: 0 if m[2] & C['POLICY_TARGET_MAIN'] and '?b' in m[4] else 1
        v.run(link + "a.onclick = e => e.preventDefault(); top.location.href = '/top?b'; a.click(); 1", frame=next(n.frame for n in v.nodes() if '/inner' in n.name))
        time.sleep(1); same(v.run('location.pathname'), '/')


def proxy():
    """the helper's own proxy: not for itself, not for other users, and what a gap tells of an address"""
    with Engine() as e:
        with open(f"/proc/{named(e.process.pid, 'apksim-web-helper')[0]}/environ") as f: port = int(f.read().split('APXWEB_PORT=')[1].split('\0')[0])
        e.answer = lambda m: Answer('<title>t</title>')
        v = e.open()
        for page, socket_, told in (('https://chat.test/', 'wss://chat.test/socket?access_token=SECRET', 'https://chat.test/socket'), ('http://chat.test/', 'ws://me:SECRET@chat.test:81/plain?t=SECRET', 'ws://chat.test:81/plain')):
            v.load(page); v.run(f"new WebSocket('{socket_}'); 1"); same(e.expect('GAP')[0], 'WebSocket: ' + told)
        for address in (f'http://127.0.0.1:{port}/', f'http://localhost:{port}/x', f'https://names.test:{port}/'):
            e.requests.clear(); e.send('LOAD', 'GET', address, [], b'', 0, view=v.id); e.expect('LOAD_STATE', lambda m: m[0] == C['LOAD_FINISHED'])
            same([m[2] for m in e.requests], [], address)
        if e.ready[2] & C['SANDBOX_NETWORK']: return          # nobody else gets there
        code = "import socket, sys; s = socket.create_connection(('127.0.0.1', int(sys.argv[1]))); s.sendall(b'GET http://inside.test/ HTTP/1.1\\r\\nHost: inside.test\\r\\n\\r\\n'); s.settimeout(1); print(s.recv(12))"
        def ask(**who):
            e.requests.clear()
            p = subprocess.Popen([sys.executable, '-c', code, str(port)], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, **who)
            end = time.monotonic() + 2
            try:
                while p.poll() is None: e.pump(end)
            except TimeoutError: pass
            p.wait(); return [m[2] for m in e.requests], p.stdout.read().strip()
        if not os.getuid(): same(ask(user=65534, group=65534), ([], "b'HTTP/1.1 403'"), 'another user of the machine')


def floods():
    """one page that says too much, or too much at once: only it has the harm"""
    with Engine() as e:
        good, v = e.open().load('app://localhost/'), e.open()
        e.send('HANDLERS', ['login', '', ''], view=v.id)
        v.load('app://localhost/second.html')
        e.send('EVAL', '', 0, "const x = 'x'.repeat(8e6 - 1); for (let i = 0; i < 80; i++) webkit.messageHandlers.login.postMessage(x); 1", '', UNDEFINED, view=v.id, id=99)
        end, gap, got = time.monotonic() + 60, None, 0
        while not any(m.op == 'ENDED' and m.view == v.id for m in e.log):
            m = e.pump(end)
            if m is None: raise Failed(f'the helper ended: status {e.process.wait(5)}')
            if m.op == 'MESSAGE': got += 1; time.sleep(0.1)
            if m.op == 'GAP': gap = m
        same([gap and gap.view, 'too much' in gap[0], got < 40], [v.id, True, True], f'{got} messages')
        same(good.run('document.title'), 'Test site')
        v.load('app://localhost/second.html'); v.run("webkit.messageHandlers.login.postMessage('again'); 1"); same(e.expect('MESSAGE', lambda m: m[6] == 'again').view, v.id, 'and its view goes on')
        # one text of 17 MB: a dialog is shown with less of it, and what cannot be asked is refused
        v.run("setTimeout(() => { window.answer = prompt('x'.repeat(17e6), 'é'.repeat(9e6)) }, 0); 1")
        d = e.expect('DIALOG', wait=20); same([len(d[1]), set(d[2]) <= {'é', '…'}, len(d[1]) < 100000 and len(d[2]) < 100000], [len(d[1]), True, True], 'the text of a dialog'); e.send('DIALOG_ANSWER', 1, 'yes', id=d.id)
        v.until("window.answer == 'yes'", wait=20)
        v.run("document.title = 'x'.repeat(17e6); 1"); v.until('document.title.length > 1e7', wait=20)
        same(len(v.e.ask('HISTORY', view=v.id, answer='HISTORY_IS')[1]) > 0, True)
        v.run("location.href = '/second.html?' + 'x'.repeat(17e6); 1")
        same('too long' in e.expect('GAP', lambda m: m.view == v.id, wait=30)[0], True)
        v.run("fetch('/' + 'x'.repeat(17e6)).catch(() => window.failed = 1); 1"); v.until('window.failed', wait=30)
        same(good.run('document.title'), 'Test site')


def navigation():
    """which frame every kind of navigation belongs to"""
    MAIN, NONE = 'main', 'none'
    with Engine() as e:
        e.answer = lambda m: Answer('<title>t</title><script>onmessage=e=>eval(e.data)</script>' + urllib.parse.urlsplit(m[2]).query) if 'n.html' in m[2] else files(m)
        v = e.open().load('app://localhost/frames.html')
        ids = {}
        for m in e.policies:
            if m[0] == C['POLICY_NAVIGATION']: ids[m[4].split('?')[-1]] = m
        same(ids['app://localhost/frames.html'][2] & (C['POLICY_TARGET'] | C['POLICY_TARGET_MAIN']), C['POLICY_TARGET'] | C['POLICY_TARGET_MAIN'], 'the first load')
        frame = {}
        v.until("frames.length == 2 && document.readyState == 'complete'")
        for n in v.nodes():
            if 'Inner' in n.name: frame[n.name.split('?')[-1]] = n.frame
        frame[MAIN] = next(n.frame for n in v.nodes() if n.name == 'Main text')
        same(len(set(frame.values())), 3, 'frames')
        names = {i: n for n, i in frame.items()}
        in_same, in_other = (lambda s: v.run(f"{f}.contentWindow.postMessage({s!r}, '*')".format()) for f in ('same', 'other'))
        def go(script, address, source, target, where='', kind='NAVIGATION', assumed=None):
            e.policies.clear()
            v.run(script, frame=frame[where] if where else 0)
            end = time.monotonic() + e.time
            while True:
                hit = [m for m in e.policies if m[4].endswith(address) and m[0] == C['POLICY_' + kind]]
                if hit: break
                if time.monotonic() > end: raise Failed(f'no question about {address}: {e.policies}')
                v.run('1')
            m = hit[0]
            got_source = names.get(m[5], m[5]) if m[2] & C['POLICY_SOURCE'] else NONE
            got_target = (MAIN if m[2] & C['POLICY_TARGET_MAIN'] else names.get(m[7], 'a new one')) if m[2] & C['POLICY_TARGET'] else NONE
            if assumed is not None and bool(m[2] & C['POLICY_ASSUMED']) != assumed: wrong.append(f'{address}: assumed {not assumed}')
            if (got_source, got_target) != (source, target): wrong.append(f'{address}: from {got_source} to {got_target}, but it is from {source} to {target}')
        wrong = []
        settle = lambda search: v.until(f"same.contentWindow.location.search=='{search}' && same.contentDocument.readyState=='complete'")
        blank = lambda q, more='': f"{{let a=document.createElement('a');a.href='/inner.html?{q}';{more}document.body.append(a);a.click()}}"
        go("location.href='/inner.html?script'", '?script', 'same', 'same', 'same'); settle('?script')
        go("document.getElementById('same').src='/inner.html?src'", '?src', MAIN, 'same', assumed=True); settle('?src')
        go("location.replace('/inner.html?replace')", '?replace', 'other', 'other', 'other')
        go(blank('link'), '?link', 'same', 'same', 'same')
        go(blank('into', "a.target='named';"), '?into', MAIN, 'other')
        go(blank('parent', "a.target='_parent';").replace('/inner', '/n'), '?parent', 'same', MAIN, 'same')
        v.finished(); v.load('app://localhost/frames.html')
        def again():
            v.load('app://localhost/frames.html'); v.until("frames.length == 2 && document.readyState == 'complete'")
            for n in v.nodes():
                if 'Inner' in n.name: frame[n.name.split('?')[-1]] = n.frame
                if n.name == 'Main text': frame[MAIN] = n.frame
            names.clear(); names.update({i: n for n, i in frame.items()})
        again()
        go("{let f=document.createElement('form');f.action='/inner.html?form';f.innerHTML='<input name=x value=1>';document.body.append(f);f.submit()}", '?x=1', 'other', 'other', 'other')
        go("{let f=document.createElement('form');f.method='post';f.action='/inner.html?post';f.innerHTML='<input name=action value=1>';document.body.append(f);f.requestSubmit()}", '?post', 'same', 'same', 'same')
        go("{let i=document.createElement('iframe');i.src='/inner.html?new';document.body.append(i)}", '?new', MAIN, 'a new one')
        go("{let i=document.createElement('iframe');i.src='/inner.html?nested';document.body.append(i)}", '?nested', 'other', 'a new one', 'other')
        go("{let d=document.createElement('div');document.body.append(d);d.attachShadow({mode:'open'}).innerHTML='<iframe src=\"/inner.html?open\"></iframe>'}", '?open', MAIN, NONE)
        go("document.head.insertAdjacentHTML('beforeend','<meta http-equiv=refresh content=\"0;url=/inner.html?meta\">')", '?meta', 'same', 'same', 'same')
        e.policies.clear(); v.tap_text('Another window'); v.until('window.tapped')
        m = next(m for m in e.policies if m[0] == C['POLICY_WINDOW'])
        same([m[4], names.get(m[5]), m[2] & (C['POLICY_GESTURE'] | C['POLICY_TARGET'])], ['app://localhost/second.html?window', MAIN, C['POLICY_GESTURE']], 'a new window')
        again()
        # who set another frame's location cannot be seen; then it must not be told as sure
        e.policies.clear(); v.run("top.location='/n.html?top'", frame=frame['same']); v.until("location.search=='?top'")
        m = next(m for m in e.policies if m[4].endswith('?top'))
        same(m[2] & (C['POLICY_ASSUMED'] | C['POLICY_TARGET_MAIN']), C['POLICY_ASSUMED'] | C['POLICY_TARGET_MAIN'], 'a frame that moves the page')
        go(blank('mainlink').replace('/inner', '/n'), '?mainlink', MAIN, MAIN); v.until("location.search=='?mainlink'")
        go("location.href='/n.html?mainscript'", '?mainscript', MAIN, MAIN, assumed=False); v.until("location.search=='?mainscript'")
        go("{let f=document.createElement('form');f.method='post';f.action='/n.html?mainpost';document.body.append(f);f.submit()}", '?mainpost', MAIN, MAIN); v.until("location.search=='?mainpost'")
        if wrong: raise Failed('\n    '.join(wrong))
        # and what is refused does not happen
        e.allow = lambda m: 0 if 'away' in m[4] else 1
        v.run("location.href='https://away.test/'")
        end = time.monotonic() + e.time
        while not any(m[4] == 'https://away.test/' for m in e.policies) and time.monotonic() < end: v.run('1')
        time.sleep(0.2)
        same([v.run('location.search'), [m[2] for m in e.requests if 'away' in m[2]]], ['?mainpost', []])
        e.allow = lambda m: 0 if m[0] == C['POLICY_RESPONSE'] else 1
        v.run("location.href='/second.html'")
        f = e.expect('FAILED'); same([f[0], f[1]], ['app://localhost/second.html', 102], 'a refused answer')


def typing():
    """touch, typing and keys; a login by http with a redirect and a cookie, from a server that sees them"""
    seen = []
    class Site(http.server.BaseHTTPRequestHandler):
        def log_message(self, *a): pass
        def do_GET(self):
            if self.path == '/home': body = f'<title>Home</title><h1>Welcome {self.headers["Cookie"]}</h1>'.encode()
            else:
                with open(os.path.join(wire.HERE, 'site', self.path.strip('/') or 'index.html'), 'rb') as f: body = f.read()
            self.send_response(200); self.send_header('Content-Type', 'text/javascript' if self.path.endswith('js') else 'text/html; charset=utf-8'); self.send_header('Content-Length', str(len(body))); self.end_headers(); self.wfile.write(body)
        def do_POST(self):
            seen.append((self.path, self.rfile.read(int(self.headers['Content-Length'])).decode(), self.headers['Content-Type']))
            self.send_response(302); self.send_header('Location', '/home'); self.send_header('Set-Cookie', 'session=abc; HttpOnly; Path=/'); self.send_header('Content-Length', '0'); self.end_headers()
    server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Site)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    with Engine() as e:
        e.answer = network
        v = e.open().load(f'http://localhost:{server.server_port}/')
        v.tap_text('Name')
        m = e.expect('EDITING', lambda m: m[0])
        same(m[1], 5, 'the purpose: email')
        e.send('TEXT', 'ännä@example.com', view=v.id)
        v.until("user.value == 'ännä@example.com'")
        v.run('user.select()'); e.send('TEXT', 'anna@example.com', view=v.id)
        e.send('KEY', 1, 0xFF08, 0, view=v.id); e.send('KEY', 0, 0xFF08, 0, view=v.id)
        v.until("user.value == 'anna@example.co'")
        v.tap_text('Password')
        e.expect('EDITING', lambda m: m[0] and m[1] == 6)
        for k in 'pW1': e.send('KEY', 1, ord(k), 2 if k == 'W' else 0, view=v.id); e.send('KEY', 0, ord(k), 0, view=v.id)
        v.until("secret.value == 'pW1'")
        n = v.node('Password', 'textbox')
        same([n.value, n.flags], ['•••', C['NODE_PRESSABLE'] | C['NODE_EDITABLE'] | C['NODE_FOCUSED'] | C['NODE_SECURE']])
        v.tap_text('Keep me signed in', 'checkbox')
        v.until("out.textContent == 'kept'")
        same(v.node('Keep me signed in', 'checkbox').flags & C['NODE_CHECKED'], C['NODE_CHECKED'])
        same(e.ask('TEXT', 'x', view=v.id, answer='ERROR')[1], 'nothing that takes text has the focus')
        v.tap_text('Sign in now')
        v.finished()
        same(seen, [('/login', 'user=anna%40example.co&secret=pW1', 'application/x-www-form-urlencoded')])
        v.node('Welcome session=abc', 'heading')
        jar = e.ask('COOKIES')[1]
        same([(c['name'], c['value'], c['domain'], c['httpOnly'], c['secure']) for c in jar], [('session', 'abc', 'localhost', True, False)])
        end = time.monotonic() + 1          # the title of the newest page may follow the load by some milliseconds: protocol.h
        while True:
            h = e.ask('HISTORY', view=v.id, answer='HISTORY_IS')
            if h[1][-1] or time.monotonic() > end: break
        same([h[0], h[1][2::3]], [1, ['Test site', 'Home']])
        same([len(h[1]), h[1][0] == h[1][1], h[1][3].endswith('/login'), h[1][4].endswith('/home')], [6, True, True, True], 'the first address of each, and the one after redirections')
        e.send('GO', 0xFFFFFFFF, view=v.id)
        v.until("document.title == 'Test site'")
        same(e.ask('GO', 5, view=v.id, answer='ERROR')[1], 'there is no such page in the list')
    server.shutdown()


def requests():
    """https, POST of the runner, text with a base address, errors, redirects, long answers and the window, stopping"""
    with Engine() as e:
        big = os.urandom(5 << 20)
        moved = []
        def answer(m):
            u = m[2]
            if 'missing' in u: return Answer(error=(-1003, 'A server with the specified hostname could not be found.'))
            if 'echo' in u: return Answer(f'<meta charset=utf-8><title>{m[1]}</title><pre id=p>{m[4].decode()}|{dict(m[3]).get("X-Mine")}|{LOAD in dict(m[3])}</pre>')
            if 'from307' in u: return Answer(status=307, headers=[('Location', '/echo')])
            if 'from302' in u: return Answer(status=302, headers=[('Location', 'https://other.test/echo')])
            if 'big' in u: return Answer(big, 'application/octet-stream', length=(1 << 64) - 1 if 'chunked' in u else None)
            if 'short' in u: return Answer(b'abc', length=10)
            if 'never' in u: moved.append(m.id); return None
            if 'slow' in u: moved.append(m.id); return Answer(b'abc', 'text/plain', length=(1 << 64) - 1, hold=True)
            return files(m)
        LOAD = 'X-Apksim-Load'
        e.answer = answer
        v = e.open().load('https://site.test/')
        same(v.run('[location.href, isSecureContext, document.title]'), ['https://site.test/', True, 'Test site'])
        same([(m[0], m[1], m[2], m[5]) for m in e.requests][0], ('https', 'GET', 'https://site.test/', 0))
        same('host' in {k.lower() for m in e.requests for k, _ in m[3]}, False)
        v.load('https://site.test:8443/echo', 'POST', [('X-Mine', 'y')], 'a=ü'.encode())
        same(v.run('[document.title, p.textContent, location.host]'), ['POST', 'a=ü|y|False', 'site.test:8443'])
        v.load('app://localhost/echo', 'PUT', [], b'z'); same(v.run('[document.title, p.textContent]'), ['PUT', 'z|None|False'])
        v.load('http://site.test/from307', 'POST', [], b'kept'); same(v.run('[document.title, p.textContent.split("|")[0]]'), ['POST', 'kept'])
        v.load('http://site.test/from302', 'POST', [], b'gone'); same(v.run('[document.title, p.textContent.split("|")[0], location.href]'), ['GET', '', 'https://other.test/echo'])
        e.send('LOAD_DATA', '<title>Mine</title><img src="pic.png"><p>ü'.encode(), 'text/html', 'utf-8', 'https://base.test/a/b.html', view=v.id); v.finished()
        same(v.run('[document.title, location.href, origin, document.querySelector("p").textContent]'), ['Mine', 'https://base.test/a/b.html', 'https://base.test', 'ü'])
        e.expect  # the picture of that page is asked for relative to the base
        same(any(m[2] == 'https://base.test/a/pic.png' for m in e.requests), True)
        # what does not fit a message: contents in pieces, a body that stays with the runner (307 keeps it, 302 drops it), a body of the page's
        e.send('PIECE', b'<title>Long</title><!--' + b'-' * (8 << 20), view=v.id); e.send('PIECE', b'+' * (10 << 20), view=v.id)
        e.send('LOAD_DATA', '--><p>ü'.encode(), 'text/html', 'utf-8', 'https://base.test/', view=v.id); v.finished()
        same(v.run('[document.title, document.querySelector("p").textContent, document.childNodes.length + document.head.childNodes.length > 0]'), ['Long', 'ü', True])
        for address, kept in (('https://site.test/echo', [7]), ('app://localhost/echo', [7]), ('http://site.test/from307', [7, 7]), ('http://site.test/from302', [7, 0])):
            e.requests.clear(); v.load(address, 'POST', [], b'', kept=7); same([m[6] for m in e.requests], kept, address)
        lots = 'const b = new Uint8Array(20 << 20); b[0] = 1; b[b.length - 1] = 2; return fetch("/first", {method: "POST", body: b}).then(r => r.status)'
        for address in ('https://site.test/', 'app://localhost/'):
            v.load(address); same(v.run(lots, args={}), 404)
            b = e.requests[-1][4]; same([len(b), b[0], b[-1], sum(b)], [20 << 20, 1, 2, 3], address)
        same(v.run(lots.replace('20 <<', '49 <<').replace('r.status)', 'r.status, x => x.name)'), args={}), 'TypeError')
        same('48 MB' in e.expect('GAP')[0], True)
        for scheme in ('http://missing.test/', 'https://missing.test/', 'app://missing/'):
            n = len(e.requests)
            v.load(scheme, done=False)
            f = e.expect('FAILED'); v.finished()
            same([f[0], f[1], f[2]], [scheme, -1003, 'A server with the specified hostname could not be found.'])
            v.run('1'); same(len(e.requests) - n, 1, 'asked once')
        v.load('https://site.test/second.html')
        same(v.run("return fetch('/missing').then(() => 'fine', e => e.name)", args={}), 'TypeError')
        total = "const b = await (await fetch(u)).arrayBuffer(); const d = new Uint8Array(await crypto.subtle.digest('SHA-256', b)); return [b.byteLength, Array.from(d, x => x.toString(16).padStart(2, '0')).join('')]"
        import hashlib
        whole = [len(big), hashlib.sha256(big).hexdigest()]
        for u in ('https://site.test/big', 'https://site.test/big?chunked'): same(v.run(total, args={'u': u}), whole, u)
        same(v.run("return fetch('/short').then(r => r.text()).then(() => 'fine', e => e.name)", args={}), 'TypeError')
        for u, late in (('/never', False), ('/slow', True)):
            v.run("window.stop = new AbortController; window.r = fetch(u, {signal: stop.signal}).then(async a => { window.began = 1; return a.text() }).catch(e => e.name); return 1", args={'u': u})
            if late: v.until('window.began')
            else: end = time.monotonic() + 10; [v.run('1') for _ in iter(lambda: not moved and time.monotonic() < end, False)]
            v.run('stop.abort()')
            e.expect('REQUEST_STOP', id=moved.pop())
            same(v.run('return r', args={}), 'AbortError')
        v.load('app://localhost/')
        ranges = []
        e.answer = lambda m: ranges.append(dict(m[3]).get('Range')) or Answer(b'bcd', 'video/mp4', 206, [('Content-Range', 'bytes 1-3/9')]) if 'film' in m[2] else answer(m)
        same(v.run("const r = await fetch('/film', {headers: {Range: 'bytes=1-3'}}); return [r.status, r.headers.get('Content-Range'), await r.text()]", args={}), [206, 'bytes 1-3/9', 'bcd'])
        same(ranges, ['bytes=1-3'], 'a part of a file')
        for u in ('/big', '/big?chunked'): same(v.run(total, args={'u': u}), whole, 'app:' + u)
        v.run("window.stop = new AbortController; fetch('/slow', {signal: stop.signal}).then(async a => { window.began = 1; return a.text() }).catch(e => 1); 1"); v.until('window.began'); v.run('stop.abort()')
        e.expect('REQUEST_STOP', id=moved.pop())
        v.run("try { window.w = new WebSocket('ws://site.test/chat') } catch (e) {} 1")
        same('WebSocket' in e.expect('GAP')[0], True)
        v.load('app://localhost/never', done=False); end = time.monotonic() + 10
        while not moved and time.monotonic() < end: e.pump(end)
        e.send('STOP', view=v.id)
        same(e.expect('FAILED')[1], -999)


def pictures():
    """what is drawn: a fence that is never early, only what changed, nothing at rest, a new size, a runner that holds its pictures"""
    with Engine() as e:
        v = e.open().load('app://localhost/scroll.html')
        v.fence()
        time.sleep(0.3); v.run('1')
        n = v.frames
        time.sleep(3); v.run('1'); same(v.frames, n, 'pictures at rest')
        v.run("document.body.insertAdjacentHTML('beforeend', '<div id=d style=\"position:fixed;left:10px;top:20px;width:30px;height:40px\"></div>'); 1")
        late = 0
        for i in range(60):
            c = (i * 37 % 256, i * 91 % 256, i * 13 % 256)
            v.run(f"d.style.background='rgb({c[0]},{c[1]},{c[2]})'")
            s = v.fence()
            if v.pixel(40, 80) != c: late += 1
            same(s, v.last[8], 'the sequence')
        same(late, 0, 'pictures too old after a fence')
        same([v.last[i] for i in (4, 5, 6, 7)], [20, 40, 60, 80], 'what changed')
        v.size(844, 390, 3)
        v.fence()
        same([(v.last[2], v.last[3]), v.run('[innerWidth, innerHeight, devicePixelRatio]')], [(2532, 1170), [844, 390, 3]])
        e.send('ZOOM', 2.0, view=v.id)
        same(v.run('Math.round(innerWidth)'), 422, 'page zoom')
        e.send('ZOOM', 1.0, view=v.id)
        same(v.run('Math.round(innerWidth)'), 844, 'page zoom reset')
        same(v.pixel(45, 90), c)
        v.run("d.animate([{left: '10px'}, {left: '99px'}], {duration: 700, iterations: Infinity}); 1")
        t = time.monotonic(); v.fence(); same(time.monotonic() - t < 1, True, 'a fence while something moves without an end')
        v.run('d.getAnimations()[0].cancel()'); v.fence()
        v.hold = True; v.frames = 0
        for i in range(6): v.run(f"d.style.background='rgb({i},0,0)'"); time.sleep(0.05)
        time.sleep(0.3); v.run('1')
        if v.frames > 2: raise Failed(f'{v.frames} pictures in the memory of two')
        v.hold = False
        e.send('FRAME_DONE', 1 - v.last[0], v.last[1], view=v.id); time.sleep(0.2); v.run('1'); v.fence()
        same(v.pixel(45, 90), (5, 0, 0), 'the newest')
        # an answer about a picture of the size before frees none of this one
        v.hold = True; before = v.last; v.size(390, 844, 2); v.frames = 0; v.fence(); shown = v.last
        same([before[1] + 1, v.frames > 0], [shown[1], True])
        for i in range(6): e.send('FRAME_DONE', i % 2, before[1], view=v.id); v.run(f"d.style.background='rgb(0,{i},0)'"); time.sleep(0.05)
        time.sleep(0.3); v.run('1')
        if v.frames > 2: raise Failed(f'{v.frames} pictures in the memory of two, after a new size')
        v.hold = False; e.send('FRAME_DONE', 1 - v.last[0], v.last[1], view=v.id); v.fence()
        slow = e.open().load('app://localhost/slow.html')
        for i in range(4): slow.run(f"draw('rgb({i},{99 - i},7)')"); slow.fence(); same(slow.pixel(40, 40), (i, 99 - i, 7), 'a page that is slow to paint, beside one thing that moves')
        e.send('CLOSE', view=slow.id)
        two = e.open(200, 100, 1); two.load('data:text/html,<body style="background:lime">'); two.fence()
        same([two.pixel(5, 5), v.run('innerWidth')], [(0, 255, 0), 390])
        e.send('CLOSE', view=two.id); same(e.ask('NODES', view=two.id, answer='ERROR')[1], 'no such view')


def scrolling():
    """scrolling by an exact distance, inner things first; touches that the page takes and those it leaves"""
    with Engine() as e:
        v = e.open().load('app://localhost/scroll.html')
        scroll = lambda *a: e.ask('SCROLL', *a, view=v.id)[1]
        same(scroll(100, 100, 0, 77.0), [0, 0, 0, 77]); same(scroll(100, 100, 0, -100.0), [0, -23, 0, 0])
        same(scroll(100, 550, 0, 790.0), [0, 0, 0, 0]); same(v.run("document.getElementById('in').scrollTop"), 790)
        same(scroll(100, 550, 0, 100.0), [0, 0, 0, 90])
        v.run('scrollTo(0,0)')
        def drag():
            for i in range(12): e.send('TOUCH', 0 if not i else 2 if i == 11 else 1, 0, 200.0, 400.0 - 20 * min(i, 10), 1000 + 16 * i, view=v.id)
            v.until('n.touchend || n.touchcancel')
            got = v.run('n'); v.run('n = {}'); left = [m for m in e.inbox if m.op == 'TOUCH_UNUSED']; e.inbox.clear()
            return got, [m[0] for m in left]
        got, left = drag()
        same([got['touchstart'], got['touchmove'] > 0, got['touchend'], left, v.run('scrollY')], [1, True, 1, [0] + [1] * 10 + [2], 0])      # moves are joined, one per picture
        v.run("prevent = 'touchmove'"); got, left = drag(); same([got['touchmove'] > 0, 1 in left], [True, False])
        v.run("prevent = 'touchstart'"); got, left = drag(); same(0 in left, False, 'the touch-down was the page\'s')
        v.load('app://localhost/frames.html'); v.until("frames.length == 2 && document.readyState == 'complete'")
        n = v.node('Inner button?other')
        same(scroll(n.x + 5, n.y + 30, 0, 50.0)[1], 0); same(v.run("scrollY", frame=n.frame), 50)
        n = v.node('Inner button?same'); v.tap(n); v.until('frames[0].b.textContent == "pressed?same"'); v.node('pressed?same')


def keeping():
    """cookies by the runner, storage that stays after a restart, and none without a folder"""
    folder = tempfile.mkdtemp()
    try:
        for storage, first in ((folder, True), (folder, False), (None, True)):
            with Engine(*(['--storage', storage] if storage else [])) as e:
                v = e.open()
                if first:
                    same(e.ask('COOKIE_SET', 'a', 'b', 'site.test', '/', time.time() + 9999, C['COOKIE_SECURE'] | C['COOKIE_STRICT'])[0], 0)
                    e.expect('COOKIES_CHANGED')
                v.load('https://site.test/second.html')
                same(dict(next(m for m in e.requests if m[2].endswith('second.html'))[3]).get('Cookie'), 'a=b')
                same(v.run("const was = localStorage.getItem('k'); localStorage.setItem('k', 'v'); was"), None if first else 'v')
                if storage: time.sleep(1.5); v.run('1')         # the engine writes it when it likes
                if not first:
                    c, = e.ask('COOKIES')[1]
                    same([c['sameSite'], c['secure'], c['domain']], ['strict', True, 'site.test'])
                    same(e.ask('COOKIE_DELETE', 'a', 'site.test', '/')[0], 0); same(e.ask('COOKIES')[1], [])
                same(e.quit(), 0)
    finally: shutil.rmtree(folder)


def first():
    """questions before any page, while the network process starts, its threads in the worst order (order.c)"""
    d = os.path.realpath(tempfile.mkdtemp())
    try:
        # the plugin with another paths.so, by links; what is executed has to be there itself
        real, plugin, storage = os.path.realpath(PLUGIN), d + '/web', d + '/storage'
        os.makedirs(plugin + '/engine/lib'); os.mkdir(storage); shutil.copytree(real + '/bin', plugin + '/bin')
        for n in os.listdir(real + '/engine'):
            if n not in ('lib', 'paths.so'): os.symlink(f'{real}/engine/{n}', f'{plugin}/engine/{n}')
        for n in os.listdir(real + '/engine/lib'): (shutil.copy if n.startswith('ld-linux') else os.symlink)(f'{real}/engine/lib/{n}', f'{plugin}/engine/lib/{n}')
        with open(d + '/engine-paths.h', 'w') as f: f.write(f'#define ENGINE_PROCESSES "/usr/lib/{os.uname().machine}-linux-gnu/wpe-webkit-2.0"\n')
        subprocess.run([os.environ.get('CLANG', 'clang-18'), '-std=gnu11', '-O1', '-Wall', '-Wextra', '-Werror', '-shared', '-fPIC', '-I' + d, '-o', plugin + '/engine/paths.so', os.path.join(wire.HERE, 'order.c')], check=True)
        with Engine('--storage', storage, '--read', real, program=plugin + '/bin/start') as e:
            asked = [('COOKIE_SET', 'a', 'b', 'site.test', '/', time.time() + 9999, 0), ('COOKIES',), ('SITES', C['DATA_LOCAL']), ('SITES_CLEAR', C['DATA_LOCAL'], 0.0, []), ('COOKIE_DELETE', 'a', 'site.test', '/')]
            for i, q in enumerate(asked): e.send(*q, id=i + 1)
            for i, q in enumerate(asked): same(e.expect('RESULT', id=i + 1)[0], 0, q[0])
            with open(storage + '/order') as f: same(f.read(), 'alone disabled: disabled:', 'who registers types while the network process starts, and its D-Bus addresses')
    finally: shutil.rmtree(d)


def dialogs():
    """alert, confirm and prompt wait for the runner; what is not there is told"""
    with Engine() as e:
        v = e.open().load('app://localhost/second.html')
        v.run("window.r = []; setTimeout(() => { alert('one'); r.push(confirm('two')); r.push(confirm('no')); r.push(prompt('three', 'given')); r.push(prompt('four')); }, 0); 1")
        for kind, text, default, yes, answer in [(0, 'one', '', 1, ''), (1, 'two', '', 1, ''), (1, 'no', '', 0, ''), (2, 'three', 'given', 1, 'mine'), (2, 'four', '', 0, '')]:
            d = e.expect('DIALOG')
            same([d[0], d[1], d[2]], [kind, text, default])
            same([d[3] > 0, d[4], d[5], d[6]], [True, 1, 'app://localhost/second.html', 'app://localhost'], 'whose dialog it is')
            e.send('DIALOG_ANSWER', yes, answer, id=d.id)
        same(v.run('r'), [True, False, 'mine', None])
        v.run("window.open('second.html'); navigator.geolocation && navigator.geolocation.getCurrentPosition(() => 1, x => window.no = x.code); 1")
        same('Geolocation' in e.expect('GAP', lambda m: 'permission' in m[0])[0], True); v.until('window.no == 1')
        f = e.open().load('app://localhost/frames.html')
        f.run("const i = document.createElement('iframe'); i.srcdoc = '<script>setTimeout(() => alert(1), 0)</' + 'script>'; document.body.append(i); 1")
        d = e.expect('DIALOG')
        same([d[3] > 0, d[4]], [True, 0], 'the dialog of an inner frame'); e.send('DIALOG_ANSWER', 1, '', id=d.id)
        x = e.open()
        e.send('SETTINGS', 0, 'Another/1', 0.0, view=x.id)
        x.load('app://localhost/')
        same(x.run('[typeof log, document.title, navigator.userAgent]'), ['undefined', 'Test site', 'Another/1'])


def replies():
    """handlers that reply, windows, more schemes, whose request it is"""
    with Engine() as e:
        v = e.open()
        e.send('HANDLERS', ['ask', '', 'reply', 'ask', 'mine', 'reply', 'tell', '', ''], view=v.id)
        v.load('app://localhost/')
        for world in ('', 'mine'):
            v.run("window.got = []; for (const q of ['one', 'two', 'bad']) webkit.messageHandlers.ask.postMessage(q).then(a => got.push(a), x => got.push([x instanceof Error, x.message])); 1", world=world)
            asked = [e.expect('MESSAGE') for _ in range(3)]
            same([(m[0], m[1], m[6], m.id > 0) for m in asked], [('ask', world, q, True) for q in ('one', 'two', 'bad')])
            e.send('REPLY', 0, '', {'n': [1, None]}, view=v.id, id=asked[1].id); e.send('REPLY', 1, 'refused', UNDEFINED, view=v.id, id=asked[2].id); e.send('REPLY', 0, '', UNDEFINED, view=v.id, id=asked[0].id)
            while v.run('got.length', world=world) < 3: time.sleep(.02)
            same(v.run('got', world=world), [{'n': [1, None]}, [True, 'refused'], UNDEFINED])
            e.send('REPLY', 0, '', 1, view=v.id, id=asked[0].id)
            same(e.expect('ERROR')[1], 'nobody waits for this reply')
        same(v.run("String(webkit.messageHandlers.tell.postMessage(1))"), 'undefined'); same(e.expect('MESSAGE').id, 0)
        # whose request
        e.answer = lambda m: Answer(b'<title>W</title>' if m[0] != 'more' else b'more', headers=[('Access-Control-Allow-Origin', '*')])
        w = e.open().load('https://a.test/')
        same([m.view for m in e.requests if m[2] == 'https://a.test/'], [w.id])
        w.run("fetch('https://a.test/sub').then(r => r.text()).then(t => window.sub = t); 1"); w.until('window.sub')
        m = next(m for m in e.requests if m[2] == 'https://a.test/sub')
        same([m.view, [k for k, _ in m[3] if 'apksim' in k.lower()]], [w.id, []])
        # a window: the runner opens the view while the question waits
        opened = []
        def allow(m):
            if m[0] != C['POLICY_OPEN']: return 1
            n = e.open(opener=w.id); opened.append(n)
            e.send('DECIDE', 1, n.id, id=m.id)
        e.allow = allow
        e.send('SETTINGS', C['SETTING_SCRIPT'] | C['SETTING_WINDOWS'], '', 0.0, view=w.id)
        w.run("window.other = open('https://a.test/two'); 1")
        until = time.monotonic() + 10
        while not opened: e.pump(until)
        n = opened[0]; n.finished()
        same(n.run('[location.href, !!opener]'), ['https://a.test/two', True]); w.until("other.document.title == 'W'")
        # the page ends its window: the runner hears of it, and it is the runner that closes the view
        w.run('other.close(); 1'); same(e.expect('CLOSED').view, n.id)
        n = e.open()
        # one that is refused, and a link to another window: first whether it may, then the view for it
        seen = []
        e.allow = lambda m: seen.append(m[0]) or (0 if m[0] == C['POLICY_OPEN'] else 1)
        same(w.run("open('https://a.test/three')"), None); same(seen, [C['POLICY_OPEN']])
        seen.clear()
        w.run("const a = document.createElement('a'); a.href = 'https://a.test/four'; a.target = '_blank'; a.rel = 'opener'; document.body.append(a); a.click(); 1")
        until = time.monotonic() + 10
        while len(seen) < 2: e.pump(until)
        same(seen, [C['POLICY_WINDOW'], C['POLICY_OPEN']])
        # its page goes while it waits
        e.allow = lambda m: None if m[0] == C['POLICY_OPEN'] else 1
        x = e.open(); e.send('SETTINGS', C['SETTING_SCRIPT'] | C['SETTING_WINDOWS'], '', 0.0, view=x.id); x.load('https://a.test/')
        e.send('EVAL', '', 0, "open('https://a.test/five')", '', UNDEFINED, view=x.id, id=505); e.expect('POLICY', lambda m: m[0] == C['POLICY_OPEN'])
        same(w.run('1'), 1, 'the others go on'); e.send('CLOSE', view=x.id); same(e.ask('PING', answer='PONG').op, 'PONG')
        e.allow = lambda m: 1
        # a scheme that comes later
        e.send('SCHEMES', ['more', 'app'])
        n.load('more://x/'); same(n.run('document.body.textContent'), 'more')


def folders():
    """file: pages read only the folder that the view may"""
    d = tempfile.mkdtemp()
    try:
        for n, t in {'in/page.html': '<title>P</title><img src="a.svg" onload="A=1" onerror="A=0"><img src="../out/a.svg" onload="B=1" onerror="B=0"><img src="link.svg" onload="L=1" onerror="L=0"><iframe src="../out/f.html"></iframe>',
                     'in/a.svg': '<svg xmlns="http://www.w3.org/2000/svg" width="9" height="9"/>', 'out/a.svg': '<svg xmlns="http://www.w3.org/2000/svg" width="9" height="9"/>', 'out/f.html': 'secret'}.items():
            os.makedirs(os.path.dirname(f'{d}/{n}'), exist_ok=True)
            with open(f'{d}/{n}', 'w') as f: f.write(t)
        os.symlink(f'{d}/out/a.svg', f'{d}/in/link.svg')
        with Engine('--read', d) as e:
            for folder, want in ((f'{d}/in', [1, 0, 0]), (d, [1, 1, 1]), (f'{d}/in/page.html', [0, 0, 0]), (f'{d}/i', None)):
                v = e.open()
                e.send('READS', folder, view=v.id)
                e.send('LOAD', 'GET', f'file://{d}/in/page.html', [], b'', 0, view=v.id)
                e.expect('LOAD_STATE', lambda m: m.view == v.id and m[0] == C['LOAD_FINISHED'])
                if want is None: same(v.run('document.title'), '', 'a page outside its folder'); continue
                v.until('window.L !== undefined'); same(v.run('[A, B, L]'), want, folder)
                seen = [m[4] for m in e.policies if m.view == v.id]
                same(f'file://{d}/out/f.html' in seen, True, 'the runner is asked for an inner page')
    finally: shutil.rmtree(d)


def sites():
    """what sites have kept, and its end"""
    d = tempfile.mkdtemp()
    try:
        with Engine('--storage', d) as e:
            e.answer = lambda m: Answer(b'<title>S</title>', headers=[('Set-Cookie', 'k=v; Max-Age=9999')])
            v = e.open()
            for host in ('one.test', 'two.test'): v.load(f'https://{host}/'); v.run("localStorage.setItem('a', 'b'); 1")
            local = C['DATA_LOCAL']
            def names(kinds): return sorted(n for n, k in e.ask('SITES', kinds)[1])
            until = time.monotonic() + 10
            while names(local) != ['one.test', 'two.test'] and time.monotonic() < until: time.sleep(.1)
            same(names(local), ['one.test', 'two.test'])
            same(e.ask('SITES_CLEAR', local, 0.0, ['one.test'])[0], 0); same(names(local), ['two.test'])
            same(e.ask('SITES_CLEAR', local | C['DATA_COOKIES'], 0.0, [])[0], 0); same(names(local), []); same(e.ask('COOKIES')[1], [])
    finally: shutil.rmtree(d)


def below(pid):
    """all processes under one"""
    out, todo = [], [pid]
    while todo:
        try:
            with open(f'/proc/{todo[0]}/task/{todo[0]}/children') as f: kids = [int(p) for p in f.read().split()]
        except OSError: kids = []
        todo = todo[1:] + kids; out += kids
    return out
def named(pid, name):
    def words(p):
        try:
            with open(f'/proc/{p}/cmdline') as f: return f.read()
        except OSError: return ''
    return [p for p in below(pid) if name in words(p)]


def endings():
    """a page's process that crashes, one that hangs, the helper's own end, the runner's end: each is told from the others"""
    with Engine() as e:
        v = e.open().load('app://localhost/')
        for p in named(e.process.pid, 'WPEWebProcess'): os.kill(p, signal.SIGKILL)
        same(e.expect('ENDED')[0], 0)
        same(e.ask('PING', answer='PONG', wait=5).op, 'PONG')
        v.load('app://localhost/'); same(v.run('document.title'), 'Test site')
        e.send('EVAL', '', 0, "setTimeout(() => { for (;;); }, 0)", '', UNDEFINED, view=v.id, id=77); e.expect('RESULT', id=77); time.sleep(0.3)
        e.send('EVAL', '', 0, '1', '', UNDEFINED, view=v.id, id=78); e.send('KEY', 1, 97, 0, view=v.id)
        same(e.expect('RESPONSIVE')[0], 0)
        same(e.ask('PING', answer='PONG', wait=5).op, 'PONG')
        for p in named(e.process.pid, 'WPEWebProcess'): os.kill(p, signal.SIGKILL)
        e.expect('ENDED'); same(e.expect('RESULT', id=78)[0], C['RESULT_GONE'])
        for p in named(e.process.pid, 'WPENetworkProcess'): os.kill(p, signal.SIGKILL)
        v.load('app://localhost/'); same(v.run('document.title'), 'Test site')
        all_, tmp = below(e.process.pid), [f for f in os.listdir('/tmp') if f.startswith('apksim-web.')]
        same(bool(tmp) and len(all_) >= 3, True, f'{tmp} {all_}')
        os.kill(named(e.process.pid, 'apksim-web-helper')[0], signal.SIGSEGV)
        end = time.monotonic() + 10
        try:
            while e.next(end): pass
        except ConnectionResetError: pass
        same(e.process.wait(10), -signal.SIGSEGV, 'the status tells how')
        gone(all_, tmp)
    for how in ('close', 'term', 'stopped'):
        e = Engine(); e.open().load('app://localhost/')
        all_, tmp = below(e.process.pid), [f for f in os.listdir('/tmp') if f.startswith('apksim-web.')]
        if how == 'stopped': os.kill(named(e.process.pid, 'apksim-web-helper')[0], signal.SIGSTOP)
        if how == 'close': e.socket.close()
        else: e.process.terminate()
        e.process.wait(10); gone(all_, tmp)
    # a runner that is killed while the helper hangs
    code = "import sys; sys.path.insert(0, sys.argv[1]); from engine import *; e = Engine(); e.open().load('app://localhost/'); print(e.process.pid, flush=True); time.sleep(60)"
    p = subprocess.Popen([sys.executable, '-c', code, wire.HERE], stdout=subprocess.PIPE, text=True)
    pid = int(p.stdout.readline())
    all_, tmp = [pid] + below(pid), [f for f in os.listdir('/tmp') if f.startswith('apksim-web.')]
    os.kill(named(pid, 'apksim-web-helper')[0], signal.SIGSTOP)
    p.kill(); p.wait(); gone(all_, tmp)
def gone(pids, folders):
    end = time.monotonic() + 10
    def alive(p):
        try:
            with open(f'/proc/{p}/stat') as f:
                return f.read().rsplit(')', 1)[1].split()[0] != 'Z'
        except (FileNotFoundError, ProcessLookupError):
            return False
    while any(map(alive, pids)) and time.monotonic() < end: time.sleep(0.05)
    same([p for p in pids if alive(p)] + [f for f in folders if os.path.exists('/tmp/' + f)], [], 'left behind')


def filters():
    """content rule lists: CSS hiding and request blocking, and clearing"""
    with Engine() as e:
        rules = json.dumps([
            {'trigger': {'url-filter': '.*'}, 'action': {'type': 'css-display-none', 'selector': '#ad'}},
            {'trigger': {'url-filter': '.*blocked-sub.*'}, 'action': {'type': 'block'}},
        ])
        e.answer = lambda m: Answer('<div id=ad>ad</div><div id=ok>ok</div>') if m[2].endswith('/') else Answer('sub')
        v = e.open()
        r = e.ask('FILTER', 'f1', rules, view=v.id)
        same(r[0], C['RESULT_VALUE'])
        v.load('https://site.test/')
        same(v.run('[getComputedStyle(ad).display, getComputedStyle(ok).display]'), ['none', 'block'])
        same(v.run("return fetch('/blocked-sub').then(() => 'allowed', () => 'blocked')", args={}), 'blocked')
        e.send('FILTERS_CLEAR', view=v.id)
        v.load('https://site.test/')
        same(v.run('getComputedStyle(ad).display'), 'block')
        # Transparent background colour and range check
        e.send('BACKGROUND', 0.0, 0.0, 0.0, 0.0, view=v.id)
        e.send('BACKGROUND', 2.0, 0.0, 0.0, 1.0, view=v.id)
        same(e.expect('ERROR')[1], 'colour out of range')
        same(e.ask('PING', answer='PONG').op, 'PONG')


ALL = [page, values, messages, forging, proxy, floods, replies, folders, sites, navigation, typing, requests, pictures, scrolling, keeping, first, dialogs, filters, endings]
if __name__ == '__main__':
    failed = 0
    for t in [t for t in ALL if not sys.argv[1:] or t.__name__ in sys.argv[1:]]:
        started = time.monotonic()
        try: t(); print(f'ok   {t.__name__} ({time.monotonic() - started:.1f} s): {t.__doc__}', flush=True)
        except Exception as x:
            failed += 1
            print(f'FAIL {t.__name__}: {x.__class__.__name__}: {x}', flush=True)
            if not isinstance(x, (Failed, JavaScript)) or os.environ.get('TRACE'):
                import traceback; traceback.print_exc()
    print(f'{failed} failed' if failed else 'all passed')
    sys.exit(bool(failed))
