"""CheckShaderArguments: every kind of argument comes to a shader as its documentation says, seen in the colour of a tile."""
import re


def check(app):
    older = "drawn without compile(as:), which came with iOS 18"
    app.wait_for("the end of compile(as:)", lambda: app.find("compiled") or app.find(older))
    app.cmd("settle")
    app.shot("tiles")
    s = float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])
    w, h, ch, rows = app.pixels()

    def tile(name, *wanted):
        """Colours at places of the tile, whose parts of its width and height are given."""
        r = next(n.rect for n in app.nodes() if n.desc == name or n.text == name)
        for x, y, colour in wanted:
            left, middle = r[0], (r[1] + r[3]) / 2
            at = int(left + x * 60 * s) * ch
            got = tuple(rows[int(middle + (y - 0.5) * 40 * s)][at:at + 3])
            app.expect(all(abs(a - b) <= 4 for a, b in zip(got, colour)), f"{name} at {x},{y}: {got} instead of {colour}")

    tile("float2", (0.5, 0.5, (64, 191, 0)))
    tile("point", (0.5, 0.5, (255, 128, 0)))
    tile("float3", (0.5, 0.5, (64, 128, 191)))
    tile("float4", (0.5, 0.5, (64, 128, 64)))
    tile("colors", (0.1, 0.5, (255, 0, 0)), (0.5, 0.5, (0, 255, 0)), (0.9, 0.5, (0, 0, 255)))
    tile("data", (0.5, 0.5, (255, 128, 3)))
    tile("image", (0.2, 0.2, (255, 0, 0)), (0.8, 0.2, (0, 255, 0)), (0.2, 0.8, (0, 0, 255)), (0.8, 0.8, (255, 255, 255)))
    tile("place", (0.25, 0.25, (64, 64, 0)), (0.75, 0.5, (191, 128, 0)))
    tile("layer", (0.3, 0.5, (0, 0, 0)), (0.5, 0.5, (128, 128, 128)), (0.7, 0.5, (255, 255, 255)))
    tile("off", (0.5, 0.5, (0, 0, 255)))
    text = next(n.rect for n in app.nodes() if n.text == "in text")
    app.expect(app.region(*text).get((255, 0, 255), 0) > 300, "the text is not painted by the shader")
