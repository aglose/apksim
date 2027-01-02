package dev.apksim.art;

import dev.apksim.WriteLease;
import java.io.*;
import java.net.*;
import java.nio.file.*;
import java.security.MessageDigest;
import java.util.concurrent.*;
import static java.nio.charset.StandardCharsets.UTF_8;

/** Loopback transport. The guest main thread serializes commands from all connected drivers. */
final class Control implements AutoCloseable {
  private final WriteLease leases = new WriteLease();

  /** Only socket commands carry a client. Each connection waits for one answer before its next request. */
  record Request(String line, CompletableFuture<String> answer, CountDownLatch sent, boolean window, WriteLease.Client client) {
    Request(String line) { this(line, false); }
    Request(String line, boolean window) { this(line, new CompletableFuture<>(), new CountDownLatch(1), window, null); }
    Request(String line, WriteLease.Client client) { this(line, new CompletableFuture<>(), new CountDownLatch(1), false, client); }
  }
  // A short Object.wait uses the finer timer on older Windows JDKs. Wake it for input
  // and guest messages. Never hold this monitor across a put into a full queue.
  private static final class WindowsQueue extends ArrayBlockingQueue<Request> {
    WindowsQueue() { super(64); }
    private synchronized void wake() { notifyAll(); }
    @Override public void put(Request r) throws InterruptedException { super.put(r); wake(); }
    @Override public boolean offer(Request r) {
      if (!super.offer(r)) return false;
      wake();
      return true;
    }
  }
  final BlockingQueue<Request> requests = Pacing.COARSE_TIMER ? new WindowsQueue() : new ArrayBlockingQueue<>(64);
  // A restart keeps the socket. End waits already removed from the queue, including settle
  // and late accessibility trees, so a driver can send its next command to the new guest.
  private final java.util.Set<Request> pending = ConcurrentHashMap.newKeySet();

  private Request take(long until) throws InterruptedException {
    for (;;) {
      long left = until - System.nanoTime();
      long sleep = Pacing.windowsSleepMillis(left);
      Request request = requests.poll(sleep > 0 ? 0 : Pacing.step(left), TimeUnit.NANOSECONDS);
      if (request != null || left <= 0) return request;
      if (sleep > 0) synchronized (requests) {
        if (requests.isEmpty()) requests.wait(sleep);
      }
    }
  }

  Request poll(long nanos) throws InterruptedException {
    Request request = take(System.nanoTime() + nanos);
    if (request == null || request.line == null) return null; // a wake from either generation
    pending.add(request);
    request.answer.whenComplete((answer, failure) -> pending.remove(request));
    return request;
  }

  /** The running app's: an app that starts again brings another. */
  volatile GuestInspector inspector;
  volatile Microphone microphone;  // null without --mic
  volatile Vm cameras;  // null without --camera
  private volatile Camera camera;  // once a program asked for it
  volatile Vm radio;  // null before the app is there
  final ScreenStream stream = new ScreenStream(this);

  private void hangUp() {
    Vm vm = radio;
    radio = null;
    if (vm == null) return;
    Bluetooth.le(vm).hangUp();
    Bluetooth.classic(vm).devices.sockets.hangUp();
  }

  void restarted() { restarted(null); }

  void restarted(Request keep) {
    stream.cancelInput(); // the connection stays, a press on the old app's screen does not
    if (microphone != null) microphone.close();
    Vm old = cameras;  // whether or not a program had asked: one that comes before the new app is up would get the old one's
    if (old != null) Camera.of(old).close();
    hangUp();
    for (Request request : pending) {
      if (request == keep) continue;
      String prefix = request.line.startsWith("checked ") ? "failed " : "";
      request.answer.complete(prefix + "error: app restarted");
    }
  }

  private final Semaphore slots = new Semaphore(16);
  private final ServerSocket server;
  private final byte[] token;

  Control(int port, Path tokenFile) throws IOException {
    String secret = tokenFile == null ? null : Files.readString(tokenFile).strip();
    if (secret != null && (secret.length() < 16 || secret.matches("(?s).*\\s.*")))
      throw new IllegalArgumentException("control token must have at least 16 characters and no spaces");
    token = secret == null ? null : secret.getBytes(UTF_8);
    server = port < 0 ? null : new ServerSocket(port, 16, InetAddress.getByName("127.0.0.1"));
  }

  void listen(Path apk, String device) throws IOException {
    if (server == null) return;
    String state = System.getProperty("apksim.state");
    int port = server.getLocalPort();
    if (state != null) {
      Path tmp = Files.createDirectories(Path.of(state, "tmp"));
      if (!Files.isDirectory(tmp, LinkOption.NOFOLLOW_LINKS)) throw new IOException("invalid control directory " + tmp);
      Path dir = tmp.resolve(Long.toString(ProcessHandle.current().pid()));
      try {
        Files.createDirectory(dir);
      } catch (FileAlreadyExistsException stale) {
        // A killed launch can leave discovery files behind when this PID is reused.
        // Leave unrelated scratch data alone and never follow a stale link.
        if (!Files.isDirectory(dir, LinkOption.NOFOLLOW_LINKS)) throw stale;
        Files.deleteIfExists(dir.resolve("control.port"));
        Files.deleteIfExists(dir.resolve("launch.info"));
      }
      dir.toFile().deleteOnExit();
      String owner = System.getProperty("apksim.owner", System.getenv().getOrDefault("APKSIM_OWNER", "Local"));
      String info = "apk=" + Standby.original(apk).toString().replaceAll("\\p{Cntrl}", " ")
          + "\ndevice=" + device + "\nowner=" + owner.replaceAll("\\p{Cntrl}", " ") + "\nengine=art\n";
      Files.writeString(dir.resolve("launch.info"), info, StandardOpenOption.CREATE_NEW).toFile().deleteOnExit();
      Files.writeString(dir.resolve("control.port"), Integer.toString(port), StandardOpenOption.CREATE_NEW).toFile().deleteOnExit();
    }
    daemon(() -> {
      try {
        while (!server.isClosed()) {
          Socket s = server.accept();
          if (slots.tryAcquire()) daemon(() -> serve(s));
          else s.close();
        }
      } catch (IOException e) {
        if (!server.isClosed()) System.err.println("[apksim] control: " + e);
      }
    });
    System.err.println("[apksim] control port " + port);
  }

  private static void daemon(Runnable task) {
    Thread t = new Thread(task, "apksim-art-control");
    t.setDaemon(true);
    t.start();
  }

  /** The longest line: a set of rules with bodies (`inspect rule set`) is megabytes, a client yet to show its token sends little. */
  private static final int LINE_MAX = 32 << 20, SHORT_LINE_MAX = 65536;

  // micwatch keeps its original line limit even after the client has authenticated.
  static String read(Reader in) throws IOException {
    return read(in, SHORT_LINE_MAX);
  }

  private static String read(Reader in, int max) throws IOException {
    StringBuilder b = new StringBuilder();
    for (int c; (c = in.read()) != -1;) {
      if (c == '\n') return b.toString();
      if (c != '\r') b.append((char) c);
      if (b.length() > max) break;
    }
    return null;
  }

  /** On the guest thread, before stream input, logging or recording. Only human handoffs queue a claim. */
  boolean handled(Request r, Framework app) {
    if (r.client == null) return false;
    boolean checked = r.line.startsWith("checked ");
    if (leases.stale(r.client)) {
      r.answer.complete((checked ? "failed " : "") + "error: dropped by an input handoff");
      return true;
    }
    String line = checked ? r.line.substring(8) : r.line;
    if (!line.startsWith("claim ")) return false;
    leases.handoff(r.client, line.equals("claim human"));
    stream.cancelInput();
    app.commands.cancelInput();
    r.answer.complete(checked ? "ok ok" : "ok");
    return true;
  }

  private void serve(Socket s) {
    WriteLease.Client client = new WriteLease.Client();
    try (s; var in = new BufferedReader(new InputStreamReader(s.getInputStream(), UTF_8));
         var out = new PrintWriter(s.getOutputStream(), true, UTF_8)) {
      boolean first = true;
      for (String line; (line = read(in, first && token != null ? SHORT_LINE_MAX : LINE_MAX)) != null;) {
        if (first) {
          first = false;
          if (line.matches("\\s*\\S+\\s+\\S+\\s+HTTP/\\d.*")) return;
          boolean auth = line.startsWith("auth ");
          if (token != null && (!auth || !MessageDigest.isEqual(token, line.substring(5).getBytes(UTF_8)))) {
            out.println("error: this control channel wants auth TOKEN first");
            return;
          }
          if (auth) { out.println("ok"); continue; }
        }
        if (line.equals("audiowatch") || line.startsWith("audiowatch ")) { // the app's sound: PCM, or Opus where it is asked for
          dev.apksim.video.AudioTap.serve(line.split("\\s+"), in, out);
          return;
        }
        if (line.equals("surfacewatch") || line.startsWith("surfacewatch ")) {
          if (dev.apksim.SharedSurface.serve(line.strip().split("\\s+"), s, in, out, stream::redraw)) return;
          continue;
        }
        if (line.equals("stream") || line.startsWith("stream ")) {
          s.setTcpNoDelay(true);
          dev.apksim.FrameStream.serve(line.strip().split("\\s+"), s.getInputStream(), s.getOutputStream(), out);
          return;
        }
        if (line.equals("netwatch") && inspector != null) { // the network inspector's events
          inspector.watch(s, in, out);
          return;
        }
        if (line.equals("hostwatch")) { // hears of the web links the app opens outside itself
          dev.apksim.HostLinks.serve(in, out);
          return;
        }
        if (line.startsWith("vsync ")) { // a tab's display pace: frames keep to this engine's own
          out.println("ok");
          continue;
        }
        if (line.equals("rfcommwatch")) {
          Vm vm = radio;
          if (vm == null) {
            out.println("error: the app has not started yet");
            continue;
          }
          Bluetooth.classic(vm).devices.sockets.serve(s, in, out);
          return;
        }
        boolean checked = line.startsWith("checked ");
        String[] args = (checked ? line.substring(8) : line).strip().split("\\s+", 4);
        String decision = leases.admit(client, args);
        if (decision != null) {
          out.println((checked ? (decision.startsWith("error:") ? "failed " : "ok ") : "") + decision);
          continue;
        }
        if (args[0].equals("claim")) line = (checked ? "checked " : "") + "claim " + args[1];
        if (line.equals("micwatch")) {
          Microphone mic = microphone;
          if (mic == null) {
            out.println("error: no microphone (launch with --mic synthetic, live or FILE.wav)");
            continue;
          }
          mic.serve(s, in, out);
          return;
        }
        if (line.equals("camerawatch")) {
          Vm vm = cameras;
          if (vm == null) {
            out.println("error: no camera (launch with --camera fake)");
            continue;
          }
          (camera = Camera.of(vm)).serve(s, in, out);
          return;
        }
        if (line.equals("blewatch")) {
          Vm vm = radio;
          if (vm == null) {
            out.println("error: the app has not started yet");
            continue;
          }
          Bluetooth.le(vm).serve(s, in, out);
          return;
        }
        Request r = new Request(line, client);
        requests.put(r);
        try {
          out.println(r.answer.get().replace('\n', ' ').replace('\r', ' '));
          if (out.checkError()) return;
        } finally {
          r.sent.countDown();
        }
      }
    } catch (IOException | InterruptedException | ExecutionException ignored) {
      // Client disconnected.
    } finally {
      // A tab owns input only for the lifetime of its socket. Use the normal queue even when full.
      if (leases.holding(client)) {
        try { requests.put(new Request("claim release", client)); }
        catch (InterruptedException e) { Thread.currentThread().interrupt(); }
      }
      slots.release();
    }
  }

  @Override public void close() throws IOException {
    if (server != null) server.close();
    if (microphone != null) microphone.close();
    if (camera != null) camera.close();
    hangUp();
  }
}
