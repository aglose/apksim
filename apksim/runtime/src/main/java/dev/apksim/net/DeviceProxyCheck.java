package dev.apksim.net;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.NetworkInterface;
import java.net.ProxySelector;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyStore;
import java.security.cert.X509Certificate;
import java.time.Duration;
import java.util.Base64;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.atomic.AtomicInteger;
import javax.net.ssl.KeyManagerFactory;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLServerSocket;
import javax.net.ssl.TrustManagerFactory;

/**
 * A device session's inspector proxy without a device (issue 707, scripts/check-device-proxy.sh): {@link DeviceProxy}
 * driven by the JDK's HTTP client as a device's app drives it through its proxy setting, against servers on this
 * machine's LAN address (loopback means the device's own to the proxy). Three CAs: the inspector's, which a client
 * "with the CA installed" trusts; the servers', which this machine's engine is told to trust and a client "without the
 * CA" trusts; and a stranger's, which only its own client trusts (a server this machine cannot verify).
 */
final class DeviceProxyCheck {
  private DeviceProxyCheck() {}

  private static int failures;
  private static volatile boolean mine = true;
  private static final AtomicInteger changes = new AtomicInteger(), loopbacks = new AtomicInteger();

  private static void check(boolean ok, String what) {
    System.out.println((ok ? "ok   " : "FAIL ") + what);
    if (!ok) failures++;
  }

  public static void main(String[] args) throws Exception {
    InetAddress lan = null;
    for (NetworkInterface ni : Collections.list(NetworkInterface.getNetworkInterfaces())) {
      for (InetAddress a : Collections.list(ni.getInetAddresses())) {
        if (!a.isLoopbackAddress() && !a.isLinkLocalAddress() && a instanceof java.net.Inet4Address) lan = a;
      }
    }
    if (lan == null) {
      System.out.println("no LAN address: the proxy takes loopback for the device's own, so this check needs one");
      System.exit(System.getenv("CI") != null ? 1 : 0);
    }
    String ip = lan.getHostAddress();
    Path tmp = Files.createTempDirectory("apksim-device-proxy-check");
    DeviceCa inspector = DeviceCa.ensure(tmp.resolve("inspector")), servers = DeviceCa.ensure(tmp.resolve("servers")), stranger = DeviceCa.ensure(tmp.resolve("stranger"));

    // The CA itself: read back from its files, its leaves verified as a client verifies them.
    DeviceCa again = DeviceCa.ensure(tmp.resolve("inspector"));
    check(again.certificate().equals(inspector.certificate()), "the CA is kept: a second start reads the same certificate");
    check(inspector.certificate().getBasicConstraints() >= 0, "the CA's certificate is a CA's");
    X509Certificate leaf = inspector.leaf("api.example.test");
    leaf.verify(inspector.certificate().getPublicKey());
    leaf.checkValidity();
    check(leaf.getSubjectAlternativeNames().toString().contains("api.example.test") && leaf.getBasicConstraints() < 0, "a leaf names its host and is no CA");
    check(inspector.leaf(ip).getSubjectAlternativeNames().toString().contains(ip), "a leaf for an address names the address");
    check(inspector.subjectHashOld().matches("[0-9a-f]{8}") && inspector.pem().startsWith("-----BEGIN CERTIFICATE-----"), "the CA's file name on a device and its PEM");
    check(Files.getPosixFilePermissions(tmp.resolve("inspector/ca.p8")).toString().equals("[OWNER_READ, OWNER_WRITE]")
        || Files.getPosixFilePermissions(tmp.resolve("inspector/ca.p8")).size() == 2, "the CA's key is its owner's alone");
    try {
      Process o = new ProcessBuilder("openssl", "x509", "-noout", "-subject_hash_old", "-in", tmp.resolve("inspector/ca.crt").toString()).redirectErrorStream(true).start();
      String h = new String(o.getInputStream().readAllBytes(), StandardCharsets.UTF_8).strip();
      if (o.waitFor() == 0 && h.matches("[0-9a-f]{8}")) check(h.equals(inspector.subjectHashOld()), "the device's file name for the CA is what openssl computes (" + h + ")");
    } catch (IOException noOpenssl) {
      System.out.println("skip the file name against openssl: none on PATH");
    }

    // A ClientHello as a client sends it: the name and the protocols read from its bytes.
    javax.net.ssl.SSLEngine eng = SSLContext.getDefault().createSSLEngine("api.example.test", 443);
    eng.setUseClientMode(true);
    SSLParameters ep = eng.getSSLParameters();
    ep.setApplicationProtocols(new String[] {"h2", "http/1.1"});
    eng.setSSLParameters(ep);
    java.nio.ByteBuffer net = java.nio.ByteBuffer.allocate(32 * 1024);
    eng.wrap(java.nio.ByteBuffer.allocate(0), net);
    DeviceProxy.Hello hello = DeviceProxy.Hello.parse(java.util.Arrays.copyOf(net.array(), net.position()));
    check("api.example.test".equals(hello.sni()) && hello.alpn().equals(List.of("h2", "http/1.1")), "a ClientHello's name and protocols: " + hello);
    check(DeviceProxy.Hello.parse(new byte[] {0x16, 3, 1, 0, 2, 1, 0}).sni() == null, "a ClientHello cut short reads as none");

    Net.trustInline = servers.pem().getBytes(StandardCharsets.US_ASCII);
    com.sun.net.httpserver.HttpsServer https = com.sun.net.httpserver.HttpsServer.create(new InetSocketAddress(lan, 0), 16);
    https.setHttpsConfigurator(new com.sun.net.httpserver.HttpsConfigurator(serverContext(servers, ip)));
    com.sun.net.httpserver.HttpsServer strange = com.sun.net.httpserver.HttpsServer.create(new InetSocketAddress(lan, 0), 16);
    strange.setHttpsConfigurator(new com.sun.net.httpserver.HttpsConfigurator(serverContext(stranger, ip)));
    com.sun.net.httpserver.HttpServer http = com.sun.net.httpserver.HttpServer.create(new InetSocketAddress(lan, 0), 16);
    com.sun.net.httpserver.HttpServer own = com.sun.net.httpserver.HttpServer.create(new InetSocketAddress(InetAddress.getLoopbackAddress(), 0), 16);
    for (com.sun.net.httpserver.HttpServer s : List.of(https, strange, http, own)) {
      s.createContext("/", x -> {
        byte[] b = ("served " + x.getRequestURI().getPath()).getBytes(StandardCharsets.UTF_8);
        x.sendResponseHeaders(200, b.length);
        try (OutputStream o = x.getResponseBody()) {
          o.write(b);
        }
      });
      s.start();
    }
    SSLServerSocket h2 = (SSLServerSocket) serverContext(servers, ip).getServerSocketFactory().createServerSocket(0, 16, lan);
    SSLParameters sp = h2.getSSLParameters();
    sp.setApplicationProtocols(new String[] {"h2"});
    h2.setSSLParameters(sp);
    Thread acc = new Thread(() -> {
      while (true) {
        try {
          Socket c = h2.accept();
          Thread.ofVirtual().start(() -> H2RuleCheck.serve(c));
        } catch (IOException e) {
          return;
        }
      }
    });
    acc.setDaemon(true);
    acc.start();

    int ownPort = own.getAddress().getPort();
    DeviceProxy proxy = DeviceProxy.start(inspector, true, null, 32, new DeviceProxy.Device() {
      @Override
      public boolean mine() {
        return mine;
      }

      @Override
      public int loopback(int port) throws IOException {
        loopbacks.incrementAndGet();
        if (port != ownPort) throw new IOException("not the device's port");
        return port;
      }

      @Override
      public void changed() {
        changes.incrementAndGet();
      }
    });
    SSLContext withCa = clientContext(inspector), withoutCa = clientContext(servers), strangers = clientContext(stranger);
    String base = "https://" + ip + ":" + https.getAddress().getPort(), h2base = "https://" + ip + ":" + h2.getLocalPort();

    // The watchdog's question.
    check(raw(proxy.port(), "GET " + proxy.alivePath() + " HTTP/1.0\r\n\r\n").contains(proxy.alivePath()), "the watchdog's question is answered with its path");
    check(raw(proxy.port(), "GET /apksim-alive-0000 HTTP/1.0\r\n\r\n").startsWith("HTTP/1.0 404"), "another path is not");
    check(raw(proxy.port(), "GET / HTTP/1.1\r\nHost: x\r\n\r\n").startsWith("HTTP/1.1 400"), "a request that is not a proxy's is refused");

    // Decrypted: the app trusts the CA, the engine reads the exchange and its rules apply.
    HttpResponse<String> r = get(client(proxy, withCa, HttpClient.Version.HTTP_1_1), base + "/hello");
    check(r.statusCode() == 200 && r.body().equals("served /hello"), "HTTPS through the proxy: " + r.statusCode() + " " + r.body());
    check(row(base + "/hello") != null && row(base + "/hello").contains("\"status\":200"), "its exchange is a row: " + row(base + "/hello"));
    check(proxy.tls().equals("decrypting") && proxy.decrypted.get() >= 1, "TLS is decrypted");
    String added = Net.command(new String[] {"network", "rule", "add", "GET", base + "/mock*", "201", "0", "text/plain", Base64.getEncoder().encodeToString("mocked".getBytes())});
    check(added.startsWith("{"), "a rule is taken: " + added);
    r = get(client(proxy, withCa, HttpClient.Version.HTTP_1_1), base + "/mock/1");
    check(r.statusCode() == 201 && r.body().equals("mocked"), "the rule answers: " + r.statusCode() + " " + r.body());
    check(row(base + "/mock/1") != null && row(base + "/mock/1").contains("\"rule\":"), "and its row names the rule");

    // HTTP/2: the app offers h2, the server picks it, and the app gets it.
    r = get(client(proxy, withCa, HttpClient.Version.HTTP_2), h2base + "/two");
    check(r.statusCode() == 200 && r.body().equals("/two") && r.version() == HttpClient.Version.HTTP_2, "HTTP/2 through the proxy: " + r.statusCode() + " " + r.version() + " " + r.body());
    check(row(h2base + "/two") != null && row(h2base + "/two").contains("HTTP/2"), "its row says HTTP/2: " + row(h2base + "/two"));
    Net.command(new String[] {"network", "rule", "add", "GET", h2base + "/mock*", "202", "0", "text/plain", Base64.getEncoder().encodeToString("mocked2".getBytes())});
    r = get(client(proxy, withCa, HttpClient.Version.HTTP_2), h2base + "/mock");
    check(r.statusCode() == 202 && r.body().equals("mocked2"), "a rule answers an HTTP/2 stream: " + r.statusCode() + " " + r.body());
    r = get(client(proxy, withCa, HttpClient.Version.HTTP_2), base + "/both");
    check(r.statusCode() == 200 && r.version() == HttpClient.Version.HTTP_1_1, "an app offering both gets HTTP/1.1 from a server without h2: " + r.version());

    // Plain HTTP.
    String plain = "http://" + ip + ":" + http.getAddress().getPort();
    r = get(client(proxy, null, HttpClient.Version.HTTP_1_1), plain + "/clear");
    check(r.statusCode() == 200 && r.body().equals("served /clear") && row(plain + "/clear") != null, "plain HTTP through the proxy, listed: " + r.statusCode() + " " + r.body() + " " + row(plain + "/clear"));

    // The device's own loopback: carried to the device, never this machine's.
    int before = loopbacks.get();
    r = get(client(proxy, null, HttpClient.Version.HTTP_1_1), "http://127.0.0.1:" + ownPort + "/own");
    check(r.statusCode() == 200 && r.body().equals("served /own") && loopbacks.get() > before, "a loopback target goes to the device's own port: " + r.statusCode());
    check(row("http://127.0.0.1:" + ownPort + "/own") == null, "and is not read");
    r = get(client(proxy, null, HttpClient.Version.HTTP_1_1), "http://127.0.0.1:" + (ownPort == 65535 ? 1 : ownPort + 1) + "/other");
    check(r.statusCode() == 502, "a loopback port the device does not have: " + r.statusCode());

    // Another app's connections: carried, never listed, never answered with the CA.
    mine = false;
    int listed = rows().size(), others = proxy.others.get();
    r = get(client(proxy, withoutCa, HttpClient.Version.HTTP_1_1), base + "/theirs");
    check(r.statusCode() == 200 && r.body().equals("served /theirs"), "another app's HTTPS is carried with the server's own certificate: " + r.statusCode());
    r = get(client(proxy, null, HttpClient.Version.HTTP_1_1), plain + "/theirs");
    check(r.statusCode() == 200 && r.body().equals("served /theirs"), "another app's plain HTTP is carried: " + r.statusCode());
    check(rows().size() == listed && proxy.others.get() == others + 2, "neither is a row");
    mine = true;

    // A server this machine cannot verify: the app's own TLS decides, end to end.
    String sbase = "https://" + ip + ":" + strange.getAddress().getPort();
    r = get(client(proxy, strangers, HttpClient.Version.HTTP_1_1), sbase + "/private");
    check(r.statusCode() == 200 && r.body().equals("served /private"), "a server this machine cannot verify is carried to the app untouched: " + r.statusCode());
    check(row(sbase + "/private") == null && row(ip + ":" + strange.getAddress().getPort()) != null && proxy.passthrough().size() == 1, "listed as a CONNECT row, and from then on left alone");

    // Pinning: one host's certificate refused after others were accepted.
    boolean threw = false;
    for (int i = 0; i < 2; i++) {  // twice: a client that ends the connection without an alert may just have gone away
      try {
        get(client(proxy, withoutCa, HttpClient.Version.HTTP_2), h2base + "/pinned");
      } catch (IOException e) {
        threw = true;
      }
    }
    for (int i = 0; i < 40 && proxy.passthrough().size() < 2; i++) Thread.sleep(50);  // the proxy learns of the refusal after the client has given up
    check(threw && proxy.tls().equals("decrypting") && proxy.passthrough().size() == 2, "an app that refuses the certificate for one host: that host is left alone, the rest go on (" + proxy.passthrough().keySet() + ")");
    r = get(client(proxy, withCa, HttpClient.Version.HTTP_1_1), base + "/still");
    check(r.statusCode() == 200 && row(base + "/still") != null, "another host is still decrypted");

    // No CA on the device: after the first refusals with nothing accepted, the session goes plain and the app works.
    proxy.retryTls();
    check(proxy.passthrough().isEmpty() && proxy.tls().equals("decrypting"), "retry starts over");
    int fails = 0;
    for (int i = 0; i < 2; i++) {
      try {
        get(client(proxy, withoutCa, HttpClient.Version.HTTP_1_1), base + "/noca" + i);
      } catch (IOException e) {
        fails++;
      }
      Thread.sleep(300);
    }
    for (int i = 0; i < 40 && !proxy.tls().equals("plain"); i++) Thread.sleep(50);
    check(fails == 2 && proxy.tls().equals("plain") && proxy.plainWhy() != null, "an app without the CA: interception stops after " + fails + " refusals (" + proxy.plainWhy() + ")");
    r = get(client(proxy, withoutCa, HttpClient.Version.HTTP_1_1), base + "/plainmode");
    check(r.statusCode() == 200 && r.body().equals("served /plainmode"), "and its requests then work, carried: " + r.statusCode());
    check(row(base + "/plainmode") == null && lastRow().contains("CONNECT") && lastRow().contains(ip), "listed by host only: " + lastRow());
    proxy.retryTls();
    r = get(client(proxy, withCa, HttpClient.Version.HTTP_1_1), base + "/again");
    check(r.statusCode() == 200 && row(base + "/again") != null, "after a retry with the CA installed, decrypted again");
    check(changes.get() >= 4, "each change of state was told (" + changes.get() + ")");

    // A proxy that starts without interception (the build does not trust user CAs).
    proxy.plain("the build does not trust user CAs");
    r = get(client(proxy, withoutCa, HttpClient.Version.HTTP_1_1), base + "/never");
    check(r.statusCode() == 200 && row(base + "/never") == null, "interception off from the start: carried");

    proxy.close();
    for (com.sun.net.httpserver.HttpServer s : List.of(https, strange, http, own)) s.stop(0);
    h2.close();
    System.out.flush();
    System.out.println(failures == 0 ? "device proxy check passed" : "device proxy check: " + failures + " FAILED");
    System.exit(failures == 0 ? 0 : 1);
  }

  /**
   * The rows of everything a client has its answer to. The engine adds an HTTP/1.1 exchange's row after the answer's last
   * byte is on its way, so a client can be back here first: what is in flight is waited for. It counts as that from before
   * the answer's first byte, so an exchange that is not here now was not listed at all.
   */
  private static List<String> rows() throws IOException {
    Net.drain(10_000);
    if (Net.engine().inFlight.get() > 0) check(false, "the engine lists what it has answered within 10 s");
    return Inspector.eventsForCheck();
  }

  private static String row(String url) throws IOException {
    for (String e : rows()) if (e.contains(Inspector.q(url).replace("\"", ""))) return e;
    return null;
  }

  private static String lastRow() throws IOException {
    List<String> e = rows();
    return e.isEmpty() ? "" : e.get(e.size() - 1);
  }

  private static HttpClient client(DeviceProxy proxy, SSLContext tls, HttpClient.Version v) {
    HttpClient.Builder b = HttpClient.newBuilder().proxy(ProxySelector.of(new InetSocketAddress(InetAddress.getLoopbackAddress(), proxy.port())))
        .version(v).connectTimeout(Duration.ofSeconds(10));
    if (tls != null) b.sslContext(tls);
    return b.build();
  }

  private static HttpResponse<String> get(HttpClient c, String url) throws IOException, InterruptedException {
    try (c) {
      return c.send(HttpRequest.newBuilder(URI.create(url)).timeout(Duration.ofSeconds(20)).build(), HttpResponse.BodyHandlers.ofString());
    }
  }

  private static String raw(int port, String request) throws IOException {
    try (Socket s = new Socket(InetAddress.getLoopbackAddress(), port)) {
      s.setSoTimeout(5000);
      s.getOutputStream().write(request.getBytes(StandardCharsets.US_ASCII));
      s.getOutputStream().flush();
      InputStream in = s.getInputStream();
      return new String(in.readAllBytes(), StandardCharsets.US_ASCII);
    }
  }

  /** A server's TLS: a certificate for `host` from `ca`. */
  private static SSLContext serverContext(DeviceCa ca, String host) throws Exception {
    KeyStore ks = KeyStore.getInstance("PKCS12");
    ks.load(null, null);
    ks.setKeyEntry("s", ca.leafKey(), new char[0], new X509Certificate[] {ca.leaf(host), ca.certificate()});
    KeyManagerFactory kmf = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
    kmf.init(ks, new char[0]);
    SSLContext c = SSLContext.getInstance("TLS");
    c.init(kmf.getKeyManagers(), null, null);
    return c;
  }

  /** A client that trusts `ca` alone. */
  private static SSLContext clientContext(DeviceCa ca) throws Exception {
    KeyStore ks = KeyStore.getInstance("PKCS12");
    ks.load(null, null);
    ks.setCertificateEntry("ca", ca.certificate());
    TrustManagerFactory tmf = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
    tmf.init(ks);
    SSLContext c = SSLContext.getInstance("TLS");
    c.init(null, tmf.getTrustManagers(), null);
    return c;
  }
}
