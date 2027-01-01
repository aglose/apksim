EXITS = 0
GAPS = {
    "OSLog: no unified log store",
    'web pages (the plugin "web" is not there: PLUGINS.md)',
    "AuthenticationServices: no credential providers",
}


def check(app):
    app.expect("service checks passed" in app.log, app.tail())
    app.expect(GAPS <= app.gaps(), app.tail())
