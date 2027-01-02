#!/usr/bin/env python3
"""Checks the readers of asset catalogs and nibs (frameworks/UIKit/resources/Apx*.c), of GIF, PNG and APNG files
(frameworks/ImageIO/*.c) and of films' headers (frameworks/System/AVFoundation/MediaFile.c) on generated files, whole and damaged.

Builds them for this machine with address and undefined-behaviour sanitizers, so it needs only a C compiler, zlib's
header and Python: no arm64 and no frameworks. The same readers without sanitizers show what the costliest small files
cost.

    tests/resources.py [MUTATIONS]
"""

import os
import pathlib
import re
import resource
import struct
import subprocess
import sys
import tempfile
import zlib

HERE = pathlib.Path(__file__).resolve().parent
KIT = HERE.parent / "frameworks/UIKit/resources"
IMAGES = HERE.parent / "frameworks/ImageIO"
MEDIA = HERE.parent / "frameworks/System/AVFoundation"
sys.path.insert(0, str(HERE / "tools"))
import make_car  # noqa: E402
import make_media as mm  # noqa: E402
import make_nib  # noqa: E402
import make_picture as mp  # noqa: E402

failed = 0


def check(what, ok, detail=""):
    global failed
    if not ok:
        failed += 1
        print(f"FAIL {what}: {detail}")


def photo(w, h, seed=0):
    return make_car.picture(
        w, h, lambda x, y: ((x * 7 + seed) & 255, (y * 5) & 255, (x * y + seed) & 255, 255 - (x + y) % 90)
    )


def flat(w, h, seed=0):
    return make_car.picture(
        w, h, lambda x, y: [(255, 0, 0, 255), (0, 200, 90, 128), (0, 0, 0, 0)][((x + seed) // 5 + y // 7) % 3]
    )


def catalogs(folder):
    """[(file, {(name, scale, idiom, dark): (picture, words of its description)})]"""
    c, want = make_car.Catalog(), {}
    for i, method in enumerate(make_car.METHODS):
        for chunks in (None, 9):
            if method == "rle" and chunks:
                continue
            if method == "deepmap2-raw":  # of gray alone
                gray = make_car.picture(37, 29, lambda x, y: (x * 6, x * 6, x * 6, 255 - y))
                c.image(f"{method}-{chunks}", gray, scale=2, method=method, chunks=chunks, gray=True)
                want[f"{method}-{chunks}", 2, 1, 0] = gray, "GA8"
                continue
            pic = (flat if "palette" in method or method == "rle" else photo)(37, 29, i)
            name = f"{method}-{chunks}"
            c.image(name, pic, scale=2, method=method, chunks=chunks)
            want[name, 2, 1, 0] = pic, "37x29 scale 2 ARGB mode 2"
    big = photo(300, 280)
    c.image("big", big, scale=3)
    want["big", 1, 1, 0] = big, "scale 3"
    variants = {k: flat(20, 20, n) for n, k in enumerate(["1", "2", "3", "dark", "pad"])}
    for s in (1, 2, 3):
        c.image("choice", variants[str(s)], scale=s)
    c.image("choice", variants["dark"], scale=2, dark=True)
    c.image("choice", variants["pad"], scale=2, idiom="pad")
    want["choice", 1, 1, 0] = variants["1"], "scale 1"
    want["choice", 2, 1, 0] = variants["2"], "scale 2"
    want["choice", 3, 1, 0] = variants["3"], "scale 3"
    want["choice", 3, 1, 1] = variants["dark"], "scale 2"
    want["choice", 2, 2, 0] = variants["pad"], "scale 2"
    c.image("caps", flat(24, 16), scale=2, caps=(3, 5, 4, 6), mode="template")
    want["caps", 2, 1, 0] = flat(24, 16), "mode 1 caps 3 5 4 6 tile 0"
    c.image("tiles", flat(24, 16), scale=2, caps=(0, 5, 0, 6), tile=True, mode="original", align=(1, 2, 3, 4))
    want["tiles", 2, 1, 0] = flat(24, 16), "mode 0 caps 0 5 0 6 tile 1 align 1 2 3 4"
    gray = make_car.picture(33, 9, lambda x, y: (x * 7, x * 7, x * 7, 255 - y))
    c.image("gray", gray, scale=2, gray=True)
    want["gray", 2, 1, 0] = gray, "GA8"
    c.color("accent", (1, .5, .25, 1), dark=(.25, .5, 1, .5))
    c.data("text", b"{\"a\": 1}" * 40, "public.json", packed=True)
    c.data("plain", b"as it is", "public.text")
    c.file("doc", b"%PDF-1.4 not really", "PDF")
    (folder / "a.car").write_bytes(c.bytes())
    # Enough names for trees with several leaves.
    many, more = make_car.Catalog(page=256), {}
    for i in range(120):
        pic = flat(4, 4, i % 3)
        many.image(f"n{i}", pic, scale=1, method="raw")
        more[f"n{i}", 1, 1, 0] = pic, "4x4"
    (folder / "b.car").write_bytes(many.bytes())
    return [(folder / "a.car", want), (folder / "b.car", {k: more[k] for k in list(more)[::17]})]


def nibs(folder):
    n = make_nib
    title = n.label("Hello", (10, 20, 100, 30))
    root = n.view((0, 0, 393, 852), [title, n.button("Go", (0, 90, 80, 40)), n.switch(True)], autolayout=True)
    root.values["UIViewAutolayoutConstraints"] = n.pin(title, n.safe_area(root), top=8, bottom=None)
    nib = (
        n.Nib([root])
        .outlet("title", title)
        .attribute(title, "layer.cornerRadius", 4.5)
        .describe(title, label="Greeting")
    )
    nib.vary(title, "hidden", {(0, 0): 0, (2, 2): 1})
    folder.joinpath("a.nib").write_bytes(nib.data())
    board = n.Storyboard("Main", "nav")
    one = board.scene("one", n.controller("First"), n.view((0, 0, 393, 852), [title]))
    one.segue("Show", "two", "next", source=title)
    board.scene("two", n.controller("Second"), n.table((0, 0, 393, 852)))
    board.container("nav", "UINavigationController", [one])
    board.write(folder)
    return [folder / "a.nib", *sorted((folder / "Main.storyboardc").glob("*.nib"))]


def shown(path):
    """What the Python reader finds, in the driver's words."""
    f = make_nib.read(path.read_bytes())
    out = []
    for i in range(len(f.objects)):
        out.append(f"#{i} {f.name(i)}")
        for key, kind, v in f.of(i):
            if kind == make_nib.DATA:
                h = 2166136261
                for byte in v:
                    h = ((h ^ byte) * 16777619) & 0xFFFFFFFF
                v = f"{len(v)} {h:08x}"
            elif kind == make_nib.OBJECT:
                v = f"#{v}"
            elif kind in (make_nib.FLOAT, make_nib.DOUBLE):
                v = f"{v:g}"
            else:
                v = {make_nib.FALSE: 0, make_nib.TRUE: 1, make_nib.NIL: 0}.get(kind, v)
            out.append(f"  {key} {kind} {v}")
    return "\n".join(out)


def pictures():
    """[(name, file, start of the driver's words, BGRA of all frames, difference allowed for a byte)]"""
    seed, out = 1, []

    def noise(w, h, n):
        nonlocal seed
        rows = []
        for _ in range(h):
            row = []
            for _ in range(w):
                seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF
                row.append((seed >> 12) % n)
            rows.append(row)
        return rows

    def rgba(w, h, clear=False):
        return [[(*v[k : k + 3], v[k + 3] if clear else 255) for k in range(0, w * 4, 4)] for v in noise(w * 4, h, 256)]

    def gif(name, w, h, frames, words, colours=None, **k):
        out.append((name, mp.gif(w, h, frames, colours, **k), words, mp.gif_shows(w, h, frames, colours), 0))

    colours = [(i * 7 & 255, i * 13 & 255, 255 - i, 255) for i in range(256)]
    full = noise(130, 90, 256)  # more codes than the table holds
    for clears in (True, False):
        gif(
            f"gif, table {'cleared' if clears else 'kept'}",
            130,
            90,
            [dict(rows=full, clears=clears)],
            "130x90 loops -1 frames 1: 0",
            colours,
        )
    for h in (1, 2, 3, 4, 5, 7, 8, 9, 17):
        gif(
            f"gif, interlaced {h}",
            5,
            h,
            [dict(rows=noise(5, h, 4), interlaced=True, most=1)],
            f"5x{h} loops -1 frames 1: 0",
            colours[:4],
        )
    gif(
        "gif, disposal",
        12,
        9,
        [
            dict(rows=noise(12, 9, 8), delay=10),
            dict(rows=noise(5, 4, 8), x=2, y=1, clear=3, dispose=2, delay=2),
            dict(rows=noise(4, 4, 8), x=9, y=7, dispose=1),  # goes over the edges
            dict(rows=noise(6, 6, 8), x=1, y=2, clear=0, dispose=3, delay=65535),
            dict(rows=noise(3, 3, 16), colours=colours[100:116], x=12, y=0, dispose=2),  # beside the picture
            dict(rows=noise(2, 2, 8), clear=1),
        ],
        "12x9 loops 3 frames 6: 0.1 0.02 0 655.35 0 0",
        colours[:8],
        loops=3,
    )
    gif(
        "gif, no end",
        3,
        3,
        [dict(rows=noise(3, 3, 2), colours=colours[:2])] * 2,
        "3x3 loops 0 frames 2: 0 0",
        loops=0,
        end=b"",
    )
    # Rows 0, 8 and 4 of an interlaced frame came, no others; then all is cleared.
    came = dict(rows=[[1 if y in (0, 4, 8) else 3] * 4 for y in range(12)], clear=3)
    rest = [dict(rows=[[3] * 4] * 12, clear=3, dispose=2), dict(rows=[[2]])]
    part = mp.gif_frame(**came, interlaced=True, least=2, data=mp.lzw([1] * 12, 2))
    file, shows = mp.gif(4, 12, [part, *rest], colours[:4]), mp.gif_shows(4, 12, [came, *rest], colours[:4])
    out.append(("gif, interlaced, three rows of it", file, "4x12 loops -1 frames 3: 0 0 0", shows, 0))
    first = [dict(rows=noise(4, 4, 8), delay=7)]
    out.append(
        (
            "gif, comment",
            mp.gif(4, 4, [b"\x21\xfe" + mp.blocks(b"hello" * 99), *first], colours[:8]),
            "4x4 loops -1 frames 1: 0.07",
            mp.gif_shows(4, 4, first, colours[:8]),
            0,
        )
    )

    for kind, depths in {0: (1, 2, 4, 8, 16), 2: (8, 16), 3: (1, 2, 4, 8), 4: (8, 16), 6: (8, 16)}.items():
        for depth in depths:
            for interlaced in (False, True):
                n, top = mp.CHANNELS[kind], 1 << depth
                rows = [
                    [tuple(v[k : k + n]) if n > 1 else v[k] for k in range(0, len(v), n)]
                    for v in noise(19 * n, 13, top)
                ]
                own = [(*c[:3], i * 37 & 255) for i, c in enumerate(colours[:top])] if kind == 3 else None
                clear = (rows[2][3] if n > 1 else (rows[2][3],)) if kind in (0, 2) else None
                out.append(
                    (
                        f"png kind {kind} depth {depth}{' interlaced' * interlaced}",
                        mp.png(rows, depth, kind, interlaced, own, clear, pieces=3),
                        "19x13 loops -1 frames 1: 0",
                        mp.png_shows(rows, depth, kind, own, clear),
                        0,
                    )
                )
    for w, h in ((1, 1), (3, 5), (5, 1), (8, 2)):
        rows = rgba(w, h, True)
        out.append(
            (
                f"png {w}x{h} interlaced",
                mp.png(rows, interlaced=True),
                f"{w}x{h} loops -1 frames 1: 0",
                mp.png_shows(rows),
                0,
            )
        )
    for kind, interlaced in ((2, False), (6, False), (6, True)):
        rows = rgba(19, 13, kind == 6)
        out.append(
            (
                f"png of an app, kind {kind}{' interlaced' * interlaced}",
                mp.crushed(rows, kind, interlaced),
                "19x13 loops -1 frames 1: 0",
                mp.png_shows(rows),
                0,
            )
        )
    frames = [
        dict(rows=rgba(14, 11), delay=100, dispose=2),
        dict(rows=rgba(5, 6, True), x=3, y=2, delay=20, blend=1),
        dict(rows=rgba(7, 3, True), x=7, y=8, dispose=2, blend=1),
        dict(rows=rgba(4, 4, True), x=0, y=0, dispose=1, blend=0, under=0, delay=50),
        dict(rows=rgba(14, 11, True), blend=1),
    ]
    out.append(
        (
            "apng",
            mp.apng(14, 11, frames, 7),
            "14x11 animated loops 7 frames 5: 0.1 0.02 0 0.5 0",
            mp.apng_shows(14, 11, frames),
            1,
        )
    )
    out.append(
        (
            "apng, another first picture",
            mp.apng(14, 11, frames, hidden=rgba(14, 11)),
            "14x11 animated loops 0 frames 5",
            mp.apng_shows(14, 11, frames),
            1,
        )
    )
    # What stays, goes and is cleared in many places: first one side of the whole picture and then what is next to it.
    places, all = [], (0, 0, 16, 12)
    for side, next in (
        ((0, 5, 16, 7), (0, 3, 16, 2)),
        ((0, 0, 16, 7), (0, 7, 16, 2)),
        ((9, 0, 7, 12), (7, 0, 2, 12)),
        ((0, 0, 7, 12), (7, 0, 2, 12)),
    ):
        for (x, y, w, h), how in ((all, 0), (side, 1), (next, 1), ((0, 0, 1, 1), 2)):
            places.append((dict(x=x, y=y, dispose=how), w, h, 1))
    for whole, x, y, w, h, how in noise(6, 50, 1 << 12):
        x, y = (0, 0) if whole % 4 == 0 else (x % 16, y % 12)
        w, h = (16, 12) if whole % 4 == 0 else (1 + w % (16 - x), 1 + h % (12 - y))
        places.append((dict(x=x, y=y, dispose=how % 3), w, h, how // 3 % 2))
    frames = [dict(p, rows=noise(w, h, 8), clear=3 if some else None, interlaced=h % 2) for p, w, h, some in places]
    for f in frames:
        f["dispose"] += f["dispose"] > 0  # 2 clears in a GIF
    gif("gif, many places", 16, 12, frames, "16x12 loops -1 frames 66: 0", colours[:8])
    frames = [dict(p, rows=rgba(w, h, True), blend=some) for p, w, h, some in places]
    shows = mp.apng_shows(16, 12, frames)
    out.append(("apng, many places", mp.apng(16, 12, frames), "16x12 animated loops 0 frames 66: 0", shows, 0))
    return out


# Playlists by RFC 8216 and transport streams: what is read of them.
STREAMS = [
    ("main.m3u8", [
            "master 0 segments 0 s, 0 maps, 0 keys, 0 renditions independent target 0 begin nan",
            "  ts.m3u8 90000/80000 160x96 25 avc1.64000a,mp4a.40.2",
            "  parts.m3u8 190000/-1 160x96 0 avc1.64000a,mp4a.40.2",
        ]),
    ("mixed.m3u8", [
            "media 3 segments 2.4 s, 0 maps, 0 keys, 0 renditions ended target 1 begin nan",
            "  0 turn 0 ts0.ts 0+0 at 0 for 1 map -1",
            "  1 turn 0 ts1.ts 0+0 at 1 for 1 map -1",
            "  2 turn 1 other.ts 0+0 at 2 for 0.4 map -1",
        ]),
    ("whole.m3u8", [
            "media 3 segments 3 s, 0 maps, 0 keys, 0 renditions ended target 1 begin 1.5",
            "  0 turn 0 whole.ts 0+9588 at 0 for 1 map -1",
            "  1 turn 0 whole.ts 9588+9024 at 1 for 1 map -1",
            "  2 turn 0 whole.ts 18612+9400 at 2 for 1 map -1",
        ]),
    ("parts.m3u8", [
            "media 3 segments 3 s, 1 maps, 0 keys, 0 renditions ended target 1 begin nan",
            "  0 turn 0 part0.m4s 0+0 at 0 for 1 map 0",
            "  1 turn 0 part1.m4s 0+0 at 1 for 1 map 0",
            "  2 turn 0 part2.m4s 0+0 at 2 for 1 map 0",
        ]),
    ("ts0.ts", [
            "avc1 type 1b pid 256: 25 packets from 133200, 160x96, 0 Hz 0 channels",
            "mp4a type f pid 257: 3 packets from 131110, 0x0, 44100 Hz 1 channels",
            "25 pictures, 1 keys, 1859 bytes, 264",
        ]),
    ("whole.ts", [
            "avc1 type 1b pid 256: 75 packets from 133200, 160x96, 0 Hz 0 channels",
            "mp4a type f pid 257: 9 packets from 131110, 0x0, 44100 Hz 1 channels",
            "75 pictures, 3 keys, 4288 bytes, 62",
        ]),
    ("other.ts", [
            "avc1 type 1b pid 256: 10 packets from 126000, 160x96, 0 Hz 0 channels",
            "10 pictures, 1 keys, 1260 bytes, 663",
        ]),
    (
        b"\xef\xbb\xbf#EXTM3U\r\n#EXT-X-TARGETDURATION:4\r\n#EXT-X-MEDIA-SEQUENCE:7\r\n#EXT-X-DISCONTINUITY-SEQUENCE:3\r\n#EXT-X-START:TIME-OFFSET=-8.5,PRECISE=YES\r\n"
        b'#EXT-X-KEY:METHOD=AES-128,URI="a,b=c",IV=0xAB01\r\n#EXTINF:3.96,a title, with a comma\r\none.ts  \r\n#EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://x",KEYFORMAT="com.apple"\r\n'
        b"#EXT-X-GAP\r\n#EXT-X-UNKNOWN:1\r\n#EXTINF:4\r\ntwo.ts\r\n#EXT-X-KEY:METHOD=NONE\r\n#EXT-X-DISCONTINUITY\r\n#EXTINF:nonsense\r\nthree.ts",
        [
            "media 3 segments 7.96 s, 0 maps, 3 keys, 0 renditions target 4 begin -8.5",
            "  7 turn 3 one.ts 0+0 at 0 for 3.96 map -1 key 1 a,b=c iv 1 00..01",
            "  8 turn 3 two.ts 0+0 at 3.96 for 4 map -1 key 2 skd://x iv 0 00..00 missing",
            "  9 turn 4 three.ts 0+0 at 7.96 for 0 map -1",
        ],
    ),
    (
        b'#EXTM3U\n#EXT-X-MAP:URI="open"\n#EXT-X-KEY:METHOD=AES-128,URI="k1",IV=0x1\n#EXTINF:1,\na\n#EXT-X-MAP:URI="shut",BYTERANGE="5@6"\n#EXT-X-KEY:METHOD=AES-128,URI="k2"\n'
        b"#EXTINF:1,\nb\n#EXT-X-KEY:METHOD=NONE\n#EXTINF:1,\nc\n",
        [
            "media 3 segments 3 s, 2 maps, 3 keys, 0 renditions target 0 begin nan",
            "  0 turn 0 a 0+0 at 0 for 1 map 0 key 1 k1 iv 1 00..01",
            "  1 turn 0 b 0+0 at 1 for 1 map 1 locked by k1 key 1 k2 iv 0 00..00",
            "  2 turn 0 c 0+0 at 2 for 1 map 1 locked by k1",
        ],
    ),
    (
        b'#EXTM3U\n#EXT-X-DEFINE:NAME="host",VALUE="//far/a"\n#EXT-X-DEFINE:NAME="tail",VALUE=""\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="g",NAME="Deutsch",LANGUAGE="de",DEFAULT=YES,URI="{$host}/de"\n'
        b'#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="t",NAME="{x",URI="t"\n#EXT-X-STREAM-INF:BANDWIDTH=1,AUDIO="g"\n{$host}/v{$tail}{$tail}.m3u8',
        [
            "master 0 segments 0 s, 0 maps, 0 keys, 2 renditions target 0 begin nan",
            "  //far/a/v.m3u8 1/-1 0x0 0 -",
            "  Deutsch of g: de //far/a/de first",
            "  {x of t: - t",
        ],
    ),
    (  # dates: the second segment says it, so the first one is of a time before that; a leap day, a zone, and what is no date
        b'#EXTM3U\n#EXTINF:2,\na\n#EXT-X-PROGRAM-DATE-TIME:2024-02-29T23:59:59.500+01:00\n#EXTINF:3,\nb\n#EXTINF:1,\nc\n#EXT-X-PROGRAM-DATE-TIME:2024-13-01T00:00:00Z\n'
        b'#EXT-X-DATERANGE:ID="one",CLASS="ad",START-DATE="2024-02-29T23:00:00Z",DURATION=1.5,X-A="b,c",X-N=0xFF\n'
        b'#EXT-X-DATERANGE:ID="two",CLASS="ad",START-DATE="1970-01-01T00:00:10Z",END-ON-NEXT=YES,PLANNED-DURATION=3\n#EXT-X-DATERANGE:CLASS="nobody"\n',
        [
            "media 3 segments 6 s, 0 maps, 0 keys, 0 renditions target 0 begin nan",
            "  0 turn 0 a 0+0 at 0 for 2 map -1",
            "  1 turn 0 b 0+0 at 2 for 3 map -1",
            "  2 turn 0 c 0+0 at 5 for 1 map -1",
            "  0 is of 1709247597.500",
            "  1 is of 1709247599.500",
            "  2 is of 1709247602.500",
            "  dates one of ad: 1709247600.000..1709247601.500 planned nan X-A=b,c text X-N=0xFF",
            "  dates two of ad: 10.000..nan planned 3 until the next",
        ],
    ),
    (b"#EXTM3U\n#EXT-X-DEFINE:NAME=\"a\",VALUE=\"b\"\n#EXTINF:1,\n{$c}.ts\n", ["no playlist"]),
    (
        mm.transport([(0x0F, 257, [(9000, b"\xff\xf1\x50\x40\x01\x7f\xfc" + bytes(4))]), (0x15, 258, [(9000, mm.id3([(b"TIT2", b"\3Now")], 4)), (54000, b"ID3" + bytes(400))])]),
        [
            "mp4a type f pid 257: 1 packets from 9000, 0x0, 44100 Hz 1 channels",
            "? type 15 pid 258: 0 packets from -1, 0x0, 0 Hz 0 channels",
            "note at 9000: 44 bytes",
            "note at 54000: 403 bytes",
            "0 pictures, 0 keys, 0 bytes, 672",
        ],
    ),
    (b"#EXTM3U", [
            "media 0 segments 0 s, 0 maps, 0 keys, 0 renditions target 0 begin nan",
        ]),
]


def films():
    """[(name, file, what the driver says of it)]: what a line has to begin or end with."""
    avc = [mm.box("avcC", b"\1\x42\0\x1e\xff")]
    both = mm.film([mm.video(more=avc), mm.sound(language=0x15C7, tag="en-GB")], more=[mm.itunes(**{"\xa9nam": "Ein Film"})])
    turned = mm.video(more=avc, turned=mm.matrix(0, 1, -1, 0, 48, 0))
    pieces = mm.film([mm.video(tables=False)], 0, [mm.extends()], last=mm.fragment(1, 0, 30) + mm.fragment(1, 600, 3, [20, 20, 5]))
    return [
        ("two tracks", both, ["vide avc1 id 1 1200/600 start 0 for 2 samples 60 of 6000 bytes, least 20 64x48 coded 64x48 turn 1 0 0 1 0 0 avcC 5",
                              "soun mp4a id 2 88200/44100 start 0 for 2 samples 86 of 17200 bytes, least 1024 44100 Hz 2 channels 16 bits big object 40 esds 31 in eng",
                              "text )nam  type 1 Ein Film", "2 s"]),
        ("a turned one with long times", mm.film([turned], wide=True), ["vide avc1 id 1 1200/600 start 0 for 2 samples 60 of 6000 bytes, least 20 64x48 coded 64x48 turn 0 1 -1 0 48 0 avcC 5", "2 s"]),
        ("long times in a track, and a late start", mm.film([mm.video(wide=True, before=0.5)], 2.5), ["vide avc1 id 1 1200/600 start 0.5 for 2.5 samples 60 of 6000 bytes, least 20 64x48 coded 64x48 turn 1 0 0 1 0 0 - 0", "2.5 s"]),
        ("QuickTime without a brand", mm.film([mm.sound("sowt", more=(), version=1)], first=b""), ["soun sowt id 2 88200/44100 start 0 for 2 samples 86 of 17200 bytes, least 1024 44100 Hz 2 channels 16 bits object 0 - 0", "2 s"]),
        ("QuickTime's esds in a wave box", mm.film([mm.sound(more=[mm.box("wave", mm.box("frma", b"mp4a"), mm.esds())], version=1)]),
         ["soun mp4a id 2 88200/44100 start 0 for 2 samples 86 of 17200 bytes, least 1024 44100 Hz 2 channels 16 bits big object 40 esds 31", "2 s"]),
        ("QuickTime's third sound", mm.film([mm.sound("lpcm", 96000, 6, more=(), version=2, bits=24, big=False)]),
         ["soun lpcm id 2 192000/96000 start 0 for 2 samples 188 of 37600 bytes, least 1024 96000 Hz 6 channels 24 bits object 0 - 0", "2 s"]),
        ("a rate that is too large for its field", mm.film([mm.sound(rate=96000, field=0)]),
         ["soun mp4a id 2 192000/96000 start 0 for 2 samples 188 of 37600 bytes, least 1024 96000 Hz 2 channels 16 bits big object 40 esds 31", "2 s"]),
        ("locked", mm.film([mm.video("encv", more=avc + mm.locked("vide", "hvc1"))]), ["vide hvc1 locked id 1 1200/600 start 0 for 2 samples 60 of 6000 bytes, least 20 64x48 coded 64x48 turn 1 0 0 1 0 0 avcC 5", "2 s"]),
        ("texts of an iPhone", mm.film([], more=[mm.quicktime({"com.apple.quicktime.make": "Nobody", "com.apple.quicktime.title": "At sea"})]),
         ["text - com.apple.quicktime.make type 1 Nobody", "text - com.apple.quicktime.title type 1 At sea", "2 s"]),
        ("in pieces", pieces, ["vide avc1 id 1 645/600 start 0 for 1.075 samples 33 of 3300 bytes, least 5 64x48 coded 64x48 turn 1 0 0 1 0 0 - 0", "1.075 s in pieces"]),
        ("in pieces, which are described before the tracks", mm.film([mm.video(tables=False)], 0, before=[mm.extends()], last=mm.fragment(1, 0, 30)),
         ["vide avc1 id 1 600/600 start 0 for 1 samples 30 of 3000 bytes, least 20 64x48 coded 64x48 turn 1 0 0 1 0 0 - 0", "1 s in pieces"]),
        ("names that are too long", mm.film([], more=[mm.named(1025, 1), mm.freeform(1025, 1), mm.named(3, 1)]), ["text - kkk type 1 v", "2 s"]),
        ("in pieces, with an index", mm.film([mm.video(tables=False)], 0, [mm.extends()], last=mm.index(1000, [1500, 2500]) + mm.fragment(1, 0, 30)),
         ["vide avc1 id 1 0/600 start 0 for 4 samples 0 of 0 bytes, least 0 64x48 coded 64x48 turn 1 0 0 1 0 0 - 0", "4 s in pieces"]),
        ("ID3 2.3", mm.id3([(b"TIT2", b"\0Caf\xe9\0"), (b"TPE1", b"\1" + "Größe 𝄞".encode("utf-16")), (b"TXXX", b"\0a\0b"), (b"COMM", b"\0engwhat\0A note"),
                             (b"APIC", b"\0image/png\0\3front\0" + mm.PNG)]),
         ["text TIT2  type 1 Café", "text TPE1  type 1 Größe 𝄞", "text TXXX  type 1 b", "text COMM  type 1 A note", "text APIC  type 14 ", "0 s"]),
        ("ID3 2.4, unsynchronised", mm.id3([(b"TALB", b"\3" + "Älbum".encode()), (b"APIC", b"\0image/jpeg\0\3\0\xff\xd8\xff" + b"\xff\0" * 4)], 4, 0x80),
         ["text TALB  type 1 Älbum", "text APIC  type 13 ", "0 s"]),
        ("ID3 2.2", mm.id3([(b"TT2", b"\2\0O\0l\0d"), (b"PIC", b"\0PNG\3\0" + mm.PNG)], 2), ["text TIT2  type 1 Old", "text APIC  type 14 ", "0 s"]),
        ("FLAC", mm.flac({"title": "One=Two", "ARTIST": "Someone"}), ["text - TITLE type 1 One=Two", "text - ARTIST type 1 Someone", "text APIC  type 14 ", "0 s"]),
        ("FLAC behind an ID3 tag with a footer", mm.footer(mm.id3([(b"TIT2", b"\3One")], 4)) + mm.flac({"title": "Two"}),
         ["text TIT2  type 1 One", "text - TITLE type 1 Two", "text APIC  type 14 ", "0 s"]),
        ("cut off behind its headers", both[:-40], None),
        ("cut off in its headers", both[:200], ["no film: 2"]),
        ("a text", b"This is no film at all, and it never was.", ["no film: 1"]),
        ("nothing", b"", ["no film: 2"]),
        ("headers that promise 4 GB", mm.box("ftyp", b"isom") + b"\xff\xff\xff\xf0moov" + bytes(99), ["no film: 2"]),
    ]


def dear():
    """[(name, film, tracks, texts)]: small ones that ask for much memory or time. Within MOST_FILM all the same."""
    empty, frame = mm.box("free"), mm.box("traf", mm.full("tfhd", 0, 0, struct.pack(">I", 1)))
    still = mm.video(tables=False)
    return [
        ("one name of 8 MB for 500 texts", mm.film([mm.sound()], more=[mm.named(8 << 20, 500)]), 1, 0),
        ("one name of 8 MB for 500 values", mm.film([mm.sound()], more=[mm.freeform(8 << 20, 500)]), 1, 0),
        ("thousands of lists of texts", mm.film([mm.sound()], more=[mm.nameless(5000, 500)] * 1000), 1, 0),
        ("many fragments, many boxes about them", mm.film([still], 0, [mm.extends(more=[empty] * (1 << 18))], last=mm.box("moof", frame * (1 << 17))), 1, 0),
        ("many fragments behind large headers", mm.film([still], 0, [empty * (1 << 18), mm.extends()], last=mm.box("moof") * 99000), 1, 0),
    ]


def hostile():
    """[(name, file)]: what a random change seldom makes. Nothing may be read or written out of place."""
    one, two, out = [[0]], [(255, 0, 0, 255), (0, 255, 0, 255)], []
    lots = 65535

    def gif(name, *frames, w=8, h=8, **k):
        out.append(("gif, " + name, mp.gif(w, h, frames, two, **k)))

    for w, h in ((0, 0), (0, 8), (8, 0), (lots, lots), (lots, 1), (1, lots)):
        gif(f"canvas {w}x{h}", dict(rows=one), dict(rows=one, dispose=3), dict(rows=one), w=w, h=h)
        for x, y in ((0, 0), (7, 7), (8, 8), (lots, lots)):
            for dispose in (2, 3):
                gif(
                    f"frame {w}x{h} at {x},{y} disposal {dispose}",
                    dict(rows=[[0, 1] * 4] * 8),
                    dict(rows=[[0] * 9] * 9, w=w, h=h, x=x, y=y, dispose=dispose),
                    dict(rows=[[0] * 9] * 9, w=w, h=h, x=x, y=y, interlaced=True),
                )
    streams = {
        "a code beyond the table": mp.codes([256, 1, 2, 300, 2], 9),
        "the next code first": mp.codes([256, 258, 258], 9),
        "the next code before any": mp.codes([258, 258], 9),
        "no clear code": mp.codes([1, 2, 258, 259], 9),
        "only clear codes": mp.codes([256] * 500, 9),
        "only the end": mp.codes([257], 9),
        "the longest strings": mp.flood(4),
        "ones": b"\xff" * 3000,
        "zeros": bytes(3000),
        "nothing": b"",
    }
    for name, data in streams.items():
        for least in (0, 1, 2, 7, 8, 9, 11, 12, 255):
            frame = dict(rows=one, data=data, w=200, h=200, delay=1)
            file = mp.gif(200, 200, [dict(rows=one), mp.gif_frame(least=least or 8, **frame), dict(rows=one)], two)
            if not least:  # gif_frame() has 0 for "not given"
                at = file.index(b"\x08" + mp.blocks(data), 40)
                file = file[:at] + b"\0" + file[at + 1 :]
            out.append((f"gif, {name}, codes of {least} bits", file))
    whole = mp.gif(
        8, 8, [dict(rows=[[0, 1] * 4] * 8, colours=[*two, *two], dispose=3), dict(rows=one, x=3)], two, loops=2
    )
    out += [(f"gif, {n} bytes of it", whole[:n]) for n in range(len(whole))]
    gif("a block longer than the file", mp.gif_frame(one)[:-4] + b"\xff\1", end=b"")
    gif("extensions", b"\x21\xf9\x04\xff", b"\x21\xff\x0bNETSCAPE2.0", end=b"")
    gif(
        "odd extensions",
        b"\x21\xf9\xff" + bytes(255) + b"\0",
        b"\x21\xf9\0",
        b"\x21\xff\x0bNETSCAPE2.0\0",
        b"\0\0\0\x21\0\0",
        dict(rows=one),
    )

    row, chunk, header = zlib.compress(bytes([0] + [9] * 32) * 8), mp.chunk, mp.SIGNATURE + mp.ihdr(8, 8)
    end, many = chunk(b"IEND"), 0xFFFFFFFF

    def png(name, *chunks, header=header):
        out.append(("png, " + name, header + b"".join(chunks)))

    for w, h in (
        (0, 0),
        (0, 8),
        (8, 0),
        (many, many),
        (1 << 16, 1 << 16),
        (1 << 31, 2),
        (lots, lots),
        (lots, 1),
        (1, lots),
        (1 << 30, 4),
    ):
        for depth, kind in ((8, 6), (16, 6), (1, 0)):
            png(
                f"{w}x{h} depth {depth}",
                chunk(b"IDAT", row),
                end,
                header=mp.SIGNATURE + mp.ihdr(w, h, depth, kind, w == lots),
            )
    for depth, kind in ((0, 0), (3, 0), (255, 6), (16, 3), (4, 2), (8, 1), (8, 5), (8, 7), (8, 255)):
        png(f"depth {depth} kind {kind}", chunk(b"IDAT", row), end, header=mp.SIGNATURE + mp.ihdr(8, 8, depth, kind))
    movie = chunk(b"acTL", struct.pack(">II", 3, 0))
    frame = lambda n, *a, **k: mp.fctl(n, *(a or (8, 8)), **k)  # noqa: E731
    more = lambda n, data=row: chunk(b"fdAT", struct.pack(">I", n) + data)  # noqa: E731
    for name in (b"IDAT", b"PLTE", b"tRNS", b"acTL", b"fcTL", b"fdAT", b"IEND", b"tEXt"):
        for length in (0, 1, 3, 4, 7, 8, 25, 26, 0x7FFFFFFF, 1 << 31, many - 11, many - 7, many):
            body = (row * 8)[: length if length < 100 else 60]
            png(
                f"{name.decode()} of {length} bytes",
                movie,
                frame(0),
                chunk(name, body, length),
                chunk(b"IDAT", row),
                frame(1),
                more(2),
                end,
            )
            png(f"{name.decode()} of {length} bytes first", chunk(name, body, length), chunk(b"IDAT", row), end)
    for filter in (4, 5, 255):
        png(f"filter {filter}", chunk(b"IDAT", zlib.compress(bytes([filter] + [255] * 32) * 8)), end)
    colours = mp.SIGNATURE + mp.ihdr(8, 8, 8, 3)
    png("colours that are not there", chunk(b"IDAT", row), end, header=colours)
    png(
        "colours that are not all there",
        chunk(b"PLTE", bytes(7)),
        chunk(b"tRNS", b"\1" * 999),
        chunk(b"IDAT", row),
        end,
        header=colours,
    )
    png(
        "too many colours",
        chunk(b"tRNS", b"\1" * 999),
        chunk(b"PLTE", bytes(3000)),
        chunk(b"IDAT", row),
        end,
        header=colours,
    )
    own, rows = lambda n=4: chunk(b"CgBI", b"P\0 \6", n), chunk(b"IDAT", row[2:-4])  # noqa: E731
    first = lambda *a: mp.SIGNATURE + own() + mp.ihdr(8, 8, *a)  # noqa: E731
    for n in (0, 3, 5, 25, 70, 0x7FFFFFFF, many - 11, many - 7, many):
        png(f"Xcode's chunk says {n} bytes", mp.ihdr(8, 8), rows, end, header=mp.SIGNATURE + own(n))
    png("Xcode's chunk twice", mp.ihdr(8, 8), rows, end, header=mp.SIGNATURE + own() * 2)
    png("Xcode's chunk after the header", own(), rows, end)
    for depth, kind in ((1, 0), (8, 0), (4, 3), (8, 3), (8, 4), (16, 2), (16, 6), (8, 5)):
        png(f"Xcode's chunk, depth {depth} kind {kind}", rows, end, header=first(depth, kind))
    out += [(f"png of an app, {n} bytes of it", (first() + rows + end)[:n]) for n in range(8, len(first() + rows) + 12)]
    zeros = zlib.compress(bytes(4 << 20), 9)
    png("4 MB for 8 rows", chunk(b"IDAT", zeros), end)
    png(
        "4 MB for each of 200 frames",
        movie,
        frame(0),
        chunk(b"IDAT", zeros),
        *(f for i in range(1, 400, 2) for f in (frame(i, 1, 1), more(i + 1, zeros))),
        end,
    )
    png("empty blocks", chunk(b"IDAT", b"\x78\1" + b"\0\0\0\xff\xff" * 100000), end)
    png("a dictionary", chunk(b"IDAT", b"\x78\x20\0\0\0\1" + row[2:]), end)
    for x, y, w, h in (
        (0, 0, 0, 0),
        (0, 0, 9, 8),
        (0, 0, 8, 9),
        (1, 0, 8, 8),
        (8, 8, 1, 1),
        (many, 0, 1, 1),
        (many, many, 2, 2),
        (0, 0, many, many),
        (7, 7, 1, 1),
        (1 << 31, 0, 1 << 31, 1),
    ):
        png(
            f"frame {w}x{h} at {x},{y}",
            movie,
            frame(0),
            chunk(b"IDAT", row),
            frame(1, w, h, x, y, dispose=2, blend=1),
            more(2),
            frame(3),
            more(4),
            end,
        )
        png(
            f"first frame {w}x{h} at {x},{y}",
            movie,
            frame(0, w, h, x, y, dispose=1),
            chunk(b"IDAT", row),
            frame(1),
            more(2),
            end,
        )
    png("data before its frame", movie, more(0), chunk(b"IDAT", row), more(1), frame(2), more(3), end)
    png(
        "frames without data",
        movie,
        *(frame(i) for i in range(99)),
        chunk(b"IDAT", row),
        *(frame(i) for i in range(99)),
        end,
    )
    png("the animation after the picture", chunk(b"IDAT", row), movie, frame(0), more(1), frame(2), more(3), end)
    png(
        "the numbers mixed up",
        movie,
        frame(9, dispose=255, blend=255),
        chunk(b"IDAT", row),
        more(3),
        frame(1),
        more(0),
        more(0),
        chunk(b"IDAT", row),
        movie,
        end,
    )
    whole = header + movie + frame(0) + chunk(b"IDAT", row) + frame(1, 2, 3, 4, 5, blend=1, dispose=2) + more(2) + end
    out += [(f"png, {n} bytes of it", whole[:n]) for n in range(len(whole))]
    return out


def costly():
    """[(name, file, frames in it, frames to play, how often the last one has to be asked for)]: small files that ask
    for as much as one can. Each within MOST until the last one was asked for once."""
    one, two, chunk = [[0]], [(255, 0, 0, 255), (0, 255, 0, 255)], mp.chunk
    side, movie = 10000, chunk(b"acTL", struct.pack(">II", 9, 0))
    head = mp.SIGNATURE + mp.ihdr(side, side, 16)
    zeros = zlib.compress(bytes((side * 8 + 1) * side), 9)
    data = mp.flood(side * side // 3839 + 1)
    flood, beside = (mp.gif_frame(one, data=data, least=8, w=side - x, h=side, x=x) for x in (0, 1))
    screen = mp.gif_frame(one, data=mp.flood(1920 * 1080 // 3839 + 1), least=8, w=1920, h=1080)
    first, last = dict(rows=one), dict(rows=one, x=side - 1, y=side - 1)
    most = lambda w: mp.gif_frame(one, w=w, h=side, x=1, dispose=2)  # noqa: E731
    # Of one row each, or of all of them in one bit a pixel.
    row, bits = zlib.compress(bytes(side * 4 + 1)), zlib.compress(bytes((side // 8 + 1) * side), 9)

    def apng(n, w, x, data, blend, *a, first=row):
        rest = (mp.fctl(i, w, side, x, blend=blend) + chunk(b"fdAT", bytes(4) + data) for i in range(1, n))
        start = mp.SIGNATURE + mp.ihdr(side, side, *a) + movie + mp.fctl(0, side, side) + chunk(b"IDAT", first)
        return start + b"".join(rest) + chunk(b"IEND")

    return [
        (
            "gif, thousands that clear all but one pixel",
            mp.gif(side, side, [first, beside] + [most(side - 1)] * 5000, two),
            5002,
            0,
            1,
        ),
        ("apng, thousands in the place of all", apng(5000, side, 0, row, 0), 5000, 0, 1),
        ("apng, eight whole ones in the place of all", apng(8, side, 0, bits, 0, 1, 0, first=bits), 8, 0, 1),
        ("apng, thousands in the place of most", apng(5000, side - 1, 1, row, 0), 5000, 0, 1),
        (
            "gif, thirty that clear what is between two corners",
            mp.gif(side, side, [first, last] + [most(side - 2)] * 30 + [first], two),
            33,
            0,
            2,
        ),
        (
            "apng, thirty in the place of what is between two columns",
            apng(30, side - 2, 1, row, 0, 1, 0, first=bits),
            30,
            0,
            2,
        ),
        ("gif, 24 whole ones of the largest size", mp.gif(side, side, [flood] * 24, two), 24, 0, 2),
        ("apng, eight whole ones over each other", apng(8, side, 0, bits, 1, 1, 0, first=bits), 8, 0, 2),
        ("gif, 300 whole ones as large as a screen", mp.gif(1920, 1080, [screen] * 300, two), 300, 0, 1),
        ("gif, one of the largest size", mp.gif(side, side, [dict(rows=one)] * 9, two), 9, 1, 1),
        ("gif, many of the largest size", mp.gif(side, side, [dict(rows=one, dispose=3)] * 99, two), 99, 3, 1),
        ("gif, many of the largest size, the last one", mp.gif(side, side, [dict(rows=one)] * 99, two), 99, 0, 1),
        ("gif, 1 MB that draws one pixel, 24 times", mp.gif(1, 1, [flood] * 24, two), 24, 24, 1),
        ("gif, 1 MB beside one column", mp.gif(1, 9999, [flood] * 24, two), 24, 24, 1),
        ("gif, thousands of frames", mp.gif(200, 100, [dict(rows=one)] * 10001, two), 10001, 10001, 1),
        ("png, one of the largest size, cut off", head + chunk(b"IDAT", zeros)[:-5], 1, 1, 1),
        (
            "apng, many of the largest size",
            head
            + movie
            + mp.fctl(0, side, side, dispose=2)
            + chunk(b"IDAT", zeros)
            + b"".join(
                mp.fctl(i, side, side, dispose=2, blend=1) + chunk(b"fdAT", bytes(4) + zeros) for i in range(1, 5)
            ),
            5,
            1,
            1,
        ),
        (
            "apng, many of one pixel in the largest size",
            head
            + movie
            + mp.fctl(0, 1, 1)
            + chunk(b"IDAT", zlib.compress(bytes(9)))
            + b"".join(
                mp.fctl(i, 1, 1, dispose=2) + chunk(b"fdAT", bytes(4) + zlib.compress(bytes(9))) for i in range(1, 99)
            ),
            99,
            3,
            1,
        ),
        (
            "apng, far more than memory",
            mp.SIGNATURE
            + mp.ihdr(1 << 30, 1 << 30, 16)
            + movie
            + mp.fctl(0, 1, 1)
            + chunk(b"IDAT", zlib.compress(bytes(9)))
            + chunk(b"IEND"),
            1,
            1,
            0,
        ),
    ]


MOST = (
    800,
    15000,
    100,
)  # MB (two pictures of the largest size that is drawn), ms of CPU for the frames, for finding out which there are


MOST_FILM = (400, 5000)  # MB, ms of CPU: without the limits in the reader it is 4000 MB, or a minute and more


def webps():
    """A picture with alpha, and a moving one of three frames; what they show is libwebp's to say, which is not here."""

    def chunk(name, body):
        return name + struct.pack("<I", len(body)) + body + b"\0" * (len(body) % 2)

    def three(*v):
        return b"".join(struct.pack("<I", x)[:3] for x in v)

    def lossless(w, h):
        return chunk(b"VP8L", b"\x2f" + struct.pack("<I", w - 1 | h - 1 << 14 | 1 << 28) + bytes(7))

    def file(flags, *chunks):
        body = b"WEBP" + chunk(b"VP8X", bytes([flags, 0, 0, 0]) + three(8, 6)) + b"".join(chunks)
        return b"RIFF" + struct.pack("<I", len(body)) + body

    def frame(x, y, w, h, ms, flags):
        return chunk(b"ANMF", three(x // 2, y // 2, w - 1, h - 1, ms) + bytes([flags]) + lossless(w, h))

    lossy = b"\x10\x02\x00\x9d\x01\x2a" + struct.pack("<HH", 9, 7) + bytes(20)
    yield file(0x10, chunk(b"ALPH", bytes(9)), chunk(b"VP8 ", lossy))
    yield file(0x12, chunk(b"ANIM", bytes(4) + b"\3\0"), frame(0, 0, 9, 7, 40, 0), frame(2, 4, 3, 3, 120, 1), frame(4, 0, 5, 6, 500, 2))


def main():
    count = int(sys.argv[1]) if len(sys.argv) > 1 else 1500
    with tempfile.TemporaryDirectory() as t:
        t = pathlib.Path(t)
        exe = t / "resources_fuzz"
        cc = os.environ.get("CC") or (
            "clang" if subprocess.run(["which", "clang"], stdout=subprocess.DEVNULL).returncode == 0 else "cc"
        )
        sources = [
            "-I",
            HERE.parent / "frameworks",
            HERE / "resources_fuzz.c",
            KIT / "ApxCar.c",
            KIT / "ApxCompress.c",
            KIT / "ApxNib.c",
            IMAGES / "Movie.c",
            IMAGES / "Gif.c",
            IMAGES / "Png.c",
            IMAGES / "Flat.c",
            IMAGES / "Webp.c",
            # Not KernelLanguage.c: it reads an app's own program, and GCC does not have its vectors.
            *sorted(p for p in (HERE.parent / "frameworks/CoreImage").glob("*.c") if p.name != "KernelLanguage.c"),
            MEDIA / "MediaFile.c",
            MEDIA / "MediaTags.c",
            MEDIA / "MediaSamples.c",
            MEDIA / "Playlist.c",
            MEDIA / "Transport.c",
            MEDIA.parent / "AVFAudio/MidiFile.c",
            MEDIA.parent / "AVFAudio/Synth.c",
        ]
        libraries = ["-lm", "-lz", *(f"-Wl,--wrap={f}" for f in ("malloc", "calloc", "realloc", "inflateInit2_"))]
        subprocess.run(
            [
                cc,
                "-g",
                "-O1",
                "-std=gnu11",
                "-Wall",
                "-Wextra",
                "-Wno-multichar",
                "-Wno-four-char-constants",
                "-fsanitize=address,undefined",
                "-fno-sanitize-recover=undefined",
                "-DAPX_REPLAY=100",
                *sources,
                "-o",
                exe,
                *libraries,
            ],
            check=True,
        )
        subprocess.run([cc, "-O2", "-std=gnu11", *sources, "-o", t / "plain", *libraries], check=True)

        def run(*args, exe=exe, what=None):
            r = subprocess.run(
                [exe, *map(str, args)],
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
                errors="replace",
                env={
                    **os.environ,
                    "ASAN_OPTIONS": f"detect_leaks={int(args[0] == 'fuzz')}",
                    "UBSAN_OPTIONS": "exitcode=99",
                },
            )
            if r.returncode not in (0, 1) or "Sanitizer" in r.stdout:
                check(what or " ".join(map(str, args[:2])), False, r.stdout[-2500:] or f"exit {r.returncode}")
            return r.returncode, r.stdout.strip()

        out, images = t / "out", 0
        files = catalogs(t)
        for path, want in files:
            for (name, scale, idiom, dark), (pic, words) in want.items():
                code, text = run("pixels", path, name, scale, idiom, dark, out)
                same = code == 0 and out.read_bytes() == b"".join(pic.rows)
                check(
                    f"image {name}@{scale} idiom {idiom} dark {dark}",
                    same and all(w in text for w in re.split(r" (?=[a-z]+ \d)", words)),
                    text if code or same else "other pixels: " + text,
                )
                images += 1
        car = files[0][0]
        for name, body, uti in (("text", b"{\"a\": 1}" * 40, "public.json"), ("plain", b"as it is", "public.text")):
            code, text = run("data", car, name, out)
            check(f"data {name}", code == 0 and text == uti and out.read_bytes() == body, text)
        _, text = run("car", car)
        check(
            "colour",
            "accent @3 idiom 1 dark 0" in text
            and "space 1: 1.000 0.500 0.250 1.000" in text
            and "space 1: 0.250 0.500 1.000 0.500" in text,
            text[-600:],
        )
        written = nibs(t)
        for path in written:
            _, text = run("nib", path)
            check(f"nib {path.name}", text == shown(path), text[:600])
        parsed = []
        for seed, some in enumerate([[f for f, _ in files], written]):
            parsed.append(run("fuzz", seed + 1, count, *some)[1])
        for bad in (
            b"",
            b"BOMStore",
            b"NIBArchive",
            b"BOMStore" + struct.pack(">6I", 1, 9, 32, 0xFFFFFFFF, 32, 0xFFFFFFFF),
        ):
            (t / "bad").write_bytes(bad)
            check("a short file", run("car", t / "bad")[0] == 1 and run("nib", t / "bad")[0] == 1)

        def shows(what, path, words, want, near=0):
            out.write_bytes(b"")
            code, text = run("picture", path, 10000, out, what=what)
            got = out.read_bytes()
            same = got == want or (len(got) == len(want) and all(abs(a - b) <= near for a, b in zip(got, want)))
            check(
                what, code == 0 and text.startswith(words) and same, text if code or same else "other pixels: " + text
            )
            full, says = re.search(r"\| opaque (\d*), says (\d*)", text + "| opaque 0, says 1").groups()
            check(what + ", opaque", all(a >= b for a, b in zip(full, says)), text)
            check(what + ", whole", text.endswith(says), text)
            return says

        drawn, whole = pictures(), []
        opaque = {
            "gif, interlaced 5": "1",
            "gif, disposal": "110000",
            "png kind 2 depth 8": "0",
            "png kind 6 depth 8": "0",
            "png of an app, kind 2": "1",
            "png of an app, kind 6": "0",
            "apng": "00000",
            "gif, no end": "11",
        }
        for i, (name, file, words, want, near) in enumerate(drawn):
            path = t / f"{i}.image"
            path.write_bytes(file)
            whole.append(path)
            says = shows(name, path, words, want, near)
            check(name + ", which frames are opaque", says == opaque.get(name, says), says)
            if name in (
                "gif, disposal",
                "apng",
            ):  # as the encoders write them: the colours are few, or a PNG keeps them all
                run("rewrite", path, name[-3:] if near else "gif", t / "again")
                shows(name + ", written again", t / "again", words, want, near)
            if name in ("gif, disposal", "apng", "png kind 6 depth 8", "png of an app, kind 6 interlaced"):
                code, text = run("noroom", path, what=name + ", no memory")
                check(name + ", no memory", code == 0 and int(text) > 10, text)
        # A file that is cut off: the rows that came, and nothing for the others. Not compressed, so that it is known
        # which those are.
        rows = [[(x * 9, y * 9, 99, 255) for x in range(20)] for y in range(25)]
        head, want = mp.SIGNATURE + mp.ihdr(20, 25), mp.png_shows(rows)
        file = head + mp.chunk(b"IDAT", zlib.compress(mp.raw(rows), 0))
        for k in (1, 2, 12, 25):
            for more in (-1, 0, 1):
                (t / "cut").write_bytes(file[: len(head) + 8 + 7 + 81 * k + more])  # 8: the chunk's head, 7: zlib's
                out.write_bytes(b"")
                run("picture", t / "cut", 1, out)
                have = k - (more < 0)
                check(
                    f"png, cut {more} bytes after row {k}",
                    out.read_bytes() == (want[: 80 * have] + bytes(80 * (25 - have)) if have else b""),
                )
        shot = []
        for i, (name, file, want) in enumerate(films()):
            path = t / f"{i}.film"
            path.write_bytes(file)
            code, text = run("film", path, what=name)
            check(f"film, {name}", text.splitlines() == want if want else code == 0, text)
            shot += [path] if not code else []
        clips = HERE.parent / "apps" / "CheckVideo" / "Resources"
        for name, want in {
            "numbers.mp4": "track 1: 75 samples, 3 keys, reorder 2, from 1024",
            "pieces.mp4": "track 1: 50 samples, 2 keys, reorder 2, from 0",
            "live.mp4": "track 1: 10 samples, 1 keys, reorder 0, from 0",
            "tone.m4a": "track 1: 45 samples, 45 keys, reorder 0, from 1024",
            "parts.mp4": "track 1: 39 samples, 3 keys, reorder 2, from 16384",
            "parts.m4a": "track 1: 23 samples, 23 keys, reorder 0, from 1024",
            "within.m4a": "track 1: 23 samples, 23 keys, reorder 0, from 2088",
        }.items():
            code, text = run("samples", clips / name)
            check(f"samples of {name}", text == want, text)
            shot.append(clips / name)
        parsed.append(run("fuzz", 4, count, *shot)[1])
        streams = []
        for i, (name, want) in enumerate(STREAMS):
            path = clips / "hls" / name if isinstance(name, str) else t / f"{i}.m3u8"
            if not isinstance(name, str):
                path.write_bytes(name)
            code, text = run("stream", path)
            check(f"stream {path.name}", text.splitlines() == want, text)
            streams.append(path)
        # Beginnings of names without an end, and many long names that differ in their last letters. CPU time, of which a busy machine takes no more.
        names = [b"n" * 247 + b"%03d" % i for i in range(256)]
        for name, file in (
            ("a line full of names that do not end", b'#EXTM3U\n#EXT-X-DEFINE:NAME="a",VALUE="b"\n#EXTINF:1,\n' + b"{$" * 8_000_000 + b"\n"),
            ("many long names", b"#EXTM3U\n" + b"".join(b'#EXT-X-DEFINE:NAME="%s",VALUE="b"\n' % x for x in names) + b"#EXTINF:1,\n" + (b"{$%s}" % names[0]) * 40_000 + b"\n"),
            ("a name that is too long", b'#EXTM3U\n#EXT-X-DEFINE:NAME="' + b"n" * 1000 + b'",VALUE="b"\n#EXTINF:1,\na\n'),
        ):
            (t / "bad").write_bytes(file)
            before = resource.getrusage(resource.RUSAGE_CHILDREN).ru_utime
            code, text = run("stream", t / "bad", exe=t / "plain", what=name)
            spent = resource.getrusage(resource.RUSAGE_CHILDREN).ru_utime - before
            check(f"stream, {name}", spent < 5 and (code == 1) == ("too long" in name), f"{spent:.1f} s of CPU, {text[:100]}")
        damaged = run("fuzz", 5, count * 4, *streams)[1]
        tunes = []
        tone = [(-1) ** (i // 50) * 9000 for i in range(400)]
        zones = [[(43, 0 | 63 << 8), (54, 1), (53, 0)], [(43, 64 | 127 << 8), (8, 9000), (53, 0)]]
        for name, file, want in (
            ("a song", mm.midi([(0, b"\xff\x51\x03\x07\xa1\x20")], [(0, b"\x90\x45\x64"), (240, b"\x45\x00"), (0, b"\xf0\x02\x01\xf7")]), "format 1 tracks 2 division 480"),
            ("a bank", mm.soundfont([(tone, 44100, 60, 0, 400)], zones, ((0, 0), (128, 0))), "2 presets\nbank 0: 2 zones, sounds\nbank 128: 2 zones, sounds"),
            ("a bank with modulators", mm.soundfont([(tone, 44100, 60, 0, 400)], [[*z[:-1], (5, 300), (7, 900), (9, 200), (10, 2400), (11, -900), (13, 60), z[-1]] for z in zones], ((0, 0), (128, 0)), (),
                                                    [[(0x81, 22, 3000, 0)], [(0x0D, 8, -3000, 0x8A), (0x20A, 52, 700, 0)]], [(0x81, 22, 900, 0)]), "bank 128: 2 zones, sounds"),
        ):
            tunes.append(t / name.replace(" ", ""))
            tunes[-1].write_bytes(file)
            code, text = run("music", tunes[-1])
            check(name, code == 0 and want in text, text)
        tuned = run("fuzz", 8, count * 2, *tunes)[1]
        for name, file, tracks, words in dear():
            (t / "bad").write_bytes(file)
            code, text = run("filmcost", t / "bad", exe=t / "plain", what=name)
            cost = [int(x) for x in text.split()] if code == 0 else [0] * 4
            check(name, cost[2:] == [tracks, words] and all(a <= b for a, b in zip(cost, MOST_FILM)), f"{len(file)} bytes cost {text}, at most {MOST_FILM}")
        (t / "bad").write_bytes(mm.film([mm.overlapping(50000, 300000)], samples=60000))
        began = resource.getrusage(resource.RUSAGE_CHILDREN).ru_utime
        code, text = run("samples", t / "bad", exe=t / "plain")
        spent = resource.getrusage(resource.RUSAGE_CHILDREN).ru_utime - began
        check("many parts of overlapping sounds", code == 0 and text.startswith("track 1: 50000 samples") and spent < 5, f"{spent:.1f} s of CPU, {text[:100]}")
        bad = hostile()
        for name, file in bad:
            (t / "bad").write_bytes(file)
            run("picture", t / "bad", 60, os.devnull, what=name)
        for name, file, frames, play, asks in costly():
            (t / "bad").write_bytes(file)
            code, text = run("cost", t / "bad", play, exe=t / "plain", what=name)
            *cost, there, asked = map(int, text.split()) if code == 0 else (0, 0, 0, 0, 0)
            check(
                name,
                there == frames and asked == asks and all(a <= b for a, b in zip(cost, MOST)),
                f"{len(file)} bytes with {there} frames cost {cost}, at most {MOST}; asked {asked} times, not {asks}",
            )
        for i, file in enumerate(webps()):
            whole.append(t / f"{i}.webp")
            whole[-1].write_bytes(file)
            code, text = run("picture", whole[-1], 60, os.devnull)
            check(f"webp {i}", code == 0 and text.startswith(("9x7 loops -1 frames 1: 0", "9x7 animated loops 3 frames 3: 0.04 0.12 0.5")[i]), text)
        parsed.append(run("fuzz", 3, count // 2, *whole)[1])  # there are many, and each is drawn several times
        flat = run("flat", 6, count // 4, what="TIFF and BMP files")[1]
        codes = run("codes", 7, count // 4, what="barcodes")[1]
    if failed:
        sys.exit(f"resources: {failed} failed")
    print(f"resources: {images} images, {len(written)} nibs, damaged catalogs: {parsed[0]}, damaged nibs: {parsed[1]}")
    print(f"pictures: {len(drawn)}, hostile ones: {len(bad)}, damaged ones: {parsed[3]}")
    print(f"films: {len(shot)}, damaged ones: {parsed[2]}")
    print(f"songs and sound banks: {tuned}")
    print(f"TIFF and BMP: {flat}; barcodes: {codes}")
    print(f"streams: {len(streams)}, damaged ones: {damaged}")


if __name__ == "__main__":
    main()
