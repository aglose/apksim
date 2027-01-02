#!/usr/bin/env python3
"""Checks the soft keyboard a `keyboard show` raises, against the app's own hide (testapks/keyboard-fixture).

The keyboard comes up for the explicit show and the app sees its insets. The app then hides it through both APIs
(InputMethodManager and WindowInsetsController), and 700 ms later reads the insets again: the keyboard must be down for
good, not raised again by the show. Usage: check-soft-keyboard.py PORT   (the instance runs keyboard-fixture.apk)
"""
from pathlib import Path
import re
import subprocess
import sys

DRIVE = Path(__file__).resolve().with_name("drive.py")


def check_keyboard(port, env=None):
    def drive(*commands):
        result = subprocess.run([sys.executable, DRIVE, str(port), *commands], env=env, capture_output=True,
                                text=True, timeout=60)
        assert result.returncode == 0, result.stderr
        return result.stdout

    assert "software keyboard on" in drive("keyboard soft on"), "keyboard soft on did not take"
    drive("keyboard show", "wait 1200")
    status = drive("keyboard status")
    assert re.search(r"showing \(\d+ px\)", status), f"keyboard show did not raise the keyboard: {status}"
    drive("tap-text Check keyboard", "wait 500")
    assert "ime: visible=true" in drive("nodes"), "the app did not see the keyboard it was shown"
    drive("tap-text Hide keyboard", "wait 1500")  # the app's hide, then its own read 700 ms later
    nodes = drive("nodes")
    assert "ime: visible=false" in nodes, "the app still saw the keyboard 700 ms after it hid it"
    status = drive("keyboard status")
    assert "hidden" in status and "showing" not in status, f"the keyboard came back after the app hid it: {status}"
    print("Soft keyboard: shown by keyboard show, hidden by the app's own hide, and it stays down.")


if __name__ == "__main__":
    check_keyboard(int(sys.argv[1]))
