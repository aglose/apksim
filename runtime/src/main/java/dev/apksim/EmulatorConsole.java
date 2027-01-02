package dev.apksim;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.NoSuchFileException;
import java.nio.file.Path;

/**
 * The emulator console of `--adb emulator` (issue 879): what `adb emu CMD` talks to. adb's client sends `emu` to no
 * device at all: it takes the console port from an `emulator-N` serial (N, the console; N + 1 is the device's adb port)
 * or from the one emulator `adb devices` lists, connects to localhost:N, sends `auth TOKEN` (from
 * $HOME/.emulator_console_auth_token, when that file has one), the command and `quit`, and prints what follows the second
 * `OK` line. So an instance reached as `localhost:PORT` (`adb connect`) cannot have one: AdbServer listens on N + 1 and
 * announces itself to the adb server (`host:emulator:N+1`, as an emulator does) to be listed as `emulator-N`, and this
 * console listens on N. Commands, worded as the emulator's: `kill` (quits through the usual exit line), `ping`, `avd
 * name|id|path|status` (the AVD of `--avd`, which `apksim avd` sets up for Android Studio's Device Manager), `help`, `quit`/`exit`, `geo fix` (the `location` command), `finger
 * touch|remove` (`biometrics`), and apksim's own `status` (package, top activity, uptime). The emulator's other
 * commands (sms, power, network, sensor, rotate...) answer `KO: unknown command`: use `adb shell apksim CMD`.
 * Both engines serve it ({@link Device}).
 */
public final class EmulatorConsole {
  /** The instance behind the console: each engine runs control commands its own way. */
  public interface Device {
    /** Whether the app is there to be asked. */
    boolean started();

    /** A test run has no Host: it says no activity, and ends when its tests do. */
    boolean testRun();

    String packageName();

    /** A control command's answer. One that failed is thrown, with the reason as the message. */
    String control(String... command) throws IOException, InterruptedException;

    /** Ends the instance as `quit` does. */
    void kill() throws IOException, InterruptedException;
  }

  private static final String NUMBER = "[+-]?[0-9]{1,3}(\\.[0-9]*)?";
  private static final String TOKEN_FILE = ".emulator_console_auth_token";
  /** When the console started, at launch. */
  private final long started = System.nanoTime();
  private final Device device;
  private final int adbPort;

  private EmulatorConsole(Device device, int adbPort) {
    this.device = device;
    this.adbPort = adbPort;
  }

  /**
   * The first free pair in adb's emulator range on loopback, {@code kept} before the others when it is one: the console's
   * port N (even, 5554-5584) and adb's, N + 1.
   */
  public static ServerSocket[] ports(int kept) throws IOException {
    InetAddress lo = InetAddress.getLoopbackAddress();
    for (int i = 0; i <= 16; i++) {
      int n = i == 0 ? kept : 5552 + 2 * i;
      if (n < 5554 || n > 5584) continue;
      ServerSocket console = null;
      try {
        console = new ServerSocket(n, 8, lo);
        return new ServerSocket[] {console, new ServerSocket(n + 1, 8, lo)};
      } catch (IOException e) {
        if (console != null) console.close();
      }
    }
    throw new IOException("--adb emulator: no free port pair in 5554-5585 (each emulator and instance takes two)");
  }

  /** Says where the device is, {@code told} when the adb server lists it already. */
  public static void log(int adbPort, boolean told) {
    int n = adbPort - 1;
    System.err.println("[apksim] adb device on localhost:" + adbPort + " (emulator-" + n + ": adb -s emulator-" + n
        + " shell|emu ...; console on localhost:" + n
        + (told ? "" : "; no adb server running: one started later lists it by itself") + ")");
  }

  /** Serves the console on {@code server} until it is closed: one thread per client. */
  public static void serve(ServerSocket server, Device device, int adbPort) {
    EmulatorConsole console = new EmulatorConsole(device, adbPort);
    Thread t = new Thread(() -> {
      while (!server.isClosed()) {
        try {
          Socket s = server.accept();
          Thread c = new Thread(() -> console.session(s), "apksim-adb-console-client");
          c.setDaemon(true);
          c.start();
        } catch (IOException e) {
          // Keep accepting.
        }
      }
    }, "apksim-adb-console");
    t.setDaemon(true);
    t.start();
  }

  /**
   * The token file: $HOME's, as adb's client and the emulator read it (the launcher passes it, since Java's user.home
   * comes from the passwd entry and a warm launch has its standby's environment).
   */
  static Path tokenFile() {
    String f = System.getProperty("apksim.consoleTokenFile");
    return f != null && !f.isBlank() ? Path.of(f) : Path.of(System.getProperty("user.home"), TOKEN_FILE);
  }

  /**
   * What the token file asks for, read at each connection as adb's client reads it at each command: {@code token} null
   * when the file is missing or empty (the emulator asks for no authentication when it is empty, and creates it with a
   * random token when it is missing; apksim does not write in the home folder, so without one the console is as open as
   * the adb port itself). Any other failure (unreadable, a directory, a token over several lines) is {@code error}, and
   * the console refuses every client, as the emulator's does when it cannot read the file: it fails closed.
   */
  record Auth(String token, String error) {}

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
    // Bytes as they are (Latin-1 maps each to one char), compared with the line the client sends, read the same way.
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
        // Closing with the client's commands unread would reset the connection and could lose the KO: read them first.
        s.shutdownOutput();
        s.setSoTimeout(2000);
        byte[] sink = new byte[4096];
        for (int n = 0; n < 16 && s.getInputStream().read(sink) >= 0; n++) {}
        return;
      }
      String token = auth.token();
      boolean authed = token == null;
      if (authed) {
        // The emulator sends one OK here, but adb's client (`adb emu`) skips two (the banner's and its auth's) even when
        // it sent no auth, having found no token file: the second OK stands for that auth so the command's reply shows.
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
        // A page in the user's browser can send a request here (a cross-site POST whose body is `kill`): an HTTP
        // request line ends the session before its headers or body are read, as the control channel refuses one.
        if (line.matches("\\s*\\S+\\s+\\S+\\s+HTTP/\\d.*")) return;
        String cmd = line.trim();
        if (cmd.isEmpty()) continue;
        String[] w = cmd.split("\\s+");
        String verb = w[0].toLowerCase(java.util.Locale.ROOT);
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
          if (++refused >= 5) return;  // not a console client
          continue;
        }
        if (verb.equals("kill")) {
          kill(out);
          return;
        }
        send(out, answer(verb, w));
      }
    } catch (IOException e) {
      // The client went away.
    }
  }

  /** The reply to one command other than auth, kill and quit, ending in OK or a KO line. */
  private String answer(String verb, String[] w) {
    switch (verb) {
      case "help", "h", "?" -> {
        return "Android console commands:\r\n\r\n"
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
      }
      case "ping" -> {
        return "I am alive!\r\nOK\r\n";
      }
      case "avd" -> {
        String sub = w.length > 1 ? w[1].toLowerCase(java.util.Locale.ROOT) : "";
        String path = avdPath();
        return switch (sub) {
          case "name", "id" -> avdName() + "\r\nOK\r\n";
          // Android Studio's Device Manager claims a running emulator by this path, compared with its AVD's data folder
          // as a Path: it is given back exactly as `apksim avd` wrote it into NAME.ini.
          case "path" -> path != null ? path + "\r\nOK\r\n" : "KO: this instance is no AVD (apksim avd install)\r\n";
          case "status" -> "virtual device is running\r\nOK\r\n";
          default -> "KO: avd " + (sub.isEmpty() ? "needs a subcommand: name, id, path, status" : "has no '" + sub + "' here: name, id, path, status") + "\r\n";
        };
      }
      case "status" -> {
        return status();
      }
      case "geo" -> {
        // geo fix LONGITUDE LATITUDE [ALTITUDE [SATELLITES [VELOCITY]]]: what follows the two is not simulated.
        if (w.length < 4 || w.length > 7 || !w[1].equalsIgnoreCase("fix")) return "KO: usage: geo fix LONGITUDE LATITUDE\r\n";
        // Numbers only: `location` has words of its own (none, run, a file's name).
        if (!w[2].matches(NUMBER) || !w[3].matches(NUMBER)) return "KO: usage: geo fix LONGITUDE LATITUDE\r\n";
        return control("location", w[3], w[2]);
      }
      case "finger" -> {
        String sub = w.length > 1 ? w[1].toLowerCase(java.util.Locale.ROOT) : "";
        if (sub.equals("remove") && w.length == 2) return "OK\r\n";
        if (!sub.equals("touch") || w.length != 3 || !w[2].matches("[0-9]{1,9}")) return "KO: usage: finger touch ID | finger remove\r\n";
        // Finger 1 is the enrolled one. Touching the sensor with nothing asking for it is no error on an emulator either.
        String asked = control("biometrics");
        if (!asked.startsWith("KO") && !asked.contains("prompt showing")) return "OK\r\n";
        return control("biometrics", Integer.parseInt(w[2]) == 1 ? "match" : "nomatch");
      }
      default -> {
        return "KO: unknown command, try 'help'\r\n";
      }
    }
  }

  /** A control command's answer as the console's: OK, what it said when that is more, or KO and the reason. */
  private String control(String... command) {
    if (!device.started()) return "KO: still starting, retry\r\n";
    try {
      String r = device.control(command);
      return (r.equals("ok") ? "" : r + "\r\n") + "OK\r\n";
    } catch (IOException e) {
      return "KO: " + String.valueOf(e.getMessage()).replaceAll("[\r\n]+", " ") + "\r\n";
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      return "KO: interrupted\r\n";
    }
  }

  /** The AVD's name: `--avd NAME` (`apksim avd`), else apksim_phone. */
  static String avdName() {
    String n = System.getProperty("apksim.avdName");
    return n != null && !n.isBlank() ? n : "apksim_phone";
  }

  /** The AVD's folder as its NAME.ini names it (`--avd-path`), or null for an instance that is no AVD. */
  static String avdPath() {
    String p = System.getProperty("apksim.avdPath");
    return p != null && !p.isBlank() ? p : null;
  }

  /** apksim's own `status`: the app's package, its top activity (`none` before the first), and seconds since launch. */
  private String status() {
    StringBuilder b = new StringBuilder();
    String pkg = "starting";
    String activity = "none";
    boolean running = device.started();
    if (running) {
      try {
        pkg = device.packageName();
        activity = device.testRun() ? "(test run)" : device.control("activity");
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      } catch (IOException | RuntimeException e) {
        activity = "unknown (" + e + ")";
      }
    }
    b.append("state: ").append(running ? "running" : "starting").append("\r\n");
    b.append("package: ").append(pkg).append("\r\n");
    b.append("activity: ").append(activity).append("\r\n");
    b.append("uptime: ").append((System.nanoTime() - started) / 1_000_000_000L).append(" s\r\n");
    b.append("adb: localhost:").append(adbPort).append("\r\nOK\r\n");
    return b.toString();
  }

  /** `kill`: the emulator's reply, then the instance quits as `quit` does (its `[apksim] exit 0: adb emu kill` line). */
  private void kill(OutputStream out) throws IOException {
    if (device.testRun()) {
      send(out, "KO: a test run ends when its tests do (apksim --instrument)\r\n");
      return;
    }
    send(out, "OK: killing emulator, bye bye\r\n");
    try {
      device.kill();
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    }
  }

  private static boolean constantTimeEquals(String a, String b) {
    return java.security.MessageDigest.isEqual(a.getBytes(StandardCharsets.ISO_8859_1), b.getBytes(StandardCharsets.ISO_8859_1));
  }

  private static void send(OutputStream out, String s) throws IOException {
    out.write(s.getBytes(StandardCharsets.UTF_8));
    out.flush();
  }

  /**
   * Tells the local adb server (localhost:5037, or the launcher's $ANDROID_ADB_SERVER_PORT) that an emulator's adb port is up, as the
   * emulator does at its start: the server connects to it and lists it as `emulator-(adbPort - 1)`. Without a server
   * nothing happens; one started later finds it by itself when the ports are in its range (5555-5585).
   */
  public static boolean announce(int adbPort) {
    int serverPort = 5037;
    try {
      // The launcher always passes its port (5037 when ANDROID_ADB_SERVER_PORT is unset): a warm launch has the
      // environment its standby booted with, which may name another. The environment only for a JVM started otherwise.
      String env = System.getProperty("apksim.adbServerPort", System.getenv("ANDROID_ADB_SERVER_PORT"));
      if (env != null && !env.isBlank()) serverPort = Integer.parseInt(env.trim());
    } catch (NumberFormatException e) {
      // adb's default
    }
    String req = "host:emulator:" + adbPort;
    try (Socket s = new Socket(InetAddress.getLoopbackAddress(), serverPort)) {
      s.setSoTimeout(2000);
      s.getOutputStream().write((String.format("%04x", req.length()) + req).getBytes(StandardCharsets.US_ASCII));
      s.getOutputStream().flush();
      // The server answers nothing to this request; it closes the connection once it has read it.
      try {
        s.getInputStream().read();
      } catch (IOException e) {
        // a timeout is fine
      }
      return true;
    } catch (IOException e) {
      return false;
    }
  }
}
