"""The app checks itself; what other people do it asks for with "PLEASE COMMAND". A second runner of the same --state plays a real-time match with it."""
import signal
import tempfile

from apptest import App

state = tempfile.TemporaryDirectory(prefix="checkgames-")
ARGS = ["--state", state.name]
GAPS = {
    "GameKit: a match waits for another runner with the same --state that searches too, or for `gamecenter match join NAME`",
    "GameKit: a match has no voice chat",
}
ANSWERS = {
    "gamecenter scores high": "1 Bo 300; 2 Ada 260; 3 Cleo 200",
    "gamecenter match received": "Bo go",
    "gamecenter turn play 2 alone Ada": "error",
    "gamecenter turn list": "; 2 matching *Ada:active",
}


def check(app):
    done, other = 0, None
    for bad in ("nonsense", "signin", "match join", "score high Bo many", "turn play 9 x", "define []"):
        app.expect(app.raw(f"gamecenter {bad}").startswith("error"), f"gamecenter {bad} was accepted")

    def result():
        nonlocal done, other
        log = list(app.log)
        for line in log[done:]:
            if "PLEASE " in line:
                command = line.split("PLEASE ", 1)[1]
                if command.startswith("tap-text "):
                    app.tap_text(command[9:])  # waits for the text
                elif command.startswith("wait-text "):
                    app.wait_text(command[10:])
                else:
                    answer = app.raw(command)
                    app.expect(ANSWERS.get(command, "ok") in answer, f"{command}: {answer}")
            elif line.endswith("SECOND"):
                other = App(app.ipa, "other", ARGS, env={"CHECK_ECHO": "1"})
                other.cmd("gamecenter signin Cleo")
            elif line.endswith("SECOND ENDS"):
                other.proc.send_signal(signal.SIGKILL)  # nothing says goodbye
        done = len(log)
        return next((s for s in log if s.endswith(" failed")), None)

    try:
        line = app.wait_for("the result", result, 100)
        app.expect(line.endswith(", 0 failed"), "\n".join([s for s in app.log if "FAIL" in s] + [line]))
    finally:
        if other:
            other.close()
