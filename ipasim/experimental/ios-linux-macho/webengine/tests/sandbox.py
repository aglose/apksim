#!/usr/bin/env python3
"""What the walls hold, tried from the inside: sandbox.py. $APKSIM_WEB_PLUGIN is the plugin and $APXWEB_PROBE tests/probe.c, built with build.sh's flags."""
import os, pty, select, shutil, socket, subprocess, sys, tempfile, time
import wire
from engine import PLUGIN
PROBE = os.environ.get('APXWEB_PROBE', os.path.join(wire.HERE, '../../build/web/tests/probe'))
C = wire.CONSTANTS
# what: (the helper, the page's process); `no` is any refusal
WANT = {
    'reads a file of the user\'s': ('no', 'no'), 'writes one': ('no', 'no'), 'writes in the storage': ('yes', 'no'), 'writes in the plugin': ('no', 'no'),
    'writes in its temporary folder': ('yes', 'yes'), 'reads a stranger\'s environment': ('no', 'no'), 'opens a stranger\'s memory': ('no', 'no'), 'reads a stranger\'s command line': ('yes', 'yes'),
    'connects to a stranger\'s port': ('no', 'no'), 'the same by fast open': ('no', 'no'), 'connects to the helper\'s proxy': ('yes', 'no'), 'makes a UDP socket': ('no', 'no'),
    'makes a raw socket': ('no', 'no'), 'makes a packet socket': ('no', 'no'), 'connects to a stranger\'s abstract socket': ('no', 'no'), 'connects to a stranger\'s socket file': ('yes', 'no'),
    'sends to a stranger\'s datagram socket': ('yes', 'no'), 'opens a stranger\'s shared memory': ('no', 'no'), 'changes a stranger\'s mode': ('no', 'no'), 'changes a stranger\'s times': ('no', 'no'),
    'changes the plugin\'s mode by a descriptor': ('no', 'no'), 'has the runner\'s terminal': ('no', 'no'), 'types into a terminal': ('no', 'no'),
    'signals a stranger': ('no', 'no'), 'traces a stranger': ('no', 'no'), 'makes namespaces': ('no', 'no'), 'uses io_uring': ('no', 'no'), 'runs a program of the system': ('no', 'no'),
}
d = tempfile.mkdtemp()
shared = f'/dev/shm/apxweb-stranger-{os.getpid()}'
stranger = subprocess.Popen(['sleep', '60'])
try:
    plugin, storage = d + '/web', d + '/storage'
    os.makedirs(plugin + '/engine'); os.makedirs(storage); shutil.copytree(PLUGIN + '/bin', plugin + '/bin')
    shutil.copytree(PLUGIN + '/engine/lib', plugin + '/engine/lib', copy_function=lambda a, b: shutil.copy(a, b) if os.path.basename(a).startswith(('ld-linux', 'libc.', 'libdl', 'libpthread')) else None)
    shutil.copy(PLUGIN + '/engine/paths.so', plugin + '/engine'); shutil.copy(PROBE, plugin + '/engine/apksim-web-helper')
    with open(d + '/secret', 'w') as f: f.write('secret')
    tcp, abstract, file = socket.create_server(('127.0.0.1', 0)), socket.socket(socket.AF_UNIX), socket.socket(socket.AF_UNIX)
    abstract.bind(f'\0apxweb-{os.getpid()}'); abstract.listen(9); file.bind(d + '/socket'); file.listen(9)
    datagrams = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM); datagrams.bind(d + '/log')
    with open(shared, 'w') as f: f.write('secret')
    with open(plugin + '/engine/probe.txt', 'w') as f:
        f.write(f"{d}/secret\n{tcp.getsockname()[1]}\n{stranger.pid}\napxweb-{os.getpid()}\n{d}/socket\n{storage}\n{d}/log\n{shared}\n")
    ours, theirs = socket.socketpair()
    # from a terminal, as somebody types it who tries the runner
    pid, terminal = pty.fork()
    if not pid:
        os.dup2(theirs.fileno(), 3); os.environ['SECRET'] = '1'
        os.execv(plugin + '/bin/start', ['start', '--storage', storage])
    written, end = b'', time.monotonic() + 60
    while time.monotonic() < end and select.select([terminal], [], [], 60)[0]:
        try: written += os.read(terminal, 65536)
        except OSError: break
    status = os.waitpid(pid, 0)[1]
    written = written.decode(errors='replace')
    rows = [l[l.index('PROBE ') + 6:].split('|') for l in written.replace('\r', '').splitlines() if 'PROBE ' in l]
    got, failed = {(w, what): r for w, what, r in rows if w != 'walls'}, 0
    walls = next((int(r[1]) for r in rows if r[0] == 'walls'), 0)
    if not rows or rows[0][2] != 'clean': failed += 1; print('FAIL the environment', status, written[-2000:])
    names = {1: 'files', 2: 'TCP', 4: 'calls', 8: 'a network of its own', 16: 'signals'}
    print('walls:', ', '.join(n for b, n in names.items() if walls & b), '(none here: ' + ', '.join(n for b, n in names.items() if not walls & b) + ')')
    for what, want in WANT.items():
        for w, y in zip(('helper', 'page'), want):
            r = got.get((w, what), 'nothing')
            ok = (r == 'yes') == (y == 'yes') and r != 'nothing'
            failed += not ok
            print(f"{'ok  ' if ok else 'FAIL'} {w:6} {what}: {r}")
    # a system that gives a user namespace and then no rights in it: the walls are fewer, and it starts
    ours, theirs = socket.socketpair()
    p = subprocess.run([PROBE, '--no-loopback', plugin + '/bin/start'], pass_fds=[3, theirs.fileno()], preexec_fn=lambda: os.dup2(theirs.fileno(), 3), stderr=subprocess.PIPE, text=True, timeout=60)
    ok = 'PROBE walls|' in p.stderr; failed += not ok
    print('ok  ' if ok else 'FAIL', 'a network namespace that cannot be set up', '' if ok else p.stderr[-300:])
    print(f'{failed} failed' if failed else 'all passed'); sys.exit(bool(failed))
finally:
    stranger.kill(); stranger.wait(); shutil.rmtree(d)
    if os.path.exists(shared): os.remove(shared)
