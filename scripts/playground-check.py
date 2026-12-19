#!/usr/bin/env python3
"""Check the website's local launcher without an Android device, Google account or network."""
import hashlib
import importlib.util
import io
import os
import json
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
                    return "package:com.example.app  installer=com.android.vending uid:10234\n"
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

    def test_device_error(self):
        with patch.object(play.shutil, "which", return_value="adb"), patch.object(
                subprocess, "check_output", side_effect=subprocess.CalledProcessError(1, ["adb"])):
            with self.assertRaisesRegex(ValueError, "ANDROID_SERIAL"):
                play.device(self.folder, self.package)

    def test_release(self):
        with patch.object(play, "urlopen", side_effect=[
                io.BytesIO(b'{"tag_name":"v1.2.3"}'), io.BytesIO(self.apk)]) as get:
            self.assertEqual(play.sample(self.folder).read_bytes(), self.apk)
            self.assertTrue(get.call_args.args[0].endswith("/v1.2.3/apksim-testapp-1.2.3.apk"))

    def test_local_session(self):
        with patch.object(subprocess, "Popen") as start, patch.object(play, "build_opener") as opener, \
                patch.object(play.webbrowser, "open") as browser, patch("sys.stderr", io.StringIO()), \
                patch("sys.stdout", io.StringIO()):
            process = start.return_value.__enter__.return_value
            process.stderr = ["other output\n", "[serve] http://localhost:4567/  (1 app)\n"]
            process.wait.return_value = 0
            opener.return_value.open.return_value = io.BytesIO(b'[{"id":"c123"}]')
            play.serve(self.folder / "fixture.apks")
            self.assertEqual(opener.call_args.args[0].proxies, {})
            opener.return_value.open.assert_called_once_with("http://localhost:4567/api/apps", timeout=15)
            browser.assert_called_once_with("http://localhost:4567/?app=c123")
            self.assertEqual((self.folder / "apps.txt").read_text(), "fixture.apks\n")
            process.poll.return_value = None
            opener.return_value.open.side_effect = OSError()
            with self.assertRaisesRegex(ValueError, "local simulator"):
                play.serve(self.folder / "fixture.apks")
            process.terminate.assert_called_once()

    def test_site_and_cli_arguments(self):
        # The generated shell command and the local helper must agree on these arguments.
        cases = [
            ("device", "com.example.app", "", True),
            ("device", "com.example", "", True),
            ("device", "invalid", "", False),
            ("device", "com.example bad", "", False),
            ("device", "com.1bad", "", False),
            ("device", "com." + "a"*252, "", False),
            ("publisher", "com.example", "2100000000", True),
            ("publisher", "com.example", "2100000001", False),
            ("publisher", "com.example", "0", False),
            ("publisher", "com.example", "2.0", False),
        ]
        for source, package, version, valid in cases:
            args = [str(SCRIPT), source, package] + ([version] if version else [])
            with self.subTest(args=args), patch.object(sys, "argv", args), patch.object(
                    play.shutil, "which", return_value="apksim"), patch.object(play, source) as fetch, \
                    patch.object(play, "serve"), patch("sys.stderr", io.StringIO()), patch("sys.stdout", io.StringIO()):
                if valid:
                    play.main()
                    fetch.assert_called_once()
                else:
                    with self.assertRaises(SystemExit):
                        play.main()
                    fetch.assert_not_called()
        subprocess.run(["node", "-e", """
            const command = require("./launch.js"), assert = require("node:assert/strict");
            function check(result, args) {
              assert(result.text.endsWith('python3 -I "$helper" ' + args + String.fromCharCode(10) + ')'));
              assert(!result.text.includes("Downloads"));
            }
            for (const [source, pkg, version, valid] of JSON.parse(process.argv[1])) {
              const result = command(source, pkg, version);
              if (valid) check(result, [source, pkg, version].filter(Boolean).join(" "));
              else assert(result.error);
            }
            const store = "https://play.google.com/store/apps/details?id=";
            check(command("device", store+"com.example&hl=en"), "device com.example");
            assert(command("device", store+"com.example&id=com.other").error);
            assert(command("device", "https://example.com/store/apps/details?id=com.example").error);
            check(command("sample"), "sample");
            for (const site of ["latest", "dev", "0.95.0", "other"]) {
              globalThis.location = {pathname: "/" + site + "/site-assets/playground/"};
              const expected = site === "other" ? "latest" : site;
              assert(command("sample").text.includes("https://apksim.dev/" + expected + "/site-assets/playground/apksim-play.py"));
            }
        """, json.dumps(cases)], cwd=SCRIPT.parent, check=True)

    def test_live_client(self):
        subprocess.run(["node", str(ROOT / "scripts/playground-live-check.cjs")], check=True)

    def test_helper_digest(self):
        digest = hashlib.sha256(SCRIPT.read_bytes()).hexdigest()
        self.assertIn(f'const digest = "{digest}"', SCRIPT.with_name("launch.js").read_text(),
                      "Update the digest in launch.js to " + digest)

    def test_launch_command(self):
        # Run the generated command offline with both a matching and a stale download.
        command = subprocess.check_output(
            ["node", "-p", 'require("./launch.js")("sample").text'], cwd=SCRIPT.parent, text=True)
        env = dict(os.environ, PATH=str(self.folder) + os.pathsep + os.environ["PATH"],
                   TMPDIR=str(self.folder), APK_HELPER=str(SCRIPT))
        for name, code in [
            ("curl", 'while [ "$#" -gt 1 ] && [ "$1" != -o ]; do shift; done; cp "$APK_HELPER" "$2"'),
            ("python3", 'test "$1" = -I && cmp "$2" "$APK_HELPER" && test "$3" = sample && echo "started"'),
        ]:
            exe = self.folder / name
            exe.write_text("#!/bin/sh\n" + code + "\n")
            exe.chmod(0o700)
        for shell in ("bash", "zsh"):
            if not play.shutil.which(shell):
                continue
            with self.subTest(shell=shell):
                run = subprocess.run([shell, "-c", command], env=env, text=True, capture_output=True)
                self.assertEqual(run.returncode, 0, run.stderr)
                self.assertIn("started", run.stdout)
                self.assertEqual(list(self.folder.glob("tmp.*")), [])
                run = subprocess.run([shell, "-c", command], env=dict(env, APK_HELPER=str(self.folder / "curl")),
                                     text=True, capture_output=True)
                self.assertNotEqual(run.returncode, 0)
                self.assertNotIn("started", run.stdout)
                self.assertIn("Reload the playground", run.stderr)
                self.assertEqual(list(self.folder.glob("tmp.*")), [])

    def test_non_apk(self):
        path = self.folder / "error.apk"
        path.write_bytes(b"not an APK")
        with self.assertRaises(ValueError):
            play.check_apk(path)


if __name__ == "__main__":
    unittest.main()
