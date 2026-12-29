package dev.apksim.art;

import java.io.ByteArrayOutputStream;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.List;

/** Run the no-DEX fixture only in the ARM64 interpreter, even on an ARM host. */
public final class NativeActivityTest {
  private static final Path APK = Path.of("testapks/nativeactivity-fixture/nativeactivity-fixture.apk");

  private static void frame(Framework app, int corner, int body) {
    var image = app.render();
    try {
      if (image.getRGB(100, 100) != corner || image.getRGB(700, 1200) != body)
        throw new AssertionError("Wrong NativeActivity frame, expected " + Integer.toHexString(corner)
            + " and " + Integer.toHexString(body));
    } finally { Scratch.done(image); }
  }

  private static void run(boolean enabled, String alias, ByteArrayOutputStream log) throws Exception {
    Apk archive = Apk.read(APK);
    // Each run has a fresh manifest. Move just one key to the target, leaving the other on the alias.
    if (".Lifecycle".equals(alias) || ".Egl".equals(alias)) {
      var manifest = archive.manifest();
      var selected = manifest.component(false, manifest.activityName(alias));
      var target = manifest.component(false, selected.target());
      String key = alias.equals(".Lifecycle") ? "android.app.lib_name" : "android.app.func_name";
      target.metadata().put(key, selected.metadata().remove(key));
    }
    Vm vm = new Vm(archive.files(), archive.manifest().packageName());
    vm.network = false;
    vm.resources.configure(APK, "en-US");
    vm.framework.manifest = archive.manifest();
    vm.framework.device("phone");
    if (enabled) vm.natives.enable(APK, true);
    try (var databases = vm.framework.database; var threads = vm.threads) {
      vm.framework.application(null);
      vm.framework.launch("L" + archive.manifest().activityName(alias).replace('.', '/') + ";");
      Framework app = vm.framework;
      if (".Lifecycle".equals(alias)) frame(app, 0xffff0000, 0xff00ff00);
      if (".Egl".equals(alias)) {
        frame(app, 0xff00ff00, 0xff00ff00);
        // Destroy a current read pbuffer from a worker, then reverse Java and native roles.
        for (int color : new int[]{0xff0000ff, 0xffffff00}) {
          vm.call(app.stack.peek().activity, "onLowMemory", "()V");
          frame(app, color, color);
        }
        app.stack.peek().finish();
      }
      if (".Window".equals(alias)) {
        for (int pass = 1; pass <= 2; pass++) {
          if (pass == 2) { app.behind.back(); app.tick(); }
          long deadline = System.nanoTime() + 15_000_000_000L;
          while (log.toString(StandardCharsets.UTF_8).lines().filter(line -> line.endsWith("frames 2")).count() < pass) {
            if (System.nanoTime() >= deadline) throw new AssertionError(log.toString(StandardCharsets.UTF_8));
            Thread.sleep(5);
          }
          frame(app, 0xffff0000, 0xff00ff00);
          app.behind.leave(true);
        }
        app.stack.peek().finish();
      }
      long deadline = System.nanoTime() + 5_000_000_000L;
      while (!app.finished() && System.nanoTime() < deadline) {
        app.tick();
        if (!app.finished()) Thread.sleep(1);
      }
      if (!vm.framework.finished()) throw new AssertionError("NativeActivity did not finish");
    }
  }

  private static List<String> events(String alias) throws Exception {
    ByteArrayOutputStream log = new ByteArrayOutputStream();
    PrintStream original = System.err;
    try (var capture = new PrintStream(log, true, StandardCharsets.UTF_8)) {
      System.setErr(capture);
      run(true, alias, log);
    } finally { System.setErr(original); }
    String prefix = "[stderr] NATIVEACTIVITY ";
    return log.toString(StandardCharsets.UTF_8).lines().filter(s -> s.startsWith(prefix))
        .map(s -> s.substring(prefix.length())).toList();
  }

  private static void require(List<String> events, String... expected) {
    int next = 0;
    for (String event : events) {
      if (event.contains("failed")) throw new AssertionError(events);
      if (next < expected.length && event.equals(expected[next])) next++;
    }
    if (next != expected.length) throw new AssertionError("Missing " + expected[next] + " in " + events);
  }

  public static void main(String[] args) throws Exception {
    try {
      run(false, null, null);
      throw new AssertionError("native code ran without opt-in");
    } catch (Vm.Thrown expected) {
      if (!(expected.value instanceof UnsatisfiedLinkError) || !expected.getMessage().contains("--allow-native")) throw expected;
    }
    List<String> events = events(null);
    String fields = " internal=1 env=1 clazz=1 assets=1";
    List<String> expected = List.of("create sdk=37 saved=0" + fields, "start", "resume", "low-memory", "configuration",
        "content-rect 0 0 822 1782", "focus 1", "focus 0", "pause", "stop", "save", "destroy",
        "create sdk=37 saved=3" + fields, "start", "resume", "pause", "stop", "destroy");
    if (!events.equals(expected)) throw new AssertionError(events.toString());
    var lifecycle = events(".Lifecycle");
    require(lifecycle, "window-created w=822 h=1782 fmt=4", "window-resized w=822 h=1782 fmt=1",
        "window-destroyed w=822 h=1782 fmt=1", "create saved=3", "window-destroyed w=822 h=1782 fmt=4");
    if (java.util.Collections.frequency(lifecycle, "drawn 0") != 3
        || lifecycle.stream().noneMatch(line -> line.startsWith("window-attrs flags=") && line.endsWith(" fmt=1")
            && (Long.decode(line.split("=")[1].split(" ")[0]) & 0x90) == 0x80)) throw new AssertionError(lifecycle);
    require(events(".Window"), "roundtrip live", "pending post refused", "late frame refused",
        "roundtrip disconnected", "retained window disconnected", "canvas refused", "hardware canvas refused",
        "wide canvas refused", "wrapper disconnected");
    require(events(".Egl"), "live swap taken", "live EGL10 swap taken", "separate read restored",
        "destroyed read still current", "read released", "Java read released", "late swap refused",
        "late Java swap refused", "late EGL10 swap refused", "late create refused", "Java destroyed window");
    require(events(".JavaEgl"), "Java first error ordered", "live swap taken", "Java read native error",
        "native read Java error", "one error", "swap error last", "window error last", "late create refused");
    System.out.println("NativeActivityTest: passed");
  }
}
