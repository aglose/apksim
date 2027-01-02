#!/usr/bin/env python3
"""Unit checks for scripts/ios-parity-check.py (PNG codec, pixel diff, node matching/drift)."""
import importlib.util
import pathlib
import struct
import sys
import tempfile
import zlib
from unittest.mock import patch

HERE = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("ios_parity_check", HERE / "ios-parity-check.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)


def make_rgba(w: int, h: int, fill: tuple[int, int, int, int]) -> bytearray:
    return bytearray(list(fill) * (w * h))


def check_png_filters(path):
    # Each row uses a different filter. Encode byte by byte, independently of
    # the decoder's packed arithmetic, with wraparound and a non-power-of-two width.
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))

    for channels, color in ((3, 2), (4, 6)):
        width = 7
        prev = bytes(width * channels)
        encoded, want = bytearray(), bytearray()
        for f in range(5):
            row = bytes((i * 73 + f * 101 + i * f * 13) % 256 for i in range(len(prev)))
            encoded.append(f)
            for i, value in enumerate(row):
                left = row[i - channels] if i >= channels else 0
                up = prev[i]
                corner = prev[i - channels] if i >= channels else 0
                prediction = left + up - corner
                paeth = min((left, up, corner), key=lambda x: abs(x - prediction))
                encoded.append((value - (0, left, up, (left + up) // 2, paeth)[f]) % 256)
                want.append(value)
                if channels == 3 and i % 3 == 2:
                    want.append(255)
            prev = row
        header = struct.pack(">IIBBBBB", width, 5, 8, color, 0, 0, 0)
        path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
                         + chunk(b"IDAT", zlib.compress(encoded)) + chunk(b"IEND", b""))
        with patch.object(mod, "PILImage", None):
            assert mod.decode_png_rgba(path) == (width, 5, want)
        assert mod.decode_png_rgba(path) == (width, 5, want)


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="ipasim-parity-unit-") as tmp:
        d = pathlib.Path(tmp)
        check_png_filters(d / "filters.png")
        a = d / "a.png"
        b = d / "b.png"
        diff = d / "diff.png"
        side = d / "side.png"

        # 1. Identical images -> 0.0% diff
        buf = make_rgba(40, 60, (20, 120, 220, 255))
        mod.encode_png_rgba(a, 40, 60, buf)
        mod.encode_png_rgba(b, 40, 60, buf)
        res = mod.compare_images(a, b, diff, side, channel_delta=16, mask_top_px=10, mask_bottom_px=10)
        assert res["masked_diff_pct"] == 0.0 and res["full_diff_pct"] == 0.0, res
        assert diff.exists() and side.exists()

        # 2. Difference strictly inside top mask -> masked 0%, full > 0%
        buf2 = bytearray(buf)
        for y in range(5):
            for x in range(40):
                i = (y * 40 + x) * 4
                buf2[i] = 250
        mod.encode_png_rgba(b, 40, 60, buf2)
        res = mod.compare_images(a, b, diff, side, channel_delta=16, mask_top_px=10, mask_bottom_px=10)
        assert res["masked_diff_pct"] == 0.0 and res["full_diff_pct"] > 0.0, res

        # 3. Difference inside content region -> exact expected percentage (10 rows out of 40 = 25%)
        buf3 = bytearray(buf)
        for y in range(20, 30):
            for x in range(40):
                i = (y * 40 + x) * 4
                buf3[i] = 250
        mod.encode_png_rgba(b, 40, 60, buf3)
        res = mod.compare_images(a, b, diff, side, channel_delta=16, mask_top_px=10, mask_bottom_px=10)
        assert abs(res["masked_diff_pct"] - 25.0) < 0.01, res

        # 4. Node parsing & scale normalization (3x vs 2x)
        raw_cs = 'role="StaticText" id="title" text="Hello" [48,234,348,306]; role="Image" id="sym" desc="plus" [90,300,150,360]'
        raw_ln = 'role="StaticText" id="title" text="Hello" [32,156,236,204]; role="Image" id="sym" desc="plus" [60,200,100,240]'
        cs_nodes = mod.parse_nodes(raw_cs, 3.0)
        ln_nodes = mod.parse_nodes(raw_ln, 2.0)
        cmp = mod.compare_nodes(cs_nodes, ln_nodes)
        assert cmp["matched_count"] == 2 and not cmp["missing_on_linux"] and not cmp["extra_on_linux"], cmp
        # title width: cs=100pt, ln=102pt -> drift=2.0pt; sym: exact match -> drift=0.0pt
        assert cmp["max_drift_pt"] == 2.0 and cmp["median_drift_pt"] == 1.0, cmp

        # A tablet can be wider than a phone in pixels and still have a smaller scale.
        assert mod.parse_display("1668x2420 @2x") == (1668, 2420, 2.0)
        assert mod.parse_display("1206x2622 @3x") == (1206, 2622, 3.0)
        good = {"name": "good", "nodes": cmp, "pixels": {"masked_diff_pct": 1.0}}
        assert not mod.gate_failures([good], 1, 2)
        assert mod.gate_failures([good], None, 1)  # worst node, not median
        bad = {"name": "bad", "nodes": mod.compare_nodes(cs_nodes, ln_nodes[:1]),
               "pixels": {"masked_diff_pct": 10.0}}
        assert len(mod.gate_failures([good, good, bad], 5, 2)) == 2
        assert len(mod.gate_failures([], 5, 2)) == 2
        for left, right in [([], []), (cs_nodes, cs_nodes * 2), (cs_nodes * 2, cs_nodes),
                            (cs_nodes, [dict(cs_nodes[0], text="changed"), cs_nodes[1]])]:
            assert mod.gate_failures([{"name": "bad", "nodes": mod.compare_nodes(left, right)}], None, 2)

    print("ios-parity-unit-check: ok")


if __name__ == "__main__":
    main()
