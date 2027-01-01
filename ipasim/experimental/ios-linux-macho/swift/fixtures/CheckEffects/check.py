"""CheckEffects: a view with each kind of shader effect, and a shape filled with a shader, by the colours that the shaders have to give."""
import re

RED, BLUE, GREEN, WHITE = (255, 59, 48), (0, 122, 255), (52, 199, 89), (255, 255, 255)


def check(app):
    s = float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])

    def looks(name, centre, points):
        """The colours at points of the plate of 120 by 80, whose origin is its middle."""
        w, h, ch, rows = app.pixels()
        for x, y, want in points:
            at = int((centre[0] + x) * s) * ch
            got = tuple(rows[int((centre[1] + y) * s)][at:at + 3])
            app.expect(all(abs(a - b) <= 4 for a, b in zip(got, want)), f"{name} at {x},{y}: {got} instead of {want}")

    def middle(name):
        b = app.wait_text(name).rect
        return (b[0] + b[2]) / 2 / s, (b[1] + b[3]) / 2 / s

    at = {n: middle(n) for n in ("swapped", "striped", "shifted", "mosaic")}
    at["ramp"] = (at["mosaic"][0], at["mosaic"][1] + 92)
    app.cmd("settle")
    app.shot("effects")
    looks("swapped", at["swapped"], [(-50, -30, RED[::-1]), (50, 30, BLUE[::-1]), (-64, 0, WHITE)])
    looks("striped", at["striped"], [(0, -36, RED), (0, -28, GREEN), (0, -20, RED), (0, 28, BLUE), (0, 36, GREEN)])
    # What stands at x in a row comes from x + sin(y) * 20: nothing at the ends of the plate, 20 points in its middle.
    looks("shifted", at["shifted"], [(-55, -39, RED), (-75, -2, RED), (45, 2, WHITE), (-75, -30, WHITE), (55, 39, BLUE)])
    looks("mosaic", at["mosaic"], [(-55, -35, RED), (55, 35, BLUE)])
    looks("ramp", at["ramp"], [(-59.75, 0, (1, 1, 1)), (-30.25, 0, (127, 127, 127)), (30.25, 30, (126, 126, 126)), (-0.25, 0, (254, 254, 254))])
    app.tap_text("More")
    app.cmd("settle")
    app.shot("more")
    looks("shifted by more", at["shifted"], [(-95, -2, RED), (25, 2, WHITE), (-55, -39, RED)])
