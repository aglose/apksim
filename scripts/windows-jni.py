#!/usr/bin/env python3
"""Generate statically compiled x64 ABI adapters from the building JDK's C JNI table."""
from pathlib import Path
import re
import sys

header = Path(sys.argv[1]).read_text().split('struct JNINativeInterface_ {', 1)[1].split('};', 1)[0]
entries = re.findall(r'([\w ]+\s*\*?)\s*\(JNICALL \*(\w+)\)\s*\((.*?)\);', header, re.S)
assert len(entries) >= 230
custom = {"GetJavaVM", "RegisterNatives", "FindClass", "NewObjectArray"}
for result, name, sig in entries:
    if name in custom:
        continue
    result = result.strip()
    sig = ' '.join(sig.split())
    params = sig.split(', ')[1:]
    names = [re.search(r'(\w+)$', p)[1] for p in params if p != '...']
    vararg = sig.endswith('...') or 'va_list' in sig
    sig = sig.replace('va_list', '__builtin_sysv_va_list')
    print(f'static {result} GUEST guest_{name}({sig}) {{')
    if vararg:
        if sig.endswith('...'):
            print('  __builtin_sysv_va_list args; __builtin_sysv_va_start(args, methodID);')
        else:
            names.pop()
            name = name[:-1]
        print('  jvalue values[256];')
        print('  if (!unpack(methodID, args, values)) return' + (';' if result == 'void' else ' 0;'))
        if sig.endswith('...'):
            print('  __builtin_sysv_va_end(args);')
        name += 'A'
        names.append('values')
    # All three JNI calling forms now have a jvalue array. Match ART's class name handling.
    if name in ('CallObjectMethodA', 'CallNonvirtualObjectMethodA'):
        nonvirtual = int(name == 'CallNonvirtualObjectMethodA')
        print('  jobject found;')
        print(f'  if (jni_names_loads(methodID) && jni_names_load(host, {names[0]}, methodID, {nonvirtual}, {names[-1]}, &found)) return found;')
    args = ', '.join(['host'] + names)
    print(f'  return (*host)->{name}({args});\n}}')
print('static void install_table(void) {')
for _, name, _ in entries:
    print(f'  guest.{name} = (void *)guest_{name};')
print('}')
