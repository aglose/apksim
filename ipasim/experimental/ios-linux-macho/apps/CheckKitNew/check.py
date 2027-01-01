"""The app checks itself. What comes from outside it asks for with "PLEASE COMMAND"."""

GAPS = {"UIActivityViewController: a sheet with the items, Copy and the app's own activities, nothing else to share to"}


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

    line = app.wait_for("the result", result, 60)
    app.expect(line.endswith(", 0 failed"), "\n".join([s for s in app.log if "FAIL" in s] + [line]))
