"""What Metal has beside drawing and computing, the filters of MetalPerformanceShaders, Metal 4, a screen that may not be recorded, and the picture that a Metal display link draws."""
GAPS = {"Metal: a command buffer failed: " + why for why in (  # asked for on purpose
    "the arguments of a command do not lie in a buffer", "a range of commands lies beyond the end of its buffer",
    "an indirect dispatch with a threadgroup of a size that its pipeline does not allow")}


def check(app):
    app.wait_text("Checks passed", seconds=60)
    app.wait_text("Ten frames", seconds=20)
    app.settle()
    w, h, ch, px = app.pixels()
    a, b, c, d = app.find("sky").rect
    got = px[int(b + d) // 2][int(a + c) // 2 * ch:int(a + c) // 2 * ch + 3]
    app.expect(all(abs(p - q) <= 6 for p, q in zip(got, (0, 128, 255))), f"the layer is {tuple(got)}")
