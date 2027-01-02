"""The JSON of JSONModel's tests, at the top of the app."""
import shutil


def build(app, nib, car, src):
    for p in (src / "JSONModel/Examples/Tests/Data").glob("*.json"):
        shutil.copy(p, app / p.name)
