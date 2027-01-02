"""Films and sounds that are written and exported, read again; the other new parts of AVFoundation, Speech and SoundAnalysis. The app checks itself; what needs a decoder needs the plugin "video"."""
import os

from apptest import OUT

NAMED = "video" in os.environ.get("APKSIM_IOS_PLUGINS", "")
THERE = NAMED or (OUT / "plugins" / "video" / "apksim-plugin.properties").exists()
ARGS = ("--permissions", "allow speech", *(("--plugin", "video") if THERE and not NAMED else ()))
EXITS = 0
GAPS = {"AVFoundation: encoding sound as 'aac ' (it is written as PCM)", "Speech: recognizing speech (the recognizer is not available)",
        "AVCaptureSession (this phone has no camera)", "SoundAnalysis: a sound classifier (no request can be made)"}
SKIPPED = "" if THERE else 'films (the plugin "video" is not there: plugins/video/build.py)'
ENV = {} if THERE else {"NO_VIDEO": "1"}


def check(app):
    app.expect(THERE or not os.environ.get("APKSIM_TEST_VIDEO"), "the plugin video is not there: plugins/video/build.py")
    app.expect(any("DONE" in line for line in app.log), app.tail())
    failed = [line for line in app.log if line.startswith("FAIL")]
    app.expect(not failed, "\n".join(failed))
