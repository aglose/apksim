#!/usr/bin/env python3
"""Fetches the libraries that `build.py thirdparty` compiles, at fixed commits. Their code is not kept in this repository.

  thirdparty/fetch.py DEST [LIBRARY...]     unpacks what is needed of each into DEST/<library>, unless it is there already

Each comes from its GitHub archive, or, when $APKSIM_THIRDPARTY_CLONES names a folder with git clones in <owner>/<repository>
that hold the commit, from there. Either is used only if the SHA-256 over the names and contents of the files matches, so
that a different compression of the same archive does no harm. Needs only Python (and git for clones).
"""
import hashlib
import io
import os
import pathlib
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request

# library: (owner/repository, commit, SHA-256 of what is wanted, wanted prefixes)
LIBRARIES = {
    "AFNetworking": ("AFNetworking/AFNetworking", "d9f589cc2c1fe9d55eb5eea00558010afea7a41e", "4bab3feac2d8f2efe3f2c6f86c6a2ba8219d3028aeb785fe6948969d0870d102",
                     ("LICENSE", "AFNetworking/", "UIKit+AFNetworking/", "Framework/AFNetworking.h", "Example/main.m", "Example/Classes/", "Example/Prefix.pch",
                      "Example/iOS Example/", "Example/Assets.xcassets/profile-image", "Tests/")),
    "SDWebImage": ("SDWebImage/SDWebImage", "c3ad5e1a9bf55c9b76d4c362430b5fcded96c502", "8cb07688fc57ee69046c542cfd375778996ff44ac07a506efacbb9a3e41a1eff",
                   ("LICENSE", "SDWebImage/", "WebImage/SDWebImage.h", "Examples/SDWebImage Demo/", "Tests/Tests/")),
    "Masonry": ("SnapKit/Masonry", "8bd77ea92bbe995e14c454f821200b222e5a8804", "a53be199fbfe8dd528b89045998ac5cd98c8ab8b37a40c584dfb2321ce9e94bf",
                ("LICENSE", "Masonry/", "Examples/Masonry iOS Examples/", "Tests/")),
    "FMDB": ("ccgus/fmdb", "9affbae94f9cbc5ef88261fbd0fb6dac86d3781b", "af05c589040fd361baec30e30c891e345384865e37a41f0f97fe6022cfa2ce4d", ("LICENSE.txt", "src/", "Tests/")),
    "MBProgressHUD": ("jdg/MBProgressHUD", "65c2c696d68f3fe7252f1a46e99e4f16236e37f5", "3eb6c2f448215e67e0a98bb646bf47136df6a1b9b1c23a489ac6bfb0d481b04c",
                      ("LICENSE", "MBProgressHUD.h", "MBProgressHUD.m", "MBProgressHUD-Prefix.pch", "Demo/HudDemo/", "Demo/HudTests/")),
    "CocoaLumberjack": ("CocoaLumberjack/CocoaLumberjack", "c2854577b6ad72dd81a322258189f484ba3e583d", "a32c9374d0ddb5031da8616d0710ef7cd08ef08fdcaa2137e7bdb0aa1af4e923",
                        ("LICENSE", "Sources/CocoaLumberjack/", "Tests/CocoaLumberjackTests/", "Demos/")),
    "Mantle": ("Mantle/Mantle", "2a8e2123a3931038179ee06105c9e6ec336b12ea", "9c3ac9ef5d7627545c0408a90dde4c5f5bf922dc29abb56904699469b286ed10", ("LICENSE.md", "Mantle/", "MantleTests/")),
    "IQKeyboardManager": ("hackiftekhar/IQKeyboardManager", "0ea3febb36cfcec2afb5841fd8809a9c0fa545b3",
                          "a53d947566a040aa182cb07b43932c8ea099eebd42fb635af4f43afadf6343ea", ("LICENSE.md", "IQKeyboardManager/")),
    "DZNEmptyDataSet": ("dzenbot/DZNEmptyDataSet", "9bffa69a83a9fa58a14b3cf43cb6dd8a63774179",
                        "83d78a991b02a7f36613732320fc293482d32740e769188b1d7eb03aee6a9a11", ("LICENSE", "Source/")),
    "FDFullscreenPopGesture": ("forkingdog/FDFullscreenPopGesture", "44ddc103fd7ce7ffd5250b5a39ee69aca4465c95",
                               "9583f3bfc6bb87a6870caeb1745b29c7d047b5d45dd53e88a68ab720d8831425", ("LICENSE", "FDFullscreenPopGesture/")),
    "FDTemplateLayoutCell": ("forkingdog/UITableView-FDTemplateLayoutCell", "c624e4db4c6bc3723ba971218aa5454dd59c7415",
                             "34fa37665f3b7faac250a9b3abfe7ff73846d3cb462ed1ccf2b94be1f920a55b", ("LICENSE", "Classes/")),
    "MJRefresh": ("CoderMJLee/MJRefresh", "5647d82cd7e0de8c59980c6cb2afff173978f481", "2611f130ccd68036aabcd291aed1c70fe939a5343f6eff6989189929c9051db9",
                  ("LICENSE", "MJRefresh/")),
    "SVProgressHUD": ("SVProgressHUD/SVProgressHUD", "ece669b5010693024572bcf7bfd5ebede904859f", "d510a4f5afde6c9103bdae2b4470bd65ed8f76edb7c043340b3f971e5a1b95a5",
                      ("LICENSE", "SVProgressHUD/")),
    "SDCycleScrollView": ("gsdios/SDCycleScrollView", "f618f4655f69c1d2b455170dc6ef39603f521aee", "57e487694d9ab3b9458189e8f7ad6d80055993d5417fb735cc7aae0eb1db5af1",
                          ("LICENSE", "SDCycleScrollView/Lib/")),
    "FSCalendar": ("WenchaoD/FSCalendar", "df53e79c324ea5f9e3dcb03b35b2b324de901205", "7b59932a03a66488a4cfd455f190e039bd42eeb976e3cf6d56b94d7a4c9046a4",
                   ("LICENSE", "FSCalendar/")),
    "HMSegmentedControl": ("HeshamMegid/HMSegmentedControl", "a2852bd7fe75e0e40d832873ceb0f0a4ec1b8350", "0df658d0bebce4eba59a9618e74bc43f3139b888207167160a7b4f06a9cffeed",
                           ("LICENSE.md", "HMSegmentedControl/")),
    "iCarousel": ("nicklockwood/iCarousel", "c9e043e1fa767f88d31de8dae95585345e8e7676", "ee16d2cba98a99a350a73832774ef09ebd2ca36ceb0a36fc26d8bc4ec771902e",
                  ("LICENCE.md", "iCarousel/")),
    "Toast": ("scalessec/Toast", "46a5d1c11987bed95543323154b46cccdff0deca", "b8cd28719eec63290bf8f8e21667dca305415fda21ed58f973b8815b8e98e76a",
              ("LICENSE", "Toast/")),
    "PureLayout": ("PureLayout/PureLayout", "8849cc9918c4d72c072cd4dd3827c2c1025697ab", "4846db847763483f797074b0f6dadc7f18307b8407afeb0a69bb1a349ae161e7",
                   ("LICENSE", "PureLayout/PureLayout/", "PureLayout/PureLayoutTests/")),
    "SWRevealViewController": ("John-Lluch/SWRevealViewController", "bb4a110989d67a5fc5f5c533cacc92f6cb02f5e2", "2ef03e7b73c756368278604f96ac6e2f50c08e1b4bf17c92447c058c5b11a087",
                               ("LICENSE.txt", "SWRevealViewController/")),
    "MMDrawerController": ("mutualmobile/MMDrawerController", "08b153860e26ddbe6b8906909fb30e32c670a9f4", "450bc37a9f6a9d191460e3acda52b40729daac26dd7be9a0c9025a01930cd35e",
                           ("LICENSE", "MMDrawerController/")),
    "YYKit": ("ibireme/YYKit", "4e1bd1cfcdb3331244b219cbd37cc9b1ccb62b7a", "f9d5d2b82d4b4e01baf950d29182ecc1960a1a0786e7dd5dc2d8f8ff24a9777f", ("LICENSE", "YYKit/", "Demo/YYKitDemo/")),
    "TTTAttributedLabel": ("TTTAttributedLabel/TTTAttributedLabel", "e73ed542ee311873ba501aba087f4126d4cd864d", "c0d6599f8ed8e4318f4d6b27c3f147259716b221da9c25b5ccb72fc7cf367c42", ("LICENSE", "TTTAttributedLabel/", "Example/")),
    "pop": ("facebookarchive/pop", "87d1f8b74cdaa4699d7a9f6be1ff5202014c581f", "b4df59eec3843bdd6245781256e361aa1227af5a14f14d4192ace79eb0755d7e", ("LICENSE", "PATENTS", "pop/", "pop-tests/")),
    "Lottie": ("airbnb/lottie-ios", "65402f3cf81e9148bc6daad1d6e5f8e310169711", "963e7c64699525900d46fd366bb21cb7054ba794a921af5fda0d990f1e7227af", ("LICENSE", "lottie-ios/", "Example/Tests/", "Example/lottie-ios/")),
    "FLEX": ("FLEXTool/FLEX", "dac6130e0c7aca0bbf7ff8c0b57ba284776bfdff", "5d649eadf33ff0bec70b584df365f254d01a5de018e61c352160429a03ad5c97", ("LICENSE", "Classes/", "FLEXTests/")),
    "ReactiveObjC": ("ReactiveCocoa/ReactiveObjC", "1af6617f007cae727dce48d2031cc1e66d06f04a", "f38b9f01f71a5e50880a81b2819277e36f16f3d58fdeec1b33ededd158b93409", ("LICENSE.md", "ReactiveObjC/", "ReactiveObjCTests/")),
    "KVOController": ("facebookarchive/KVOController", "1ee564830a466f96e86c403f55fbe125c04af5f4", "daa5aa044fee915f65f489e1b952b66f2f4239cbf0812b25366b938e1763090a", ("LICENSE", "FBKVOController/", "FBKVOControllerTests/")),
    "JSONModel": ("jsonmodel/jsonmodel", "78f8da09899348e203cd9ac7b729c92b4a24c458", "20c5a37b7d739524d2331132ac4444440240877b5d37d2b60bef8181fd892a8a", ("LICENSE", "JSONModel/", "Examples/Tests/")),
    "MJExtension": ("CoderMJLee/MJExtension", "03ceefbcb51be045e0b4d252442a2fb2939d52ae", "ddac4ca49a0988540d1c752eac8801c508d31abc032caec8f6ced28108966457", ("LICENSE", "MJExtension/", "MJExtensionTests/")),
    "GCDWebServer": ("swisspol/GCDWebServer", "c6d118f4ecc1d9c2c6130fe8522b50889e78524b", "e3ab3df7658ee2f44bb01e9d9f2b7799be69c1d801582813f1f2faa2782e0aa8",
                     ("LICENSE", "GCDWebServer/", "GCDWebDAVServer/", "GCDWebUploader/", "Frameworks/", "Tests/")),
    "CocoaAsyncSocket": ("robbiehanson/CocoaAsyncSocket", "5ddba5e72f38e56010dbfac08b44478ee5000c0c", "052cc01ad6dda6f09ef8164bdcd43507c855a756a70f4b6556cb860452fea88a", ("LICENSE.txt", "Source/GCD/", "Tests/Shared/ObjC/")),
    "SSZipArchive": ("ZipArchive/ZipArchive", "acc61be58181e635ae77718e66530b4ee7dea4be", "dd0012b69ef3a69a2e270618eee90c10dad5396d5e38eb9366d13de3081670f8", ("LICENSE.txt", "SSZipArchive/", "Example/ObjectiveCExampleTests/")),
    "WebViewJavascriptBridge": ("marcuswestin/WebViewJavascriptBridge", "9a1ae72d99241065cdad6e56f9474c107820e61a", "eec0bf1173dd9592ca684379e243d08ac83728fa2f7b39a7bf13c870c2f28a10", ("LICENSE", "WebViewJavascriptBridge/", "Example Apps/ExampleApp-iOS/")),
}


def archive(repo, commit):
    """The commit as a tar stream whose names start with one folder, and where it is from."""
    clones = os.environ.get("APKSIM_THIRDPARTY_CLONES")
    clone = pathlib.Path(clones, *repo.lower().split("/")) if clones else None
    if clone and clone.is_dir():
        r = subprocess.run(["git", "-C", clone, "archive", "--format=tar", "--prefix=x/", commit], capture_output=True)
        if r.returncode:
            sys.exit(f"thirdparty/fetch.py: {clone}: {r.stderr.decode().strip()}")
        return r.stdout, str(clone)
    url = f"https://codeload.github.com/{repo}/tar.gz/{commit}"
    try:
        with urllib.request.urlopen(url, timeout=60) as r:
            return r.read(), url
    except OSError as e:
        sys.exit(f"thirdparty/fetch.py: {url}: {e}")


def fetch(dest, name):
    repo, commit, want, wanted = LIBRARIES[name]
    dest = pathlib.Path(dest) / name
    mark = dest / ".fetched"
    if mark.exists() and mark.read_text() == want:
        return dest
    data, origin = archive(repo, commit)
    files = {}
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:*") as tar:
        for m in tar:
            path = m.name.split("/", 1)[-1]
            if m.isfile() and path.startswith(wanted) and ".." not in path.split("/"):
                files[path] = tar.extractfile(m).read()
    h = hashlib.sha256()
    for path in sorted(files):
        h.update(path.encode() + b"\0" + hashlib.sha256(files[path]).digest())
    if h.hexdigest() != want:
        sys.exit(f"thirdparty/fetch.py: {name} from {origin}: the SHA-256 of its files is {h.hexdigest()}, not {want}")
    dest.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dest.parent) as t:
        fresh = pathlib.Path(t) / "src"
        for path, content in files.items():
            (fresh / path).parent.mkdir(parents=True, exist_ok=True)
            (fresh / path).write_bytes(content)
        (fresh / ".fetched").write_text(want)
        if dest.exists():
            shutil.rmtree(dest)
        fresh.rename(dest)
    print(f"fetched {name} from {origin} into {dest}")
    return dest


if __name__ == "__main__":
    if len(sys.argv) < 2 or set(sys.argv[2:]) - set(LIBRARIES):
        sys.exit(__doc__)
    for each in sys.argv[2:] or LIBRARIES:
        fetch(sys.argv[1], each)
