"""The catalog of a sticker app, in every compression that an Assets.car of Xcode's has and the generator can write."""
import json
import struct
import zlib

# A 32x32 orange square, as a JPEG file.
JPEG = bytes.fromhex(
    "ffd8ffe000104a46494600010100000100010000ffdb0043000d090a0b0a080d0b0a0b0e0e0d0f13201513121213271c1e17202e2931302e"
    "292d2c333a4a3e333646372c2d405741464c4e525352323e5a615a50604a51524fffdb0043010e0e0e131113261515264f352d354f4f4f4f"
    "4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4fffc00011080020002003"
    "012200021101031101ffc4001500010100000000000000000000000000000004ffc40014100100000000000000000000000000000000ffc4"
    "001501010100000000000000000000000000000006ffc40014110100000000000000000000000000000000ffda000c03010002110311003f"
    "00b80472a8000000001fffd9")
METHODS = ["raw", "rle", "zip", "lzvn", "lzfse", "palette", "deepmap2", "deepmap2-palette"]
RED, GREEN, BLUE, CLEAR = (255, 0, 0, 255), (0, 200, 0, 255), (0, 0, 255, 255), (0, 0, 0, 0)


def png(width, height, colour):
    chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = (b"\0" + bytes(colour) * width) * height
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)) + \
        chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


def quarters(size):
    """Red, green, blue and nothing: a picture turned or shifted would show."""
    half = size // 2
    return lambda x, y: (RED if x < half else GREEN) if y < half else (BLUE if x < half else CLEAR)


def build(app, n, car):
    c = car.Catalog()
    plain = lambda size, colour: car.picture(size, size, lambda x, y: colour)
    for scale, colour in ((1, RED), (2, GREEN), (3, BLUE)):
        c.image("flag", plain(40 * scale, colour), scale=scale)
    c.image("mood", plain(80, (255, 220, 0, 255)), scale=2)
    c.image("mood", plain(80, (20, 30, 90, 255)), scale=2, dark=True)
    for method in METHODS:
        c.image("Methods/" + method, car.picture(80, 80, quarters(80)), scale=2, method=method)
    c.image("gray", car.picture(80, 80, lambda x, y: (128, 128, 128, 255)), scale=2, gray=True)
    c.image("plain gray", car.picture(80, 80, lambda x, y: (100, 100, 100, 255)), scale=2, gray=True, method="deepmap2-raw")
    c.image("bubble", car.picture(40, 40, lambda x, y: BLUE if 10 <= x < 30 and 10 <= y < 30 else RED), scale=2,
            caps=(10, 10, 10, 10))
    c.image("heart", car.picture(80, 80, lambda x, y: (0, 0, 0, 255) if (x - 40) ** 2 + (y - 40) ** 2 < 900 else CLEAR),
            scale=2, mode="template")
    c.image("shadow", plain(80, GREEN), scale=2, align=(4, 8, 12, 16))
    c.image("device", plain(80, GREEN), scale=2, idiom="phone")
    c.image("device", plain(80, RED), scale=2, idiom="pad")
    c.file("photo", JPEG, width=32, height=32, scale=2)
    c.color("Accent", (1, 0, 0.5, 1), dark=(0, 0.5, 1, 1))
    c.color("Paper", (0.5, 0.5, 0.5, 0.5))
    c.data("stickers", json.dumps({"names": ["flag", "mood", "heart"]}).encode(), uti="public.json", packed=True)
    c.data("motto", "Stick to it".encode(), uti="public.plain-text")
    c.write(app)
    (app / "loose@2x.png").write_bytes(png(80, 80, BLUE))

    # Images named in a nib come from the catalog too.
    first = n.image_view(n.image("mood", width=40, height=40), (20, 70, 40, 40))
    second = n.image_view(n.image("heart", width=40, height=40), (80, 70, 40, 40), UITintColor=n.color(g=0.8))
    title = n.label("Stickers", (140, 70, 200, 40))
    button = n.button("Lights", (270, 70, 100, 40), UIButtonType=1)
    root = n.view((0, 0, 393, 852), [first, second, title, button], background=n.color("systemBackgroundColor"))
    sb = n.Storyboard("Shelf", initial="shelf")
    sb.scene("shelf", n.controller("ShelfViewController"), root).outlet("mood", first).outlet("heart", second) \
        .outlet("caption", title).action(button, "lights:")
    sb.write(app, "Base")
