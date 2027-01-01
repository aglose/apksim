"""SSZipArchive's archives, a folder with an executable in it, and the files to pack, at the top of the app."""
import shutil


def build(app, nib, car, src):
    tests = src / "SSZipArchive/Example/ObjectiveCExampleTests"
    for p in [*(tests / "Fixtures").iterdir(), *(tests / "Multi_Zip_Test").iterdir()]:
        (shutil.copytree if p.is_dir() else shutil.copy)(p, app / p.name)
