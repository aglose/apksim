package dev.apksim.art;

import java.io.IOException;
import java.nio.file.Path;

/**
 * The sample app's own Compose runtime, layout, gestures, semantics and text input on ART's android.* classes, and SQLite.
 * Time is real: the guest's coroutines and animations run on their own threads and frames, so every check waits for its text.
 */
public final class ComposeTest {
  /** Let the app run until its screen shows every snippet and none of those starting with "!". */
  private static String check(Framework f, String... snippets) throws Exception {
    long end = System.nanoTime() + 10_000_000_000L;
    for (;;) {
      run(f, 30);
      String nodes = f.command("nodes"), missing = null;
      for (String s : snippets) if (s.startsWith("!") ? nodes.contains(s.substring(1)) : !nodes.contains(s)) missing = s;
      if (missing == null) return nodes;
      if (System.nanoTime() > end) throw new AssertionError("Expected " + missing + " in " + nodes);
    }
  }

  /** The main loop of a session for some milliseconds. */
  static void run(Framework f, long millis) throws Exception {
    long end = System.nanoTime() + millis * 1_000_000;
    do {
      f.vm.threads.checkFailure();
      if (f.nextDelay() <= 0) f.tick(); else Thread.sleep(1);
    } while (System.nanoTime() < end);
  }

  private static void input(Framework f, String... commands) throws Exception {
    for (String command : commands) {
      String answer = f.command(command);
      // A tap waits for its target, which may still be on its way in.
      for (int i = 0; i < 100 && answer.startsWith("error:"); i++) { run(f, 50); answer = f.command(command); }
      if (answer.startsWith("error:")) throw new AssertionError(command + " -> " + answer + " in " + f.command("nodes"));
      run(f, 100);
    }
  }

  private static void pixels() {
    Shader program = new Shader("""
        uniform float gain;
        float green(float x) {
          float value = 0;
          for (int i = 0; i < 3; i++) { value += x; }
          return value;
        }
        half4 main(float2 p) { return half4(p.x / 256, green(gain), fract(p.y), 1); }
        """);
    // Exercise full batches, their boundary and a partial final batch.
    var image = new java.awt.image.BufferedImage(257, 2, java.awt.image.BufferedImage.TYPE_INT_RGB);
    var g = image.createGraphics();
    try {
      program.uniform("gain", .125f);
      program.paint(g, 0, 0, 257, 2);
      if (image.getRGB(0, 0) != 0xff006080 || image.getRGB(128, 1) != 0xff806080 ||
          image.getRGB(256, 0) != 0xffff6080) throw new AssertionError("Incorrect shader output");
      program.uniform("gain", .25f);
      program.paint(g, 0, 0, 257, 2);
      if (image.getRGB(128, 1) != 0xff80bf80) throw new AssertionError("Stale shader uniform");
    } finally {
      g.dispose();
      image.flush();
    }
  }

  /** A LaunchedEffect polls the app's preferences only while its screen is shown, and an endless animation runs only there. */
  private static void effects(Framework f) throws Exception {
    Vm vm = f.vm;
    input(f, "tap-text Settings", "drag 410 1500 410 300");
    check(f, "background: job -, alarm -, service -");
    Object prefs = vm.call(vm.allocate("Landroid/content/Context;"), "getSharedPreferences",
        "(Ljava/lang/String;I)Landroid/content/SharedPreferences;", "background", 0);
    Object edit = vm.call(prefs, "edit", "()Landroid/content/SharedPreferences$Editor;");
    vm.call(edit, "putBoolean", "(Ljava/lang/String;Z)Landroid/content/SharedPreferences$Editor;", "service", 1);
    vm.call(edit, "apply", "()V");
    check(f, "background: job -, alarm -, service ran");
    vm.call(edit, "remove", "(Ljava/lang/String;)Landroid/content/SharedPreferences$Editor;", "service");
    vm.call(edit, "apply", "()V");
    input(f, "tap-text Shader");
    run(f, 1000);
    int from = f.frames();
    run(f, 500);
    if (f.frames() - from < 5) throw new AssertionError("the animation stood still: " + (f.frames() - from) + " frames");
    input(f, "tap-text Home");
    check(f, "FAB clicks");
    run(f, 1500);
    from = f.frames();
    run(f, 500);
    if (f.frames() - from > 2) throw new AssertionError("a still screen drew " + (f.frames() - from) + " frames");
  }

  public static void main(String[] args) throws Exception {
    pixels();
    Apk apk = Apk.read(Path.of(args[0]));
    var manifest = apk.manifest();
    Vm vm = new Vm(apk.files(), manifest.packageName());
    vm.resources.configure(Path.of(args[0]), "en-US");
    Framework f = vm.framework;
    try (var database = f.database; var workers = vm.threads) {
      boolean arm = args.length > 1 && args[1].equals("--translate-arm64");
      if (arm) NativeWay.enable(vm, Path.of(args[0]));
      f.manifest = manifest;
      f.application(manifest.application());
      f.launch(manifest.activity("MainActivity"));
      check(f, "compact 411×891", "FAB clicks: 0", "100 places", "Save Item 1", "id=\"fab\"");
      if (arm) {
        ArmApkTest.compose(vm);
        NativeTest.callbacks(vm, false);
      }
      input(f, "tap-text Add", "tap-text Add", "tap-text Save Item 1", "tap-text Saved 1");
      check(f, "FAB clicks: 2", "1 place", "Lisbon");
      input(f, "tap-text All", "tap-text Search places", "type lisbon");
      check(f, "10 places");
      input(f, "recreate");
      check(f, "10 places", "Saved 1", "FAB clicks: 2", "lisbon");
      input(f, "tap-text lisbon", "type x");
      check(f, "text=\"0 places\"");
      input(f, "key DEL");
      check(f, "10 places");
      input(f, "tap-text Clear search", "drag 410 1450 410 250");
      check(f, "!text=\"Item 1\""); // how far a fling goes depends on its speed
      input(f, "drag 410 250 410 1450", "tap-text More options", "tap-text Reset counter");
      check(f, "FAB clicks: 0", "Saved 1");

      input(f, "tap-text Trips");
      check(f, "Italian vacation", "Tokyo weekend", "Alps ski trip");
      input(f, "tap-text Rename", "tap-text Trip note", "type carry-on");
      check(f, "Roman vacation", "carry-on");
      input(f, "recreate");
      check(f, "Roman vacation", "Trip note", "!carry-on");
      input(f, "tap-text Home", "tap-text Trips");
      check(f, "Roman vacation");
      input(f, "tap-text Home", "tap-text Open Item 1", "tap-text Pick a date", "tap-text Change to next month");
      run(f, 1000); // the months slide
      // The picker reads a day out in full.
      var day = java.util.regex.Pattern.compile("text=\"([^\"]* 17, \\d{4})\"").matcher(check(f, " 17, ", "Set date"));
      day.find();
      input(f, "tap-text " + day.group(1));
      check(f, "Current selection: ", "!Current selection: None");
      input(f, "tap-text Set date");
      check(f, "Leaving ");
      input(f, "tap-text More", "tap-text Book");
      check(f, "Book Item 1?", "3 by");
      input(f, "tap-text Book");
      check(f, "Booked Item 1 for 3");
      input(f, "back");
      check(f, "Saved 1", "FAB clicks: 0");

      effects(f);
      input(f, "tap-text Settings", "drag 410 300 410 1500", "tap-text Camera");
      check(f, "to take pictures and record video?");
      input(f, "tap-text Don\u2019t allow", "tap-text Locate");
      check(f, "to access this device\u2019s location?");
      input(f, "tap-text Don\u2019t allow");
      check(f, "camera: denied", "location: denied");
      input(f, "tap-text Home");
      check(f, "Saved 1");
      var frame = f.render();
      if (frame.getWidth() != f.width || frame.getHeight() != f.height) throw new AssertionError("Frame size");
      frame.flush();
      // A first layout under load can outlast the fixture's default 100 ms delay.
      input(f, "open apksim://faults?load=1500");
      check(f, "Panel label", "Loading trips", "count: 0", "saved: 0");
      input(f, "tap-text Add to count", "tap-text Add to saved");
      check(f, "count: 1", "saved: 1", "Trips loaded", "!Loading trips");
      input(f, "recreate");
      check(f, "count: 0", "saved: 1");
      f.launch(manifest.activity("InteropActivity"));
      check(f, "tapped: none", "Row 0", "Row 2");
      input(f, "tap-text Row 2");
      check(f, "tapped: Row 2");
      input(f, "drag 120 1250 120 250");
      // A fling can last over two seconds, and a touch before its end only stops it.
      for (String now = f.command("nodes"), last = ""; !now.equals(last); now = f.command("nodes")) { last = now; run(f, 500); }
      var row = java.util.regex.Pattern.compile("(?<!offscreen )text=\"(Row (\\d+))\"").matcher(check(f, "!Row 2\""));
      while (row.find()) if (Integer.parseInt(row.group(2)) > 10) break; // well below the edge
      input(f, "tap-text " + row.group(1), "drag 120 250 120 1250");
      check(f, "tapped: " + row.group(1));
      if (arm) {
        Object value = vm.callStatic("Ldev/apksim/composeapp/DepJavaFixture;", "grandValue", "()I");
        if (!value.equals(30)) throw new AssertionError("JNI after recreation");
        System.out.println("ComposeApp translated JNI" + vm.natives.stats());
      }
      workers.checkFailure();
    }
    System.out.println("Compose guest UI, input, effects, SQLite and recomposition passed");
  }
}
