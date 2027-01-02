package dev.apksim.client;

import java.io.IOException;
import java.nio.file.Path;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.function.Consumer;
import java.util.function.Function;

/**
 * One launch of an APK: which {@code apksim}, which APK, which launcher options. It adds only what the client needs of
 * its own ({@code --control auto} and a token), so every option of {@code apksim --help} works and none is copied here.
 *
 * <pre>{@code
 * try (ApksimInstance app = ApksimLaunch.of(Path.of("/opt/apksim/apksim"), Path.of("app.apk"))
 *     .options("--headless", "--device", "tablet")
 *     .start()) {
 *   app.command("settle");
 *   byte[] png = app.screenshot();
 * }
 * }</pre>
 */
public final class ApksimLaunch {
  /**
   * What a launch runs.
   *
   * @param arguments the launcher and its arguments
   * @param folder a folder only this user can read, that the instance reads its token from and writes screenshots to:
   *     a sandbox around the launcher must let it do both
   */
  public record Command(List<String> arguments, Path folder) {}

  final Path launcher;
  final Path apk;
  final List<Path> beside = new ArrayList<>();
  final List<String> options = new ArrayList<>();
  Consumer<String> output = line -> {};
  Consumer<List<ApksimApp>> apps;
  Consumer<ApksimLogLine> log; // null: the app keeps none for it
  Duration readyTimeout = Duration.ofSeconds(60);
  Duration commandTimeout = Duration.ofSeconds(70);
  Function<Command, ProcessBuilder> processBuilder = command -> new ProcessBuilder(command.arguments());

  private ApksimLaunch(Path launcher, Path apk) {
    this.launcher = launcher.toAbsolutePath();
    this.apk = apk.toAbsolutePath();
  }

  /** A launch of {@code apk} with the {@code apksim} script at {@code launcher}. */
  public static ApksimLaunch of(Path launcher, Path apk) {
    return new ApksimLaunch(launcher, apk);
  }

  /** Launcher options, added to those given before. Not {@code --control} or {@code --control-token-file}. */
  public ApksimLaunch options(String... more) {
    for (String option : more) {
      if (option.equals("--control") || option.equals("--control-token-file")) {
        throw new IllegalArgumentException(option + " is the client's own");
      }
      options.add(option);
    }
    return this;
  }

  /**
   * Other apps, installed on the same device: {@code apksim os --headless}, which has an instance for each. The apps can
   * start each other's activities, bind services, send broadcasts and use content providers.
   *
   * <p>The {@link ApksimInstance} is then the device. {@link #start} opens this launch's own APK; the others start when
   * they are opened or an app needs them. Commands, screenshots and frames are those of the app in front, and fail
   * while there is none. The device has commands of its own too: {@code open NAME}, {@code close NAME}, {@code home},
   * {@code back}, and {@code app NAME COMMAND} for an app that need not be in front. {@link ApksimInstance#apps} has the
   * names. The options are every app's, the log is all of them together, and an app that ends does not end the device.
   */
  public ApksimLaunch beside(Path... apks) {
    for (Path other : apks) beside.add(other.toAbsolutePath());
    return this;
  }

  /**
   * Told the apps of the device when the launch is ready and at each change, from one thread of the client's. Only for
   * a launch with apps {@link #beside} it.
   */
  public ApksimLaunch apps(Consumer<List<ApksimApp>> changes) {
    apps = Objects.requireNonNull(changes);
    return this;
  }

  /** Told each line the launcher and the app print, from a thread of the client's. */
  public ApksimLaunch output(Consumer<String> lines) {
    output = Objects.requireNonNull(lines);
    return this;
  }

  /**
   * Told each line of the app's log as {@code adb logcat} would show it, in order and from one thread of the client's. It
   * starts once the control port is open, a moment before the app does, and goes on when the app restarts its own process.
   * The lines are the app's alone, where {@link #output} has the launcher's too. Without this call the app keeps no log
   * for the client.
   *
   * <p>The app does not wait for {@code lines}: if what it does is slow, have it hand them to another thread. Some 20,000
   * lines behind, the oldest are gone, and a warning tagged {@code apksim} says how many. An app that ends while its log is
   * still being caught up with may take the last lines along.
   */
  public ApksimLaunch log(Consumer<ApksimLogLine> lines) {
    log = Objects.requireNonNull(lines);
    return this;
  }

  /** How long {@link #start} waits for the app's first answer (default 60 s). */
  public ApksimLaunch readyTimeout(Duration timeout) {
    readyTimeout = Objects.requireNonNull(timeout);
    return this;
  }

  /** How long a command may take to answer, at least 1 ms (default 70 s: {@code wait until} can take 60). */
  public ApksimLaunch commandTimeout(Duration timeout) {
    if (timeout.toMillis() < 1) throw new IllegalArgumentException("a command needs at least 1 ms: " + timeout); // 0 waits for ever
    commandTimeout = timeout;
    return this;
  }

  /** Makes the process: for a sandbox around the launcher, another working folder, or its environment. */
  public ApksimLaunch processBuilder(Function<Command, ProcessBuilder> builder) {
    processBuilder = Objects.requireNonNull(builder);
    return this;
  }

  /**
   * Starts the launch and waits until the app answers.
   *
   * @throws IOException if it ends first, with how it ended and the last lines it printed, or if it is not ready in
   *     time, in which case it is stopped
   */
  public ApksimInstance start() throws IOException, InterruptedException {
    if (apps != null && beside.isEmpty()) throw new IllegalStateException("apps() is for a launch with apps beside its own");
    return ApksimInstance.start(this);
  }
}
