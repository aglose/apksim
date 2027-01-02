"""AFNetworking's test certificates and picture, where Xcode puts them: files at the top, the certificate chains as folders."""
import shutil


def build(app, nib, car, src):
    for p in sorted((src / "AFNetworking/Tests/Resources").rglob("*")):
        if p.is_file():
            folder = app / p.parent.name if p.parent.name.endswith(("TrustChain", "TrustChainPath1", "TrustChainPath2")) else app
            folder.mkdir(exist_ok=True)
            shutil.copy(p, folder / p.name)
