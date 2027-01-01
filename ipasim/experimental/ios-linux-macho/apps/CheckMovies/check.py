"""Films that are more than pictures and sound: tracks of metadata, films that are edited in place. The app writes its files and checks itself."""
import os

SLOW = max(1.0, float(os.environ.get("APKSIM_TEST_SLOW", "1") or 1))
ENV = {"CHECKMOVIES_SLOW": str(SLOW), **({"CHECKMOVIES_ONLY": os.environ["ONLY"]} if os.environ.get("ONLY") else {})}
GAPS = {'decoders for video and sound (the plugin "video" is not there: PLUGINS.md)',
        # asked for on purpose: these are refused with an error
        "AVFoundation: the region of a caption in a track of 3GPP timed text (it is at the bottom)",
        "AVFoundation: a movie header for samples that are on a server, in memory, or come from the app"}


def check(app):
    app.wait_for("its own checks", lambda: any(line.startswith("DONE") for line in app.log), 60)
    failed = [line for line in app.log if line.startswith("FAIL")]
    app.expect(not failed, "\n".join(failed))
    app.expect(not any(line.startswith("DONE 0 ") for line in app.log), "nothing was checked")
    app.wait_text("done")
