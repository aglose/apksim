#!/usr/bin/env python3
"""Typed SysV entry points for C functions whose arguments need no conversion."""
from pathlib import Path
import re

names = set()
for p in Path('native/windows').glob('*.[ch]'):
    names.update(re.findall(r'\bB\((\w+)\)', p.read_text()))
names.discard('name')
def wrap(name, result, params, target=None):
    assert name not in names, name
    names.add(name)
    args = ', '.join(f'{kind} x{i}' for i, kind in enumerate(params))
    values = ', '.join(f'x{i}' for i in range(len(params)))
    print(f'static {result} GUEST b_{name}({args or "void"}) {{ return {target or name}({values}); }}')

for suffix, real in [('', 'double'), ('f', 'float')]:
    for op in 'acos acosh asin asinh atan atanh cbrt ceil cos cosh erf erfc exp exp2 expm1 fabs floor log log10 log1p log2 round sin sinh sqrt tan tanh trunc'.split():
        wrap(op+suffix, real, [real])
    for op in 'atan2 fmod hypot nextafter pow remainder'.split():
        wrap(op+suffix, real, [real, real])
    for op in 'llround lround'.split():
        wrap(op+suffix, 'int64_t', [real], 'llround'+suffix)
    for op in 'ldexp scalbn'.split():
        wrap(op+suffix, real, [real, 'int'])
    wrap('ilogb'+suffix, 'int', [real])
    wrap('fma'+suffix, real, [real]*3)
    wrap('modf'+suffix, real, [real, real+' *'])
    wrap('frexp'+suffix, real, [real, 'int *'])
    wrap('nan'+suffix, real, ['const char *'])
types = dict(i='int', p='void *', s='char *', c='const char *', u='size_t', l='int64_t', d='double', f='float', v='void', e='char **')
for row in '''
p memcpy ppu
p memmove ppu
p memset piu
i memcmp ppu
p memchr piu
u strlen c
u strnlen cu
i strcmp cc
i strncmp ccu
i strcasecmp cc _stricmp
i strncasecmp ccu _strnicmp
s strchr ci
s strrchr ci
s strcpy sc
s strncpy scu
s strcat sc
s strncat scu
s strstr cc
u strspn cc
u strcspn cc
s strtok_r sce strtok_s
s strerror i
i atoi c
l atoll c
l strtol cei strtoll
l strtoll cei
u strtoul cei strtoull
u strtoull cei
d strtod ce
f strtof ce
i rand
v srand i
i feclearexcept i
i fetestexcept i
i pthread_detach u
i pthread_equal uu
i pthread_join up
u pthread_self
i pthread_mutexattr_init p
i pthread_mutexattr_destroy p
i pthread_rwlock_init pp
i pthread_rwlock_destroy p
i sem_init pii
i sem_destroy p
i sem_post p
i sem_wait p
i sem_trywait p
i sem_timedwait pp
i isatty i _isatty
i dup2 ii _dup2
i fsync i _commit
l lseek ili _lseeki64
l lseek64 ili _lseeki64
i chdir c _chdir
i mkdir c _mkdir
i rmdir c _rmdir
i remove c
i rename cc
i unlink c _unlink
l time p
l mktime p
l timegm p _mkgmtime64
u strftime sucp
v tzset - _tzset
i getpid - _getpid
u gettid - GetCurrentThreadId
'''.splitlines():
    if not row: continue
    r, name, *rest = row.split()
    sig = rest[0] if rest else ''
    wrap(name, types[r], [types[k] for k in sig if k != '-'], *rest[1:])
for op in "iswalpha iswblank iswcntrl iswdigit iswlower iswprint iswpunct iswspace iswupper iswxdigit towlower towupper".split():
    names.add(op + "_l")
    print(f"static int GUEST b_{op}_l(int c, void *loc) {{ return {op}(c); }}")
for op, real, fn in [("wcstod","double","strtod"), ("wcstof","float","strtof"), ("wcstold","__float128","strtod"),
                     ("wcstoll","int64_t","strtoll"), ("wcstoull","uint64_t","strtoull")]:
    names.add(op)
    param, arg = (", int base", ",base") if op.endswith("ll") else ("", "")
    print(f"""static {real} GUEST b_{op}(uint32_t *s, uint32_t **end{param}) {{
      char *p=numeric(s), *next;
      if (!p) return 0;
      {real} value={fn}(p,&next{arg});
      if (end) *end=s+(next-p);
      free(p);
      return value;
    }}""")
print('static const struct { const char *name; void *address; } imports[] = {')
for name in sorted(names):
    print(f'  {{"{name}", (void *)b_{name}}},')
print('};')
