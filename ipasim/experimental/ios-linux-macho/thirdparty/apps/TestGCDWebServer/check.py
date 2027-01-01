"""GCDWebServer's own tests, and the requests that it recorded on a Mac."""
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parents[2] / "xctest"))
import suite  # noqa: E402

FAILS = {"Tests/testDAVServer": "GCDWebDAVServer needs libxml2, which the runner has not"}


def check(app):
    suite.check(app, 9, FAILS)
