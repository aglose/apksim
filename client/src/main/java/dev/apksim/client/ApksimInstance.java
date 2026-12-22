package dev.apksim.client;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.Writer;
import java.io.OutputStreamWriter;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.SecureRandom;
import java.time.Duration;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.HexFormat;
import java.util.List;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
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
  private final CompletableFuture<Integer> port = new CompletableFuture<>();
  private final CompletableFuture<ApksimExit> exit = new CompletableFuture<>();
  private final ArrayDeque<String> tail = new ArrayDeque<>();
  private final Thread atShutdown;
  private volatile String exitReason = "";
  private int shots;
  private Socket socket;
  private BufferedReader in;
  private Writer out;

  private ApksimInstance(Process process, Path folder, String token, ApksimLaunch launch) {
    this.process = process;
    this.folder = folder;
    this.token = token;
    this.commandTimeout = launch.commandTimeout;
    // An app must not outlive the program that started it.
    atShutdown = new Thread(process::destroy, "apksim-client-shutdown");
    Thread reader = new Thread(() -> read(launch), "apksim-client-output");
    reader.setDaemon(true);
    reader.start();
    process.onExit().thenAcceptAsync(p -> {
      try {
        // Its last lines, the exit line among them. Bounded: something it started may hold its output open.
        reader.join(2000);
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
      command.addAll(launch.options);
      command.addAll(List.of("--control", "auto", "--control-token-file", tokenFile.toString(), launch.apk.toString()));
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
        if (answer.equals("pong")) return;
        throw new IOException("ping: " + answer);
      }
    } catch (TimeoutException | java.net.SocketTimeoutException e) {
      throw new IOException("not ready after " + timeout.toMillis() + " ms" + lastLines(), e);
    } catch (java.util.concurrent.ExecutionException e) {
      throw new IOException(e.getCause());
    } catch (IOException e) {
      // The connection closed under the ping: the app ended, which says more once its last lines are in.
      try {
        exit.get(5, TimeUnit.SECONDS);
      } catch (TimeoutException | java.util.concurrent.ExecutionException still) {
        throw e;
      }
    }
    throw new IOException("ended before it was ready: " + exit.join() + lastLines());
  }

  /**
   * Sends one control command and returns its one-line answer as it is, an {@code error: ...} too
   * (docs/internals/control-commands.md; {@code apksim --help} names the main ones).
   *
   * @throws IOException if the instance has ended or did not answer in time
   */
  public String command(String line) throws IOException {
    return ask(line, (int) Math.min(Integer.MAX_VALUE, commandTimeout.toMillis()));
  }

  private synchronized String ask(String line, int timeoutMs) throws IOException {
    if (line.indexOf('\n') >= 0 || line.indexOf('\r') >= 0) throw new IllegalArgumentException("a command is one line");
    try {
      if (socket == null) connect(timeoutMs);
      return exchange(line, timeoutMs);
    } catch (IOException e) {
      disconnect(); // an answer that comes later must not be taken for the next command's
      if (exit.isDone()) throw new IOException("the app has ended (" + exit.join() + ")", e);
      throw e;
    }
  }

  private void connect(int timeoutMs) throws IOException {
    Integer number = port.getNow(null);
    if (number == null) throw new IOException("no control port yet");
    socket = new Socket();
    socket.connect(new InetSocketAddress(InetAddress.getLoopbackAddress(), number), timeoutMs);
    socket.setTcpNoDelay(true);
    in = new BufferedReader(new InputStreamReader(socket.getInputStream(), StandardCharsets.UTF_8));
    out = new OutputStreamWriter(socket.getOutputStream(), StandardCharsets.UTF_8);
    String answer = exchange("auth " + token, timeoutMs);
    if (!answer.equals("ok")) throw new IOException("the instance refused the client's token: " + answer);
  }

  private String exchange(String line, int timeoutMs) throws IOException {
    socket.setSoTimeout(timeoutMs);
    out.write(line + "\n");
    out.flush();
    String answer = in.readLine();
    if (answer == null) throw new IOException("the control channel closed");
    return answer;
  }

  private void disconnect() {
    if (socket == null) return;
    try {
      socket.close();
    } catch (IOException e) {
      // Nothing is left to say on it.
    }
    socket = null;
  }

  /** The screen as a PNG. {@code settle} first for one that has come to rest. */
  public byte[] screenshot() throws IOException {
    Path file;
    synchronized (this) {
      file = folder.resolve("shot-" + ++shots + ".png");
    }
    String answer = command("shot " + file);
    if (!answer.startsWith("ok")) throw new IOException("shot: " + answer);
    try {
      return Files.readAllBytes(file);
    } finally {
      Files.deleteIfExists(file);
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

  /** Ends the app with {@code quit}, or kills it when it does not end within 10 s, and removes the client's files. */
  @Override
  public void close() {
    if (process.isAlive()) {
      try {
        if (port.isDone()) ask("quit", 5000);
      } catch (IOException e) {
        // It ended first, or hangs: waited for and killed below.
      }
      try {
        if (!process.waitFor(10, TimeUnit.SECONDS)) process.destroyForcibly().waitFor(5, TimeUnit.SECONDS);
      } catch (InterruptedException e) {
        process.destroyForcibly();
        Thread.currentThread().interrupt();
      }
    }
    synchronized (this) {
      disconnect();
    }
    try {
      Runtime.getRuntime().removeShutdownHook(atShutdown);
    } catch (IllegalStateException e) {
      // Shutting down already.
    }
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
        } catch (RuntimeException e) {
          // The listener's own fault must not stop the pipe being read: the app would block on it.
        }
      }
    } catch (IOException e) {
      // The process was killed.
    }
  }

  private String lastLines() {
    synchronized (tail) {
      return tail.isEmpty() ? "" : "\n  " + String.join("\n  ", tail);
    }
  }

  private static void delete(Path folder) {
    try (DirectoryStream<Path> files = Files.newDirectoryStream(folder)) {
      for (Path file : files) Files.deleteIfExists(file);
      Files.deleteIfExists(folder);
    } catch (IOException e) {
      // Closed twice, or a temporary folder that something else cleans up.
    }
  }
}
