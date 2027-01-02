package dev.apksim.serve;

import java.io.BufferedInputStream;
import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.PrintStream;
import java.io.PrintWriter;
import java.io.Writer;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.SocketException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.Callable;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * `apksim os --headless`: several apps on one device with no window, for tests, agents and CI (docs/multi-app.md
 * "Without a window"). It is the system process that native/shell.m is on a Mac, with the same protocol to the apps
 * (dev.apksim.SystemLink) and the same names on its control port, and none of the drawing: which app is in front, the
 * apps' starts and ends, and the intents, results, bindings and broadcasts between them.
 *
 * <p>All state is read and changed on {@link #main}; the apps' outputs and the control connections are read on threads of
 * their own, which hand over to it.
 */
public final class HeadlessShell {
  private static final String MARK = "[apksim] system: ";
  private static final Pattern PORT = Pattern.compile("\\[apksim] control port (\\d+)");
  private static final Pattern HTTP = Pattern.compile("\\s*\\S+\\s+\\S+\\s+HTTP/\\d.*");  // as Control.looksLikeHttp
  private static final String USAGE = "usage: apksim os [--engine apksim|art] --headless [--control PORT|auto] [--control-token-file FILE] [--open] APP.apk [APP.apk...] [-- LAUNCH OPTIONS for every app]";
  /** How long a command for an app waits for it to start: a cold launch on a busy machine takes tens of seconds. */
  private static final int START_MS = 180_000;

  /** How many ended devices' logs stay. */
  private static final int KEPT_LOGS = 10;

  private enum State { STOPPED, STARTING, RUNNING }

  /** An app of the device: one instance while it runs. */
  private static final class App {
    final String key;
    final String apk;
    State state = State.STOPPED;
    boolean background;
    /** It was started before: `--fresh` was for that start. */
    boolean started;
    int port;
    /** Another number for each process of it: one that restarts itself keeps its port. */
    int generation;
    Process process;
    /** The app whose intent opened this one: Back out of it, or its result, returns there. */
    App caller;
    /** Commands for it once it is up. */
    final List<String> waiting = new ArrayList<>();
    /** Sends it commands in order, on a connection of its own. */
    Sender sender;
    long resumedAt;

    App(String key, String apk) {
      this.key = key;
      this.apk = apk;
    }
  }

  private record Request(App from, String id, App to) {}

  private record Binding(App from, String id, App to, boolean provider) {}

  private final String launcher;
  private final Path logs;
  private final List<String> options;
  /** What a connection must present first, to the shell and to its apps ({@code --control-token-file}), or null. */
  private final String token;
  private final List<App> apps = new ArrayList<>();
  private final Map<Integer, Request> requests = new HashMap<>();
  private final Map<Integer, Binding> bindings = new HashMap<>();
  private final List<LinkedBlockingQueue<String>> watchers = new CopyOnWriteArrayList<>();
  private final ScheduledExecutorService main = Executors.newSingleThreadScheduledExecutor(r -> new Thread(r, "shell"));
  private final ExecutorService aside = Executors.newCachedThreadPool(HeadlessShell::daemon);
  private int lastToken;
  private int lastGeneration;
  private App front;
  private String lastState = "";
  private boolean quitting;

  private HeadlessShell(String launcher, Path logs, List<String> apks, List<String> options, String token) {
    this.token = token;
    this.launcher = launcher;
    this.logs = logs;
    this.options = options;
    for (String apk : apks) {
      String name = Path.of(apk).getFileName().toString().replaceFirst("\\.apk$", "").replaceAll("[\\s:,=]", "-");
      String key = name;
      for (int n = 2; named(key) != null; n++) key = name + "-" + n;
      apps.add(new App(key, apk));
    }
  }

  private static Thread daemon(Runnable r) {
    Thread t = new Thread(r, "shell-io");
    t.setDaemon(true);
    return t;
  }

  public static void main(String[] args) throws IOException {
    String control = "auto", tokenFile = null;
    boolean open = false;
    List<String> apks = new ArrayList<>(), options = new ArrayList<>();
    for (int i = 0; i < args.length; i++) {
      if (args[i].equals("--")) {
        options.addAll(Arrays.asList(args).subList(i + 1, args.length));
        break;
      }
      if (args[i].equals("--control") && i + 1 < args.length) control = args[++i];
      else if (args[i].equals("--control-token-file") && i + 1 < args.length) tokenFile = Path.of(args[++i]).toAbsolutePath().toString();
      else if (args[i].equals("--open")) open = true;
      else if (args[i].equals("--engine") && i + 1 < args.length) options.addAll(List.of("--engine", args[++i]));
      else if (args[i].startsWith("-")) fail("unknown option " + args[i] + "\n" + USAGE);
      else apks.add(args[i]);
    }
    if (apks.isEmpty() || !control.matches("auto|\\d{1,5}")) fail(USAGE);
    List<String> real = new ArrayList<>();
    for (String apk : apks) {
      if (!Files.exists(Path.of(apk))) fail("no such file: " + apk);
      real.add(Path.of(apk).toAbsolutePath().normalize().toString());
    }
    for (String o : options) {
      if (o.equals("--control") || o.equals("--control-token-file") || o.equals("--window") || o.equals("--instrument")) fail(o + " is not for the apps of `os --headless`");
    }
    String token = null;
    if (tokenFile != null) {
      try {
        token = Files.readString(Path.of(tokenFile)).strip();
      } catch (IOException e) {
        fail("cannot read the control token: " + e);
      }
      // As Control.readToken has it, which would refuse it in every app.
      if (token.length() < 16 || token.chars().anyMatch(Character::isWhitespace)) fail("the control token in " + tokenFile + " must be at least 16 characters with no spaces");
      options.addAll(0, List.of("--control-token-file", tokenFile));
    }
    Path logs = Path.of(System.getProperty("apksim.state"), "cache", "shell", "headless-" + ProcessHandle.current().pid());
    Files.createDirectories(logs);
    sweep(logs.getParent());
    HeadlessShell shell = new HeadlessShell(System.getProperty("apksim.root") + "/apksim", logs, real, options, token);
    ServerSocket server = new ServerSocket(control.equals("auto") ? 0 : Integer.parseInt(control), 16, InetAddress.getLoopbackAddress());
    if (open) {
      shell.on(() -> {
        shell.open(shell.apps.get(0));
        return null;
      });
    }
    Runtime.getRuntime().addShutdownHook(new Thread(shell::endAll));
    shell.main.scheduleWithFixedDelay(shell::poll, 500, 500, TimeUnit.MILLISECONDS);
    System.out.println("[apksim] control port " + server.getLocalPort());
    System.out.println("[apksim] os: " + shell.apps.size() + " apps, logs in " + logs);
    while (true) {
      Socket s = server.accept();
      daemon(() -> shell.serve(s)).start();
    }
  }

  /** Removes the logs of devices that have ended, but for the last few: they are what is left of a run that failed. */
  private static void sweep(Path shells) throws IOException {
    List<Path> ended = new ArrayList<>();
    try (var folders = Files.newDirectoryStream(shells, "headless-*")) {
      for (Path folder : folders) {
        String pid = folder.getFileName().toString().substring(9);
        if (pid.matches("\\d{1,9}") && ProcessHandle.of(Long.parseLong(pid)).isEmpty()) ended.add(folder);
      }
    }
    ended.sort(java.util.Comparator.comparingLong(f -> -f.toFile().lastModified()));
    for (Path folder : ended.subList(Math.min(KEPT_LOGS, ended.size()), ended.size())) {
      try (var files = Files.newDirectoryStream(folder, "*.log")) {
        for (Path file : files) Files.deleteIfExists(file);
        Files.deleteIfExists(folder);
      } catch (IOException e) {
        // another device's sweep has it
      }
    }
  }

  private static void fail(String why) {
    System.err.println("apksim os: " + why);
    System.exit(2);
  }

  // ---------------------------------------------------------------------------------------------- the control port

  private void serve(Socket s) {
    try (s; BufferedReader in = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.UTF_8));
        PrintStream out = new PrintStream(s.getOutputStream(), true, StandardCharsets.UTF_8)) {
      s.setTcpNoDelay(true);
      String line = in.readLine();
      if (line == null || HTTP.matcher(line).matches()) return;  // a page in a browser can POST to a loopback port
      // As an instance's own port (Control.admit): with a token, nothing else comes first; without one, `auth` is ok.
      if (line.trim().matches("auth( .*)?")) {
        if (token != null && !java.security.MessageDigest.isEqual(line.trim().substring(4).trim().getBytes(StandardCharsets.UTF_8), token.getBytes(StandardCharsets.UTF_8))) {
          out.println("error: this control channel wants `auth TOKEN` first (--control-token-file)");
          return;
        }
        out.println("ok");
        line = in.readLine();
      } else if (token != null) {
        out.println("error: this control channel wants `auth TOKEN` first (--control-token-file)");
        return;
      }
      for (; line != null; line = in.readLine()) {
        line = line.trim();
        if (line.isEmpty()) continue;
        if (line.equals("watch")) {
          watch(out);
          return;
        }
        String[] w = line.split("\\s+", 2);
        if ((w[0].equals("logwatch") || w[0].equals("framewatch")) && options.contains("art")) {
          out.println("error: " + w[0] + " is not supported by the art engine");
          continue;
        }
        if (w[0].equals("logwatch")) {
          out.println("ok logwatch");
          new AllFeed(out, "logwatch").serve(in);
          return;
        }
        if (w[0].equals("audiowatch")) {
          out.println("ok audiowatch");
          new SoundFeed(out, line).serve(in);
          return;
        }
        if (w[0].equals("micwatch")) {
          int mic = options.lastIndexOf("--mic");
          if (mic < 0 || options.get(mic + 1).equals("off")) {
            out.println("error: no microphone (start with --mic synthetic, live or FILE.wav)");
            continue;
          }
          out.println("ok micwatch");
          new MicFeed(out).serve(in);
          return;
        }
        if (w[0].equals("stream") || w[0].equals("framewatch")) {
          String wrong = w[0].equals("framewatch") ? (w.length < 2 ? "error: usage: framewatch FILE" : null)
              : line.matches("stream( \\d+)?( bars)?") ? null : "error: only JPEG frames follow the app in front: ask an app's own port for video";
          if (wrong != null) {
            out.println(wrong);
            continue;
          }
          out.println("ok " + w[0]);
          new FrontFeed(line, out).serve(in);
          return;
        }
        if (w[0].endsWith("watch") && !w[0].equals("watch")) {
          out.println("error: " + w[0] + " is a feed of one app: ask its own port, which `state` lists");
          continue;
        }
        boolean checked = line.startsWith("checked ");
        if (!checked) {
          out.println(command(line));
          continue;
        }
        String asked = line.substring(8).trim();
        if (asked.startsWith("app ")) {
          // The app's own word on whether it failed.
          String[] to = asked.split("\\s+", 3);
          App a = to.length < 3 ? null : on(() -> named(to[1]));
          String answer = a == null ? own(asked) : ask(a, "checked " + to[2]);
          out.println(answer.startsWith("error") ? "failed " + answer : answer);
          continue;
        }
        String own = own(asked);
        out.println(own != null ? (own.startsWith("error") ? "failed " : "ok ") + own : forward(line));
      }
    } catch (IOException e) {
      // the client went
    }
  }

  private String command(String line) {
    String own = own(line);
    return own != null ? own : forward(line);
  }

  /** The shell's own commands, or null for one that is the front app's. */
  private String own(String line) {
    String[] w = line.split("\\s+", 2);
    String rest = w.length > 1 ? w[1].trim() : "";
    return switch (w[0]) {
      case "state" -> on(this::state);
      case "home" -> on(() -> {
        goHome();
        return "ok";
      });
      case "back" -> back();
      case "close" -> {
        App a = on(() -> {
          App named = named(rest);
          if (named != null) close(named);
          return named;
        });
        if (a == null) yield "error: no app " + rest;
        // Answered at its end: an `open` that came before it would find the app still there.
        for (int ms = 0; ms < 10_000 && on(() -> a.state != State.STOPPED); ms += 20) sleep(20);
        yield "ok";
      }
      case "open", "start" -> on(() -> {
        App a = named(rest);
        if (a == null) return "error: no app " + rest;
        if (w[0].equals("start")) {
          start(a);
        } else {
          a.caller = null;
          open(a);
        }
        return "ok";
      });
      case "app" -> {
        String[] to = rest.split("\\s+", 2);
        App a = on(() -> named(to[0]));
        yield a == null || to.length < 2 ? "error: usage: app NAME|N COMMAND; the apps are in `state`" : ask(a, to[1]);
      }
      case "quit" -> {
        daemon(() -> System.exit(0)).start();
        yield "ok";
      }
      default -> null;
    };
  }

  private <T> T on(Callable<T> work) {
    try {
      return main.submit(work).get();
    } catch (InterruptedException | ExecutionException e) {
      throw new IllegalStateException(e);
    }
  }

  /** Any other command is the front app's: `tap`, `nodes`, `shot`, as on an instance's own port. */
  private String forward(String line) {
    App a = on(() -> front);
    if (a == null) return (line.startsWith("checked ") ? "failed " : "") + "error: no app is in front (`open NAME`, or `app NAME COMMAND`)";
    return ask(a, line);
  }

  /** An app's answer to a command, once it is up. */
  private String ask(App a, String line) {
    for (long end = System.nanoTime() + START_MS * 1_000_000L; ; ) {
      int port = on(() -> a.state == State.RUNNING ? a.port : a.state == State.STARTING ? 0 : -1);
      if (port < 0) return "error: " + a.key + " is not running";
      if (port > 0) {
        try {
          return ctl(port, line, 0);
        } catch (IOException e) {
          return "error: " + a.key + ": " + e.getMessage();
        }
      }
      if (System.nanoTime() > end) return "error: " + a.key + " did not start";
      sleep(50);
    }
  }

  /** `watch`: this connection gets the state now and at each change, until it closes. */
  private void watch(PrintStream out) {
    LinkedBlockingQueue<String> lines = changes();
    String last = "";
    try {
      while (!out.checkError()) {
        String line = lines.poll(5, TimeUnit.SECONDS);
        if (last.equals(line)) continue;  // an app that restarted itself: news for a Feed
        if (line != null) last = line;
        out.println(line == null ? "" : line);  // an empty one finds out that the client went
      }
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    } finally {
      watchers.remove(lines);
    }
  }

  /** The state now and at each change; its taker removes it from {@link #watchers}. */
  private LinkedBlockingQueue<String> changes() {
    LinkedBlockingQueue<String> lines = new LinkedBlockingQueue<>();
    on(() -> {
      lines.add(state());
      return watchers.add(lines);
    });
    return lines;
  }

  /** As the Mac's shell answers it: `mode=app front=KEY apps=KEY:STATE:PORT:0,...`. */
  private String state() {
    List<String> out = new ArrayList<>();
    for (App a : apps) {
      String st = a.state == State.STOPPED ? "stopped" : a.state == State.STARTING ? "starting" : a.background ? "background" : "running";
      out.add(a.key + ":" + st + ":" + a.port + ":0");
    }
    return "mode=" + (front == null ? "home front=-" : "app front=" + front.key) + " apps=" + String.join(",", out) + " shade=closed";
  }

  private void changed() {
    String now = state();
    if (now.equals(lastState)) return;
    lastState = now;
    tellWatchers();
  }

  // ---------------------------------------------------------------------------------------------- feeds

  /** A connection that has become a feed: it follows the state's changes until the client closes it. */
  private abstract class Feed {
    /** The client's end. Written to under this feed's lock, whole messages at a time. */
    final PrintStream out;
    private boolean over;

    Feed(PrintStream out) {
      this.out = out;
    }

    /** The state may have changed. Called on one thread. */
    abstract void update();

    /** What the client sends once the feed runs. */
    void heard(String line) {}

    abstract void end();

    final void serve(BufferedReader in) {
      LinkedBlockingQueue<String> changes = changes();
      Thread follower = daemon(() -> {
        try {
          while (true) {
            changes.take();
            synchronized (this) {
              if (over) return;
            }
            update();
          }
        } catch (InterruptedException | IllegalStateException e) {
          // the client went
        }
      });
      follower.start();
      try {
        for (String line; (line = in.readLine()) != null; ) heard(line);
      } catch (IOException e) {
        // as at its end
      } finally {
        watchers.remove(changes);
        synchronized (this) {
          over = true;
        }
        follower.interrupt();
        try {
          follower.join();  // it may be opening a connection, which end() closes
        } catch (InterruptedException e) {
          Thread.currentThread().interrupt();
        }
        end();
      }
    }
  }

  /** `logwatch`: every app's log as one, each from its start on. */
  private class AllFeed extends Feed {
    private final String command;
    final Map<Integer, Socket> open = new HashMap<>();  // by the app's generation; guarded by this

    AllFeed(PrintStream out, String command) {
      super(out);
      this.command = command;
    }

    /** What the client gets for an app's line, or null for nothing. Under this feed's lock. */
    String line(int generation, String line) {
      return line;
    }

    /** An app's connection has been opened. Under this feed's lock. */
    void opened(Socket s) throws IOException {}

    /** An app's connection has ended. Under this feed's lock. */
    void ended(int generation) {}

    @Override
    void update() {
      List<int[]> running = on(() -> apps.stream().filter(a -> a.state == State.RUNNING).map(a -> new int[] {a.generation, a.port}).toList());
      for (int[] app : running) {
        int generation = app[0];
        synchronized (this) {
          if (open.containsKey(generation)) continue;
        }
        Socket s;
        BufferedReader lines;
        try {
          s = connect(app[1]);
          say(s, command);
          lines = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.UTF_8));
        } catch (IOException e) {
          continue;  // it ended: the state says so next
        }
        synchronized (this) {
          open.put(generation, s);
          try {
            opened(s);
          } catch (IOException e) {
            // as below
          }
        }
        daemon(() -> {
          try (s) {
            lines.readLine();  // its ok
            for (String line; (line = lines.readLine()) != null; ) {
              synchronized (this) {
                String told = line(generation, line);
                if (told != null) out.println(told);
              }
            }
          } catch (IOException e) {
            // it ended, or the client went
          }
          synchronized (this) {
            open.remove(generation, s);
            ended(generation);
          }
        }).start();
      }
    }

    @Override
    synchronized void end() {
      open.values().forEach(HeadlessShell::closeQuietly);
    }
  }

  /**
   * `audiowatch [opus]`: every app's sound on one connection, as a device's speaker has it, whichever app is in front. Each
   * app numbers its tracks from 1, so they are numbered anew here. What the client says (`stream off|on`, `codec ...`) goes
   * to every app, and to one that starts later.
   */
  private final class SoundFeed extends AllFeed {
    // Guarded by this:
    private final Map<List<Object>, Integer> tracks = new HashMap<>();
    private String stream, codec;

    SoundFeed(PrintStream out, String command) {
      super(out, command);
    }

    @Override
    String line(int generation, String line) {
      String[] w = line.split(" ", 4);  // u|o PRESENTED_US TRACK RATE CHANNELS BASE64
      return w.length < 4 ? line : w[0] + " " + w[1] + " " + tracks.computeIfAbsent(List.of(generation, w[2]), k -> tracks.size() + 1) + " " + w[3];
    }

    @Override
    void opened(Socket s) throws IOException {
      if (codec != null) say(s, codec);
      if (stream != null) say(s, stream);
    }

    @Override
    synchronized void heard(String line) {
      if (line.startsWith("stream ")) stream = line;
      else if (line.startsWith("codec ")) codec = line;
      else return;
      for (Socket s : open.values()) {
        try {
          say(s, line);
        } catch (IOException e) {
          // it ended
        }
      }
    }
  }

  /**
   * `micwatch`: the device's one microphone. It records while any app does, and what the client sends goes to each app that
   * records then.
   */
  private final class MicFeed extends AllFeed {
    // Guarded by this:
    private final Set<Integer> recording = new HashSet<>();
    private Boolean told;

    MicFeed(PrintStream out) {
      super(out, "micwatch");
      synchronized (this) {
        out.println(tell());
      }
    }

    /** The line for the client when it has not been told yet, or null. */
    private String tell() {
      boolean now = !recording.isEmpty();
      if (told != null && told == now) return null;
      told = now;
      return now ? "mic recording" : "mic idle";
    }

    @Override
    String line(int generation, String line) {
      if (line.equals("mic recording")) recording.add(generation);
      else if (line.equals("mic idle")) recording.remove(generation);
      else return line;  // what was wrong with one sent
      return tell();
    }

    @Override
    void ended(int generation) {
      recording.remove(generation);
      String changed = tell();
      if (changed != null) out.println(changed);
    }

    @Override
    synchronized void heard(String line) {
      boolean sound = line.startsWith("pcm ");
      open.forEach((generation, s) -> {
        if (sound && !recording.contains(generation)) return;
        try {
          say(s, line);
        } catch (IOException e) {
          // it ended
        }
      });
    }
  }

  /**
   * `stream` and `framewatch`: the frames of whichever app is in front, on one connection. Each app numbers its frames
   * and its files from 1, so `framewatch`'s are numbered anew here (docs/shared-frames.md has the lines).
   */
  private final class FrontFeed extends Feed {
    private final String command;
    /** `framewatch`'s FILE, or null for `stream`. */
    private final String file;
    // Guarded by this:
    private Socket current;
    private int shown;  // the front app's generation, 0 with none
    private int apps;
    private int files;
    private long base, last;  // the frames sent before the current app's first, and the newest one's number
    private String viewport;

    FrontFeed(String command, PrintStream out) {
      super(out);
      this.command = command;
      this.file = command.startsWith("framewatch ") ? command.substring(11).trim() : null;
    }

    @Override
    void update() {
      int[] f = on(() -> front != null && front.state == State.RUNNING ? new int[] {front.generation, front.port} : new int[2]);
      int now = f[0];
      int app;
      synchronized (this) {
        if (now == shown) return;
        closeQuietly(current);
        current = null;
        shown = now;
        base = last;
        app = ++apps;
      }
      if (now == 0) return;  // home, or an app that starts: the last frame stays
      try {
        Socket s = connect(f[1]);
        // The answer and what follows it are read by one reader, which may read ahead.
        InputStream in = new BufferedInputStream(s.getInputStream(), 1 << 16);
        synchronized (this) {
          current = s;
          say(s, file == null ? command : "framewatch " + file + ".app" + app);
          if (viewport != null) say(s, viewport);
        }
        daemon(() -> pump(s, in, now)).start();
      } catch (IOException e) {
        synchronized (this) {
          shown = 0;  // it ended: asked for again when the state says that one runs
        }
      }
    }

    private void pump(Socket s, InputStream in, int of) {
      try (s) {
        String answer = readLine(in);
        if (!answer.startsWith("ok")) throw new IOException(answer);
        if (file == null) frames(s, new DataInputStream(in));
        else lines(s, in);
      } catch (EOFException | SocketException e) {
        // the app ended, or is not in front now
      } catch (IOException | RuntimeException e) {
        System.out.println("[apksim] os: " + command.split(" ")[0] + ": " + e);
      }
      // The app's process ended, and the next one's frames follow, or only its feed did (no room for its file): then so
      // does this one, as on the app's own port.
      sleep(1000);
      if (!on(() -> front != null && front.state == State.RUNNING && front.generation == of)) return;
      try (Socket alive = connect(on(() -> front == null ? 0 : front.port))) {
        sleep(1000);
        if (on(() -> front == null || front.generation != of)) return;  // its next process: attach() was about to say so
        synchronized (this) {
          if (current == s) out.close();
        }
      } catch (IOException e) {
        // it is on its way to its next process, or its end
      }
    }

    /** FrameStream's: a length, and that many bytes. */
    private void frames(Socket s, DataInputStream in) throws IOException {
      while (true) {
        int length = in.readInt();
        if (length < 0 || length > 64 << 20) throw new IOException("not a frame: " + length + " bytes");
        byte[] frame = new byte[4 + length];
        frame[0] = (byte) (length >> 24);
        frame[1] = (byte) (length >> 16);
        frame[2] = (byte) (length >> 8);
        frame[3] = (byte) length;
        in.readFully(frame, 4, length);
        synchronized (this) {
          if (current != s) return;
          out.write(frame, 0, frame.length);
          out.flush();
        }
      }
    }

    private void lines(Socket s, InputStream in) throws IOException {
      while (true) {
        String line = readLine(in);
        String[] w = line.split(" ", 7);
        synchronized (this) {
          if (w[0].equals("s")) {
            // s GEN W H COUNT PATH
            Path made = Path.of(line.split(" ", 6)[5]);
            if (current != s) {
              Files.deleteIfExists(made);  // nobody will map it
              return;
            }
            String named = file + "." + (files + 1);
            Files.move(made, Path.of(named));  // throws for a file that is there: not this feed's to remove (end)
            files++;
            out.println("s " + files + " " + w[2] + " " + w[3] + " " + w[4] + " " + named);
          } else if (current != s) {
            return;
          } else if (w[0].equals("f")) {
            last = base + Long.parseLong(w[1]);
            out.println("f " + last + line.substring(2 + w[1].length()));
          }
        }
      }
    }

    /** A `viewport`, which the next app is told too, or the frames that the client is done with. */
    @Override
    synchronized void heard(String line) {
      String[] w = line.trim().split("\\s+");
      if (w[0].equals("viewport")) viewport = line;
      if (w[0].equals("r")) {
        StringBuilder own = new StringBuilder("r");
        // An earlier app's went with its connection.
        for (int i = 1; i < w.length; i++) if (Long.parseLong(w[i]) > base) own.append(' ').append(Long.parseLong(w[i]) - base);
        if (own.length() == 1) return;
        line = own.toString();
      }
      try {
        if (current != null) say(current, line);
      } catch (IOException e) {
        // it ended
      }
    }

    @Override
    synchronized void end() {
      closeQuietly(current);
      current = null;
      // Those that the client did not get to map: it deletes the others.
      for (int i = 1; i <= files; i++) {
        try {
          Files.deleteIfExists(Path.of(file + "." + i));
        } catch (IOException e) {
          // its folder went
        }
      }
    }
  }

  private static void say(Socket s, String line) throws IOException {
    s.getOutputStream().write((line + "\n").getBytes(StandardCharsets.UTF_8));
  }

  private static void closeQuietly(Socket s) {
    try {
      if (s != null) s.close();
    } catch (IOException e) {
      // it is gone either way
    }
  }

  /** One line and nothing after it, for a stream whose rest is read some other way. */
  private static String readLine(InputStream in) throws IOException {
    ByteArrayOutputStream line = new ByteArrayOutputStream();
    for (int b; (b = in.read()) != '\n'; ) {
      if (b < 0) throw new EOFException("the connection closed");
      if (b != '\r') line.write(b);
    }
    return line.toString(StandardCharsets.UTF_8);
  }

  private void tellWatchers() {
    String now = state();
    for (LinkedBlockingQueue<String> w : watchers) w.add(now);
  }

  private App named(String name) {
    if (name.matches("\\d{1,4}")) return Integer.parseInt(name) < apps.size() ? apps.get(Integer.parseInt(name)) : null;
    for (App a : apps) if (a.key.equals(name)) return a;
    return null;
  }

  // ---------------------------------------------------------------------------------------------- the front app

  private void open(App a) {
    App old = front;
    if (old != null && old != a) background(old);
    front = a;
    if (a.state == State.STOPPED) launch(a);
    else if (a.state == State.RUNNING && a.background) resume(a);
    a.background = false;
    changed();
  }

  private void goHome() {
    if (front != null) background(front);
    front = null;
    changed();
  }

  private void background(App a) {
    if (a.background) return;
    a.background = true;
    send(a, "home");  // one that is still starting is sent it once it is up (attach)
  }

  private void resume(App a) {
    a.resumedAt = System.nanoTime();
    send(a, "resume");
  }

  /**
   * Back, and the answer once the app has taken it: out of its last activity, home or the app that opened it is there. The
   * app does not say whether it left, so it is looked at for 0.3 s; {@link #poll} finds one that takes longer.
   */
  private String back() {
    App a = on(() -> front);
    if (a == null) return "ok";
    // What hides it after Back is Back, if it was shown before, however short a time ago it came to the front (left).
    boolean shown = ask(a, "sysbars").contains("hidden=none");
    String answer = ask(a, "back");
    for (int ms = 40; ms <= 160 && on(() -> front) == a; ms *= 2) {
      sleep(ms);
      left(a, shown);
    }
    return answer;
  }

  private void poll() {
    App a = front;
    if (a != null && a.state == State.RUNNING) aside.execute(() -> left(a, false));
  }

  /** Whether the front app put its own task back (Back on its root activity, moveTaskToBack): what was under it shows. */
  private void left(App a, boolean surely) {
    int port = on(() -> a.state == State.RUNNING ? a.port : 0);
    if (port == 0) return;
    long asked = System.nanoTime();
    String bars;
    try {
      bars = ctl(port, "sysbars", 2000);
    } catch (IOException e) {
      return;
    }
    if (!bars.contains("hidden=home")) return;
    on(() -> {
      // (One read before a `resume` had its effect says nothing: that goes on another connection.)
      if (front != a || a.background || !surely && asked - a.resumedAt < 1_000_000_000L) return null;
      a.background = true;
      App caller = a.caller;
      a.caller = null;
      front = null;
      if (caller != null && caller.state == State.RUNNING) open(caller);
      changed();
      return null;
    });
  }

  // ---------------------------------------------------------------------------------------------- starts and ends

  private void launch(App a) {
    if (quitting) return;
    a.state = State.STARTING;
    a.background = false;
    List<String> cmd = new ArrayList<>(List.of(launcher, "--headless", "--control", "auto"));
    // Data wiped once, not each time an app that ended is opened again.
    for (String o : options) if (!a.started || !o.equals("--fresh")) cmd.add(o);
    a.started = true;
    // The other apps, known to this one from its first line (`system peer` reaches it only after its onCreate).
    for (App o : apps) if (o != a && !o.apk.equals(a.apk)) cmd.addAll(List.of("--peer", o.apk));
    cmd.add(a.apk);
    Process p;
    try {
      p = new ProcessBuilder(cmd).redirectInput(ProcessBuilder.Redirect.from(new java.io.File("/dev/null"))).redirectErrorStream(true).start();
    } catch (IOException e) {
      System.out.println("[apksim] os: cannot start " + a.key + ": " + e.getMessage());
      ended(a, null);
      return;
    }
    a.process = p;
    daemon(() -> read(a, p)).start();
  }

  /** An instance's output: to its log, and read for its control port, what it asks of the system, and its end. */
  private void read(App a, Process p) {
    try (BufferedReader in = new BufferedReader(new InputStreamReader(p.getInputStream(), StandardCharsets.UTF_8));
        Writer log = Files.newBufferedWriter(logs.resolve(a.key + ".log"))) {
      for (String line; (line = in.readLine()) != null; ) {
        log.write(line + "\n");
        log.flush();
        if (line.startsWith(MARK)) {
          String[] words = line.substring(MARK.length()).split(" ");
          main.execute(() -> guarded(() -> system(a, words)));
          continue;
        }
        System.out.println(a.key + ": " + line);
        Matcher m = PORT.matcher(line);
        if (m.find()) main.execute(() -> attach(a, p, Integer.parseInt(m.group(1))));
      }
    } catch (IOException e) {
      // the end of its output
    }
    try {
      int code = p.waitFor();
      if (code != 0) System.out.println("[apksim] os: " + a.key + " ended with " + code + " (" + logs.resolve(a.key + ".log") + ")");
      main.execute(() -> ended(a, p));
    } catch (InterruptedException | java.util.concurrent.RejectedExecutionException e) {
      // the shell ends
    }
  }

  private static void guarded(Runnable work) {
    try {
      work.run();
    } catch (RuntimeException e) {
      e.printStackTrace();  // one app's odd line is no reason to end the device
    }
  }

  private void attach(App a, Process p, int port) {
    if (a.process != p) return;
    if (a.sender != null) a.sender.end();  // it restarted its process: the old one's connection goes, and its bindings
    if (a.port != 0) dropBindings(a);
    a.port = port;
    a.generation = ++lastGeneration;
    a.state = State.RUNNING;
    a.sender = new Sender(port);
    a.resumedAt = System.nanoTime();
    for (App o : apps) if (o != a && !o.apk.equals(a.apk)) send(a, "system peer " + o.apk);
    for (String c : a.waiting) send(a, c);
    a.waiting.clear();
    if (a.background) send(a, "home");
    changed();
    tellWatchers();  // the same state, when it restarted itself: a Feed must ask the new process
  }

  private void ended(App a, Process p) {
    if (a.process != p && p != null) return;
    for (Integer t : List.copyOf(requests.keySet())) {
      Request r = requests.get(t);
      if (r.from == a) requests.remove(t);
      else if (r.to == a) answer(t, "0", "-");  // handed to it and never answered: cancelled
    }
    a.waiting.clear();
    dropBindings(a);
    for (App o : apps) if (o.caller == a) o.caller = null;
    if (a.sender != null) a.sender.end();
    a.sender = null;
    a.process = null;
    a.state = State.STOPPED;
    a.port = 0;
    App caller = a.caller;
    a.caller = null;
    if (front == a) {
      front = null;
      if (caller != null && caller.state == State.RUNNING && !quitting) open(caller);
    }
    changed();
  }

  private void close(App a) {
    Process p = a.process;
    if (p == null) return;
    send(a, "quit");
    // The launcher's client stands in for the instance: ending it ends the instance (Standby).
    main.schedule(() -> {
      if (a.process == p) p.destroy();
    }, a.state == State.RUNNING ? 3 : 0, TimeUnit.SECONDS);
  }

  private void endAll() {
    List<Process> running = on(() -> {
      quitting = true;
      List<Process> out = new ArrayList<>();
      for (App a : apps) {
        if (a.process == null) continue;
        out.add(a.process);
        close(a);
      }
      return out;
    });
    for (Process p : running) {
      try {
        if (!p.waitFor(5, TimeUnit.SECONDS)) p.destroyForcibly();
      } catch (InterruptedException e) {
        return;
      }
    }
  }

  // ---------------------------------------------------------------------------------------------- between the apps

  /** The app an APK's intent is for: another one than the asking app, a running one of several that are the same APK. */
  private App target(App from, String[] w, int at) {
    String apk = String.join(" ", Arrays.asList(w).subList(at, w.length));
    App to = null;
    for (App o : apps) {
      if (o != from && o.apk.equals(apk) && (to == null || to.state == State.STOPPED && o.state != State.STOPPED)) to = o;
    }
    return to;
  }

  /** A command for an app now, or once it is up; one that is stopped is started for it, in the background. */
  private void hand(App to, String command) {
    if (to.state == State.RUNNING) {
      send(to, command);
      return;
    }
    to.waiting.add(command);
    start(to);
  }

  /** An app that is stopped, running and not in front. */
  private void start(App a) {
    if (a.state != State.STOPPED) return;
    launch(a);
    a.background = true;
    changed();
  }

  /** What an app says to the system (SystemLink, RemoteServices, RemoteProviders, RemoteBroadcasts). */
  private void system(App a, String[] w) {
    switch (w[0]) {
      case "start" -> {
        App to = w.length < 4 ? null : target(a, w, 3);
        boolean forResult = !w[1].equals("0");
        if (to == null) {
          if (forResult) send(a, "system result " + w[1] + " 0 -");
          return;
        }
        int token = forResult ? ++lastToken : 0;
        if (forResult) requests.put(token, new Request(a, w[1], to));
        String deliver = "system deliver " + token + " " + w[2];
        // In front before it has the intent, which then starts its activity on top.
        if (to.state != State.RUNNING) to.waiting.add(deliver);
        open(to);
        if (to.state == State.RUNNING) send(to, deliver);
        to.caller = a;
      }
      case "result" -> {
        Request r = w.length < 4 ? null : requests.get(Integer.parseInt(w[1]));
        if (r == null || r.to != a) return;  // not a request this app was given
        answer(Integer.parseInt(w[1]), w[2], w[3]);
        App caller = a.caller;
        if (caller != null && caller.state == State.RUNNING && front == a) {
          a.caller = null;
          open(caller);
        }
      }
      case "broadcast" -> {
        if (w.length < 3) return;
        String command = "system broadcast " + w[1];
        if (w[2].equals("-")) {
          for (App o : apps) if (o != a && o.state == State.RUNNING) send(o, command);
          return;
        }
        App to = target(a, w, 2);
        if (to != null) hand(to, command);
      }
      case "bind", "provider" -> {
        if (w.length < 4) return;
        boolean provider = w[0].equals("provider");
        App to = target(a, w, 3);
        if (to == null) {
          tell(a, "system unbound " + w[1], provider);
          return;
        }
        int token = ++lastToken;
        bindings.put(token, new Binding(a, w[1], to, provider));
        hand(to, "system bind " + token + " " + w[2]);
      }
      case "unbind" -> {
        for (Integer t : List.copyOf(bindings.keySet())) {
          Binding b = bindings.get(t);
          if (b.from == a && b.id.equals(w[1])) unbind(t);
        }
      }
      case "bound", "unbound" -> {
        int token = Integer.parseInt(w[1]);
        Binding b = bindings.get(token);
        if (b == null || b.to != a) return;
        if (w[0].equals("bound")) {
          tell(b.from, "system bound " + b.id + " " + w[2] + " " + w[3], b.provider);
        } else {
          tell(b.from, "system unbound " + b.id, b.provider);
          bindings.remove(token);
        }
      }
      default -> { }  // `notifications`: each app shows its own
    }
  }

  private void answer(int token, String code, String data) {
    Request r = requests.remove(token);
    if (r != null) send(r.from, "system result " + r.id + " " + code + " " + data);
  }

  private void unbind(int token) {
    Binding b = bindings.remove(token);
    if (b.to.state == State.RUNNING) send(b.to, "system unbind " + token);
    else b.to.waiting.removeIf(c -> c.startsWith("system bind " + token + " "));  // later, nobody would hold it
  }

  private void dropBindings(App a) {
    for (Integer t : List.copyOf(bindings.keySet())) {
      Binding b = bindings.get(t);
      if (b.from == a) {
        unbind(t);
      } else if (b.to == a) {
        bindings.remove(t);
        tell(b.from, "system unbound " + b.id, b.provider);
      }
    }
  }

  // ---------------------------------------------------------------------------------------------- sending

  private void send(App a, String command) {
    if (a.sender != null && a.state == State.RUNNING) a.sender.lines.add(command);
  }

  /**
   * An answer for an app. A provider's goes ASIDE, on a connection of its own: the app's main thread may be what waits
   * for it, and a command before it in {@link Sender}'s would wait for that thread.
   */
  private void tell(App a, String command, boolean alone) {
    if (!alone) {
      send(a, command);
    } else if (a.state == State.RUNNING) {
      int port = a.port;
      aside.execute(() -> {
        try {
          ctl(port, command, 5000);
        } catch (IOException e) {
          // it ended
        }
      });
    }
  }

  /** One app's commands, in order; what it answers is dropped. */
  private final class Sender {
    private static final String END = "";
    final LinkedBlockingQueue<String> lines = new LinkedBlockingQueue<>();

    Sender(int port) {
      daemon(() -> {
        try (Socket s = connect(port); PrintWriter out = new PrintWriter(s.getOutputStream(), true, StandardCharsets.UTF_8);
            BufferedReader in = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.UTF_8))) {
          for (String line; !(line = lines.take()).equals(END); ) {
            out.println(line);
            String answer = in.readLine();
            if (answer == null) return;
            if (answer.startsWith("error")) System.out.println("[apksim] os: " + line.split(" ")[0] + ": " + answer);
          }
        } catch (IOException | InterruptedException e) {
          // it ended
        }
      }).start();
    }

    void end() {
      lines.add(END);
    }
  }

  /** A connection to an app's port, past its token. */
  private Socket connect(int port) throws IOException {
    Socket s = new Socket();
    try {
      s.connect(new InetSocketAddress(InetAddress.getLoopbackAddress(), port), 5000);
      s.setTcpNoDelay(true);
      if (token != null) {
        s.setSoTimeout(5000);
        say(s, "auth " + token);
        String answer = readLine(s.getInputStream());
        if (!answer.equals("ok")) throw new IOException(answer);
        s.setSoTimeout(0);
      }
      return s;
    } catch (IOException e) {
      closeQuietly(s);
      throw e;
    }
  }

  private String ctl(int port, String line, int timeoutMs) throws IOException {
    try (Socket s = connect(port)) {
      s.setSoTimeout(timeoutMs);
      s.getOutputStream().write((line + "\n").getBytes(StandardCharsets.UTF_8));
      String answer = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.UTF_8)).readLine();
      if (answer == null) throw new IOException("it ended before it answered");
      return answer;
    }
  }

  private static void sleep(long ms) {
    try {
      Thread.sleep(ms);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    }
  }
}
