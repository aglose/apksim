"""Compositions: pieces of films and sounds that are put together, played, read, and drawn over each other. The app checks itself; it needs the plugin "video"."""
import os

from apptest import OUT

NAMED = "video" in os.environ.get("APKSIM_IOS_PLUGINS", "")
THERE = NAMED or (OUT / "plugins" / "video" / "apksim-plugin.properties").exists()
ARGS = ("--plugin", "video") if THERE and not NAMED else ()
EXITS = 0
GAPS = set()
SKIPPED = "" if THERE else 'all of it (the plugin "video" is not there: plugins/video/build.py)'
ENV = {} if THERE else {"NO_VIDEO": "1"}


def check(app):
    app.expect(THERE or not os.environ.get("APKSIM_TEST_VIDEO"), "the plugin video is not there: plugins/video/build.py")
    app.expect(any("DONE" in line for line in app.log), app.tail())
    failed = [line for line in app.log if line.startswith("FAIL")]
    app.expect(not failed, "\n".join(failed))
