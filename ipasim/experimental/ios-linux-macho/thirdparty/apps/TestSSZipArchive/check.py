"""SSZipArchive's own tests."""
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parents[2] / "xctest"))
import suite  # noqa: E402

FAILS = {
    "SSZipArchiveTests/testDateSanitation": "compares dates with ==, which holds on iOS because its dates are tagged pointers",
}


def check(app):
    suite.check(app, 40, FAILS)
