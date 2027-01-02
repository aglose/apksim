package dev.apksim.client;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.net.SocketTimeoutException;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.security.SecureRandom;
import java.time.Duration;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Base64;
import java.util.HexFormat;
import java.util.List;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.locks.ReentrantLock;
import java.util.function.Consumer;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** A running app, driven over its control channel. {@link #close} ends it. Safe to use from several threads. */
public final class ApksimInstance implements AutoCloseable {
  private static final Pattern PORT = Pattern.compile("\\[apksim] control port (\\d+)");
  private static final Pattern EXIT = Pattern.compile("\\[apksim] exit \\d+: (.*)");
  private static final int TAIL = 40;

  private final Process process;
  private final Path folder;
  private final String token;
  private final Duration commandTimeout;
  /** Whether this is a device with several apps ({@link ApksimLaunch#beside}). */
  private final boolean device;
  private final CompletableFuture<Integer> port = new CompletableFuture<>();
  private final CompletableFuture<ApksimExit> exit = new CompletableFuture<>();
  private final ArrayDeque<String> tail = new ArrayDeque<>();
  private final Thread atShutdown;
  /** Completes when the app's log is being read, or with why it cannot be; done at once when nobody wants it. */
  private final CompletableFuture<Void> logging = new CompletableFuture<>();
  private volatile String exitReason = "";
  private final AtomicInteger shots = new AtomicInteger();
  /** Held while a command is in flight: the channel answers in order, so there is one at a time. */
  private final ReentrantLock commands = new ReentrantLock();
  private Channel channel; // guarded by commands

  private ApksimInstance(Process process, Path folder, String token, ApksimLaunch launch) {
    this.process = process;
    this.folder = folder;
    this.token = token;
    this.commandTimeout = launch.commandTimeout;
    this.device = !launch.beside.isEmpty();
    this.checks = device; // an apksim that starts one knows; and asking it is asking the app in front, if there is one
    // An app must not outlive the program that started it.
    atShutdown = new Thread(this::endAtShutdown, "apksim-client-shutdown");
    Thread reader = new Thread(() -> read(launch), "apksim-client-output");
    reader.setDaemon(true);
    reader.start();
    Thread log = new Thread(() -> readLog(launch.log), "apksim-client-log");
    log.setDaemon(true);
    if (launch.log == null) logging.complete(null);
    else log.start();
    if (launch.apps != null) {
      Thread apps = new Thread(() -> readApps(launch.apps), "apksim-client-apps");
      apps.setDaemon(true);
      apps.start();
    }
    process.onExit().thenAcceptAsync(p -> {
      try {
        // Its last lines, the exit line among them. Bounded: something it started may hold its output open.
        reader.join(2000);
        log.join(2000);
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      }
      exit.complete(new ApksimExit(p.exitValue(), exitReason));
    });
  }

  static ApksimInstance start(ApksimLaunch launch) throws IOException, InterruptedException {
    Path folder = Files.createTempDirectory("apksim-client-"); // only this user's: createTempDirectory's own mode
    if (folder.toString().chars().anyMatch(Character::isWhitespace)) {
      Files.delete(folder);
      throw new IOException("the temporary folder's path has a space, which the shot command cannot take: " + folder);
    }
    ApksimInstance instance;
    try {
      byte[] random = new byte[32];
      new SecureRandom().nextBytes(random);
      String token = HexFormat.of().formatHex(random);
      Path tokenFile = Files.writeString(folder.resolve("token"), token);
      List<String> command = new ArrayList<>();
      command.add(launch.launcher.toString());
      List<String> control = List.of("--control", "auto", "--control-token-file", tokenFile.toString(), launch.apk.toString());
      if (launch.beside.isEmpty()) {
        command.addAll(launch.options);
        command.addAll(control);
      } else {
        command.addAll(List.of("os", "--headless", "--open"));
        command.addAll(control);
        for (Path other : launch.beside) command.add(other.toString());
        command.add("--");
        command.addAll(launch.options);
      }
      Process process = launch.processBuilder.apply(new ApksimLaunch.Command(List.copyOf(command), folder))
          .redirectErrorStream(true).redirectOutput(ProcessBuilder.Redirect.PIPE).start();
      process.getOutputStream().close();
      instance = new ApksimInstance(process, folder, token, launch);
    } catch (IOException | RuntimeException e) {
      delete(folder);
      throw e;
    }
    try {
      Runtime.getRuntime().addShutdownHook(instance.atShutdown);
      instance.awaitReady(launch.readyTimeout);
      return instance;
    } catch (IOException | InterruptedException | RuntimeException e) {
      instance.process.destroy();
      instance.close();
      throw e;
    }
  }

  /** The app answers its first command once its activity is up; the channel listens a little before that. */
  private void awaitReady(Duration timeout) throws IOException, InterruptedException {
    long deadline = System.nanoTime() + timeout.toNanos();
    try {
      CompletableFuture.anyOf(port, exit).get(timeout.toNanos(), TimeUnit.NANOSECONDS);
      if (port.isDone()) {
        int left = (int) Math.max(1, Math.min(Integer.MAX_VALUE, (deadline - System.nanoTime()) / 1_000_000));
        String answer = ask("ping", left);
        if (!answer.equals("pong")) throw new IOException("ping: " + answer + (device ? lastLines() : ""));
        logging.get(Math.max(1, deadline - System.nanoTime()), TimeUnit.NANOSECONDS);
        return;
      }
    } catch (TimeoutException | SocketTimeoutException e) {
      throw new IOException("not ready after " + timeout.toMillis() + " ms" + lastLines(), e);
    } catch (java.util.concurrent.ExecutionException e) {
      throw new IOException(e.getCause());
    } catch (IOException e) {
      if (!exit.isDone()) throw e; // else its last lines say more
    }
    throw new IOException("ended before it was ready: " + exit.join() + lastLines());
  }

  /**
   * Sends one control command and returns its one-line answer, as {@link #command} does, or throws when the app answers
   * that it failed. Input such as {@code tap} has succeeded once it is queued.
   *
   * @throws ApksimCommandException if the command failed
   * @throws IOException if the app has ended, with how, or did not answer in time; or if its apksim is older than this
   *     method
   */
  public String run(String line) throws IOException {
    String name = name(line);
    int timeout = (int) Math.min(Integer.MAX_VALUE, commandTimeout.toMillis());
    if (!checks) {
      // Asked once, before the first command: an older apksim refuses the word, but logs the line it came with, which
      // may type a password.
      String answer = ask("checked ping", timeout);
      if (!answer.equals("ok pong")) throw new IOException("this apksim cannot say whether a command failed, use a newer one: " + answer);
      checks = true;
    }
    String answer = ask("checked " + line, timeout);
    if (answer.startsWith("ok ")) return answer.substring(3);
    throw new ApksimCommandException(name, answer.startsWith("failed ") ? answer.substring(7) : answer);
  }

  /** Whether the app's apksim is known to take {@code checked COMMAND}. */
  private volatile boolean checks;

  /**
   * Sends one control command and returns its one-line answer as it is, an {@code error: ...} too
   * (docs/internals/control-commands.md; {@code apksim --help} names the main ones). Commands from several threads
   * run one after another. {@link #run} tells a failure from an answer. To end the app use {@link #close}: {@code quit}
   * ends it before it can answer, so sent from here it throws as for an app that has ended.
   *
   * @throws IOException if the app has ended, with how, or did not answer in time
   * @throws IllegalArgumentException for a command that answers with a feed ({@code stream}, which is {@link #frames()}, {@code audiowatch},
   *     which is {@link #audio()}, {@code netwatch} and the other {@code ...watch} ones), which one line cannot return
   */
  public String command(String line) throws IOException {
    name(line);
    return ask(line, (int) Math.min(Integer.MAX_VALUE, commandTimeout.toMillis()));
  }

  /** The command's name, of a line that one answer can follow. */
  private String name(String line) {
    if (line.indexOf('\n') >= 0 || line.indexOf('\r') >= 0) throw new IllegalArgumentException("a command is one line");
    String name = line.trim().split("\\s+")[0];
    if (name.equals("stream") || name.endsWith("watch") && (!name.equals("watch") || device && line.trim().equals(name))) throw new IllegalArgumentException(name + " answers with a feed, not a line");
    return name;
  }

  private String ask(String line, int timeoutMs) throws IOException {
    commands.lock();
    try {
      // Not dialed once it has ended: another instance may have its port by now.
      if (!process.isAlive()) throw ended(new IOException("the app has ended"));
      try {
        if (channel == null) channel = connect(timeoutMs);
        return channel.exchange(line, timeoutMs);
      } catch (IOException e) {
        if (channel != null) channel.close(); // an answer that comes later must not be taken for the next command's
        channel = null;
        throw e instanceof SocketTimeoutException && !exit.isDone() ? e : ended(e);
      }
    } finally {
      commands.unlock();
    }
  }

  /**
   * What to throw for a connection that closed or could not be made: how the app ended, which is known a moment after
   * its connection closes (a crash is still being printed then), or {@code e} if it has not ended.
   */
  private IOException ended(IOException e) {
    return ended(e, 5000);
  }

  private IOException ended(IOException e, int waitMs) {
    try {
      return new IOException("the app has ended (" + exit.get(waitMs, TimeUnit.MILLISECONDS) + ")", e);
    } catch (InterruptedException interrupted) {
      Thread.currentThread().interrupt();
      return e;
    } catch (TimeoutException | java.util.concurrent.ExecutionException still) {
      return e;
    }
  }

  private Channel connect(int timeoutMs) throws IOException {
    Integer number = port.getNow(null);
    if (number == null) throw new IOException("no control port yet");
    return new Channel(number, token, timeoutMs);
  }

  /**
   * The apps of a device with several, in the order they were given: the launch's own first.
   *
   * @throws IllegalStateException for a launch without apps {@link ApksimLaunch#beside} its own
   */
  public List<ApksimApp> apps() throws IOException {
    if (!device) throw new IllegalStateException("this launch has one app");
    String answer = run("state");
    try {
      return ApksimApp.parse(answer);
    } catch (IllegalArgumentException e) {
      throw new IOException("state answered something else: " + answer, e);
    }
  }

  /** The device and what is on its screen, now. */
  public ApksimInfo info() throws IOException {
    String answer = run("info");
    try {
      return ApksimInfo.parse(answer);
    } catch (IllegalArgumentException e) {
      throw new IOException("info answered something else: " + answer, e);
    }
  }

  /**
   * Runs a command of the device's shell, as {@code adb shell} does but with no adb: {@code am}, {@code pm},
   * {@code settings}, {@code input}, {@code dumpsys} and the others apksim has. Each argument reaches it as it is, spaces
   * and quotes too. For example {@code shell("am", "start", "-W", "-n", "com.example/.DetailActivity", "--es", "id", "7")}.
   *
   * <p>A command that fails returns its status and is not an exception. One that goes on for good on a device
   * ({@code logcat}) prints what there is and ends. Of a long output the first 256 KB arrive, and the result says that it
   * was cut: for a picture use {@link #screenshot} rather than {@code screencap}.
   *
   * @throws IOException if the app has ended, with how, or did not answer in time
   */
  public ApksimShellResult shell(String... command) throws IOException {
    if (command.length == 0) throw new IllegalArgumentException("no command");
    StringBuilder line = new StringBuilder();
    for (String word : command) line.append(line.length() == 0 ? "'" : " '").append(word.replace("'", "'\\''")).append('\'');
    Base64.Encoder encoder = Base64.getEncoder();
    String answer = run("tabshell full " + encoder.encodeToString(line.toString().getBytes(StandardCharsets.UTF_8)));
    String[] parts = answer.split(" "); // ok STATUS [OUTPUT [truncated]]
    if (parts.length < 2 || !parts[0].equals("ok")) throw new IOException("the shell answered something else: " + answer);
    byte[] output = Base64.getDecoder().decode(parts.length < 3 ? "" : parts[2]);
    return new ApksimShellResult(Integer.parseInt(parts[1]), output, parts.length > 3 && parts[3].equals("truncated"));
  }

  /** The screen as a PNG. {@code settle} first for one that has come to rest. */
  public byte[] screenshot() throws IOException {
    Path file = folder.resolve("shot-" + shots.incrementAndGet() + ".png");
    String answer = command("shot " + file);
    if (!answer.startsWith("ok")) throw new ApksimCommandException("shot", answer);
    try (InputStream in = Files.newInputStream(file, LinkOption.NOFOLLOW_LINKS)) {  // the app can write there too
      return in.readAllBytes();
    } finally {
      Files.deleteIfExists(file);
    }
  }

  /** The screen as it changes, as JPEGs of quality 80 without the system bars. */
  public ApksimFrames frames() throws IOException {
    return frames(80, false);
  }

  /**
   * The screen as it changes.
   *
   * @param quality the JPEGs', 10 to 100; the last one asked for is every open stream's
   * @param bars draws the status and navigation bars into the frames, as apksim's own window does; while such a stream
   *     is open the navigation bar's buttons take touches. Every open stream then shows them.
   * @throws IOException if the instance has ended or did not answer in time
   */
  public ApksimFrames frames(int quality, boolean bars) throws IOException {
    return new ApksimFrames(feed("stream " + quality + (bars ? " bars" : "")), () -> ending("frame"));
  }

  /**
   * The screen as it changes, as raw pixels in memory shared with the app: for a window on this computer. To send the
   * screen anywhere else, {@link #frames()} are JPEGs. Without the system bars or a round display's mask.
   *
   * @throws IOException if the instance has ended or did not answer in time
   */
  public ApksimRawFrames rawFrames() throws IOException {
    Path file = folder.resolve("frames-" + shots.incrementAndGet());
    return new ApksimRawFrames(feed("framewatch " + file), file, () -> ending("frame"));
  }

  /**
   * What the app plays, as 16-bit samples. The computer plays it too, unless the app was launched with {@code --audio mute};
   * with {@code --audio off} there is none.
   *
   * @throws IOException if the instance has ended or did not answer in time
   */
  public ApksimAudio audio() throws IOException {
    return new ApksimAudio(feed("audiowatch"), () -> ending("audio"));
  }

  /** A connection of its own that {@code line} has made a feed: commands go on beside it. */
  private Channel feed(String line) throws IOException {
    int timeoutMs = (int) Math.min(Integer.MAX_VALUE, commandTimeout.toMillis());
    if (!process.isAlive()) throw ended(new IOException("the app has ended"));
    Channel stream = null;
    try {
      stream = connect(timeoutMs);
      String name = line.split(" ")[0];
      String answer = stream.exchange(line, timeoutMs);
      if (!answer.equals("ok " + name)) throw new IOException(name + ": " + answer);
      return stream;
    } catch (IOException e) {
      if (stream != null) stream.close();
      if (e instanceof SocketTimeoutException && !exit.isDone()) throw e;
      // Nobody listens: more likely an app that restarts its own process, which the caller tries again for, than an end.
      throw ended(e, stream == null ? 500 : 5000);
    }
  }

  /** Why a feed's connection closed. It does so a moment before the process is gone. */
  private String ending(String kind) {
    try {
      return "the app has ended (" + exit.get(5, TimeUnit.SECONDS) + ")";
    } catch (InterruptedException | java.util.concurrent.ExecutionException | TimeoutException e) {
      return "the " + kind + " stream ended";
    }
  }

  /** Completes when the app ends, by itself or not. Cancelling or completing the returned future changes nothing. */
  public CompletableFuture<ApksimExit> onExit() {
    return exit.copy();
  }

  /** The launcher's process ID, which is the app's too on a cold launch. */
  public long pid() {
    return process.pid();
  }

  /**
   * Ends the app with {@code quit}, or kills it when it does not end within 10 s, and removes the client's files. A
   * command in flight on another thread does not hold it up: the app then has a few seconds, and the command fails.
   */
  @Override
  public void close() {
    boolean idle = commands.tryLock();
    if (idle) {
      if (channel != null) channel.close();
      channel = null;
      commands.unlock();
    }
    if (process.isAlive()) {
      if (port.isDone()) {
        // A connection of its own: the open one may wait for an answer that never comes.
        try (Channel own = connect(idle ? 5000 : 2000)) {
          own.exchange("quit", idle ? 5000 : 2000);
        } catch (IOException e) {
          // It ended first, or hangs: waited for and killed below.
        }
      }
      end(idle ? 10 : 2);
    }
    try {
      Runtime.getRuntime().removeShutdownHook(atShutdown);
    } catch (IllegalStateException e) {
      // Shutting down already.
    }
    delete(folder);
  }

  /** Waits for the process to end, and kills it and what it started if it does not. */
  private void end(int seconds) {
    try {
      if (process.waitFor(seconds, TimeUnit.SECONDS)) return;
      kill();
      process.waitFor(5, TimeUnit.SECONDS);
    } catch (InterruptedException e) {
      kill();
      Thread.currentThread().interrupt();
    }
  }

  private void kill() {
    List<ProcessHandle> started = process.descendants().toList(); // asked first: they have another parent afterwards
    process.destroyForcibly();
    started.forEach(ProcessHandle::destroyForcibly);
  }

  private void endAtShutdown() {
    process.destroy();
    end(2);
    delete(folder);
  }

  private void read(ApksimLaunch launch) {
    try (BufferedReader lines = new BufferedReader(new InputStreamReader(process.getInputStream(), StandardCharsets.UTF_8))) {
      for (String line; (line = lines.readLine()) != null; ) {
        Matcher m;
        if (!port.isDone() && (m = PORT.matcher(line)).matches()) port.complete(Integer.valueOf(m.group(1)));
        else if ((m = EXIT.matcher(line)).matches()) exitReason = m.group(1);
        synchronized (tail) {
          if (tail.size() == TAIL) tail.removeFirst();
          tail.addLast(line);
        }
        try {
          launch.output.accept(line);
        } catch (Throwable e) {
          // The listener's own fault (a test's AssertionError too) must not stop the pipe being read: the app would block on it.
        }
      }
    } catch (IOException e) {
      // The process was killed.
    }
  }

  private void readLog(Consumer<ApksimLogLine> listener) {
    CompletableFuture<Process> gone = process.onExit(); // not `exit`, which waits for this thread
    CompletableFuture.anyOf(port, gone).join();
    // Again after each end: an app that restarts its own process has a new log, on the same port.
    while (!gone.isDone()) {
      try (Channel channel = connect(10_000)) {
        String answer = channel.exchange("logwatch", 10_000);
        if (!answer.equals("ok logwatch")) {
          logging.completeExceptionally(new IOException("this apksim cannot send the app's log, use a newer one: " + answer));
          return;
        }
        logging.complete(null);
        channel.waitForever(); // an app may log nothing for as long as it likes
        while (true) {
          String line = channel.line();
          try {
            listener.accept(ApksimLogLine.parse(line));
          } catch (Throwable e) {
            // The listener's own fault must not cost it the lines after this one.
          }
        }
      } catch (IOException e) {
        // It has ended, or does not listen again yet.
      }
      try {
        gone.get(50, TimeUnit.MILLISECONDS);
      } catch (InterruptedException | java.util.concurrent.ExecutionException | TimeoutException e) {
        // It runs on.
      }
    }
    logging.complete(null); // or it ended before there was a log
  }

  private void readApps(Consumer<List<ApksimApp>> listener) {
    CompletableFuture.anyOf(port, process.onExit()).join();
    if (!port.isDone()) return;
    try (Channel channel = connect(10_000)) {
      channel.waitForever();
      channel.send("watch");
      while (true) {
        String line = channel.line();
        if (line.isEmpty()) continue; // it looks whether anybody listens
        List<ApksimApp> apps = ApksimApp.parse(line);
        try {
          listener.accept(apps);
        } catch (Throwable e) {
          // The listener's own fault must not cost it the changes after this one.
        }
      }
    } catch (IOException e) {
      // The device has ended.
    }
  }

  private String lastLines() {
    synchronized (tail) {
      return tail.isEmpty() ? "" : "\n  " + String.join("\n  ", tail);
    }
  }

  private static void delete(Path folder) {
    if (Files.isSymbolicLink(folder)) {  // what the app put in its place: the link alone, not the files it leads to
      try {
        Files.deleteIfExists(folder);
      } catch (IOException e) {
        // As below.
      }
      return;
    }
    try (DirectoryStream<Path> files = Files.newDirectoryStream(folder)) {
      for (Path file : files) Files.deleteIfExists(file);
      Files.deleteIfExists(folder);
    } catch (IOException e) {
      // Closed twice, or a temporary folder that something else cleans up.
    }
  }
}
