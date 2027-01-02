"""Writes the headers of MPEG-4 and QuickTime files, and the texts of sounds, for tests: no samples that anything could decode.

    film(tracks, seconds, ...) -> bytes      tracks: video(...) and sound(...)
"""
import struct


def box(kind, *parts):
    body = b"".join(parts)
    return struct.pack(">I", len(body) + 8) + (kind if isinstance(kind, bytes) else kind.encode("latin-1")) + body


def full(kind, version, flags, *parts):
    return box(kind, struct.pack(">I", version << 24 | flags), *parts)


def matrix(a=1, b=0, c=0, d=1, x=0, y=0):
    return struct.pack(">9i", *(int(v * 65536) for v in (a, b, 0, c, d, 0, x, y)), 1 << 30)


def visual(codec, width, height, *more):
    return box(codec, bytes(6), b"\0\1", bytes(16), struct.pack(">HHII", width, height, 72 << 16, 72 << 16), bytes(4), b"\0\1", bytes(32), b"\0\x18\xff\xff", *more)


def esds(kind=0x40):
    return full("esds", 0, 0, b"\x03\x19\0\x01\0", b"\x04\x11", bytes([kind, 0x15]), bytes(11), b"\x05\x02\x12\x10", b"\x06\x01\x02")


def audio(codec, rate, channels, *more, bits=16, version=0, is_float=False, big=True, field=None):
    head = bytes(6) + b"\0\1" + struct.pack(">HHI", version, 0, 0)
    if version == 2:
        head += struct.pack(">HHhHII", 3, 16, -2, 0, 65536, 72) + struct.pack(">dIIIIII", rate, channels, 0x7F000000, bits, is_float | big << 1, 0, 0)
    else:
        head += struct.pack(">HHHHI", channels, bits, 0, 0, rate << 16 if field is None else field) + (bytes(16) if version == 1 else b"")
    return box(codec, head, *more)


def track(kind, entry, number, seconds, scale, step, size, shown=(0, 0), turned=None, before=0, wide=False, group=0, language=0x55C4, tag=None, enabled=True, film_scale=600, tables=True):
    count = round(seconds * scale / step) if tables else 0
    whole = int((seconds + before) * film_scale) if tables else 0
    when = struct.pack(">QQIIQ", 0, 0, number, 0, whole) if wide else struct.pack(">IIIII", 0, 0, number, 0, whole)
    head = full("tkhd", wide, int(enabled), when, bytes(8), struct.pack(">HHhH", 0, group, 256 if kind == "soun" else 0, 0), turned or matrix(), struct.pack(">II", shown[0] << 16, shown[1] << 16))
    long = int(seconds * scale) if tables else 0
    media = full("mdhd", wide, 0, struct.pack(">QQIQ", 0, 0, scale, long) if wide else struct.pack(">IIII", 0, 0, scale, long), struct.pack(">HH", language, 0))
    edits = box("edts", full("elst", 0, 0, struct.pack(">IIiIIiI", 2, int(before * film_scale), -1, 65536, int(seconds * film_scale), 0, 65536))) if before else b""
    table = box("stbl", full("stsd", 0, 0, struct.pack(">I", 1), entry), full("stts", 0, 0, struct.pack(">III", 1, count, step) if count else bytes(4)),
                full("stsz", 0, 0, struct.pack(">II", size if count else 0, count)))
    more = full("elng", 0, 0, tag.encode() + b"\0") if tag else b""
    return box("trak", head, edits, box("mdia", media, full("hdlr", 0, 0, bytes(4), kind.encode(), bytes(13)), more, box("minf", table)))


def overlapping(count, edits):
    """A sound whose `count` samples are all heard at one time, and `edits` parts of two ticks around it, which none of them has its middle in."""
    step, at = 20000, 1 << 30
    table = box("stbl", full("stsd", 0, 0, struct.pack(">I", 1), audio("mp4a", 600, 2, esds())), full("stts", 0, 0, struct.pack(">III", 1, count, step)),
                full("ctts", 1, 0, struct.pack(">I", count), b"".join(struct.pack(">Ii", 1, at - i * step) for i in range(count))),
                full("stsc", 0, 0, struct.pack(">IIII", 1, 1, count, 1)), full("stco", 0, 0, struct.pack(">II", 1, 32)), full("stsz", 0, 0, struct.pack(">II", 1, count)))
    head = full("tkhd", 0, 1, struct.pack(">IIIII", 0, 0, 1, 0, 2 * edits), bytes(8), struct.pack(">HHhH", 0, 0, 256, 0), matrix(), bytes(8))
    media = box("mdia", full("mdhd", 0, 0, struct.pack(">IIII", 0, 0, 600, 1 << 30), struct.pack(">HH", 0x55C4, 0)), full("hdlr", 0, 0, bytes(4), b"soun", bytes(13)), box("minf", table))
    return box("trak", head, box("edts", full("elst", 0, 0, struct.pack(">I", edits), struct.pack(">III", 2, at - 1, 65536) * edits)), media)


def video(codec="avc1", width=64, height=48, number=1, seconds=2, scale=600, step=20, more=(), **k):
    return track("vide", visual(codec, width, height, *more), number, seconds, scale, step, 100, (width, height), **k)


def sound(codec="mp4a", rate=44100, channels=2, number=2, seconds=2, more=None, version=0, bits=16, is_float=False, big=True, field=None, **k):
    return track("soun", audio(codec, rate, channels, *([esds()] if more is None else more), version=version, bits=bits, is_float=is_float, big=big, field=field), number, seconds, rate, 1024, 200, **k)


def locked(kind, codec):
    """An entry's protection: what the codec was before."""
    return [box("sinf", box("frma", codec.encode()), full("schm", 0, 0, b"cbcs", struct.pack(">I", 0x10000)))]


def itunes(**items):
    """Texts as iTunes writes them: itunes(**{"\\xa9nam": "Title"})."""
    values = b"".join(box(k, box("data", struct.pack(">II", 1, 0), v.encode())) for k, v in items.items())
    return box("udta", full("meta", 0, 0, full("hdlr", 0, 0, bytes(4), b"mdir", bytes(13)), box("ilst", values)))


def quicktime(items):
    """Texts as an iPhone writes them, {name: text}."""
    names = b"".join(box("mdta", k.encode()) for k in items)
    values = b"".join(box(struct.pack(">I", i + 1), box("data", struct.pack(">II", 1, 0), v.encode())) for i, v in enumerate(items.values()))
    return box("meta", full("hdlr", 0, 0, bytes(4), b"mdta", bytes(13)), full("keys", 0, 0, struct.pack(">I", len(items)), names), box("ilst", values))


def film(tracks, seconds=2, more=(), wide=False, scale=600, first=None, last=b"", samples=64, before=()):
    whole = int(seconds * scale)
    times = struct.pack(">QQIQ", 0, 0, scale, whole) if wide else struct.pack(">IIII", 0, 0, scale, whole)
    head = full("mvhd", wide, 0, times, struct.pack(">IH", 65536, 256), bytes(10), matrix(), bytes(24), struct.pack(">I", 99))
    return (box("ftyp", b"isom\0\0\2\0isom") if first is None else first) + box("moov", head, *before, *tracks, *more) + last + box("mdat", bytes(samples))


def extends(number=1, step=20, size=100, more=()):
    return box("mvex", *more, full("trex", 0, 0, struct.pack(">IIIII", number, 1, step, size, 0)))


def fragment(number, start, count, lengths=None):
    run = full("trun", 0, 0x100 if lengths else 0, struct.pack(">I", count), struct.pack(f">{count}I", *lengths) if lengths else b"")
    return box("moof", full("mfhd", 0, 0, bytes(4)), box("traf", full("tfhd", 0, 0, struct.pack(">I", number)), full("tfdt", 1, 0, struct.pack(">Q", start)), run)) + box("mdat", bytes(8))


def named(size, count):
    """`count` texts that all use the one name, of that many bytes."""
    one = box(struct.pack(">I", 1), box("data", struct.pack(">II", 1, 0), b"v"))
    return box("meta", full("hdlr", 0, 0, bytes(4), b"mdta", bytes(13)), full("keys", 0, 0, struct.pack(">I", 1), box("mdta", b"k" * size)), box("ilst", one * count))


def nameless(names, count):
    """A list of names and texts that use the last one and are empty."""
    return box("meta", full("hdlr", 0, 0, bytes(4), b"mdta", bytes(13)), full("keys", 0, 0, struct.pack(">I", names), box("mdta") * names), box("ilst", box(struct.pack(">I", names)) * count))


def freeform(size, count):
    """The same of iTunes, whose texts each hold their name."""
    one = box("----", full("mean", 0, 0, b"k" * size), full("name", 0, 0, b"n"), *[box("data", struct.pack(">II", 1, 0), b"v")] * count)
    return box("meta", full("hdlr", 0, 0, bytes(4), b"mdir", bytes(13)), box("ilst", one))


def index(scale, lengths):
    return full("sidx", 0, 0, struct.pack(">IIIIHH", 1, scale, 0, 0, 0, len(lengths)), *(struct.pack(">III", 8, n, 0) for n in lengths))


PNG = b"\x89PNG\r\n\x1a\n and more"


def wav(rate, data, a_second=None):
    form = struct.pack("<HHIIHH", 1, 1, rate, rate * 2 & 0xFFFFFFFF if a_second is None else a_second, 2, 16)
    body = b"WAVEfmt " + struct.pack("<I", 16) + form + b"data" + struct.pack("<I", len(data)) + data
    return b"RIFF" + struct.pack("<I", len(body)) + body


def caf(rate, frames):
    """AAC in packets, with a table that says how many frames count."""
    return (b"caff\0\1\0\0desc" + struct.pack(">Qd4sIIIII", 32, rate, b"aac ", 0, 0, 1024, 1, 0)
            + b"pakt" + struct.pack(">QqqII", 24, 1, frames, 0, 0) + b"data" + struct.pack(">q", -1) + bytes(4000))


def footer(tag):
    """An ID3 tag of version 2.4 with its footer behind it, which its size leaves out."""
    return tag[:5] + bytes([tag[5] | 0x10]) + tag[6:] + b"3DI" + tag[3:5] + bytes([tag[5] | 0x10]) + tag[6:10]


def id3(frames, version=3, flags=0):
    def size(n, safe):
        return bytes(n >> s & 127 for s in (21, 14, 7, 0)) if safe else struct.pack(">I", n)
    body = b""
    for name, data in frames:
        if flags & 0x80 and version == 4:
            data = data.replace(b"\xff", b"\xff\0")
        body += name + (struct.pack(">I", len(data))[1:] if version == 2 else size(len(data), version == 4) + b"\0\0") + data
    body += bytes(20)
    return b"ID3" + bytes([version, 0, flags]) + size(len(body), True) + body


def flac(texts, about=bytes(34)):
    def block(kind, data, last=False):
        return bytes([kind | last << 7]) + struct.pack(">I", len(data))[1:] + data
    words = [f"{k}={v}".encode() for k, v in texts.items()]
    comments = struct.pack("<I", 4) + b"test" + struct.pack("<I", len(words)) + b"".join(struct.pack("<I", len(w)) + w for w in words)
    picture = struct.pack(">II", 3, 9) + b"image/png" + bytes(4) + bytes(16) + struct.pack(">I", len(PNG)) + PNG
    return b"fLaC" + block(0, about) + block(4, comments) + block(6, picture, True)


def crc(data):
    """Of a section of a transport stream (ISO/IEC 13818-1, annex A)."""
    c = 0xFFFFFFFF
    for b in data:
        c ^= b << 24
        for _ in range(8):
            c = (c << 1 ^ 0x04C11DB7 if c & 1 << 31 else c << 1) & 0xFFFFFFFF
    return c.to_bytes(4, "big")


def transport(streams):
    """A transport stream of [(type, PID, [(time in 1/90000 s, bytes)])]."""
    counters, out = {}, []

    def packets(pid, data, begins=True):
        while data or begins:
            some = data[:184]
            data = data[184:]
            n = counters[pid] = counters.get(pid, -1) + 1 & 15
            head = bytes([0x47, (0x40 if begins else 0) | pid >> 8, pid & 255])
            left = 184 - len(some)
            fill = b"" if not left else bytes([left - 1]) + (b"\0" + b"\xff" * (left - 2) if left > 1 else b"")
            out.append(head + bytes([(0x30 if left else 0x10) | n]) + fill + some)
            begins = False

    def section(table, number, body):
        s = bytes([table]) + (0xB000 | len(body) + 9).to_bytes(2, "big") + number.to_bytes(2, "big") + b"\xc1\0\0" + body
        return b"\0" + s + crc(s)

    packets(0, section(0, 1, b"\0\1" + (0xE000 | 4096).to_bytes(2, "big")))
    packets(4096, section(2, 1, (0xE000 | streams[0][1]).to_bytes(2, "big") + b"\xf0\0"
                          + b"".join(bytes([kind]) + (0xE000 | pid).to_bytes(2, "big") + b"\xf0\0" for kind, pid, _ in streams)))
    for at, pid, kind, data in sorted((at, pid, kind, data) for kind, pid, units in streams for at, data in units):
        time = bytes([0x21 | at >> 29 & 14, at >> 22 & 255, 1 | at >> 14 & 254, at >> 7 & 255, 1 | at << 1 & 254])
        body = b"\x80\x80\5" + time + data
        packets(pid, b"\0\0\1" + bytes([0xBD if kind == 0x15 else 0xC0]) + (len(body) & 0xFFFF).to_bytes(2, "big") + body)
    return b"".join(out)


def emsg(seconds, data, scheme=b"https://aomedia.org/emsg/ID3", version=1, lasts=0xFFFFFFFF):
    """The box of an event in a segment, of a clock of 1000 a second."""
    texts, at = scheme + b"\0\0", round(seconds * 1000)
    numbers = (1000).to_bytes(4, "big") + at.to_bytes(8 if version else 4, "big") + lasts.to_bytes(4, "big") + b"\0\0\0\1"
    body = bytes([version, 0, 0, 0]) + (numbers + texts if version else texts + numbers) + data
    return (len(body) + 8).to_bytes(4, "big") + b"emsg" + body


# ---- Music ----
def midi(*tracks, division=480, form=1):
    """A Standard MIDI File of [(ticks since the last event, bytes)]; each track gets its end."""
    def number(v):
        out = [v & 0x7F]
        while v := v >> 7:
            out.insert(0, v & 0x7F | 0x80)
        return bytes(out)

    chunks = [b"".join(number(step) + data for step, data in t) + (b"" if t and t[-1][1][:2] == b"\xff\x2f" else b"\0\xff\x2f\0") for t in tracks]
    return b"MThd" + struct.pack(">IHHH", 6, form, len(tracks), division & 0xFFFF) + b"".join(b"MTrk" + struct.pack(">I", len(c)) + c for c in chunks)


def soundfont(samples, zones, presets=((0, 0),), outside=(), mods=(), outer=()):
    """A SoundFont 2 file: samples [([16 bits], rate, key, loop from, loop to)], zones of its one instrument [[(generator, value)]], where 53 names the sample.
    Modulators are (source, generator, amount, second source): mods has a list for each zone, outer those of every preset."""
    def riff(name, body):
        return name + struct.pack("<I", len(body)) + body + b"\0" * (len(body) & 1)

    def generators(all_):
        return b"".join(struct.pack("<HH", g, v & 0xFFFF) for g, v in all_)

    def modulators(all_):
        return b"".join(struct.pack("<HHhHH", *m, 0) for m in all_)

    mods = [*mods, *[()] * (len(zones) - len(mods))]
    data, shdr = b"", b""
    for i, (values, rate, key, a, b) in enumerate(samples):
        at = len(data) // 2
        data += struct.pack(f"<{len(values)}h", *values) + b"\0" * 92
        shdr += struct.pack("<20sIIIIIBbHH", b"sample", at, at + len(values), at + a, at + b, rate, key, 0, 0, 1)
    shdr += struct.pack("<20sIIIIIBbHH", b"EOS", 0, 0, 0, 0, 0, 0, 0, 0, 0)
    phdr = b"".join(struct.pack("<20sHHHIII", b"preset", p, bank, i, 0, 0, 0) for i, (bank, p) in enumerate(presets)) + struct.pack("<20sHHHIII", b"EOP", 0, 0, len(presets), 0, 0, 0)
    own = [*outside, (41, 0)]
    pbag = b"".join(struct.pack("<HH", i * len(own), i * len(outer)) for i in range(len(presets) + 1))
    ibag, count, more = b"", 0, 0
    for z, m in zip(zones, mods):
        ibag += struct.pack("<HH", count, more)
        count, more = count + len(z), more + len(m)
    ibag += struct.pack("<HH", count, more)
    hydra = [(b"phdr", phdr), (b"pbag", pbag), (b"pmod", modulators(list(outer) * len(presets)) + bytes(10)), (b"pgen", generators(own * len(presets)) + bytes(4)),
             (b"inst", struct.pack("<20sH", b"one", 0) + struct.pack("<20sH", b"EOI", len(zones))), (b"ibag", ibag), (b"imod", b"".join(modulators(m) for m in mods) + bytes(10)),
             (b"igen", b"".join(generators(z) for z in zones) + bytes(4)), (b"shdr", shdr)]
    body = b"sfbk" + riff(b"LIST", b"INFO" + riff(b"ifil", struct.pack("<HH", 2, 4))) + riff(b"LIST", b"sdta" + riff(b"smpl", data)) + riff(b"LIST", b"pdta" + b"".join(riff(n, d) for n, d in hydra))
    return b"RIFF" + struct.pack("<I", len(body)) + body
