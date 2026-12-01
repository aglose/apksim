package dev.apksim.net;

import java.io.BufferedInputStream;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.SocketTimeoutException;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.Principal;
import java.security.PrivateKey;
import java.security.cert.X509Certificate;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;
import javax.net.ssl.KeyManager;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.X509ExtendedKeyManager;

/**
 * The network inspector's proxy for a session on a real device (issue 707, docs/beam.md "The inspector on a device").
 * The device's global HTTP proxy points at it through `adb reverse`, so it gets what a proxy gets: `CONNECT host:port`
 * for everything over TLS, and absolute-form requests for plain HTTP. A simulated session's inspector reads the app's
 * connections from inside the app's process; here there is no such place, so the proxy stands in the way of each one:
 *
 * <ul>
 * <li>The session app's TLS is answered with a certificate {@link DeviceCa} issues for the name it asked for, where the
 *     build trusts user-installed CAs and the device has this one. What it then says in the clear is handed to the
 *     network engine ({@link NetEngine}) as an in-process app's connection is, so exchanges, mock, patch and forward
 *     rules, HTTP/2 and gRPC are the simulator's own code ({@link Inspector#everyHost}). The engine verifies the real
 *     server before the app is answered: a server this machine cannot verify is carried untouched, never vouched for.
 * <li>A connection the app would not accept that for (interception off, a host whose certificate the app refused:
 *     pinning) is carried as the bytes it is, and listed as a CONNECT row.
 * <li>Another app's connection ({@link Device#mine} says no) is carried and never listed, read or recorded.
 * <li>A target on the device's own loopback is carried back to the device ({@link Device#loopback}): this machine's
 *     loopback is never reachable through the proxy.
 * </ul>
 *
 * <p>`GET {@link #alivePath()}` answers the device-side watchdog (DeviceProxyGuard), which puts the device's proxy
 * setting back when this stops answering.
 */
public final class DeviceProxy implements java.io.Closeable {
  /** What the proxy asks of the device's side (the bridge). */
  public interface Device {
    /** Whether the connection that just arrived is the session app's; blocks until it is known. */
    boolean mine();

    /** A loopback port on this machine that reaches the device's own loopback `port`. */
    int loopback(int port) throws IOException;

    /** What {@link DeviceProxy#tls()} and its counts say has changed. */
    void changed();
  }

  private static final int CONNECT_MS = 15_000;
  /** Handshakes the app must refuse, with none accepted yet, before interception is given up for the session. */
  private static final int GIVE_UP_AFTER = 2;

  private final ServerSocket server;
  private final DeviceCa ca;
  private final Device device;
  private final SSLContext tls;
  private final String alive;
  private final Map<Socket, String> names = new ConcurrentHashMap<>();
  private final Set<Socket> open = ConcurrentHashMap.newKeySet();
  /** Servers (host:port) carried untouched from now on, and why (the app refused the certificate; this machine cannot verify the server). */
  private final Map<String, String> passthrough = new ConcurrentHashMap<>();
  private final Map<String, Integer> silent = new ConcurrentHashMap<>();
  private volatile boolean intercept;
  private volatile String plainWhy;
  private volatile boolean closed;
  private final AtomicInteger accepted = new AtomicInteger(), refused = new AtomicInteger();
  private volatile boolean caKnown;
  /** Connections decrypted, carried unread for the app, and carried for other apps (never listed). */
  public final AtomicInteger decrypted = new AtomicInteger(), carried = new AtomicInteger(), others = new AtomicInteger();

  private DeviceProxy(DeviceCa ca, boolean intercept, String plainWhy, Device device) throws IOException, GeneralSecurityException {
    this.ca = ca;
    this.device = device;
    this.intercept = intercept;
    this.plainWhy = intercept ? null : plainWhy;
    byte[] nonce = new byte[16];
    new java.security.SecureRandom().nextBytes(nonce);
    this.alive = "/apksim-alive-" + java.util.HexFormat.of().formatHex(nonce);
    SSLContext ctx = SSLContext.getInstance("TLS");
    ctx.init(new KeyManager[] {new Keys()}, null, null);
    this.tls = ctx;
    this.server = new ServerSocket(0, 256, InetAddress.getLoopbackAddress());
  }

  /**
   * Turns this JVM's inspector on for every host and starts the proxy on a loopback port. `intercept`: whether the
   * app's TLS is answered here (the build trusts user CAs); false with `plainWhy` saying why not.
   */
  public static DeviceProxy start(DeviceCa ca, boolean intercept, String plainWhy, int maxRules, Device device) throws IOException {
    Inspector.maxRules = Math.max(1, Math.min(Inspector.MAX_RULES_LIMIT, maxRules));
    Inspector.everyHost = true;
    Inspector.on = true;
    Net.engine();
    try {
      DeviceProxy p = new DeviceProxy(ca, intercept, plainWhy, device);
      Thread t = new Thread(p::accept, "apksim-device-proxy");
      t.setDaemon(true);
      t.start();
      return p;
    } catch (GeneralSecurityException e) {
      throw new IOException("the inspector's TLS could not be set up: " + e.getMessage(), e);
    }
  }

  public int port() {
    return server.getLocalPort();
  }

  /** The path only the device-side watchdog knows: a GET of it is answered with the path itself. */
  public String alivePath() {
    return alive;
  }

  /** "decrypting" while the app's TLS is answered here, else "plain" ({@link #plainWhy} says why). */
  public String tls() {
    return intercept ? "decrypting" : "plain";
  }

  public String plainWhy() {
    return plainWhy;
  }

  /** Hosts carried untouched since the app or this machine refused a certificate, with the reason. */
  public Map<String, String> passthrough() {
    return Map.copyOf(passthrough);
  }

  /**
   * Tries interception again from scratch (the device's owner has installed the CA, or wants pinned hosts tried once
   * more): the next connections are answered here, and the first refusals count as at the start.
   */
  public void retryTls() {
    passthrough.clear();
    silent.clear();
    accepted.set(0);
    refused.set(0);
    plainWhy = null;
    intercept = true;
    device.changed();
  }

  /**
   * Whether the device is known to have the CA installed (the bridge looked): refusals are then pinned hosts', one by
   * one, and never a reason to stop decrypting for the whole session.
   */
  public void caKnown(boolean known) {
    caKnown = known;
  }

  /** Interception off for the session, with the reason a page shows. */
  public void plain(String why) {
    plainWhy = why;
    intercept = false;
    device.changed();
  }

  @Override
  public void close() {
    closed = true;
    try {
      server.close();
    } catch (IOException ignored) {
    }
    for (Socket s : open) quiet(s);
  }

  private void accept() {
    while (!closed) {
      try {
        Socket s = server.accept();
        Thread.ofVirtual().name("apksim-device-proxy-conn").start(() -> serve(s));
      } catch (IOException e) {
        if (server.isClosed()) return;
        // Out of descriptors, most likely: not a loop that takes a core while it lasts.
        try {
          Thread.sleep(100);
        } catch (InterruptedException ie) {
          return;
        }
      }
    }
  }

  private static void quiet(Socket s) {
    try {
      if (s != null) s.close();
    } catch (IOException ignored) {
    }
  }

  // ------------------------------------------------------------------ one connection from the device

  private void serve(Socket s) {
    open.add(s);
    try {
      s.setTcpNoDelay(true);
      s.setSoTimeout(60_000);
      BufferedInputStream in = new BufferedInputStream(s.getInputStream(), 1 << 14);
      String first = line(in, 8192);
      if (first == null) return;
      String[] p = first.split(" ");
      OutputStream out = s.getOutputStream();
      if (p.length == 3 && p[0].equals("GET") && p[1].startsWith("/apksim-alive-")) {
        // The watchdog's probe. Only the path this proxy made is answered: nothing else on the device learns it is here.
        boolean ok = java.security.MessageDigest.isEqual(p[1].getBytes(StandardCharsets.US_ASCII), alive.getBytes(StandardCharsets.US_ASCII));
        out.write(("HTTP/1.0 " + (ok ? "200 OK" : "404 Not Found") + "\r\nContent-Length: " + (ok ? alive.length() : 0) + "\r\nConnection: close\r\n\r\n" + (ok ? alive : ""))
            .getBytes(StandardCharsets.US_ASCII));
        out.flush();
        return;
      }
      if (p.length != 3 || !p[2].startsWith("HTTP/1.")) {
        reply(out, 400, "not a proxy request");
        return;
      }
      boolean connect = p[0].equals("CONNECT");
      if (!connect && !p[1].regionMatches(true, 0, "http://", 0, 7)) {
        // Before anything is asked of the device: a page in this Mac's browser can send this port a request, and it
        // gets no more than this answer (no look at the device's sockets, no count).
        reply(out, 400, "this is a proxy: it takes CONNECT and absolute http:// requests");
        return;
      }
      // Whose connection: asked while the device's socket is still there to be looked up.
      boolean mine = device.mine();
      if (!mine) others.incrementAndGet();
      // The read timeout stays until the request's headers are in (connect and plain lift it then): a client that sends a
      // first line and nothing more is closed after it, not held for good.
      if (connect) connect(s, in, out, p[1], mine);
      else plain(s, in, out, p, mine);
    } catch (IOException | RuntimeException e) {
      if (Boolean.getBoolean("apksim.networkTrace")) Net.log("device proxy: " + e);
    } finally {
      open.remove(s);
      names.remove(s);
      quiet(s);
    }
  }

  private static void reply(OutputStream out, int status, String why) throws IOException {
    String text = why.replaceAll("[\\r\\n]+", " ");
    out.write(("HTTP/1.1 " + status + " " + (status == 502 ? "Bad Gateway" : status == 400 ? "Bad Request" : "Error")
        + "\r\nContent-Length: 0\r\nConnection: close\r\nX-Apksim-Error: " + text + "\r\n\r\n").getBytes(StandardCharsets.ISO_8859_1));
    out.flush();
  }

  /** One line without its end, null at the stream's end; longer than `max` is an error. */
  private static String line(InputStream in, int max) throws IOException {
    ByteArrayOutputStream b = new ByteArrayOutputStream(128);
    int c;
    while ((c = in.read()) != -1) {
      if (c == '\n') break;
      b.write(c);
      if (b.size() > max) throw new IOException("line too long");
    }
    if (c == -1 && b.size() == 0) return null;
    String l = b.toString(StandardCharsets.ISO_8859_1);
    return l.endsWith("\r") ? l.substring(0, l.length() - 1) : l;
  }

  /** The header lines after a request line, up to the empty one (64 KB at most). */
  private static List<String> headers(InputStream in) throws IOException {
    List<String> h = new ArrayList<>();
    int total = 0;
    while (true) {
      String l = line(in, 16 * 1024);
      if (l == null || l.isEmpty()) return h;
      total += l.length();
      if (total > 64 * 1024 || h.size() > 200) throw new IOException("headers too long");
      h.add(l);
    }
  }

  private static final String HOST = "[A-Za-z0-9._-]{1,253}|[0-9A-Fa-f:.]{2,45}";

  /** The device's own loopback, by name or by literal: never this machine's. */
  private static boolean loopbackName(String host) {
    String h = host.toLowerCase(Locale.ROOT);
    if (h.equals("localhost") || h.endsWith(".localhost")) return true;
    try {
      InetAddress a = InetAddress.ofLiteral(h);
      return a.isLoopbackAddress() || a.isAnyLocalAddress();
    } catch (IllegalArgumentException notALiteral) {
      return false;
    }
  }

  /**
   * Where `host` is: null for the device's own loopback (a literal, or a name that resolves there, which on the device
   * would have meant the device), else the address to connect to. Throws when the name has no address.
   */
  private static InetAddress resolve(String host) throws IOException {
    if (loopbackName(host)) return null;
    InetAddress[] all = InetAddress.getAllByName(host);
    for (InetAddress a : all) if (a.isLoopbackAddress() || a.isAnyLocalAddress()) return null;
    return all[0];
  }

  // ------------------------------------------------------------------ CONNECT

  private void connect(Socket s, BufferedInputStream in, OutputStream out, String target, boolean mine) throws IOException {
    headers(in);
    s.setSoTimeout(0);
    int colon = target.lastIndexOf(':');
    String host = colon <= 0 ? "" : target.substring(0, colon);
    if (host.startsWith("[") && host.endsWith("]")) host = host.substring(1, host.length() - 1);
    int port;
    try {
      port = Integer.parseInt(target.substring(colon + 1));
    } catch (NumberFormatException e) {
      port = -1;
    }
    if (!host.matches(HOST) || port < 1 || port > 65535) {
      reply(out, 400, "CONNECT takes host:port");
      return;
    }
    String where = (host.indexOf(':') >= 0 ? "[" + host + "]" : host) + ":" + port;
    InetAddress address;
    try {
      address = resolve(host);
    } catch (IOException e) {
      if (mine && Inspector.answers(host.toLowerCase(Locale.ROOT)) && intercept && !passthrough.containsKey(host.toLowerCase(Locale.ROOT) + ":" + port)) {
        intercepted(s, in, out, host, null, port, where);  // a rule may stand in for a server that is not there
        return;
      }
      if (mine) Inspector.failure(host, 0, "DNS lookup failed: " + e.getMessage());
      reply(out, 502, "DNS lookup of " + host + " failed");
      return;
    }
    if (address == null) {
      // The device's own loopback: carried back to the device, as the bytes it is.
      Socket up = new Socket();
      try {
        up.connect(new InetSocketAddress(InetAddress.getLoopbackAddress(), device.loopback(port)), CONNECT_MS);
      } catch (IOException e) {
        quiet(up);
        reply(out, 502, "the device's own port " + port + " could not be reached: " + e.getMessage());
        return;
      }
      if (mine) Inspector.note("CONNECT", where, 200, "the device's own loopback: carried back to the device, not read");
      established(out);
      pipe(s, in, out, up, null);
      return;
    }
    String why = !mine ? "" : !intercept ? "TLS is not decrypted in this session (" + plainWhy + ")" : passthrough.get(host.toLowerCase(Locale.ROOT) + ":" + port);
    if (!mine || why != null) {
      blind(s, in, out, host, address, port, where, mine ? why : null, null);
      return;
    }
    intercepted(s, in, out, host, address, port, where);
  }

  private static void established(OutputStream out) throws IOException {
    out.write("HTTP/1.1 200 Connection established\r\n\r\n".getBytes(StandardCharsets.US_ASCII));
    out.flush();
  }

  /**
   * Carried as the bytes it is. `note`: the row's text for the session app's connection (null: another app's, never
   * listed). `sent`: bytes already read from the device after its CONNECT was answered (null: it is answered here).
   */
  private void blind(Socket s, BufferedInputStream in, OutputStream out, String host, InetAddress address, int port, String where, String note, byte[] sent) throws IOException {
    Socket up = new Socket();
    open.add(up);
    try {
      up.setTcpNoDelay(true);
      up.connect(new InetSocketAddress(address, port), CONNECT_MS);
    } catch (IOException e) {
      open.remove(up);
      quiet(up);
      if (note != null) Inspector.failure(host, port, "connect failed: " + e);
      if (sent == null) reply(out, 502, "connect to " + where + " failed");
      return;
    }
    try {
      if (note != null) {
        carried.incrementAndGet();
        Inspector.note("CONNECT", where, 200, note + ": carried as the device sent it, not read");
      }
      if (sent == null) established(out);
      pipe(s, in, out, up, sent);
    } finally {
      open.remove(up);
    }
  }

  /** The session app's connection, answered here: TLS with the CA's certificate, or what it says in the clear. */
  private void intercepted(Socket s, BufferedInputStream in, OutputStream out, String host, InetAddress address, int port, String where) throws IOException {
    established(out);
    // A client that says nothing first (a protocol where the server speaks) is no TLS and no HTTP: carried.
    byte[] head = new byte[5];
    int got = 0;
    s.setSoTimeout(3_000);
    try {
      while (got < 5) {
        int n = in.read(head, got, 5 - got);
        if (n < 0) return;
        got += n;
      }
    } catch (SocketTimeoutException e) {
      // below, with what came
    } finally {
      s.setSoTimeout(0);
    }
    boolean isTls = got == 5 && head[0] == 0x16 && head[1] == 3;
    if (!isTls) {
      byte[] sent = java.util.Arrays.copyOf(head, got);
      if (got == 0 && address != null) {
        blind(s, in, out, host, address, port, where, "the client waited for the server to speak first (not HTTP)", sent);
        return;
      }
      Socket e = engine(host, address, port);
      if (e == null) return;  // the engine has listed the failure
      decrypted.incrementAndGet();
      pipe(s, in, out, e, sent);
      return;
    }
    int len = ((head[3] & 0xff) << 8) | (head[4] & 0xff);
    if (len > 18_432) return;  // no TLS record is longer
    byte[] hello = new byte[5 + len];
    System.arraycopy(head, 0, hello, 0, 5);
    s.setSoTimeout(10_000);
    try {
      for (int at = 5; at < hello.length; ) {
        int n = in.read(hello, at, hello.length - at);
        if (n < 0) return;
        at += n;
      }
    } finally {
      s.setSoTimeout(0);
    }
    Hello h = Hello.parse(hello);
    String name = h.sni != null && h.sni.matches("[A-Za-z0-9._-]{1,253}") ? h.sni : host;
    String key = name.toLowerCase(Locale.ROOT) + ":" + port;
    String skip = passthrough.get(key);
    if (skip != null && address != null) {
      blind(s, in, out, host, address, port, where, skip, hello);
      return;
    }
    Socket e = engine(host, address, port);
    if (e == null) return;
    open.add(e);
    try {
      // The real server first: its certificate verified, and the protocol it picks from what the app offered.
      List<String> offered = new ArrayList<>();
      for (String a : h.alpn) if (a.equals("h2") || a.equals("http/1.1")) offered.add(a);
      OutputStream eo = e.getOutputStream();
      eo.write(("APKSIM-TLS " + name + " - - -" + (offered.contains("h2") ? " h2=" + String.join(",", offered) + " id=HTTPS" : "") + "\r\n").getBytes(StandardCharsets.ISO_8859_1));
      eo.flush();
      String answer = line(e.getInputStream(), 256 * 1024);
      if (answer == null || !answer.startsWith("OK")) {
        quiet(e);
        String err = answer == null ? "the engine closed the connection" : answer.replaceFirst("^ERR ", "");
        if (address != null && answer != null) {
          // The server was reached and TLS with it failed here: this machine could not verify it (a private CA the
          // device trusts), or lacks what it asks for. The app's own TLS decides, end to end, as without the inspector;
          // never a certificate of ours for a server nothing here vouched for.
          String note = "TLS to " + name + " is not decrypted: this Mac could not complete TLS with the server (" + err + ")";
          if (passthrough.putIfAbsent(key, note) == null) device.changed();
          blind(s, in, out, host, address, port, where, note, hello);
        } else {
          Inspector.failure(name, port, err);
        }
        return;
      }
      String agreed = "";
      for (String part : answer.split(" ")) if (part.startsWith("a=")) agreed = part.substring(2);
      // Everything read from the device so far is the handshake's to read again.
      ByteArrayOutputStream consumed = new ByteArrayOutputStream(hello.length + 64);
      consumed.write(hello);
      while (in.available() > 0) {
        byte[] more = new byte[in.available()];
        int n = in.read(more);
        if (n <= 0) break;
        consumed.write(more, 0, n);
      }
      SSLSocket t = (SSLSocket) tls.getSocketFactory().createSocket(s, new ByteArrayInputStream(consumed.toByteArray()), true);
      names.put(t, name);
      open.add(t);
      try {
        String h2 = agreed;
        t.setHandshakeApplicationProtocolSelector((sock, protocols) -> h2.equals("h2") && protocols.contains("h2") ? "h2" : protocols.contains("http/1.1") ? "http/1.1" : "");
        s.setSoTimeout(CONNECT_MS);
        try {
          t.startHandshake();
        } catch (IOException refusedByApp) {
          refusal(key, name, port, refusedByApp);
          return;
        } finally {
          if (!s.isClosed()) s.setSoTimeout(0);
        }
        if (accepted.getAndIncrement() == 0) device.changed();
        silent.remove(key);
        decrypted.incrementAndGet();
        pipe(t, t.getInputStream(), t.getOutputStream(), e, null);
      } finally {
        names.remove(t);
        open.remove(t);
        quiet(t);
      }
    } finally {
      open.remove(e);
      quiet(e);
    }
  }

  /**
   * The app did not complete TLS with the CA's certificate. With no handshake accepted yet in the session, the CA is
   * not trusted at all: after two such failures interception stops rather than fail one host after another. After one
   * has been accepted, it is this server's own (pinning), and only it is carried untouched from then on: at once for an
   * alert that names the certificate, after two for a connection that just ended (which may be the app going away).
   */
  private void refusal(String key, String name, int port, IOException e) {
    String m = String.valueOf(e.getMessage());
    boolean alert = m.contains("certificate") || m.contains("unknown_ca") || m.contains("bad_certificate");
    if (Boolean.getBoolean("apksim.networkTrace")) Net.log("device proxy: " + name + ":" + port + " did not complete TLS: " + m);
    // Whether the app has the CA: it accepted a certificate of it, or the device was seen to have it installed. Then a
    // refusal is that server's own (pinning), however early: an app whose first requests go to pinned hosts must not
    // lose interception for the rest.
    boolean trusted = accepted.get() > 0 || caKnown;
    // Before that every failure counts (two of them end interception); after, a silent one alone does not.
    if (!alert && trusted && silent.merge(key, 1, Integer::sum) < 2) return;
    int n = refused.incrementAndGet();
    if (!trusted) {
      Inspector.failure(name, port, "the app refused the inspector's certificate (" + m + ")");
      if (n >= GIVE_UP_AFTER) plain("the app does not accept the inspector's CA: it is not installed on the device as a user CA certificate, or the build does not trust user CAs");
      return;
    }
    String note = "TLS to " + name + " is not decrypted: the app refused the inspector's certificate (" + m + "), as an app that pins its server's does";
    Inspector.failure(name, port, "the app refused the inspector's certificate (" + m + "); the host is carried untouched from now on");
    if (passthrough.putIfAbsent(key, note) == null) device.changed();
  }

  /** A connection to the engine for an answered connection to host:port; null when the engine said it failed. */
  private Socket engine(String host, InetAddress address, int port) throws IOException {
    Socket e = new Socket();
    try {
      e.setTcpNoDelay(true);
      e.connect(Net.engine().address(), CONNECT_MS);
      e.getOutputStream().write(("APKSIM " + host + " " + port + " " + CONNECT_MS + " " + (address == null ? "-" : address.getHostAddress()) + " answer\r\n")
          .getBytes(StandardCharsets.ISO_8859_1));
      e.getOutputStream().flush();
      String ok = line(e.getInputStream(), 16 * 1024);
      if (ok != null && ok.startsWith("OK")) return e;
    } catch (IOException ex) {
      quiet(e);
      throw ex;
    }
    quiet(e);
    return null;
  }

  // ------------------------------------------------------------------ plain HTTP

  /**
   * `GET http://host/path HTTP/1.1`: one request a connection (`Connection: close` in place of the client's), since a
   * proxy connection may name another host next and the engine reads a connection as one server's.
   */
  private void plain(Socket s, BufferedInputStream in, OutputStream out, String[] p, boolean mine) throws IOException {
    URI u;
    try {
      u = URI.create(p[1]);
    } catch (IllegalArgumentException e) {
      reply(out, 400, "bad URL");
      return;
    }
    String host = u.getHost();
    int port = u.getPort() > 0 ? u.getPort() : 80;
    if (host == null) {
      reply(out, 400, "bad URL");
      return;
    }
    if (host.startsWith("[") && host.endsWith("]")) host = host.substring(1, host.length() - 1);
    if (!host.matches(HOST)) {
      reply(out, 400, "bad host");
      return;
    }
    List<String> kept = new ArrayList<>();
    boolean upgrade = false;
    for (String h : headers(in)) {
      String n = h.substring(0, Math.max(0, h.indexOf(':'))).trim().toLowerCase(Locale.ROOT);
      if (n.equals("proxy-connection") || n.equals("proxy-authorization")) continue;
      if (n.equals("connection")) {
        if (!h.toLowerCase(Locale.ROOT).contains("upgrade")) continue;
        upgrade = true;
      }
      kept.add(h);
    }
    if (!upgrade) kept.add("Connection: close");
    s.setSoTimeout(0);
    InetAddress address;
    try {
      address = resolve(host);
    } catch (IOException e) {
      if (!(mine && Inspector.answers(host.toLowerCase(Locale.ROOT)))) {
        if (mine) Inspector.failure(host, 0, "DNS lookup failed: " + e.getMessage());
        reply(out, 502, "DNS lookup of " + host + " failed");
        return;
      }
      address = InetAddress.getByAddress(host, new byte[] {0, 0, 0, 0});  // never connected to: the engine's rule answers
    }
    boolean onDevice = address == null;
    Socket up = new Socket();
    open.add(up);
    try {
      up.setTcpNoDelay(true);
      String requestLine;
      if (mine && !onDevice) {
        // The engine reads an absolute request as a proxy does, and lists and answers it.
        up.connect(Net.engine().address(), CONNECT_MS);
        requestLine = p[0] + " " + p[1] + " " + p[2];
      } else {
        try {
          up.connect(onDevice ? new InetSocketAddress(InetAddress.getLoopbackAddress(), device.loopback(port)) : new InetSocketAddress(address, port), CONNECT_MS);
        } catch (IOException e) {
          reply(out, 502, "connect to " + host + ":" + port + " failed");
          return;
        }
        String path = (u.getRawPath() == null || u.getRawPath().isEmpty() ? "/" : u.getRawPath()) + (u.getRawQuery() == null ? "" : "?" + u.getRawQuery());
        requestLine = p[0] + " " + path + " " + p[2];
        if (mine) carried.incrementAndGet();
      }
      StringBuilder b = new StringBuilder(requestLine).append("\r\n");
      for (String h : kept) b.append(h).append("\r\n");
      b.append("\r\n");
      if (mine && !onDevice) decrypted.incrementAndGet();
      pipe(s, in, out, up, b.toString().getBytes(StandardCharsets.ISO_8859_1));
    } finally {
      open.remove(up);
      quiet(up);
    }
  }

  // ------------------------------------------------------------------ carrying bytes

  /** Both ways until both ends are done; `first` goes to `up` before anything else. Closes `up`, and `a` at an error. */
  private void pipe(Socket a, InputStream ain, OutputStream aout, Socket up, byte[] first) {
    open.add(up);
    try {
      OutputStream uout = up.getOutputStream();
      if (first != null && first.length > 0) {
        uout.write(first);
        uout.flush();
      }
      InputStream uin = up.getInputStream();
      Thread back = Thread.ofVirtual().name("apksim-device-proxy-down").start(() -> copy(uin, aout, a, up));
      copy(ain, uout, up, a);
      back.join();
    } catch (IOException e) {
      // one end went: both go
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    } finally {
      open.remove(up);
      quiet(up);
      quiet(a);
    }
  }

  /** `in` to `out` until it ends; then the other side is told no more comes. An error closes both sockets. */
  private static void copy(InputStream in, OutputStream out, Socket to, Socket from) {
    byte[] b = new byte[1 << 14];
    try {
      for (int n; (n = in.read(b)) >= 0; ) {
        out.write(b, 0, n);
        out.flush();
      }
      try {
        to.shutdownOutput();
      } catch (IOException | UnsupportedOperationException e) {
        quiet(to);
      }
    } catch (IOException e) {
      quiet(to);
      quiet(from);
    }
  }

  // ------------------------------------------------------------------ TLS

  /** What a ClientHello asks for: the server's name and the protocols offered. Anything unreadable leaves them empty. */
  record Hello(String sni, List<String> alpn) {
    static Hello parse(byte[] r) {
      String sni = null;
      List<String> alpn = new ArrayList<>();
      try {
        int at = 5;
        if (r[at] != 1) return new Hello(null, alpn);  // not a ClientHello
        at += 4 + 2 + 32;
        at += 1 + (r[at] & 0xff);  // session id
        at += 2 + (((r[at] & 0xff) << 8) | (r[at + 1] & 0xff));  // cipher suites
        at += 1 + (r[at] & 0xff);  // compression
        int end = at + 2 + (((r[at] & 0xff) << 8) | (r[at + 1] & 0xff));
        at += 2;
        end = Math.min(end, r.length);
        while (at + 4 <= end) {
          int type = ((r[at] & 0xff) << 8) | (r[at + 1] & 0xff), len = ((r[at + 2] & 0xff) << 8) | (r[at + 3] & 0xff);
          at += 4;
          if (at + len > end) break;
          if (type == 0 && len >= 5 && r[at + 2] == 0) {
            int n = ((r[at + 3] & 0xff) << 8) | (r[at + 4] & 0xff);
            if (5 + n <= len) sni = new String(r, at + 5, n, StandardCharsets.US_ASCII);
          } else if (type == 16 && len >= 2) {
            for (int a = at + 2; a < at + len; ) {
              int n = r[a] & 0xff;
              if (a + 1 + n > at + len) break;
              alpn.add(new String(r, a + 1, n, StandardCharsets.US_ASCII));
              a += 1 + n;
            }
          }
          at += len;
        }
      } catch (IndexOutOfBoundsException e) {
        // a hello cut short or split over records: what was read so far
      }
      return new Hello(sni, alpn);
    }
  }

  /** The server side's key: one EC key, and a certificate for whatever name the connection asked for. */
  private final class Keys extends X509ExtendedKeyManager {
    @Override
    public String chooseServerAlias(String keyType, Principal[] issuers, Socket socket) {
      return "EC".equals(keyType) ? names.get(socket) : null;
    }

    @Override
    public X509Certificate[] getCertificateChain(String alias) {
      try {
        return new X509Certificate[] {ca.leaf(alias), ca.certificate()};
      } catch (GeneralSecurityException e) {
        return null;
      }
    }

    @Override
    public PrivateKey getPrivateKey(String alias) {
      return ca.leafKey();
    }

    @Override
    public String[] getServerAliases(String keyType, Principal[] issuers) {
      return null;
    }

    @Override
    public String[] getClientAliases(String keyType, Principal[] issuers) {
      return null;
    }

    @Override
    public String chooseClientAlias(String[] keyType, Principal[] issuers, Socket socket) {
      return null;
    }
  }
}
