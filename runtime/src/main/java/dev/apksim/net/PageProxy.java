package dev.apksim.net;

import java.io.ByteArrayInputStream;
import java.io.Closeable;
import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.ConnectException;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.NetworkInterface;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.SocketException;
import java.net.SocketTimeoutException;
import java.net.URI;
import java.net.URISyntaxException;
import java.net.UnknownHostException;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.security.PublicKey;
import java.security.SecureRandom;
import java.security.cert.CertificateException;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.Predicate;
import javax.net.SocketFactory;
import javax.net.ssl.SNIHostName;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLException;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLSocket;

/**
 * The proxy a WebView's pages reach the network through (issue 916, docs/internals/network.md "The page proxy"). WebKit
 * loads pages in processes of its own, where nothing here can look; told to use this proxy, it asks for each connection
 * with `CONNECT host:port`, plain http too. The connection to the server is then made as the app's own are
 * ({@link Net#connect}, {@link Net#createSocket}), so {@link Net#route} decides about it and the tap, recordings, rules,
 * conditions and mapped hosts work as for the app.
 *
 * <p>Bytes are carried as they are. A page's TLS ends here, with a leaf of a CA that lives as long as this process; the
 * server is verified first, and one that cannot be is never vouched for (a recording or a rule may answer in place of one
 * that is not there). A host whose page takes only the real
 * certificate is carried with its TLS untouched, except where something has to answer or read it.
 *
 * <p>Any process on this Mac can reach the port, so a CONNECT needs this run's password.
 */
public final class PageProxy {
  /** Why a host could not be reached ({@link #failure}). */
  public enum Reason {
    UNKNOWN_HOST, REFUSED, UNREACHABLE, TIMED_OUT, RESET, BAD_CERTIFICATE, TLS, OFFLINE,
    /** This proxy, or the sandbox, does not let a page go there. */
    BLOCKED,
    /** The page did not take this proxy's certificate for the host. */
    LEAF_REFUSED, OTHER
  }

  public record Failure(Reason reason, String message, long nanos) {}

  private record Failed(Failure failure, Net.Route route) {}

  // Not final: the check shortens them.
  static int headMs = 10_000, setupMs = 60_000, handshakeMs = 15_000;
  /** A server that takes nothing of what a page sends for this long, or says nothing after the page has ended. */
  static int stuckMs = 60_000, quietMs = 10_000;
  static int sweepMs = 5_000;
  /** WebKit tries a CONNECT that failed again at once, two to four times: those are one failure. */
  static int sameFailureMs = 300;
  private static final long AT_ONCE = 5_000_000_000L;
  /** What says nothing about the host's next connection. */
  private static final Set<Reason> ONE_CONNECTION = Set.of(Reason.RESET, Reason.TLS, Reason.LEAF_REFUSED);

  private static PageProxy running;

  private final boolean noNetwork;
  private final Predicate<String> untouched;
  private final ServerSocket server;
  private final String user = random(), password = random();
  private final byte[] basic = Base64.getEncoder().encode((user + ":" + password).getBytes(StandardCharsets.US_ASCII));
  private final Set<Conn> open = ConcurrentHashMap.newKeySet();
  private final Map<Socket, String> names = new ConcurrentHashMap<>();
  private DeviceCa ca;
  private SSLContext tls;
  /** Hosts whose page refused the leaf, carried untouched since (true: it said so, false: it hung up twice); and when a page last hung up on one. */
  private final Map<String, Boolean> refusing = new ConcurrentHashMap<>();
  private final Map<String, Long> hungUp = new ConcurrentHashMap<>();
  private final Set<String> said = ConcurrentHashMap.newKeySet();
  private final Map<String, Failed> failures = new LinkedHashMap<>() {
    @Override
    protected boolean removeEldestEntry(Map.Entry<String, Failed> e) {
      return size() > 256;
    }
  };
  private volatile long forgotten = System.nanoTime();

  private PageProxy(boolean noNetwork, Predicate<String> untouched) throws IOException {
    this.noNetwork = noNetwork;
    this.untouched = untouched;
    this.server = new ServerSocket(0, 256, InetAddress.getLoopbackAddress());
  }

  /**
   * The proxy, started by the first call, whose arguments hold for the process. `noNetwork`: pages reach only mapped
   * hosts, a recording and `*.localhost`. `untouched`: the hosts whose page takes only the server's own certificate.
   */
  public static synchronized PageProxy start(boolean noNetwork, Predicate<String> untouched) throws IOException {
    if (running == null) {
      PageProxy p = new PageProxy(noNetwork, untouched);
      Net.onOfflineChange(offline -> {
        if (!offline) p.forgetFailures();
      });
      Thread t = new Thread(p::accept, "apksim-webview-proxy");
      t.setDaemon(true);
      t.start();
      running = p;
    }
    return running;
  }

  public int port() {
    return server.getLocalPort();
  }

  public String user() {
    return user;
  }

  public String password() {
    return password;
  }

  /** The key of every certificate this proxy answers with. No other server has it. */
  public PublicKey leafKey() throws IOException {
    return ca().leafPublicKey();
  }

  /** The addresses in digits that the options map or a recording has, but this Mac's own: a page may ask for them without a network too. */
  public static List<String> answeredAddresses() throws IOException {
    Set<String> hosts = new LinkedHashSet<>(Net.hostMap.keySet());
    if (Net.mode == Net.Mode.REPLAY && Net.fetched == null) {
      for (Recording.Entry e : Net.recording.entries) {
        try {
          hosts.add(String.valueOf(new URI(e.url).getHost()));
        } catch (URISyntaxException x) {
          // its host is no address in digits then, or none a page can ask for
        }
      }
    }
    List<String> out = new ArrayList<>();
    for (String h : hosts) {
      InetAddress a = literal(name(h));
      if (a != null && !thisMac(a)) out.add(name(h));
    }
    return out;
  }

  /** Ends every connection, as between two tests. */
  public void closeConnections() {
    for (Conn c : open) c.reset();
    refusing.values().removeIf(alert -> !alert);
  }

  /** The next connection to a host that just failed is tried again: for a load the app asks for. */
  public void forgetFailures() {
    forgotten = System.nanoTime();
    hungUp.clear();  // the app may have dropped that load for this one: no refusal
  }

  /** Why `host:port` could not be reached, if that was after `since` (System.nanoTime) and nothing has reached it since; else null. */
  public Failure failure(String host, int port, long since) {
    synchronized (failures) {
      Failed f = failures.get(name(host) + ":" + port);
      return f == null || f.failure.nanos - since < 0 ? null : f.failure;
    }
  }

  // ------------------------------------------------------------------ connections

  /** A page's connection and the one to its server. */
  private static final class Conn {
    final Socket client;
    final long began = System.nanoTime();
    private Socket up;
    private boolean closed;
    /** When this connection is given up (System.nanoTime), 0 for never: {@link #sweep}. */
    volatile long due;
    volatile boolean late;
    /** Waiting for the server, whose failure must be known here before the page hears of it: it is asked for at once. */
    volatile boolean reaching;
    /** The page has said all it will. */
    volatile boolean asked;
    /** The host:port this connection has reached. */
    volatile String reached;

    Conn(Socket client) {
      this.client = client;
      within(headMs);
    }

    void within(int ms) {
      due = System.nanoTime() + ms * 1_000_000L;
    }

    synchronized void adopt(Socket s) throws IOException {
      if (closed) {
        s.close();
        throw new SocketException("connection closed");
      }
      up = s;
    }

    synchronized boolean closed() {
      return closed;
    }

    synchronized void giveUp() {
      late = true;
      if (reaching) quiet(up);
      else reset();
    }

    /** Closes the sockets, not the TLS on them: that would wait for a peer that reads nothing. */
    synchronized void close() {
      closed = true;
      quiet(client);
      quiet(up);
    }

    /** As {@link #close}, but the page sees an error: an answer that was cut must not look complete. */
    synchronized void reset() {
      if (!closed) {
        try {
          client.setSoLinger(true, 0);
        } catch (IOException e) {
          // gone already
        }
      }
      close();
    }
  }

  private static void quiet(Closeable s) {
    try {
      if (s != null) s.close();
    } catch (IOException e) {
      // gone already
    }
  }

  private void accept() {
    while (true) {
      try {
        sweep();
        server.setSoTimeout(open.isEmpty() ? 0 : sweepMs);
        Conn c = new Conn(server.accept());
        open.add(c);
        Thread.ofVirtual().name("apksim-webview-conn").start(() -> serve(c));
      } catch (SocketTimeoutException e) {
        // time to sweep
      } catch (IOException e) {
        // Out of descriptors, most likely: not a loop that takes a core while it lasts.
        Conditions.sleep(100);
      }
    }
  }

  private void sweep() {
    long now = System.nanoTime();
    for (Conn c : open) {
      long due = c.due;
      if (due != 0 && now - due > 0) c.giveUp();
    }
  }

  private void serve(Conn c) {
    try {
      c.client.setTcpNoDelay(true);
      String target = target(c);
      if (target != null) connect(c, target);
    } catch (IOException e) {
      if (Boolean.getBoolean("apksim.networkTrace")) Net.log("page proxy: " + e);
    } catch (RuntimeException e) {
      Net.log("page proxy: " + e);
    } finally {
      open.remove(c);
      c.close();
    }
  }

  /** What a CONNECT with the password asks for; null when there is none (answered here). WebKit sends the password only once asked for it. */
  private String target(Conn c) throws IOException {
    InputStream in = c.client.getInputStream();
    OutputStream out = c.client.getOutputStream();
    for (boolean again = false; ; again = true) {
      String first = DeviceProxy.line(in, 2048);
      if (first == null) return null;
      String[] p = first.split(" ");
      if (p.length != 3 || !p[0].equals("CONNECT") || !p[2].startsWith("HTTP/1.")) {
        reply(out, "405 Method Not Allowed", "Allow: CONNECT\r\nConnection: close");
        return null;
      }
      if (admitted(DeviceProxy.headers(in))) return p[1];
      reply(out, "407 Proxy Authentication Required", "Proxy-Authenticate: Basic realm=\"apksim\"" + (again ? "\r\nConnection: close" : ""));
      if (again) return null;
    }
  }

  private boolean admitted(List<String> headers) {
    for (String h : headers) {
      if (!h.regionMatches(true, 0, "Proxy-Authorization:", 0, 20)) continue;
      String v = h.substring(20).strip();
      if (v.regionMatches(true, 0, "Basic ", 0, 6) && MessageDigest.isEqual(v.substring(6).strip().getBytes(StandardCharsets.ISO_8859_1), basic)) return true;
    }
    return false;
  }

  private static void reply(OutputStream out, String status, String headers) throws IOException {
    out.write(("HTTP/1.1 " + status + "\r\nContent-Length: 0\r\n" + headers + "\r\n\r\n").getBytes(StandardCharsets.ISO_8859_1));
    out.flush();
  }

  /** The reason in the answer is for a person with a trace: WebKit tells nobody, hence {@link #failure}. */
  private static void refuse(Conn c, String why) throws IOException {
    reply(c.client.getOutputStream(), "502 Bad Gateway", "Connection: close\r\nX-Apksim-Error: " + why.replaceAll("[\\r\\n]+", " "));
  }

  private void connect(Conn c, String target) throws IOException {
    // The last colon: WebKit writes an IPv6 address without brackets.
    int colon = target.lastIndexOf(':');
    String host = name(target.substring(0, Math.max(0, colon))), digits = target.substring(colon + 1);
    int port = digits.matches("[0-9]{1,5}") ? Integer.parseInt(digits) : 0;
    if (!host.matches(DeviceProxy.HOST) || port < 1 || port > 65535) {
      reply(c.client.getOutputStream(), "400 Bad Request", "Connection: close");
      return;
    }
    Net.Route route = Net.route(host);
    InetAddress literal = literal(host);
    boolean local = host.equals("localhost") || host.endsWith(".localhost");
    // A recording that is still being filled (--network-unmatched fetch:) asks real servers, after a lookup.
    boolean answered = Net.hostMap.containsKey(host) || Net.mode == Net.Mode.REPLAY && (!noNetwork || Net.fetched == null);
    String no = literal != null && thisMac(literal) ? host + " is this Mac, which a page reaches without a proxy"
        : noNetwork && !local && !answered ? "no network (--no-network): " + host + " is neither a --network-host nor in a recording" : null;
    if (no != null) {
      failed(host, port, route, Reason.BLOCKED, no);
      refuse(c, no);
      return;
    }
    Failure just = justFailed(host, port, route);
    if (just != null) {
      refuse(c, just.message);
      return;
    }
    c.within(setupMs);
    c.reaching = true;
    Socket raw;
    try {
      List<InetSocketAddress> at = new ArrayList<>();
      // Neither is looked up: the first is this Mac by definition, the engine knows where the second goes.
      if (local) at.add(new InetSocketAddress(InetAddress.getByAddress(host, new byte[] {127, 0, 0, 1}), port));
      else if (answered) at.add(InetSocketAddress.createUnresolved(host, port));
      else for (InetAddress a : literal != null ? new InetAddress[] {literal} : InetAddress.getAllByName(host)) at.add(new InetSocketAddress(a, port));
      raw = reach(c, at);
    } catch (IOException e) {
      failed(c, host, port, route, e);
      refuse(c, String.valueOf(e.getMessage()));
      return;
    }
    c.reaching = false;
    c.client.getOutputStream().write("HTTP/1.1 200 Connection established\r\n\r\n".getBytes(StandardCharsets.US_ASCII));
    c.due = 0;  // the page may keep it for later
    boolean nameable = literal != null || nameable(host);
    if (mayRelay(route) && (!nameable || refusing.containsKey(host) || untouched.test(host))) {
      if (Tap.on && said.add(host)) Net.log("network: pages' TLS to " + host + " is carried untouched ("
          + (nameable ? "only its own certificate is accepted there" : "Java's TLS takes no such name") + "): not recorded");
      succeeded(c, host, port);
      pipe(c, c.client, raw, new byte[0]);
      return;
    }
    byte[] first = first(c, raw);
    if (first == null) return;
    if (first.length == 0 || first[0] != 0x16) {
      succeeded(c, host, port);
      pipe(c, c.client, raw, first);
    } else if (nameable) {
      tls(c, raw, host, port, route, first);
    } else {
      failed(host, port, route, Reason.TLS, "Java's TLS takes no name like " + host + ", so nothing can stand in for the server there");
      c.reset();
    }
  }

  /** Whether the JDK's TLS takes this name, from a page and to a server: not one with "_", which browsers do. */
  private static boolean nameable(String host) {
    try {
      new SNIHostName(host);
      return true;
    } catch (IllegalArgumentException e) {
      return false;
    }
  }

  /**
   * What the page says first; null if it or the server ended instead. A page may open a connection and keep it for later:
   * it must see the server close it, or it would send a request into nothing. Empty if the server spoke first (as
   * some do before they close an idle connection), which the page has been given.
   */
  private static byte[] first(Conn c, Socket raw) throws IOException {
    byte[] b = new byte[1 << 14];
    int n;
    while ((n = read(c.client, b, 200)) == QUIET) {
      if ((n = read(raw, b, 1)) == QUIET) continue;
      if (n < 0) return null;
      c.client.getOutputStream().write(b, 0, n);
      return new byte[0];
    }
    return n < 0 ? null : Arrays.copyOf(b, n);
  }

  private static final int QUIET = -2;

  /** A read that gives up after `ms`: {@link #QUIET}. */
  private static int read(Socket s, byte[] b, int ms) throws IOException {
    s.setSoTimeout(ms);
    try {
      return s.getInputStream().read(b);
    } catch (SocketTimeoutException e) {
      return QUIET;
    } finally {
      if (!s.isClosed()) s.setSoTimeout(0);
    }
  }

  /** Connects to the first of a host's addresses that answers. */
  private static Socket reach(Conn c, List<InetSocketAddress> at) throws IOException {
    IOException why = null;
    for (int i = 0; i < at.size(); i++) {
      Socket s = Net.createSocket(SocketFactory.getDefault());
      c.adopt(s);
      try {
        Net.connect(s, at.get(i), i + 1 < at.size() ? 10_000 : 30_000);
        s.setTcpNoDelay(true);
        return s;
      } catch (IOException e) {
        quiet(s);
        if (why == null || !NetEngine.noRoute(e)) why = e;  // "refused" says more than another address having no route
      }
    }
    throw why;
  }

  /** Whether a connection may be carried without anything here reading it. */
  private boolean mayRelay(Net.Route route) {
    return !noNetwork && route != Net.Route.MITM;
  }

  /** The page's TLS ends here, once the server has shown who it is and which protocol it takes of those the page offers. */
  private void tls(Conn c, Socket raw, String host, int port, Net.Route route, byte[] first) throws IOException {
    c.within(handshakeMs);
    InputStream in = c.client.getInputStream();
    byte[] hello = atLeast(5, first, in);
    int length = (hello[3] & 0xff) << 8 | hello[4] & 0xff;
    if (length > 18_432) return;  // no TLS record is longer
    hello = atLeast(5 + length, hello, in);
    c.reaching = true;
    SSLSocket up;
    try {
      up = (SSLSocket) Net.createSocket(NetEngine.upstreamTls(), raw, host, port, true);
      SSLParameters p = up.getSSLParameters();
      p.setApplicationProtocols(DeviceProxy.Hello.parse(hello).alpn().stream().filter(a -> a.matches("[!-~]+")).toArray(String[]::new));
      p.setEndpointIdentificationAlgorithm("HTTPS");
      up.setSSLParameters(p);
      up.startHandshake();
    } catch (Exception | LinkageError e) {
      failed(c, host, port, route, e instanceof IOException io ? io : new SSLException(e));
      c.reset();
      return;
    }
    c.reaching = false;
    String agreed = up.getApplicationProtocol();
    c.within(handshakeMs);
    SSLSocket page = (SSLSocket) context().getSocketFactory().createSocket(c.client, new ByteArrayInputStream(hello), true);
    names.put(page, host);
    try {
      page.setHandshakeApplicationProtocolSelector((s, offered) -> agreed == null ? "" : agreed);
      page.startHandshake();
    } catch (IOException e) {
      if (!c.closed()) leafRefused(c, host, port, route, String.valueOf(e.getMessage()));
      return;
    } finally {
      names.remove(page);
    }
    hungUp.remove(host);
    succeeded(c, host, port);
    pipe(c, page, up, new byte[0]);
  }

  private static byte[] atLeast(int n, byte[] have, InputStream in) throws IOException {
    if (have.length >= n) return have;
    byte[] all = Arrays.copyOf(have, n);
    if (in.readNBytes(all, have.length, n - have.length) < n - have.length) throw new EOFException("the page ended within its first TLS record");
    return all;
  }

  /**
   * The page did not complete TLS with the leaf. WebKit does so for hosts it knows to be https only, and may learn more
   * of them as it runs. An alert is a refusal. A page that just hung up may have been closed, and its other connections
   * with it: it has refused once it comes back at once and hangs up again.
   */
  private void leafRefused(Conn c, String host, int port, Net.Route route, String why) {
    long now = System.nanoTime();
    boolean alert = why.contains("Received fatal alert"), relay = mayRelay(route);
    Long before = alert ? null : hungUp.put(host, now);
    boolean refused = alert || before != null && c.began - before >= 0 && now - before < AT_ONCE;
    if (refused && (relay ? refusing.putIfAbsent(host, alert) == null : said.add("refused by " + host))) {
      Net.log("network: a page takes only " + host + "'s own certificate: " + (relay ? "its TLS is carried untouched from now on"
          : "nothing can stand in for the server there" + (noNetwork ? "" : " (a recording, a rule or --network-host)")));
    }
    failed(host, port, route, Reason.LEAF_REFUSED, "the page takes only " + host + "'s own certificate (" + why + ")");
  }

  /** Carries both ways until the server has ended, or the page has and the server says no more. `first`: what the page said already. */
  private static void pipe(Conn c, Socket page, Socket up, byte[] first) throws IOException {
    c.due = 0;
    InputStream fromPage = page.getInputStream(), fromServer = Net.inputStream(up);
    OutputStream toPage = page.getOutputStream(), toServer = Net.outputStream(up);
    Thread asking = Thread.ofVirtual().name("apksim-webview-conn").start(() -> {
      try {
        byte[] b = new byte[1 << 14];
        System.arraycopy(first, 0, b, 0, first.length);
        for (int n = first.length > 0 ? first.length : fromPage.read(b); n >= 0; n = fromPage.read(b)) {
          c.within(stuckMs);
          toServer.write(b, 0, n);
          toServer.flush();
          c.due = 0;
        }
        c.asked = true;
        c.within(quietMs);
        up.shutdownOutput();
        if (page instanceof SSLSocket) c.close();  // a page's TLS is never half closed: it is gone
      } catch (IOException | UnsupportedOperationException e) {
        c.reset();
      }
    });
    try {
      byte[] b = new byte[1 << 14];
      for (int n; (n = fromServer.read(b)) >= 0; ) {
        toPage.write(b, 0, n);
        toPage.flush();
        if (c.asked) c.within(quietMs);
      }
      page.shutdownOutput();
      // Closed at once, what the page has not read yet could be lost.
      asking.join(Duration.ofSeconds(2));
    } catch (IOException e) {
      c.reset();
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    } finally {
      // The tap hears of the end from this stream: stuck on the page, this thread was not reading it.
      c.close();
      quiet(fromServer);
    }
  }

  // ------------------------------------------------------------------ hosts

  /** A host as everything here names it: lower case, no brackets, no dot at the end. */
  private static String name(String host) {
    String h = host.toLowerCase(Locale.ROOT);
    if (h.startsWith("[") && h.endsWith("]")) h = h.substring(1, h.length() - 1);
    return h.endsWith(".") ? h.substring(0, h.length() - 1) : h;
  }

  private static InetAddress literal(String host) {
    try {
      return InetAddress.ofLiteral(host);
    } catch (IllegalArgumentException e) {
      return null;
    }
  }

  private static boolean thisMac(InetAddress a) throws IOException {
    return a.isLoopbackAddress() || a.isAnyLocalAddress() || NetworkInterface.getByInetAddress(a) != null;
  }

  // ------------------------------------------------------------------ failures

  private void failed(Conn c, String host, int port, Net.Route route, IOException e) {
    if (c.late) e = new SocketTimeoutException(host + " did not answer in time");
    else if (c.closed() && !Net.offline()) return;  // ended here: not the host's doing
    failed(host, port, route, reason(e), String.valueOf(e.getMessage()));
  }

  private void failed(String host, int port, Net.Route route, Reason reason, String message) {
    synchronized (failures) {
      String key = host + ":" + port;
      failures.remove(key);  // to the end of the order they are forgotten in
      failures.put(key, new Failed(new Failure(reason, message, System.nanoTime()), route));
    }
  }

  private void succeeded(Conn c, String host, int port) {
    c.reached = host + ":" + port;
    synchronized (failures) {
      failures.remove(host + ":" + port);
    }
  }

  /**
   * A failure so recent that this connection is WebKit trying again. Not when it would now go another way, nor when the
   * host is up: then it may be any other request of the page.
   */
  private Failure justFailed(String host, int port, Net.Route route) {
    String key = host + ":" + port;
    Failed f;
    synchronized (failures) {
      f = failures.get(key);
    }
    if (f == null || f.route != route || ONE_CONNECTION.contains(f.failure.reason) || f.failure.nanos - forgotten < 0
        || System.nanoTime() - f.failure.nanos > sameFailureMs * 1_000_000L) return null;
    for (Conn c : open) if (key.equals(c.reached)) return null;
    return f.failure;
  }

  /** Through the engine an exception has lost its cause, and often its class: then its text decides. */
  static Reason reason(IOException e) {
    String m = String.valueOf(e.getMessage());
    if (Net.offline()) return Reason.OFFLINE;
    // First, as the text of one names the host, which may be called password-reset.
    if (badCertificate(e, m)) return Reason.BAD_CERTIFICATE;
    if (e instanceof UnknownHostException) return Reason.UNKNOWN_HOST;
    if (e instanceof SocketTimeoutException || m.contains("timed out")) return Reason.TIMED_OUT;
    if (NetEngine.noRoute(e)) return Reason.UNREACHABLE;
    if (m.contains("Operation not permitted")) return Reason.BLOCKED;
    if (m.contains("reset") || m.contains("Broken pipe") || m.contains("terminated the handshake") || m.contains("closed")) return Reason.RESET;
    if (e instanceof ConnectException) return Reason.REFUSED;
    return e instanceof SSLException ? Reason.TLS : Reason.OTHER;
  }

  private static boolean badCertificate(IOException e, String m) {
    if (!(e instanceof SSLException)) return false;
    for (Throwable t = e; t != null; t = t.getCause()) if (t instanceof CertificateException) return true;
    return m.matches("(?s).*(PKIX|CertPath|CertificateE|No subject alternative|No name matching).*");
  }

  // ------------------------------------------------------------------ keys

  private synchronized DeviceCa ca() throws IOException {
    if (ca == null) ca = DeviceCa.inMemory();
    return ca;
  }

  private synchronized SSLContext context() throws IOException {
    try {
      if (tls == null) tls = ca().serving(names);
      return tls;
    } catch (GeneralSecurityException e) {
      throw new IOException("TLS for pages could not be set up: " + e.getMessage(), e);
    }
  }

  private static String random() {
    byte[] b = new byte[16];
    new SecureRandom().nextBytes(b);
    return HexFormat.of().formatHex(b);
  }

  /** Checks only: the connections open now. */
  int connections() {
    return open.size();
  }
}
