"""The pages that GCDWebUploader sends to browsers."""
import shutil


def build(app, nib, car, src):
    shutil.copytree(src / "GCDWebServer/GCDWebUploader/GCDWebUploader.bundle", app / "GCDWebUploader.bundle")
