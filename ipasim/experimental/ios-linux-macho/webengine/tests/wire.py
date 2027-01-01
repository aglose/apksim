"""The protocol as ../protocol.h has it: the table is read from there, so that there is one."""
import datetime, math, os, re, struct

HERE = os.path.dirname(os.path.abspath(__file__))
with open(os.path.join(HERE, '../protocol.h')) as f:
    TEXT = f.read()
OPS = {n: (int(i), d, f) for n, i, d, f in re.findall(r"X\((\w+), (\d+), '(\w)', \"(\w*)\"\)", TEXT)}
NAMES = {i: n for n, (i, _, _) in OPS.items()}
CONSTANTS = {n: eval(v.replace('u', '')) for n, v in re.findall(r'^#define APXWEB_(\w+) (\(?[0-9][^ /]*(?: << \d+\))?)', TEXT, re.M)}
CONSTANTS.update({n: int(v) for n, v in re.findall(r'APXWEB_(\w+) = (\d+)', TEXT)})
UNDEFINED = type('Undefined', (), {'__repr__': lambda s: 'undefined', '__bool__': lambda s: False})()


def value(v):
    if v is UNDEFINED: return b'\0'
    if v is None: return b'\1'
    if isinstance(v, bool): return b'\3' if v else b'\2'
    if isinstance(v, (int, float)): return b'\4' + struct.pack('<d', v)
    if isinstance(v, datetime.datetime): return b'\5' + struct.pack('<d', v.timestamp() * 1000)
    if isinstance(v, str): return b'\6' + text(v)
    if isinstance(v, (list, tuple)): return b'\7' + struct.pack('<I', len(v)) + b''.join(map(value, v))
    if isinstance(v, dict): return b'\x08' + struct.pack('<I', len(v)) + b''.join(text(k) + value(x) for k, x in v.items())
    raise TypeError(v)


def text(s):
    b = s if isinstance(s, bytes) else s.encode()
    return struct.pack('<I', len(b)) + b


def pack(op, *fields, view=0, id=0):
    number, _, form = OPS[op]
    assert len(form) == len(fields), (op, form, fields)
    out = b''
    for f, v in zip(form, fields):
        if f == 'P': v = [x for pair in (v.items() if isinstance(v, dict) else v) for x in pair]
        out += (struct.pack({'u': '<I', 'i': '<i', 'q': '<Q', 'd': '<d'}[f], v) if f in 'uiqd' else text(v) if f in 'sb'
                else struct.pack('<I', len(v)) + b''.join(map(text, v)) if f in 'LP' else value(v))
    return raw(number, out, view, id)


def raw(number, fields, view=0, id=0):
    return struct.pack('<IHIQ', len(fields) + 14, number, view, id) + fields


class Reader:
    def __init__(self, b): self.b, self.at = b, 0
    def take(self, n):
        if self.at + n > len(self.b): raise ValueError('cut short')
        self.at += n
        return self.b[self.at - n:self.at]
    def num(self, f): return struct.unpack('<' + f, self.take(struct.calcsize('<' + f)))[0]
    def text(self): return self.take(self.num('I')).decode()
    def value(self):
        t = self.take(1)[0]
        if t < 4: return (UNDEFINED, None, False, True)[t]
        if t == 4: return self.num('d')
        if t == 5:
            ms = self.num('d')
            return datetime.datetime.fromtimestamp(ms / 1000, datetime.timezone.utc) if math.isfinite(ms) else 'Invalid Date'
        if t == 6: return self.text()
        if t == 7: return [self.value() for _ in range(self.num('I'))]
        if t == 8: return {self.text(): self.value() for _ in range(self.num('I'))}
        raise ValueError(f'tag {t}')


class Message:
    def __init__(self, op, view, id, fields): self.op, self.view, self.id, self.fields = op, view, id, fields
    def __iter__(self): return iter(self.fields)
    def __getitem__(self, i): return self.fields[i]
    def __repr__(self): return f'{self.op}(view {self.view}, id {self.id}: {", ".join(repr(f)[:200] for f in self.fields)})'


def unpack(b):
    """One whole message without its length."""
    r = Reader(b)
    op, view, id = NAMES[r.num('H')], r.num('I'), r.num('Q')
    fields = []
    for f in OPS[op][2]:
        fields.append(r.num({'u': 'I', 'i': 'i', 'q': 'Q', 'd': 'd'}[f]) if f in 'uiqd' else r.text() if f == 's' else r.take(r.num('I')) if f == 'b'
                      else r.value() if f == 'v' else [r.text() for _ in range(r.num('I'))])
        if f == 'P': fields[-1] = list(zip(fields[-1][::2], fields[-1][1::2]))
    if r.at != len(b): raise ValueError(f'{op}: {len(b) - r.at} bytes too many')
    return Message(op, view, id, fields)
