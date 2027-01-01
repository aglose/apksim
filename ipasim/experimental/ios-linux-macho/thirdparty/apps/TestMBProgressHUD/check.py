"""MBProgressHUD's own tests."""
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parents[2] / "xctest"))
import suite  # noqa: E402


def check(app):
    suite.check(app, 28)
