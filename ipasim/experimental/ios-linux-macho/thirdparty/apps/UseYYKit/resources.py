"""What YYKit's demo shows, at the top of the app as its project copies it."""
import shutil


def build(app, nib, car, src):
    for p in sorted((src / "YYKit/Demo/YYKitDemo").iterdir()):
        if p.suffix == ".bundle":
            shutil.copytree(p, app / p.name)
        elif p.suffix in (".json", ".png", ".jpg", ".gif", ".webp"):
            shutil.copy(p, app / p.name)
