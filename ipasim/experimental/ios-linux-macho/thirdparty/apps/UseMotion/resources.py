"""The animations of Lottie's example app, at the top of the app as its project copies them."""
import shutil


def build(app, nib, car, src):
    for p in sorted((src / "Lottie/Example/Tests").rglob("*.json")):
        shutil.copy(p, app / p.name)
