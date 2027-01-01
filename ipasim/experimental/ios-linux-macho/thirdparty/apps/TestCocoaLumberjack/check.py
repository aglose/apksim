"""CocoaLumberjack's own tests."""
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parents[2] / "xctest"))
import suite  # noqa: E402

# DDFileLogger tells the archived file's name on the global queue, which is concurrent.
RACES = {"DDFileLoggerTests/testAutomaticLogFileRollingWhenNotReusingLogFiles": "looks for the archived file's name without waiting for it",
         "DDFileLoggerTests/testExplicitLogFileRolling": "waits for a block that was sent after the one with the archived file's name, but may overtake it"}


def check(app):
    suite.check(app, 62, races=RACES)
