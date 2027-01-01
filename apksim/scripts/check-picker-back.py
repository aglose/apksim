#!/usr/bin/env python3
"""Checks that Back on the on-screen picker closes it, answers its request, and releases its thumbnails (PickerScreen).

Back dismisses the dialog itself: the dismiss listener must release the thumbnails too, as a pick or a cancel does. The
release is noted as a `picker` event, so the check reads it from `events`. Usage: check-picker-back.py PORT
(the instance runs the Compose test app with -Dapksim.picker=screen).
"""
import subprocess
import sys

DRIVE = __file__.rsplit("/", 1)[0] + "/drive.py"


def drive(port, *commands):
    result = subprocess.run([sys.executable, DRIVE, str(port), *commands], capture_output=True, text=True, timeout=60)
    assert result.returncode == 0, result.stderr
    return result.stdout


def main():
    port = int(sys.argv[1])
    drive(port, "events on")
    drive(port, "tap 515 1690", "wait 800", "tap-text Open doc", "wait 800")
    assert "Photos" in drive(port, "nodes") or "Fotos" in drive(port, "nodes"), "the on-screen picker did not open"
    drive(port, "back", "wait 1000")
    nodes = drive(port, "nodes")
    assert "Photos" not in nodes and "Fotos" not in nodes, "Back did not close the on-screen picker"
    assert "cancelled" in nodes, "a picker closed by Back did not answer its request"
    released = drive(port, "events")
    assert '"kind":"picker","detail":"thumbnails released' in released, (
        "a picker closed by Back did not release its thumbnails: " + released[-400:])
    print("Picker Back: closed, answered cancelled, and its thumbnails released.")


if __name__ == "__main__":
    main()
