#!/usr/bin/env python3
"""Check the website's local launcher without an Android device, Google account or network."""
import importlib.util
import io
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "website/assets/playground/apksim-play.py"
# Avoid creating a __pycache__ in the published site assets.
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("playground", SCRIPT)
play = importlib.util.module_from_spec(spec)
spec.loader.exec_module(play)


class LauncherCheck(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name)
        self.package = "com.example.app"
        apk = io.BytesIO()
        with ZipFile(apk, "w") as z:
            z.writestr("AndroidManifest.xml", b"stub")
        self.apk = apk.getvalue()

    def test_play_install(self):
        for files in (["base.apk"], ["base.apk", "split_config.arm64_v8a.apk"]):
            def adb(args, **kwargs):
                if args[1] == "pull":
                    Path(args[3]).write_bytes(self.apk)
                    return ""
                if args[3] == "list":
                    return "package:com.example.app  installer=com.android.vending\n"
                self.assertEqual(args[3:], ["path", self.package])
                return "".join("package:/data/app/test/" + file + "\n" for file in files)

            with patch.object(play.shutil, "which", return_value="adb"), patch.object(
                    subprocess, "check_output", side_effect=adb):
                path = play.device(self.folder, self.package)
            if len(files) == 1:
                self.assertEqual(path.read_bytes(), self.apk)
            else:
                with ZipFile(path) as z:
                    self.assertEqual(z.namelist(), ["base.apk", "split-1.apk"])
                    self.assertEqual(z.read("split-1.apk"), self.apk)

    def test_reject_wrong_installer_and_partial_match(self):
        for record in ["package:com.example.app installer=null",
                       "package:com.example.app.extra installer=com.android.vending", ""]:
            with patch.object(play.shutil, "which", return_value="adb"), patch.object(
                    subprocess, "check_output", return_value=record) as adb:
                with self.assertRaisesRegex(ValueError, "Google Play installation"):
                    play.device(self.folder, self.package)
                adb.assert_called_once()

    def test_publisher(self):
        class Download:
            def raise_for_status(self):
                pass

            def json(self):
                return {"generatedApks": [{"generatedUniversalApk": {"downloadId": "test/id"}}]}

            def iter_content(self, size):
                return [apk]

            def __enter__(self):
                return self

            def __exit__(self, *args):
                pass

        apk = self.apk
        with patch.dict(sys.modules, google=None):
            with self.assertRaisesRegex(ValueError, "Install google-auth"):
                play.publisher(self.folder, self.package, "23")
        with patch.object(play, "play_session") as session:
            get = session.return_value.__enter__.return_value.get
            get.return_value = Download()
            path = play.publisher(self.folder, self.package, "23")
            self.assertEqual(path.read_bytes(), self.apk)
            self.assertEqual(get.call_args_list[0].args[0],
                             "https://androidpublisher.googleapis.com/androidpublisher/v3/applications/"
                             "com.example.app/generatedApks/23")
            self.assertTrue(get.call_args.args[0].endswith("/downloads/test%2Fid:download"))
            self.assertEqual(get.call_args.kwargs["params"], {"alt": "media"})
            get.return_value.json = lambda: {"generatedApks": [{}]}
            with self.assertRaisesRegex(ValueError, "No universal"):
                play.publisher(self.folder, self.package, "23")

    def test_non_apk(self):
        path = self.folder / "error.apk"
        path.write_bytes(b"not an APK")
        with self.assertRaises(ValueError):
            play.check_apk(path)


if __name__ == "__main__":
    unittest.main()
