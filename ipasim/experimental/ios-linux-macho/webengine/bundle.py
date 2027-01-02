#!/usr/bin/env python3
"""Makes folders of the packages that packages.py fetched. Nothing in them is changed: no patched paths, nothing stripped.

    bundle.py sysroot ARCH DEBS OUT          what compiling the helper needs: headers and libraries
    bundle.py plugin ARCH DEBS BUILT OUT     the plugin: BUILT's own programs with the engine and every library it needs, down to the C library
"""
import io, os, shutil, stat, struct, subprocess, sys, tarfile
import packages

HERE = os.path.dirname(os.path.abspath(__file__))
TRIPLET = {'amd64': 'x86_64-linux-gnu', 'arm64': 'aarch64-linux-gnu'}
LOADER = {'amd64': 'ld-linux-x86-64.so.2', 'arm64': 'ld-linux-aarch64.so.1'}
MACHINE = {'amd64': 62, 'arm64': 183}
# What is opened by name at run time and therefore in no library's list. `T` is the triplet.
OPENED = '''
    usr/lib/T/wpe-webkit-2.0/WPEWebProcess               engine/process/WPEWebProcess
    usr/lib/T/wpe-webkit-2.0/WPENetworkProcess           engine/process/WPENetworkProcess
    usr/lib/T/wpe-webkit-2.0/WPEGPUProcess               engine/process/WPEGPUProcess
    usr/lib/T/wpe-webkit-2.0/injected-bundle/libWPEInjectedBundle.so   engine/process/injected-bundle/libWPEInjectedBundle.so
    usr/lib/T/gio/modules/libgiognutls.so                engine/gio/libgiognutls.so
    usr/lib/T/gbm/dri_gbm.so                             engine/gbm/dri_gbm.so
    usr/lib/T/libEGL_mesa.so.0                           engine/lib/libEGL_mesa.so.0
    usr/lib/T/libEGL.so.1                                engine/lib/libEGL.so.1
    usr/lib/T/libGLESv2.so.2                             engine/lib/libGLESv2.so.2
    usr/lib/T/libgcc_s.so.1                              engine/lib/libgcc_s.so.1
    usr/share/glvnd/egl_vendor.d/50_mesa.json            engine/share/egl_vendor.d/50_mesa.json
    usr/share/X11/xkb                                    engine/share/xkb
'''


def members(deb):
    data = subprocess.run(['dpkg-deb', '--fsys-tarfile', deb], check=True, stdout=subprocess.PIPE).stdout
    return tarfile.open(fileobj=io.BytesIO(data))


def unpack(debs, rows, out, wanted):
    """Writes the wanted files, with links made relative, so that nothing points out of the folder. Gives {path: package}."""
    owner = {}
    for row in rows:
        with members(os.path.join(debs, os.path.basename(row['path']))) as tar:
            for m in tar:
                path = os.path.normpath(m.name)
                if path.startswith(('/', '..')) or not wanted(path) or not (m.isfile() or m.issym() or m.islnk()):
                    continue
                to = os.path.join(out, path)
                os.makedirs(os.path.dirname(to), exist_ok=True)
                if os.path.lexists(to):
                    os.unlink(to)
                if m.issym():
                    target = os.path.normpath(m.linkname if m.linkname.startswith('/') else os.path.join('/', os.path.dirname(path), m.linkname))
                    os.symlink(os.path.relpath(target.lstrip('/'), os.path.dirname(path)), to)
                elif m.islnk():
                    shutil.copyfile(os.path.join(out, os.path.normpath(m.linkname)), to)
                else:
                    with open(to, 'wb') as f:
                        shutil.copyfileobj(tar.extractfile(m), f)
                    os.chmod(to, 0o755 if m.mode & 0o111 else 0o644)
                owner[path] = row['name']
    return owner


def elf(path):
    """(machine, needed libraries, highest GLIBC_ version wanted) of an ELF file, or None."""
    with open(path, 'rb') as f:
        b = f.read()
    if b[:6] != b'\x7fELF\x02\x01':
        return None
    machine, phoff, phnum = struct.unpack_from('<H', b, 18)[0], struct.unpack_from('<Q', b, 32)[0], struct.unpack_from('<H', b, 56)[0]
    heads = [struct.unpack_from('<IIQQQQQQ', b, phoff + 56 * i) for i in range(phnum)]
    at = lambda v: next(v - h[3] + h[2] for h in heads if h[0] == 1 and h[3] <= v < h[3] + h[5])
    needed, strings = [], 0
    for h in heads:
        if h[0] == 2:
            for i in range(h[2], h[2] + h[5], 16):
                tag, value = struct.unpack_from('<QQ', b, i)
                if tag == 1: needed.append(value)
                if tag == 5: strings = at(value)
                if tag == 0: break
    text = lambda o: b[strings + o:b.index(b'\0', strings + o)].decode()
    return machine, [text(n) for n in needed]


def sysroot(arch, debs, out):
    t = TRIPLET[arch]
    rows = [p for p in packages.read()[1] if p['arch'] == arch]
    shutil.rmtree(out, ignore_errors=True)
    keep = ('usr/include/', f'usr/lib/{t}/', 'usr/lib/gcc/', 'usr/lib/linux/', 'usr/lib64/', 'usr/lib/ld-linux-aarch64.so.1')
    static = ('libc.a', 'libc_nonshared.a', 'libgcc.a', 'libgcc_eh.a')
    large = ('libLLVM', 'libz3', 'libgallium', 'libasan', 'libtsan', 'liblsan', 'libhwasan', 'libubsan')
    unpack(debs, rows, out, lambda p: p.startswith(keep) and not p.startswith(('usr/include/c++', f'usr/lib/{t}/gconv', f'usr/lib/{t}/wpe-webkit'))
           and (not p.endswith('.a') or os.path.basename(p) in static) and not os.path.basename(p).startswith(large))
    os.symlink('usr/lib', os.path.join(out, 'lib'))
    if os.path.isdir(os.path.join(out, 'usr/lib64')):
        os.symlink('usr/lib64', os.path.join(out, 'lib64'))


def plugin(arch, debs, built, out):
    t, loader = TRIPLET[arch], LOADER[arch]
    rows = [p for p in packages.read()[1] if p['arch'] == arch and p['use'] == 'run']
    by_name = {p['name']: p for p in rows}
    root = out + '.root'
    for d in (out, root):
        shutil.rmtree(d, ignore_errors=True)
    owner = unpack(debs, rows, root, lambda p: p.startswith((f'usr/lib/{t}/', 'usr/share/doc/', 'usr/share/common-licenses/', 'usr/share/glvnd/', 'usr/share/X11/xkb', 'usr/share/xkeyboard-config')))
    used, queue = {}, []
    find = lambda name: next((p for p in (f'usr/lib/{t}/{name}',) if os.path.exists(os.path.join(root, p))), None)

    def add(path, to):
        real = os.path.relpath(os.path.realpath(os.path.join(root, path)), os.path.realpath(root))
        if real not in owner:
            raise SystemExit(f'bundle.py: {path}: in none of the packages')
        used.setdefault(owner[real], []).append(to)
        os.makedirs(os.path.dirname(os.path.join(out, to)), exist_ok=True)
        shutil.copy(os.path.join(root, real), os.path.join(out, to))
        queue.append(to)

    for line in OPENED.replace('/T/', f'/{t}/').split('\n'):
        if line.strip():
            path, to = line.split()
            if os.path.isdir(os.path.join(root, path)):
                for folder, _, files in os.walk(os.path.join(root, path), followlinks=True):
                    for f in files:
                        sub = os.path.relpath(os.path.join(folder, f), os.path.join(root, path))
                        add(os.path.join(path, sub), os.path.join(to, sub))
            else:
                add(path, to)
    add(find(loader), 'engine/lib/' + loader)
    for name, to in (('apksim-web-engine', 'bin/apksim-web-engine'), ('apksim-web-helper', 'engine/apksim-web-helper'), ('extension.so', 'engine/extension/extension.so'),
                     ('paths.so', 'engine/paths.so')):
        os.makedirs(os.path.dirname(os.path.join(out, to)), exist_ok=True)
        shutil.copy(os.path.join(built, name), os.path.join(out, to))
        queue.append(to)
    shutil.copy(os.path.join(HERE, '../plugins/web/bin/start'), os.path.join(out, 'bin/start'))
    os.makedirs(os.path.join(out, 'engine/share/mime'))
    shutil.copy(os.path.join(HERE, 'types'), os.path.join(out, 'engine/share/mime/globs2'))
    have = {loader}
    while queue:
        file = queue.pop()
        e = elf(os.path.join(out, file)) if not file.startswith('engine/share/') else None
        if e is None:
            continue
        if e[0] != MACHINE[arch]:
            raise SystemExit(f'bundle.py: {file} is for another processor')
        for name in e[1]:
            if name in have or os.path.exists(os.path.join(out, 'engine/lib', name)):
                continue
            path = find(name)
            if path is None:
                raise SystemExit(f'bundle.py: {file} needs {name}, which none of the packages has (LEFT_OUT in packages.py?)')
            have.add(name)
            add(path, 'engine/lib/' + name)
    os.makedirs(os.path.join(out, 'LICENSES'))
    day = packages.read()[0]
    text = ['Every file under engine/ except apksim-web-helper, extension/ and paths.so comes unchanged from these packages of Debian, as published on',
            f'{day}. The source of each is at the address beside it. LICENSES/PACKAGE is its copyright file; the licences it names in full are in',
            'LICENSES/common. The programs of the plugin itself are under the Apache License 2.0; bin/apksim-web-engine holds parts of glibc (LGPL 2.1),',
            'and can be linked again from webengine/launch.c of apksim.', '']
    for name in sorted(used):
        p = by_name[name]
        copyright_ = os.path.join(root, 'usr/share/doc', name, 'copyright')
        if not os.path.exists(copyright_):
            raise SystemExit(f'bundle.py: {name}: no copyright file')
        shutil.copy(copyright_, os.path.join(out, 'LICENSES', name))
        text.append(f"{name} {p['version']}  https://snapshot.debian.org/package/{p['source']}/{p['source_version']}/")
    with open(os.path.join(out, 'LICENSES', 'SOURCES.txt'), 'w') as f:
        f.write('\n'.join(text) + '\n')
    os.makedirs(os.path.join(out, 'LICENSES/common'))
    for f in sorted(os.listdir(os.path.join(root, 'usr/share/common-licenses'))):
        source = os.path.join(root, 'usr/share/common-licenses', f)
        if os.path.isfile(source):
            shutil.copy(source, os.path.join(out, 'LICENSES/common', f))
    shutil.rmtree(root)
    with open(os.path.join(HERE, '../plugins/web/apksim-plugin.properties')) as f:
        text = f.read()
    with open(os.path.join(out, 'apksim-plugin.properties'), 'w') as f:
        f.write(text.replace('@HELPER_ARCH@', {'amd64': 'x86_64', 'arm64': 'arm64'}[arch]))
    shutil.copy(os.path.join(HERE, 'fonts.conf'), os.path.join(out, 'engine/fonts.conf'))
    unused = sorted(set(by_name) - set(used) - {'base-files'})        # that one gives the licences
    size = sum(os.path.getsize(os.path.join(d, f)) for d, _, files in os.walk(out) for f in files)
    print(f'{out}: {size / 1e6:.0f} MB from {len(used)} packages; no file of these was needed: {" ".join(unused)}')


if __name__ == '__main__':
    a = sys.argv[1:]
    if a[:1] == ['sysroot'] and len(a) == 4 and a[1] in TRIPLET: sysroot(*a[1:])
    elif a[:1] == ['plugin'] and len(a) == 5 and a[1] in TRIPLET: plugin(*a[1:])
    else: raise SystemExit(__doc__)
