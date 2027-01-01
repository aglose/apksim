EXITS = 0
GAPS = {"a layout that never settles (setNeedsLayout from its own layoutSubviews)"}


def check(app):
    app.wait_exit(0, 60)
    lines = [s for s in app.log if s.endswith(" failed") or s.startswith("FAIL")]
    app.expect(lines and lines[-1].endswith(" 0 failed"), "\n".join(lines) or "no result")
    said = [i for i, s in enumerate(app.log) if "Unable to simultaneously satisfy constraints" in s]
    app.expect(len(said) == 2, f"{len(said)} conflicts were reported, not the 2 that stay")
