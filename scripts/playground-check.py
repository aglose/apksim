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
from types import SimpleNamespace
from unittest.mock import MagicMock, patch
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

    def test_download_route(self):
        listing = "https://play.google.com/store/apps/details?id=" + play.ONEPASSWORD
        self.assertEqual(play.pasted_package(listing + "&hl=en"), play.ONEPASSWORD)
        for url in (listing + "&id=com.other", listing.replace("play.google.com", "other.example"),
                    listing.replace("https:", "http:"), listing.replace(play.ONEPASSWORD, "com.other")):
            with self.assertRaises(ValueError):
                play.pasted_package(url)
        js = SCRIPT.with_name("launch.js").read_text()
        for value in (play.MIRROR, play.SIGNER, play.ONEPASSWORD):
            self.assertIn(value, js)

    def test_browser_download(self):
        path = self.folder / "cached.apkm"
        page = MagicMock()
        page.url = play.MIRROR
        page.title.return_value = "APKMirror"
        download = page.expect_download.return_value.__enter__.return_value.value
        download.save_as.side_effect = lambda dest: dest.write_bytes(b"wrong")
        with self.assertRaisesRegex(ValueError, "differs"):
            play.browser_download(page, path)
        self.assertFalse(path.exists())
        with patch.object(play, "pinned_bundle", return_value=True):
            play.browser_download(page, path)
        self.assertTrue(path.exists())
        page.get_by_role.return_value.first.click.assert_called()
        page.title.return_value = "Attention Required"
        with self.assertRaisesRegex(ValueError, "declined"):
            play.browser_download(page, path)

    def test_mirror_cli(self):
        source = self.folder / "app.apk"
        source.write_bytes(self.apk)
        args = [str(SCRIPT), "mirror", self.package, "a"*64, "--file", str(source)]
        with patch.object(sys, "argv", args), patch.object(play.shutil, "which", return_value="docker") as which, \
                patch.object(play, "verify_apk") as verify, patch.object(play, "docker_serve") as serve, \
                patch("sys.stderr", io.StringIO()):
            play.main()
            verify.assert_called_once()
            serve.assert_called_once()
            self.assertFalse(serve.call_args.args[0].exists())
            which.return_value = None
            with self.assertRaises(SystemExit):
                play.main()
            which.return_value = "docker"
            args[3] = "invalid"
            with self.assertRaises(SystemExit):
                play.main()
            serve.assert_called_once()

    def test_mirror_limits(self):
        source = self.folder / "download.apkm"
        for count in (0, 257):
            with ZipFile(source, "w") as z:
                for i in range(count):
                    z.writestr(f"{i}.apk", self.apk)
            with self.assertRaisesRegex(ValueError, "256"):
                play.mirror(self.folder, self.package, "a"*64, source)
        with ZipFile(source, "w") as z:
            z.writestr("base.apk", self.apk)
        with patch.object(play.ZipFile, "infolist") as parts:
            for size, flags in ((1024**3 + 1, 0), (20, 1)):
                parts.return_value = [SimpleNamespace(filename="base.apk", file_size=size, flag_bits=flags)]
                with self.assertRaisesRegex(ValueError, "unencrypted"):
                    play.mirror(self.folder, self.package, "a"*64, source)

    def test_sdk_tool_prefers_latest_stable(self):
        for version in ("35.0.0-rc1", "34.0.0", "9.0.0"):
            folder = self.folder / "build-tools" / version
            folder.mkdir(parents=True)
            (folder / "aapt2").touch(mode=0o755)
        with patch.dict(os.environ, ANDROID_HOME=str(self.folder)), patch.object(play.shutil, "which", return_value=None):
            self.assertEqual(Path(play.sdk_tool("aapt2")).parent.name, "34.0.0")
            with self.assertRaisesRegex(ValueError, "Build Tools"):
                play.sdk_tool("apksigner")

    def test_pinned_cache_and_missing_playwright(self):
        digest = hashlib.sha256(b"test").hexdigest()
        cache = self.folder / "Library/Caches/apksim-play" / (digest + ".apkm")
        cache.parent.mkdir(parents=True)
        with patch.object(play, "BUNDLE_BYTES", 4), patch.object(play, "BUNDLE_SHA", digest), \
                patch.object(Path, "home", return_value=self.folder), patch.dict(sys.modules, {"playwright.sync_api": None}), \
                patch("sys.stdout", io.StringIO()):
            cache.write_bytes(b"test")
            self.assertEqual(play.automatic(), cache)
            for bad in (b"t", b"fake"):
                cache.write_bytes(bad)
                self.assertIsNone(play.automatic())
            with self.assertRaisesRegex(ValueError, "Install Playwright"):
                play.automatic(prompt=True)

    def test_browser_prompt(self):
        api = MagicMock()
        api.Error = RuntimeError
        driver = api.sync_playwright.return_value.__enter__.return_value
        page = driver.chromium.launch.return_value.new_page.return_value
        listing = "https://play.google.com/store/apps/details?id=" + play.ONEPASSWORD
        with patch.dict(sys.modules, {"playwright.sync_api": api}), patch.object(play, "pinned_bundle", return_value=False), \
                patch.object(play, "browser_download") as download, patch("sys.stdout", io.StringIO()) as out:
            page.wait_for_function.return_value.json_value.side_effect = ["invalid", listing, listing]
            cache = play.automatic(prompt=True)
            page.locator.return_value.fill.assert_called_once_with("")
            download.assert_called_once_with(page, cache)
            download.side_effect = ValueError("Unexpected bundle")
            self.assertIsNone(play.automatic(prompt=True))
            self.assertIn("Unexpected bundle", out.getvalue())
            page.wait_for_function.side_effect = api.Error("browser closed")
            with self.assertRaisesRegex(ValueError, "read the Play link"):
                play.automatic(prompt=True)

    def test_browser_cli(self):
        with patch.object(sys, "argv", [str(SCRIPT), "browser"]), patch.object(play.shutil, "which", return_value="docker"), \
                patch.object(play, "automatic", return_value=self.folder / "download.apkm") as auto, \
                patch.object(play, "mirror") as mirror, patch.object(play, "docker_serve") as serve, \
                patch.object(subprocess, "check_output", side_effect=subprocess.CalledProcessError(1, "osascript")):
            play.main()
            auto.assert_called_once_with(prompt=True)
            self.assertEqual(mirror.call_args.args[1:], (play.ONEPASSWORD, play.SIGNER, auto.return_value))
            serve.assert_called_once_with(mirror.return_value)
            auto.return_value = None
            with self.assertRaisesRegex(ValueError, "cancelled"):
                play.main()
            serve.assert_called_once()

    def test_local_image_timeout(self):
        with patch.dict(os.environ, APKSIM_PLAY_IMAGE="local:test"), patch.object(subprocess, "run") as run, \
                patch.object(subprocess, "check_output", return_value="127.0.0.1:4567") as output, \
                patch.object(play, "build_opener") as opener, patch.object(play.time, "sleep"), patch("sys.stdout", io.StringIO()):
            opener.return_value.open.side_effect = OSError()
            with self.assertRaisesRegex(ValueError, "did not become ready"):
                play.docker_serve(self.folder / "app.apks")
            output.assert_called_once()
            command = run.call_args_list[0].args[0]
            self.assertIn("local:test", command)
            self.assertEqual(run.call_args.args[0], ["docker", "rm", "-f", command[command.index("--name")+1]])

    def test_docker_session(self):
        with patch.dict(os.environ, APKSIM_PLAY_IMAGE=""), patch.object(subprocess, "run") as run, \
                patch.object(subprocess, "check_output") as output, patch.object(play, "build_opener") as opener, \
                patch.object(play.webbrowser, "open") as browser, patch("sys.stdout", io.StringIO()):
            output.return_value = "<no value>"
            with self.assertRaisesRegex(ValueError, "class loader"):
                play.docker_serve(self.folder / "app.apks")
            browser.assert_not_called()
            run.reset_mock()
            output.side_effect = ["1", "127.0.0.1:4567"]
            opener.return_value.open.return_value = io.BytesIO(b'[{"id":"c123"}]')
            browser.return_value = False
            with self.assertRaisesRegex(ValueError, "browser"):
                play.docker_serve(self.folder / "app.apks")
            command = run.call_args_list[1].args[0]
            for arg in ("127.0.0.1::8080", f"{self.folder}:/apps:ro", "--no-shell", "--cap-drop=ALL", "/apps/token",
                        "--security-opt=no-new-privileges", "--pids-limit=512", "--memory=2g"):
                self.assertIn(arg, command)
            token = (self.folder / "token").read_text()
            self.assertEqual(len(token), 64)
            browser.assert_called_once_with("http://127.0.0.1:4567/?app=c123&token=" + token)
            self.assertEqual(run.call_args.args[0], ["docker", "rm", "-f", command[command.index("--name")+1]])

    def test_mirror_import(self):
        signer = "a" * 64
        source = self.folder / "download.xapk"
        with ZipFile(source, "w") as z:
            z.writestr("../base.apk", self.apk)
            z.writestr("nested/config.apk", self.apk)
            z.writestr("ignore.json", "{}")
        with patch.object(play, "verify_apk") as verify:
            result = play.mirror(self.folder, self.package, signer, source)
            self.assertEqual(verify.call_count, 2)
            with ZipFile(result) as z:
                self.assertEqual(z.namelist(), ["part-1.apk", "part-2.apk"])
                self.assertEqual(z.read("part-2.apk"), self.apk)
            verify.side_effect = [None, ValueError("wrong signer")]
            with self.assertRaisesRegex(ValueError, "wrong signer"):
                play.mirror(self.folder, self.package, signer, source)
        source.write_bytes(b"not an archive")
        with self.assertRaises(ValueError):
            play.mirror(self.folder, self.package, signer, source)

    def test_publisher_certificate(self):
        signer = "a" * 64
        def verify(package, output):
            with patch.object(play, "sdk_tool", side_effect=lambda name: name), patch.object(
                    subprocess, "run", side_effect=[subprocess.CompletedProcess([], 0, stdout=value)
                                                   for value in (package, output)]):
                play.verify_apk(self.folder / "app.apk", self.package, signer)
        for prefix in ("Signer #1", "V3.0 Signer:"):
            report = prefix + " certificate SHA-256 digest: " + signer
            verify(self.package, report)
            with self.assertRaisesRegex(ValueError, "package"):
                verify("com.example.other", report)
            with self.assertRaisesRegex(ValueError, "certificate"):
                verify(self.package, report.replace(signer, "b"*64))
            with self.assertRaisesRegex(ValueError, "certificate"):
                verify(self.package, "Source Stamp " + report)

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
            self.assertEqual((self.folder / "apps.txt").read_text(), "fixture.apks -- --device 420x935@2\n")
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
            const fingerprint = "ab".repeat(32);
            check(command("mirror", store+"com.example", "", fingerprint), "mirror com.example "+fingerprint);
            assert(command("mirror", store+"com.example", "", fingerprint+";exit").error);
            assert(command("mirror", store+"com.example", "").error);
            assert(command("mirror", store+"com.onepassword.android", "").text.includes("mirror com.onepassword.android b35b68"));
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
