"""The app checks itself. What comes from outside it asks for with "PLEASE COMMAND"."""

ARGS = ["--location", "52.5,13.4", "--motion", "on;altitude 30", "--permissions", "allow"]
GAPS = {
    "CIKernel: kernels written in Metal's language",
    "PassKit: who signed a pass is not checked",
    "StoreKit: SKAdNetwork takes values and sends none",
    "StoreKit: an overlay for another app fails to load, as there is no store",
    "AuthenticationServices: the accounts of a password manager are kept, and no keyboard offers them",
}


def check(app):
    done = 0
    for name in ("walk", "a", "walking running", "activity"):  # only the whole name of one
        app.expect(app.raw(f"motion activity {name}").startswith("error"), f"motion activity {name} was accepted")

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
