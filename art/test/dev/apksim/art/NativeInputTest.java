package dev.apksim.art;

import java.io.ByteArrayOutputStream;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.List;

/** A translated NativeActivity consumes keys on two loopers and pointer input on a worker. */
public final class NativeInputTest {
  private static final Path APK = Path.of("testapks/nativeinput-fixture/nativeinput-fixture.apk");

  private static void await(Framework app, ByteArrayOutputStream log, String event) throws Exception {
    long deadline = System.nanoTime() + 10_000_000_000L;
    while (!log.toString(StandardCharsets.UTF_8).contains("INPUT " + event)) {
      if (System.nanoTime() > deadline) throw new AssertionError("Missing " + event + " in " + log);
      app.tick();
      app.vm.threads.checkFailure();
      Thread.sleep(2);
    }
  }

  private static void run(ByteArrayOutputStream log) throws Exception {
    Apk apk = Apk.read(APK);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    vm.network = false;
    vm.resources.configure(APK, "en-US");
    vm.natives.enable(APK, true);
    try (var databases = vm.framework.database; var threads = vm.threads) {
      Framework app = vm.framework;
      app.manifest = apk.manifest();
      app.device("phone");
      app.application(null);
      app.launch(apk.manifest().activity(null));
      app.windows.key(29, 1);
      await(app, log, "up");
      // Home removes the drawing surface. The input queue belongs to the activity.
      app.behind.leave(true);
      app.behind.back();
      app.tick();
      app.windows.touch(0, 10, 11, new int[]{3}, new float[]{12.5f}, new float[]{60});
      app.windows.touch(261, 10, 12, new int[]{3, 5}, new float[]{12.5f, 92}, new float[]{60, 88});
      app.windows.cancelTouch();
      app.windows.wheel(60, 70, 1, -2.5f);
      await(app, log, "drained");
      app.stack.peek().finish();
      app.tick();
      threads.checkFailure();
      if (!app.finished()) throw new AssertionError("activity still running");
    }
  }

  public static void main(String[] args) throws Exception {
    var log = new ByteArrayOutputStream();
    PrintStream original = System.err;
    try (var capture = new PrintStream(log, true, StandardCharsets.UTF_8)) {
      System.setErr(capture);
      run(log);
    } finally { System.setErr(original); }
    String prefix = "[stderr] INPUT ";
    var events = log.toString(StandardCharsets.UTF_8).lines().filter(line -> line.startsWith(prefix))
        .map(line -> line.substring(prefix.length())).toList();
    if (!events.equals(List.of("created", "key", "attached", "up", "down", "second", "cancel", "wheel",
        "drained", "detached", "destroyed"))) throw new AssertionError(log.toString(StandardCharsets.UTF_8));
    System.out.println("NativeInputTest: passed");
  }
}
