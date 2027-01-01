"""Build plugin JARs once, with JDK 17 APIs. Exercise the same bytes on each requested engine."""
from pathlib import Path
import os
import re
import socket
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

    def ask(command, app, jars):
        """Commands to a plugin, and through one to the other's screen for a result."""
        log = tmp / "guest-plugins.log"
        flags = [part for plugin in jars for part in ("--plugin", plugin)]
        with open(log, "w") as out:
            p = subprocess.Popen([*command, "--headless", "--no-network", "--control", "auto", "--timeout", "40", *flags, app], stdout=out, stderr=out)
        try:
            deadline = time.time() + 40
            while not (found := re.search(r"control port (\d+)", log.read_text())) or "guest screen shown" not in log.read_text():
                if p.poll() is not None or time.time() > deadline:
                    raise AssertionError(("no control port", log.read_text()[-2500:]))
                time.sleep(0.1)
            with socket.create_connection(("127.0.0.1", int(found[1])), 20) as s, s.makefile("rw") as talk:
                for line, answer in [("plugin guest.service a b", "heard a+b"), ("plugin guest.client once", "asked"),
                                     ("plugin guest.client new-task", "asked"), ("quit", None)]:
                    talk.write(line + "\n")
                    talk.flush()
                    got = talk.readline().strip()
                    if answer and got != answer:
                        raise AssertionError((command, line, got, log.read_text()[-2500:]))
                    heard = {"once": "answered -1 with 42", "new-task": "answered 0\n"}.get(line.split()[-1])
                    deadline = time.time() + 20
                    while heard and heard not in log.read_text() and time.time() < deadline:
                        time.sleep(0.1)
            p.wait(20)
        finally:
            if p.poll() is None:
                p.terminate()
                p.wait(20)
        return log.read_text()

    for command in launchers:
        art = "art" in command
        for mode, count in [(["--exit-after-first-frame"], 1), (["--instrument", tests, "-e", "fixture", "given"], 5)]:
            code, log = run(command, jars, mode)
            said = ["guest client: greeted", "guest screen shown", "guest client closed", "guest service closed"]
            if art:
                said.append("guest client: a plugin's view")
            if code or any(log.count(line) != count for line in said) or "cleanup failed" in log:
                raise AssertionError((command, "guest plugins", mode, log[-2500:]))
        said = ask(command, Path("testapks/view-fixture/view-fixture.apk"), jars)
        if "guest screen shown to " not in said or "guest client: answered -1 with 42" not in said or "guest client: answered 0\n" not in said:
            raise AssertionError((command, "a guest plugin's screen for a result", said[-2500:]))
        print("guest plugins: bind, screen, classes and test isolation passed", command)
        if not art:
            continue
        # Without the service there is nothing to find, and the launch says which plugin failed.
        code, log = run(command, jars[1:], ["--exit-after-first-frame"])
        if not code or "cannot install service plugin guest.client" not in log:
            raise AssertionError(("a failed install", log[-2500:]))
        for name, descriptor, why in [("no-dex", "art=dex", "needs classes.dex"), ("how", "art=guest", "art is host or dex")]:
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
