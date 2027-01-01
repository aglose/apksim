"""CocoaAsyncSocket's own tests."""
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parents[2] / "xctest"))
import suite  # noqa: E402

WHY = "it waits for the client's connection, which is there before the server's thread has accepted it"
RACES = {f"GCDAsyncSocketConnectionTests/testConnectionWithAnIPv{v}OnlyServer": WHY for v in (4, 6)}


def check(app):
    suite.check(app, 12, races=RACES, chance=("Address already in use", "it takes a port at random, which another program had"))
