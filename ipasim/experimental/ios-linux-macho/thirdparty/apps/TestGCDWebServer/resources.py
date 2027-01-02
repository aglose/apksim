"""What GCDWebServer's Run-Tests.sh sets up: the recorded requests and responses, and the folder that the servers show."""
import plistlib
import shutil
import struct
import zipfile

JANUARY = 1388534400  # 2014-01-01 00:00 GMT, which the script gives to the folders and Recorded.m to the movie


def build(app, nib, car, src):
    tests = src / "GCDWebServer/Tests"
    dates = {}
    with zipfile.ZipFile(tests / "Payload.zip") as z:
        for i in z.infolist():
            if i.filename.startswith("Payload/"):
                z.extract(i, app)
                kind, _, _, modified = struct.unpack("<HHII", i.extra[:12])  # Info-ZIP's old extra field: seconds since 1970
                assert kind == 0x5855
                dates[i.filename[8:]] = JANUARY if i.is_dir() else modified
    shutil.copy(tests / "Sample-Movie.mp4", app)
    (app / "Dates.plist").write_bytes(plistlib.dumps(dates))
    for name in ("HTMLFileUpload", "HTMLForm", "WebServer", "WebServer-Sample-Movie", "WebUploader"):
        shutil.copytree(tests / name, app / "Recorded" / name)
    shutil.copytree(src / "GCDWebServer/GCDWebUploader/GCDWebUploader.bundle", app / "GCDWebUploader.bundle")
