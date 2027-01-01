"""FMDB's own tests."""
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parents[2] / "xctest"))
import suite  # noqa: E402

GAPS = ["-[FMDatabase setApplicationIDString:]", "-[FMDatabase applicationIDString]"]  # FMDB has them on a Mac only
FAILS = {
    "FMDatabaseAdditionsTests/testApplicationID": "uses what FMDB has on a Mac only",
    "FMDatabaseTests/testPragmaDatabaseList": "compares with /private/tmp/tmp.db, which Mac.m puts elsewhere",
}


def check(app):
    suite.check(app, 134, FAILS)
