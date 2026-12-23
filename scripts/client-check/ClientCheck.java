import dev.apksim.client.ApksimExit;
import dev.apksim.client.ApksimInstance;
import dev.apksim.client.ApksimLaunch;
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
import java.util.List;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.TimeUnit;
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
    if (args.length > 0) launches(Path.of(args[0]), Path.of(args[1]));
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
      for (String feed : List.of("stream 80", " netwatch", "hostwatch")) {
        try {
          check("refuses a feed", false, app.command(feed));
        } catch (IllegalArgumentException e) {
          check("refuses a feed: " + feed.trim(), true, e);
        }
      }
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

  private static void launches(Path launcher, Path apk) throws Exception {
    List<String> output = new CopyOnWriteArrayList<>();
    List<ApksimLaunch.Command> commands = new CopyOnWriteArrayList<>();
    ApksimInstance app = ApksimLaunch.of(launcher, apk).options("--headless", "--device", "tablet").output(output::add)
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
    String after = failure(() -> app.command("ping"));
    check("a command after the end says how it ended", after.contains("exit 0"), after);
    app.close(); // twice is once

    try (ApksimInstance timed = ApksimLaunch.of(launcher, apk).options("--headless", "--timeout", "8").start()) {
      ApksimExit end = timed.onExit().get(30, TimeUnit.SECONDS);
      check("an app that ends by itself tells the client", end.status() == 124 && !end.reason().isEmpty(), end);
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
        default -> out.println("ok"); // auth
      }
    }
  }
}
