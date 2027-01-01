"""The app checks itself; here are taps on the links that a text view finds in its text."""

GAPS = {"UIFontDescriptorFeatureSettingsAttribute: a setting that stands for no OpenType feature",
        "hyphenationFactor: words are broken at soft hyphens (U+00AD) only, there is no dictionary for other places",
        "NSHTMLTextDocumentType: images are not fetched from the network"}


def check(app):
    line = app.wait_for("the result", lambda: next((s for s in app.log if s.endswith(" failed")), None))
    app.expect(line.endswith(", 0 failed"), "\n".join([s for s in app.log if "FAIL" in s] + [line]))
    app.expect(app.gaps() >= GAPS, f"only {app.gaps()} were reported")
    app.tap_text("+1 (555) 010-9999")
    app.wait_text("tel:+15550109999 {5, 17}")
    app.tap_text("apksim.dev")
    app.wait_text("http://apksim.dev {30, 10}")
    app.shot("links")
