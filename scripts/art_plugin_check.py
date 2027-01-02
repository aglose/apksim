"""Build plugin JARs once, with JDK 17 APIs. Exercise the same bytes on each requested engine."""
from pathlib import Path
import os
import re
import socket
import struct
import subprocess
import time
import zipfile

import art_jdk


def build_plugin(tmp, source, name, portable=False, lasting=False):
    javac = art_jdk.tool("javac")
    root = Path("work")
    classes = tmp / source.stem
    api = root / ("art-plugin-api.jar" if portable else "art-plugin.jar")
    subprocess.run([javac, "--release", "17", "-cp", api, "-d", classes, source], check=True)
    path = tmp / (source.stem + ".jar")
    with zipfile.ZipFile(path, "w") as jar:
        jar.writestr("META-INF/apksim-plugin.properties",
                     f"api=1\nid={source.stem.lower()}\nclass={name}\nlasting={str(lasting).lower()}\n")
        for file in classes.rglob("*.class"):
            jar.write(file, file.relative_to(classes))
    return path


def registration_probe(tmp):
    source = tmp / "RegistrationProbe.java"
    source.write_text("""package check;

import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import dev.apksim.plugin.PortablePlugin.*;

public final class RegistrationProbe implements ApksimPlugin {
  private PluginContext context;

  @Override public void onInstall(PluginContext context) {
    this.context = context;
    Registry registry = context.portable();
    if (registry != context.portable()) throw new AssertionError("registry changed during install");
    for (String name : new String[]{"Disabled", "Private"}) {
      Component service = new Component("check.hidden", "check.hidden." + name);
      ServiceSpec spec = new ServiceSpec(service, null, name.equals("Disabled"), name.equals("Private"));
      registry.addBoundService(spec, r -> false, r -> null);
      try {
        registry.addBoundService(service, r -> false, r -> null);
        throw new AssertionError("duplicate service accepted " + name);
      } catch (IllegalArgumentException expected) {}
    }
  }

  @Override public void close() {
    try {
      context.portable();
      throw new AssertionError("registration still open at teardown");
    } catch (IllegalStateException expected) {}
    System.err.println("registration closed");
  }
}
""", encoding="utf-8")
    return build_plugin(tmp, source, "check.RegistrationProbe", portable=True)


def check_plugins(tmp, launchers, test_classes=None):
    java = art_jdk.tool("java")
    service = Path("examples/service-plugin")
    probe = Path("scripts/service-plugin")
    app = Path("testapks/manifest-fixture/manifest-fixture.apk")
    tests = app.with_name("manifest-fixture-test.apk")

    client = build_plugin(tmp, probe / "Probe.java", "check.Probe")
    extensions = build_plugin(tmp, probe / "ArtExtensions.java", "check.ArtExtensions")
    registration = registration_probe(tmp)
    lifecycle = build_plugin(tmp, probe / "PortableProbe.java", "check.PortableProbe")
    lasting = [build_plugin(tmp, probe / (name + ".java"), "check." + name, lasting=True)
               for name in ("LastingService", "LastingClient")]
    broken = build_plugin(tmp, probe / "LastingBroken.java", "check.LastingBroken", lasting=True)
    for command in launchers:
        result = subprocess.run([*command, "--headless", "--no-network", "--timeout", "40",
                                 "--plugin", registration, "--plugin", broken, "--instrument", tests, "-e", "notClass",
                                 "dev.apksim.manifestfixture.ClassRuleArgumentsTest", app], capture_output=True, text=True, timeout=60)
        log = result.stdout + result.stderr
        if (not result.returncode or "Tests run: 4,  Failures: 1" not in log or
                log.count("registration closed") != 4 or log.count("lasting broken: refused") != 3):
            raise AssertionError((command, "failed install leaked registrations", log[-2500:]))
    for name in ("Greeting", "PortableGreeting"):
        jar = build_plugin(tmp, service / (name + ".java"), "example." + name, name == "PortableGreeting")
        if test_classes:
            subprocess.run([java, "@art/jvm.options", "-Djava.awt.headless=true", "-cp", test_classes,
                            "dev.apksim.art.ServicePluginTest", jar, client, extensions], check=True, timeout=50)
        for command in launchers:
            plugins = [jar, client, registration, lifecycle, *lasting]
            flags = [part for plugin in plugins for part in ("--plugin", plugin)]
            for mode, count in [(["--exit-after-first-frame"], 1), (["--instrument", tests, "-e", "fixture", "given"], 5)]:
                result = subprocess.run([*command, "--headless", "--no-network", "--timeout", "40",
                                         *flags, *mode, app], capture_output=True, text=True, timeout=60)
                log = result.stdout + result.stderr
                if (result.returncode or log.count("probe received greeting") != count or
                        log.count("registration closed") != count or "service plugin cleanup failed" in log or
                        log.count("portable lifecycle and parcels passed") != count or
                        log.count("probe closed") != count or (count > 1 and
                        ("OK (5 tests)" not in log or log.count("lasting client: connected again") != 4))):
                    raise AssertionError((command, name, mode, log[-2500:]))
            print(name, "bind, transact and test isolation passed", command)


def host_plugin(tmp):
    """A plugin on the host with the package and the service that guest-service.jar has in the guest."""
    source = tmp / "HostFirst.java"
    source.write_text("""package check;

import android.content.ComponentName;
import android.content.pm.PackageInfo;
import android.content.pm.Signature;
import android.os.Binder;
import android.os.Parcel;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import java.util.List;

public final class HostFirst implements ApksimPlugin {
  @Override public void onInstall(PluginContext context) {
    PackageInfo info = new PackageInfo();
    info.packageName = "example.guest";
    info.setLongVersionCode(7);
    info.signatures = new Signature[] {new Signature(new byte[] {1, 2, 3})};
    context.addPackage(info, List.of());
    ComponentName name = new ComponentName("example.guest", "example.guest.Greeter");
    context.addBoundService(name, i -> name.equals(i.getComponent()) || "example.guest.GREET".equals(i.getAction()), i -> new Binder() {
      @Override protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) {
        reply.writeNoException();
        reply.writeString("Hello from the host");
        return true;
      }
    });
  }
}
""", encoding="utf-8")
    return build_plugin(tmp, source, "check.HostFirst")


def adb_shell(port, command):
    """One `adb shell COMMAND`, without an adb on this machine."""
    def send(s, cmd, a, b, data):
        s.sendall(struct.pack("<4s5I", cmd, a, b, len(data), sum(data), int.from_bytes(cmd, "little") ^ 0xFFFFFFFF) + data)

    with socket.create_connection(("127.0.0.1", port), 20) as s, s.makefile("rb") as back:
        send(s, b"CNXN", 0x01000000, 4096, b"host::\0")
        said = b""
        while True:
            cmd, theirs, _, size, _, _ = struct.unpack("<4s5I", back.read(24))
            data = back.read(size)
            if cmd == b"CNXN":
                send(s, b"OPEN", 1, 0, b"shell:" + command.encode() + b"\0")
            elif cmd == b"WRTE":
                said += data
                send(s, b"OKAY", 1, theirs, b"")
            elif cmd == b"CLSE":
                return said.decode().strip()


def check_wear_manager(tmp, launchers):
    """A watch app names a class that only a plugin has (shares=), gets it from Sdk.getWearManager, and the plugin behind it runs a command."""
    folder = Path("testapks/guest-plugin")
    log = tmp / "guest-watch.log"
    for command in launchers:
        with open(log, "w") as out:
            p = subprocess.Popen([*command, "--headless", "--no-network", "--device", "watch", "--timeout", "40", "--plugin", folder / "guest-vendor.jar",
                                  folder / "guest-watch.apk"], stdout=out, stderr=out)
        try:
            deadline = time.time() + 40
            while "watch: " not in log.read_text() and p.poll() is None and time.time() < deadline:
                time.sleep(0.1)
        finally:
            if p.poll() is None:
                p.terminate()
            p.wait(20)
        if not re.search(r"^watch: example\.watch, a face beside (no watch face|clock), then no face$", log.read_text(), re.M):
            raise AssertionError((command, "a plugin's Wear SDK manager", log.read_text()[-2500:]))
        print("a plugin's Wear SDK manager passed", command)


def check_framework_calls(tmp, launchers):
    """A plugin hears each call of the framework methods it names (calls=), with the arguments and the app's stack, and what it does there changes nothing."""
    folder = Path("testapks/guest-plugin")
    for command in launchers:
        result = subprocess.run([*command, "--headless", "--no-network", "--timeout", "40", "--plugin", folder / "guest-listener.jar",
                                 "--exit-after-first-frame", folder / "guest-reader.apk"], capture_output=True, text=True, timeout=60)
        log = result.stdout + result.stderr
        heard = [line for line in log.splitlines() if line.startswith("listener: ") and " from nobody" not in line]
        want = ["listener: ApplicationPackageManager.getInstalledPackages from onCreate 64, 1",
                "listener: ApplicationPackageManager.getSystemAvailableFeatures from onCreate, 1",
                "listener: ClipboardManager.getPrimaryClip from elsewhere, 1",
                "listener: ContextImpl.sendBroadcast from onCreate Intent { act=example.reader.SENT }, 1",
                "listener: Settings$Secure.getString from attachBaseContext android_id, 1", "listener: Settings$Secure.getString from read android_id, 200",
                "listener: View.performHapticFeedback from onCreate 0, 100"]
        failed = "service plugin guest.listener failed in onCall for android.app.ApplicationPackageManager.getSystemAvailableFeatures: java.lang.IllegalStateException\n"
        if result.returncode or heard != want or "reader: read" not in log or failed not in log or "trouble" in log:
            raise AssertionError((command, "calls that a plugin listens to", heard, log[-2500:]))
        app = "testapks/manifest-fixture/manifest-fixture.apk"
        result = subprocess.run([*command, "--headless", "--no-network", "--timeout", "40", "--plugin", folder / "guest-listener.jar", "--instrument",
                                 app.replace(".apk", "-test.apk"), "-e", "fixture", "given", app], capture_output=True, text=True, timeout=60)
        log = result.stdout + result.stderr
        if result.returncode or "OK (5 tests)" not in log or " closing" in log:
            raise AssertionError((command, "a call between two tests", log[-2500:]))
        print("calls that a plugin listens to passed", command)


def check_guest_plugins(tmp, launchers):
    """One JAR for both engines. On ART it runs in the guest (art=dex), where the app gets its classes from a context of its package too."""
    folder = Path("testapks/guest-plugin")
    app = Path("testapks/manifest-fixture/manifest-fixture.apk")
    tests = app.with_name("manifest-fixture-test.apk")
    jars = [folder / "guest-service.jar", folder / "guest-client.jar"]

    def run(command, plugins, mode):
        flags = [part for plugin in plugins for part in ("--plugin", plugin)]
        result = subprocess.run([*command, "--headless", "--no-network", "--timeout", "40", *flags, *mode, app],
                                capture_output=True, text=True, timeout=60)
        return result.returncode, result.stdout + result.stderr

    def ask(command, app, jars, art):
        """Commands to a plugin, and through one to the other's screen for a result."""
        log = tmp / "guest-plugins.log"
        flags = [part for plugin in jars for part in ("--plugin", plugin)] + (["--adb", "auto"] if art else [])
        steps = [("plugin guest.service a b", "heard a+b", None), ("plugin guest.client once", "asked", "answered -1 with 42"),
                 ("plugin guest.client new-task", "asked", "answered 0\n"),
                 ("plugin guest.client forward dev.apksim.viewfixture.PickerFacts", "asked", "answered -1 with 42")]
        if art:
            steps += [("plugin guest.client reply", "asked", "answered -1 with 43"), ("guest.echo a b", "echo a b", None)]
        with open(log, "w") as out:
            p = subprocess.Popen([*command, "--headless", "--no-network", "--control", "auto", "--timeout", "50", *flags, app], stdout=out, stderr=out)
        try:
            deadline = time.time() + 40
            while not (found := re.search(r"control port (\d+)", log.read_text())) or "guest screen shown" not in log.read_text():
                if p.poll() is not None or time.time() > deadline:
                    raise AssertionError(("no control port", log.read_text()[-2500:]))
                time.sleep(0.1)
            with socket.create_connection(("127.0.0.1", int(found[1])), 20) as s, s.makefile("rw") as talk:
                for line, answer, heard in steps:
                    before = len(log.read_text())
                    talk.write(line + "\n")
                    talk.flush()
                    got = talk.readline().strip()
                    deadline = time.time() + 20
                    while heard and heard not in log.read_text()[before:] and time.time() < deadline:
                        time.sleep(0.1)
                    if got != answer or heard and heard not in log.read_text()[before:]:
                        raise AssertionError((command, line, got, log.read_text()[-2500:]))
                if art:
                    got = adb_shell(int(re.search(r"adb device on localhost:(\d+)", log.read_text())[1]), "apksim plugin guest.service a b")
                    if got != "heard a+b":
                        raise AssertionError(("adb shell", got, log.read_text()[-2500:]))
                talk.write("quit\n")
                talk.flush()
                talk.readline()
            p.wait(20)
            if "guest service: note from the client" not in log.read_text():
                raise AssertionError((command, "a Parcelable that both plugins have a copy of", log.read_text()[-2500:]))
        finally:
            if p.poll() is None:
                p.terminate()
                p.wait(20)

    def arrivals(command, app, jars):
        """Between the app and a plugin, which each have a class of one name: what arrives is the reader's own, however it was sent."""
        log = tmp / "guest-app.log"
        flags = [part for plugin in jars for part in ("--plugin", plugin)]
        heard = ["app: voice of the app", "service: voice of the plugin", "service: request aaa", "app: reply rrr", "service: registered bbb",
                 "service: note from the app", "app: result sss", "app: broadcast 111", "app: registered 222", "app: service 333",
                 "app: new intent 444", "app: broadcast 555", "app: service 555", "app: activity 555", "app: message 666", "service: kept 666",
                 "app: ordered 777", "app: sticky 888", "service: also the plugin",
                 "service: its own result true", "app: its own message true", "service: a change yes", "service: array eee",
                 "app: result receiver 999", "service: kept 999", "app: provider ccc", "service: answer ddd", "service: asked ccc", "app: given ddd",
                 "client: permissions example.ONE example.BOTH example.TWO [2, 2, 0]"]
        with open(log, "w") as out:
            p = subprocess.Popen([*command, "--headless", "--no-network", "--timeout", "40", *flags, app], stdout=out, stderr=out)
        try:
            deadline = time.time() + 40
            while (missing := [line for line in heard if "guest " + line + "\n" not in log.read_text()]) and p.poll() is None and time.time() < deadline:
                time.sleep(0.1)
            if missing:
                raise AssertionError((command, "not heard", missing, log.read_text()[-4000:]))
        finally:
            if p.poll() is None:
                p.terminate()
                p.wait(20)

    for command in launchers:
        art = "art" in command
        for mode, count in [(["--exit-after-first-frame"], 1), (["--instrument", tests, "-e", "fixture", "given"], 5)]:
            code, log = run(command, jars, mode)
            said = ["guest client: greeted, Hello from a guest plugin", "guest screen shown", "guest client closed", "guest service closed",
                    "guest client: a plugin's view", "guest client: package contexts passed",
                    "guest client: permissions example.ONE example.BOTH example.TWO [2, 2, 0]"]
            if code or any(log.count(line) != count for line in said) or "cleanup failed" in log:
                raise AssertionError((command, "guest plugins", mode, log[-2500:]))
        ask(command, Path("testapks/view-fixture/view-fixture.apk"), jars, art)
        print("guest plugins: bind, screen, classes and test isolation passed", command)
        if not art:
            continue
        arrivals(command, folder / "guest-app.apk", jars)
        # A host plugin with the same service is asked first. The rest of the guest's is still there.
        code, log = run(command, [*jars, host_plugin(tmp)], ["--exit-after-first-frame"])
        if code or "guest client: greeted, Hello from the host" not in log or "guest client: package contexts passed" not in log:
            raise AssertionError(("a host plugin first", log[-2500:]))
        # Without the service there is nothing to find, and the launch says which plugin failed.
        code, log = run(command, jars[1:], ["--exit-after-first-frame"])
        if not code or "cannot install service plugin guest.client" not in log:
            raise AssertionError(("a failed install", log[-2500:]))
        for name, descriptor, why in [("no-dex", "art=dex", "needs classes.dex"), ("how", "art=guest", "art is host or dex"),
                                      ("host-calls", "calls=android.os.Build.getSerial", "calls needs art=dex"), ("calls", "art=dex\ncalls=getSerial", "calls: not a method")]:
            path = tmp / (name + ".jar")
            with zipfile.ZipFile(path, "w") as jar:
                jar.writestr("META-INF/apksim-plugin.properties", f"api=1\nid=broken\nclass=check.None\n{descriptor}\n")
            code, log = run(command, [path], ["--exit-after-first-frame"])
            if not code or why not in log:
                raise AssertionError((name, log[-2500:]))
        host = tmp / "host.jar"
        with zipfile.ZipFile(host, "w") as jar:
            jar.writestr("META-INF/apksim-plugin.properties", "api=1\nid=guest.service\nclass=check.None\n")
        code, log = run(command, [host, jars[0]], ["--exit-after-first-frame"])
        if not code or "duplicate plugin id: guest.service" not in log:
            raise AssertionError(("an id of both kinds", log[-2500:]))
        code, log = run(command, [jars[0], jars[0]], ["--exit-after-first-frame"])
        if not code or "duplicate plugin id: guest.service" not in log:
            raise AssertionError(("a duplicate id", log[-2500:]))


if __name__ == "__main__":
    import tempfile
    with tempfile.TemporaryDirectory(dir="work", prefix="shared plugins ") as tmp:
        engine = Path("work/art.jar")
        subprocess.run([art_jdk.tool("javac"), "--release", "17", "-cp", engine, "-d", tmp,
                        "art/test/dev/apksim/art/ServicePluginTest.java"], check=True)
        launchers = [["./apksim", "--no-defaults"], ["./apksim", "--no-defaults", "--engine", "art"]]
        check_plugins(Path(tmp), launchers, os.pathsep.join([str(engine), tmp]))
        check_guest_plugins(Path(tmp), launchers)
        check_wear_manager(Path(tmp), launchers)
        check_framework_calls(Path(tmp), launchers)
