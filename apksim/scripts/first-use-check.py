#!/usr/bin/env python3
"""Offline checks for scripts/first-use.py and the installer. No APK launches or network."""
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import zipfile

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("first_use", HERE / "first-use.py")
bench = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bench)


class FirstUse(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()

    def test_observed_transition(self):
        for button in ("CHECK KEYBOARD", "Check keyboard"):
            with self.subTest(button=button):
                replies = iter(["ime: not checked " + button, "tapped 1,2", "ime: visible=false"])
                commands = []

                def send(cmd):
                    commands.append(cmd)
                    return next(replies)

                bench.interact(send)
                self.assertEqual(commands, ["nodes", "tap-text Check keyboard", "nodes"])

    def test_missing_screen_rejected_tap_and_no_effect(self):
        initial = "ime: not checked CHECK KEYBOARD"
        for replies in [["ime: visible=true"], [initial, "not found"], [initial, "tapped 1,2", initial]]:
            with self.subTest(replies=replies), self.assertRaises(ValueError), \
                    patch.object(bench.time, "monotonic", side_effect=[0, 11]):
                bench.interact(lambda cmd: replies.pop(0))

    def test_checksum_before_extraction(self):
        args = SimpleNamespace(route="linux", version="1.2.3", archive=None)
        commands = []

        def fake(*cmd):
            commands.append(cmd)
            for i, arg in enumerate(cmd):
                if arg == "-o":
                    cmd[i+1].write_bytes(b"bad")

        with patch.object(bench, "run", fake), self.assertRaises(ValueError):
            bench.install(args, self.root, {"arch": "x64"}, lambda stage: None)
        self.assertEqual(len(commands), 1)
        self.assertIn("--parallel", commands[0])
        self.assertIn("--fail-early", commands[0])
        self.assertEqual(commands[0].count("-o"), 2)

    def test_mixed_windows_tools(self):
        tools = self.root / "jdk 22" / "bin"
        tools.mkdir(parents=True)
        for name in ("java.exe", "javac.exe", "jar.exe"):
            (tools / name).touch()
        with patch.dict(os.environ, {"JAVA_HOME": "", "PATH": "older JDK"}), \
                patch.object(bench.shutil, "which", return_value=str(tools / "javac.exe")):
            env = bench.windows_jdk()
            self.assertEqual(env["JAVA_HOME"], str(tools.parent))
            self.assertEqual(env["PATH"].split(os.pathsep)[0], str(tools))
            self.assertEqual(os.environ["PATH"], "older JDK")
            with patch.dict(os.environ, {"JAVA_HOME": str(tools.parent), "APKSIM_JDK": "another JDK"}):
                env = bench.windows_jdk()
                self.assertEqual(env["JAVA_HOME"], str(tools.parent))
                self.assertNotIn("APKSIM_JDK", env)
                self.assertEqual(os.environ["APKSIM_JDK"], "another JDK")
            (tools / "jar.exe").unlink()
            with self.assertRaisesRegex(ValueError, "JAVA_HOME"):
                bench.windows_jdk()

    def test_windows_legacy_archive(self):
        self.check_windows_archive("")

    def test_windows_monorepo_archive(self):
        self.check_windows_archive("apksim/")

    def check_windows_archive(self, prefix):
        args = SimpleNamespace(route="windows-art", version="1.2.3")

        def fake(url, path):
            self.assertTrue(url.endswith("/refs/tags/v1.2.3"))
            with zipfile.ZipFile(path, "w") as z:
                z.writestr(f"apksim-1.2.3/{prefix}scripts/build-art.ps1", "")
            return path.stat().st_size

        stages = []
        with patch.object(bench, "download", fake), patch.object(bench, "run") as run:
            cmd = bench.install(args, self.root, {}, stages.append)
        self.assertEqual(stages, ["download", "extract", "build"])
        self.assertTrue(run.call_args.args[-1].is_file())
        self.assertEqual(run.call_args.kwargs["cwd"], self.root / "apksim-1.2.3" / prefix)
        self.assertEqual(cmd[-3:], [self.root / "apksim-1.2.3/apksim.ps1", "--engine", "art"])

    def test_docker_local(self):
        report = {}
        details = json.dumps([{"Id": "sha256:example", "Architecture": "arm64", "Os": "linux"}])
        with patch.object(bench, "run", return_value=details) as run, patch.object(bench.subprocess, "Popen") as start:
            p = start.return_value.__enter__.return_value
            p.wait.return_value = 0
            p.stdout = io.BytesIO(b'{"launch": 4, "interaction": 3}\n')
            bench.docker(SimpleNamespace(image="local"), self.root, report, lambda stage: None)
        run.assert_called_once_with("docker", "image", "inspect", "local")
        cmd = start.call_args.args[0]
        self.assertIn("--pull=never", cmd)
        self.assertEqual(cmd[cmd.index("--network")+1], "none")
        self.assertEqual(report["inside_ms"]["interaction"], 3)

    def test_pull_selects_right_manifest_and_checks_image(self):
        report = {"arch": "x64"}
        manifests = [{"Descriptor": {"digest": "other", "platform": {"os": "unknown"}}},
                     {"Descriptor": {"digest": "right", "platform": {"os": "linux", "architecture": "amd64"}}}]
        layer = {"config": {"digest": "wanted"}, "layers": [{"size": 15}, {"size": 10}]}
        local = [{"Id": "different", "Architecture": "amd64", "Os": "linux"}]
        replies = ["", json.dumps(manifests), json.dumps(layer), "", json.dumps(local)]
        with patch.object(bench, "run", side_effect=replies) as run, self.assertRaisesRegex(ValueError, "changed"):
            bench.docker(SimpleNamespace(image=None, version="1.2.3"), self.root, report, lambda stage: None)
        self.assertEqual(run.call_args_list[3].args, ("docker", "pull", "ghcr.io/aglose/apksim@right"))
        self.assertEqual(report["compressed_layer_bytes"], 25)

    def test_docker_image_stores(self):
        info = {"Descriptor": {"digest": "manifest", "platform": {"os": "linux", "architecture": "arm64"}}}
        data = {"config": {"digest": "config"}, "layers": [{"size": 11}]}
        for digest in ("manifest", "config"):
            local = [{"Id": digest, "Architecture": "arm64", "Os": "linux"}]
            replies = ["", json.dumps(info), json.dumps(data), "", json.dumps(local)]
            with patch.object(bench, "run", side_effect=replies), patch.object(bench.subprocess, "Popen") as start:
                p = start.return_value.__enter__.return_value
                p.wait.return_value = 0
                p.stdout = io.BytesIO(b'{"launch": 4, "interaction": 3}\n')
                report = {"arch": "arm64"}
                bench.docker(SimpleNamespace(image=None, version="1.2.3"), self.root, report, lambda stage: None)
                self.assertEqual(report["image_id"], digest)
                self.assertEqual(report["manifest_digest"], "manifest")

    @unittest.skipIf(os.name == "nt", "Mac shell script")
    def test_install_checks_both_transfers(self):
        # Private file:// mirror. No simulator or user installation is involved.
        name = "apksim-1.2.3-macos-arm64"
        mirror = self.root / "mirror"
        mirror.mkdir()
        tree = self.root / name
        (tree / "work").mkdir(parents=True)
        (tree / "work/release").write_text("1.2.3")
        (tree / "apksim").write_text("")
        # A release up to 0.112.0 has the .tar.gz alone. A later one has both, and the .tar.xz is the one to use.
        for kind in ("gz", "xz"):
            with self.subTest(kind):
                self.install_from(name, mirror, tree, kind)

    def install_from(self, name, mirror, tree, kind):
        archive = mirror / f"{name}.tar.{kind}"
        with tarfile.open(archive, "w:" + kind) as tar:
            tar.add(tree, name)
        fake = self.root / "uname"
        fake.write_text('#!/bin/sh\nif [ "$1" = -s ]; then echo Darwin; else echo arm64; fi\n')
        fake.chmod(0o755)
        env = dict(os.environ, HOME=str(self.root), PATH=str(self.root) + os.pathsep + os.environ["PATH"],
                   APKSIM_VERSION="1.2.3", APKSIM_PREFIX=str(self.root / kind / "prefix"), APKSIM_BIN=str(self.root / kind / "bin"),
                   APKSIM_DOWNLOAD_URL=mirror.as_uri())
        sums = mirror / "SHA256SUMS"
        sums.unlink(missing_ok=True)
        good = bench.sha(archive) + "  " + archive.name + "\n"
        other = "" if kind == "gz" else "0" * 64 + f"  {name}.tar.gz\n"
        for mode in ("no sums", "no archive", "wrong hash", "valid"):
            if mode != "no sums":
                sums.write_text(other + (good if mode != "wrong hash" else "0" * 64 + good[64:]))
            if mode == "no archive":
                archive.rename(self.root / "copy")
            result = subprocess.run(["bash", HERE.parent / "install.sh"], env=env, capture_output=True, timeout=15)
            if mode == "no archive":
                (self.root / "copy").rename(archive)
            self.assertEqual(result.returncode == 0, mode == "valid", result.stderr)
            self.assertEqual((self.root / kind / "bin/apksim").is_file(), mode == "valid")


if __name__ == "__main__":
    unittest.main()
