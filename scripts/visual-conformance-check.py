#!/usr/bin/env python3
"""Smoke-test the visual comparator without Android or Pillow."""
from pathlib import Path
import os
import runpy
import unittest

v = runpy.run_path(str(Path(__file__).with_name("visual-conformance.py")))
compare, budget = v["compare"], v["budget"]
limits = (8, 1.0, 1.0)


class VisualTest(unittest.TestCase):
    def test_budget(self):
        previous = os.environ.get("BASE_VISUAL_BUDGET")
        current = budget(([v["limits"](previous)] if previous else []) + [v["BUDGET"]])
        self.assertTrue(all(x <= y for x, y in zip(current, limits)))
        for increase in [(9, .1, .1), (1, 1.01, .1), (1, .1, 1.01), (1, -.1, 1), (1, float("nan"), 1)]:
            with self.assertRaises(ValueError):
                budget([increase])
        with self.assertRaises(ValueError):
            budget([(6, .5, .5), (7, .5, .5)])

    def test_threshold_percent_and_mean(self):
        black = [0] * 100
        def changed(pixels):
            return compare(black, pixels + black[len(pixels):], 10, 10, [], limits)
        self.assertEqual(changed([8])[0], 0)
        self.assertEqual(changed([9 << 16])[:3], (1, .03, True))
        self.assertEqual(changed([9, 9])[2], False)
        self.assertEqual(changed([0x010101] * 100)[:3], (0, 1, True))
        self.assertEqual(changed([0x020202] * 100)[:3], (0, 2, False))
        self.assertEqual(changed([0xffffff])[:3], (1, 2.55, False))

    def test_edges(self):
        a, b = [0, 30, 0, 0], [0, 0, 30, 0]
        self.assertEqual(compare(a, b, 4, 1, [], limits)[:2], (0, 5))
        self.assertEqual(compare(a, b, 4, 1, [(-1, -1, 2, 2)], limits)[3], bytes([0, 255, 255, 0]))
        for left, right in [(a, [0]*4), ([0]*4, a)]:
            self.assertEqual(compare(left, right, 4, 1, [], limits)[0], 25)
        # Consecutive in the buffer but separated by three columns.
        self.assertEqual(compare([0]*3 + [30] + [0]*4, [0]*4 + [30] + [0]*3, 4, 2, [], limits)[0], 25)
        with self.assertRaises(ValueError):
            compare(a, b, 4, 2, [], limits)

    def test_schedule_and_probes(self):
        data = {"density": 320, "frames": [{"name": n, "ms": t, "nodes": [{"text": "Trips"}]} for n, t in v["SCHEDULE"]],
                "lifetime": {k: {"created": 5, "live": 0} for k in ("view", "bitmap", "listener")}}
        validate = v["validate"]
        self.assertFalse(any(validate(data).values()))
        data["lifetime"]["listener"]["live"] = 1
        self.assertTrue(any(validate(data).values()))
        data["lifetime"]["listener"]["created"] = 4
        with self.assertRaises(ValueError):
            validate(data)
        data["lifetime"]["listener"]["created"] = 5
        data["frames"][1]["ms"] += 1
        with self.assertRaises(ValueError):
            validate(data)
        del data["frames"][1]
        with self.assertRaises(ValueError):
            validate(data)

    def test_semantics(self):
        tree = v["tree"]
        node = dict(path="", text="Trips", description="", bounds=[1, 2, 3, 4])
        node["class"] = "android.widget.TextView"
        decor = dict(node, text="")
        decor["class"] = "android.widget.FrameLayout"
        self.assertEqual(tree([decor, dict(node, path="/0")]), tree([node]))
        for change in [dict(text="Trip"), dict(description="Next"), dict(bounds=[1, 2, 4, 4])]:
            self.assertNotEqual(tree([node]), tree([dict(node, **change)]))


if __name__ == "__main__":
    unittest.main()
