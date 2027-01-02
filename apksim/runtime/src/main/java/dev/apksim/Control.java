package dev.apksim;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.PrintWriter;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.CountDownLatch;

/**
 * Line-based control channel so tools and agents can drive an instance: `--control PORT`, then
 * commands such as `tap 100 200`, `swipe x1 y1 x2 y2`, `back`, `shot /path.png`, `tree`, `quit`.
 * Bound to loopback only.
 */
final class Control {
  /** A command waiting to run on the Android main thread. */
  static class Pending {
    final String[] args;
    // A socket thread waits until this command finishes before it admits another on this client.
    WriteLease.Client client;
    /**
     * For a `touch down` or `touch cancel` of UiAutomation's (ShadowSimUiAutomation): the gesture it begins, or the only one
     * it may cancel, as another touch may have taken its place by then. 0 for any. Of this process's Host alone.
     */
    long gesture;
    private final CountDownLatch done = new CountDownLatch(1);
    private String result = "ok";
    private boolean failed;
    /** Whom to tell, for one that no client waits for. */
    private final AwayCommands.Answer then;

    Pending(String[] args) {
      this(args, null);
    }

    Pending(String[] args, AwayCommands.Answer then) {
      this.args = args;
      this.then = then;
    }

    void finish(String r) {
      if (then != null) then.is(r, failed);
      result = r;
      done.countDown();
    }

    /** For a command that did not do what it was asked: `checked COMMAND` answers `failed`. */
    void fail(String r) {
      failed = true;
      finish(r);
    }

    String await() throws InterruptedException {
      done.await();
      return result;
    }

    /** After {@link #await}: whether {@link #fail} ended it. {@link Answers#isFailed} knows that on the command's thread only. */
    boolean failed() {
      return failed;
    }
  }

  static final ConcurrentLinkedQueue<Pending> QUEUE = new ConcurrentLinkedQueue<>();

  /** Queues a command for Host's loop and wakes the loop if it sleeps (Host.idleWait). */
  static void submit(Pending p) {
    QUEUE.add(p);
    Host.wake();
  }

  static final WriteLease leases = new WriteLease();

  private Control() {}

  private static void serve(Socket socket) {
    WriteLease.Client client = new WriteLease.Client();
    try (Socket s = socket;
        BufferedReader in = new BufferedReader(new InputStreamReader(s.getInputStream()));
        PrintWriter out = new PrintWriter(s.getOutputStream(), true)) {
      s.setTcpNoDelay(true);  // replies are small and a tool may wait on each one
      String line;
      boolean first = true;
      while ((line = in.readLine()) != null) {
        if (first) {
          first = false;
          int gate = admit(line, token);
          if (gate == REFUSED) {
            // No answer for a browser's request (a page could not read it anyway); a word for a tool that forgot.
            if (!looksLikeHttp(line)) out.println("error: this control channel wants `auth TOKEN` first (--control-token-file)");
            return;
          }
          if (gate == AUTHENTICATED) {
            out.println("ok");
            continue;
          }
        }
        String[] args = line.trim().split("\\s+");
        // checked COMMAND: the answer after a word that says how it went, `ok ANSWER` or `failed ANSWER` (Answers).
        boolean checked = args[0].equals("checked");
        if (checked) {
          args = java.util.Arrays.copyOfRange(args, 1, args.length);
          if (args.length == 0 || args[0].equals("checked") || args[0].equals("stream") || args[0].endsWith("watch") && !args[0].equals("watch")) {
            out.println("failed error: usage: checked COMMAND, one that answers with a line");
            continue;
          }
        }
        if (args[0].equals("stream")) {
          StreamEngine.install();
          FrameStream.serve(args, s.getInputStream(), s.getOutputStream(), out);
          return;
        }
        if (args[0].equals("surfacewatch")) {
          // surfacewatch NAME: this connection becomes a feed of the screen as shared IOSurfaces, their Mach rights sent
          // to the host's service NAME (SharedSurface; Mac only).
          if (!SharedSurface.serve(args, s, in, out, () -> submit(new Pending(new String[] {"redraw"})))) continue;  // refused: still a control connection
          return;
        }
        if (args[0].equals("framewatch")) {
          // framewatch FILE: this connection becomes a feed of the screen as raw pixels in files that the host maps
          // (SharedFrames, docs/shared-frames.md).
          if (args.length < 2) {
            out.println("error: usage: framewatch FILE (each display size's frames go into FILE.1, FILE.2, ...)");
            continue;
          }
          SharedFrames.serve(Storage.absolute(line.trim().substring("framewatch".length()).trim()), s, in, out);
          return;
        }
        if (args[0].equals("netwatch")) {
          // netwatch: this connection becomes the network inspector's event stream (dev.apksim.net.Inspector).
          out.println(dev.apksim.net.Net.inspecting() ? "ok netwatch" : "error: the network inspector is off (--network-inspect)");
          if (dev.apksim.net.Net.inspecting()) dev.apksim.net.Net.watch(s, out);
          return;
        }
        if (args[0].equals("audiowatch")) {
          // audiowatch [opus]: this connection becomes the app's audio as PCM chunks, `u ...` lines, or Opus packets,
          // `o ...` lines, where asked for and an encoder works (dev.apksim.video.AudioTap).
          dev.apksim.video.AudioTap.serve(args, in, out);
          return;
        }
        if (args[0].equals("rfcommwatch")) {
          // rfcommwatch: this connection is told what the app does on its serial Bluetooth sockets (RfcommSockets).
          ClassicBluetooth.DEVICES.sockets.serve(socket, in, out);
          return;
        }
        if (args[0].equals("relaywatch")) {
          // relaywatch: this connection becomes the tab relay's link, `y ID {json}` lines both ways (dev.apksim.net.TabRelay).
          dev.apksim.net.TabRelay.serve(in, out);
          return;
        }
        if (args[0].equals("fwdwatch")) {
          // fwdwatch: this connection is the link by which the beam agent sends forward rules' requests (dev.apksim.net.ForwardLink).
          dev.apksim.net.ForwardLink.serve(in, out);
          return;
        }
        if (args[0].equals("logwatch")) {
          // logwatch: this connection becomes the app's log, a line each (LogWatch).
          LogWatch.serve(in, out);
          return;
        }
        if (args[0].equals("hostwatch")) {
          // hostwatch: this connection hears of the web links the app opens outside itself, `o URL [REDIRECT]` (HostLinks).
          HostLinks.serve(in, out);
          return;
        }
        if (args[0].equals("system") && args.length == 5 && args[1].equals("bound") && waited(args[2])
            || args[0].equals("system") && args.length == 3 && args[1].equals("unbound") && waited(args[2])) {
          // Another app's content provider, which a thread here waits for (RemoteServices.acquire): answered here, not
          // through Host's loop, since the thread waiting may be the main thread.
          String reply;
          try {
            reply = args[1].equals("bound") ? RemoteServices.bound(Integer.parseInt(args[2]), args[3], Integer.parseInt(args[4]))
                : RemoteServices.ended(Integer.parseInt(args[2]));
          } catch (Exception e) {
            reply = Answers.failed("error: " + e);
          }
          out.println(answer(reply, Answers.isFailed(reply), checked));
          continue;
        }
        // The streams above and replies to provider requests already in flight are instance plumbing.
        // Keep those links up even if a control client claims writes. Gate everything else, including tabshell.
        String decision = leases.admit(client, args);
        if (decision != null) {
          out.println(answer(decision, Answers.isFailed(decision), checked));
          continue;
        }
        if (args[0].equals("micwatch")) {
          // micwatch: this connection is told when the app records and feeds its microphone, `pcm RATE BASE64` (MicFeed).
          if (!Microphone.serve(in, out)) continue;  // refused: still a control connection
          return;
        }
        if (args[0].equals("camerawatch")) {
          // camerawatch: this connection is told which cameras the app opens and sends what they see, `frame BASE64` (CameraFeed).
          if (!Cameras.serve(in, out)) continue;  // refused: still a control connection
          return;
        }
        if (args[0].equals("blewatch")) {
          // blewatch: this connection hears what the app does with the BLE peripherals and can answer for its own (BleFeed).
          // `ble` first, through Host's loop: it answers once the app is up and its deferred Bluetooth is there.
          Pending ready = new Pending(new String[] {"ble"});
          ready.client = client;
          submit(ready);
          String reply = ready.await();
          if (!ready.failed) {
            dev.apksim.ble.Ble.serve(in::readLine, out);
            return;
          }
          out.println(answer(reply, true, checked));
          continue;
        }
        if (args[0].equals("tabshell")) {
          // tabshell: an adb shell line from a browser tab (TabShell), run here: its commands wait for Host's loop.
          String reply = TabShell.run(args);
          out.println(answer(reply, Answers.isFailed(reply), checked));
          continue;
        }
        if (args.length > 1 && args[0].equals("network") && (args[1].equals("rule") || args[1].equals("detail") || args[1].equals("exchanges")) && dev.apksim.net.Net.inspecting()) {
          // The inspector's rules and details answer here, not through Host's loop (issue 445): the rules a page sends the
          // moment its session opens are applied as they arrive, before the app's first activity starts and its first
          // requests, in order, rather than a few ms apart once the loop is running. The inspector's state is thread-safe. Not logged as a
          // `control` line and not offered to FlightRecorder (it reads SystemClock, which must not initialize outside the sandbox).
          String reply;
          try {
            reply = dev.apksim.net.Net.command(args);
          } catch (RuntimeException e) {
            reply = Answers.failed("error: " + e);  // as Host's loop answers a command that throws; the connection stays
          }
          out.println(answer(reply, Answers.isFailed(reply), checked));
          continue;
        }
        if (args[0].equals("ui")) {
          // The UI hierarchy (Inspect): its revision, an unchanged tree and a hit test on a tree already captured are
          // answered here without the main thread, and a new tree is captured after the loop's next frame, not on arrival.
          // Not logged as a `control` line: a client following the screen asks ten times a second.
          String reply = Inspect.fromControl(args);
          if (reply != null) {
            out.println(answer(reply, Answers.isFailed(reply), checked));
            continue;
          }
        }
        Pending p = new Pending(args);
        p.client = client;
        submit(p);
        String reply = p.await();
        out.println(answer(reply, p.failed, checked));
      }
    } catch (IOException | InterruptedException | RuntimeException e) {
      // The client went away (or sent a bad stream request).
    } finally {
      // Human possession belongs to this connection, unlike an automation lease resumed with an ID.
      if (leases.holding(client)) {
        Pending release = new Pending(new String[] {"claim", "release"});
        release.client = client;
        submit(release);
      }
    }
  }

  private static String answer(String reply, boolean failed, boolean checked) {
    String line = oneLine(reply);
    return checked ? (failed ? "failed " : "ok ") + line : line;
  }

  private static boolean waited(String id) {
    try {
      return RemoteServices.waited(Integer.parseInt(id));
    } catch (NumberFormatException e) {
      return false;
    }
  }

  /**
   * A reply as one line: its line breaks become "; ", as viewtree joins its lines. Every client reads one line per
   * command, so a second line (an exception message, the app's clipboard) was read as the next command's answer.
   */
  static String oneLine(String reply) {
    if (reply == null) return "null";
    if (reply.indexOf('\n') < 0 && reply.indexOf('\r') < 0) return reply;  // nearly every reply: no copy
    return LINE_BREAK.matcher(reply.strip()).replaceAll("; ");
  }

  private static final java.util.regex.Pattern LINE_BREAK = java.util.regex.Pattern.compile("\\s*[\\r\\n]+\\s*");

  /** The token every connection must present first (`--control-token-file`), or null: any local client may connect. */
  private static volatile String token;

  static final int REFUSED = 0, AUTHENTICATED = 1, COMMAND = 2;

  private static final java.util.regex.Pattern HTTP_REQUEST =
      java.util.regex.Pattern.compile("^\\s*\\S+\\s+\\S+\\s+HTTP/\\d.*");  // any method: no command ends in HTTP/<digit>

  /** Whether a connection's first line is an HTTP request line: a browser, sent here by a web page. */
  static boolean looksLikeHttp(String line) {
    return HTTP_REQUEST.matcher(line).matches();
  }

  /**
   * What a connection's first line means. An HTTP request line is always refused: a page in the user's browser can
   * POST to a loopback port, and the lines of its body would otherwise run as commands (its request line and headers
   * being answered "unknown command"). With a token, the first line must be `auth TOKEN`; without one, `auth ...` is
   * answered ok, so a client may always send it, and anything else is the first command.
   */
  static int admit(String firstLine, String token) {
    if (looksLikeHttp(firstLine)) return REFUSED;
    String line = firstLine.trim();
    boolean auth = line.startsWith("auth ") || line.equals("auth");
    if (token == null) return auth ? AUTHENTICATED : COMMAND;
    if (!auth) return REFUSED;
    byte[] given = line.substring(4).trim().getBytes(java.nio.charset.StandardCharsets.UTF_8);
    return java.security.MessageDigest.isEqual(given, token.getBytes(java.nio.charset.StandardCharsets.UTF_8)) ? AUTHENTICATED : REFUSED;
  }

  /** Reads the token from the file `--control-token-file` names. The channel does not open without it. */
  static String readToken(String file) throws IOException {
    String t = java.nio.file.Files.readString(Storage.absolute(file)).strip();
    if (t.length() < 16 || t.chars().anyMatch(Character::isWhitespace)) {
      throw new IOException("the control token in " + file + " must be at least 16 characters with no spaces");
    }
    return t;
  }

  private static volatile int listening;

  /** The port the channel listens on, or 0 without one. */
  static int port() {
    return listening;
  }

  static void start(int port) throws IOException {
    start(port, System.getProperty("apksim.controlTokenFile"));
  }

  static void start(int port, String tokenFile) throws IOException {
    if (tokenFile != null) token = readToken(tokenFile);
    // Loopback only, unless told otherwise: inside a container the host reaches it through a published port.
    String bind = System.getProperty("apksim.controlBind");
    ServerSocket server = LoopbackPorts.listen(port, bind == null ? InetAddress.getLoopbackAddress() : InetAddress.getByName(bind));
    // Port 0 ("--control auto") takes any free port. Either way it is written into this instance's scratch dir,
    // where scripts/ctl.py finds running instances.
    java.nio.file.Files.writeString(java.nio.file.Path.of(System.getProperty("java.io.tmpdir"), "control.port"),
        String.valueOf(server.getLocalPort()));
    if (port == 0) System.err.println("[apksim] control port " + server.getLocalPort());
    listening = server.getLocalPort();
    Thread t = new Thread(() -> {
      // Each connection on its own thread: a tool can watch (`stream`) while another drives the instance.
      while (true) {
        Socket s;
        try {
          s = server.accept();
        } catch (IOException e) {
          continue;
        }
        Thread c = new Thread(() -> serve(s), "apksim-control-" + s.getPort());
        c.setDaemon(true);
        c.start();
      }
    }, "apksim-control");
    t.setDaemon(true);
    t.start();
  }
}
