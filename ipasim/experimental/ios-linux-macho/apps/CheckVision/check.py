"""Vision and Core Image's detectors: codes and rectangles in images, buffers and files; what is not there is a request that fails."""
PARTS = "images", "characters", "buffers", "sheets", "detector", "missing"
GAPS = {
    "Vision: VNRecognizeTextRequest",
    "Vision: VNDetectFaceRectanglesRequest",
    "Vision: barcodes of the kind VNBarcodeSymbologyMicroPDF417 are not read",
    "CIDetector: faces are not found",
}


def check(app):
    for part in PARTS:  # they run beside the screen; under emulation all of them together have taken longer than a minute
        app.wait_for(f"{part} to be done", lambda: f"[app] vision: did {part}" in app.log, 40)
    app.wait_for("the result", lambda: any(s.startswith("[app] vision") and s.endswith(("passed", "failed")) for s in app.log))
    app.expect("[app] vision passed" in app.log, app.tail())
    app.expect(app.gaps() == GAPS, app.gaps())
    app.tap_text("Scan")
    app.wait_text("4006381333931\\nhttps://example.com/table/7?q=caf\u00e9\\nHello-128 abc123456\\nAB")  # from the top down
    app.settle()
    app.keep("scanned")
    # The frame around the code lies on the card: greener than it was, in the middle of the code of bars too.
    r, g, b = app.pixel(20 + 175, 60 + 450 // 5 * 3 - 12)[:3]
    app.expect(g > r and g > b, (r, g, b))
