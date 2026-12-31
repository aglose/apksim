package dev.apksim.net;

import java.io.ByteArrayInputStream;
import java.io.Closeable;
import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.PushbackInputStream;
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
 * <p>Once the app may answer requests itself ({@link #ask}) they are read one by one instead, by {@link PageReader}.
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

  /** A request of a page's. `view`: what webview.m put on it to tell whose it is, or null. The headers are as WebKit sent them. */
  public record Ask(String method, String url, String view, Map<String, String> headers, long profile) {
    public Ask(String method, String url, String view, Map<String, String> headers) {
      this(method, url, view, headers, 0);
    }
  }

  /** What the app has for it. `body` null: nothing. */
  public record Answer(int status, String reason, Map<String, String> headers, InputStream body) {}

  public interface Asker {
    /** Null: it is for the server. On a thread of the connection's, which may wait here. */
    Answer ask(Ask request) throws IOException;
  }

  /** Where a connection goes. */
  record Way(String host, int port, boolean tls, Net.Route route, InetAddress literal) {}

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

  private final boolean noNetwork, noServer;
  private final Predicate<String> untouched;
  private final ServerSocket server;
  private final String user = random(), password = random();
  private final byte[] basic = (user + ":" + password).getBytes(StandardCharsets.US_ASCII);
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
  private volatile Asker asker;
  final PageReader.Memory memory = new PageReader.Memory();

  private PageProxy(boolean noNetwork, boolean noServer, Predicate<String> untouched) throws IOException {
    this.noNetwork = noNetwork;
    this.noServer = noServer;
    this.untouched = untouched;
    this.server = new ServerSocket(0, 256, InetAddress.getLoopbackAddress());
  }

  /**
   * The proxy, started by the first call, whose arguments hold for the process. `noNetwork`: pages reach only mapped
   * hosts, a recording and `*.localhost`. `noServer`: they have what the app answers and nothing else, as the app has no
   * INTERNET permission. `untouched`: the hosts whose page takes only the server's own certificate.
   */
  public static synchronized PageProxy start(boolean noNetwork, boolean noServer, Predicate<String> untouched) throws IOException {
    if (running == null) {
      PageProxy p = new PageProxy(noNetwork, noServer, untouched);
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

  /**
   * From now on `asker` hears of each request before its server does; null: no more. Nobody has read the connections pages have from
   * before: an HTTP/1.1 one is read from its next request on, and of HTTP/2 the page is told to begin nothing more there. What is on
   * its way on either is not cut.
   */
  public void ask(Asker asker) {
    boolean first = this.asker == null && asker != null;
    this.asker = asker;
    if (first) for (Conn c : open) c.retire();
  }

  Asker asker() {
    return asker;
  }

  /** The app asks for this address itself: not where a redirect leads, or what just failed. */
  public void anew(long profile, String url) {
    memory.anew(profile, url);
  }

  /** {@link PageFetch}'s answer to `from` leads to `to`, which the app is not asked about. */
  public void leads(Ask from, String to) {
    memory.leads(from, to);
  }

  /** Whether an answer just led there: once, for the request that follows. */
  public boolean ledTo(Ask ask) {
    return memory.ledTo(ask);
  }

  private record PostEntry(String origin, byte[] body) {}

  private static final Map<Long, PostEntry> POSTS = java.util.Collections.synchronizedMap(
      new LinkedHashMap<>(32, 0.75f, true) {
        @Override protected boolean removeEldestEntry(Map.Entry<Long, PostEntry> eldest) {
          return size() > 64;
        }
      });

  /** Active SOCKS5 connections (Linux WebKitGTK), retired/closed when a POST body is armed so piped sockets switch to PageReader. */
  private static final Set<Conn> SOCKS_OPEN = ConcurrentHashMap.newKeySet();
  /** Keep new SOCKS5 connections in PageReader briefly after a POST so any redirect on a fresh socket still strips X-Apksim-Post. */
  private static volatile long postGuardUntil;

  /** Arms a WebView.postUrl or form-resubmission body for one request to `url`'s origin on Linux, retiring open SOCKS5 pipes. */
  public static void registerPost(long formId, String url, byte[] body) {
    String origin = postOrigin(url);
    if (origin == null) return;
    String target = postTarget(origin);
    POSTS.put(formId, new PostEntry(origin, body == null ? new byte[0] : body.clone()));
    postGuardUntil = System.nanoTime() + 10_000_000_000L;
    for (Conn c : SOCKS_OPEN) {
      // Close HTTP/2 SOCKS5 sockets already connected to the POST's target host:port synchronously so WebKit opens
      // a fresh connection into PageReader rather than racing X-Apksim-Post onto an open H2 pipe; retire all others.
      if (c.two && target.equals(c.reached)) c.close();
      else c.retire();
    }
  }

  private static String postTarget(String origin) {
    boolean https = origin.startsWith("https://");
    String hostPort = origin.substring(origin.indexOf("://") + 3);
    if (hostPort.startsWith("[")) {
      int close = hostPort.indexOf(']');
      String h = hostPort.substring(1, close);
      String p = close + 1 < hostPort.length() && hostPort.charAt(close + 1) == ':' ? hostPort.substring(close + 2) : (https ? "443" : "80");
      return h + ":" + p;
    }
    int colon = hostPort.lastIndexOf(':');
    return colon > 0 ? hostPort : hostPort + (https ? ":443" : ":80");
  }

  /** Drops any pending armed POST bodies, e.g. on Mac.reset() between tests. */
  public static void clearPosts() {
    POSTS.clear();
    postGuardUntil = 0;
  }

  static boolean hasPosts() {
    if (!POSTS.isEmpty()) return true;
    long until = postGuardUntil;
    return until != 0 && System.nanoTime() - until < 0;
  }

  /** Consumes an armed POST body once if `header` proves knowledge of `expectedPassword` and `requestUrl`'s origin matches. */
  static byte[] takePost(String header, String expectedPassword, String requestUrl) {
    if (header == null || expectedPassword == null || requestUrl == null) return null;
    int colon = header.indexOf(':');
    if (colon <= 0) return null;
    String pass = header.substring(0, colon);
    if (!MessageDigest.isEqual(pass.getBytes(StandardCharsets.ISO_8859_1), expectedPassword.getBytes(StandardCharsets.ISO_8859_1))) {
      return null;
    }
    long formId;
    try {
      formId = Long.parseLong(header.substring(colon + 1));
    } catch (NumberFormatException e) {
      return null;
    }
    PostEntry entry = POSTS.get(formId);
    if (entry == null || !entry.origin().equals(postOrigin(requestUrl))) return null;
    return POSTS.remove(formId, entry) ? entry.body() : null;
  }

  private static String postOrigin(String url) {
    if (url == null) return null;
    int sep = url.indexOf("://");
    if (sep <= 0) return null;
    String scheme = url.substring(0, sep).toLowerCase(Locale.ROOT);
    int rest = sep + 3;
    int end = url.length();
    for (int i = rest; i < url.length(); i++) {
      char ch = url.charAt(i);
      if (ch == '/' || ch == '?' || ch == '#') {
        end = i;
        break;
      }
    }
    String auth = url.substring(rest, end);
    int at = auth.lastIndexOf('@');
    String hostPort = at >= 0 ? auth.substring(at + 1) : auth;
    String host = hostPort;
    String port = "";
    if (hostPort.startsWith("[")) {
      int close = hostPort.indexOf(']');
      if (close > 0) {
        host = hostPort.substring(0, close + 1).toLowerCase(Locale.ROOT);
        if (close + 1 < hostPort.length() && hostPort.charAt(close + 1) == ':') port = hostPort.substring(close + 2);
      }
    } else {
      int c = hostPort.lastIndexOf(':');
      if (c > 0 && hostPort.substring(c + 1).matches("[0-9]+")) {
        host = hostPort.substring(0, c);
        port = hostPort.substring(c + 1);
      }
      host = name(host);
      try {
        host = java.net.IDN.toASCII(host).toLowerCase(Locale.ROOT);
      } catch (IllegalArgumentException ignored) {
      }
      host = name(host);
    }
    if (host.isEmpty()) return null;
    if ((scheme.equals("http") && port.equals("80")) || (scheme.equals("https") && port.equals("443"))) port = "";
    return scheme + "://" + host + (port.isEmpty() ? "" : ":" + port);
  }

  /** Whether requests to `host` are asked about: not where WebKit goes by itself, or where a page's TLS is not ours. */
  public boolean asks(String host, boolean tls) {
    String h = name(host);
    InetAddress a = literal(h);
    try {
      return asker != null && !h.equals("localhost") && !(a instanceof java.net.Inet6Address) && !(a != null && thisMac(a)) && !relays(false, h, Net.route(h)) && !(tls && a == null && !nameable(h));
    } catch (IOException e) {
      return true;
    }
  }

  private boolean relays(boolean socks, String host, Net.Route route) {
    return mayRelay(socks, route) && (refusing.containsKey(host) || untouched.test(host));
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
  static final class Conn {
    /** Null: {@link PageFetch}'s, which has the page's request already. */
    final Socket client;
    /** It may go to this Mac, which a page reaches without the proxy. */
    boolean here;
    /** Connected through SOCKS5 (Linux WebKitGTK) rather than HTTP CONNECT (macOS WKWebView). */
    boolean socks;
    /** The store that made this CONNECT. Default and SOCKS5 use zero. */
    long profile;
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
    /** Its bytes are carried unread, though they could be read; and it is a WebSocket's, which its page keeps. */
    volatile boolean piped, socket;
    /** The page speaks HTTP/2 on it. */
    volatile boolean two;
    /** From before the app was asked about requests. */
    private volatile boolean retired;
    /** The page's word was the last. */
    private volatile boolean pageLast;
    /** A request on a retired connection, which is no pipe any more. */
    private volatile byte[] over;
    /** What an HTTP/2 server says to the page. */
    private volatile Frames frames;

    void retire() {
      retired = true;
      Frames f = frames;
      if (f != null) Thread.ofVirtual().name("apksim-webview-conn").start(f::goAway);  // the page may take nothing just now, and this is the app's main thread
    }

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
      if (!closed && client != null) {
        try {
          client.setSoLinger(true, 0);
        } catch (IOException e) {
          // gone already
        }
      }
      close();
    }
  }

  static void quiet(Closeable s) {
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
      if (c.socks) SOCKS_OPEN.remove(c);
      open.remove(c);
      c.close();
    }
  }

  /** What a CONNECT (macOS) or SOCKS5 request (Linux) with the password asks for; null when there is none (answered here). */
  private String target(Conn c) throws IOException {
    InputStream raw = c.client.getInputStream();
    OutputStream out = c.client.getOutputStream();
    int firstByte = raw.read();
    if (firstByte < 0) return null;
    if (firstByte == 0x05) return socks5Target(c, raw, out);
    PushbackInputStream in = new PushbackInputStream(raw, 1);
    in.unread(firstByte);
    for (boolean again = false; ; again = true) {
      String first = DeviceProxy.line(in, 2048);
      if (first == null) return null;
      String[] p = first.split(" ");
      if (p.length != 3 || !p[0].equals("CONNECT") || !p[2].startsWith("HTTP/1.")) {
        reply(out, "405 Method Not Allowed", "Allow: CONNECT\r\nConnection: close");
        return null;
      }
      if (admitted(c, DeviceProxy.headers(in))) return p[1];
      reply(out, "407 Proxy Authentication Required", "Proxy-Authenticate: Basic realm=\"apksim\"" + (again ? "\r\nConnection: close" : ""));
      if (again) return null;
    }
  }

  /** RFC 1928 + RFC 1929 SOCKS5 handshake with username/password authentication. */
  private String socks5Target(Conn c, InputStream in, OutputStream out) throws IOException {
    int nMethods = in.read();
    if (nMethods < 0) return null;
    byte[] methods = in.readNBytes(nMethods);
    if (methods.length != nMethods) return null;
    boolean hasAuth = false;
    for (byte m : methods) if (m == 0x02) hasAuth = true;
    if (!hasAuth) {
      out.write(new byte[] {0x05, (byte) 0xff});
      out.flush();
      return null;
    }
    out.write(new byte[] {0x05, 0x02});
    out.flush();
    int authVer = in.read();
    int ulen = in.read();
    if (authVer != 0x01 || ulen < 0) return null;
    byte[] ub = in.readNBytes(ulen);
    int plen = in.read();
    if (ub.length != ulen || plen < 0) return null;
    byte[] pb = in.readNBytes(plen);
    if (pb.length != plen) return null;
    boolean ok = MessageDigest.isEqual(ub, user.getBytes(StandardCharsets.ISO_8859_1))
        && MessageDigest.isEqual(pb, password.getBytes(StandardCharsets.ISO_8859_1));
    out.write(new byte[] {0x01, (byte) (ok ? 0x00 : 0x01)});
    out.flush();
    if (!ok) return null;
    byte[] hdr = in.readNBytes(4);
    if (hdr.length != 4 || hdr[0] != 0x05 || hdr[1] != 0x01) {
      out.write(new byte[] {0x05, 0x07, 0x00, 0x01, 0, 0, 0, 0, 0, 0});
      out.flush();
      return null;
    }
    String host;
    switch (hdr[3]) {
      case 0x01 -> {
        byte[] b = in.readNBytes(4);
        if (b.length != 4) return null;
        host = InetAddress.getByAddress(b).getHostAddress();
      }
      case 0x03 -> {
        int len = in.read();
        if (len <= 0) return null;
        byte[] b = in.readNBytes(len);
        if (b.length != len) return null;
        host = new String(b, StandardCharsets.ISO_8859_1);
      }
      case 0x04 -> {
        byte[] b = in.readNBytes(16);
        if (b.length != 16) return null;
        host = InetAddress.getByAddress(b).getHostAddress();
      }
      default -> {
        out.write(new byte[] {0x05, 0x08, 0x00, 0x01, 0, 0, 0, 0, 0, 0});
        out.flush();
        return null;
      }
    }
    byte[] pb2 = in.readNBytes(2);
    if (pb2.length != 2) return null;
    int port = ((pb2[0] & 0xff) << 8) | (pb2[1] & 0xff);
    c.socks = true;
    SOCKS_OPEN.add(c);
    return host + ":" + port;
  }

  private boolean admitted(Conn c, List<String> headers) {
    for (String h : headers) {
      if (!h.regionMatches(true, 0, "Proxy-Authorization:", 0, 20)) continue;
      String v = h.substring(20).strip();
      if (!v.regionMatches(true, 0, "Basic ", 0, 6)) continue;
      try {
        byte[] given = Base64.getDecoder().decode(v.substring(6).strip());
        if (MessageDigest.isEqual(given, basic)) return true;
        // webview.m prefixes a named store's numeric id and a dash to the full username.
        int prefix = given.length - basic.length;
        if (prefix < 2 || prefix > 20 || given[prefix - 1] != '-') continue;
        if (!MessageDigest.isEqual(Arrays.copyOfRange(given, prefix, given.length), basic)) continue;
        long id = Long.parseLong(new String(given, 0, prefix - 1, StandardCharsets.US_ASCII));
        if (id <= 0) continue;
        c.profile = id;
        return true;
      } catch (IllegalArgumentException ignored) {
        // Invalid Base64 or store id.
      }
    }
    return false;
  }

  private static void reply(OutputStream out, String status, String headers) throws IOException {
    out.write(("HTTP/1.1 " + status + "\r\nContent-Length: 0\r\n" + headers + "\r\n\r\n").getBytes(StandardCharsets.ISO_8859_1));
    out.flush();
  }

  /** The reason in the answer is for a person with a trace: WebKit tells nobody, hence {@link #failure}. */
  private static void refuse(Conn c, String why) throws IOException {
    if (c.socks) {
      c.client.getOutputStream().write(new byte[] {0x05, 0x04, 0x00, 0x01, 0, 0, 0, 0, 0, 0});
      c.client.getOutputStream().flush();
    } else {
      reply(c.client.getOutputStream(), "502 Bad Gateway", "Connection: close\r\nX-Apksim-Error: " + why.replaceAll("[\\r\\n]+", " "));
    }
  }

  private static void established(Conn c) throws IOException {
    OutputStream out = c.client.getOutputStream();
    if (c.socks) out.write(new byte[] {0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0});
    else out.write("HTTP/1.1 200 Connection established\r\n\r\n".getBytes(StandardCharsets.US_ASCII));
    out.flush();
  }

  private void connect(Conn c, String target) throws IOException {
    // The last colon: WebKit writes an IPv6 address without brackets.
    int colon = target.lastIndexOf(':');
    String host = name(target.substring(0, Math.max(0, colon))), digits = target.substring(colon + 1);
    int port = digits.matches("[0-9]{1,5}") ? Integer.parseInt(digits) : 0;
    if (!host.matches(DeviceProxy.HOST) || port < 1 || port > 65535) {
      if (c.socks) {
        c.client.getOutputStream().write(new byte[] {0x05, 0x01, 0x00, 0x01, 0, 0, 0, 0, 0, 0});
        c.client.getOutputStream().flush();
      } else {
        reply(c.client.getOutputStream(), "400 Bad Request", "Connection: close");
      }
      return;
    }
    Net.Route route = Net.route(host);
    InetAddress literal = literal(host);
    Way way = new Way(host, port, false, route, literal);
    boolean nameable = literal != null || nameable(host), only = relays(c.socks, host, route), relays = only || !nameable && mayRelay(c.socks, route);
    boolean intercept = asker != null && (c.socks || !(literal != null && thisMac(literal)));
    if (c.socks && noNetwork && !intercept) {
      boolean answered = Net.hostMap.containsKey(host) || Net.mode == Net.Mode.REPLAY && Net.fetched == null;
      boolean loopback = host.equals("localhost") || literal != null && literal.isLoopbackAddress();
      if (!answered && loopback) {
        // Under --no-network on Linux (SOCKS5), plain HTTP to loopback goes through PageReader (so X-Apksim-*
        // headers are stripped and postUrl works), while TLS to loopback is blocked before connecting.
        established(c);
        c.due = 0;
        byte[] peek = new byte[1 << 14];
        int n = c.client.getInputStream().read(peek);
        if (n < 0) return;
        peek = Arrays.copyOf(peek, n);
        if (peek[0] == 0x16) {
          failed(host, port, route, Reason.BLOCKED, "no network (--no-network): TLS to " + host);
          c.reset();
          return;
        }
        new PageReader(this, c, c.client, peek, way).run();
        return;
      }
    }
    if ((intercept || (c.socks && hasPosts())) && !only) {
      read(c, way, nameable);
      return;
    }
    Socket raw;
    try {
      raw = connected(c, way, null);
    } catch (IOException e) {
      refuse(c, String.valueOf(e.getMessage()));
      return;
    }
    established(c);
    c.due = 0;  // the page may keep it for later
    c.piped = !relays;
    if (relays) {
      relay(c, raw, way, nameable, new byte[0]);
      return;
    }
    byte[] first = first(c, raw);
    if (first == null) return;
    if (c.socks && first.length == 0) {
      // Never fall through to raw piping if the server spoke before the client on a SOCKS5 connection,
      // because WebKitGTK ignores TLS errors and relies on PageProxy to verify any TLS handshake.
      c.reset();
      return;
    }
    if (first.length == 0 || first[0] != 0x16) {
      succeeded(c, host, port);
      piped(c, c.client, raw, first, way);
    } else if (nameable) {
      tls(c, raw, host, port, route, first);
    } else {
      failed(host, port, route, Reason.TLS, "Java's TLS takes no name like " + host + ", so nothing can stand in for the server there");
      c.reset();
    }
  }

  private void relay(Conn c, Socket raw, Way way, boolean nameable, byte[] first) throws IOException {
    if (Tap.on && said.add(way.host)) Net.log("network: pages' TLS to " + way.host + " is carried untouched ("
        + (nameable ? "only its own certificate is accepted there" : "Java's TLS takes no such name") + "): not recorded");
    succeeded(c, way.host, way.port);
    pipe(c, c.client, raw, first);
  }

  /**
   * A connection to where `way` leads, or why there is none, which {@link #failure} has then. `tls`: whether TLS will be
   * spoken on it, null before the page has said anything.
   */
  private Socket connected(Conn c, Way way, Boolean tls) throws IOException {
    String host = way.host;
    int port = way.port;
    boolean local = host.equals("localhost") || host.endsWith(".localhost");
    // A recording that is still being filled (--network-unmatched fetch:) asks real servers, after a lookup.
    boolean answered = Net.hostMap.containsKey(host) || Net.mode == Net.Mode.REPLAY && (!noNetwork || Net.fetched == null);
    String no;
    if (c.socks) {
      boolean plainLoopback = !way.tls && (host.equals("localhost") || way.literal != null && way.literal.isLoopbackAddress());
      boolean subLocal = host.endsWith(".localhost");
      no = noServer ? "the app has no INTERNET permission"
          : noNetwork && !answered && !plainLoopback && !subLocal
              ? "no network (--no-network): " + host + " is neither a --network-host nor in a recording"
          : null;
    } else {
      no = !c.here && way.literal != null && thisMac(way.literal) ? host + " is this Mac, which a page reaches without a proxy"
          : noServer ? "the app has no INTERNET permission"
          : noNetwork && !local && !answered ? "no network (--no-network): " + host + " is neither a --network-host nor in a recording" : null;
    }
    if (no != null) {
      failed(host, port, way.route, Reason.BLOCKED, no);
      throw new IOException(no);
    }
    Failure just = c.client == null ? null : justFailed(host, port, way.route);  // WebKit does not try again what PageFetch asks
    if (just != null) throw new IOException(just.message);
    c.within(setupMs);
    c.reaching = true;
    try {
      InetSocketAddress through = local || answered ? null : jvmProxy(way, tls);
      if (through != null) {
        // The proxy may be on this machine, which stays in reach.
        if (Net.offline()) throw new ConnectException("failed to connect to " + host + " (port " + port + "): connect failed: ENETUNREACH (Network is unreachable)");
        Socket raw = tunnel(c, through, way);
        c.reaching = false;
        return raw;
      }
      List<InetSocketAddress> at = new ArrayList<>();
      // Neither is looked up: the first is this Mac by definition, the engine knows where the second goes.
      if (local) {
        at.add(new InetSocketAddress(InetAddress.getByAddress(host, new byte[] {127, 0, 0, 1}), port));
        if (c.here) at.add(new InetSocketAddress(InetAddress.getByAddress(host, new byte[] {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1}), port));  // some servers have that one alone
      } else if (answered) at.add(InetSocketAddress.createUnresolved(host, port));
      else for (InetAddress a : way.literal != null ? new InetAddress[] {way.literal} : InetAddress.getAllByName(host)) at.add(new InetSocketAddress(a, port));
      Socket raw = reach(c, at);
      c.reaching = false;
      return raw;
    } catch (IOException e) {
      failed(c, host, port, way.route, e);
      throw e;
    }
  }

  // ------------------------------------------------------------------ requests the app is asked about

  /** The page is answered before any server is: the app may have something for a host that is not there. */
  private void read(Conn c, Way way, boolean nameable) throws IOException {
    established(c);
    c.due = 0;
    byte[] first = new byte[1 << 14];
    int n = c.client.getInputStream().read(first);
    if (n < 0) return;
    first = Arrays.copyOf(first, n);
    if (first[0] != 0x16) {
      new PageReader(this, c, c.client, first, way).run();
      return;
    }
    if (!nameable && mayRelay(c.socks, way.route)) {
      Socket raw;
      try {
        raw = connected(c, way, true);
      } catch (IOException e) {
        c.reset();
        return;
      }
      relay(c, raw, way, false, first);
      return;
    }
    if (!nameable) {
      failed(way.host, way.port, way.route, Reason.TLS, "Java's TLS takes no name like " + way.host + ", so nothing can stand in for the server there");
      c.reset();
      return;
    }
    SSLSocket page = page(c, way, first, offered -> offered.contains("http/1.1") ? "http/1.1" : "");
    if (page != null) new PageReader(this, c, page, new byte[0], new Way(way.host, way.port, true, way.route, way.literal)).run();
  }

  /** The server of a request the app leaves to it, whoever that is by its certificate. */
  Socket reach(Conn c, Way way) throws IOException {
    if (c.client == null) {
      open.add(c);
      if (way.tls && way.literal == null && !nameable(way.host)) {
        String no = "Java's TLS takes no name like " + way.host;
        failed(way.host, way.port, way.route, Reason.TLS, no);
        ends(c);
        throw new IOException(no);
      }
      Thread.ofVirtual().name("apksim-webview-conn").start(() -> watch(c));
    }
    Socket raw = connected(c, way, way.tls);
    Socket up = way.tls ? verified(c, raw, way, "http/1.1") : raw;
    c.due = 0;
    succeeded(c, way.host, way.port);
    return up;
  }

  /** `accept` may be waiting for a page without looking at the time. */
  private void watch(Conn c) {
    for (long due; !c.closed() && (due = c.due) != 0; ) {
      long left = due - System.nanoTime();
      if (left <= 0) {
        c.giveUp();
        return;
      }
      // A connect can become a TLS handshake, with a shorter deadline, while we sleep.
      Conditions.sleep(Math.clamp(left / 1_000_000, 1, 250));
    }
  }

  void ends(Conn c) {
    open.remove(c);
    c.close();
  }

  /** A server that was there ended the connection, or said nothing that could be read. */
  void lost(Conn c, Way way, IOException e) {
    failed(c, way.host, way.port, way.route, e);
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

  /**
   * The proxy this JVM was given for such a request (`--jvm -Dhttps.proxyHost=...`, `http.` for one in the clear), or null:
   * the app's own requests go through it, and in a sandbox it may be the only way out, where no name can be looked up.
   */
  static InetSocketAddress jvmProxy(Way way, Boolean tls) throws IOException {
    // A tunnel's first bytes, which say whether it is TLS, come after the server is connected to: till then the port says.
    String p = (tls != null ? tls : way.port != 80) ? "https" : "http", host = System.getProperty(p + ".proxyHost", "");
    if (host.isEmpty() && tls == null && way.port != 80 && way.port != 443) host = System.getProperty((p = "http") + ".proxyHost", "");
    if (host.isEmpty() || way.literal != null && thisMac(way.literal)) return null;
    for (String not : System.getProperty("http.nonProxyHosts", "").toLowerCase(Locale.ROOT).split("\\|")) {  // for both, as in the JDK
      not = not.replaceAll("^\\[|\\]$", "");  // an IPv6 address, which `way` has without them
      if (!not.isEmpty() && way.host.matches(java.util.regex.Pattern.quote(not).replace("*", "\\E.*\\Q"))) return null;
    }
    return new InetSocketAddress(host, Integer.getInteger(p + ".proxyPort", p.equals("https") ? 443 : 80));
  }

  /** A connection to where `way` leads by a CONNECT to `through`, which looks the name up. */
  private static Socket tunnel(Conn c, InetSocketAddress through, Way way) throws IOException {
    Socket s = reach(c, List.of(through));
    try {
      String to = (way.literal instanceof java.net.Inet6Address ? "[" + way.literal.getHostAddress() + "]" : way.host) + ":" + way.port;
      s.getOutputStream().write(("CONNECT " + to + " HTTP/1.1\r\nHost: " + to + "\r\n\r\n").getBytes(StandardCharsets.ISO_8859_1));
      InputStream in = s.getInputStream();
      String status = Net.readLine(in);
      if (status == null) throw new SocketException("the proxy " + through + " closed the connection");
      if (!status.matches("HTTP/1\\.[01] 2\\d\\d.*")) throw new ConnectException("the proxy " + through + " did not connect to " + to + ": " + status);
      int lines = 0;
      for (String l; (l = Net.readLine(in)) != null && !l.isEmpty(); ) if (++lines > 100) throw new SocketException("the proxy's answer has no end");
      return s;
    } catch (IOException e) {
      quiet(s);
      throw e;
    }
  }

  /** Whether a connection may be carried without anything here reading it. Never on Linux SOCKS5, where WebKit ignores TLS errors and relies on this proxy to verify certificates. */
  private boolean mayRelay(boolean socks, Net.Route route) {
    return !socks && !noNetwork && !noServer && route != Net.Route.MITM;
  }

  /** The page's TLS ends here, once the server has shown who it is and which protocol it takes of those the page offers. */
  private void tls(Conn c, Socket raw, String host, int port, Net.Route route, byte[] first) throws IOException {
    c.within(handshakeMs);
    InputStream in = c.client.getInputStream();
    byte[] hello = atLeast(5, first, in);
    int length = (hello[3] & 0xff) << 8 | hello[4] & 0xff;
    if (length > 18_432) return;  // no TLS record is longer
    hello = atLeast(5 + length, hello, in);
    Way way = new Way(host, port, true, route, null);
    String[] protocols;
    try {
      protocols = DeviceProxy.Hello.parse(hello).alpn().stream().filter(a -> a.matches("[!-~]+")).toArray(String[]::new);
    } catch (Exception e) {
      failed(c, host, port, route, new SSLException(e));
      c.reset();
      return;
    }
    SSLSocket up;
    try {
      up = verified(c, raw, way, protocols);
    } catch (IOException e) {
      c.reset();
      return;
    }
    String agreed = up.getApplicationProtocol();
    SSLSocket page = page(c, way, hello, offered -> agreed == null ? "" : agreed);
    if (page == null) return;
    succeeded(c, host, port);
    c.two = "h2".equals(agreed);
    if (c.two) {
      c.frames = new Frames(page);
      if (c.retired) c.frames.goAway();
    }
    piped(c, page, up, new byte[0], new Way(host, port, true, route, literal(host)));
  }

  /** A pipe, until the app is to be asked about what comes next on it. */
  private void piped(Conn c, Socket page, Socket up, byte[] first, Way way) throws IOException {
    pipe(c, page, up, first);
    byte[] over = c.over;
    if (over == null) return;
    c.over = null;  // a WebSocket's may be a pipe again
    c.piped = false;
    new PageReader(this, c, page, over, way).run();
  }

  /** An HTTP/2 server's frames on their way to the page, to put one of ours between two. */
  static final class Frames {
    private static final int GOAWAY = 7;
    private final Socket page;
    private final byte[] head = new byte[9];
    private int have;  // of the next frame's head
    private long left;  // of the frame that is on its way
    private boolean wanted, said;
    private boolean more;  // headers go on in the next frame, before which there may be no other

    Frames(Socket page) {
      this.page = page;
    }

    /** No new streams, for whatever number: those there are go on. The page opens another connection for the next. */
    synchronized void goAway() {
      wanted = true;
      try {
        between();
      } catch (IOException e) {
        // it has ended, which its own threads see
      }
    }

    synchronized void write(byte[] b, int n) throws IOException {
      OutputStream out = page.getOutputStream();
      int from = 0;
      for (int at = 0; at < n; ) {
        if (left > 0) {
          int m = (int) Math.min(left, n - at);
          left -= m;
          at += m;
        } else {
          head[have++] = b[at++];
          if (have < head.length) continue;
          have = 0;
          left = (head[0] & 0xff) << 16 | (head[1] & 0xff) << 8 | head[2] & 0xff;
          began = true;
          if (head[3] == 1 || head[3] == 5 || head[3] == 9) more = (head[4] & 4) == 0;  // HEADERS, PUSH_PROMISE, CONTINUATION; END_HEADERS
        }
        if (wanted && !said && !more && left == 0 && have == 0) {
          out.write(b, from, at - from);
          from = at;
          between();
        }
      }
      out.write(b, from, n - from);
      out.flush();
    }

    private boolean began;  // the server's SETTINGS come first

    private void between() throws IOException {
      if (said || !began || more || left > 0 || have > 0) return;
      said = true;
      page.getOutputStream().write(new byte[] {0, 0, 8, GOAWAY, 0, 0, 0, 0, 0, 0x7f, -1, -1, -1, 0, 0, 0, 0});
      page.getOutputStream().flush();
    }
  }

  /** TLS with the server, which has shown who it is then. */
  private SSLSocket verified(Conn c, Socket raw, Way way, String... protocols) throws IOException {
    c.within(handshakeMs);
    c.reaching = true;
    try {
      SSLSocket up = (SSLSocket) Net.createSocket(NetEngine.upstreamTls(), raw, way.host, way.port, true);
      SSLParameters p = up.getSSLParameters();
      p.setApplicationProtocols(protocols);
      p.setEndpointIdentificationAlgorithm("HTTPS");
      up.setSSLParameters(p);
      up.startHandshake();
      c.reaching = false;
      return up;
    } catch (Exception | LinkageError e) {
      IOException why = e instanceof IOException io ? io : new SSLException(e);
      failed(c, way.host, way.port, way.route, why);
      throw why;
    }
  }

  /** TLS with the page, by a certificate of ours. `hello`: what it said first. Null: it did not take that. */
  private SSLSocket page(Conn c, Way way, byte[] hello, java.util.function.Function<List<String>, String> protocol) throws IOException {
    c.within(handshakeMs);
    SSLSocket page = (SSLSocket) context().getSocketFactory().createSocket(c.client, new ByteArrayInputStream(hello), true);
    names.put(page, way.host);
    try {
      page.setHandshakeApplicationProtocolSelector((s, offered) -> protocol.apply(offered));
      page.startHandshake();
    } catch (IOException e) {
      if (!c.closed()) leafRefused(c, way.host, way.port, way.route, String.valueOf(e.getMessage()));
      return null;
    } finally {
      names.remove(page);
    }
    hungUp.remove(way.host);
    c.due = 0;
    return page;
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
    boolean alert = why.contains("Received fatal alert"), relay = mayRelay(c.socks, route);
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
    pipe(c, page, up, first, page.getInputStream(), Net.inputStream(up));
  }

  static void pipe(Conn c, Socket page, Socket up, byte[] first, InputStream fromPage, InputStream fromServer) throws IOException {
    c.due = 0;
    OutputStream toPage = page.getOutputStream(), toServer = Net.outputStream(up);
    Thread asking = Thread.ofVirtual().name("apksim-webview-conn").start(() -> {
      try {
        byte[] b = new byte[1 << 14];
        System.arraycopy(first, 0, b, 0, first.length);
        for (int n = first.length > 0 ? first.length : fromPage.read(b); n >= 0; n = fromPage.read(b)) {
          if (c.piped && !c.socket) {
            if (c.retired && !c.two && !c.pageLast) {  // what comes after an answer is a request
              c.over = Arrays.copyOf(b, n);
              quiet(up);
              return;
            }
            c.socket = !c.two && new String(b, 0, n, StandardCharsets.ISO_8859_1).toLowerCase(Locale.ROOT).contains("upgrade: websocket");
          }
          c.within(stuckMs);
          // A reply can arrive before write returns. Mark each direction before its peer can answer.
          c.pageLast = true;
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
        c.pageLast = false;
        if (c.frames != null) {
          c.frames.write(b, n);
        } else {
          toPage.write(b, 0, n);
          toPage.flush();
        }
        if (c.asked) c.within(quietMs);
      }
      if (c.over != null) return;
      page.shutdownOutput();
      // Closed at once, what the page has not read yet could be lost.
      asking.join(Duration.ofSeconds(2));
    } catch (IOException e) {
      if (c.over == null) c.reset();
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    } finally {
      // The tap hears of the end from this stream: stuck on the page, this thread was not reading it.
      if (c.over == null) c.close();
      quiet(fromServer);
    }
  }

  // ------------------------------------------------------------------ hosts

  /** A host as everything here names it: lower case, no brackets, no dot at the end. */
  static String name(String host) {
    String h = host.toLowerCase(Locale.ROOT);
    if (h.startsWith("[") && h.endsWith("]")) h = h.substring(1, h.length() - 1);
    return h.endsWith(".") ? h.substring(0, h.length() - 1) : h;
  }

  static InetAddress literal(String host) {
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
