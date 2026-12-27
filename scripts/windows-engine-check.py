#!/usr/bin/env python3
"""Check a trusted English x86_64 APK on Windows, optionally testing LocalSend transfers."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import http.client
import ipaddress
import json
import os
from pathlib import Path
import re
import shutil
import socket
import ssl
import subprocess
import tempfile
import time
from urllib.parse import urlencode
import uuid

ROOT = Path(__file__).resolve().parents[1]
# Keep third-party binaries and login data out of the repo. These selectors
# refer to LocalSend 1.19.1 and Bluesky 1.139.1, with a fresh app data slot.
APPS = {
    'localsend': ('org.localsend.localsend_app', 'Tab 3 of 3', 'Theme', 'settings'),
    'bluesky': ('xyz.blueskyweb.app', 'id="signInButton"', 'id="loginUsernameInput"', 'signin'),
}


def localsend_transfer(state, command, capture, tap, until):
    """Send a generated file over LocalSend v2, using only the APK as receiver."""
    openssl = shutil.which('openssl')
    if not openssl:
        git = shutil.which('git')
        if git:
            openssl = Path(git).resolve().parents[1] / 'usr/bin/openssl.exe'
    if not openssl or not Path(openssl).is_file():
        raise RuntimeError('Put OpenSSL on PATH (included in Git for Windows)')

    # LocalSend uses a self-signed server certificate and a fingerprint of
    # the sender's client certificate. Keep the disposable key out of logs.
    with tempfile.TemporaryDirectory() as tls:
        key, cert = Path(tls) / 'key.pem', Path(tls) / 'cert.pem'
        subprocess.run([openssl, 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', key,
                        '-out', cert, '-days', '1', '-subj', '/CN=apksim loopback'], check=True,
                       stderr=subprocess.PIPE)
        fingerprint = hashlib.sha256(ssl.PEM_cert_to_DER_cert(cert.read_text())).hexdigest()
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        context.check_hostname = False
        context.verify_mode = ssl.CERT_NONE
        context.load_cert_chain(cert, key)

    # Exercise the second Flutter engine created by the foreground service.
    # With a pending notification prompt, a fast transfer can skip it entirely.
    if command('permission grant POST_NOTIFICATIONS') != 'ok':
        raise RuntimeError('Notification permission failed')
    deadline = time.monotonic() + 25
    while time.monotonic() < deadline:
        if command('permission').startswith('waiting: ACCESS_LOCAL_NETWORK;'):
            if command('permission allow') != 'ok':
                raise RuntimeError('Local network permission failed')
        try:
            client = http.client.HTTPSConnection('127.0.0.1', 53317, context=context, timeout=45)
            client.connect()
            break
        except ConnectionRefusedError:
            time.sleep(.25)
    else:
        raise RuntimeError('LocalSend did not start its HTTPS listener')

    def post(path, data):
        mime = 'application/octet-stream' if isinstance(data, bytes) else 'application/json'
        body = data if isinstance(data, bytes) else json.dumps(data).encode()
        client.request('POST', '/api/localsend/v2/' + path, body, {'Content-Type': mime})
        response = client.getresponse()
        print('POST', path.split('?')[0], response.status)
        if response.status != 200:
            raise RuntimeError('LocalSend refused the request')
        return response.read()

    fid = str(uuid.uuid4())
    alias = 'apksim-' + fid[:8]
    filename = alias + '.bin'
    content = os.urandom(1024 * 1024 + 37)
    offer = {
        'info': {'alias': alias, 'version': '2.0', 'deviceModel': 'Test', 'deviceType': 'desktop',
                 'fingerprint': fingerprint, 'port': 53318, 'protocol': 'https', 'download': False},
        'files': {fid: {'id': fid, 'fileName': filename, 'size': len(content),
                        'fileType': 'application/octet-stream'}},
    }
    try:
        with ThreadPoolExecutor(max_workers=1) as pool:
            pending = pool.submit(post, 'prepare-upload', offer)
            until(f'desc="{alias}"')
            capture('-request')
            # Only approve the offer with this run's random sender name.
            nodes = command('nodes')
            if f'desc="{alias}"' not in nodes or 'wants to send you a file' not in nodes:
                raise RuntimeError('Unexpected sender or request')
            tap('desc="Accept"', nodes)
            result = json.loads(pending.result(timeout=45))
        query = urlencode({'sessionId': result['sessionId'], 'fileId': fid, 'token': result['files'][fid]})
        post('upload?' + query, content)
    finally:
        client.close()
    until('100, Finished')
    until(filename)
    capture('-finished')
    saved = state / 'cache/data/org.localsend.localsend_app/default.device/sdcard/Download' / filename
    if saved.read_bytes() != content:
        raise RuntimeError('The downloaded file differs from the payload')
    print(f'LocalSend verified {len(content)} bytes in Download/{filename}, SHA-256 {hashlib.sha256(content).hexdigest()}')


def localsend_lan(state, guest_state, log, peer, send_first, command, capture, tap, until):
    """Run on a trusted two-host LAN. The peer IP only checks discovery."""
    if command('permission grant POST_NOTIFICATIONS') != 'ok':
        raise RuntimeError('Notification permission failed')
    discovery = re.compile(r'\[DISCOVER\] (.+?) \(' + re.escape(str(peer)) + r', model:')
    deadline = time.monotonic() + 150
    while time.monotonic() < deadline:
        if command('permission').startswith('waiting: ACCESS_LOCAL_NETWORK;'):
            if command('permission allow') != 'ok':
                raise RuntimeError('Local network permission failed')
        match = discovery.search(log.read_text(encoding='utf-8', errors='replace'))
        if match:
            alias = match[1]
            print(f'Discovered {alias} at {peer}', flush=True)
            break
        time.sleep(.5)
    else:
        raise RuntimeError(f'LocalSend did not discover {peer}. Check the LAN and UDP/TCP 53317.')

    for leg in (1, 2):
        sending = (leg == 1) == send_first
        # Both hosts can independently verify the same non-repeating binary fixture.
        filename = f'apksim-lan-{leg}.bin'
        payload = hashlib.shake_256(filename.encode()).digest(131101 if leg == 1 else 1048613)
        if sending:
            (state / filename).write_bytes(payload)
            tap('Tab 2 of 3', until('Tab 2 of 3'))
            until('Nearby devices')
            capture('-nearby')
            tap('desc="File"', until('desc="File"'))
            deadline = time.monotonic() + 20
            while time.monotonic() < deadline:
                response = command(f'pick {guest_state}/{filename}')
                if response.startswith('picked '):
                    break
                time.sleep(.25)
            else:
                raise RuntimeError('File picker did not accept the test file')
            until('Files: 1')
            selector = f'desc="{alias}\\nHTTPS\\n'
            until(selector)
            capture('-selection')
            tap(selector, command('nodes'))
        else:
            until('wants to send you a file', 150)
            capture('-offer')
            nodes = command('nodes')
            if f'desc="{alias}"' not in nodes or 'wants to send you a file' not in nodes:
                raise RuntimeError('Unexpected LocalSend offer')
            tap('desc="Accept"', nodes)
        until('100, Finished', 150)
        until(filename)
        capture('-sent' if sending else '-received')
        if not sending:
            saved = state / 'cache/data/org.localsend.localsend_app/default.device/sdcard/Download' / filename
            if saved.read_bytes() != payload:
                raise RuntimeError('Downloaded bytes differ from ' + filename)
        action = 'Sent' if sending else 'Received and verified'
        print(f'{action} {filename}, {len(payload)} bytes, SHA-256 {hashlib.sha256(payload).hexdigest()}', flush=True)
        tap('desc="Done"', until('desc="Done"'))
        until('Tab 1 of 3')
        if leg == 1 and sending:
            tap('Tab 1 of 3', command('nodes'))
            until('Receive via link')


def exercise(port, name, folder, guest_dir, transfer_state=None, *, lan=None):
    package, action, destination, suffix = APPS[name]
    with socket.create_connection(('127.0.0.1', port), timeout=20) as s, s.makefile('rwb') as stream:
        def command(line):
            stream.write((line + '\n').encode())
            stream.flush()
            result = stream.readline()
            if not result:
                raise RuntimeError('Control connection closed during ' + line)
            return result.decode().strip()

        def tap(selector, nodes):
            node = next((n for n in nodes.split(' ; ') if selector in n and 'offscreen' not in n), '')
            bounds = re.search(r'\[(\d+),(\d+),(\d+),(\d+)\]', node)
            if not bounds or 'clickable' not in node:
                raise RuntimeError('Cannot tap ' + selector)
            x, y, right, bottom = map(int, bounds.groups())
            if command(f'tap {(x+right)//2} {(y+bottom)//2}') != 'ok':
                raise RuntimeError('Tap failed')

        def until(selector, timeout=60):
            deadline = time.monotonic() + timeout
            while time.monotonic() < deadline:
                nodes = command('nodes')
                for node in nodes.split(' ; '):
                    if selector in node and 'offscreen' not in node:
                        return node
                time.sleep(.4)
            raise RuntimeError('Missing visible element ' + selector)

        def capture(label):
            filename = f'windows-{name}{label}.png'
            command('settle 2000')
            if command(f'shot {guest_dir}/{filename}') != 'ok':
                raise RuntimeError('Failed to capture ' + filename)
            data = (folder / filename).read_bytes()
            if not data.startswith(b'\x89PNG\r\n\x1a\n') or len(data) < 10000:
                raise RuntimeError('Missing or blank rendering in ' + filename)
            return data

        try:
            node = until(action)
            if not command('activity').startswith(package + '.'):
                raise RuntimeError('Unexpected foreground app')
            before = capture('')
            if lan is not None:
                localsend_lan(*lan, command, capture, tap, until)
                return
            if transfer_state is not None:
                localsend_transfer(transfer_state, command, capture, tap, until)
                return
            tap(action, node)
            until(destination)
            if capture('-' + suffix) == before:
                raise RuntimeError('Screen did not change')
            print(f'{name} passed, tapped {action} and found {destination}')
        finally:
            # The JVM exits without a reply. Windows may reset the connection.
            stream.write(b'quit\n')
            stream.flush()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('name', choices=APPS)
    parser.add_argument('apk', type=Path)
    parser.add_argument('--output', type=Path, default=ROOT / 'work/windows/screens')
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument('--lan-peer', type=ipaddress.IPv4Address, metavar='IP',
                       help='Test discovery and both transfers on an isolated, trusted LAN')
    parser.add_argument('--send-first', action='store_true', help='Set on exactly one LAN peer')
    modes.add_argument('--transfer', action='store_true', help='Receive and verify a random file via LocalSend HTTPS')
    args = parser.parse_args()
    if (args.transfer or args.lan_peer) and args.name != 'localsend':
        parser.error('Transfer checks require localsend')
    if args.send_first and not args.lan_peer:
        parser.error('--send-first requires --lan-peer')
    if args.lan_peer and (args.lan_peer.is_loopback or args.lan_peer.is_multicast or args.lan_peer.is_unspecified):
        parser.error('Specify the other machine’s IPv4 address')
    if os.name != 'nt':
        parser.error('Run on Windows with Git for Windows and a Windows x64 JDK 24')
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    log = output / (args.name + '.log')
    # The picker takes space-separated files. The runtime root has no spaces,
    # whereas a Windows user's default temporary directory often does.
    parent = ROOT / 'work' if args.lan_peer else None
    if parent and any(c.isspace() for c in str(parent)):
        parser.error('For the LAN picker check extract apksim to a path without spaces')
    with tempfile.TemporaryDirectory(dir=parent) as state, log.open('wb') as out:
        env = dict(os.environ, APKSIM_HOME=state)
        lan = None
        if args.lan_peer:
            env['APKSIM_LOGCAT'] = '1'
            lan = (Path(state), Path(state).as_posix(), log, args.lan_peer, args.send_first)
        cmd = ['powershell.exe', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
               ROOT / 'apksim.ps1', 'native', '--no-defaults',
               '--headless', '--no-autofill', '--gles', 'on', '--control', 'auto', '--timeout', '600' if lan else '180',
               args.apk.resolve(strict=True)]
        p = subprocess.Popen(cmd, stdout=out, stderr=subprocess.STDOUT, cwd=ROOT, env=env)
        try:
            deadline = time.monotonic() + 120
            while p.poll() is None and time.monotonic() < deadline:
                text = log.read_text(errors='replace')
                port = re.search(r'control port (\d+)', text)
                if port and 'first-frame' in text:
                    exercise(int(port[1]), args.name, output, output.as_posix(), Path(state) if args.transfer else None, lan=lan)
                    if p.wait(timeout=30) != 0:
                        raise RuntimeError(f'App exited with an error. See {log}')
                    return
                time.sleep(.3)
            raise RuntimeError(f'App did not start. See {log}')
        finally:
            if p.poll() is None:
                # An assertion may have sent quit just before reaching cleanup.
                # Let the JVM release its mapped files before deleting the state.
                try:
                    p.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    subprocess.run(['taskkill', '/T', '/F', '/PID', str(p.pid)], check=False)
                    p.wait(timeout=10)


if __name__ == '__main__':
    main()
