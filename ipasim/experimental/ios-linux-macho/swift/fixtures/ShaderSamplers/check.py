"""ShaderSamplers: every function of its library is there, and a kernel becomes a pipeline."""
import re


def check(app):
    label = app.wait_text(re.compile("functions|no "))
    app.expect(label.text.endswith(" functions, 0 refused"), app.tail())
