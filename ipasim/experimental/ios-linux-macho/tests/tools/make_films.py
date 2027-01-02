#!/usr/bin/env python3
"""Makes the clips of apps/CheckVideo with ffmpeg (libx264, libx265 and aac in it), out of pictures that are drawn here, so they are ours.

They are in the repository, as the image that builds the app has no ffmpeg. A picture is 160x96: its upper half says its number, eight squares for
the bits from the highest on, white for 1; the lower half is red, green, blue and a grey of 128.
"""
import pathlib
import struct
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parents[2]
OUT = HERE / "apps" / "CheckVideo" / "Resources"
MORE = HERE / "tests" / "films"  # for tests/video.py alone
W, H = 160, 96
LOWER = [(255, 0, 0), (0, 255, 0), (0, 0, 255), (128, 128, 128)]


def picture(n):
    upper = b"".join((b"\xff" if n >> (7 - x // 20) & 1 else b"\0") * 3 for x in range(W))
    lower = b"".join(bytes(LOWER[x // 40]) for x in range(W))
    return upper * (H // 2) + lower * (H // 2)


def ffmpeg(*args, data=None):
    subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-fflags", "+bitexact", *map(str, args)], input=data, check=True)


def film(name, count, *options, rate=25, codec="libx264"):
    exact = ["-flags:v", "+bitexact", "-map_metadata", "-1"]
    ffmpeg("-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", rate, "-i", "-", *exact, "-c:v", codec, "-preset", "veryslow", *options, OUT / name,
           data=b"".join(map(picture, range(count))))


def colours(matrix, full=False):
    """What the stream says, and what ffmpeg makes of our RGB."""
    name = {"bt709": "bt709", "bt601": "smpte170m"}[matrix]
    return ["-vf", f"scale=out_color_matrix={matrix}:out_range={'full' if full else 'limited'}:flags=accurate_rnd+full_chroma_int,format=yuv420p",
            "-colorspace", name, "-color_primaries", name, "-color_trc", name, "-color_range", "pc" if full else "tv"]


def boxes(data, at, end):
    while at < end:
        n = int.from_bytes(data[at : at + 4], "big")
        yield bytes(data[at + 4 : at + 8]), at, at + n
        at += n


def inside(data, path, at=0, end=None):
    """The places of the boxes on the way to one, the outermost first; stsd and the entry in it have more before their boxes."""
    end = end or len(data)
    skip = {b"stsd": 8, b"avc1": 78}
    for kind, a, b in boxes(data, at, end):
        if kind == path[0]:
            return [(a, b)] + (inside(data, path[1:], a + 8 + skip.get(kind, 0), b) if path[1:] else [])
    raise KeyError(path)


def clean_aperture(name, to, w, h, dx, dy):
    """The same film with a clap box: the middle of the w x h that count is dx, dy from the middle of the picture. Its header is at the end."""
    data = bytearray((OUT / name).read_bytes())
    box = struct.pack(">I4s8i", 40, b"clap", w, 1, h, 1, dx, 1, dy, 1)
    way = inside(data, [b"moov", b"trak", b"mdia", b"minf", b"stbl", b"stsd", b"avc1"])
    for a, _ in way:
        data[a : a + 4] = (int.from_bytes(data[a : a + 4], "big") + len(box)).to_bytes(4, "big")
    data[way[-1][1] : way[-1][1]] = box
    kind, a, _ = next(b for b in boxes(data, *(lambda t: (t[-1][0] + 8, t[-1][1]))(inside(data, [b"moov", b"trak"]))) if b[0] == b"tkhd")
    data[a + 84 : a + 92] = struct.pack(">II", w << 16, h << 16)
    (OUT / to).write_bytes(data)


def track(data, kind=b"vide"):
    """The place of that track's box."""
    for name, a, b in boxes(data, *(lambda t: (t[-1][0] + 8, t[-1][1]))(inside(data, [b"moov"]))):
        if name == b"trak" and data[inside(data, [b"mdia", b"hdlr"], a + 8, b)[-1][0] + 16 :][:4] == kind:
            return a, b
    raise KeyError(kind)


def table(data, path, kind=b"vide"):
    """The places of the boxes on the way from the film's to one of a track, the outermost first."""
    a, b = track(data, kind)
    return [inside(data, [b"moov"])[0], (a, b)] + inside(data, path, a + 8, b)


STBL = [b"mdia", b"minf", b"stbl"]


def replace(data, way, content):
    """Other content for the last box of a way. The header has to be at the end of the file, so that no sample moves."""
    a, b = way[-1]
    for outer, _ in way:
        data[outer : outer + 4] = (int.from_bytes(data[outer : outer + 4], "big") + len(content) - (b - a - 8)).to_bytes(4, "big")
    data[a + 8 : b] = content


def edited(name, to, edits, kind=b"vide"):
    """The same film with another edit list: (how long in thousandths, from where in the track's timescale, or -1 for nothing, and 0 if it stands)."""
    data = bytearray((OUT / name).read_bytes())
    replace(data, table(data, [b"edts", b"elst"], kind), struct.pack(">II", 0, len(edits)) + b"".join(struct.pack(">Iii", n, at, (speed or [1])[0] << 16) for n, at, *speed in edits))
    a = table(data, [b"tkhd"], kind)[-1][0]
    data[a + 28 : a + 32] = struct.pack(">I", sum(e[0] for e in edits))
    a = inside(data, [b"moov", b"mvhd"])[-1][0]
    data[a + 24 : a + 28] = struct.pack(">I", sum(e[0] for e in edits))
    (OUT / to).write_bytes(data)


def rubbish(data, a, b):
    for i in range(a, b):
        data[i] = i * 7 & 255


def streams():
    """The numbers and a tone for HTTP Live Streaming, in segments of a second: as transport streams, open and locked, and as MPEG-4."""
    to = OUT / "hls"
    to.mkdir(exist_ok=True)
    key = bytes(range(16))
    (to / "key.bin").write_bytes(key)
    with tempfile.TemporaryDirectory() as t:
        t = pathlib.Path(t)
        (t / "info").write_text(f"key.bin\n{to / 'key.bin'}\n")
        both = ["-i", OUT / "numbers.mp4", "-f", "lavfi", "-i", "sine=440:r=44100:d=3", "-map", "0:v", "-map", "1:a", "-c:v", "copy", "-c:a", "aac", "-b:a", "24k",
                "-map_metadata", "-1", "-flags:a", "+bitexact", "-f", "hls", "-hls_time", 1, "-hls_playlist_type", "vod"]
        ffmpeg(*both, "-hls_segment_filename", to / "ts%d.ts", to / "ts.m3u8")
        ffmpeg(*both, "-hls_key_info_file", t / "info", "-hls_segment_filename", to / "locked%d.ts", to / "locked.m3u8")
        ffmpeg(*both, "-hls_segment_type", "fmp4", "-hls_segment_filename", to / "part%d.m4s", to / "parts.m3u8")
        ffmpeg("-i", OUT / "live.mp4", "-c", "copy", "-map_metadata", "-1", "-f", "mpegts", to / "other.ts")
    # Another film goes on behind a discontinuity, and one file has all segments.
    (to / "mixed.m3u8").write_text("#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:1\n#EXTINF:1,\nts0.ts\n#EXTINF:1,\nts1.ts\n"
                                   "#EXT-X-DISCONTINUITY\n#EXTINF:0.4,\nother.ts\n#EXT-X-ENDLIST\n")
    whole, text = b"", "#EXTM3U\n#EXT-X-VERSION:4\n#EXT-X-TARGETDURATION:1\n#EXT-X-START:TIME-OFFSET=1.5\n"
    for i in range(3):
        one = (to / f"ts{i}.ts").read_bytes()
        text += f"#EXTINF:1,\n#EXT-X-BYTERANGE:{len(one)}{'@0' if not i else ''}\nwhole.ts\n"
        whole += one
    (to / "whole.ts").write_bytes(whole)
    (to / "whole.m3u8").write_text(text + "#EXT-X-ENDLIST\n")
    (to / "main.m3u8").write_text(
        "#EXTM3U\n#EXT-X-INDEPENDENT-SEGMENTS\n"
        '#EXT-X-STREAM-INF:BANDWIDTH=90000,AVERAGE-BANDWIDTH=80000,CODECS="avc1.64000a,mp4a.40.2",RESOLUTION=160x96,FRAME-RATE=25.000\nts.m3u8\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=190000,CODECS="avc1.64000a,mp4a.40.2",RESOLUTION=160x96\nparts.m3u8\n')


def several():  # made of other clips, without ffmpeg
    first = 1024
    # Nothing, numbers 30 to 39, 5 to 9, nothing, and 60 that stands.
    edited("numbers.mp4", "parts.mp4", [(200, -1), (400, first + 30 * 512), (200, first + 5 * 512), (200, -1), (200, first + 60 * 512, 0)])
    edited("tone.m4a", "parts.m4a", [(300, first), (200, -1), (250, first + 22050)], b"soun")
    edited("tone.m4a", "within.m4a", [(300, first + 1064), (200, -1), (250, first + 22050)], b"soun")  # it begins within a packet


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    MORE.mkdir(parents=True, exist_ok=True)
    for old in [*OUT.rglob("*"), *MORE.iterdir()]:
        if old.is_file():
            old.unlink()
    small = ["-crf", "18", "-g", "25", "-bf", "0"]
    ordered = ["-crf", "18", "-g", "25", "-bf", "3", "-x264-params", "b-adapt=0:open-gop=0"]
    film("numbers.mp4", 75, *ordered, *colours("bt601"))
    film("pieces.mp4", 50, *ordered, *colours("bt601"), "-movflags", "+frag_keyframe+empty_moov+default_base_moof")
    film("live.mp4", 10, *small, *colours("bt601"))
    film("hd.mp4", 2, *small, *colours("bt709"))
    film("full.mp4", 2, *small, *colours("bt601", True))
    film("unsaid.mp4", 2, *small, "-vf", colours("bt601")[1])
    ffmpeg("-display_rotation", "270", "-i", OUT / "live.mp4", "-c", "copy", "-fflags", "+bitexact", OUT / "turned.mov")
    clean_aperture("live.mp4", "cut.mp4", 80, 48, -40, 24)  # the red and the green
    film("hevc.mp4", 10, "-crf", "18", "-tag:v", "hvc1", "-x265-params", "log-level=none", *colours("bt601"), codec="libx265")
    # A second of a tone, so that where it begins can be told from what is heard.
    tone = "aevalsrc='0.5*sin(2*PI*440*t)|0.25*sin(2*PI*440*t)':s=44100:d=1"
    for name, how in {"tone.m4a": ["-c:a", "aac", "-b:a", "96k"], "tone.mp3": ["-c:a", "libmp3lame", "-b:a", "96k"], "tone.wav": ["-ac", "1", "-ar", "8000", "-c:a", "pcm_s16le"],
                      "tone.aiff": ["-t", "0.1", "-c:a", "pcm_s16be"], "tone.aac": ["-c:a", "aac", "-b:a", "96k"]}.items():
        ffmpeg("-f", "lavfi", "-i", tone, "-flags:a", "+bitexact", "-map_metadata", "-1", *how, OUT / name)
    # From its second second on nothing can be decoded, though all the headers are right.
    data = bytearray((OUT / "numbers.mp4").read_bytes())
    _, a, b = next(x for x in boxes(data, 0, len(data)) if x[0] == b"mdat")
    rubbish(data, a + 8 + (b - a) // 3, b)
    (OUT / "damaged.mp4").write_bytes(data)
    # The other way round: only the first of its three seconds cannot be decoded.
    data = bytearray((OUT / "numbers.mp4").read_bytes())
    sizes = table(data, [*STBL, b"stsz"])[-1][0] + 20
    rubbish(data, a + 8, a + 8 + sum(struct.unpack_from(">25I", data, sizes)))
    (OUT / "late.mp4").write_bytes(data)
    # Cut without encoding anew: numbers 15 to 39 are the film, though the samples begin at 0 and go on to 74.
    edited("numbers.mp4", "trimmed.mp4", [(1000, 1024 + 15 * 512)])
    # Nothing for half a second, then the same.
    edited("numbers.mp4", "held.mp4", [(500, -1), (1000, 1024 + 15 * 512)])
    # GOPs that are open: the pictures before a key picture that come behind it need the GOP before.
    film("open.mp4", 75, "-crf", "18", "-g", "24", "-bf", "2", "-x264-params", "open-gop=1:b-adapt=0:scenecut=0", *colours("bt601"))
    film("openhevc.mp4", 40, "-crf", "18", "-tag:v", "hvc1", "-x265-params", "log-level=none:keyint=12:min-keyint=12:open-gop=1:bframes=2:b-adapt=0:scenecut=0", *colours("bt601"), codec="libx265")
    # Half a second of nothing, and half a second of the tone.
    edited("tone.m4a", "later.m4a", [(500, -1), (500, 1024)], b"soun")
    # The tone from half a second on, in fragments with an index: nothing but that says how long it is.
    ffmpeg("-itsoffset", "0.5", "-i", OUT / "tone.m4a", "-c", "copy", "-map_metadata", "-1", "-movflags", "+frag_keyframe+default_base_moof+global_sidx+delay_moov", "-frag_duration", "500000",
           "-f", "mp4", OUT / "index.m4a")
    # A thousand frames of sound that claim to be one a second.
    ffmpeg("-f", "lavfi", "-i", tone, "-t", "0.125", "-ac", "1", "-ar", "8000", "-c:a", "pcm_u8", "-flags:a", "+bitexact", "-map_metadata", "-1", OUT / "slow.mov")
    data = bytearray((OUT / "slow.mov").read_bytes())
    a, b = track(data, b"soun")
    a = inside(data, [b"mdia", b"mdhd"], a + 8, b)[-1][0]
    data[a + 20 : a + 28] = struct.pack(">II", 1, 1000)
    a = table(data, [*STBL, b"stsd"], b"soun")[-1][0] + 16
    data[a + 32 : a + 36] = struct.pack(">I", 1 << 16)
    (OUT / "slow.mov").write_bytes(data)
    edited("slow.mov", "slow.mov", [(1000000, 0)], b"soun")
    # The tone stops for two seconds after 20 packets.
    data = bytearray((OUT / "tone.m4a").read_bytes())
    replace(data, table(data, [*STBL, b"stts"], b"soun"), struct.pack(">IIIIIIII", 0, 3, 19, 1024, 1, 1024 + 88200, 25, 1024))
    (OUT / "pause.m4a").write_bytes(data)
    # The stream itself cuts eight columns off on each side.
    ffmpeg("-i", OUT / "live.mp4", "-c", "copy", "-bsf:v", "h264_mp4toannexb,h264_metadata=crop_left=8:crop_right=8", "-f", "h264", MORE / "crop.h264")
    ffmpeg("-r", 25, "-i", MORE / "crop.h264", "-c", "copy", "-map_metadata", "-1", OUT / "crop.mp4")
    (MORE / "crop.h264").unlink()
    # The last picture but one has no bytes.
    data = bytearray((OUT / "live.mp4").read_bytes())
    a = table(data, [*STBL, b"stsz"])[-1][0]
    data[a + 20 + 8 * 4 : a + 20 + 9 * 4] = bytes(4)
    (OUT / "hole.mp4").write_bytes(data)
    # A track for sound that never got any.
    ffmpeg("-i", OUT / "live.mp4", "-i", OUT / "tone.m4a", "-t", "0.2", "-c", "copy", "-map_metadata", "-1", OUT / "silent.mp4")
    data = bytearray((OUT / "silent.mp4").read_bytes())
    for box, content in {b"stts": bytes(8), b"stsc": bytes(8), b"stsz": bytes(12), b"stco": bytes(8)}.items():
        replace(data, table(data, [*STBL, box], b"soun"), content)
    (OUT / "silent.mp4").write_bytes(data)
    several()
    out = OUT / "vp9.mp4"
    film("vp9.mp4", 4, "-deadline", "good", "-crf", "20", "-b:v", "0", *colours("bt601", True), codec="libvpx-vp9")
    out.rename(MORE / "vp9.mp4")
    ffmpeg("-f", "lavfi", "-i", tone, "-map_metadata", "-1", "-t", "0.3", "-c:a", "libmp3lame", "-b:a", "96k", MORE / "mp3.mp4")
    streams()
    print(*(f"{f.stat().st_size:6} {f.name}" for f in sorted(f for f in [*OUT.rglob("*"), *MORE.iterdir()] if f.is_file())), sep="\n")


if __name__ == "__main__":
    sys.exit(main())
