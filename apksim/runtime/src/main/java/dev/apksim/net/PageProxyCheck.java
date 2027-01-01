package dev.apksim.net;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.PrintStream;
import java.lang.management.ManagementFactory;
import java.net.Authenticator;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.NetworkInterface;
import java.net.PasswordAuthentication;
import java.net.ProxySelector;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.net.http.WebSocket;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.security.PublicKey;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CompletionStage;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.BooleanSupplier;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509TrustManager;

/**
 * The page proxy without WebKit or Android (issue 916, scripts/check-page-proxy.sh): {@link PageProxy} driven by the
 * JDK's HTTP client and by plain sockets, as WebKit drives it, against servers on this machine. A client "of the page"
 * takes a certificate by its key alone, as WebKit's caller will. Eight runs, each a process of its own as an app is:
 *
 * <ul>
 * <li>`live`: nothing on. `-Dapksim.netCheckLoopback=true` makes loopback count as remote, so NAME.localhost is a
 *     server's name that needs no DNS.
 * <li>`record DIR` and `replay DIR`: what the first run records answers the second, where no server runs.
 * <li>`asked` and `answered`: with an app that answers requests itself, and one without the INTERNET permission too.
 * <li>`fetched`: {@link PageFetch}, for requests that come here without a connection of the page's.
 * <li>`proxied DIR`: with a proxy of the JVM's on this machine, loopback being loopback: rules, conditions, offline and a
 *     recording go by the host a page asks for.
 * <li>`nonetwork`: as under --no-network, loopback being loopback.
 * </ul>
 */
final class PageProxyCheck {
  private PageProxyCheck() {}

  private static int failures;
  private static PageProxy proxy;
  private static DeviceCa servers, stranger;
  private static final ByteArrayOutputStream log = new ByteArrayOutputStream();
  /** A name no resolver can look up (a label has 63 letters at most), so what reaches it made no lookup; and none leaves this machine. */
  private static final String NO_LOOKUP = "x".repeat(64);

  private static void check(boolean ok, String what) {
    System.out.println((ok ? "ok   " : "FAIL ") + what);
    if (!ok) failures++;
  }

  interface Call {
    String get() throws Exception;
  }

  /** What `c` gives, or its exception as text: a failure is one line, and the run goes on. */
  private static String got(Call c) {
    try {
      return c.get();
    } catch (Exception e) {
      return e.toString();
    }
  }

  private static void same(String want, Call c, String what) {
    String have = got(c);
    check(want.equals(have), what + ": " + (have.length() > 200 ? have.substring(0, 200) : have));
  }

  private static boolean soon(BooleanSupplier b, long ms) throws InterruptedException {
    long until = System.nanoTime() + ms * 1_000_000;
    while (!b.getAsBoolean()) {
      if (System.nanoTime() > until) return false;
      Thread.sleep(20);
    }
    return true;
  }

  public static void main(String[] args) throws Exception {
    PrintStream err = System.err;
    System.setErr(new PrintStream(new OutputStream() {
      @Override
      public synchronized void write(int b) {
        log.write(b);
        err.write(b);
      }
    }, true));
    servers = DeviceCa.inMemory();
    stranger = DeviceCa.inMemory();
    Net.trustInline = servers.pem().getBytes(StandardCharsets.US_ASCII);
    PageProxy.headMs = 1000;
    PageProxy.handshakeMs = 1500;
    PageProxy.quietMs = 1000;
    PageProxy.stuckMs = 2000;
    PageProxy.sweepMs = 200;
    switch (args[0]) {
      case "live" -> live();
      case "record" -> record(Path.of(args[1]));
      case "replay" -> replay(Path.of(args[1]));
      case "nonetwork" -> noNetwork();
      case "proxied" -> proxied(Path.of(args[1]));
      case "asked" -> asked();
      case "answered" -> answered();
      case "fetched" -> fetched();
      default -> throw new IllegalArgumentException(args[0]);
    }
    String said = log.toString(StandardCharsets.UTF_8);
    check(!said.contains(proxy.password()) && !said.contains(basic(proxy.password())), "the password is in no log line");
    System.out.println(failures == 0 ? "page proxy, " + args[0] + ": all ok" : "page proxy, " + args[0] + ": " + failures + " FAILED");
    System.exit(failures == 0 ? 0 : 1);
  }

  // ------------------------------------------------------------------ the runs

  private static void live() throws Exception {
    Net.configure();
    proxy = PageProxy.start(false, false, h -> h.equals("hsts.localhost"));
    check(proxy == PageProxy.start(true, false, h -> true), "a second start is the same proxy");
    int h1 = tls(servers, "h1.localhost", null, PageProxyCheck::http1), h2 = tls(servers, "h2.localhost", "h2", (s, in, out) -> H2RuleCheck.serve(s));
    int plain = serve(PageProxyCheck::http1);
    HttpClient page = page(proxy.leafKey());

    System.out.println("== the password");
    try (Socket s = new Socket(InetAddress.getLoopbackAddress(), proxy.port())) {
      s.setSoTimeout(5000);
      same("HTTP/1.1 407 Proxy Authentication Required", () -> ask(s, "CONNECT h1.localhost:" + plain + " HTTP/1.1\r\n"), "no password");
      same("HTTP/1.1 200 Connection established", () -> ask(s, connect("h1.localhost:" + plain, proxy.password())), "then the password, on the same connection");
      same("200 /a", () -> http(s, "/a"), "and the server answers");
    }
    try (Socket s = new Socket(InetAddress.getLoopbackAddress(), proxy.port())) {
      s.setSoTimeout(5000);
      same("HTTP/1.1 407 Proxy Authentication Required", () -> ask(s, connect("h1.localhost:" + plain, "0" + proxy.password().substring(1) + "x")), "a wrong password");
      same("HTTP/1.1 407 Proxy Authentication Required", () -> ask(s, connect("h1.localhost:" + plain, "")), "a second one");
      check(s.getInputStream().read() < 0, "and the connection is over");
    }
    try (Socket s = new Socket(InetAddress.getLoopbackAddress(), proxy.port())) {
      s.setSoTimeout(5000);
      same("HTTP/1.1 405 Method Not Allowed", () -> ask(s, "GET http://h1.localhost:" + plain + "/a HTTP/1.1\r\nProxy-Authorization: Basic " + basic(proxy.password()) + "\r\n"), "anything but CONNECT");
    }

    try (Socket s = new Socket(InetAddress.getLoopbackAddress(), proxy.port())) {
      s.setSoTimeout(5000);
      String target = "h1.localhost:" + plain;
      same("HTTP/1.1 407 Proxy Authentication Required", () -> ask(s, connect(target, "7-" + proxy.user(), "wrong")), "a profile still needs the password");
      same("HTTP/1.1 200 Connection established", () -> ask(s, connect(target, "7-" + proxy.user(), proxy.password())), "a named store on the same proxy");
      same("200 /named", () -> http(s, "/named"), "the named store reaches the server");
    }

    System.out.println("== a proxy of the JVM's");
    int proxied = tls(servers, "proxied.test", null, PageProxyCheck::http1);
    List<String> asked = Collections.synchronizedList(new ArrayList<>());
    Handler asks = (s, in, out) -> {
      String to = Net.readLine(in).split(" ")[1];
      while (!Net.readLine(in).isEmpty()) {}
      asked.add(to);
      if (to.startsWith("refused.")) {
        out.write("HTTP/1.1 403 Forbidden\r\n\r\n".getBytes(StandardCharsets.US_ASCII));
        return;
      }
      out.write("HTTP/1.1 200 OK\r\nVia: it\r\n\r\n".getBytes(StandardCharsets.US_ASCII));
      try (Socket up = new Socket(InetAddress.getLoopbackAddress(), to.startsWith("clear.") ? plain : proxied)) {
        Thread back = new Thread(() -> {
          try {
            up.getInputStream().transferTo(out);
          } catch (IOException e) {
            // over
          }
        });
        back.start();
        in.transferTo(up.getOutputStream());
      }
    };
    int upstream = serve(asks), inClear = serve((s, in, out) -> {
      asked.add("in the clear:");
      asks.serve(s, in, out);
    });
    String[] options = {"https.proxyHost", "https.proxyPort", "http.proxyHost", "http.proxyPort", "http.nonProxyHosts"};
    String[] values = {"127.0.0.1", "" + upstream, "127.0.0.1", "" + inClear, "*.direct.test|x.test|[2001:db8::1]|[2001:db8:1:*"};
    for (int i = 0; i < options.length; i++) System.setProperty(options[i], values[i]);
    try {
      same("200 HTTP_1_1 /p", () -> get(page, "https://proxied.test/p"), "a page's https through it, by name");
      try (Socket s = socksTunnel("clear.test", 80, proxy.user(), proxy.password())) {
        same("200 /p", () -> http(s, "/p"), "and http");
      }
      long t = System.nanoTime();
      check(got(() -> get(page, "https://refused.test/p")).contains("Exception") && proxy.failure("refused.test", 443, t).reason() == PageProxy.Reason.REFUSED,
          "one it refuses fails as refused: " + proxy.failure("refused.test", 443, t));
      check(asked.equals(List.of("proxied.test:443", "in the clear:", "clear.test:80", "refused.test:443")), "it was asked for " + asked);
      same("200 HTTP_1_1 /p", () -> get(page, "https://h1.localhost:" + h1 + "/p"), "not for this machine");
      check(got(() -> get(page, "https://a.direct.test/p")).contains("Exception"), "nor for a host of http.nonProxyHosts");
      check(asked.size() == 4, "which it never heard of: " + asked);
      check(jvmProxy("2001:db8::1") == null && jvmProxy("2001:db8:1::5") == null && jvmProxy("2001:db8::2") != null, "an IPv6 address there has brackets");
      InetAddress own = NetworkInterface.networkInterfaces().flatMap(NetworkInterface::inetAddresses)
          .filter(a -> a instanceof Inet4Address && !a.isLoopbackAddress()).findFirst().orElse(null);
      if (own != null) check(jvmProxy(own.getHostAddress()) == null, "nor for this machine's address in its network");
      asked.clear();
      same("200 /p", () -> fetched("http://clear.test:8080/p"), "http on another port");
      check(asked.equals(List.of("in the clear:", "clear.test:8080")), "goes through the proxy for http: " + asked);
      asked.clear();
      Net.command(new String[] {"network", "offline"});
      check(got(() -> get(page, "https://proxied.test/off")).contains("Exception") && asked.isEmpty(), "offline neither is asked");
      Net.command(new String[] {"network", "online"});
      same("200 HTTP_1_1 /on", () -> get(page, "https://proxied.test/on"), "and online again it is");
    } finally {
      for (String o : options) System.clearProperty(o);
    }

    System.out.println("== protocols");
    same("200 HTTP_1_1 /a", () -> get(page, "https://h1.localhost:" + h1 + "/a"), "https, a server without h2");
    same("200 HTTP_2 /b", () -> get(page, "https://h2.localhost:" + h2 + "/b"), "https, a server with h2");
    same("200 /c", () -> http(tunnel("h1.localhost:" + plain), "/c"), "plain http in a CONNECT");
    same("echo: hi", () -> socket(page, "wss://h1.localhost:" + h1 + "/ws"), "a WebSocket over TLS, both ways");
    same("echo: hi", () -> socket(page, "ws://h1.localhost:" + plain + "/ws"), "a WebSocket in the clear");
    byte[] big = new byte[3_000_000];
    new java.util.Random(1).nextBytes(big);
    same("200 " + sum(big), () -> post(page, "https://h1.localhost:" + h1 + "/sum", big), "3 MB up");
    same("200 " + sum(new byte[5_000_000]), () -> {
      HttpResponse<byte[]> r = page.send(request("https://h1.localhost:" + h1 + "/zeros"), HttpResponse.BodyHandlers.ofByteArray());
      return r.statusCode() + " " + sum(r.body());
    }, "5 MB down");
    events(page, "https://h1.localhost:" + h1 + "/sse");
    try (Socket s = tunnel("h1.localhost:" + plain)) {
      s.getOutputStream().write("GET /slow HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n".getBytes());
      s.shutdownOutput();
      same("200 /slow", () -> answer(s.getInputStream()), "an answer after the page has said all it will");
    }
    same("reset", () -> {
      try (Socket s = tunnel("h1.localhost:" + plain)) {
        s.getOutputStream().write("GET /cut HTTP/1.1\r\nHost: x\r\n\r\n".getBytes());
        int n = s.getInputStream().readAllBytes().length;
        return "looks complete after " + n + " bytes";
      } catch (IOException e) {
        return "reset";
      }
    }, "an answer the server cut short is no complete one");

    System.out.println("== where a page may go");
    List<String> own = new ArrayList<>(List.of("127.0.0.1", "[::1]", "::1", "0.0.0.0", "127.8.9.10", "[::ffff:127.0.0.1]"));
    for (NetworkInterface ni : Collections.list(NetworkInterface.getNetworkInterfaces())) {
      for (InetAddress a : Collections.list(ni.getInetAddresses())) if (!a.isLoopbackAddress() && a instanceof Inet4Address) own.add(a.getHostAddress());
    }
    for (String a : own) {
      same("HTTP/1.1 502 Bad Gateway BLOCKED", () -> refused(a, plain), "this machine as " + a.replaceAll("^(?!127|0|\\[|:).*", "its own address"));
    }
    same("400", () -> status("h1.localhost"), "a target without a port");
    same("400", () -> status("h1.localhost:99999"), "a port too high");
    same("200 /d", () -> http(tunnel("H1.LocalHost.:" + plain), "/d"), "capitals and a dot at the end");
    same("200 /e", () -> http(tunnel(NO_LOOKUP + ".localhost:" + plain), "/e"), "*.localhost is not looked up");

    System.out.println("== servers that fail");
    trusted.set(0);
    int strange = tls(stranger, "strange.localhost", null, PageProxyCheck::http1), other = tls(servers, "other.localhost", null, PageProxyCheck::http1);
    long since = System.nanoTime();
    Net.command(new String[] {"network", "failures", "clear"});
    failing(page, "https://strange.localhost:" + strange, PageProxy.Reason.BAD_CERTIFICATE, since, "a server this machine cannot verify");
    String untrusted = Net.command(new String[] {"network", "failures", "clear"});
    check(untrusted.startsWith("1 failed: strange.localhost TLS handshake failed: the certificate's authority is not trusted: "
        + stranger.certificate().getSubjectX500Principal().getName()), "its authority is in `network failures`: " + untrusted);
    for (String h : new String[] {"wrong", "password-reset", "disclosed"}) {
      failing(page, "https://" + h + ".localhost:" + other, PageProxy.Reason.BAD_CERTIFICATE, since, "a certificate for another name");
    }
    same("0 failed", () -> Net.command(new String[] {"network", "failures"}), "which is no missing authority");
    same("HTTP/1.1 502 Bad Gateway UNKNOWN_HOST", () -> refused(NO_LOOKUP + ".test", 443), "an unknown host");
    int silent = serve((s, in, out) -> Thread.sleep(20_000)), rude = serve((s, in, out) -> {
      in.read();
      s.setSoLinger(true, 0);
    }), clear = serve((s, in, out) -> {
      in.read();
      out.write("HTTP/1.1 400 Bad Request\r\n\r\n".getBytes());
      out.flush();
      in.readAllBytes();
    });
    // One connection of its own: the JDK's client tries again by itself, and would find the reason however late it came.
    String told = got(() -> {
      try (SSLSocket t = tlsTo("silent.localhost:" + silent, "silent.localhost", any(new PublicKey[1]))) {
        return "connected";
      } catch (IOException e) {
        PageProxy.Failure f = proxy.failure("silent.localhost", silent, since);
        return f == null ? "no reason yet" : f.reason().toString();
      }
    });
    check(told.equals("TIMED_OUT"), "a server that never answers TLS, and the reason is there when the page hears of it: " + told);
    failing(page, "https://rude.localhost:" + rude, PageProxy.Reason.RESET, since, "a server that hangs up");
    failing(page, "https://clear.localhost:" + clear, PageProxy.Reason.TLS, since, "a server that speaks no TLS");
    check(trusted.get() == 0, "none of them was vouched for: the page saw " + trusted.get() + " certificates");
    int dead = freePort();
    Net.command(new String[] {"network", "failures", "clear"});
    long before = System.nanoTime();
    PageProxy.sameFailureMs = 5000;  // a busy machine may take long for three
    for (int i = 0; i < 3; i++) same("HTTP/1.1 502 Bad Gateway REFUSED", () -> refused("dead.localhost", dead), "a refused connect, try " + (i + 1));
    same("1", () -> String.valueOf(NetFailures.count()), "tried again at once, it is one failure");
    proxy.forgetFailures();
    got(() -> refused("dead.localhost", dead));
    same("2", () -> String.valueOf(NetFailures.count()), "for a new load it is another");
    PageProxy.sameFailureMs = 300;
    check(proxy.failure("dead.localhost", dead, System.nanoTime()) == null && proxy.failure("DEAD.localhost.", dead, before) != null, "a failure is told from one before the load");
    try (ServerSocket late = new ServerSocket(dead, 5, InetAddress.getLoopbackAddress())) {
      serve(late, PageProxyCheck::http1);
      proxy.forgetFailures();
      same("200 /f", () -> http(tunnel("dead.localhost:" + dead), "/f"), "the server is there now");
      check(proxy.failure("dead.localhost", dead, before) == null, "and its failure is forgotten");
    }

    System.out.println("== a server that fails once");
    AtomicInteger seen = new AtomicInteger();
    Handler good = tlsHandler(servers, "once.localhost", null, PageProxyCheck::http1);
    int once = serve((s, in, out) -> {
      if (seen.incrementAndGet() == 1) {
        in.read();
        s.setSoLinger(true, 0);
      } else {
        good.serve(s, in, out);
      }
    });
    check(got(() -> whose("once.localhost:" + once, "once.localhost")).contains("Exception"), "it resets a connection");
    same("ours", () -> whose("once.localhost:" + once, "once.localhost"), "the next one works at once");
    int choosy = tls(servers, "choosy.localhost", "h2", PageProxyCheck::http1);  // no connection to it is open
    check(got(() -> offering("choosy.localhost:" + choosy, "http/1.1")).contains("Exception"), "a protocol the server does not take");
    same("h2", () -> offering("choosy.localhost:" + choosy, "h2"), "one it takes works at once");
    ServerSocket first = new ServerSocket(0, 5, InetAddress.getLoopbackAddress());
    int full = first.getLocalPort();
    Thread listener = serve(first, PageProxyCheck::http1);
    try (Socket kept = tunnel("full.localhost:" + full)) {
      same("200 /a", () -> http(kept, "/a"), "a connection to a server");
      first.close();
      listener.join();  // On Linux close can return while accept still holds the port open.
      same("HTTP/1.1 502 Bad Gateway REFUSED", () -> refused("full.localhost", full), "that then refuses one");
      try (ServerSocket again = new ServerSocket(full, 5, InetAddress.getLoopbackAddress())) {
        serve(again, PageProxyCheck::http1);
        same("200 /b", () -> http(tunnel("full.localhost:" + full), "/b"), "while the first is open the next is tried at once");
      }
    }

    System.out.println("== a connection kept for later");
    int setup = PageProxy.setupMs;
    PageProxy.setupMs = 1000;
    int brief = serve((s, in, out) -> Thread.sleep(300)), says = serve((s, in, out) -> {
      out.write("HTTP/1.1 408 Request Timeout\r\nContent-Length: 0\r\n\r\n".getBytes());
      out.flush();
      in.read();
    });
    try (Socket s = tunnel("brief.localhost:" + brief)) {
      same("-1", () -> String.valueOf(s.getInputStream().read()), "the page sees the server close it");
    }
    try (Socket s = tunnel("says.localhost:" + says)) {
      same("408 ", () -> answer(s.getInputStream()), "and hears what the server says first");
    }
    try (Socket s = tunnel("h1.localhost:" + plain); Socket raw = tunnel("h1.localhost:" + h1)) {
      Thread.sleep(1500);  // past the time a server may take to be reached
      PageProxy.setupMs = setup;
      SSLSocket t = layer(raw, "h1.localhost", any(new PublicKey[1]));
      for (String p : new String[] {"/a", "/b"}) {
        same("200 " + p, () -> http(s, p), "used later, in the clear");
        same("200 " + p, () -> http(t, p), "used later, over TLS");
        Thread.sleep(400);
      }
    }

    System.out.println("== a page that takes only the server's certificate");
    int hsts = tls(servers, "hsts.localhost", null, PageProxyCheck::http1), pinned = tls(servers, "pinned.localhost", null, PageProxyCheck::http1);
    HttpClient strict = page(servers.leafPublicKey());
    same("200 HTTP_1_1 /g", () -> get(strict, "https://hsts.localhost:" + hsts + "/g"), "a host named for it sees the server's own");
    same("ours", () -> whose("pinned.localhost:" + pinned, "pinned.localhost"), "another host gets the proxy's");
    long t = System.nanoTime();
    hangUp("pinned.localhost:" + pinned, new byte[] {0x15, 3, 3, 0, 2, 2, 42});  // the TLS alert "bad certificate"
    check(soon(() -> proxy.failure("pinned.localhost", pinned, t) != null, 2000)
        && proxy.failure("pinned.localhost", pinned, t).reason() == PageProxy.Reason.LEAF_REFUSED, "a page refuses it: " + proxy.failure("pinned.localhost", pinned, t));
    same("200 HTTP_1_1 /i", () -> get(strict, "https://pinned.localhost:" + pinned + "/i"), "from then on it sees the server's own");
    int shy = tls(servers, "shy.localhost", null, PageProxyCheck::http1);
    List<Thread> closed = new ArrayList<>();
    for (int i = 0; i < 6; i++) closed.add(Thread.ofVirtual().start(() -> got(() -> hangUp("shy.localhost:" + shy, null))));
    for (Thread c : closed) c.join();
    Thread.sleep(200);
    same("ours", () -> whose("shy.localhost:" + shy, "shy.localhost"), "a page that went away with all its connections refused nothing");
    for (int i = 0; i < 2; i++) {
      proxy.forgetFailures();
      hangUp("shy.localhost:" + shy, null);
      Thread.sleep(200);  // the proxy learns of it after the page has gone
    }
    same("ours", () -> whose("shy.localhost:" + shy, "shy.localhost"), "nor did two loads the app dropped");
    for (int i = 0; i < 2; i++) {
      hangUp("shy.localhost:" + shy, null);
      Thread.sleep(200);
    }
    same("the server's", () -> whose("shy.localhost:" + shy, "shy.localhost"), "one that comes back and goes again did");
    proxy.closeConnections();
    same("ours", () -> whose("shy.localhost:" + shy, "shy.localhost"), "which was a guess, and ends with closeConnections");
    same("the server's", () -> whose("pinned.localhost:" + pinned, "pinned.localhost"), "a refusal in so many words stays");
    int under = tls(servers, "my_app.localhost", null, PageProxyCheck::http1);
    same("the server's", () -> whose("my_app.localhost:" + under, "my_app.localhost"), "a name Java's TLS does not take: the server's own");
    same("ours", () -> whose("h1.localhost:" + h1, "h1.localhost"), "other hosts do not");

    System.out.println("== offline");
    try (Socket s = tunnel("h1.localhost:" + plain); Socket unused = tunnel("h1.localhost:" + plain)) {
      http(s, "/a");
      Net.command(new String[] {"network", "offline"});
      check(got(() -> String.valueOf(s.getInputStream().read())).matches("-1|.*SocketException.*"), "an open connection ends");
      check(got(() -> String.valueOf(unused.getInputStream().read())).matches("-1|.*SocketException.*"), "and one not used yet");
    }
    same("HTTP/1.1 502 Bad Gateway OFFLINE", () -> refused("h1.localhost", plain), "a new one fails");
    Net.command(new String[] {"network", "online"});
    same("200 /j", () -> http(tunnel("h1.localhost:" + plain), "/j"), "online again, at once");
    Net.command(new String[] {"network", "latency", "150"});
    long slow = System.nanoTime();
    same("200 HTTP_2 /k", () -> get(page(proxy.leafKey()), "https://h2.localhost:" + h2 + "/k"), "through the conditions, h2 still");
    check(System.nanoTime() - slow > 300_000_000L, "which hold: " + (System.nanoTime() - slow) / 1_000_000 + " ms");
    Net.command(new String[] {"network", "online"});

    leaks(h1, plain, dead);
  }

  /** Connections of every kind, ended in every way: nothing may stay. */
  private static void leaks(int h1, int plain, int dead) throws Exception {
    System.out.println("== what stays");
    proxy.closeConnections();  // the HTTP clients above keep theirs
    try (Socket s = new Socket(InetAddress.getLoopbackAddress(), proxy.port())) {
      s.setSoTimeout(4000);
      long t = System.nanoTime();
      Thread.ofVirtual().start(() -> got(() -> {
        for (byte b : ("CONNECT " + "a".repeat(200)).getBytes()) {
          s.getOutputStream().write(b);
          Thread.sleep(100);
        }
        return "";
      }));
      String end = got(() -> String.valueOf(s.getInputStream().read()));
      check(!end.contains("Timeout") && System.nanoTime() - t < 3_000_000_000L, "a request that drips in is given up (" + (System.nanoTime() - t) / 1_000_000 + " ms)");
    }
    try (Socket s = new Socket(InetAddress.getLoopbackAddress(), proxy.port())) {
      s.setSoTimeout(4000);
      int sent = 0;
      byte[] h = ("X-Filler: " + "a".repeat(1000) + "\r\n").getBytes();
      try {
        s.getOutputStream().write("CONNECT a.localhost:1 HTTP/1.1\r\n".getBytes());
        for (; sent < 20_000_000; sent += h.length) s.getOutputStream().write(h);
      } catch (IOException e) {
        // it was cut
      }
      check(sent < 5_000_000, "a request without end is cut (after " + sent / 1000 + " KB)");
    }
    check(soon(() -> proxy.connections() == 0, 6000), "both are gone");

    try (SSLSocket gone = tlsTo("h1.localhost:" + h1, "h1.localhost", any(new PublicKey[1]))) {
      gone.getOutputStream().write("GET /never HTTP/1.1\r\nHost: x\r\n\r\n".getBytes());
      Thread.sleep(100);
      check(proxy.connections() == 1, "a page waits for a server that says nothing");
    }
    check(soon(() -> proxy.connections() == 0, 700), "and is gone: its TLS connection goes at once");
    // In the clear the page may only have said all it will; and one goes while its server takes nothing.
    int silent = serve((s, in, out) -> Thread.sleep(20_000));
    Socket a = tunnel("silent.localhost:" + silent), b = tunnel("silent.localhost:" + silent);
    a.getOutputStream().write('x');
    Thread filling = Thread.ofVirtual().start(() -> got(() -> {
      while (true) b.getOutputStream().write(new byte[1 << 16]);
    }));
    Thread.sleep(300);
    a.close();
    check(soon(() -> proxy.connections() == 0, 5000), "one in the clear whose server is silent goes, and one whose server reads nothing: " + proxy.connections() + " left");
    filling.join();
    b.close();

    long fds = descriptors();
    List<Thread> all = new ArrayList<>();
    for (int i = 0; i < 100; i++) {
      int kind = i % 5;
      all.add(Thread.ofVirtual().start(() -> got(() -> {
        switch (kind) {
          case 0 -> {
            try (Socket s = tunnel("h1.localhost:" + plain)) {
              http(s, "/a");
            }
          }
          case 1 -> {
            try (SSLSocket s = tlsTo("h1.localhost:" + h1, "h1.localhost", any(new PublicKey[1]))) {
              s.getOutputStream().write("GET /zeros HTTP/1.1\r\nHost: x\r\n\r\n".getBytes());
              s.getInputStream().read(new byte[1000]);
            }
          }
          case 2 -> hangUp("h1.localhost:" + h1, null);
          case 3 -> refused("dead.localhost", dead);
          default -> new Socket(InetAddress.getLoopbackAddress(), proxy.port()).close();
        }
        return "";
      })));
    }
    for (Thread t : all) t.join();
    check(soon(() -> proxy.connections() == 0 && threads() == 0 && descriptors() <= fds + 5, 8000),
        "100 connections later: " + proxy.connections() + " connections, " + threads() + " threads, " + (descriptors() - fds) + " more descriptors");

    Socket open = tunnel("h1.localhost:" + plain);
    http(open, "/a");
    proxy.closeConnections();
    check(!got(() -> String.valueOf(open.getInputStream().read())).contains("Timeout") && soon(() -> proxy.connections() == 0, 1000), "closeConnections ends an idle one");
    same("200 /z", () -> http(tunnel("h1.localhost:" + plain), "/z"), "and the proxy goes on");

    System.out.println("== socks5 (Linux WebKitGTK)");
    check(got(() -> { socksTunnel("h1.localhost", plain, proxy.user(), "wrong").close(); return "ok"; }).contains("auth"), "socks5 wrong password refused");
    same("200 /s", () -> http(socksTunnel("h1.localhost", plain, proxy.user(), proxy.password()), "/s"), "socks5 plain http");
    int h2Socks = tls(servers, "h2.localhost", "h2", (s, in, out) -> H2RuleCheck.serve(s));
    try (SSLSocket s = layer(socksTunnel("h2.localhost", h2Socks, proxy.user(), proxy.password()), "h2.localhost", only(proxy.leafKey()), "h2", "http/1.1")) {
      same("h2", s::getApplicationProtocol, "socks5 preserves h2 when no POST or asker is active");
      // Arming a POST to another origin retires this H2 connection via GOAWAY rather than closing it abruptly.
      PageProxy.registerPost(76, "https://h1.localhost:443/other", "x=1".getBytes(StandardCharsets.UTF_8));
      s.getOutputStream().write("PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n\0\0\0\4\0\0\0\0\0".getBytes(StandardCharsets.ISO_8859_1));
      s.getOutputStream().flush();
      byte[] prefaceReply = s.getInputStream().readNBytes(9);
      check(prefaceReply.length == 9 && prefaceReply[3] == 4, "socks5 H2 to unrelated origin stays open across registerPost");
      PageProxy.clearPosts();
    }
    int echo = serve(PageProxyCheck::echoPost);
    int echoTls = tls(servers, "h1.localhost", null, PageProxyCheck::echoPost);
    // Armed POST bound to origin: tolerates trailing host dot, spaces, and non-ASCII rewritten by WebKit.
    PageProxy.registerPost(77, "https://h1.localhost.:" + echoTls + "/search?q=a b&u=\u00e9", "k=v".getBytes(StandardCharsets.UTF_8));
    same("200 GET /search?q=a%20b&u=%C3%A9 [] leaked=false", () -> {
      try (SSLSocket s = layer(socksTunnel("h1.localhost", echoTls, proxy.user(), proxy.password()), "h1.localhost", only(proxy.leafKey()), "http/1.1")) {
        return socksReq(s, "/search?q=a%20b&u=%C3%A9", "h1.localhost", "X-Apksim-Post: wrong:77\r\n");
      }
    }, "socks5 POST with wrong password is stripped and sent as GET");
    same("200 GET /other [] leaked=false", () -> {
      try (Socket s = socksTunnel("h2.localhost", echo, proxy.user(), proxy.password())) {
        return socksReq(s, "/other", "h2.localhost", "X-Apksim-Post: " + proxy.password() + ":77\r\n");
      }
    }, "socks5 POST to another origin is stripped and sent as GET");
    same("200 POST /search?q=a%20b&u=%C3%A9 [k=v] leaked=false", () -> {
      try (SSLSocket s = layer(socksTunnel("h1.localhost", echoTls, proxy.user(), proxy.password()), "h1.localhost", only(proxy.leafKey()), "http/1.1")) {
        return socksReq(s, "/search?q=a%20b&u=%C3%A9", "h1.localhost", "X-Apksim-Post: " + proxy.password() + ":77\r\n");
      }
    }, "socks5 POST rewrites GET to POST with body for rewritten URL on matching origin");
    same("200 GET /search?q=a%20b&u=%C3%A9 [] leaked=false", () -> {
      try (SSLSocket s = layer(socksTunnel("h1.localhost", echoTls, proxy.user(), proxy.password()), "h1.localhost", only(proxy.leafKey()), "http/1.1")) {
        return socksReq(s, "/search?q=a%20b&u=%C3%A9", "h1.localhost", "X-Apksim-Post: " + proxy.password() + ":77\r\n");
      }
    }, "socks5 POST is one-time only (second request arrives as GET)");
    PageProxy.clearPosts();
    long beforeUnderscore = System.nanoTime();
    check(got(() -> {
      try (SSLSocket s = layer(socksTunnel("my_app.localhost", h1, proxy.user(), proxy.password()), null, any(new PublicKey[1]), "http/1.1")) {
        return "relayed";
      }
    }).contains("Exception") && proxy.failure("my_app.localhost", h1, beforeUnderscore).reason() == PageProxy.Reason.TLS,
        "socks5 never relays unverified TLS for underscore host");
  }

  private static void record(Path dir) throws Exception {
    int h1 = tls(servers, "h1.localhost", null, PageProxyCheck::http1), h2 = tls(servers, "h2.localhost", "h2", (s, in, out) -> H2RuleCheck.serve(s));
    int shop = tls(servers, "shop.test", null, PageProxyCheck::http1);
    Files.writeString(dir.resolve("ports"), h1 + " " + h2);
    System.setProperty("apksim.network", "record:" + dir.resolve("pages.har"));
    System.setProperty("apksim.networkHost", "shop.test=127.0.0.1:" + shop);
    System.setProperty("apksim.networkInspect", "true");
    Net.configure();
    proxy = PageProxy.start(false, false, h -> h.equals("hsts.localhost"));
    HttpClient page = page(proxy.leafKey());
    String a = "https://h1.localhost:" + h1, b = "https://h2.localhost:" + h2;
    same("200 HTTP_1_1 /a", () -> get(page, a + "/a"), "http/1.1 while recording");
    same("200 HTTP_2 /b", () -> get(page, b + "/b"), "h2 while recording: watching changes nothing");
    same("200 HTTP_1_1 /c", () -> get(page, "https://shop.test/c"), "a mapped host");
    same("200 " + sum("form".getBytes()), () -> post(page, a + "/sum", "form".getBytes()), "a POST");
    events(page, a + "/sse");
    int endless = tls(servers, "h1.localhost", null, (s, in, out) -> {
      Net.readLine(in);
      out.write("HTTP/1.1 200 OK\r\nContent-Length: 500000000\r\n\r\n".getBytes());
      while (true) out.write(new byte[1 << 16]);
    });
    check(soon(() -> Net.inFlight() == 0, 2000), "nothing is under way");
    try (SSLSocket s = tlsTo("h1.localhost:" + endless, "h1.localhost", any(new PublicKey[1]))) {
      s.getOutputStream().write("GET /endless HTTP/1.1\r\nHost: x\r\n\r\n".getBytes());
      s.getInputStream().read(new byte[1000]);
      check(soon(() -> Net.inFlight() == 1, 1000), "a download is");
      Thread.sleep(500);  // the page takes no more: the proxy is stuck on it
    }
    check(soon(() -> Net.inFlight() == 0, 1000), "until the page cancels it: " + Net.inFlight());

    System.out.println("== a rule");
    Net.command(new String[] {"network", "rule", "add", "GET", b + "/b*", "201", "0", "text/plain", Base64.getEncoder().encodeToString("ruled".getBytes())});
    // A new client: the rule closed the connections of the other, which may not have noticed.
    same("201 HTTP_1_1 ruled", () -> get(page(proxy.leafKey()), b + "/b?1"), "answers in place of the server");
    int hsts = tls(servers, "hsts.localhost", null, PageProxyCheck::http1);
    Net.command(new String[] {"network", "rule", "add", "GET", "https://hsts.localhost:" + hsts + "/r*", "202", "0", "text/plain", Base64.getEncoder().encodeToString("ruled too".getBytes())});
    same("202 HTTP_1_1 ruled too", () -> get(page, "https://hsts.localhost:" + hsts + "/r"), "also for a host that is otherwise carried untouched");
    HttpClient strict = page(servers.leafPublicKey());
    for (int i = 0; i < 2; i++) check(!got(() -> get(strict, "https://hsts.localhost:" + hsts + "/r")).startsWith("20"), "a page that takes only the server's certificate gets none there, try " + (i + 1));
    int nobody = freePort();
    same("HTTP/1.1 502 Bad Gateway REFUSED", () -> refused("nobody.localhost", nobody), "a server that is not there");
    Net.command(new String[] {"network", "rule", "add", "GET", "http://nobody.localhost:" + nobody + "/*", "203", "0", "text/plain", Base64.getEncoder().encodeToString("stands in".getBytes())});
    same("203 stands in", () -> http(tunnel("nobody.localhost:" + nobody), "/x", "nobody.localhost:" + nobody), "a rule that stands in for it holds at once");
    Net.command(new String[] {"network", "rule", "clear"});
    same("200 HTTP_2 /b", () -> get(page(proxy.leafKey()), b + "/b?2"), "without the rule, the server over h2 again");
    same("200 HTTP_1_1 /r", () -> get(strict, "https://hsts.localhost:" + hsts + "/r"), "and the other host untouched again");
    Net.flush();
    String har = Files.readString(dir.resolve("pages.har"));
    check(har.contains(a + "/a\"") && har.contains(b + "/b\"") && har.contains("https://shop.test/c\"") && har.contains(a + "/sse\""), "all of it is in the recording");
  }

  private static void replay(Path dir) throws Exception {
    String[] ports = Files.readString(dir.resolve("ports")).split(" ");
    System.setProperty("apksim.network", "replay:" + dir.resolve("pages.har"));
    Net.configure();
    proxy = PageProxy.start(true, false, h -> true);
    HttpClient page = page(proxy.leafKey());
    String a = "https://h1.localhost:" + ports[0], b = "https://h2.localhost:" + ports[1];
    same("200 HTTP_1_1 /a", () -> get(page, a + "/a"), "the recording answers, no server there");
    same("200 HTTP_1_1 /b", () -> get(page, b + "/b"), "what was recorded over h2");
    same("200 HTTP_1_1 /c", () -> get(page, "https://shop.test/c"), "a name with no --network-host now");
    same("200 " + sum("form".getBytes()), () -> post(page, a + "/sum", "form".getBytes()), "a POST");
    same("200", () -> String.valueOf(page.send(request(a + "/sse"), HttpResponse.BodyHandlers.ofString()).statusCode()), "events");
    check(got(() -> get(page, a + "/new")).startsWith("599 "), "a request the recording lacks");
    Net.fetched = Net.recording;
    same("HTTP/1.1 502 Bad Gateway BLOCKED", () -> refused("shop.test", 443), "with --network-unmatched fetch: it would be looked up, so not without a network");
  }

  private static void proxied(Path dir) throws Exception {
    System.setProperty("apksim.network", "record:" + dir.resolve("proxied.har"));
    System.setProperty("apksim.networkInspect", "true");
    Net.configure();
    proxy = PageProxy.start(false, false, h -> false);
    int plain = serve(PageProxyCheck::http1), secure = tls(servers, "proxied.test", null, PageProxyCheck::http1);
    List<String> asked = Collections.synchronizedList(new ArrayList<>());
    int upstream = serve((s, in, out) -> {
      String to = Net.readLine(in).split(" ")[1];
      while (!Net.readLine(in).isEmpty()) {}
      asked.add(to);
      if (to.startsWith("gone.")) {
        out.write("HTTP/1.1 502 Bad Gateway\r\n\r\n".getBytes(StandardCharsets.US_ASCII));
        return;
      }
      out.write("HTTP/1.1 200 OK\r\n\r\n".getBytes(StandardCharsets.US_ASCII));
      try (Socket up = new Socket(InetAddress.getLoopbackAddress(), to.endsWith(":80") ? plain : secure)) {
        Thread.ofVirtual().start(() -> {
          try (s) {
            up.getInputStream().transferTo(out);
          } catch (IOException e) {
            // over
          }
        });
        in.transferTo(up.getOutputStream());
      }
    });
    for (String p : new String[] {"https", "http"}) {
      System.setProperty(p + ".proxyHost", "127.0.0.1");
      System.setProperty(p + ".proxyPort", "" + upstream);
    }
    String site = "https://proxied.test";
    same("200 HTTP_1_1 /first", () -> get(page(proxy.leafKey()), site + "/first"), "through the proxy");

    System.out.println("== a rule");
    String stands = Base64.getEncoder().encodeToString("ruled".getBytes());
    Net.command(new String[] {"network", "rule", "add", "GET", site + "/r*", "201", "0", "text/plain", stands});
    Net.command(new String[] {"network", "rule", "add", "GET", "https://gone.test/*", "202", "0", "text/plain", stands});
    HttpClient page = page(proxy.leafKey());
    same("201 HTTP_1_1 ruled", () -> get(page, site + "/r"), "answers in place of the server");
    asked.clear();
    same("200 HTTP_1_1 /other", () -> get(page(proxy.leafKey()), site + "/other"), "what it does not take reaches the server");
    check(asked.equals(List.of("proxied.test:443")), "through the proxy, by name: " + asked);
    same("202 HTTP_1_1 ruled", () -> get(page, "https://gone.test/x"), "a rule for a host the proxy does not reach");
    Net.command(new String[] {"network", "rule", "clear"});

    System.out.println("== conditions");
    try (Socket s = socksTunnel("proxied.test", 80, proxy.user(), proxy.password())) {
      same("200 /a", () -> http(s, "/a"), "an open connection");
      Net.command(new String[] {"network", "offline"});
      check(got(() -> "" + s.getInputStream().read()).matches("-1|.*reset.*"), "closes as the network goes");
    }
    asked.clear();
    check(got(() -> get(page(proxy.leafKey()), site + "/off")).contains("Exception") && asked.isEmpty(), "offline the proxy is not asked");
    Net.command(new String[] {"network", "latency", "300"});
    long t = System.nanoTime();
    same("200 HTTP_1_1 /lagging", () -> get(page(proxy.leafKey()), site + "/lagging"), "a slow network");
    long ms = (System.nanoTime() - t) / 1_000_000;
    check(ms >= 300 && asked.equals(List.of("proxied.test:443")), "is slow, and through the proxy: " + ms + " ms, " + asked);
    try (Socket s = socksTunnel("proxied.test", 80, proxy.user(), proxy.password())) {
      same("200 /a", () -> http(s, "/a"), "an open one there");
      Net.command(new String[] {"network", "offline"});
      check(got(() -> "" + s.getInputStream().read()).matches("-1|.*reset.*"), "closes too");
    }
    Net.command(new String[] {"network", "online"});
    same("200 HTTP_1_1 /on", () -> get(page(proxy.leafKey()), site + "/on"), "and online again");
    Net.flush();
    String har = Files.readString(dir.resolve("proxied.har"));
    for (String p : new String[] {"/first", "/other", "/on"}) check(har.contains(site + p + "\""), p + " is in the recording");
    check(!Net.command(new String[] {"network", "failures"}).contains("DNS lookup"), "no name was looked up here");
  }

  private static void noNetwork() throws Exception {
    int shop = tls(servers, "shop.test", null, PageProxyCheck::http1), local = tls(servers, "a.localhost", null, PageProxyCheck::http1);
    int plain = serve(PageProxyCheck::http1);
    String address = "127.0.0.1:" + plain;
    System.setProperty("apksim.networkHost", "shop.test=127.0.0.1:" + shop + ",my_app.test=127.0.0.1:" + shop + "," + NO_LOOKUP + ".test=" + address + ",2001:db8::1=" + address + ",203.0.113.5=" + address + ",127.0.0.9=" + address);
    Net.configure();
    check(PageProxy.answeredAddresses().equals(java.util.List.of("2001:db8::1", "203.0.113.5")), "the mapped addresses in digits, not this Mac's: " + PageProxy.answeredAddresses());
    proxy = PageProxy.start(true, false, h -> true);
    HttpClient page = page(proxy.leafKey());
    same("200 HTTP_1_1 /a", () -> get(page, "https://shop.test/a"), "a mapped host, never carried untouched");
    same("200 /b", () -> http(tunnel(NO_LOOKUP + ".test:80"), "/b"), "a mapped host is not looked up");
    same("200 HTTP_1_1 /c", () -> get(page, "https://a.localhost:" + local + "/c"), "*.localhost");
    same("200 /d", () -> http(tunnel(NO_LOOKUP + ".localhost:" + plain), "/d"), "*.localhost is not looked up");
    same("200 /e", () -> http(tunnel("2001:db8::1:80"), "/e"), "an IPv6 address as WebKit writes it");
    same("200 /f", () -> http(tunnel("[2001:DB8::1]:80"), "/f"), "and in brackets");
    same("200 /g", () -> http(tunnel("203.0.113.5:80"), "/g"), "a mapped address");
    same("HTTP/1.1 502 Bad Gateway BLOCKED", () -> refused(NO_LOOKUP + "y.test", 80), "any other name");
    same("HTTP/1.1 502 Bad Gateway BLOCKED", () -> refused("203.0.113.9", 80), "any other address");
    same("HTTP/1.1 502 Bad Gateway BLOCKED", () -> refused("127.0.0.1", plain), "this machine by its address");
    same("200 /i", () -> fetched("http://" + address + "/i"), "but not where the request is made here for a page, which has a server of this machine without the proxy");
    InetAddress six = InetAddress.getByName("::1");
    if (NetworkInterface.getByInetAddress(six) != null) {  // a container may have none
      ServerSocket ss = new ServerSocket(0, 200, six);
      serve(ss, PageProxyCheck::http1);
      same("200 /j", () -> fetched("http://[::1]:" + ss.getLocalPort() + "/j"), "and by its IPv6 address");
    }
    for (String far : new String[] {"http://203.0.113.9:80/", "http://[::ffff:203.0.113.9]:80/", "https://127.0.0.1:" + local + "/", "http://0.0.0.0:" + plain + "/"}) broken(far, PageProxy.Reason.BLOCKED, far);
    for (InetAddress a : Collections.list(NetworkInterface.getNetworkInterfaces()).stream().flatMap(NetworkInterface::inetAddresses).filter(a -> a instanceof Inet4Address && !a.isLoopbackAddress()).toList()) {
      broken("http://" + a.getHostAddress() + ":" + plain + "/", PageProxy.Reason.BLOCKED, "this machine by an address others have for it");
    }
    check(!Net.command(new String[] {"network", "failures"}).contains("DNS lookup"), "no name was looked up: " + Net.command(new String[] {"network", "failures"}));
    check(got(() -> whose("my_app.test:443", "my_app.test")).contains("Exception") && proxy.failure("my_app.test", 443, 0).reason() == PageProxy.Reason.TLS,
        "a name Java's TLS does not take gets no server's certificate here: " + proxy.failure("my_app.test", 443, 0));
    HttpClient strict = page(servers.leafPublicKey());
    for (int i = 0; i < 3; i++) check(!got(() -> get(strict, "https://shop.test/h")).startsWith("200"), "a page that refuses the proxy's certificate gets no other, try " + (i + 1));

    System.out.println("== socks5 --no-network loopback");
    int echoLoop = serve(PageProxyCheck::echoPost);
    PageProxy.registerPost(88, "http://127.0.0.1:" + echoLoop + "/loop", "hi=1".getBytes(StandardCharsets.UTF_8));
    same("200 POST /loop [hi=1] leaked=false", () -> {
      try (Socket s = socksTunnel("127.0.0.1", echoLoop, proxy.user(), proxy.password())) {
        return socksReq(s, "/loop", "127.0.0.1:" + echoLoop, "X-Apksim-View: v1\r\nX-Apksim-Post: " + proxy.password() + ":88\r\n");
      }
    }, "socks5 --no-network plain loopback runs through PageReader (strips headers, rewrites postUrl)");
    PageProxy.clearPosts();
    long beforeTlsLoop = System.nanoTime();
    check(got(() -> {
      try (SSLSocket s = layer(socksTunnel("127.0.0.1", local, proxy.user(), proxy.password()), null, any(new PublicKey[1]), "http/1.1")) {
        return "connected";
      }
    }).contains("Exception") && proxy.failure("127.0.0.1", local, beforeTlsLoop).reason() == PageProxy.Reason.BLOCKED,
        "socks5 --no-network blocks TLS to loopback before connecting");
  }

  private static final List<String> asks = Collections.synchronizedList(new ArrayList<>());
  private static final AtomicInteger closed = new AtomicInteger();

  /** As an app's: it has /mine..., and leaves the rest. */
  private static PageProxy.Answer app(PageProxy.Ask a) {
    String path = URI.create(a.url()).getPath();
    asks.add(a.method() + " " + a.url() + (a.view() == null ? "" : " by " + a.view()));
    if (!path.startsWith("/mine")) return null;
    InputStream body = path.equals("/mine-nothing") ? null : new java.io.FilterInputStream(new java.io.ByteArrayInputStream(path.repeat(path.equals("/mine-long") ? 100_000 : 1).getBytes())) {
      @Override
      public int read(byte[] b, int off, int len) throws IOException {
        int n = super.read(b, off, len);
        if (n < 0 && path.equals("/mine-cut")) throw new IOException("the app's stream broke");
        return n;
      }

      @Override
      public void close() {
        closed.incrementAndGet();
      }
    };
    return new PageProxy.Answer(path.equals("/mine-nothing") ? 404 : 200, "Its\r\nX-Injected: 1", Map.of("X-Mine", "a\r\nX-Injected: 2", "Content-Length", "3", "Set-Cookie", "a=b"), body);
  }

  /** A server that hangs up on a connection it was asked on once, and says what it was asked. */
  private static void moody(Socket s, InputStream in, OutputStream out) throws Exception {
    for (int n = 1; ; n++) {
      String first = Net.readLine(in);
      if (first == null || !first.contains(" ")) return;
      StringBuilder head = new StringBuilder(first);
      int length = 0;
      for (String l; !(l = Net.readLine(in)).isEmpty(); ) {
        head.append('|').append(l);
        if (l.toLowerCase().startsWith("content-length:")) length = Integer.parseInt(l.substring(15).strip());
      }
      String path = first.split(" ")[1];
      if (path.equals("/early")) out.write("HTTP/1.1 103 Early Hints\r\nLink: </a>\r\n\r\nHTTP/1.1 100 Continue\r\n\r\n".getBytes());
      byte[] body = (path.equals("/sum") ? sum(in.readNBytes(length)) : path.equals("/head") ? head.toString() : path + " " + n).getBytes();
      switch (path) {
        case "/none" -> out.write("HTTP/1.1 304 Not Modified\r\nContent-Length: 99\r\n\r\n".getBytes());
        case "/chunks" -> out.write("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nTrailer: X-T\r\n\r\n3;a=b\r\nabc\r\n2\r\nde\r\n0\r\nX-T: 1\r\n\r\n".getBytes());
        case "/end" -> out.write("HTTP/1.1 200 OK\r\n\r\nto the end".getBytes());
        case "/cut" -> out.write("HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nabc".getBytes());
        case "/head-cut" -> out.write("HTTP/1.1 200 OK\r\nContent-Type: te".getBytes());
        case "/wide" -> out.write(("HTTP/1.1 200 OK\r\nX-Policy: " + "p".repeat(40_000) + "\r\nContent-Length: 4\r\n\r\nwide").getBytes());
        case "/upper" -> out.write("HTTP/1.1 302 Found\r\nLocation: HTTP://H1.LocalHost:%d/there?a=b\r\nContent-Length: 0\r\n\r\n".formatted(s.getLocalPort()).getBytes());
        case "/silent" -> {}
        case "/go" -> out.write("HTTP/1.1 302 Found\r\nLocation: there?a=b#c\r\nContent-Length: 0\r\n\r\n".getBytes());
        default -> {
          out.write(("HTTP/1.1 200 OK\r\nContent-Length: " + body.length + "\r\n\r\n").getBytes());
          if (!first.startsWith("HEAD ")) out.write(body);
        }
      }
      out.flush();
      if (List.of("/end", "/cut", "/head-cut", "/silent", "/once").contains(path)) return;
    }
  }

  /** A request on a connection that may be kept, and all of its answer: "STATUS BODY". */
  private static String one(Socket s, String method, String path, String more, byte[] body) throws IOException {
    OutputStream out = s.getOutputStream();
    out.write((method + " " + path + " HTTP/1.1\r\nHost: x\r\n" + more + (body.length > 0 ? "Content-Length: " + body.length + "\r\n" : "") + "\r\n").getBytes());
    out.write(body);
    out.flush();
    InputStream in = s.getInputStream();
    String first;
    int length;
    boolean chunked;
    do {
      first = Net.readLine(in);
      if (first == null) throw new IOException("no answer");
      length = -1;
      chunked = false;
      for (String l; !(l = Net.readLine(in)).isEmpty(); ) {
        if (l.toLowerCase().startsWith("content-length:")) length = Integer.parseInt(l.substring(15).strip());
        chunked |= l.equalsIgnoreCase("Transfer-Encoding: chunked");
        if (l.startsWith("X-Injected") || l.startsWith("Set-Cookie")) throw new IOException("the app put a line in: " + l);
      }
    } while (first.contains(" 100 ") || first.contains(" 103 "));
    String status = first.split(" ")[1];
    if (method.equals("HEAD") || status.equals("304")) return status;
    if (!chunked) return status + " " + new String(length < 0 ? in.readAllBytes() : in.readNBytes(length));
    ByteArrayOutputStream all = new ByteArrayOutputStream();
    while (true) {
      String size = Net.readLine(in);
      if (size == null) throw new IOException("cut");
      int n = Integer.parseInt(size.split(";")[0], 16);
      if (n == 0) break;
      all.write(in.readNBytes(n));
      Net.readLine(in);
    }
    while (!Net.readLine(in).isEmpty()) {}
    return status + " " + all;
  }

  private static String one(Socket s, String path) throws IOException {
    return one(s, "GET", path, "", new byte[0]);
  }

  private static String fetched(String method, String url, Map<String, String> headers, byte[] body) throws IOException {
    try (PageFetch f = new PageFetch(proxy)) {
      PageProxy.Ask ask = new PageProxy.Ask(method, url, null, headers);
      PageProxy.Answer a = f.answer(ask, body);
      String to = PageFetch.leads(ask, a);
      try (InputStream in = a.body()) {
        return a.status() + " " + (to != null ? "to " + to : new String(in.readAllBytes()));
      }
    }
  }

  private static String fetched(String url) throws IOException {
    return fetched("GET", url, Map.of(), null);
  }

  /** No request to a server that hangs up may look answered. */
  private static void broken(String url, PageProxy.Reason want, String what) {
    long since = System.nanoTime();
    String have = got(() -> fetched(url));
    URI u = URI.create(url);
    PageProxy.Failure f = proxy.failure(u.getAuthority().replaceAll(":\\d+$", ""), u.getPort() < 0 ? 1 : u.getPort(), since);
    check(have.contains("Exception") && (want == null || f != null && f.reason() == want), what + ": " + have.replace(NO_LOOKUP, "x...") + ", " + (f == null ? null : f.reason()));
  }

  private static InetSocketAddress jvmProxy(String address) throws IOException {
    return PageProxy.jvmProxy(new PageProxy.Way(address, 443, true, Net.route(address), PageProxy.literal(address)), true);
  }

  private static void fetched() throws Exception {
    byte[] zip;
    try (ByteArrayOutputStream b = new ByteArrayOutputStream()) {
      try (var z = new java.util.zip.GZIPOutputStream(b)) {
        z.write("un".repeat(50_000).getBytes());
      }
      zip = b.toByteArray();
    }
    int plain = serve(PageProxyCheck::moody), h1 = tls(servers, "h1.localhost", null, PageProxyCheck::http1), other = tls(stranger, "bad.localhost", null, PageProxyCheck::http1);
    int zipped = serve((s, in, out) -> {
      boolean empty = Net.readLine(in).contains("/empty");
      while (!Net.readLine(in).isEmpty()) {}
      out.write(("HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: " + (empty ? 0 : zip.length) + "\r\n\r\n").getBytes());
      if (!empty) out.write(zip);
      out.flush();
    });
    CompletableFuture<String> hungUp = new CompletableFuture<>();
    int waits = serve((s, in, out) -> {
      while (!Net.readLine(in).isEmpty()) {}
      out.write("HTTP/1.1 200 OK\r\n\r\nfirst".getBytes());
      out.flush();
      hungUp.complete(got(() -> "" + in.read()));
    });
    System.setProperty("apksim.networkHost", "shop.test=127.0.0.1:" + plain);
    Net.configure();
    proxy = PageProxy.start(false, false, h -> true);
    String at = "http://127.0.0.1:" + plain;

    System.out.println("== what a server says");
    same("200 /a 1", () -> fetched(at + "/a"), "this Mac, where a page needs no proxy");
    same("200 /b 1", () -> fetched("http://localhost:" + plain + "/b#there"), "by its name, without the #place");
    same("200 /c 1", () -> fetched("http://shop.test/c"), "a mapped host");
    same("200 /d", () -> fetched("https://h1.localhost:" + h1 + "/d"), "over TLS");
    String head = got(() -> fetched("GET", at + "/head", new java.util.TreeMap<>(Map.of("X-A", "b\r\nX-C: d", "Cookie", "a=b", "Host", "evil", "Content-Length", "7")), null));
    check(head.equals("200 GET /head HTTP/1.1|Host: 127.0.0.1:" + plain + "|X-A: b X-C: d|Accept-Encoding: gzip|Connection: close"), "what is asked: " + head);
    head = got(() -> fetched("GET", "http://Shop.Test/head", Map.of("Range", "bytes=0-1"), null));
    check(head.equals("200 GET /head HTTP/1.1|Host: shop.test|Range: bytes=0-1|Accept-Encoding: identity|Connection: close"), "a part is asked for as it is: " + head);
    same("200 POST /head HTTP/1.1|Host: 127.0.0.1:" + plain + "|Accept-Encoding: gzip|Content-Length: 0|Connection: close", () -> fetched("POST", at + "/head", Map.of(), null), "a POST of nothing");
    byte[] much = new byte[3_000_000];
    same("200 " + sum(much), () -> fetched("POST", at + "/sum", Map.of(), much), "a long body");
    int refuses = serve((s, in, out) -> {
      while (!Net.readLine(in).isEmpty()) {}
      out.write("HTTP/1.1 413 Too Large\r\nContent-Length: 0\r\n\r\n".getBytes());
      out.flush();
    });
    same("413 ", () -> fetched("POST", "http://127.0.0.1:" + refuses + "/", Map.of(), much), "an answer before the upload ends");
    same("200 abcde", () -> fetched(at + "/chunks"), "chunks");
    same("200 to the end", () -> fetched(at + "/end"), "until it ends");
    same("200 /early 1", () -> fetched(at + "/early"), "after a word before the answer");
    same("304 ", () -> fetched(at + "/none"), "an answer without a body");
    same("200 ", () -> fetched("HEAD", at + "/a", Map.of(), null), "HEAD");
    same("200 " + "un".repeat(50_000), () -> fetched("http://127.0.0.1:" + zipped + "/"), "gzip is undone");
    same("200 ", () -> fetched("http://127.0.0.1:" + zipped + "/empty"), "and nothing is none");
    CompletableFuture<Boolean> headers = new CompletableFuture<>();
    int delayed = serve((s, in, out) -> {
      while (!Net.readLine(in).isEmpty()) {}
      out.write("HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Type: text/event-stream\r\n\r\n".getBytes());
      out.flush();
      headers.get(5, TimeUnit.SECONDS);
      out.write(zip);
    });
    try (PageFetch first = new PageFetch(proxy)) {
      PageProxy.Answer a = first.answer(new PageProxy.Ask("GET", "http://127.0.0.1:" + delayed + "/", null, Map.of()), null);
      headers.complete(true);
      try (InputStream in = a.body()) {
        check(in.read() == 'u', "the page hears the headers before a gzip stream starts");
      }
    }
    same("302 to " + at + "/there?a=b#c", () -> fetched(at + "/go"), "a redirect keeps the fragment for the page");
    same(at + "/sign/in?step=2#done", () -> PageReader.resolved(at + "/sign/in?step=1", "?step=2#done"), "a new query keeps the path");
    same(at + "/login?q={1}|2", () -> PageReader.resolved(at + "/s?f=a|b", "/login?q={1}|2"), "what WebKit leaves as it is in a query");
    same("https://h.test/d/%7Bx%7D/?a=%27b#c%20d", () -> PageReader.resolved("https://h.test/a/b/c?q", "HTTPS://me@H.test:443/d/./e/../{x}/?a='b#c d"), "and what it does not");
    same("https://h.test/a/x/", () -> PageReader.resolved("https://h.test/a/b/c", "../x/."), "a path from the one there is");
    same("https://h.test/a?b#c", () -> PageReader.resolved("https://h.test/a?b", "#c"), "a #place alone");
    same("http://[::1]:8080/%C3%A9", () -> PageReader.resolved("http://h.test", "//[::1]:8080/\u00c3\u00a9"), "another host, and UTF-8");
    same("app://done?a={b}", () -> PageReader.resolved("https://h.test/", "app://done?a={b}"), "an app's own is left as it is");

    System.out.println("== what goes wrong");
    broken(at + "/cut", null, "an answer that is cut");
    broken(at + "/head-cut", PageProxy.Reason.OTHER, "within its head");
    broken(at + "/silent", PageProxy.Reason.RESET, "a server that says nothing");
    broken("http://127.0.0.1:" + freePort() + "/", PageProxy.Reason.REFUSED, "nobody is there");
    broken("https://bad.localhost:" + other + "/", PageProxy.Reason.BAD_CERTIFICATE, "a certificate nobody trusts");
    broken("https://my_app.test:1/", PageProxy.Reason.TLS, "a name Java's TLS does not take");
    broken("http://" + NO_LOOKUP + ".test:80/", PageProxy.Reason.UNKNOWN_HOST, "a host nobody has");

    System.out.println("== what nobody waits for");
    PageFetch f = new PageFetch(proxy);
    PageProxy.Answer a = f.answer(new PageProxy.Ask("GET", "http://127.0.0.1:" + waits + "/", null, Map.of()), null);
    check(new String(a.body().readNBytes(5)).equals("first"), "an answer comes as it is written");
    Thread.ofVirtual().start(() -> {
      Conditions.sleep(200);
      f.close();
    });
    check(got(() -> "" + a.body().read()).contains("Exception"), "a read that waits ends with it");
    check(!hungUp.get(5, TimeUnit.SECONDS).isEmpty() && proxy.connections() == 0, "and so does the server's side; open now: " + proxy.connections());
    check(got(() -> f.answer(new PageProxy.Ask("GET", at + "/a", null, Map.of()), null).toString()).contains("Exception"), "one that has ended asks nobody");
    check(proxy.connections() == 0, "a cancelled request does not leave a connection behind");
  }

  /** The first reply reaches the page before the request's flush returns. The next request belongs to the app. */
  private static void fastReply() throws IOException {
    CompletableFuture<Void> asked = new CompletableFuture<>(), answered = new CompletableFuture<>(), ended = new CompletableFuture<>();
    ByteArrayOutputStream sent = new ByteArrayOutputStream() {
      @Override public void flush() {
        asked.complete(null);
        answered.orTimeout(5, TimeUnit.SECONDS).join();
      }
    };
    Socket page = new Socket() {
      @Override public OutputStream getOutputStream() { return OutputStream.nullOutputStream(); }
    };
    Socket server = new Socket() {
      @Override public OutputStream getOutputStream() { return sent; }
      @Override public void close() { ended.complete(null); }
      @Override public void shutdownOutput() { close(); }
    };
    PageProxy.Conn c = new PageProxy.Conn(page);
    c.piped = true;
    InputStream reply = new ByteArrayInputStream("reply".getBytes()) {
      @Override public int read(byte[] b, int off, int len) {
        if (available() > 0) asked.orTimeout(5, TimeUnit.SECONDS).join();
        else {  // The proxy wrote the reply and is back for more. Let the first flush finish now.
          c.retire();
          answered.complete(null);
          ended.orTimeout(5, TimeUnit.SECONDS).join();
        }
        return super.read(b, off, len);
      }
    };
    PageProxy.pipe(c, page, server, "first".getBytes(), new ByteArrayInputStream("second".getBytes()), reply);
    check(sent.toString().equals("first") && !c.closed(), "after a fast reply only the first request went to the server: " + sent);
  }

  private static void profileMemory() {
    String url = "https://example.test/target";
    for (String mark : new String[] {null, "view.0"}) {
      PageReader.Memory memory = new PageReader.Memory();
      PageProxy.Ask first = new PageProxy.Ask("GET", url, mark, Map.of(), 0);
      PageProxy.Ask other = new PageProxy.Ask("GET", url, mark, Map.of(), 7);
      memory.leads(other, url + "#part");
      memory.failed(other);
      check(!memory.ledTo(first) && !memory.justLeft(first), "another profile cannot consume a redirect or retry");
      memory.leads(other, url);
      memory.failed(other);
      memory.leads(first, url + "#part");
      memory.failed(first);
      memory.anew(0, url);
      check(!memory.ledTo(first) && !memory.justLeft(first), "an explicit load clears its own redirect and retry");
      check(memory.ledTo(other) && memory.justLeft(other), "another profile keeps its redirect and retry");
    }
  }

  private static void asked() throws Exception {
    profileMemory();
    Net.configure();
    proxy = PageProxy.start(false, false, h -> h.equals("hsts.localhost"));
    int h1 = tls(servers, "h1.localhost", null, PageProxyCheck::http1), h2 = tls(servers, "h2.localhost", "h2", (s, in, out) -> H2RuleCheck.serve(s));
    int plain = serve(PageProxyCheck::moody), hsts = tls(servers, "hsts.localhost", null, PageProxyCheck::http1);
    HttpClient page = page(proxy.leafKey());

    System.out.println("== connections from before");
    fastReply();
    Socket kept = tunnel("h1.localhost:" + plain), talks = tunnel("h1.localhost:" + plain);
    same("200 /a 1", () -> one(kept, "/a"), "a page's connection");
    CompletableFuture<String> events = new CompletableFuture<>();
    Thread.ofVirtual().start(() -> events.complete(got(() -> page.send(request("https://h1.localhost:" + h1 + "/sse"), HttpResponse.BodyHandlers.ofString()).body())));
    Thread.sleep(350);
    same("200 /b 1", () -> one(talks, "/b"), "and another");
    CompletableFuture<String> late = new CompletableFuture<>();
    same("200 HTTP_2 /b", () -> get(page, "https://h2.localhost:" + h2 + "/b"), "and one of HTTP/2");
    Thread.ofVirtual().start(() -> late.complete(got(() -> get(page, "https://h2.localhost:" + h2 + "/later"))));
    Thread.sleep(100);
    proxy.ask(PageProxyCheck::app);
    check(asks.isEmpty(), "what was asked before is not the app's");
    same("200 /mine", () -> one(kept, "/mine"), "the next request on one is");
    byte[] posted = new byte[400_000];
    same("200 " + sum(posted), () -> one(talks, "POST", "/sum", "", posted), "or, left to the server, reaches it: a POST");
    check(asks.size() == 2, "both were asked about: " + asks);
    same("200 HTTP_1_1 /mine", () -> get(page, "https://h2.localhost:" + h2 + "/mine"), "of HTTP/2 a page makes another connection");
    same("200 HTTP_2 /later", late::join, "and what is on its way on the old one ends as it would have");
    same("data: 0\n\ndata: 1\n\ndata: 2\n\n", events::join, "one in the middle of an answer ends as it would have");

    // SETTINGS, HEADERS without END_HEADERS, CONTINUATION with it, DATA: byte by byte, told after the HEADERS.
    ByteArrayOutputStream said = new ByteArrayOutputStream();
    PageProxy.Frames f = new PageProxy.Frames(new Socket() {
      @Override public OutputStream getOutputStream() {
        return said;
      }
    });
    byte[][] frames = {{0, 0, 0, 4, 0, 0, 0, 0, 0}, {0, 0, 1, 1, 0, 0, 0, 0, 1, 7}, {0, 0, 1, 9, 4, 0, 0, 0, 1, 8}, {0, 0, 1, 0, 1, 0, 0, 0, 1, 9}};
    StringBuilder order = new StringBuilder();
    for (int i = 0; i < frames.length; i++) {
      for (byte b : frames[i]) f.write(new byte[] {b}, 1);
      if (i == 1) f.goAway();
    }
    ByteArrayInputStream all = new ByteArrayInputStream(said.toByteArray());
    for (byte[] h; (h = all.readNBytes(9)).length == 9; all.skip(h[2])) order.append(h[3]).append(' ');
    check(order.toString().equals("4 1 9 7 0 "), "the page is told between two frames, but not within a head: " + order);

    System.out.println("== the app is asked first");
    String tag = PageReader.TAG + ": v-1.1\r\n";
    try (Socket s = tunnel(NO_LOOKUP + ".test:80")) {
      same("200 /mine", () -> one(s, "GET", "/mine", tag, new byte[0]), "about a host nobody has");
      same("200 " + "/mine-long".repeat(100_000), () -> one(s, "/mine-long"), "a long answer, on the same connection");
      same("404 ", () -> one(s, "/mine-nothing"), "nothing");
      same("200", () -> one(s, "HEAD", "/mine", "", new byte[0]), "HEAD");
      same("200 /mine", () -> one(s, "POST", "/mine", "", new byte[300_000]), "a POST whose body nobody wants");
      same("200 /mine", () -> one(s, "/mine"), "and what comes after it");
      check(!got(() -> one(s, "/mine-cut")).startsWith("200"), "a stream that breaks is no whole answer");
    }
    check(asks.contains("GET http://" + NO_LOOKUP + ".test/mine by v-1.1"), "by its address and view: " + asks.getFirst().replace(NO_LOOKUP, "x..."));
    check(soon(() -> closed.get() == 8, 2000), "each stream is closed: " + closed);
    same("200 HTTP_1_1 /mine", () -> get(page, "https://h2.localhost:" + h2 + "/mine"), "over TLS");
    check(got(() -> get(page, "https://" + NO_LOOKUP.substring(1) + ".test/other")).contains("Exception"), "a host nobody has, nor the app");

    System.out.println("== what it leaves is the server's");
    try (Socket s = tunnel("h1.localhost:" + plain)) {
      same("200 /a 1", () -> one(s, "/a"), "a request");
      same("200 /b 2", () -> one(s, "/b"), "the next, on the same connection to the server");
      String head = got(() -> one(s, "GET", "/head", tag + "X-Own: 1\r\n", new byte[0]));
      check(head.equals("200 GET /head HTTP/1.1|Host: x|X-Own: 1"), "as it was, but for the view: " + head);
      same("200 abcde", () -> one(s, "/chunks"), "in chunks, with a trailer");
      same("304", () -> one(s, "/none"), "an answer without a body, whatever it says");
      same("200", () -> one(s, "HEAD", "/a", "", new byte[0]), "HEAD");
      byte[] big = new byte[500_000];
      new java.util.Random(2).nextBytes(big);
      same("200 " + sum(big), () -> one(s, "POST", "/sum", "", big), "a POST");
      same("200 /early 8", () -> one(s, "/early"), "words before the answer");
      same("200 /mine", () -> one(s, "/mine"), "the app's in between");
      same("200 /once 9", () -> one(s, "/once"), "the server hangs up after this one");
      Thread.sleep(100);
      same("200 /a 1", () -> one(s, "/a"), "and is asked on another connection for the next");
      same("302 ", () -> one(s, "/go"), "a redirect");
      asks.clear();
      same("200 /there?a=b 3", () -> one(s, "/there?a=b"), "where it leads");
      check(asks.isEmpty(), "is not asked about: " + asks);
      same("200 /there?a=b 4", () -> one(s, "/there?a=b"), "a second time");
      check(asks.size() == 1, "it is: " + asks);
      same("200 to the end", () -> one(s, "/end"), "an answer that ends with the connection");
      check(s.getInputStream().read() < 0, "ends the page's too");
    }
    try (Socket s = tunnel("h1.localhost:" + plain)) {
      same("200 wide", () -> one(s, "/wide"), "a server's long headers");
      same("302 ", () -> one(s, "/upper"), "a redirect that writes its host large");
      asks.clear();
      same("200 /there?a=b 3", () -> one(s, "/there?a=b"), "where it leads");
      check(asks.isEmpty(), "is known all the same: " + asks);
    }
    for (String path : List.of("/cut", "/head-cut", "/silent")) {
      same("reset", () -> {
        try (Socket s = tunnel("h1.localhost:" + plain)) {
          s.getOutputStream().write(("GET " + path + " HTTP/1.1\r\nHost: x\r\n\r\n").getBytes());
          return "looks complete after " + s.getInputStream().readAllBytes().length + " bytes";
        } catch (IOException e) {
          return "reset";
        }
      }, path + " is no complete answer");
    }
    same("echo: hi", () -> socket(page, "wss://h1.localhost:" + h1 + "/ws"), "a WebSocket over TLS");
    check(asks.stream().noneMatch(a -> a.contains("/ws")), "which is not asked about");
    same("200 HTTP_1_1 /a", () -> get(page, "https://h1.localhost:" + h1 + "/a"), "https");
    events(page, "https://h1.localhost:" + h1 + "/sse");
    int strange = tls(stranger, "strange.localhost", null, PageProxyCheck::http1);
    long since = System.nanoTime();
    failing(page, "https://strange.localhost:" + strange, PageProxy.Reason.BAD_CERTIFICATE, since, "a server this machine cannot verify");
    failing(page, "https://dead.localhost:" + freePort(), PageProxy.Reason.REFUSED, since, "a server that is not there");
    same("the server's", () -> whose("hsts.localhost:" + hsts, "hsts.localhost"), "a page that takes only the server's certificate gets that");
    check(!proxy.asks("hsts.localhost", true) && !proxy.asks("127.0.0.1", false) && !proxy.asks("[2001:db8::1]", false) && !proxy.asks("LOCALHOST", true) && !proxy.asks("my_app.localhost", true)
        && proxy.asks("my_app.localhost", false) && proxy.asks("h1.localhost", true) && proxy.asks("nowhere.test", false), "and says so");
    same("the server's", () -> whose("my_app.localhost:" + h1, null), "so does one whose host has a name Java's TLS does not take");

    System.out.println("== what stays");
    // A page that gives up while the server thinks.
    proxy.closeConnections();
    check(soon(() -> proxy.connections() == 0, 2000), "nothing is left of what was before: " + proxy.connections());
    int before = 0;
    Socket gone = tunnel("h1.localhost:" + h1Slow());
    gone.getOutputStream().write("GET /slow HTTP/1.1\r\nHost: x\r\n\r\n".getBytes());
    check(soon(() -> proxy.connections() > before, 2000), "a request on its way");
    gone.close();
    check(soon(() -> proxy.connections() <= before, 500), "ends with its page: " + before + " before, " + proxy.connections() + " now");
    int slow = h1Slow();
    for (int i = 1; i <= 2; i++) {
      asks.clear();
      try (Socket s = tunnel("h1.localhost:" + slow)) {
        s.getOutputStream().write("GET /slow HTTP/1.1\r\nHost: x\r\n\r\n".getBytes());
        check(soon(() -> !asks.isEmpty(), 2000), "the app is asked" + (i == 1 ? "" : " again, as nothing had failed"));
        Thread.sleep(50);
      }
      Thread.sleep(50);
    }
    proxy.ask(null);
    proxy.closeConnections();
    same("200 HTTP_2 /b", () -> get(page(proxy.leafKey()), "https://h2.localhost:" + h2 + "/b"), "with nobody to ask it is a pipe again");
  }

  /** A server that never answers. */
  private static int h1Slow() throws IOException {
    return serve((s, in, out) -> in.readAllBytes());
  }

  private static void answered() throws Exception {
    int plain = serve(PageProxyCheck::moody), local = tls(servers, "a.localhost", null, PageProxyCheck::http1);
    System.setProperty("apksim.networkHost", "shop.test=127.0.0.1:" + plain);
    Net.configure();
    proxy = PageProxy.start(false, true, h -> h.equals("hsts.test"));
    proxy.ask(PageProxyCheck::app);
    HttpClient page = page(proxy.leafKey());
    same("200 HTTP_1_1 /mine", () -> get(page, "https://shop.test/mine"), "what the app answers");
    same("200 HTTP_1_1 /mine", () -> get(page, "https://hsts.test/mine"), "never carried untouched");
    for (String[] to : new String[][] {{"http://shop.test", "80"}, {"https://a.localhost:" + local, "" + local}, {"http://203.0.113.9", "80"}}) {
      URI u = URI.create(to[0]);
      long since = System.nanoTime();
      check(!got(() -> one(tunnel(u.getHost() + ":" + to[1]), "/other")).startsWith("200"), "nothing else of " + to[0].replaceAll(":[0-9]+$", ""));
      if (!to[0].startsWith("https")) check(proxy.failure(u.getHost(), 80, since).reason() == PageProxy.Reason.BLOCKED, "for want of the permission");
    }
    broken("http://127.0.0.1:" + plain + "/", PageProxy.Reason.BLOCKED, "nor a server of this machine, for a request made here for a page");
    proxy.ask(null);
    proxy.closeConnections();
    same("HTTP/1.1 502 Bad Gateway BLOCKED", () -> refused("shop.test", 443), "nor with nobody to ask");
    check(!Net.command(new String[] {"network", "failures"}).contains("DNS lookup"), "no name was looked up: " + Net.command(new String[] {"network", "failures"}));
  }

  // ------------------------------------------------------------------ the page's side

  private static final AtomicInteger trusted = new AtomicInteger();

  /** Takes a certificate with one key, whoever signed it, as WebKit's caller will. The JDK checks the name besides. */
  private static X509TrustManager only(PublicKey key) {
    return new X509TrustManager() {
      public void checkClientTrusted(X509Certificate[] c, String a) {}

      public void checkServerTrusted(X509Certificate[] c, String a) throws CertificateException {
        if (!c[0].getPublicKey().equals(key)) throw new CertificateException("another key");
        trusted.incrementAndGet();
      }

      public X509Certificate[] getAcceptedIssuers() {
        return new X509Certificate[0];
      }
    };
  }

  /** Takes any certificate and keeps its key. */
  private static X509TrustManager any(PublicKey[] key) {
    return new X509TrustManager() {
      public void checkClientTrusted(X509Certificate[] c, String a) {}

      public void checkServerTrusted(X509Certificate[] c, String a) {
        key[0] = c[0].getPublicKey();
      }

      public X509Certificate[] getAcceptedIssuers() {
        return new X509Certificate[0];
      }
    };
  }

  private static HttpClient page(PublicKey key) throws Exception {
    SSLContext t = SSLContext.getInstance("TLS");
    t.init(null, new TrustManager[] {only(key)}, null);
    return HttpClient.newBuilder().sslContext(t).connectTimeout(Duration.ofSeconds(10))
        .proxy(ProxySelector.of(new InetSocketAddress(InetAddress.getLoopbackAddress(), proxy.port())))
        .authenticator(new Authenticator() {
          @Override
          protected PasswordAuthentication getPasswordAuthentication() {
            return new PasswordAuthentication(proxy.user(), proxy.password().toCharArray());
          }
        }).build();
  }

  private static HttpRequest request(String url) {
    return HttpRequest.newBuilder(URI.create(url)).timeout(Duration.ofSeconds(10)).build();
  }

  private static String get(HttpClient c, String url) throws Exception {
    HttpResponse<String> r = c.send(request(url), HttpResponse.BodyHandlers.ofString());
    return r.statusCode() + " " + r.version() + " " + r.body().replaceFirst("\\?.*", "");
  }

  private static String post(HttpClient c, String url, byte[] body) throws Exception {
    HttpResponse<String> r = c.send(HttpRequest.newBuilder(URI.create(url)).timeout(Duration.ofSeconds(10)).POST(HttpRequest.BodyPublishers.ofByteArray(body)).build(), HttpResponse.BodyHandlers.ofString());
    return r.statusCode() + " " + r.body();
  }

  private static String socket(HttpClient c, String url) throws Exception {
    CompletableFuture<String> said = new CompletableFuture<>();
    WebSocket w = c.newWebSocketBuilder().buildAsync(URI.create(url), new WebSocket.Listener() {
      @Override
      public CompletionStage<?> onText(WebSocket s, CharSequence d, boolean last) {
        said.complete(d.toString());
        return null;
      }
    }).get(5, TimeUnit.SECONDS);
    w.sendText("hi", true);
    String r = said.get(5, TimeUnit.SECONDS);
    w.abort();
    return r;
  }

  /** Three events 300 ms apart, which must not arrive as one. */
  private static void events(HttpClient c, String url) {
    same("three, apart", () -> {
      InputStream in = c.send(request(url), HttpResponse.BodyHandlers.ofInputStream()).body();
      long[] at = new long[3];
      for (int i = 0; i < 3; i++) {
        String l = Net.readLine(in);
        at[i] = System.nanoTime();
        if (!("data: " + i).equals(l)) return "event " + i + " is " + l;
        Net.readLine(in);
      }
      long ms = (at[2] - at[0]) / 1_000_000;
      return ms > 200 ? "three, apart" : "all within " + ms + " ms";
    }, "events as they are sent");
  }

  private static void failing(HttpClient page, String url, PageProxy.Reason want, long since, String what) {
    String r = got(() -> get(page, url + "/"));
    PageProxy.Failure f = proxy.failure(URI.create(url).getHost(), URI.create(url).getPort(), since);
    check(!r.startsWith("200") && f != null && f.reason() == want, what + ": " + f);
  }

  private static String basic(String password) {
    return Base64.getEncoder().encodeToString((proxy.user() + ":" + password).getBytes());
  }

  private static String connect(String target, String password) {
    return connect(target, proxy.user(), password);
  }

  private static String connect(String target, String user, String password) {
    String encoded = Base64.getEncoder().encodeToString((user + ":" + password).getBytes(StandardCharsets.US_ASCII));
    return "CONNECT " + target + " HTTP/1.1\r\nHost: " + target + "\r\nProxy-Authorization: Basic " + encoded + "\r\n";
  }

  /** Sends a head (without its empty line) and reads one; the status line. */
  private static String ask(Socket s, String head) throws IOException {
    s.getOutputStream().write((head + "\r\n").getBytes(StandardCharsets.US_ASCII));
    String first = Net.readLine(s.getInputStream());
    for (String l; (l = Net.readLine(s.getInputStream())) != null && !l.isEmpty(); ) {}
    return first;
  }

  private static Socket tunnel(String target) throws IOException {
    Socket s = new Socket(InetAddress.getLoopbackAddress(), proxy.port());
    s.setSoTimeout(5000);
    String r = ask(s, connect(target, proxy.password()));
    if ("HTTP/1.1 200 Connection established".equals(r)) return s;
    s.close();
    throw new IOException(r);
  }

  private static String status(String target) {
    return got(() -> {
      tunnel(target).close();
      return "200";
    }).replaceFirst(".*HTTP/1.1 ([0-9]+).*", "$1");
  }

  /** The proxy's answer to a CONNECT that must fail, and the reason it keeps. */
  private static String refused(String host, int port) throws IOException {
    long since = System.nanoTime();
    try (Socket s = tunnel(host + ":" + port)) {
      return "connected";
    } catch (IOException e) {
      PageProxy.Failure f = proxy.failure(host, port, since - 300_000_000);
      return e.getMessage() + " " + (f == null ? null : f.reason());
    }
  }

  private static String http(Socket s, String path) throws IOException {
    return http(s, path, "x");
  }

  private static String http(Socket s, String path, String host) throws IOException {
    s.getOutputStream().write(("GET " + path + " HTTP/1.1\r\nHost: " + host + "\r\n\r\n").getBytes());
    return answer(s.getInputStream());
  }

  private static String answer(InputStream in) throws IOException {
    String first = Net.readLine(in);
    int length = 0;
    for (String l; (l = Net.readLine(in)) != null && !l.isEmpty(); ) if (l.toLowerCase().startsWith("content-length:")) length = Integer.parseInt(l.substring(15).strip());
    return first == null ? "nothing" : first.split(" ")[1] + " " + new String(in.readNBytes(length));
  }

  private static SSLSocket tlsTo(String target, String host, X509TrustManager trust) throws Exception {
    return layer(tunnel(target), host, trust);
  }

  private static SSLSocket layer(Socket raw, String host, X509TrustManager trust, String... alpn) throws Exception {
    SSLContext t = SSLContext.getInstance("TLS");
    t.init(null, new TrustManager[] {trust}, null);
    try {
      SSLSocket s = (SSLSocket) t.getSocketFactory().createSocket(raw, host, raw.getPort(), true);
      SSLParameters p = s.getSSLParameters();
      p.setApplicationProtocols(alpn);
      s.setSSLParameters(p);
      s.startHandshake();
      return s;
    } catch (IOException e) {
      raw.close();
      throw e;
    }
  }

  /** The protocol agreed on by a page that offers one. */
  private static Socket socksTunnel(String host, int port, String user, String pass) throws IOException {
    Socket s = new Socket(InetAddress.getLoopbackAddress(), proxy.port());
    s.setSoTimeout(5000);
    OutputStream out = s.getOutputStream();
    InputStream in = s.getInputStream();
    out.write(new byte[] {0x05, 0x01, 0x02});
    out.flush();
    byte[] m = in.readNBytes(2);
    if (m.length != 2 || m[0] != 0x05 || m[1] != 0x02) { s.close(); throw new IOException("socks5 method rejected"); }
    byte[] ub = user.getBytes(StandardCharsets.ISO_8859_1), pb = pass.getBytes(StandardCharsets.ISO_8859_1);
    out.write(0x01); out.write(ub.length); out.write(ub); out.write(pb.length); out.write(pb);
    out.flush();
    byte[] a = in.readNBytes(2);
    if (a.length != 2 || a[1] != 0x00) { s.close(); throw new IOException("socks5 auth failed"); }
    byte[] hb = host.getBytes(StandardCharsets.ISO_8859_1);
    out.write(new byte[] {0x05, 0x01, 0x00, 0x03, (byte) hb.length});
    out.write(hb);
    out.write((port >> 8) & 0xff); out.write(port & 0xff);
    out.flush();
    byte[] r = in.readNBytes(10);
    if (r.length != 10 || r[1] != 0x00) { s.close(); throw new IOException("socks5 connect failed: " + (r.length > 1 ? r[1] : -1)); }
    return s;
  }

  private static String socksReq(Socket s, String path, String host, String extraHeaders) throws IOException {
    s.getOutputStream().write(("GET " + path + " HTTP/1.1\r\nHost: " + host + "\r\n" + extraHeaders + "Connection: close\r\n\r\n").getBytes(StandardCharsets.ISO_8859_1));
    s.getOutputStream().flush();
    InputStream in = s.getInputStream();
    String first = Net.readLine(in);
    int len = 0;
    for (String l; !(l = Net.readLine(in)).isEmpty(); ) {
      if (l.toLowerCase().startsWith("content-length:")) len = Integer.parseInt(l.substring(15).strip());
    }
    return first.split(" ")[1] + " " + new String(in.readNBytes(len), StandardCharsets.UTF_8);
  }

  private static void echoPost(Socket s, InputStream in, OutputStream out) throws Exception {
    String first = Net.readLine(in);
    if (first == null || !first.contains(" ")) return;
    String[] parts = first.split(" ");
    int len = 0;
    boolean leaked = false;
    for (String l; !(l = Net.readLine(in)).isEmpty(); ) {
      String low = l.toLowerCase();
      if (low.startsWith("content-length:")) len = Integer.parseInt(l.substring(15).strip());
      if (low.startsWith("x-apksim-")) leaked = true;
    }
    String body = new String(in.readNBytes(len), StandardCharsets.UTF_8);
    byte[] resp = (parts[0] + " " + parts[1] + " [" + body + "] leaked=" + leaked).getBytes(StandardCharsets.UTF_8);
    out.write(("HTTP/1.1 200 OK\r\nContent-Length: " + resp.length + "\r\nConnection: close\r\n\r\n").getBytes(StandardCharsets.ISO_8859_1));
    out.write(resp);
    out.flush();
  }

  private static String offering(String target, String alpn) throws Exception {
    try (SSLSocket s = layer(tunnel(target), target.replaceFirst(":.*", ""), any(new PublicKey[1]), alpn)) {
      return s.getApplicationProtocol();
    }
  }

  private static String whose(String target, String host) throws Exception {
    PublicKey[] key = new PublicKey[1];
    tlsTo(target, host, any(key)).close();
    return key[0].equals(proxy.leafKey()) ? "ours" : key[0].equals(servers.leafPublicKey()) ? "the server's" : "a stranger's";
  }

  /** A page that ends within its handshake, once the server's certificate has come: after saying `last`, if not null. */
  private static String hangUp(String target, byte[] last) throws Exception {
    javax.net.ssl.SSLEngine e = SSLContext.getDefault().createSSLEngine("x.localhost", 443);
    e.setUseClientMode(true);
    e.setEnabledProtocols(new String[] {"TLSv1.2"});  // where an alert at this point is in the clear
    java.nio.ByteBuffer hello = java.nio.ByteBuffer.allocate(32 * 1024);
    e.wrap(java.nio.ByteBuffer.allocate(0), hello);
    try (Socket s = tunnel(target)) {
      s.getOutputStream().write(hello.array(), 0, hello.position());
      s.getInputStream().read(new byte[1 << 14]);
      if (last != null) {
        s.getOutputStream().write(last);
        while (s.getInputStream().read() >= 0) {}
      }
    }
    return "";
  }

  // ------------------------------------------------------------------ servers

  interface Handler {
    void serve(Socket s, InputStream in, OutputStream out) throws Exception;
  }

  private static int serve(Handler h) throws IOException {
    ServerSocket ss = new ServerSocket(0, 200, InetAddress.getLoopbackAddress());
    serve(ss, h);
    return ss.getLocalPort();
  }

  private static Thread serve(ServerSocket ss, Handler h) {
    Thread t = new Thread(() -> {
      while (true) {
        try {
          Socket c = ss.accept();
          Thread.ofVirtual().start(() -> {
            try (c) {
              h.serve(c, c.getInputStream(), c.getOutputStream());
            } catch (Exception e) {
              // the client went away
            }
          });
        } catch (IOException e) {
          return;
        }
      }
    }, "check-server");
    t.setDaemon(true);
    t.start();
    return t;
  }

  /** A server with a certificate for `host` from `ca`, that takes `alpn` alone (null: names no protocol). */
  private static int tls(DeviceCa ca, String host, String alpn, Handler h) throws Exception {
    return serve(tlsHandler(ca, host, alpn, h));
  }

  private static Handler tlsHandler(DeviceCa ca, String host, String alpn, Handler h) throws Exception {
    Map<Socket, String> names = new ConcurrentHashMap<>();
    SSLContext t = ca.serving(names);
    return (s, in, out) -> {
      SSLSocket x = (SSLSocket) t.getSocketFactory().createSocket(s, null, true);
      names.put(x, host);
      try (x) {
        if (alpn != null) {
          SSLParameters p = x.getSSLParameters();
          p.setApplicationProtocols(new String[] {alpn});
          x.setSSLParameters(p);
        }
        x.startHandshake();
        h.serve(x, x.getInputStream(), x.getOutputStream());
      } finally {
        names.remove(x);
      }
    };
  }

  private static void http1(Socket s, InputStream in, OutputStream out) throws Exception {
    while (true) {
      String first = Net.readLine(in);
      if (first == null || !first.contains(" ")) return;
      String path = first.split(" ")[1], key = null;
      int length = 0;
      for (String l; !(l = Net.readLine(in)).isEmpty(); ) {
        String low = l.toLowerCase();
        if (low.startsWith("sec-websocket-key:")) key = l.substring(18).strip();
        if (low.startsWith("content-length:")) length = Integer.parseInt(l.substring(15).strip());
      }
      byte[] body = path.getBytes();
      switch (path) {
        case "/ws" -> {
          String accept = Base64.getEncoder().encodeToString(MessageDigest.getInstance("SHA-1").digest((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").getBytes()));
          out.write(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + accept + "\r\n\r\n").getBytes());
          byte[] f = in.readNBytes(8);  // a masked text frame of two letters
          byte[] said = {'e', 'c', 'h', 'o', ':', ' ', (byte) (f[6] ^ f[2]), (byte) (f[7] ^ f[3])};
          out.write(new byte[] {(byte) 0x81, (byte) said.length});
          out.write(said);
          out.flush();
          in.read();
          return;
        }
        case "/sse" -> {
          out.write("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n".getBytes());
          for (int i = 0; i < 3; i++) {
            if (i > 0) Thread.sleep(300);
            out.write(("data: " + i + "\n\n").getBytes());
            out.flush();
          }
          return;
        }
        case "/cut" -> {
          out.write("HTTP/1.1 200 OK\r\n\r\nhalf of".getBytes());
          out.flush();
          Thread.sleep(200);
          s.setSoLinger(true, 0);
          return;
        }
        case "/never" -> {
          Thread.sleep(20_000);
          return;
        }
        case "/slow" -> {
          in.readAllBytes();
          Thread.sleep(500);
        }
        case "/sum" -> body = sum(in.readNBytes(length)).getBytes();
        case "/zeros" -> body = new byte[5_000_000];
        default -> { }
      }
      out.write(("HTTP/1.1 200 OK\r\nContent-Length: " + body.length + "\r\n\r\n").getBytes());
      out.write(body);
      out.flush();
    }
  }

  private static String sum(byte[] b) throws Exception {
    return b.length + ":" + Base64.getEncoder().encodeToString(Arrays.copyOf(MessageDigest.getInstance("SHA-256").digest(b), 9));
  }

  private static int freePort() throws IOException {
    try (ServerSocket s = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) {
      return s.getLocalPort();
    }
  }

  // ------------------------------------------------------------------ what this process holds

  private static long descriptors() {
    return ((com.sun.management.UnixOperatingSystemMXBean) ManagementFactory.getOperatingSystemMXBean()).getOpenFileDescriptorCount();
  }

  /** The proxy's threads for connections: virtual ones, which only a thread dump lists. */
  private static int threads() {
    try {
      Path dir = Files.createTempDirectory("apksim-page-threads"), f = dir.resolve("dump");
      ManagementFactory.getPlatformMXBean(com.sun.management.HotSpotDiagnosticMXBean.class)
          .dumpThreads(f.toString(), com.sun.management.HotSpotDiagnosticMXBean.ThreadDumpFormat.TEXT_PLAIN);
      String dump = Files.readString(f);
      Files.delete(f);
      Files.delete(dir);
      return dump.split("apksim-webview-conn", -1).length - 1;
    } catch (IOException e) {
      throw new java.io.UncheckedIOException(e);
    }
  }
}
