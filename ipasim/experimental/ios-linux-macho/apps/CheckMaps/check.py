"""The app checks itself. What comes from outside it asks for with "PLEASE COMMAND"."""

ARGS = ["--location", "52.5,13.4", "--permissions", "allow"]
GAPS = {
    "MKMapView draws no map (a grid of coordinates with the app's annotations and overlays)",
    "MKMapSnapshotter draws no map (a grid of coordinates)",
    "MKLocalSearch (it fails: there is no search service here; the command `map` gives places)",
    "MKDirections (it fails: there is no such service here; the command `map` gives routes)",
    "CLGeocoder (there is no geocoding service, and the request ends with kCLErrorNetwork; the command `map` gives places)",
}


def check(app):
    done = 0

    def result():
        nonlocal done
        log = list(app.log)
        for line in log[done:]:
            if "PLEASE " in line:
                command = line.split("PLEASE ", 1)[1]
                if command.startswith("tap-text "):
                    app.tap_text(command[9:])  # waits for the text
                else:
                    app.cmd(command)
        done = len(log)
        return next((s for s in log if s.endswith(" failed")), None)

    line = app.wait_for("the result", result, 90)
    app.expect(line.endswith(", 0 failed"), "\n".join([s for s in app.log if "FAIL" in s] + [line]))
