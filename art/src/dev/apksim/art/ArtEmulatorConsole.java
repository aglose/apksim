package dev.apksim.art;

import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.security.MessageDigest;
import java.util.Locale;
import java.util.Set;
import java.util.concurrent.*;
import java.util.function.Supplier;

/**
 * The emulator console of {@code --adb emulator} for ART (issues 879, 1847): what {@code adb emu CMD} talks to.
 * Speaks the emulator console protocol on port N (even, 5554-5584) while {@link AdbServer} listens on N + 1 and
 * announces itself to the local adb server so the instance appears as {@code emulator-N}.
 */
final class ArtEmulatorConsole implements AutoCloseable {
  private static final String NUMBER = "[+-]?[0-9]{1,3}(\\.[0-9]*)?";
  private static final String TOKEN_FILE = ".emulator_console_auth_token";

  record Auth(String token, String error) {}

  private final ServerSocket server;
  private final int adbPort;
  private final Supplier<Vm> vm;
  private final Control control;
  private final long started = System.nanoTime();
  private final Set<Socket> peers = ConcurrentHashMap.newKeySet();

  ArtEmulatorConsole(ServerSocket server, int adbPort, Supplier<Vm> vm, Control control) {
    this.server = server;
    this.adbPort = adbPort;
    this.vm = vm;
    this.control = control;
  }

  int port() { return server.getLocalPort(); }

  void start() {
    Thread t = new Thread(this::accept, "apksim-art-adb-console");
    t.setDaemon(true);
    t.start();
  }

  private void accept() {
    try {
      while (!server.isClosed()) {
        Socket s = server.accept();
        if (peers.size() >= 8) { s.close(); continue; }
        peers.add(s);
        Thread c = new Thread(() -> {
          try { session(s); }
          finally { peers.remove(s); }
        }, "apksim-art-adb-console-client");
        c.setDaemon(true);
        c.start();
      }
    } catch (IOException e) {
      if (!server.isClosed()) System.err.println("[apksim] adb emu: " + e);
    }
  }

  @Override public void close() throws IOException {
    server.close();
    for (Socket peer : peers) {
      try { peer.close(); } catch (IOException ignored) {}
    }
  }

  static Path tokenFile() {
    String f = System.getProperty("apksim.consoleTokenFile");
    return f != null && !f.isBlank() ? Path.of(f) : Path.of(System.getProperty("user.home"), TOKEN_FILE);
  }

  static Auth auth() {
    Path p = tokenFile();
    byte[] b;
    try {
      b = Files.readAllBytes(p);
    } catch (NoSuchFileException e) {
      return new Auth(null, null);
    } catch (IOException | RuntimeException e) {
      return new Auth(null, "cannot read " + p + " (" + e + ")");
    }
    String t = new String(b, StandardCharsets.ISO_8859_1).trim();
    if (t.indexOf('\n') >= 0 || t.indexOf('\r') >= 0) return new Auth(null, p + " has more than one line");
    return new Auth(t.isEmpty() ? null : t, null);
  }

  private void session(Socket s) {
    try (s) {
      s.setTcpNoDelay(true);
      OutputStream out = s.getOutputStream();
      BufferedReader in = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.ISO_8859_1));
      Auth auth = auth();
      if (auth.error() != null) {
        System.err.println("[apksim] adb emu: refused a console client: " + auth.error());
        send(out, "KO: " + auth.error() + ": the console refuses commands until it can be read\r\n");
        s.shutdownOutput();
        s.setSoTimeout(2000);
        byte[] sink = new byte[4096];
        for (int n = 0; n < 16 && s.getInputStream().read(sink) >= 0; n++) {}
        return;
      }
      String token = auth.token();
      boolean authed = token == null;
      if (authed) {
        // adb emu skips two OK lines even when no token file exists; mirror the default engine's two-OK banner.
        send(out, "Android Console: no authentication required\r\nOK\r\n"
            + "Android Console: type 'help' for a list of commands\r\nOK\r\n");
      } else {
        send(out, "Android Console: Authentication required\r\n"
            + "Android Console: type 'auth <auth_token>' to authenticate\r\n"
            + "Android Console: you can find your <auth_token> in \r\n'"
            + tokenFile() + "'\r\nOK\r\n");
      }
      String line;
      int refused = 0;
      while ((line = in.readLine()) != null) {
        if (line.matches("\\s*\\S+\\s+\\S+\\s+HTTP/\\d.*")) return;
        String cmd = line.trim();
        if (cmd.isEmpty()) continue;
        String[] w = cmd.split("\\s+");
        String verb = w[0].toLowerCase(Locale.ROOT);
        if (verb.equals("quit") || verb.equals("exit")) return;
        if (verb.equals("auth")) {
          String given = cmd.substring(w[0].length()).trim();
          if (token == null || constantTimeEquals(given, token)) {
            authed = true;
            send(out, "Android Console: type 'help' for a list of commands\r\nOK\r\n");
          } else {
            send(out, "KO: authentication token does not match ~/" + TOKEN_FILE + "\r\n");
          }
          continue;
        }
        if (!authed && !verb.equals("help") && !verb.equals("h") && !verb.equals("?")) {
          send(out, "KO: unknown command, try 'help'\r\n");
          if (++refused >= 5) return;
          continue;
        }
        if (verb.equals("kill")) {
          kill(out);
          return;
        }
        send(out, answer(verb, w));
      }
    } catch (IOException ignored) {
      // Client disconnected.
    }
  }

  /** The reply to one command other than auth, kill and quit, ending in OK or a KO line. */
  String answer(String verb, String[] w) {
    return switch (verb) {
      case "help", "h", "?" -> "Android console commands:\r\n\r\n"
          + "    help|h|?         print a list of commands\r\n"
          + "    auth             authenticate (with the token in ~/" + TOKEN_FILE + ")\r\n"
          + "    kill             quit this apksim instance\r\n"
          + "    ping             check if the console is alive\r\n"
          + "    avd              name, id, path and status of the virtual device\r\n"
          + "    geo fix          geo fix LONGITUDE LATITUDE: the device's location\r\n"
          + "    finger           finger touch ID (1 is the enrolled finger, any other is not), finger remove\r\n"
          + "    status           apksim: the package, its top activity and the uptime\r\n"
          + "    quit|exit        close this console session\r\n"
          + "\r\nother emulator commands: adb shell apksim CMD (docs/adb.md)\r\nOK\r\n";
      case "ping" -> "I am alive!\r\nOK\r\n";
      case "avd" -> {
        String sub = w.length > 1 ? w[1].toLowerCase(Locale.ROOT) : "";
        String path = avdPath();
        yield switch (sub) {
          case "name", "id" -> avdName() + "\r\nOK\r\n";
          case "path" -> path != null ? path + "\r\nOK\r\n" : "KO: this instance is no AVD (apksim avd install)\r\n";
          case "status" -> "virtual device is running\r\nOK\r\n";
          default -> "KO: avd " + (sub.isEmpty() ? "needs a subcommand: name, id, path, status"
              : "has no '" + sub + "' here: name, id, path, status") + "\r\n";
        };
      }
      case "status" -> status();
      case "geo" -> {
        // geo fix LONGITUDE LATITUDE [ALTITUDE [SATELLITES [VELOCITY]]]: trailing fields are accepted and ignored.
        if (w.length < 4 || w.length > 7 || !w[1].equalsIgnoreCase("fix"))
          yield "KO: usage: geo fix LONGITUDE LATITUDE\r\n";
        if (!w[2].matches(NUMBER) || !w[3].matches(NUMBER))
          yield "KO: usage: geo fix LONGITUDE LATITUDE\r\n";
        yield control("location " + w[3] + " " + w[2]);
      }
      case "finger" -> {
        String sub = w.length > 1 ? w[1].toLowerCase(Locale.ROOT) : "";
        if (sub.equals("remove") && w.length == 2) yield "OK\r\n";
        if (!sub.equals("touch") || w.length != 3 || !w[2].matches("[0-9]{1,9}"))
          yield "KO: usage: finger touch ID | finger remove\r\n";
        // Finger 1 is the enrolled one. Touching the sensor with no prompt showing is not an error.
        String asked = dispatch("biometrics");
        if (asked.startsWith("error:")) yield "KO: " + asked.substring(6).strip().replaceAll("[\r\n]+", " ") + "\r\n";
        if (!asked.contains("prompt showing")) yield "OK\r\n";
        yield control("biometrics " + (Integer.parseInt(w[2]) == 1 ? "match" : "nomatch"));
      }
      default -> "KO: unknown command, try 'help'\r\n";
    };
  }

  private String dispatch(String line) {
    Vm current = vm.get();
    if (current == null) return "error: still starting, retry";
    if (control == null) {
      try { return current.framework.command(line); }
      catch (IOException e) { return "error: " + e.getMessage(); }
    }
    Control.Request req = new Control.Request(line);
    try {
      if (!control.requests.offer(req)) return "error: control queue full";
      return req.answer().get(60, TimeUnit.SECONDS);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      control.requests.remove(req);
      return "error: interrupted";
    } catch (ExecutionException | TimeoutException e) {
      control.requests.remove(req);
      return "error: control request failed";
    } finally {
      req.sent().countDown();
    }
  }

  private String control(String line) {
    String r = dispatch(line);
    if (r.startsWith("error:")) return "KO: " + r.substring(6).strip().replaceAll("[\r\n]+", " ") + "\r\n";
    return (r.equals("ok") ? "" : r + "\r\n") + "OK\r\n";
  }

  private String avdName() {
    String n = System.getProperty("apksim.avdName");
    if (n != null && !n.isBlank()) return n;
    Vm current = vm.get();
    return current != null ? "apksim_" + (current.framework.tv ? "tv" : "phone") : "apksim_phone";
  }

  private static String avdPath() {
    String p = System.getProperty("apksim.avdPath");
    return p != null && !p.isBlank() ? p : null;
  }

  private String status() {
    Vm current = vm.get();
    String pkg = current == null ? "starting" : current.framework.context.pkg;
    String activity = "none";
    if (current != null) {
      String r = dispatch("activity");
      if (!r.startsWith("error:")) activity = r;
    }
    return "state: " + (current == null ? "starting" : "running") + "\r\n"
        + "package: " + pkg + "\r\n"
        + "activity: " + activity + "\r\n"
        + "uptime: " + ((System.nanoTime() - started) / 1_000_000_000L) + " s\r\n"
        + "adb: localhost:" + adbPort + "\r\nOK\r\n";
  }

  private void kill(OutputStream out) throws IOException {
    send(out, "OK: killing emulator, bye bye\r\n");
    dispatch("quit adb emu kill");
  }

  private static boolean constantTimeEquals(String a, String b) {
    return MessageDigest.isEqual(a.getBytes(StandardCharsets.ISO_8859_1), b.getBytes(StandardCharsets.ISO_8859_1));
  }

  private static void send(OutputStream out, String s) throws IOException {
    out.write(s.getBytes(StandardCharsets.UTF_8));
    out.flush();
  }

  /** Announces {@code adbPort} to the local adb server so it lists {@code emulator-(adbPort - 1)}. */
  static boolean announce(int adbPort) {
    int serverPort = 5037;
    try {
      String env = System.getProperty("apksim.adbServerPort", System.getenv("ANDROID_ADB_SERVER_PORT"));
      if (env != null && !env.isBlank()) serverPort = Integer.parseInt(env.trim());
    } catch (NumberFormatException ignored) {}
    String req = "host:emulator:" + adbPort;
    try (Socket s = new Socket(InetAddress.getByName("127.0.0.1"), serverPort)) {
      s.setSoTimeout(2000);
      s.getOutputStream().write((String.format("%04x", req.length()) + req).getBytes(StandardCharsets.US_ASCII));
      s.getOutputStream().flush();
      try { s.getInputStream().read(); } catch (IOException ignored) {}
      return true;
    } catch (IOException e) {
      return false;
    }
  }
}
