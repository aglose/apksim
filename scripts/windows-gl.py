"""Generate x64 SysV entry points for Windows EGL, GLES and Android callbacks.

Refresh the ABI table with windows-gl.py gl.xml egl.xml > native/windows/gl.txt
using Khronos' OpenGL-Registry/xml and EGL-Registry/api. No XML needed at build time.
"""
import sys
import xml.etree.ElementTree as ET
from pathlib import Path


def abi(arg):
    text = ''.join(arg.itertext())
    if '*' in text or '[' in text:
        return 'p'
    t = arg.findtext('ptype')
    if not t and text.startswith('void'):
        return 'v'
    if t in ('GLfloat', 'GLclampf', 'EGLfloat'):
        return 'f'
    if t in ('GLdouble', 'GLclampd'):
        return 'd'
    if t and (t.startswith('GL') and not any(x in t for x in ('64', 'ptr', 'sync', 'Image', 'Buffer', 'PROC'))
              or t in ('EGLint', 'EGLBoolean', 'EGLenum', 'EGLNativeFileDescriptorKHR')):
        return 'i'
    return 'p'


def registry(path):
    root = ET.parse(path)
    names = set()
    for group in list(root.findall('feature')) + root.findall('extensions/extension'):
        api = group.get('api', group.get('supported', '')).split('|')
        if 'gles2' in api or 'egl' in api:
            for req in group.findall('require'):
                if req.get('api') in (None, 'gles2', 'egl'):
                    names.update(c.get('name') for c in req.findall('command'))
    for cmd in root.findall('commands/command'):
        name = cmd.findtext('proto/name')
        if name in names and not any(s in name for s in ('Callback', 'DebugMessageControlKHR', 'SetBlobCacheFuncs', 'GetProcAddress')):
            yield name, abi(cmd.find('proto')) + ''.join(map(abi, cmd.findall('param')))


if __name__ == '__main__' and len(sys.argv) > 1:
    for path in sys.argv[1:]:
        for name, signature in sorted(registry(path)):
            print(name, signature)
    sys.exit()

methods = dict(line.split() for line in Path('native/windows/gl.txt').read_text().splitlines())
for prefix, names in {
    'ANativeWindow': 'acquire:vP release:vP getWidth:iP getHeight:iP getFormat:iP lock:iPpp unlockAndPost:iP '
                     'setBuffersGeometry:iPiii setBuffersTransform:iPi setBuffersDataSpace:iPi getBuffersDataSpace:iP '
                     'setFrameRate:iPfi setFrameRateWithChangeStrategy:iPfii tryAllocateBuffers:vP',
    'ALooper': 'forThread:p prepare:pi acquire:vp release:vp wake:vp addFd:ipiiipp removeFd:ipi pollOnce:iippp pollAll:iippp',
    'AChoreographer': 'getInstance:p postFrameCallback:vppp postFrameCallback64:vppp postFrameCallbackDelayed:vpppp '
                      'postFrameCallbackDelayed64:vpppi postVsyncCallback:vppp registerRefreshRateCallback:vppp '
                      'unregisterRefreshRateCallback:vppp',
    'AChoreographerFrameCallbackData': 'getFrameTimeNanos:pp getFrameTimelinesLength:pp getPreferredFrameTimelineIndex:pp '
                                       'getFrameTimelineVsyncId:ppp getFrameTimelineExpectedPresentationTimeNanos:ppp '
                                       'getFrameTimelineDeadlineNanos:ppp',
}.items():
    for entry in names.split():
        name, sig = entry.split(':')
        methods[prefix + '_' + name] = sig.lower()

types = dict(v='void', i='uint32_t', p='uintptr_t', f='float', d='double')
print('static _Atomic(void *) targets[%d];' % len(methods))
rows = []
for i, (name, sig) in enumerate(sorted(methods.items())):
    ret = types[sig[0]]
    args = [types[c] for c in sig[1:]]
    params = ', '.join(f'{t} a{n}' for n, t in enumerate(args)) or 'void'
    values = ', '.join(f'a{n}' for n in range(len(args)))
    print(f'static {ret} GUEST entry_{i}({params}) {{')
    if name.startswith('gl'):
        print('  nativegl_refresh_window();')
    print(f'  typedef {ret} (*Function)({", ".join(args) or "void"});')
    print(f'  return ((Function)targets[{i}])({values});\n}}')
    rows.append(f'  {{"{name}", entry_{i}}},')
print('static const struct { const char *name; void *entry; } functions[] = {')
print(*rows, sep='\n')
print('};')
