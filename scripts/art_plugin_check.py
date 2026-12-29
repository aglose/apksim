"""Build plugin JARs once, with JDK 17 APIs. Exercise the same bytes on each requested engine."""
from pathlib import Path
import subprocess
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
                            "dev.apksim.art.ServicePluginTest", jar, client], check=True, timeout=50)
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


if __name__ == "__main__":
    import tempfile
    with tempfile.TemporaryDirectory(dir="work", prefix="shared plugins ") as tmp:
        check_plugins(Path(tmp), [["./apksim", "--no-defaults"], ["./apksim", "--no-defaults", "--engine", "art"]])
