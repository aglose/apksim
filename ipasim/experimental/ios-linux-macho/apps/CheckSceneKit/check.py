"""The app checks itself. A film on a plane needs the plugin "video"; without it that part is left out."""
import os

from apptest import OUT

NAMED = "video" in os.environ.get("APKSIM_IOS_PLUGINS", "")
THERE = NAMED or (OUT / "plugins" / "video" / "apksim-plugin.properties").exists()
ARGS = ("--plugin", "video") if THERE and not NAMED else ()
ENV = {} if THERE else {"NO_VIDEO": "1"}

GAPS = {"SceneKit: scenes are read from .dae, .obj, .usd, .usda, .usdc, .usdz and its own .scn files",
        "SceneKit: of the shaders of OpenUSD, UsdPreviewSurface and those that read pictures for it are known",
        "Metal: shader source that does not compile here: program_source:68: error: use of undeclared identifier 'this'",  # on purpose
        "SceneKit: a shader modifier could not be compiled; the log says why",
        "SceneKit: a file of OpenUSD moves too much: some of it stands still",  # on purpose
        "SceneKit: a pass of a technique was left out, as its functions are missing or do not fit; the log says why"}


def check(app):
    line = app.wait_for("the result", lambda: next((s for s in list(app.log) if s.endswith(" failed")), None), 90)
    app.expect(line.endswith(", 0 failed"), "\n".join([s for s in app.log if "FAIL" in s] + [line]))
