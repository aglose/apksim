import dev.apksim.client.ApksimApp;
import dev.apksim.client.ApksimAudio;
import dev.apksim.client.ApksimCommandException;
import dev.apksim.client.ApksimExit;
import dev.apksim.client.ApksimFrame;
import dev.apksim.client.ApksimFrames;
import dev.apksim.client.ApksimInfo;
import dev.apksim.client.ApksimInstance;
import dev.apksim.client.ApksimLaunch;
import dev.apksim.client.ApksimLogLine;
import dev.apksim.client.ApksimRawFrame;
import dev.apksim.client.ApksimRawFrames;
import dev.apksim.client.ApksimShellResult;
import dev.apksim.client.ApksimSound;
import java.io.BufferedReader;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.PrintWriter;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Optional;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import javax.imageio.ImageIO;

/**
 * scripts/client-check.sh's program: what a harness or an IDE does with the client, and what it is told when that fails.
 * Arguments: LAUNCHER APK, or none for the failures that need no app. {@code --fake MODE} and {@code --leave LAUNCHER}
 * are what it starts itself: a launcher that fails as it is told, and a program that ends without closing its app.
 */
public class ClientCheck {
  private static int failures;

  private static void check(String what, boolean ok, Object got) {
    System.out.println((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": " + got));
    if (!ok) failures++;
  }

  interface Action {
    void run() throws Exception;
  }

  /** The IOException's message that {@code action} fails with. */
  private static String failure(Action action) throws Exception {
    try {
      action.run();
      return "no failure";
    } catch (IOException e) {
      return e.getMessage();
    }
  }

  /** The message {@code action}'s command was refused with. */
  private static String refused(Action action) throws Exception {
    try {
      action.run();
      return "no refusal";
    } catch (ApksimCommandException e) {
      return e.getMessage();
    }
  }

  public static void main(String[] args) throws Exception {
    if (args.length > 0 && args[0].equals("--fake")) {
      FakeApp.run(args);
      return;
    }
    if (args.length > 0 && args[0].equals("--leave")) {
      ApksimInstance left = ApksimLaunch.of(Path.of(args[1]), Path.of("no.apk")).start();
      System.out.println(left.pid());
      System.exit(0);
    }
    if (args.length > 0) {
      launches(Path.of(args[0]), Path.of(args[1]));
      frames(Path.of(args[0]), Path.of(args[1]));
      rawFrames(Path.of(args[0]), Path.of(args[1]));
      device(Path.of(args[0]), Path.of(args[1]));
      audio(Path.of(args[0]), Path.of(args[1]), Path.of(args[2]));
    }
    badLaunchers();
    badApps();
    check("no launch is left running", ProcessHandle.current().descendants().noneMatch(ProcessHandle::isAlive),
        ProcessHandle.current().descendants().map(p -> p.info().commandLine().orElse("")).toList());
    try (var files = Files.list(Path.of(System.getProperty("java.io.tmpdir")))) {
      List<Path> left = files.filter(f -> f.getFileName().toString().startsWith("apksim-client-")).toList();
      check("no file is left behind", left.isEmpty(), left);
    }
    if (failures > 0) System.exit(1);
    System.out.println("client-check: passed");
  }

  private static void badLaunchers() throws Exception {
    Path apk = Files.createTempFile("client-check", ".apk");
    String missing = failure(() -> ApksimLaunch.of(Path.of("/no/such/apksim"), apk).start());
    check("a launcher that is not there", missing.contains("/no/such/apksim"), missing);
    Path broken = Files.writeString(Files.createTempFile("client-check", ".sh"), "#!/bin/bash\necho no JDK here\nexit 3\n");
    check("could make a script", broken.toFile().setExecutable(true), broken);
    String ended = failure(() -> ApksimLaunch.of(broken, apk).start());
    check("a launcher that ends at once is quoted", ended.startsWith("ended before it was ready: exit 3") && ended.contains("no JDK here"), ended);
    Files.writeString(broken, "#!/bin/bash\nexec sleep 60\n");
    String silent = failure(() -> ApksimLaunch.of(broken, apk).readyTimeout(Duration.ofMillis(500)).start());
    check("a launcher that never answers is stopped", silent.startsWith("not ready after 500 ms"), silent);
    Path kept = Files.writeString(Files.createTempDirectory("client-check").resolve("kept"), "");
    Files.writeString(broken, "#!/bin/bash\nwhile [[ $1 != --control-token-file ]]; do shift; done\nd=\"$(dirname \"$2\")\"\n"
        + "rm -r \"$d\" && ln -s '" + kept.getParent() + "' \"$d\" && echo linked\nexit 3\n");
    String linked = failure(() -> ApksimLaunch.of(broken, apk).start());
    check("a folder replaced by a link: the link goes, not the files behind it", linked.contains("linked") && Files.exists(kept), linked);
  }

  /** A launcher whose app is this program with {@code --fake MODE}. */
  private static Path fake(String mode) throws IOException {
    Path script = Files.createTempFile("client-check", ".sh");
    Files.writeString(script, "#!/bin/bash\n" + (mode.equals("deaf") ? "trap '' TERM\n" : "")
        + "exec '" + Path.of(System.getProperty("java.home"), "bin", "java") + "' -Xrs -cp '" + System.getProperty("java.class.path")
        + "' ClientCheck --fake " + mode + " \"$@\"\n");
    script.toFile().setExecutable(true);
    return script;
  }

  /** Sends a command that gets no answer on a thread of its own; completes with the failure's message. */
  private static CompletableFuture<String> hung(ApksimInstance app) throws Exception {
    CompletableFuture<String> failed = new CompletableFuture<>();
    Thread t = new Thread(() -> {
      try {
        failed.complete(failure(() -> app.command("hang")));
      } catch (Throwable e) {
        failed.completeExceptionally(e);
      }
    });
    t.setDaemon(true);
    t.start();
    Thread.sleep(500); // until it is in flight
    return failed;
  }

  private static long millis(Action action) throws Exception {
    long start = System.nanoTime();
    action.run();
    return (System.nanoTime() - start) / 1_000_000;
  }

  /** What an app may do to the client in the middle of a command. */
  private static void badApps() throws Exception {
    Path apk = Path.of("no.apk");
    try (ApksimInstance app = ApksimLaunch.of(fake("ok"), apk).output(line -> { throw new AssertionError(line); }).start()) {
      check("a listener's error does not stop the output being read", app.command("noise").equals("ok"), "no answer");
      for (String feed : List.of("stream 80", " netwatch", "hostwatch", "audiowatch", "blewatch", "micwatch", "camerawatch", "rfcommwatch")) {
        try {
          check("refuses a feed", false, app.command(feed));
        } catch (IllegalArgumentException e) {
          check("refuses a feed: " + feed.trim(), true, e);
        }
      }
      String linked = failure(app::screenshot);
      check("a picture that is a link is not read", linked.contains("NOFOLLOW_LINKS"), linked);
      try (ApksimRawFrames frames = app.rawFrames()) {
        String odd = failure(() -> frames.next(Duration.ofSeconds(20)));  // told after 5 s, as the app runs on
        check("a file of frames numbered with a path is refused", odd.contains("NumberFormatException"), odd);
      }
      try (ApksimAudio audio = app.audio()) {
        // 50 pieces of 100,000 bytes, of which 4 MB are kept, then one that is none.
        check("sound for a slow caller", app.command("fed").equals("ok"), "no answer");
        Thread.sleep(300);
        long first = audio.next(Duration.ofSeconds(1)).number(), next = first + 1;
        while (next <= 50 && audio.next(Duration.ofSeconds(1)).number() == next) next++;
        check("a slow caller loses the oldest pieces, and number() shows it", first == 10 && next == 51, first + " to " + (next - 1) + " of 50");
        String odd = failure(() -> audio.next(Duration.ofSeconds(20)));
        check("sound that cannot be read ends the stream and says so", odd.contains("the audio stream ended: "), odd);
      }
      String old = failure(() -> app.run("ping"));
      check("an apksim that cannot tell a failure is an error, not a success", old.contains("use a newer one"), old);
      String crashed = failure(() -> app.command("crash"));
      check("a crash during a command says how it ended", crashed.contains("exit 10: it crashed"), crashed);
      String later = failure(app::screenshot);
      check("and so does the next command", later.contains("exit 10: it crashed"), later);
    }
    ApksimInstance busy = ApksimLaunch.of(fake("ok"), apk).start();
    CompletableFuture<String> waiting = hung(busy);
    long took = millis(busy::close);
    check("close does not wait for a command in flight", took < 2000, took + " ms");
    check("it ended with quit", busy.onExit().get(5, TimeUnit.SECONDS).status() == 0, busy.onExit());
    String cut = waiting.get(10, TimeUnit.SECONDS);
    check("the command in flight says so", cut.contains("exit 0"), cut);
    ApksimInstance deaf = ApksimLaunch.of(fake("deaf"), apk).start();
    waiting = hung(deaf);
    took = millis(deaf::close);
    check("an app that ignores quit is killed", took < 8000 && ProcessHandle.of(deaf.pid()).map(p -> !p.isAlive()).orElse(true), took + " ms");
    check("its command ends too", waiting.get(10, TimeUnit.SECONDS).contains("has ended"), waiting);
    Process leaves = new ProcessBuilder(Path.of(System.getProperty("java.home"), "bin", "java").toString(),
        "-Djava.io.tmpdir=" + System.getProperty("java.io.tmpdir"), "-cp", System.getProperty("java.class.path"),
        "ClientCheck", "--leave", fake("deaf").toString()).redirectError(ProcessBuilder.Redirect.DISCARD).start();
    long left = Long.parseLong(new String(leaves.getInputStream().readAllBytes()).trim());
    leaves.waitFor();
    check("a program that ends without close takes its app with it", ProcessHandle.of(left).map(p -> !p.isAlive()).orElse(true), left);
    try {
      ApksimLaunch.of(apk, apk).commandTimeout(Duration.ofNanos(1));
      check("refuses a command timeout under 1 ms", false, "accepted");
    } catch (IllegalArgumentException e) {
      check("refuses a command timeout under 1 ms", true, e);
    }
  }

  /** The next frame that {@code wanted} holds for, or null when none comes in 10 s. */
  private static ApksimFrame until(ApksimFrames frames, java.util.function.Predicate<ApksimFrame> wanted) throws Exception {
    long deadline = System.nanoTime() + 10_000_000_000L;
    while (System.nanoTime() < deadline) {
      ApksimFrame frame = frames.next(Duration.ofSeconds(1));
      if (frame != null && wanted.test(frame)) return frame;
    }
    return null;
  }

  /** The app's threads for frame streams: Linux only, else none are seen. */
  private static List<String> streamThreads(ApksimInstance app) throws IOException {
    List<String> names = new java.util.ArrayList<>();
    Path tasks = Path.of("/proc/" + app.pid() + "/task");
    if (!Files.isDirectory(tasks)) return names;
    try (var all = Files.newDirectoryStream(tasks)) {
      for (Path task : all) {
        try {
          String name = Files.readString(task.resolve("comm")).trim();
          if (name.startsWith("apksim-frame")) names.add(name);
        } catch (IOException e) {
          // It ended meanwhile.
        }
      }
    }
    return names;
  }

  private static boolean black(ApksimFrame frame) throws IOException {
    var image = ImageIO.read(new ByteArrayInputStream(frame.jpeg()));
    return Arrays.stream(image.getRGB(0, 0, image.getWidth(), image.getHeight(), null, 0, image.getWidth()))
        .allMatch(p -> (p & 0xFFFFFF) == 0);
  }

  /** What a viewer does: watches the screen while something else drives the app. A turn of the display changes it. */
  private static void frames(Path launcher, Path apk) throws Exception {
    ApksimInstance app = ApksimLaunch.of(launcher, apk).options("--headless", "--device", "tablet").start();
    ApksimFrames last;
    try (app) {
      app.command("settle");
      var shot = ImageIO.read(new ByteArrayInputStream(app.screenshot()));
      int w = shot.getWidth(), h = shot.getHeight();
      check("no stream, no thread for one", streamThreads(app).isEmpty(), streamThreads(app));
      ApksimFrames frames = app.frames();
      ApksimFrame first = frames.next(Duration.ofSeconds(10));
      check("a still screen is sent at once", first != null && first.number() == 1, first);
      var image = ImageIO.read(new ByteArrayInputStream(first.jpeg()));
      check("a frame is a JPEG of the whole screen", image.getWidth() == w && image.getHeight() == h
          && first.width() == w && first.height() == h && first.deviceWidth() == w && first.deviceHeight() == h, first);
      Duration age = Duration.between(first.presented(), Instant.now());
      check("a frame says when it was presented", !age.isNegative() && age.toSeconds() < 10, age);
      while (frames.next(Duration.ofSeconds(1)) != null) { } // the redraw that a new stream asks for
      check("a screen that stays the same sends nothing", frames.next(Duration.ofMillis(300)) == null, "a frame");
      frames.viewport(w / 2, h / 2);
      ApksimFrame half = until(frames, f -> f.width() < w);
      check("a small viewport gets small frames that say the display's size", half != null
          && Math.abs(half.width() - w / 2) < 2 && half.deviceWidth() == w && half.deviceHeight() == h, half);
      frames.viewport(0, 0);
      check("and full ones again", until(frames, f -> f.width() == w) != null, "no frame");

      try (ApksimFrames second = app.frames(50, true)) {
        app.command("rotate right");
        check("a change is seen", until(frames, f -> f.deviceWidth() == h && f.deviceHeight() == w) != null, "no frame");
        check("and by a second stream", until(second, f -> f.deviceWidth() == h && f.deviceHeight() == w) != null, "no frame");
      }
      while (frames.next(Duration.ofSeconds(1)) != null) { } // the bars go with the second stream
      app.command("rotate left");
      ApksimFrame turned = until(frames, f -> f.deviceWidth() == w);
      app.command("settle");
      app.command("rotate right");
      app.command("settle");
      app.command("rotate left");
      app.command("settle");
      app.command("rotate right");
      app.command("settle");
      Thread.sleep(500);
      ApksimFrame late = frames.next(Duration.ZERO);
      check("a slow reader gets the newest, and can tell it missed some", late != null && late.deviceWidth() == h
          && turned != null && late.number() > turned.number() + 1 && frames.next(Duration.ZERO) == null, late);

      ApksimFrames other = app.frames();
      CompletableFuture<String> waiting = CompletableFuture.supplyAsync(() -> {
        try {
          return failure(() -> { while (true) other.next(Duration.ofSeconds(20)); });
        } catch (Exception e) {
          return e.toString();
        }
      });
      Thread.sleep(300);
      other.close();
      String closed = waiting.get(5, TimeUnit.SECONDS);
      check("closing a stream ends a wait on it", closed.equals("the frame stream is closed"), closed);
      check("and leaves the app running", app.command("ping").equals("pong"), app.onExit());

      check("an open stream has its threads", !Files.isDirectory(Path.of("/proc")) || !streamThreads(app).isEmpty(), "none");
      frames.close();
      for (int i = 0; i < 50 && !streamThreads(app).isEmpty(); i++) Thread.sleep(100);
      check("the last stream closed, its threads are gone", streamThreads(app).isEmpty(), streamThreads(app));
      app.command("rotate left");
      app.command("settle");
      last = app.frames();
      ApksimFrame reopened = last.next(Duration.ofSeconds(10));
      check("a stream opened after all were closed starts with the screen as it is now",
          reopened != null && reopened.deviceWidth() == w && reopened.deviceHeight() == h, reopened);
      while (last.next(Duration.ofSeconds(1)) != null) { }
      app.command("home");
      ApksimFrame home = last.next(Duration.ofSeconds(10));
      check("an open stream shows the home screen when the app goes to the background", home != null
          && !Arrays.equals(home.jpeg(), reopened.jpeg()) && !black(home), home);
      last.close();
      // Leave again without a viewer. A headless instance now skips drawing Home until a stream joins.
      app.command("resume");
      app.command("settle");
      app.command("home");
      Thread.sleep(4000); // past the idle trim, which drops the app's last picture
      app.command("settle");
      last = app.frames();
      ApksimFrame behind = last.next(Duration.ofSeconds(10));
      check("a stream joining after an unwatched Home starts with the home screen", behind != null && behind.deviceWidth() == w
          && !Arrays.equals(behind.jpeg(), reopened.jpeg()) && !black(behind), behind);
      while (last.next(Duration.ofSeconds(1)) != null) { } // the redraw that a new stream asks for
      app.screenshot(); // a black picture by now, as the app draws nothing in the background
      ApksimFrame stray = last.next(Duration.ofSeconds(1));
      check("a screenshot in the background sends the stream nothing", stray == null, stray);
      app.command("tap " + w / 2 + " " + h / 2);
      app.command("settle");
      ApksimFrame back = null;
      for (ApksimFrame f; (f = last.next(Duration.ofSeconds(1))) != null; ) back = f;
      check("a tap brings the app's picture back", back != null && back.deviceWidth() == w
          && !Arrays.equals(back.jpeg(), behind.jpeg()) && !black(back), back);
    }
    ApksimFrames open = last;
    String ended = failure(() -> { while (true) open.next(Duration.ofSeconds(10)); });
    check("a stream ends with the app and says how", ended.startsWith("the app has ended (exit 0"), ended);
    String after = failure(app::frames);
    check("a stream asked for after the end says the same", after.startsWith("the app has ended (exit 0"), after);
  }

  /** Use a display small enough that shell() delivers the whole frame, including its last pixel. */
  private static void screencap(ApksimInstance app) throws Exception {
    app.run("device 181x223@1");
    app.run("settle");
    ApksimShellResult png = app.shell("screencap", "-p");
    var image = ImageIO.read(new ByteArrayInputStream(png.output()));
    int w = image.getWidth(), h = image.getHeight();
    var expected = java.nio.ByteBuffer.allocate(16 + w * h * 4).order(java.nio.ByteOrder.LITTLE_ENDIAN);
    expected.putInt(w).putInt(h).putInt(1).putInt(0);
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        int c = image.getRGB(x, y);
        expected.put((byte) (c >> 16)).put((byte) (c >> 8)).put((byte) c).put((byte) (c >>> 24));
      }
    }
    ApksimShellResult raw = app.shell("screencap", "-d", "0");
    check("raw screencap matches the display PNG after resize", raw.equals(new ApksimShellResult(0, expected.array(), false)), raw.output().length);
    String path = "/data/local/tmp/client-check";
    for (String file : List.of(path, path + ".png")) {
      ApksimShellResult saved = app.shell("screencap", file);
      check("screencap to " + file, saved.status() == 0 && saved.output().length == 0
          && app.shell("cat", file).equals(file.endsWith(".png") ? png : raw), saved);
    }
    ApksimShellResult denied = app.shell("screencap", "/system/refused");
    check("screencap refuses a read-only destination", denied.status() == 1
        && denied.text().equals("Error opening file: /system/refused (Read-only file system)\n"), denied.status());
  }

  private static int[] argb(ApksimRawFrame frame) {
    int[] pixels = new int[frame.width() * frame.height()];
    frame.copyTo(pixels);
    return pixels;
  }

  private static int[] argb(byte[] png) throws IOException {
    var image = ImageIO.read(new ByteArrayInputStream(png));
    return image.getRGB(0, 0, image.getWidth(), image.getHeight(), null, 0, image.getWidth());
  }

  /** The newest frame once nothing more comes for a second. */
  private static ApksimRawFrame last(ApksimRawFrames frames) throws Exception {
    ApksimRawFrame last = null;
    for (ApksimRawFrame f; (f = frames.next(Duration.ofSeconds(1))) != null; ) last = f;
    return last;
  }

  /** The files a stream shares with the app, by either side: none outlives being mapped. */
  private static List<Path> frameFiles() throws IOException {
    try (var all = Files.walk(Path.of(System.getProperty("java.io.tmpdir")), 2)) {
      return all.filter(f -> f.getFileName().toString().startsWith("frames-")).toList();
    } catch (java.io.UncheckedIOException e) {
      return List.of(); // another program's folder
    }
  }

  /** The running clients' folders, this program's and any other's. */
  private static List<Path> clientFolders() throws IOException {
    try (var all = Files.list(Path.of(System.getProperty("java.io.tmpdir")))) {
      return all.filter(f -> f.getFileName().toString().startsWith("apksim-client-")).toList();
    }
  }

  /** {@code clip} is a second of a 440 Hz tone, which apksim's own check plays through an AudioTrack. */
  private static void audio(Path launcher, Path apk, Path clip) throws Exception {
    ApksimAudio open;
    try (ApksimInstance app = ApksimLaunch.of(launcher, apk).options("--headless", "--audio", "mute").start()) {
      open = app.audio();
      try (ApksimAudio closed = app.audio()) {
        check("a silent app sends no sound", closed.next(Duration.ofMillis(300)) == null, "some");
        closed.close();
        String why = failure(() -> closed.next(Duration.ofSeconds(1)));
        check("a closed sound stream says so", why.equals("the sound stream is closed"), why);
      }
      CompletableFuture<String> played = CompletableFuture.supplyAsync(() -> {
        try {
          return app.command("selftest " + clip.toRealPath());
        } catch (IOException e) {
          return e.toString();
        }
      });
      ApksimSound first = open.next(Duration.ofSeconds(20)), sound = first;
      check("sound arrives while the app plays", first != null && !played.isDone(), first + ", " + played);
      if (first == null) return;
      check("it is the track's", first.rate() == 44100 && first.channels() == 2 && first.pcm().length <= 44100 / 50 * 4, first);
      long ahead = Duration.between(java.time.Instant.now(), first.presented()).toMillis();
      check("due about now", Math.abs(ahead) < 1000, ahead + " ms ahead");
      int samples = 0, waves = 0, last = 0;
      long number = 0;
      boolean all = true;
      while (sound != null && sound.track() == first.track()) {
        all &= sound.number() == ++number;
        var left = java.nio.ByteBuffer.wrap(sound.pcm()).order(java.nio.ByteOrder.LITTLE_ENDIAN).asShortBuffer();
        for (int i = 0; i < left.limit(); i += 2, samples++) {
          if (last < 0 && left.get(i) >= 0) waves++;
          last = left.get(i);
        }
        sound = open.next(Duration.ofSeconds(1));
      }
      double hz = waves * 44100.0 / Math.max(1, samples);
      check("every piece, in order", all && samples > 44100 * 9 / 10, samples + " samples, " + number + " pieces");
      check("which is the clip's tone", Math.abs(hz - 440) < 15, hz + " Hz");
      String answer = played.get(20, TimeUnit.SECONDS);
      check("the app played it", !answer.contains("WRONG") && !answer.startsWith("error"), answer);
      while (open.next(Duration.ofMillis(300)) != null) { /* the self-test's other track */ }
    }
    String ended = failure(() -> open.next(Duration.ofSeconds(20)));
    check("a sound stream ends with the app and says how", ended.startsWith("the app has ended (exit 0"), ended);
  }

  /**
   * A host of its own that gives no frame back until it has all four, which the client never does: the app then draws on
   * without it, and into the first buffer that is given back it draws the screen as it is by then.
   */
  private static void holdsAll(ApksimInstance app, Path file) throws Exception {
    var feed = ApksimInstance.class.getDeclaredMethod("feed", String.class);
    feed.setAccessible(true);
    Object channel = feed.invoke(app, "framewatch " + file);
    var line = channel.getClass().getDeclaredMethod("line");
    var send = channel.getClass().getDeclaredMethod("send", String.class);
    var close = channel.getClass().getDeclaredMethod("close");
    for (var m : List.of(line, send, close)) m.setAccessible(true);
    String[] made = ((String) line.invoke(channel)).split(" ", 7); // s GEN W H 4 PATH
    int size = Integer.parseInt(made[2]) * Integer.parseInt(made[3]) * 4;
    java.nio.ByteBuffer all;
    try (var c = java.nio.channels.FileChannel.open(Path.of(made[5]))) {
      all = c.map(java.nio.channels.FileChannel.MapMode.READ_ONLY, 0, 4L * size);
    }
    var mode = java.nio.file.attribute.PosixFilePermissions.toString(Files.getPosixFilePermissions(Path.of(made[5])));
    check("the file of frames is its user's alone", mode.equals("rw-------"), mode);
    Files.delete(Path.of(made[5]));
    line.invoke(channel); // the first frame
    for (int i = 0; i < 3; i++) {
      app.command("redraw");
      line.invoke(channel);
    }
    byte[] before = new byte[4 * size];
    all.get(0, before);
    app.command("home");
    app.command("settle");
    byte[] after = new byte[4 * size];
    all.get(0, after);
    check("with every buffer held, none is drawn into", Arrays.equals(before, after), "one changed");
    send.invoke(channel, "r 2");
    var next = CompletableFuture.supplyAsync(() -> {
      try {
        return (String) line.invoke(channel); // f SEQ INDEX PRESENT_US COPY_US DROPPED
      } catch (ReflectiveOperationException e) {
        return e.toString();
      }
    });
    String[] frame = next.completeOnTimeout("none in 10 s", 10, TimeUnit.SECONDS).get().split(" ");
    check("one given back gets the screen there is by then", frame.length == 6 && frame[1].equals("5") && frame[2].equals("1")
        && !frame[5].equals("0"), String.join(" ", frame));
    all.get(0, after);
    check("which is another by now", !Arrays.equals(before, size, 2 * size, after, size, 2 * size), "the old one");
    close.invoke(channel);
    app.command("resume");
    app.command("settle");
  }

  /** What a window on this computer does: the screen's own pixels, shared. */
  private static void rawFrames(Path launcher, Path apk) throws Exception {
    List<Path> others = clientFolders();
    ApksimInstance app = ApksimLaunch.of(launcher, apk).options("--headless", "--device", "tablet").start();
    List<Path> folder = clientFolders().stream().filter(f -> !others.contains(f)).toList(); // app's, whose name it does not tell
    ApksimRawFrames open;
    try (app) {
      app.command("settle");
      ApksimRawFrames frames = app.rawFrames();
      ApksimRawFrame still = last(frames);
      check("a still screen is shared at once", still != null, "no frame");
      int w = still.width(), h = still.height();
      still.pixels().get(new byte[still.pixels().remaining()]); // a caller's read must not cost the frame, or a later one, its pixels
      check("and is the screen, pixel for pixel", Arrays.equals(argb(still), argb(app.screenshot())), "another picture");
      Duration age = Duration.between(still.presented(), Instant.now());
      check("a raw frame says when it was presented", !age.isNegative() && age.toSeconds() < 20, age);
      check("nothing is left of its file", frameFiles().isEmpty(), frameFiles());

      try (ApksimRawFrames second = app.rawFrames(); ApksimFrames jpegs = app.frames()) {
        app.command("rotate right");
        app.command("settle");
        ApksimRawFrame turned = last(frames);
        check("a turned display is shared at its new size", turned != null && turned.width() == h && turned.height() == w, turned);
        check("and is that screen", Arrays.equals(argb(turned), argb(app.screenshot())), "another picture");
        ApksimRawFrame too = last(second);
        check("and so for a second stream", too != null && Arrays.equals(argb(too), argb(turned)), too);
        check("beside a JPEG one", until(jpegs, f -> f.deviceWidth() == h) != null, "no frame");
      }

      // A caller that holds a frame and takes no other, while the app draws many more than there are buffers.
      ApksimRawFrame held = last(frames);
      if (held == null) {
        app.command("redraw");
        held = frames.next(Duration.ofSeconds(10));
      }
      int[] before = argb(held);
      for (int i = 0; i < 6; i++) { // each at the same size, so in the same memory
        for (String screen : List.of("home", "resume")) {
          app.command(screen);
          app.command("settle");
        }
      }
      app.command("home");
      app.command("settle");
      ApksimRawFrame home = last(frames);
      check("a slow reader gets the last screen, and can tell it missed some", home != null && home.number() > held.number() + 1
          && !Arrays.equals(argb(home), before), home);
      Thread.sleep(4000); // past the idle trim: the screenshot is drawn anew, black
      app.screenshot();
      ApksimRawFrame stray = frames.next(Duration.ofSeconds(1));
      check("a screenshot in the background is not shared", stray == null, stray);
      app.command("resume");
      app.command("settle");
      ApksimRawFrame back = last(frames);
      check("and what comes after it", back != null && Arrays.equals(argb(back), argb(app.screenshot())), back);

      frames.close();
      String closed = failure(() -> frames.next(Duration.ofSeconds(20)));  // told after 5 s, as the app runs on
      check("a closed raw stream says so", closed.equals("the frame stream is closed"), closed);
      for (int i = 0; i < 50 && !streamThreads(app).isEmpty(); i++) Thread.sleep(100);
      check("the last raw stream closed, its threads are gone", streamThreads(app).isEmpty(), streamThreads(app));
      holdsAll(app, folder.get(0).resolve("held"));
      // Somebody else's files where the next stream would make its own.
      List<Path> taken = new ArrayList<>();
      for (int i = 1; i <= 50; i++) taken.add(Files.writeString(folder.get(0).resolve("frames-" + i + ".1"), "somebody else's"));
      try (ApksimRawFrames none = app.rawFrames()) {
        String why = failure(() -> { for (int i = 0; i < 3; i++) none.next(Duration.ofSeconds(5)); });
        check("a file that is there already ends the stream", why.equals("the frame stream ended"), why);
      }
      List<Path> changed = new ArrayList<>();
      for (Path f : taken) if (!Files.exists(f) || !Files.readString(f).equals("somebody else's")) changed.add(f);
      check("and is left alone", changed.isEmpty(), changed);
      for (Path f : taken) Files.deleteIfExists(f);
      open = app.rawFrames();
      check("one opened after all were closed starts with the screen", open.next(Duration.ofSeconds(10)) != null, "no frame");
    }
    String ended = failure(() -> { while (true) open.next(Duration.ofSeconds(10)); });
    check("a raw stream ends with the app and says how", ended.startsWith("the app has ended (exit 0"), ended);
  }

  /** Two apps on one device: the same APK under another name, so that no second one is needed. */
  private static void device(Path launcher, Path apk) throws Exception {
    Path other = Files.copy(apk, Files.createTempDirectory("client-check").resolve("other.apk"));
    String first = apk.getFileName().toString().replaceFirst("\\.apk$", "");
    List<List<ApksimApp>> changes = new CopyOnWriteArrayList<>();
    List<ApksimLogLine> log = new CopyOnWriteArrayList<>();
    long pid;
    try (ApksimInstance device = ApksimLaunch.of(launcher, apk).beside(other).options("--device", "galaxy-s25").apps(changes::add).log(log::add).start()) {
      pid = device.pid();
      device.command("home");
      check("its own commands need no app in front", device.apps().stream().noneMatch(ApksimApp::front), device.apps());
      device.run("open " + first);
      check("a device opens the launch's own app", device.apps().equals(List.of(new ApksimApp(first, ApksimApp.State.RUNNING, true),
          new ApksimApp("other", ApksimApp.State.STOPPED, false))), device.apps());
      check("the options are the apps'", device.info().device().equals("galaxy-s25"), device.info());
      try (ApksimRawFrames raw = device.rawFrames(); ApksimFrames frames = device.frames()) {
        ApksimRawFrame one = last(raw);
        check("its frames are the front app's", one.width() == device.info().width() && one.number() >= 1, one);
        until(frames, f -> true);
        device.run("open other");
        device.run("settle");
        ApksimRawFrame two = last(raw);
        check("and follow the app in front", two.number() > one.number() && Arrays.equals(argb(two), argb(device.screenshot())), two.number() + " after " + one.number());
        until(frames, f -> true);
        check("one app is in front", device.apps().equals(List.of(new ApksimApp(first, ApksimApp.State.BACKGROUND, false),
            new ApksimApp("other", ApksimApp.State.RUNNING, true))), device.apps());
        device.run("open " + first);
        device.run("settle");
        for (int i = 0; i < 8; i++) { // more than the buffers there are: each must have been given back
          device.run("rotate");
          device.run("settle");
        }
        ApksimRawFrame three = last(raw);
        check("and back", Arrays.equals(argb(three), argb(device.screenshot())), three.number());
      }
      String silent = refused(() -> device.run("app other tap-text nothing shows this"));
      check("a failure that does not say error is one", silent.startsWith("app: "), silent);
      String wrong = refused(() -> device.run("app other tap"));
      check("a command for the app behind fails as its own", wrong.startsWith("app: "), wrong);
      device.run("app other tap 5 5");
      check("the log is every app's", log.stream().filter(l -> l.message().contains("dev.apksim.gapsfixture.Main")).map(ApksimLogLine::thread).count() >= 2, log.size());
      device.run("home");
      String none = refused(() -> device.run("tap 5 5"));
      check("a command at the home screen fails", none.contains("no app is in front"), none);
      device.run("close other");
      for (int i = 0; i < 100 && device.apps().get(1).state() != ApksimApp.State.STOPPED; i++) Thread.sleep(50);
      check("an app that ends leaves the device", device.apps().get(1).state() == ApksimApp.State.STOPPED && !device.onExit().isDone(), device.apps());
      Thread.sleep(100);
      check("the changes were told", changes.get(changes.size() - 1).equals(device.apps()) && changes.size() >= 6, changes);
      try {
        device.command("watch");
        check("its feed is not a command", false, "accepted");
      } catch (IllegalArgumentException e) {
        check("its feed is not a command", true, e);
      }
    } finally {
      Files.delete(other);
      Files.delete(other.getParent());
    }
    check("no process of the device is left", ProcessHandle.of(pid).map(p -> !p.isAlive()).orElse(true), pid);
    Path notAnApk = Files.writeString(Files.createTempFile("client-check", ".apk"), "not an APK");
    String bad = failure(() -> ApksimLaunch.of(launcher, notAnApk).beside(apk).start());
    check("a device whose app cannot start says why", bad.contains("the launch failed"), bad);
  }

  private static void launches(Path launcher, Path apk) throws Exception {
    List<String> output = new CopyOnWriteArrayList<>();
    List<ApksimLogLine> log = new CopyOnWriteArrayList<>();
    List<ApksimLaunch.Command> commands = new CopyOnWriteArrayList<>();
    ApksimInstance app = ApksimLaunch.of(launcher, apk).options("--headless", "--device", "tablet",
        "--jvm", "-Dapksim.verbose=true").output(output::add).log(log::add)
        .processBuilder(command -> {
          commands.add(command);
          return new ProcessBuilder(command.arguments());
        }).start();
    long pid = app.pid();
    String token;
    try (app) {
      check("answers a command", app.command("ping").equals("pong"), app.command("ping"));
      String settled = app.command("settle");
      check("settles", settled.startsWith("settled"), settled);
      var image = ImageIO.read(new ByteArrayInputStream(app.screenshot()));
      check("takes a screenshot of the device it asked for", image.getWidth() > 1000, image.getWidth() + "x" + image.getHeight());
      String unknown = app.command("no-such-command");
      check("hands back an error as the answer", !unknown.isEmpty() && app.command("ping").equals("pong"), unknown);
      check("a checked command returns its answer", app.run("ping").equals("pong"), app.run("ping"));
      for (String wrong : List.of("no-such-command", "tap-text nothing shows this", "tap", "key NO_SUCH_KEY", "open nobody://takes.this",
          "wait until nonsense", "swipe 1", "ui node v999999", "permission nope X", "location 999 5", "sensor heart-rate 72", "zoom in", "record stop",
          "window front", "record start /no/such/folder/a.avi", "pick a.png", "biometrics match", "permission allow", "notifications open 3", "jobs run 3", "push a=b",
          "location gpx /no/such/file", "system unbind 9", "keyboard nonsense", "bars nonsense", "rec on nonsense", "ui find nonsense=1", "ui at 1", "claim use nobody",
          "tabshell nonsense", "settle nonsense", "wait until text=nothing-shows-this timeout=1")) {
        String said = refused(() -> app.run(wrong));
        check("a failed command throws: " + wrong, said.startsWith(wrong.split(" ")[0] + ": "), said);
      }
      check("a failure names no argument", !refused(() -> app.run("tap s3cret 1")).startsWith("tap s3cret"), "it does");
      for (String fine : List.of("tap 5 5", "activity", "settle", "permission", "permission status", "notifications", "gaps", "location 51.5 -0.12", "resume", "nodes",
          "home", "home", "resume", "claim status", "biometrics", "tile", "ui rev", "wait until text=nothing-shows-this absent")) {
        String said = refused(() -> app.run(fine));
        check("a command that worked does not: " + fine, said.equals("no refusal"), said);
      }
      app.run("clipboard set error: this is the app's text");
      check("the app's own text is no failure", app.run("clipboard").equals("error: this is the app's text"), app.command("clipboard"));
      app.run("sysfs /sys/apksim-check usage: a file's text");
      check("a file's text is no failure", app.run("sysfs /sys/apksim-check").equals("usage: a file's text"), app.command("sysfs /sys/apksim-check"));
      ApksimInfo info = app.info();
      check("tells the device", info.device().equals("tablet") && info.kind().equals("tablet") && info.width() == image.getWidth()
          && info.height() == image.getHeight() && info.density() == 2 && info.rotation() == 0 && !info.round() && info.apiLevel() >= 37, info);
      check("and the app", info.packageName().equals("dev.apksim.gapsfixture") && info.activity().equals(Optional.of("dev.apksim.gapsfixture.Main"))
          && info.behind().isEmpty(), info);
      app.run("home");
      check("and that it is in the background", app.info().behind().equals(Optional.of("home")), app.info());
      app.run("resume");
      String odd = "it's \"two  words\" & more; $HOME \\ é\nline 2";
      ApksimShellResult echo = app.shell("echo", odd);
      check("the shell gets an argument as it is", echo.status() == 0 && echo.text().equals(odd + "\n") && !echo.truncated(), echo);
      check("a pipe character is an argument too", app.shell("echo", "a", "|", "b").text().equals("a | b\n"), app.shell("echo", "a", "|", "b"));
      ApksimShellResult start = app.shell("am", "start", "-W", "-n", "dev.apksim.gapsfixture/.Main");
      check("starts an activity", start.status() == 0 && start.text().contains("Status: ok"), start);
      ApksimShellResult noStart = app.shell("am", "start", "-n", "dev.apksim.gapsfixture/.Nope");
      check("an activity that is not there is a status", noStart.status() != 0 && noStart.text().contains("does not exist"), noStart);
      check("a command that prints nothing", app.shell("true").equals(new ApksimShellResult(0, new byte[0], false)), app.shell("true"));
      ApksimShellResult png = app.shell("screencap", "-p"), whole = app.shell("screencap");
      check("bytes that are no text arrive as they are", png.status() == 0 && !png.truncated() && ImageIO.read(new ByteArrayInputStream(png.output())) != null, png);
      check("a long output says that it was cut", whole.status() == 0 && whole.truncated() && whole.output().length == 256 * 1024, whole);
      String said = "tab\there \\n é";
      Instant before = Instant.now();
      app.shell("log", "-p", "w", "-t", "ClientCheck", said);
      app.shell("log", "-t", "ClientCheck", "two\nlines");
      List<ApksimLogLine> mine = List.of();
      for (int i = 0; i < 50 && mine.size() < 3; i++) {
        Thread.sleep(20);
        mine = log.stream().filter(l -> l.tag().equals("ClientCheck")).toList();
      }
      check("reads the app's log", mine.size() == 3 && mine.get(0).level() == 'W' && mine.get(0).message().equals(said)
          && Duration.between(before, mine.get(0).time()).abs().toSeconds() < 5 && mine.get(1).level() == 'I'
          && mine.get(1).message().equals("two") && mine.get(2).message().equals("lines"), mine);
      int turned = log.size();
      for (int i = 0; i < 6; i++) { // showing the log on stderr, or no more, must not make a hole in it
        app.command(i % 2 == 0 ? "logcat on" : "logcat off");
        app.command(i % 2 == 0 ? "rotate right" : "rotate left"); // which ends the activity, and logs that
      }
      List<String> ends = List.of();
      for (int i = 0; i < 50 && ends.size() < 6; i++) {
        Thread.sleep(20);
        ends = log.subList(turned, log.size()).stream().map(ApksimLogLine::message).filter(m -> m.endsWith("in: DESTROYED")).toList();
      }
      check("all of it, while logcat is turned on and off", ends.size() == 6, ends);
      screencap(app);
      token = Files.readString(commands.get(0).folder().resolve("token"));
      check("keeps the token out of the arguments and the output",
          !commands.get(0).arguments().toString().contains(token) && !output.toString().contains(token), commands);
      check("has not ended", !app.onExit().isDone(), app.onExit());
      try {
        app.command("ping\nquit");
        check("refuses two commands in one", false, "accepted");
      } catch (IllegalArgumentException e) {
        check("refuses two commands in one", true, e);
      }
    }
    ApksimExit exit = app.onExit().get(5, TimeUnit.SECONDS);
    check("close ends it with quit", exit.status() == 0 && exit.reason().contains("quit"), exit);
    check("no process is left", ProcessHandle.of(pid).map(p -> !p.isAlive()).orElse(true), pid);
    check("the app's output was passed on", output.stream().anyMatch(l -> l.startsWith("[apksim] ")), output.size());
    // Wait for exit above so the output reader has drained. The PNG fallback would pass the pixel check too.
    check("the resized opaque display skips PNG", output.contains("[apksim] screencap: direct RGBA 181x223"), "no direct copy");
    String after = failure(() -> app.command("ping"));
    check("a command after the end says how it ended", after.contains("exit 0"), after);
    app.close(); // twice is once

    try (ApksimInstance timed = ApksimLaunch.of(launcher, apk).options("--headless", "--timeout", "8").start()) {
      ApksimExit end = timed.onExit().get(30, TimeUnit.SECONDS);
      check("an app that ends by itself tells the client", end.status() == 124 && !end.reason().isEmpty(), end);
    }

    List<ApksimLogLine> last = new CopyOnWriteArrayList<>();
    try (ApksimInstance crashes = ApksimLaunch.of(launcher, apk).options("--headless").log(last::add).processBuilder(command -> {
      ProcessBuilder b = new ProcessBuilder(command.arguments());
      b.environment().put("APKSIM_LOGCAT", "1");  // which shows the log on stderr too, and takes none of it from the client
      return b;
    }).start()) {
      check("the log has the app's start", last.stream().anyMatch(l -> l.message().contains("dev.apksim.gapsfixture.Main")), last);
      String end = failure(() -> {
        crashes.command("open gapsfixture://throw");
        while (true) crashes.run("ping");
      });
      crashes.onExit().get(5, TimeUnit.SECONDS);
      check("a crash's trace is in the log when the end is told", end.contains("exit 10") && last.stream().anyMatch(l -> l.level() == 'E'
          && l.tag().equals("AndroidRuntime") && l.message().startsWith("FATAL EXCEPTION")), last);
    }

    // A listener that stops for a while: more is logged than can wait for it. That is up to 40,000 lines on a slow machine, all
    // the log keeps (20,000) and as many again already taken from it to be sent; the long tag fills the connection.
    // Other lines of the app's may be among the missed ones, so a few more than were written here are right too.
    int written = 80_000;
    CountDownLatch go = new CountDownLatch(1);
    String tag = "Flood" + "d".repeat(2000);
    AtomicInteger flood = new AtomicInteger();
    List<String> missed = new CopyOnWriteArrayList<>();
    try (ApksimInstance busy = ApksimLaunch.of(launcher, apk).options("--headless").log(l -> {
      if (l.tag().equals("apksim")) missed.add(l.message());
      if (!l.tag().equals(tag)) return;
      flood.incrementAndGet();
      try {
        go.await();
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      }
    }).start()) {
      for (int i = 0; i < written / 5000; i++) busy.shell("log", "-t", tag, "x\n".repeat(4999) + "x");
      go.countDown();
      int all = 0;
      for (int i = 0; i < 200 && all < written; i++) {
        Thread.sleep(100);
        all = flood.get() + missed.stream().filter(m -> m.contains(" lines of the app's log missed")).mapToInt(m -> Integer.parseInt(m.split(" ")[0])).sum();
      }
      check("a slow listener is told how many lines it missed", all >= written && all <= written + 100 && !missed.isEmpty(), flood + " read, " + missed);
    }

    Path notAnApk = Files.writeString(Files.createTempFile("client-check", ".apk"), "not an APK");
    String bad = failure(() -> ApksimLaunch.of(launcher, notAnApk).options("--headless").start());
    check("a launch that fails says why", bad.startsWith("ended before it was ready: exit ") && bad.contains("\n"), bad);
    String slow = failure(() -> ApksimLaunch.of(launcher, apk).options("--headless").readyTimeout(Duration.ofMillis(50)).start());
    check("a launch that takes too long is stopped", slow.startsWith("not ready after 50 ms"), slow);
  }
}

/** The control channel of an app that is not there: {@code hang} never answers, {@code crash} ends it, `deaf` ignores quit. */
class FakeApp {
  private static final java.util.concurrent.CountDownLatch FED = new java.util.concurrent.CountDownLatch(1);

  static void run(String[] args) throws Exception {
    boolean deaf = args[1].equals("deaf");
    try (ServerSocket server = new ServerSocket(0, 50, InetAddress.getLoopbackAddress())) {
      System.out.println("[apksim] control port " + server.getLocalPort());
      while (true) {
        Socket s = server.accept();
        new Thread(() -> {
          try {
            serve(s, deaf);
          } catch (Exception e) {
            // The client went away.
          }
        }).start();
      }
    }
  }

  private static void serve(Socket s, boolean deaf) throws Exception {
    var in = new BufferedReader(new InputStreamReader(s.getInputStream()));
    var out = new PrintWriter(s.getOutputStream(), true);
    for (String line; (line = in.readLine()) != null; ) {
      switch (line) {
        case "ping" -> out.println("pong");
        case "hang" -> Thread.sleep(60_000);
        case "noise" -> {
          for (int i = 0; i < 5000; i++) System.out.println("a line of output longer than nothing " + i); // more than a pipe holds
          out.println("ok");
        }
        case "crash" -> {
          // As apksim: the connection closes first, then the reason is printed, then the process ends.
          s.close();
          Thread.sleep(300);
          System.out.println("[apksim] exit 10: it crashed");
          Runtime.getRuntime().halt(10);
        }
        case "quit" -> {
          if (deaf) Thread.sleep(60_000);
          System.out.println("[apksim] exit 0: quit command");
          Runtime.getRuntime().halt(0);
        }
        case "audiowatch" -> {
          out.println("ok audiowatch\nx what is this");
          String pcm = java.util.Base64.getEncoder().encodeToString(new byte[100_000]);
          for (int i = 0; i < 50; i++) out.println("u 0 1 44100 2 " + pcm);
          out.println("u now 1 44100 2 AAAA");
          FED.countDown();
        }
        case "fed" -> {
          FED.await();
          out.println("ok");
        }
        case "checked ping" -> out.println("unknown command: checked"); // as an older apksim
        default -> {
          if (line.startsWith("shot ")) Files.createSymbolicLink(Path.of(line.substring(5)), Path.of("/etc/hosts"));
          out.println(line.startsWith("framewatch ") ? "ok framewatch\ns x/y 1 1 4 none" : "ok"); // ok: auth too
        }
      }
    }
  }
}
