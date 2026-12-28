#!/usr/bin/env python3
"""Exercise release signing decisions without a keychain or an Apple submission."""
import plistlib
import runpy
import subprocess
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import call, patch

sign = runpy.run_path(str(Path(__file__).with_name("sign-macos.py")))


class SigningChecks(unittest.TestCase):
    def test_headers(self):
        for header in ("cffaedfe0c000001", "cafebabe00000002", "cafebabf00000002"):
            self.assertTrue(sign["is_macho"](bytes.fromhex(header)))
        self.assertFalse(sign["is_macho"](bytes.fromhex("cafebabe00000042")))  # Java 22

    @patch("time.sleep")
    @patch("subprocess.run")
    def test_retry_only_failed_ticket(self, run, sleep):
        run.side_effect = [None, subprocess.CalledProcessError(1, "codesign"), None]
        sign["check_tickets"]([Path("java"), Path("client")])
        self.assertEqual([c.args[0][-1].name for c in run.call_args_list], ["java", "client", "client"])
        sleep.assert_called_once_with(10)

    @patch("time.monotonic", side_effect=[0, 598, 600])
    @patch("time.sleep")
    @patch("subprocess.run", side_effect=subprocess.CalledProcessError(1, "codesign"))
    def test_retry_deadline(self, run, sleep, clock):
        with self.assertRaises(subprocess.CalledProcessError):
            sign["check_tickets"]([Path("java")])
        sleep.assert_called_once_with(2)

    @patch("subprocess.run")
    def test_rejection_fetches_log_even_on_error(self, run):
        run.return_value = subprocess.CompletedProcess([], 1, '{"status":"Invalid","id":"test-id"}')
        with self.assertRaises(SystemExit):
            sign["submit"]("test.zip", ["--keychain-profile", "test"])
        self.assertEqual(run.call_args_list[-1], call(
            ("xcrun", "notarytool", "log", "test-id", "--keychain-profile", "test"), check=True))

    @patch("subprocess.run")
    def test_no_response_fails_closed(self, run):
        run.return_value = subprocess.CompletedProcess([], 1, "")
        with self.assertRaises(subprocess.CalledProcessError):
            sign["submit"]("test.zip", [])
        run.assert_called_once()

    def test_java_entitlements(self):
        # Signing drops Temurin's list: 0.99.0 to 0.103.0 lacked the last of these, and no Flutter app started (issue 1207).
        self.assertEqual(sign["JAVA_ENTITLEMENTS"], {f"com.apple.security.cs.{name}": True for name in (
            "allow-dyld-environment-variables", "allow-jit", "allow-unsigned-executable-memory", "disable-library-validation")})
        with tempfile.TemporaryDirectory() as directory:
            plist = sign["write_entitlements"](Path(directory))
            self.assertEqual(plistlib.loads(plist.read_bytes()), sign["JAVA_ENTITLEMENTS"])

    @patch("subprocess.run")
    def test_java_without_an_entitlement_is_refused(self, run):
        for name in sign["JAVA_ENTITLEMENTS"]:
            run.reset_mock()
            signed = {key: True for key in sign["JAVA_ENTITLEMENTS"] if key != name}
            run.return_value = subprocess.CompletedProcess([], 0, plistlib.dumps(signed), b"")
            with self.assertRaises(SystemExit):
                sign["check_java"](Path("java"), Path("unused"))
            run.assert_called_once()  # refused before anything is built or run

    def small_tree(self, root):
        lib, java = root / "work/runtime/lib", root / "work/jre/bin/java"
        lib.mkdir(parents=True)
        java.parent.mkdir(parents=True)
        native = "META-INF/native/libconscrypt_openjdk_jni-osx-aarch_64.dylib"
        for name, entry in (("conscrypt-openjdk-uber-1.jar", native), ("shadows-framework-1.jar", "other")):
            with zipfile.ZipFile(lib / name, "w") as jar:
                jar.writestr(entry, b"")
        for path, kind in ((java, 2), (java.with_name("keytool"), 2), (root / "work/runtime/libhost.dylib", 6),
                           (root / "work/runtime/apksim-jsengine", 2), (root / "work/runtime/helper", 2)):
            path.write_bytes(bytes.fromhex("cffaedfe0c00000100000000") + kind.to_bytes(4, "little"))
        return native

    @patch("subprocess.run")
    def test_an_entitlement_nobody_decided_on_stops_signing(self, run):
        # Before any signature is made: what the JDK gives java and signing would take from it.
        run.return_value = subprocess.CompletedProcess([], 0, plistlib.dumps(
            {**sign["JAVA_ENTITLEMENTS"], "com.apple.security.new": True}), b"")
        for identity in ("IDENTITY", sign["AD_HOC"]):
            run.reset_mock()
            with tempfile.TemporaryDirectory() as directory, tempfile.TemporaryDirectory() as tmp:
                self.small_tree(Path(directory))
                with self.assertRaisesRegex(SystemExit, "(?s)bin/java: com.apple.security.new.*bin/keytool.*runtime/helper") as stopped:
                    sign["prepare_tree"](Path(directory), identity, Path(tmp))
            self.assertNotIn("libhost", str(stopped.exception))
            self.assertEqual({c.args[0][:2] == ["codesign", "-d"] for c in run.call_args_list}, {True})

    @patch("subprocess.run")
    def test_an_entitlement_left_out_with_a_reason(self, run):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.small_tree(root)
            java, helper = root / "work/jre/bin/java", root / "work/jre/lib/jspawnhelper"
            helper.parent.mkdir()
            helper.write_bytes(java.read_bytes())
            for name in sign["NOT_KEPT"]:
                run.return_value = subprocess.CompletedProcess([], 0, plistlib.dumps({**sign["JAVA_ENTITLEMENTS"], name: True}), b"")
                sign["check_dropped"](root, [java, helper])
            run.return_value = subprocess.CompletedProcess([], 1, b"", b"x: code object is not signed at all")
            sign["check_dropped"](root, [java])
            run.return_value = subprocess.CompletedProcess([], 1, b"", b"some other error")
            with self.assertRaisesRegex(SystemExit, "some other error"):
                sign["check_dropped"](root, [java])

    @patch("subprocess.run")
    def test_ad_hoc_needs_no_key(self, run):
        run.return_value = subprocess.CompletedProcess([], 0, b"", b"")
        with tempfile.TemporaryDirectory() as directory, tempfile.TemporaryDirectory() as tmp:
            self.small_tree(Path(directory))
            sign["prepare_tree"](Path(directory), sign["AD_HOC"], Path(tmp))
        commands = [c.args[0] for c in run.call_args_list]
        signed = {c[-1].name: c for c in commands if c[:2] == ("codesign", "--force")}
        self.assertEqual(len(signed), 6)
        for name, command in signed.items():
            self.assertEqual(command[command.index("--sign") + 1], "-")
            self.assertEqual(command[command.index("--options") + 1], "runtime")
            self.assertNotIn("--timestamp", command)
            self.assertEqual("--entitlements" in command, name in ("java", "keytool", "apksim-jsengine"))
        self.assertFalse([c for c in commands if any(str(x).startswith("-R=") for x in c)])

    @patch("subprocess.run")
    def test_only_programs_that_need_entitlements_get_them(self, run):
        run.return_value = subprocess.CompletedProcess([], 0, b"", b"")
        with tempfile.TemporaryDirectory() as directory, tempfile.TemporaryDirectory() as tmp:
            root, tmp = Path(directory), Path(tmp)
            native = self.small_tree(root)
            sign["prepare_tree"](root, "IDENTITY", tmp, "KEYCHAIN")
            signed = {c.args[0][-1].name: c.args[0] for c in run.call_args_list if c.args[0][:2] == ("codesign", "--force")}
            self.assertEqual(set(signed), {"java", "keytool", "helper", "apksim-jsengine", "libhost.dylib", Path(native).name})
            for name, command in signed.items():
                self.assertIn("IDENTITY", command)
                self.assertIn("--timestamp", command)
                self.assertEqual(command[command.index("--keychain") + 1], "KEYCHAIN")
                self.assertEqual("--entitlements" in command, name in ("java", "keytool", "apksim-jsengine"))
            command = signed["java"]
            plist = plistlib.loads(command[command.index("--entitlements") + 1].read_bytes())
            self.assertEqual(plist, sign["JAVA_ENTITLEMENTS"])
            command = signed["apksim-jsengine"]
            self.assertEqual(plistlib.loads(command[command.index("--entitlements") + 1].read_bytes()),
                             {"com.apple.security.cs.allow-jit": True})


if __name__ == "__main__":
    unittest.main()
