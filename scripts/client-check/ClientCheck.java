import dev.apksim.client.ApksimExit;
import dev.apksim.client.ApksimInstance;
import dev.apksim.client.ApksimLaunch;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.TimeUnit;
import javax.imageio.ImageIO;

/**
 * scripts/client-check.sh's program: what a harness or an IDE does with the client, and what it is told when that fails.
 * Arguments: LAUNCHER APK, or none for the failures that need no app.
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
    if (args.length > 0) launches(Path.of(args[0]), Path.of(args[1]));
    badLaunchers();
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
