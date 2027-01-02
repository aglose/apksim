#!/usr/bin/env python3
"""Checks an app's own locale across a live device-locale change (testapks/locale-fixture, -Dlocalefixture.live=pt-BR+clear).

The app sets pt-BR for itself. `locale fr-FR` changes the device's locale, which the system reports, but the app keeps
pt-BR, so its configuration stays pt-BR. When the app clears its own locale, it falls back to the device's, fr-FR.
Usage: check-live-locale.py PORT   (the instance runs locale-fixture.apk with -Dlocalefixture.live=pt-BR+clear)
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
    start = drive(port, "wait 1000", "nodes")
    assert "live: system=" in start and "app=pt-BR config=pt-BR greeting=Oi" in start, f"the app's own locale at launch: {start}"
    drive(port, "locale fr-FR", "wait 1500")
    changed = drive(port, "nodes")  # the app keeps its own locale: the fixture clears it 2 s after the change, below
    want = "live: system=fr-FR app=pt-BR config=pt-BR greeting=Oi"
    assert want in changed, f"after locale fr-FR, want \"{want}\": {changed}"
    # The fixture (-Dlocalefixture.live=pt-BR+clear) clears its own locale once the system locale has changed.
    want = "live: system=fr-FR app=- config=fr-FR greeting=Hello"
    cleared = drive(port, "wait 3000", "nodes")
    assert want in cleared, f"after the app cleared its locale, want \"{want}\": {cleared}"
    print("Live locale: the app keeps its own locale across locale fr-FR, and falls back to fr-FR when it clears it.")


if __name__ == "__main__":
    main()
