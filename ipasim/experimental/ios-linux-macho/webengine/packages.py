#!/usr/bin/env python3
"""The web engine's packages: exact versions of Debian's unstable, by day, from snapshot.debian.org (see README.md).

    packages.py lock DAY          choose the packages of that day (20261225T000000Z) and write packages.lock. The list is checked by Debian's
                                  signature: needs gpgv and the package debian-archive-keyring (or its file in $DEBIAN_KEYRING)
    packages.py fetch ARCH DIR    download what the lock names (amd64 or arm64) into DIR, checked by SHA-256
    packages.py newer             is there a newer stable WPE WebKit? Status 0: no, 10: yes, 1: could not be found out
"""
import concurrent.futures, datetime, email.utils, hashlib, lzma, os, re, subprocess, sys, tempfile, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
LOCK = os.path.join(HERE, 'packages.lock')
SNAPSHOT = 'https://snapshot.debian.org/archive/debian/'
ARCHES = ('amd64', 'arm64')
KEYRING = os.environ.get('DEBIAN_KEYRING', '/usr/share/keyrings/debian-archive-keyring.gpg')

# What the engine is: the library with its processes, TLS for its network process, OpenGL without a display (Mesa with LLVM).
RUN = ['libwpewebkit-2.0-1', 'glib-networking', 'libegl1', 'libegl-mesa0', 'libgl1-mesa-dri', 'libgbm1', 'libgles2', 'base-files']
# Only for compiling the helper; nothing of these is in the plugin.
DEV = ['libwpewebkit-2.0-dev', 'libglib2.0-dev', 'libsoup-3.0-dev', 'libwpe-1.0-dev', 'libgnutls28-dev', 'libc6-dev', 'libgcc-14-dev', 'libxkbcommon-dev', 'libegl-dev']
# Dependencies that are not followed. The first line is programs and set-up scripts of a Debian system; bundle.py looks at every library of
# the plugin and stops if one of them needs a file that is missing, so a wrong entry here does not get through.
LEFT_OUT = set('''
    perl perl-base debconf dictionaries-common emacsen-common hunspell-en-us init-system-helpers systemd systemd-sysv libpam-systemd dbus-user-session
    dbus dbus-daemon dbus-bin procps python3 python3:any python3-packaging pkgconf dconf-service dconf-gsettings-backend user-session-migration gsettings-desktop-schemas
    glib-networking-services libproxy1v5 bubblewrap xdg-dbus-proxy libinput-bin libcap2-bin libsensors-config iso-codes fonts-dejavu-core fonts-dejavu-mono
    libc-gconv-modules-extra openssl-provider-legacy libglib2.0-dev-bin libgio-2.0-dev-bin gir1.2-glib-2.0-dev gir1.2-girepository-2.0
    libgirepository-2.0-0 girepository-tools libsoup-3.0-dev-bin gir1.2-soup-3.0 libc-dev-bin libp11-kit-dev rpcsvc-proto native-architecture
    mawk pci.ids libwacom-common libaspell15 libaudit1 libaudit-common libpam0g'''.split())


def get(url, tries=4):
    for n in range(tries):
        try:
            with urllib.request.urlopen(url, timeout=120) as r:
                return r.read()
        except OSError as e:
            if n == tries - 1 or getattr(e, 'code', 0) in (403, 404, 407):
                raise SystemExit(f'packages.py: {url}: {e}')


def signed(day):
    """What Debian's archive has signed for that day: path -> SHA-256. Several keys sign, and a keyring may know only the older ones, so one good signature
    is enough and a bad one is not. How long it is valid is not asked, as a snapshot is old by nature, but it has to be of that day."""
    if not os.path.exists(KEYRING):
        raise SystemExit(f'packages.py: {KEYRING} is missing: apt-get install gpgv debian-archive-keyring')
    with tempfile.TemporaryDirectory() as d:
        with open(d + '/InRelease', 'wb') as f:
            f.write(get(f'{SNAPSHOT}{day}/dists/sid/InRelease'))
        p = subprocess.run(['gpgv', '--keyring', os.path.abspath(KEYRING), '--status-fd', '1', '--output', d + '/text', d + '/InRelease'], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        said = [l.split()[1] for l in p.stdout.splitlines() if l.startswith('[GNUPG:] ')]
        if 'VALIDSIG' not in said or 'BADSIG' in said:
            raise SystemExit(f'packages.py: the list of {day} is not signed by a key of {KEYRING}: {" ".join(said)}')
        with open(d + '/text') as f:          # only what the signature covers
            text = f.read()
    head = dict(l.split(': ', 1) for l in text.split('\n') if ': ' in l and l[0] != ' ')
    age = datetime.datetime.strptime(day, '%Y%m%dT%H%M%SZ').replace(tzinfo=datetime.timezone.utc) - email.utils.parsedate_to_datetime(head['Date'])
    if head['Codename'] != 'sid' or not datetime.timedelta() <= age < datetime.timedelta(days=4):
        raise SystemExit(f"packages.py: the list for {day} is of {head['Codename']}, {head['Date']}")
    return {l.split()[2]: l.split()[0] for l in text.split('\nSHA256:\n', 1)[1].split('\n') if len(l.split()) == 3}


def index(day, arch, sums):
    packages, provides = {}, {}
    path = f'main/binary-{arch}/Packages.xz'
    data = get(f'{SNAPSHOT}{day}/dists/sid/{path}')
    if hashlib.sha256(data).hexdigest() != sums[path]:
        raise SystemExit(f'packages.py: {path} of {day} is not the one that Debian has signed')
    for block in lzma.decompress(data).decode().split('\n\n'):
        d = dict(l.split(': ', 1) for l in block.split('\n') if ': ' in l and l[0] not in ' \t')
        if 'Package' in d:
            packages[d['Package']] = d
            for p in d.get('Provides', '').split(','):
                if p.strip():
                    provides.setdefault(p.split('(')[0].strip(), d['Package'])
    return packages, provides


def closure(roots, packages, provides, known=()):
    found, queue = [], list(roots)
    while queue:
        name = queue.pop(0)
        name = name if name in packages else provides.get(name)
        if name is None or name in found or name in known or name in LEFT_OUT:
            continue
        found.append(name)
        d = packages[name]
        for need in f"{d.get('Depends', '')},{d.get('Pre-Depends', '')}".split(','):
            choices = [re.split(r'[ (:\[]', c.strip())[0] for c in need.split('|')]
            if choices[0]:
                queue.append(next((c for c in choices if c in found or c in packages), choices[0]))
    return sorted(found)


def lock(day):
    lines = ['# Written by `packages.py lock`; the address of a file is ' + SNAPSHOT + 'DAY/PATH', f'day {day}']
    sums = signed(day)
    for arch in ARCHES:
        packages, provides = index(day, arch, sums)
        run = closure(RUN, packages, provides)
        for use, names in (('run', run), ('dev', closure(DEV, packages, provides, run))):
            for n in names:
                d = packages[n]
                source = d.get('Source', n).split(' ')
                lines.append(' '.join((use, arch, n, d['Version'], source[0], source[1].strip('()') if len(source) > 1 else d['Version'], d['Size'], d['SHA256'], d['Filename'])))
    with open(LOCK, 'w') as f:
        f.write('\n'.join(lines) + '\n')


def read():
    with open(LOCK) as f:
        rows = [l.split() for l in f if l.strip() and l[0] != '#']
    keys = 'use arch name version source source_version size sha256 path'.split()
    return rows[0][1], [dict(zip(keys, r)) for r in rows[1:]]


def fetch(arch, folder):
    day, rows = read()
    os.makedirs(folder, exist_ok=True)

    def one(p):
        file = os.path.join(folder, os.path.basename(p['path']))
        if os.path.exists(file):
            with open(file, 'rb') as f:
                if hashlib.sha256(f.read()).hexdigest() == p['sha256']:
                    return
        data = get(f"{SNAPSHOT}{day}/{p['path']}")
        if hashlib.sha256(data).hexdigest() != p['sha256']:
            raise SystemExit(f"packages.py: {p['path']}: not the file that packages.lock names")
        with open(file + '.part', 'wb') as f:
            f.write(data)
        os.replace(file + '.part', file)
    rows = [p for p in rows if p['arch'] == arch]
    with concurrent.futures.ThreadPoolExecutor(3) as pool:
        list(pool.map(one, rows))
    print(f"{len(rows)} packages for {arch}, {sum(int(p['size']) for p in rows) / 1e6:.0f} MB, in {folder}")


def newer():
    """Stable versions have an even middle number. Upstream's list of releases says what exists; the tracker of Debian what can be pinned."""
    import json
    have = next(p['version'] for p in read()[1] if p['name'] == 'libwpewebkit-2.0-1')
    number = lambda v: tuple(int(n) for n in re.match(r'\d+(?:\.\d+)*', v)[0].split('.'))
    stable = lambda v: re.match(r'\d+\.\d+\.\d+$', v) and number(v)[1] % 2 == 0
    page = get('https://wpewebkit.org/releases/').decode(errors='replace')
    upstream = max(filter(stable, re.findall(r'wpewebkit-(\d+\.\d+\.\d+)\.tar', page)), key=number, default=None)
    debian = max((v['version'] for v in json.loads(get('https://snapshot.debian.org/mr/package/wpewebkit/'))['result']
                  if stable(v['version'].split('-')[0])), key=lambda v: (number(v), v), default=None)
    if not upstream or not debian:
        raise SystemExit('packages.py: no list of versions was found: the pages have changed')
    print(f'pinned {have}\nupstream {upstream}\ndebian {debian}')
    if number(upstream) > number(have):
        print('newer: ' + (f'yes; `packages.py lock DAY` with a day on which unstable has {debian}, then build and test' if number(debian) > number(have)
                           else 'yes, but Debian has not packaged it yet'))
        raise SystemExit(10)
    print('newer: no')


if __name__ == '__main__':
    a = sys.argv[1:]
    if a[:1] == ['lock'] and len(a) == 2: lock(a[1])
    elif a[:1] == ['fetch'] and len(a) == 3 and a[1] in ARCHES: fetch(a[1], a[2])
    elif a == ['newer']: newer()
    else: raise SystemExit(__doc__)
