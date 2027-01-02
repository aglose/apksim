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
        base = v["limits"](previous) if previous else limits
        current = budget([base, v["BUDGET"]])
        self.assertTrue(all(x <= y for x, y in zip(current, base)))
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
                "lifetime": {phase: {k: {"created": 5, "live": 0} for k in ("view", "bitmap", "listener")}
                             for phase in ("afterClose", "afterTeardown")}}
        validate = v["validate"]
        self.assertFalse(any(validate(data).values()))
        for phase in ("afterClose", "afterTeardown"):
            counts = data["lifetime"][phase]["listener"]
            counts["live"] = 1
            self.assertEqual(validate(data)[phase, "listener"], 1)
            counts["live"] = 0
        counts["created"] = 4
        with self.assertRaises(ValueError):
            validate(data)
        counts["created"] = 5
        data["frames"][1]["ms"] += 1
        with self.assertRaises(ValueError):
            validate(data)
        del data["frames"][1]
        with self.assertRaises(ValueError):
            validate(data)

    def test_emulator_settings(self):
        values = {"getprop ro.build.version.sdk": "36",
                  "wm size": "Physical size: 1080x1920\nOverride size: 822x1782",
                  "wm density": "Physical density: 320",
                  "settings get global window_animation_scale": "0.0",
                  "settings get global transition_animation_scale": "0",
                  "settings get global animator_duration_scale": "null",
                  "settings get system font_scale": "1.0",
                  "settings get secure navigation_mode": "2",
                  "am get-config": "config: mcc310-mnc260-en-rUS-ldltr-sw411dp",
                  "dumpsys window displays": "mDisplayCutout=DisplayCutout{insets=Rect(0, 0 - 0, 0)}"}

        def check(settings):
            v["preflight"](lambda *args: settings[" ".join(args)])
        check(values)
        for key in values:
            with self.subTest(setting=key), self.assertRaises(ValueError):
                check({**values, key: "3"})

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
