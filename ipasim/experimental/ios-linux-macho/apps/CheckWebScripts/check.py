"""The app's own scripts in a web view, with JavaScriptCore and without a page engine, pages of the app's own schemes, and web extensions. The program checks itself."""
import os

from apptest import App

EXTENSIONS = {
    "WebKit: the background content, injected scripts and rules of a web extension do not run: only its manifest, permissions and pages are there",
    "WebKit: the scripts of a web extension do not run: a command or its button does nothing",
}
GAPS = EXTENSIONS if os.environ.get("APKSIM_IOS_PLUGINS") else EXTENSIONS | {
    'web pages (the plugin "web" is not there: PLUGINS.md)',
    "WKWebView: document.querySelector for a script of the app (there is no page engine)",
    "WKWebView: document.body.style for a script of the app (there is no page engine)",
    "WKWebView: localStorage for a script of the app (there is no page engine)",
}


def check(app):
    assertions(app)
    other = App(app.ipa, args=["--ios-version", "26.1"])  # the user agent says so too
    try:
        assertions(other)
    finally:
        other.close()


def assertions(app):
    done = 0

    def result():
        nonlocal done
        log = list(app.log)
        for line in log[done:]:
            if "PLEASE tap-text " in line:
                app.tap_text(line.split("PLEASE tap-text ", 1)[1])  # waits for the text
            elif "PLEASE " in line:  # what only comes from outside
                app.cmd(line.split("PLEASE ", 1)[1])
        done = len(log)
        return any(s.startswith("DONE") for s in log)

    app.wait_for("the result", result, 60)
    app.expect(any(s.startswith("DONE") and s.endswith(" 0 failed") for s in app.log), app.tail())
