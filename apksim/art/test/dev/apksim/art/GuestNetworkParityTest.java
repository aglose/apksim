package dev.apksim.art;

import com.sun.net.httpserver.HttpServer;
import dev.apksim.net.HarFile;
import dev.apksim.net.HarFile.MatchConfig;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.security.*;
import java.security.cert.Certificate;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import java.util.*;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.FutureTask;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;
import javax.net.ssl.*;

/**
 * Focused unit tests for ART's full guest network engine parity:
 * --network-host & --network-trust across HttpURLConnection, Socket, SSLContext/TrustManagerFactory & AndroidCAStore;
 * --header, --header-file & --netrc download auth + cross-origin redirect stripping;
 * HAR recording, redaction, replay matching, fetch:OUT & .secrets;
 * cookies, redirects and traffic conditions the same as when nothing is recorded;
 * and `network` control commands + inspector rules + AdbShell routing.
 */
public final class GuestNetworkParityTest {
  private static void expect(Object want, Object got) {
    if (!Objects.equals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  private static void check(boolean ok, String detail) {
    if (!ok) throw new AssertionError(detail);
  }

  private static final class FakeClock implements Traffic.Delay {
    long ms;
    @Override public void sleep(long delay) { ms += delay; }
  }

  private record TestCert(Path p12, Path pem, String inlinePem) {}

  private static TestCert generateSelfSignedCert(Path dir, String cn) throws Exception {
    Path p12 = dir.resolve("server.p12");
    Path pem = dir.resolve("server.pem");
    Path keytool = Path.of(System.getProperty("java.home"), "bin", "keytool");
    runTool(keytool.toString(), "-genkeypair", "-alias", "srv", "-keyalg", "RSA", "-keysize", "2048",
        "-validity", "2", "-dname", "CN=" + cn, "-ext", "SAN=dns:" + cn,
        "-storetype", "PKCS12", "-keystore", p12.toString(), "-storepass", "changeit", "-keypass", "changeit");
    runTool(keytool.toString(), "-exportcert", "-rfc", "-alias", "srv",
        "-keystore", p12.toString(), "-storepass", "changeit", "-file", pem.toString());
    String b64 = Base64.getEncoder().encodeToString(Files.readAllBytes(pem));
    return new TestCert(p12, pem, "inline:" + b64);
  }

  private static void runTool(String... cmd) throws Exception {
    Process p = new ProcessBuilder(cmd).redirectErrorStream(true).start();
    String out = new String(p.getInputStream().readAllBytes(), StandardCharsets.UTF_8);
    int code = p.waitFor();
    if (code != 0) throw new IOException(String.join(" ", cmd) + " exited " + code + ": " + out);
  }

  private static SSLContext serving(Path p12) throws Exception {
    KeyStore ks = KeyStore.getInstance("PKCS12");
    try (InputStream in = Files.newInputStream(p12)) { ks.load(in, "changeit".toCharArray()); }
    KeyManagerFactory kmf = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
    kmf.init(ks, "changeit".toCharArray());
    SSLContext ctx = SSLContext.getInstance("TLS");
    ctx.init(kmf.getKeyManagers(), null, null);
    return ctx;
  }

  private static SSLServerSocket startTlsServer(Path p12, String responseBody) throws Exception {
    SSLServerSocket server = (SSLServerSocket) serving(p12).getServerSocketFactory().createServerSocket(0, 16, InetAddress.getByName("127.0.0.1"));
    Thread t = new Thread(() -> {
      while (!server.isClosed()) {
        try (SSLSocket client = (SSLSocket) server.accept()) {
          client.setSoTimeout(5000);
          BufferedReader r = new BufferedReader(new InputStreamReader(client.getInputStream(), StandardCharsets.ISO_8859_1));
          String req = r.readLine();
          if (req == null) continue;
          String host = "";
          for (String line; (line = r.readLine()) != null && !line.isEmpty(); ) {
            if (line.toLowerCase(Locale.ROOT).startsWith("host:")) host = line.substring(5).trim();
          }
          byte[] body = req.contains(" /empty ") ? new byte[0] : (responseBody + ":" + host).getBytes(StandardCharsets.UTF_8);
          String resp = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: " + body.length
              + "\r\nConnection: close\r\n\r\n";
          OutputStream os = client.getOutputStream();
          os.write(resp.getBytes(StandardCharsets.ISO_8859_1));
          os.write(body);
          os.flush();
          client.setSoTimeout(100); // close() waits that long for the client's end, and the next one waits for this thread
        } catch (IOException ignored) {}
      }
    }, "test-tls-server");
    t.setDaemon(true);
    t.start();
    return server;
  }

  private static void checkHostMapAndTrust(Path dir) throws Exception {
    TestCert cert = generateSelfSignedCert(dir, "api.mapped.test");
    HttpServer http = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
    http.createContext("/hello", ex -> {
      byte[] body = ("hi:" + ex.getRequestHeaders().getFirst("Host")).getBytes(StandardCharsets.UTF_8);
      ex.getResponseHeaders().add("Content-Type", "text/plain");
      ex.sendResponseHeaders(200, body.length);
      try (OutputStream os = ex.getResponseBody()) { os.write(body); }
    });
    http.start();
    SSLServerSocket tls = startTlsServer(cert.p12, "tls-ok");
    try {
      int httpPort = http.getAddress().getPort();
      int tlsPort = tls.getLocalPort();

      // 1) Plain HTTP --network-host via HttpURLConnection and raw GuestSocket.
      Vm vm = new Vm(List.of(), "dev.apksim.test");
      Connectivity.Profile.ONLINE.initialize(vm);
      vm.net.map("api.mapped.test=127.0.0.1:" + httpPort);

      HttpURLConnection conn = (HttpURLConnection) GuestNet.url(vm, null, "http://api.mapped.test/hello").openConnection();
      expect(200, conn.getResponseCode());
      expect("hi:api.mapped.test", new String(conn.getInputStream().readAllBytes(), StandardCharsets.UTF_8));

      InetAddress addr = GuestNet.addresses(vm, "api.mapped.test")[0];
      check(addr.getHostAddress().startsWith("198.18."), "expected synthetic placeholder IP, got " + addr);
      try (GuestSocket sock = new GuestSocket(vm)) {
        sock.connect(new InetSocketAddress(addr, 80), 5000);
        sock.getOutputStream().write("GET /hello HTTP/1.1\r\nHost: api.mapped.test\r\nConnection: close\r\n\r\n".getBytes(StandardCharsets.ISO_8859_1));
        String raw = new String(sock.getInputStream().readAllBytes(), StandardCharsets.UTF_8);
        check(raw.contains("200 OK") && raw.endsWith("hi:api.mapped.test"), "raw socket mapped response: " + raw);
      }

      // 2) HTTPS --network-host WITHOUT --network-trust must fail handshake.
      Vm untrusted = new Vm(List.of(), "dev.apksim.test");
      Connectivity.Profile.ONLINE.initialize(untrusted);
      untrusted.net.map("api.mapped.test=127.0.0.1:" + tlsPort);
      boolean handshakeFailed = false;
      try {
        HttpURLConnection u = (HttpURLConnection) GuestNet.url(untrusted, null, "https://api.mapped.test/secure").openConnection();
        u.getResponseCode();
      } catch (SSLException expected) {
        handshakeFailed = true;
      }
      check(handshakeFailed, "expected untrusted self-signed cert to fail TLS handshake");

      // 3) HTTPS --network-host WITH --network-trust (PEM file) succeeds across HttpsURLConnection,
      //    TrustManagerFactory, SSLContext, AndroidCAStore, and /apex/com.android.conscrypt/cacerts.
      Vm trusted = new Vm(List.of(), "dev.apksim.test");
      Connectivity.Profile.ONLINE.initialize(trusted);
      trusted.net.map("api.mapped.test=127.0.0.1:" + tlsPort);
      trusted.net.trust(cert.pem.toString());

      HttpsURLConnection s = (HttpsURLConnection) GuestNet.url(trusted, null, "https://api.mapped.test/secure").openConnection();
      expect(200, s.getResponseCode());
      expect("tls-ok:api.mapped.test", new String(s.getInputStream().readAllBytes(), StandardCharsets.UTF_8));
      check(s.getServerCertificates().length >= 1, "expected peer certificate");

      // Unmapped, so the JDK handles any challenge. An empty answer releases its socket immediately.
      Vm auth = new Vm(List.of(), "dev.apksim.test");
      Connectivity.Profile.ONLINE.initialize(auth);
      auth.net.trust(cert.pem.toString());
      HttpsURLConnection named = (HttpsURLConnection) JdkHttp.open(auth, new URL("https://127.0.0.1:" + tlsPort + "/secure?q=a|b"), null);
      named.setRequestProperty("Host", "app.test");
      named.setHostnameVerifier((host, session) -> host.equals("127.0.0.1"));
      named.setSSLSocketFactory(auth.net.defaultSslSocketFactory());
      expect("tls-ok:app.test", new String(named.getInputStream().readAllBytes(), StandardCharsets.UTF_8));
      expect(named.getCipherSuite(), named.getSSLSession().orElseThrow().getCipherSuite());
      named.disconnect();

      auth.callStatic("Ljava/net/Authenticator;", "setDefault", "(Ljava/net/Authenticator;)V", new java.net.Authenticator() {});
      for (boolean observed : List.of(true, false)) {
        URL url = new URL("https://127.0.0.1:" + tlsPort + "/empty");
        HttpsURLConnection empty = (HttpsURLConnection) (observed ? GuestHttp.open(auth, url) : JdkHttp.open(auth, url, null));
        empty.setHostnameVerifier((host, session) -> host.equals("127.0.0.1"));
        empty.setSSLSocketFactory(auth.net.defaultSslSocketFactory());
        expect(200, empty.getResponseCode());
        expect(-1, empty.getInputStream().read());
        expect(s.getServerCertificates()[0], empty.getServerCertificates()[0]);
        check(empty.getCipherSuite().startsWith("TLS_"), "missing cipher");
        expect(empty.getCipherSuite(), empty.getSSLSession().orElseThrow().getCipherSuite());
        empty.disconnect();
      }

      // Guest TrustManagerFactory.init(null) and SSLContext.init(null, tms, null) honor per-VM trust.
      TrustManagerFactory tmf = (TrustManagerFactory) trusted.callStatic("Ljavax/net/ssl/TrustManagerFactory;",
          "getInstance", "(Ljava/lang/String;)Ljavax/net/ssl/TrustManagerFactory;", "PKIX");
      trusted.call(tmf, "init", "(Ljava/security/KeyStore;)V", (Object) null);
      SSLContext ctx = (SSLContext) trusted.callStatic("Ljavax/net/ssl/SSLContext;",
          "getInstance", "(Ljava/lang/String;)Ljavax/net/ssl/SSLContext;", "TLS");
      trusted.call(ctx, "init", "([Ljavax/net/ssl/KeyManager;[Ljavax/net/ssl/TrustManager;Ljava/security/SecureRandom;)V",
          null, tmf.getTrustManagers(), null);
      HttpsURLConnection s2 = (HttpsURLConnection) GuestNet.url(trusted, null, "https://api.mapped.test/secure").openConnection();
      s2.setSSLSocketFactory(ctx.getSocketFactory());
      expect(200, s2.getResponseCode());
      expect("tls-ok:api.mapped.test", new String(s2.getInputStream().readAllBytes(), StandardCharsets.UTF_8));

      // AndroidCAStore & Conscrypt cacerts folder include the custom cert only for the trusted VM.
      KeyStore caStore = (KeyStore) trusted.callStatic("Ljava/security/KeyStore;", "getInstance",
          "(Ljava/lang/String;)Ljava/security/KeyStore;", "AndroidCAStore");
      trusted.call(caStore, "load", "(Ljava/io/InputStream;[C)V", null, null);
      boolean foundInStore = false;
      for (Enumeration<String> en = caStore.aliases(); en.hasMoreElements(); ) {
        Certificate c = caStore.getCertificate(en.nextElement());
        if (c != null && c.toString().contains("api.mapped.test")) { foundInStore = true; break; }
      }
      check(foundInStore, "expected --network-trust cert in AndroidCAStore");
      Object tDir = trusted.construct("Ljava/io/File;", "(Ljava/lang/String;)V", "/apex/com.android.conscrypt/cacerts");
      Object uDir = untrusted.construct("Ljava/io/File;", "(Ljava/lang/String;)V", "/apex/com.android.conscrypt/cacerts");
      String[] trustedFiles = (String[]) trusted.call(tDir, "list", "()[Ljava/lang/String;");
      String[] untrustedFiles = (String[]) untrusted.call(uDir, "list", "()[Ljava/lang/String;");
      check(trustedFiles != null && untrustedFiles != null && trustedFiles.length > untrustedFiles.length,
          "expected --network-trust cert in VM cacerts folder without leaking to sibling VM");

      // 4) inline:BASE64 --network-trust also works.
      Vm inlineVm = new Vm(List.of(), "dev.apksim.test");
      Connectivity.Profile.ONLINE.initialize(inlineVm);
      inlineVm.net.map("api.mapped.test=127.0.0.1:" + tlsPort);
      inlineVm.net.trust(cert.inlinePem);
      HttpsURLConnection s3 = (HttpsURLConnection) GuestNet.url(inlineVm, null, "https://api.mapped.test/secure").openConnection();
      expect(200, s3.getResponseCode());
      expect("tls-ok:api.mapped.test", new String(s3.getInputStream().readAllBytes(), StandardCharsets.UTF_8));
    } finally {
      http.stop(0);
      tls.close();
    }
  }

  /** A server whose authority the app does not trust: one of `network failures` with that reason, and the authority once in the log. */
  private static void checkMissingAuthority(Path dir) throws Exception {
    Path certs = Files.createDirectory(dir.resolve("authority"));
    TestCert cert = generateSelfSignedCert(certs, "api.untrusted.test");
    SSLServerSocket tls = startTlsServer(cert.p12, "tls-ok");
    ByteArrayOutputStream log = new ByteArrayOutputStream();
    PrintStream err = System.err;
    System.setErr(new PrintStream(log, true, StandardCharsets.UTF_8));
    try {
      String site = "https://api.untrusted.test/secure", failed = "1 failed: api.untrusted.test TLS handshake failed: the certificate's authority is not trusted: CN=api.untrusted.test";
      for (String on : List.of("nothing", "inspector", "recording", "fetching")) {
        Vm vm = new Vm(List.of(), "dev.apksim.test");
        Connectivity.Profile.ONLINE.initialize(vm);
        vm.net.map("api.untrusted.test=127.0.0.1:" + tls.getLocalPort());
        if (on.equals("inspector")) vm.net.inspector.configure(true, 16);
        if (on.equals("recording")) vm.net.startRecord(certs.resolve("out.har"), MatchConfig.DEFAULT);
        if (on.equals("fetching")) {
          Path in = certs.resolve("in.har");
          Files.writeString(in, "{\"log\":{\"version\":\"1.2\",\"entries\":[]}}");
          HarReplay.install(vm, HarReplay.load(in, MatchConfig.DEFAULT, HarReplay.UnmatchedPolicy.FETCH, certs.resolve("fetched.har")));
        }
        log.reset();
        for (int i = 0; i < 2; i++) {
          Connectivity.command(vm, "failures clear");
          Object code = code((HttpURLConnection) GuestNet.url(vm, null, site).openConnection());
          String said = Connectivity.command(vm, "failures");
          if (on.equals("fetching")) check(code.equals(599) && said.startsWith("1 failed: replay unmatched: GET " + site), on + ": " + code + ", " + said);
          else check(!(code instanceof Integer) && said.equals(failed), on + ": " + code + ", " + said);
        }
        // A proxy the app gives, here none, leaves the request to the JDK, and on 24 one with the app's own Host to apksim.
        if (on.equals("nothing")) for (boolean host : new boolean[]{false, true}) {
          Connectivity.command(vm, "failures clear");
          HttpURLConnection c = (HttpURLConnection) GuestNet.url(vm, null, "https://localhost:" + tls.getLocalPort() + "/secure").openConnection(Proxy.NO_PROXY);
          if (host) c.setRequestProperty("Host", "app.test");
          Object code = code(c);
          check(!(code instanceof Integer), "the JDK, a Host " + host + ": " + code);
          expect(failed.replace("api.untrusted.test TLS", "localhost TLS"), Connectivity.command(vm, "failures"));
        }
        String said = log.toString(StandardCharsets.UTF_8);
        check(said.split("does not trust the authority", -1).length == 2 && said.contains("--network-trust FILE"), on + ": the log names the authority once, and the option: " + said);

        Connectivity.command(vm, "failures clear");
        try {
          vm.webTransport.sendHttp(vm, 0, new URL(site), "api.untrusted.test", 443, "GET", Map.of(), null, null, c -> {}, s -> {});
          check(false, on + ": a page took a server nobody vouched for");
        } catch (IOException expected) {
          expect(failed, Connectivity.command(vm, "failures"));
        }
        vm.net.trust(cert.pem.toString());
        Connectivity.command(vm, "failures clear");
        expect(200, code((HttpURLConnection) GuestNet.url(vm, null, site).openConnection()));
        expect("0 failed", Connectivity.command(vm, "failures"));
      }
    } finally {
      System.setErr(err);
      tls.close();
    }
  }

  /** A refused handshake is one failure however the request gets to it: connect(), a redirect, or the JDK's second try of a GET that got no answer, which has an entry too. */
  private static void checkRefusedOnce(Path dir) throws Exception {
    Path certs = Files.createDirectory(dir.resolve("once"));
    TestCert known = generateSelfSignedCert(certs, "localhost"), strange = generateSelfSignedCert(Files.createDirectory(certs.resolve("strange")), "strange.test");
    SSLSocketFactory trusted = serving(known.p12).getSocketFactory(), untrusted = serving(strange.p12).getSocketFactory();
    for (String on : List.of("nothing", "inspector", "recording")) for (boolean auth : new boolean[]{false, true}) for (String first : List.of("", "302 Found", "no answer")) {
      if (first.equals("no answer") && !auth) continue; // apksim itself tries no second time
      String when = on + (auth ? ", an Authenticator" : "") + (first.isEmpty() ? "" : ", after a " + first);
      Vm vm = new Vm(List.of(), "dev.apksim.test");
      Connectivity.Profile.ONLINE.initialize(vm);
      vm.net.trust(known.pem.toString());
      if (on.equals("inspector")) vm.net.inspector.configure(true, 16);
      if (on.equals("recording")) vm.net.startRecord(certs.resolve("out.har"), MatchConfig.DEFAULT);
      vm.callStatic("Ljava/net/Authenticator;", "setDefault", "(Ljava/net/Authenticator;)V", auth ? new Authenticator() {} : null);
      try (ServerSocket server = new ServerSocket(0, 10, InetAddress.getByName("127.0.0.1"))) {
        String site = "https://localhost:" + server.getLocalPort();
        Thread t = new Thread(() -> {
          for (boolean answers = !first.isEmpty(); ; answers = false) {
            try (Socket raw = server.accept(); SSLSocket s = (SSLSocket) (answers ? trusted : untrusted).createSocket(raw, null, true)) {
              s.setSoTimeout(5000);
              BufferedReader r = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.ISO_8859_1));
              for (String line; (line = r.readLine()) != null && !line.isEmpty(); ) { /* the request */ }
              if (first.startsWith("302")) s.getOutputStream().write(("HTTP/1.1 " + first + "\r\nLocation: /next\r\nContent-Length: 2\r\n\r\nok").getBytes(StandardCharsets.ISO_8859_1));
            } catch (IOException e) { if (server.isClosed()) return; }
          }
        }, "test-two-certificates");
        t.setDaemon(true);
        t.start();
        HttpURLConnection c = connection(vm, "GET", site + "/a");
        String refused = start(c, false);
        check((refused != null) == (first.isEmpty() && !auth), when + ": connect() " + refused); // with an Authenticator the JDK connects later
        Object code = code(c);
        check(!(code instanceof Integer), when + ": " + code);
        expect("1 failed: localhost TLS handshake failed: the certificate's authority is not trusted: CN=strange.test", Connectivity.command(vm, "failures"));
      }
    }
  }

  /** An HTTPS answer without a body has its status and the server's certificate with an Authenticator too, when the JDK has let its connection go by then. */
  private static void checkAnswersWithoutABody(Path dir) throws Exception {
    Path certs = Files.createDirectory(dir.resolve("bodiless"));
    TestCert known = generateSelfSignedCert(certs, "localhost");
    SSLContext tls = serving(known.p12);
    for (String on : List.of("nothing", "inspector", "recording")) for (boolean auth : new boolean[]{false, true})
      for (String answer : List.of("200 OK\r\nContent-Length: 0", "204 No Content", "304 Not Modified", "404 Not Found\r\nContent-Length: 0", "302 Found\r\nLocation: /next\r\nContent-Length: 0")) {
        String when = on + (auth ? ", an Authenticator" : "") + ", " + answer.substring(0, 3);
        Vm vm = new Vm(List.of(), "dev.apksim.test");
        Connectivity.Profile.ONLINE.initialize(vm);
        vm.net.trust(known.pem.toString());
        if (on.equals("inspector")) vm.net.inspector.configure(true, 16);
        if (on.equals("recording")) vm.net.startRecord(certs.resolve("out.har"), MatchConfig.DEFAULT);
        vm.callStatic("Ljava/net/Authenticator;", "setDefault", "(Ljava/net/Authenticator;)V", auth ? new Authenticator() {} : null);
        try (ServerSocket server = tls.getServerSocketFactory().createServerSocket(0, 10, InetAddress.getByName("127.0.0.1"))) {
          Thread t = new Thread(() -> {
            while (!server.isClosed()) try (Socket s = server.accept()) {
              s.setSoTimeout(5000);
              BufferedReader r = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.ISO_8859_1));
              for (String line, first = null; (line = r.readLine()) != null; ) {
                if (first == null) first = line;
                if (!line.isEmpty()) continue;
                s.getOutputStream().write(("HTTP/1.1 " + (first.contains("/next") ? "200 OK\r\nContent-Length: 0" : answer) + "\r\n\r\n").getBytes(StandardCharsets.ISO_8859_1));
                first = null;
              }
            } catch (IOException e) { /* the client has gone */ }
          }, "test-bodiless");
          t.setDaemon(true);
          t.start();
          HttpsURLConnection c = (HttpsURLConnection) connection(vm, "GET", "https://localhost:" + server.getLocalPort() + "/a");
          Object code = code(c);
          check(code.equals(answer.startsWith("302") ? 200 : Integer.parseInt(answer.substring(0, 3))), when + ": " + code);
          check(c.getServerCertificates().length == 1 && c.getCipherSuite() != null, when + ": the server's certificate");
        }
      }
  }

  /** The TLS the app sets as its default makes its requests, by each way one is made, whatever else is trusted; one on a plain trust manager, which is not told the server, still checks its name. */
  private static void checkDefaultsOfTheApp(Path dir) throws Exception {
    Path certs = Files.createDirectory(dir.resolve("defaults"));
    TestCert known = generateSelfSignedCert(certs, "localhost"), other = generateSelfSignedCert(Files.createDirectory(certs.resolve("other")), "other.test");
    KeyStore keys = KeyStore.getInstance("PKCS12"), store = KeyStore.getInstance("PKCS12");
    try (InputStream in = Files.newInputStream(known.p12)) { keys.load(in, "changeit".toCharArray()); }
    store.load(null, null);
    store.setCertificateEntry("known", keys.getCertificate("srv"));
    TrustManagerFactory trust = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
    trust.init(store);
    SSLContext own = SSLContext.getInstance("TLS"), before = SSLContext.getDefault();
    own.init(null, trust.getTrustManagers(), null);
    SSLSocketFactory httpsBefore = HttpsURLConnection.getDefaultSSLSocketFactory();
    SSLServerSocket tls = startTlsServer(known.p12, "tls-ok"), misnamed = startTlsServer(other.p12, "tls-ok");
    X509TrustManager any = new X509TrustManager() {
      @Override public void checkClientTrusted(X509Certificate[] chain, String type) {}
      @Override public void checkServerTrusted(X509Certificate[] chain, String type) {}
      @Override public X509Certificate[] getAcceptedIssuers() { return new X509Certificate[0]; }
    };
    try {
      for (boolean file : new boolean[]{false, true}) for (boolean context : new boolean[]{false, true}) for (boolean plain : new boolean[]{false, true})
        for (String by : List.of("the JDK", "the JDK, the app's own Host", "apksim", "a replay's fetch")) {
          String when = by + (file ? ", --network-trust" : "") + (context ? ", SSLContext" : ", HttpsURLConnection") + (plain ? ", a plain trust manager" : "");
          Vm vm = new Vm(List.of(), "dev.apksim.test");
          Connectivity.Profile.ONLINE.initialize(vm);
          if (file) vm.net.trust(other.pem.toString());
          if (by.equals("apksim")) vm.net.inspector.configure(true, 16);
          if (by.startsWith("a replay")) {
            Path in = certs.resolve("in.har");
            Files.writeString(in, "{\"log\":{\"version\":\"1.2\",\"entries\":[]}}");
            HarReplay.install(vm, HarReplay.load(in, MatchConfig.DEFAULT, HarReplay.UnmatchedPolicy.FETCH, certs.resolve("fetched.har")));
          }
          SSLContext set = plain ? SSLContext.getInstance("TLS") : own;
          if (plain) vm.net.initTls(set, null, new TrustManager[]{any}, null);
          SSLSocketFactory factory = set.getSocketFactory();
          if (context) vm.callStatic("Ljavax/net/ssl/SSLContext;", "setDefault", "(Ljavax/net/ssl/SSLContext;)V", set);
          else vm.callStatic("Ljavax/net/ssl/HttpsURLConnection;", "setDefaultSSLSocketFactory", "(Ljavax/net/ssl/SSLSocketFactory;)V", factory);
          if (context) check(set == vm.callStatic("Ljavax/net/ssl/SSLContext;", "getDefault", "()Ljavax/net/ssl/SSLContext;"), when + ": another default context");
          else check(factory == vm.callStatic("Ljavax/net/ssl/HttpsURLConnection;", "getDefaultSSLSocketFactory", "()Ljavax/net/ssl/SSLSocketFactory;"), when + ": another default factory");
          for (SSLServerSocket server : plain ? List.of(tls, misnamed) : List.of(tls)) {
            URL url = GuestNet.url(vm, null, "https://localhost:" + server.getLocalPort() + "/secure");
            HttpURLConnection c = (HttpURLConnection) (by.startsWith("the JDK") ? url.openConnection(Proxy.NO_PROXY) : url.openConnection());
            if (by.endsWith("Host")) c.setRequestProperty("Host", "app.test");
            Object code = code(c);
            check(code.equals(200) == (server == tls), when + (server == tls ? ": " : ", a certificate for another name: ") + code);
            if (server == tls) expect("0 failed", Connectivity.command(vm, "failures"));
          }
        }
    } finally {
      SSLContext.setDefault(before);
      HttpsURLConnection.setDefaultSSLSocketFactory(httpsBefore);
      tls.close();
      misnamed.close();
    }
  }

  /** --network-trust adds to the authorities the JVM has, for a page too, and a trust manager that does not tell its own is no store of the app's. */
  private static void checkTrustAdds(Path dir) throws Exception {
    Path certs = Files.createDirectory(dir.resolve("adds"));
    TestCert known = generateSelfSignedCert(certs, "localhost"), other = generateSelfSignedCert(Files.createDirectory(certs.resolve("other")), "other.test");
    SSLServerSocket tls = startTlsServer(known.p12, "tls-ok"), strange = startTlsServer(other.p12, "tls-ok");
    KeyStore store = KeyStore.getInstance("PKCS12"), keys = KeyStore.getInstance("PKCS12");
    try (InputStream in = Files.newInputStream(known.p12)) { keys.load(in, "changeit".toCharArray()); }
    store.load(null, null);
    store.setCertificateEntry("known", keys.getCertificate("srv"));
    Path jvms = certs.resolve("jvm.p12");
    try (OutputStream out = Files.newOutputStream(jvms)) { store.store(out, "changeit".toCharArray()); }
    try {
      Vm vm = new Vm(List.of(), "dev.apksim.test");
      Connectivity.Profile.ONLINE.initialize(vm);
      System.setProperty("javax.net.ssl.trustStore", jvms.toString());
      System.setProperty("javax.net.ssl.trustStorePassword", "changeit");
      vm.net.trust(generateSelfSignedCert(Files.createDirectory(certs.resolve("file")), "file.test").pem.toString());
      vm.webTransport.sendHttp(vm, 0, new URL("https://localhost:" + tls.getLocalPort() + "/"), "localhost", tls.getLocalPort(), "GET", Map.of(), null, null, c -> {}, s -> {});
      expect("0 failed", Connectivity.command(vm, "failures"));

      TrustManagerFactory platform = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
      platform.init((KeyStore) null);
      X509TrustManager asked = (X509TrustManager) platform.getTrustManagers()[0];
      SSLContext c = SSLContext.getInstance("TLS");
      vm.net.initTls(c, null, new TrustManager[]{new X509TrustManager() {
        @Override public void checkClientTrusted(X509Certificate[] chain, String type) throws CertificateException { asked.checkClientTrusted(chain, type); }
        @Override public void checkServerTrusted(X509Certificate[] chain, String type) throws CertificateException { asked.checkServerTrusted(chain, type); }
        @Override public X509Certificate[] getAcceptedIssuers() { return new X509Certificate[0]; }
      }}, null);
      try (SSLSocket s = (SSLSocket) c.getSocketFactory().createSocket("localhost", strange.getLocalPort())) {
        s.startHandshake();
        check(false, "took a server nobody vouched for");
      } catch (SSLException expected) {
        String said = Connectivity.command(vm, "failures");
        check(said.startsWith("1 failed: ") && said.endsWith("is not trusted: CN=other.test"), said);
      }
    } finally {
      System.clearProperty("javax.net.ssl.trustStore");
      System.clearProperty("javax.net.ssl.trustStorePassword");
      tls.close();
      strange.close();
    }
  }

  private static void checkHeadersNetrcAndDownload(Path dir) throws Exception {
    // Parse & validation checks.
    Map<String, String> headers = new LinkedHashMap<>();
    ArtDownloader.parseHeader("X-Token: abc", headers);
    expect("abc", headers.get("X-Token"));
    boolean badCrlf = false;
    try { ArtDownloader.parseHeader("X-Bad: val\r\nEvil: 1", headers); } catch (IllegalArgumentException e) { badCrlf = true; }
    check(badCrlf, "CRLF in --header must be rejected");
    Map<String, String> many = new LinkedHashMap<>();
    for (int i = 0; i < ArtDownloader.MAX_HEADERS; i++) ArtDownloader.parseHeader("H" + i + ": v" + i, many);
    boolean overMax = false;
    try { ArtDownloader.parseHeader("H16: extra", many); } catch (IllegalArgumentException e) { overMax = true; }
    check(overMax, "more than 16 headers must be rejected");

    Path hfile = dir.resolve("headers.txt");
    Files.writeString(hfile, "X-From-File: yes\n\nX-Second: two\n");
    Map<String, String> fromFile = new LinkedHashMap<>();
    ArtDownloader.readHeaderFile(hfile, fromFile);
    expect("yes", fromFile.get("X-From-File"));
    expect("two", fromFile.get("X-Second"));

    Path netrc = dir.resolve(".netrc");
    Files.writeString(netrc, "# comment\nmachine 127.0.0.1 login alice password s3cr3t\ndefault login bob password fallback\n");
    String aliceAuth = ArtDownloader.readNetrcBasicAuth("127.0.0.1", netrc);
    expect("Basic " + Base64.getEncoder().encodeToString("alice:s3cr3t".getBytes(StandardCharsets.UTF_8)), aliceAuth);
    String bobAuth = ArtDownloader.readNetrcBasicAuth("other.example", netrc);
    expect("Basic " + Base64.getEncoder().encodeToString("bob:fallback".getBytes(StandardCharsets.UTF_8)), bobAuth);

    // Download with same-origin redirect (keeps headers + netrc) vs cross-origin redirect (strips them).
    byte[] fakeApk = new byte[]{'P', 'K', 3, 4, 1, 2, 3, 4};
    AtomicReference<String> seen1Auth = new AtomicReference<>();
    AtomicReference<String> seen1Tok = new AtomicReference<>();
    AtomicReference<String> seen2Auth = new AtomicReference<>();
    AtomicReference<String> seen2Tok = new AtomicReference<>();

    HttpServer origin2 = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
    origin2.createContext("/final.apk", ex -> {
      seen2Auth.set(ex.getRequestHeaders().getFirst("Authorization"));
      seen2Tok.set(ex.getRequestHeaders().getFirst("X-Token"));
      ex.sendResponseHeaders(200, fakeApk.length);
      try (OutputStream os = ex.getResponseBody()) { os.write(fakeApk); }
    });
    origin2.start();
    int p2 = origin2.getAddress().getPort();

    HttpServer origin1 = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
    origin1.createContext("/same", ex -> {
      ex.getResponseHeaders().add("Location", "/apk");
      ex.sendResponseHeaders(302, -1);
    });
    origin1.createContext("/apk", ex -> {
      seen1Auth.set(ex.getRequestHeaders().getFirst("Authorization"));
      seen1Tok.set(ex.getRequestHeaders().getFirst("X-Token"));
      ex.sendResponseHeaders(200, fakeApk.length);
      try (OutputStream os = ex.getResponseBody()) { os.write(fakeApk); }
    });
    origin1.createContext("/cross", ex -> {
      ex.getResponseHeaders().add("Location", "http://127.0.0.1:" + p2 + "/final.apk");
      ex.sendResponseHeaders(302, -1);
    });
    origin1.start();
    try {
      int p1 = origin1.getAddress().getPort();
      Path dl1 = ArtDownloader.download("http://127.0.0.1:" + p1 + "/same", headers, true, netrc, null, dir);
      check(Arrays.equals(fakeApk, Files.readAllBytes(dl1)), "same-origin download bytes");
      expect(aliceAuth, seen1Auth.get());
      expect("abc", seen1Tok.get());

      Path dl2 = ArtDownloader.download("http://127.0.0.1:" + p1 + "/cross", headers, true, netrc, null, dir);
      check(Arrays.equals(fakeApk, Files.readAllBytes(dl2)), "cross-origin download bytes");
      expect(null, seen2Auth.get());
      expect(null, seen2Tok.get());
    } finally {
      origin1.stop(0);
      origin2.stop(0);
    }

    // Main.parse accepts all network parity flags & rejects invalid combos.
    Path fixture = Path.of("testapks/keyboard-fixture/keyboard-fixture.apk");
    Path rec = dir.resolve("cli.har");
    new Main().parse(new String[]{"--engine", "art", "--no-defaults", "--headless",
        "--network", "record", rec.toString(),
        "--network-inspect", "--network-inspect-rules", "64",
        "--network-redact", "X-Api-Key,-Cookie",
        "--network-match", "method,url,body,headers",
        "--network-loose",
        "--network-ignore-header", "X-Trace",
        "--network-ignore-query", "ts",
        "--network-replay-mark", "off",
        "--network-replay-timing", "recorded",
        "--wifi", "on", "--cellular", "on", "--wifi-signal", "level:2",
        "--header", "Authorization: Bearer tok", "--header-file", hfile.toString(), "--netrc",
        fixture.toString()});
    boolean badFetch = false;
    try {
      new Main().parse(new String[]{"--engine", "art", "--no-defaults", "--headless",
          "--network-unmatched", "fetch:" + rec, fixture.toString()});
    } catch (IllegalArgumentException expected) { badFetch = true; }
    check(badFetch, "fetch:OUT without --network replay must fail");
  }

  private static void checkRecordRedactReplayAndFetch(Path dir) throws Exception {
    HttpServer srv = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
    srv.createContext("/items", ex -> {
      byte[] body = "{\"items\":[1,2]}".getBytes(StandardCharsets.UTF_8);
      ex.getResponseHeaders().add("Content-Type", "application/json");
      ex.getResponseHeaders().add("Set-Cookie", "sid=super-secret");
      ex.sendResponseHeaders(200, body.length);
      try (OutputStream os = ex.getResponseBody()) { os.write(body); }
    });
    srv.createContext("/extra", ex -> {
      byte[] body = "fetched-live".getBytes(StandardCharsets.UTF_8);
      ex.getResponseHeaders().add("Content-Type", "text/plain");
      ex.getResponseHeaders().add("Set-Cookie", "fresh=val123");
      ex.sendResponseHeaders(200, body.length);
      try (OutputStream os = ex.getResponseBody()) { os.write(body); }
    });
    srv.start();
    try {
      int port = srv.getAddress().getPort();
      Path har = dir.resolve("recorded.har");
      MatchConfig recCfg = new MatchConfig(Set.of("method", "url", "body"), Set.of(), Set.of(),
          MatchConfig.parseRedact("X-Api-Key,-Cookie"), false, true, false);

      Vm recVm = new Vm(List.of(), "dev.apksim.test");
      Connectivity.Profile.ONLINE.initialize(recVm);
      recVm.net.map("rec.example.test=127.0.0.1:" + port);
      recVm.net.startRecord(har, recCfg);

      HttpURLConnection c = (HttpURLConnection) GuestNet.url(recVm, null, "http://rec.example.test/items?ts=111&cat=a").openConnection();
      c.setRequestProperty("Authorization", "Bearer top-secret");
      c.setRequestProperty("X-Api-Key", "key-999");
      c.setRequestProperty("Cookie", "kept=1");
      c.setRequestProperty("X-Trace", "trace-1");
      expect(200, c.getResponseCode());
      expect("{\"items\":[1,2]}", new String(c.getInputStream().readAllBytes(), StandardCharsets.UTF_8));
      String saved = Connectivity.command(recVm, "save");
      check(saved.startsWith("saved 1 entries"), "save reply: " + saved);
      String harText = Files.readString(har);
      check(!harText.contains("top-secret") && !harText.contains("key-999") && !harText.contains("super-secret"),
          "redacted secrets leaked into HAR: " + harText);
      check(harText.contains("kept=1"), "-Cookie should remain unredacted: " + harText);

      // Replay with --network-ignore-query ts, --network-match headers + --network-ignore-header X-Trace,
      // --network-replay-mark off, and --network-unmatched respond.
      MatchConfig repCfg = new MatchConfig(
          Set.of("method", "url", "body", "headers"),
          Set.of("ts"), Set.of("x-trace"),
          MatchConfig.parseRedact("X-Api-Key,-Cookie"),
          false, false, false);
      HarReplay rep = HarReplay.load(har, repCfg, HarReplay.UnmatchedPolicy.RESPOND, null);
      Vm repVm = new Vm(List.of(), "dev.apksim.test");
      Connectivity.Profile.ONLINE.initialize(repVm);
      HarReplay.install(repVm, rep);

      HttpURLConnection r1 = (HttpURLConnection) GuestNet.url(repVm, null, "http://rec.example.test/items?cat=a&ts=999").openConnection();
      r1.setRequestProperty("Authorization", "Bearer other-token"); // redacted in HAR, matches via redactedKey
      r1.setRequestProperty("X-Api-Key", "other-key");
      r1.setRequestProperty("Cookie", "kept=1");
      r1.setRequestProperty("X-Trace", "trace-different"); // ignored via --network-ignore-header
      expect(200, r1.getResponseCode());
      expect(null, r1.getHeaderField("X-Apksim-Replay")); // --network-replay-mark off
      expect("{\"items\":[1,2]}", new String(r1.getInputStream().readAllBytes(), StandardCharsets.UTF_8));

      // Unmatched with policy=RESPOND returns 599 and does NOT fail takeUnmatched().
      HttpURLConnection miss = (HttpURLConnection) GuestNet.url(repVm, null, "http://rec.example.test/absent").openConnection();
      expect(599, miss.getResponseCode());
      expect(null, HarReplay.takeUnmatched(repVm));

      // Replay with --network-replay-timing recorded advances clock.
      Path timedHar = dir.resolve("timed.har");
      Files.writeString(timedHar, """
          {"log":{"entries":[{"time":125,"request":{"method":"GET","url":"http://timed.test/ok"},
          "response":{"status":200,"content":{"text":"slow"}}}]}}
          """);
      MatchConfig timedCfg = new MatchConfig(Set.of("method", "url", "body"), Set.of(), Set.of(),
          HarFile.DEFAULT_REDACT, false, true, true);
      Vm timedVm = new Vm(List.of(), "dev.apksim.test");
      FakeClock clock = new FakeClock();
      timedVm.state(Traffic.Delay.class, ignored -> clock);
      Connectivity.Profile.ONLINE.initialize(timedVm);
      HarReplay.install(timedVm, HarReplay.load(timedHar, timedCfg, HarReplay.UnmatchedPolicy.FAIL, null));
      expect(200, ((HttpURLConnection) GuestNet.url(timedVm, null, "http://timed.test/ok").openConnection()).getResponseCode());
      expect(125L, clock.ms);

      // Replay with --network-unmatched fetch:OUT fetches unmatched from live mapped host and writes OUT + OUT.secrets.
      Path fetchOut = dir.resolve("fetched.har");
      Vm fetchVm = new Vm(List.of(), "dev.apksim.test");
      Connectivity.Profile.ONLINE.initialize(fetchVm);
      fetchVm.net.map("rec.example.test=127.0.0.1:" + port);
      HarReplay.install(fetchVm, HarReplay.load(har, MatchConfig.DEFAULT, HarReplay.UnmatchedPolicy.FETCH, fetchOut));
      HttpURLConnection f1 = (HttpURLConnection) GuestNet.url(fetchVm, null, "http://rec.example.test/extra").openConnection();
      expect(200, f1.getResponseCode());
      expect("fetched", f1.getHeaderField("X-Apksim-Replay"));
      expect("fetched-live", new String(f1.getInputStream().readAllBytes(), StandardCharsets.UTF_8));
      // Second call comes from fetch cache with X-Apksim-Replay: recorded.
      HttpURLConnection f2 = (HttpURLConnection) GuestNet.url(fetchVm, null, "http://rec.example.test/extra").openConnection();
      expect(200, f2.getResponseCode());
      expect("recorded", f2.getHeaderField("X-Apksim-Replay"));
      check(Files.isRegularFile(fetchOut), "fetch:OUT should be written");
      check(Files.isRegularFile(Path.of(fetchOut + ".secrets")), "fetch:OUT.secrets should be written for Set-Cookie");
      check(!Files.readString(fetchOut).contains("val123"), "Set-Cookie value must be redacted in fetched HAR");
      check(Files.readString(Path.of(fetchOut + ".secrets")).contains("val123"), "Set-Cookie value must be kept in .secrets");
    } finally {
      srv.stop(0);
    }
  }

  private static void checkControlCommandsAndInspector(Path dir) throws Exception {
    HttpServer srv = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
    srv.createContext("/data", ex -> {
      byte[] body = "{\"a\":1,\"b\":\"old\"}".getBytes(StandardCharsets.UTF_8);
      ex.getResponseHeaders().add("Content-Type", "application/json");
      ex.sendResponseHeaders(200, body.length);
      try (OutputStream os = ex.getResponseBody()) { os.write(body); }
    });
    srv.createContext("/fail", ex -> {
      byte[] body = "boom".getBytes(StandardCharsets.UTF_8);
      ex.sendResponseHeaders(503, body.length);
      try (OutputStream os = ex.getResponseBody()) { os.write(body); }
    });
    srv.start();
    try {
      int port = srv.getAddress().getPort();
      Vm vm = new Vm(List.of(), "dev.apksim.test");
      Connectivity.Profile.ONLINE.initialize(vm);
      vm.net.inspector.configure(true, 16);
      vm.net.map("insp.example.test=127.0.0.1:" + port);

      // 1) Mock rule over HttpURLConnection + raw GuestSocket + detail ID.
      String mockBody = Base64.getEncoder().encodeToString("teapot".getBytes(StandardCharsets.UTF_8));
      String mockHeaders = Base64.getEncoder().encodeToString("X-Mock: yes\n".getBytes(StandardCharsets.ISO_8859_1));
      String added = Connectivity.command(vm, "rule add GET *mock* 418 0 text/plain " + mockBody + " " + mockHeaders);
      check(added.contains("\"status\":418"), "rule add reply: " + added);
      check(Connectivity.command(vm, "rule list").contains("\"status\":418"), "rule list");

      HttpURLConnection m1 = (HttpURLConnection) GuestNet.url(vm, null, "http://insp.example.test/mock").openConnection();
      expect(418, m1.getResponseCode());
      expect("yes", m1.getHeaderField("X-Mock"));
      expect("teapot", new String(m1.getErrorStream().readAllBytes(), StandardCharsets.UTF_8));

      // Raw GuestSocket hits the same mock rule!
      try (GuestSocket sock = new GuestSocket(vm)) {
        sock.connect(new InetSocketAddress(GuestNet.addresses(vm, "insp.example.test")[0], 80), 5000);
        sock.getOutputStream().write("GET /mock HTTP/1.1\r\nHost: insp.example.test\r\nConnection: close\r\n\r\n".getBytes(StandardCharsets.ISO_8859_1));
        String wire = new String(sock.getInputStream().readAllBytes(), StandardCharsets.UTF_8);
        check(wire.contains("418") && wire.contains("X-Mock: yes") && wire.endsWith("teapot"), "raw socket mock: " + wire);
      }

      String detail1 = Connectivity.command(vm, "detail 1");
      check(detail1.contains("\"status\":418") && detail1.contains("/mock"), "detail 1: " + detail1);

      // 2) JSON merge patch rule against live backend.
      String patchB64 = Base64.getEncoder().encodeToString("{\"b\":\"patched\",\"c\":true}".getBytes(StandardCharsets.UTF_8));
      String patchRule = Connectivity.command(vm, "rule add GET */data patch 0 - " + patchB64 + " -");
      check(patchRule.contains("\"patch\":true"), "patch rule: " + patchRule);
      HttpURLConnection p1 = (HttpURLConnection) GuestNet.url(vm, null, "http://insp.example.test/data").openConnection();
      expect(200, p1.getResponseCode());
      String patched = new String(p1.getInputStream().readAllBytes(), StandardCharsets.UTF_8);
      String compact = patched.replaceAll("\\s+", "");
      check(compact.contains("\"a\":1") && compact.contains("\"b\":\"patched\"") && compact.contains("\"c\":true"),
          "patched JSON: " + patched);

      // 3) Forward rule redirecting /alias -> http://127.0.0.1:port/data.
      String fwdB64 = Base64.getEncoder().encodeToString(("http://127.0.0.1:" + port + "/data").getBytes(StandardCharsets.UTF_8));
      Connectivity.command(vm, "rule clear");
      String fwdRule = Connectivity.command(vm, "rule add GET */alias forward 0 - " + fwdB64 + " -");
      check(fwdRule.contains("\"forward\":"), "forward rule: " + fwdRule);
      HttpURLConnection fw = (HttpURLConnection) GuestNet.url(vm, null, "http://insp.example.test/alias").openConnection();
      expect(200, fw.getResponseCode());
      expect("{\"a\":1,\"b\":\"old\"}", new String(fw.getInputStream().readAllBytes(), StandardCharsets.UTF_8));
      expect("1", String.valueOf(fw.getHeaderField("X-Apksim-Rule") == null ? 0 : 1));
      // What the target is sent: where the app meant it to go, without the headers recordings redact. Its redirect is the app's.
      var asked = new java.util.concurrent.atomic.AtomicReference<com.sun.net.httpserver.Headers>();
      var target = com.sun.net.httpserver.HttpServer.create(new java.net.InetSocketAddress("127.0.0.1", 0), 0);
      target.createContext("/", ex -> {
        asked.set(ex.getRequestHeaders());
        ex.getResponseHeaders().add("Location", "/elsewhere");
        ex.sendResponseHeaders(302, -1);
        ex.close();
      });
      target.start();
      String to = Base64.getEncoder().encodeToString(("http://127.0.0.1:" + target.getAddress().getPort() + "/t").getBytes(StandardCharsets.UTF_8));
      Connectivity.command(vm, "rule clear");
      Connectivity.command(vm, "rule add GET */alias forward 0 - " + to + " -");
      HttpURLConnection sent = (HttpURLConnection) GuestNet.url(vm, null, "http://insp.example.test/alias").openConnection();
      sent.setInstanceFollowRedirects(false);
      sent.setRequestProperty("Authorization", "Bearer app-secret");
      sent.setRequestProperty("X-Kept", "yes");
      expect(302, sent.getResponseCode());
      expect("http://insp.example.test/alias", asked.get().getFirst("X-Apksim-Original-Url"));
      expect("yes", asked.get().getFirst("X-Kept"));
      check(!asked.get().containsKey("Authorization"), "a forward rule passed on a redacted header");
      target.stop(0);
      HttpURLConnection gone = (HttpURLConnection) GuestNet.url(vm, null, "http://insp.example.test/alias").openConnection();
      expect(502, gone.getResponseCode());
      check(gone.getHeaderField("X-Apksim-Error") != null, "a forward target that is gone says why");
      Connectivity.command(vm, "failures clear");
      expect("ok", Connectivity.command(vm, "rule clear"));
      expect("[]", Connectivity.command(vm, "rule list"));
      // A fail rule: no answer, the way it says, over both kinds of client, and a row that says so.
      for (String bad : List.of("0 dns - -", "0 reset aGk= -", "x eof - -"))
        check(Connectivity.command(vm, "rule add * */data fail " + bad).startsWith("error"), "a failure that is none: " + bad);
      for (String how : List.of("reset", "eof", "timeout")) {
        String listed = Connectivity.command(vm, "rule add * */data fail 0 " + how + " - -");
        check(listed.contains("\"fail\":\"" + how + "\""), "fail rule: " + listed);
        String all = Connectivity.command(vm, "exchanges");
        long before = Long.parseLong(all.replaceAll(".*\\{\"id\":(\\d+),.*", "$1"));
        HttpURLConnection failed = (HttpURLConnection) GuestNet.url(vm, null, "http://insp.example.test/data").openConnection();
        failed.setReadTimeout(150);
        String thrown = "nothing";
        try { failed.getResponseCode(); } catch (java.io.IOException e) { thrown = e.toString(); }
        expect(switch (how) {
          case "reset" -> "java.net.SocketException: Connection reset";
          case "eof" -> "java.io.IOException: unexpected end of stream on http://insp.example.test/data";
          default -> "java.net.SocketTimeoutException: timeout";
        }, thrown);
        try (GuestSocket sock = new GuestSocket(vm)) {
          sock.connect(new InetSocketAddress(GuestNet.addresses(vm, "insp.example.test")[0], 80), 5000);
          sock.setSoTimeout(150);
          sock.getOutputStream().write("POST /data HTTP/1.1\r\nHost: insp.example.test\r\nContent-Length: 2\r\n\r\nhi".getBytes(StandardCharsets.ISO_8859_1));
          try { thrown = "read " + sock.getInputStream().read(); } catch (java.io.IOException e) { thrown = e.toString(); }
        }
        expect(switch (how) {
          case "reset" -> "java.net.SocketException: Connection reset";
          case "eof" -> "read -1";
          default -> "java.net.SocketTimeoutException: timeout";
        }, thrown);
        String rows = Connectivity.command(vm, "exchanges " + before);
        check(rows.split("\"id\":").length == 3 && rows.split(java.util.regex.Pattern.quote(GuestInspector.FAILURES.get(how))).length == 3
            && rows.contains("\"status\":0") && rows.contains("\"reqBytes\":2"), "the two rows: " + rows);
        Connectivity.command(vm, "rule clear");
      }
      // Given up while it waits: one row. Over TLS the socket's own read timeout ends it.
      check(Connectivity.command(vm, "rule add * */data fail 0 timeout - -").contains("\"fail\""), "a rule that never answers");
      String told = Connectivity.command(vm, "exchanges");
      long last = Long.parseLong(told.replaceAll(".*\\{\"id\":(\\d+),.*", "$1"));
      HttpURLConnection left = (HttpURLConnection) GuestNet.url(vm, null, "http://insp.example.test/data").openConnection();
      left.setDoOutput(true);
      left.getOutputStream().write(1);
      Thread reading = new Thread(() -> { try { left.getResponseCode(); } catch (java.io.IOException expected) { } });
      reading.start();
      Thread.sleep(200);
      left.disconnect();
      reading.join(5000);
      check(!reading.isAlive(), "a request that is given up ends");
      String gaveUp = Connectivity.command(vm, "exchanges " + last);
      expect(2, gaveUp.split("\"id\":").length);
      GuestSocket under = new GuestSocket(vm);
      under.connect(new InetSocketAddress(GuestNet.addresses(vm, "insp.example.test")[0], 443), 5000);
      try (ReplayTls tls = new ReplayTls(vm, under, "insp.example.test", 443, true)) {
        tls.setSoTimeout(150);
        expect(150, tls.getSoTimeout());
        tls.getOutputStream().write("GET /data HTTP/1.1\r\nHost: insp.example.test\r\n\r\n".getBytes(StandardCharsets.ISO_8859_1));
        String thrown = "nothing";
        long from = System.nanoTime();
        try { tls.getInputStream().read(); } catch (java.io.IOException e) { thrown = e.toString(); }
        expect("java.net.SocketTimeoutException: timeout", thrown);
        check(System.nanoTime() - from < 5_000_000_000L, "after the socket's own timeout");
      }
      Connectivity.command(vm, "rule clear");
      expect("[]", Connectivity.command(vm, "exchanges 999"));
      Connectivity.command(vm, "failures clear");
      // One request is one hit of its rule, whatever the rule does and however the app began it.
      for (String rule : List.of("0 1 - -", "200 0 - -", "patch 0 - " + patchB64, "forward 0 - " + fwdB64)) {
        Connectivity.command(vm, "rule add * */data " + rule + " -");
        HttpURLConnection hit = (HttpURLConnection) GuestNet.url(vm, null, "http://insp.example.test/data").openConnection();
        hit.setDoOutput(true);
        hit.connect();
        hit.getOutputStream().write(1);
        expect(200, hit.getResponseCode());
        String listed = Connectivity.command(vm, "rule list");
        check(listed.contains("\"hits\":1}"), rule + ": " + listed);
        Connectivity.command(vm, "rule clear");
      }

      // 4) Failures tracking (`network failures [clear]`).
      HttpURLConnection fail = (HttpURLConnection) GuestNet.url(vm, null, "http://insp.example.test/fail").openConnection();
      expect(503, fail.getResponseCode());
      String failures = Connectivity.command(vm, "failures");
      check(failures.contains("503") && failures.contains("/fail"), "failures: " + failures);
      check(Connectivity.command(vm, "failures clear").contains("503"), "failures clear returns prior");
      expect("0 failed", Connectivity.command(vm, "failures"));

      // 5) Conditions, radios & AdbShell `apksim network ...` (including non-throwing error replies).
      AdbShell shell = new AdbShell(vm, null);
      check(new String(shell.run("apksim network 3g"), StandardCharsets.UTF_8).contains("3g"), "shell 3g");
      check(new String(shell.run("apksim network reconnect"), StandardCharsets.UTF_8).contains("online"), "shell reconnect");
      check(new String(shell.run("apksim network wifi signal 5"), StandardCharsets.UTF_8).startsWith("error:"), "shell invalid signal returns error:");
      check(new String(shell.run("apksim network online"), StandardCharsets.UTF_8).contains("online"), "shell online");
    } finally {
      srv.stop(0);
    }
  }

  /** Sends METHOD and answers with the status and what the app then reads. */
  private static String send(Vm vm, String method, String url, String body, String... headers) throws IOException {
    return send(vm, method, url, body, c -> {}, headers);
  }

  private static String send(Vm vm, String method, String url, String body, java.util.function.Consumer<HttpURLConnection> with, String... headers) throws IOException {
    HttpURLConnection c = (HttpURLConnection) GuestNet.url(vm, null, url).openConnection();
    with.accept(c);
    c.setRequestMethod(method);
    for (int i = 0; i < headers.length; i += 2) c.setRequestProperty(headers[i], headers[i + 1]);
    c.setReadTimeout(5000);
    if (body != null) {
      c.setDoOutput(true);
      try (OutputStream out = c.getOutputStream()) { out.write(body.getBytes(StandardCharsets.UTF_8)); }
    }
    return c.getResponseCode() + " " + new String(c.getInputStream().readAllBytes(), StandardCharsets.UTF_8);
  }

  /** A connection that is recorded or inspected sends what one does when neither is on. */
  private static void checkCookiesAndRedirects(Path dir) throws Exception {
    List<String> asked = Collections.synchronizedList(new ArrayList<>());
    HttpServer srv = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
    int port = srv.getAddress().getPort();
    srv.createContext("/", ex -> {
      StringBuilder line = new StringBuilder(ex.getRequestMethod() + " " + ex.getRequestURI() + " body="
          + new String(ex.getRequestBody().readAllBytes(), StandardCharsets.UTF_8));
      for (String name : List.of("Cookie", "Content-Length", "Content-Type", "X-App", "Authorization", "Accept",
          "Cache-Control", "Pragma", "If-Modified-Since", "Transfer-Encoding"))
        if (ex.getRequestHeaders().containsKey(name)) line.append(' ').append(name).append('=').append(ex.getRequestHeaders().get(name));
      asked.add(line.toString());
      String path = ex.getRequestURI().getPath(), status = path.replaceAll("\\D", "");
      if (path.startsWith("/login")) {
        ex.getResponseHeaders().add("Set-Cookie", "sid=in-" + status + "; Path=/; HttpOnly");
        ex.getResponseHeaders().add("Set-Cookie", "theme=dark; Path=/home");
        ex.getResponseHeaders().add("Set-Cookie", "theme=light; Path=/home");
        ex.getResponseHeaders().add("Set-Cookie", "lang=en; Path=/");
      }
      if (path.equals("/home")) ex.getResponseHeaders().add("Set-Cookie", "seen=1");
      String to = path.startsWith("/login") ? "/home" : path.startsWith("/away") ? "http://localhost:" + port + "/home"
          : path.startsWith("/chain") && !status.equals("9") ? "/chain" + (status.isEmpty() ? 1 : Integer.parseInt(status) + 1) : null;
      if (to != null) ex.getResponseHeaders().add("Location", to);
      byte[] body = (ex.getRequestMethod().equals("HEAD") || to != null ? "" : path).getBytes(StandardCharsets.UTF_8);
      ex.sendResponseHeaders(to == null ? 200 : path.startsWith("/chain") ? 302 : Integer.parseInt(status), body.length == 0 ? -1 : body.length);
      ex.getResponseBody().write(body);
      ex.close();
    });
    srv.setExecutor(java.util.concurrent.Executors.newCachedThreadPool(r -> {
      Thread t = new Thread(r, "apksim-test-http-server");
      t.setDaemon(true);
      return t;
    }));
    srv.start();
    try {
      String site = "http://127.0.0.1:" + port;
      for (boolean jar : new boolean[]{true, false}) {
        List<String> want = null;
        for (String watch : List.of("nothing", "record", "inspector", "rule")) {
          Vm vm = new Vm(List.of(), "dev.apksim.test");
          Connectivity.Profile.ONLINE.initialize(vm);
          if (watch.equals("record")) vm.net.startRecord(dir.resolve("cookies.har"), MatchConfig.DEFAULT);
          else if (!watch.equals("nothing")) vm.net.inspector.configure(true, 16);
          // A patched answer is buffered and takes the other way through GuestHttp.
          if (watch.equals("rule")) Connectivity.command(vm, "rule add * * patch 0 - " + Base64.getEncoder().encodeToString("{}".getBytes(StandardCharsets.UTF_8)) + " -");
          CookieManager cookies = jar ? new CookieManager() : null;
          cookies(vm, cookies);
          asked.clear();
          String[] own = {"X-App", "mine", "Content-Type", "text/plain", "Cookie", "own=1", "Authorization", "Bearer mine"};
          for (String status : List.of("301", "302", "303", "307")) for (String path : List.of("/login", "/away"))
            asked.add(send(vm, "POST", site + path + status, "name=me", own));
          asked.add(send(vm, "PUT", site + "/login303", "name=me", own));
          asked.add(send(vm, "HEAD", site + "/login303", null, own));
          asked.add(send(vm, "GET", site + "/away302", null, own));
          asked.add(send(vm, "GET", site + "/home?q=a%20b", null));
          asked.add(send(vm, "GET", site + "/chain", null));
          // A 308 as the 307 above: a POST's goes to the app.
          asked.add(send(vm, "GET", site + "/login308", null, own));
          asked.add(send(vm, "POST", site + "/login308", "name=me", own));
          // What the connection adds itself. A server reads a form by the type that the app left to it.
          for (String path : List.of("/echo", "/login302", "/login307")) asked.add(send(vm, "POST", site + path, "name=me"));
          asked.add(send(vm, "POST", site + "/echo", ""));
          asked.add(send(vm, "PUT", site + "/echo", "name=me"));
          asked.add(send(vm, "DELETE", site + "/echo", "name=me"));
          asked.add(send(vm, "GET", site + "/echo", null, "Accept", "text/plain"));
          for (String method : List.of("GET", "HEAD", "DELETE", "POST", "PUT"))
            asked.add(send(vm, method, site + "/echo", null, "Content-Length", "7", "Transfer-Encoding", "chunked"));
          for (String body : Arrays.asList(null, "name=me")) asked.add(send(vm, body == null ? "GET" : "POST", site + "/login302", body, c -> {
            c.setUseCaches(false);
            c.setIfModifiedSince(1_000_000_000_000L);
          }));
          if (watch.equals("record")) Connectivity.command(vm, "save");
          List<String> sent = new ArrayList<>(asked);
          if (jar) for (HttpCookie c : cookies.getCookieStore().getCookies()) sent.add(c.getDomain() + c.getPath() + " " + c);
          Collections.sort(sent.subList(asked.size(), sent.size()));
          if (want == null) want = sent;
          else for (int i = 0; i < want.size(); i++) check(i < sent.size() && want.get(i).equals(sent.get(i)),
              watch + (jar ? " with" : " without") + " a cookie manager changed a request\n  from " + want.get(i) + "\n  to   " + (i < sent.size() ? sent.get(i) : "nothing"));
          expect(want.size(), sent.size());
          check(sent.stream().anyMatch(l -> l.startsWith("POST /echo body=name=me ") && l.contains(" Content-Type=[application/x-www-form-urlencoded]")), "no form: " + sent);
          if (jar) check(String.join("\n", sent).matches("(?s).*GET /home body= Cookie=\\[own=1, theme=light; [^\n]*sid=in-302[^\n]*\\].*"), "no cookies: " + sent);
        }
      }

      // The body's length is what is sent, not what the app announced: a server would wait for the rest.
      Vm vm = new Vm(List.of(), "dev.apksim.test");
      Connectivity.Profile.ONLINE.initialize(vm);
      vm.net.inspector.configure(true, 16);
      asked.clear();
      expect("200 /home", send(vm, "POST", site + "/login302", "name=me", "Content-Length", "7"));
      expect("200 /echo", send(vm, "POST", site + "/echo", "name=me", "Content-Length", "70"));
      expect("200 /echo", send(vm, "GET", site + "/echo", null, "Content-Length", "7"));
      check(asked.get(0).contains("Content-Length=[7]"), asked.get(0));
      expect("GET /home body= Accept=[" + GuestRequest.ACCEPT + "]", asked.get(1));
      check(asked.get(2).startsWith("POST /echo body=name=me Content-Length=[7]"), asked.get(2));
      expect("GET /echo body= Accept=[" + GuestRequest.ACCEPT + "]", asked.get(3));

      // A rule's own answer and a replayed one sign the app in too.
      CookieManager cookies = new CookieManager();
      cookies(vm, cookies);
      String b64 = Base64.getEncoder().encodeToString("Set-Cookie: mock=1; Path=/\n".getBytes(StandardCharsets.ISO_8859_1));
      Connectivity.command(vm, "rule add GET */mocked 200 0 text/plain - " + b64);
      send(vm, "GET", site + "/mocked", null);
      asked.clear();
      send(vm, "GET", site + "/echo", null);
      expect(List.of("GET /echo body= Cookie=[mock=1] Accept=[" + GuestRequest.ACCEPT + "]"), List.copyOf(asked));
      Path har = dir.resolve("replay-cookies.har");
      Files.writeString(har, """
          {"log":{"entries":[{"request":{"method":"GET","url":"http://replay.test/login"},
          "response":{"status":200,"headers":[{"name":"Set-Cookie","value":"sid=replayed"}],"content":{"text":"in"}}},
          {"request":{"method":"GET","url":"http://replay.test/home","headers":[{"name":"Cookie","value":"sid=replayed"},{"name":"Accept","value":"text/html, image/gif, image/jpeg, */*; q=0.2"}]},
          "response":{"status":200,"content":{"text":"home"}}}]}}
          """);
      Vm replay = new Vm(List.of(), "dev.apksim.test");
      Connectivity.Profile.ONLINE.initialize(replay);
      cookies(replay, new CookieManager());
      HarReplay.install(replay, HarReplay.load(har, new MatchConfig(Set.of("method", "url", "headers"), Set.of(),
          Set.of("user-agent"), MatchConfig.parseRedact("-Cookie,-Set-Cookie"), false, true, false), HarReplay.UnmatchedPolicy.FAIL, null));
      expect("200 in", send(replay, "GET", "http://replay.test/login", null));
      expect("200 home", send(replay, "GET", "http://replay.test/home", null));
      // Headers as from a server: a null value is none, and the app finds an answer's by a name in any case.
      cookies(replay, null);
      HttpURLConnection replayed = connection(replay, "GET", "http://replay.test/login", "X-App", null);
      check(!replayed.getRequestProperties().containsKey("X-App"), "a null header");
      check(replayed.getHeaderFields().containsKey("set-COOKIE"), "no cookie in " + replayed.getHeaderFields());

      checkRedirectHops(dir, site, asked);
      checkConnectFailure(dir, srv, site);
      checkDisconnect(dir, srv, site);
      checkFetchedLoop(dir, srv, site);
      checkCustomHostStreaming(srv, site);
      checkEarlyWire(dir, site, asked);

      // A form that a replay fetches has its type and length too.
      Vm fetch = new Vm(List.of(), "dev.apksim.test");
      Connectivity.Profile.ONLINE.initialize(fetch);
      HarReplay.install(fetch, HarReplay.load(har, MatchConfig.DEFAULT, HarReplay.UnmatchedPolicy.FETCH, dir.resolve("form-out.har")));
      asked.clear();
      expect("200 /echo", send(fetch, "POST", site + "/echo", "name=me"));
      expect(List.of("POST /echo body=name=me Content-Length=[7] Content-Type=[application/x-www-form-urlencoded] Accept=[" + GuestRequest.ACCEPT + "]"), List.copyOf(asked));
    } finally {
      srv.stop(0);
    }
  }

  private static final String COOKIES = "Ljava/net/CookieHandler;";

  private static void cookies(Vm vm, CookieHandler handler) {
    vm.callStatic(COOKIES, "setDefault", "(" + COOKIES + ")V", handler);
  }

  private static HttpURLConnection connection(Vm vm, String method, String url, String... headers) throws IOException {
    HttpURLConnection c = (HttpURLConnection) GuestNet.url(vm, null, url).openConnection();
    c.setRequestMethod(method);
    c.setReadTimeout(5000);
    for (int i = 0; i < headers.length; i += 2) c.addRequestProperty(headers[i], headers[i + 1]);
    return c;
  }

  /** The answer's status, or why there is none. */
  private static Object code(HttpURLConnection c) {
    try { return c.getResponseCode(); } catch (IOException e) { return e.toString(); }
  }

  /** Why the app cannot connect or, when OUT, have its output stream; null when it can. */
  private static String start(HttpURLConnection c, boolean out) {
    try {
      if (out) c.getOutputStream();
      else c.connect();
      return null;
    } catch (IOException e) { return e.toString(); }
  }

  /** A cookie handler of the app's own, which looks headers up in a case of its own. */
  private static class AppCookies extends CookieHandler {
    final List<Object> told = new ArrayList<>();
    @Override public Map<String, List<String>> get(URI uri, Map<String, List<String>> headers) {
      told.add("get " + uri.getPath() + " " + headers.get("x-APP"));
      return Map.of();
    }
    @Override public void put(URI uri, Map<String, List<String>> headers) { told.add("put " + uri.getPath() + " " + headers.get("set-COOKIE")); }
  }

  /** A fresh server takes the whole buffered POST and closes without answering. It may already have acted on it. */
  private static void checkPostOnce() throws Exception {
    Vm vm = new Vm(List.of(), "dev.apksim.test");
    Connectivity.Profile.ONLINE.initialize(vm);
    List<String> asked = Collections.synchronizedList(new ArrayList<>());
    HttpServer srv = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
    srv.createContext("/", ex -> {
      asked.add(ex.getRequestMethod() + " " + new String(ex.getRequestBody().readAllBytes(), StandardCharsets.UTF_8));
      ex.close();
    });
    srv.start();
    try {
      for (String method : List.of("POST", "GET")) { // writing a body turns a GET into a POST
        asked.clear();
        HttpURLConnection c = connection(vm, method, "http://127.0.0.1:" + srv.getAddress().getPort() + "/");
        c.setDoOutput(true);
        try (OutputStream out = c.getOutputStream()) { out.write("order".getBytes(StandardCharsets.UTF_8)); }
        Object why = code(c);
        check(why instanceof String, "expected a failed POST, got " + why);
        expect(null, c.getHeaderField("Location"));
        expect(why, code(c));
        expect(List.of("POST order"), List.copyOf(asked));
      }
    } finally {
      srv.stop(0);
    }
  }

  /** What a guest left open holds no port once the guest is gone, as after the end of a process. */
  private static void checkPortsEndWithTheGuest() throws Exception {
    Vm vm = new Vm(List.of(), "dev.apksim.test");
    Connectivity.Profile.ONLINE.initialize(vm);
    String server = "Ljava/net/ServerSocket;", channel = "Ljava/nio/channels/ServerSocketChannel;", datagrams = "Ljava/net/DatagramSocket;";
    String at = "(Ljava/net/SocketAddress;)";
    Object made = vm.construct(server, "(I)V", 0), bound = vm.construct(server);
    vm.call(bound, "bind", at + "V", new InetSocketAddress(0));
    Object factory = vm.callStatic("Ljavax/net/ServerSocketFactory;", "getDefault", "()Ljavax/net/ServerSocketFactory;");
    Object byFactory = vm.call(factory, "createServerSocket", "(I)" + server, 0);
    Object open = vm.callStatic(channel, "open", "()" + channel);
    vm.call(open, "bind", at + channel, new InetSocketAddress(0));
    Object udp = vm.construct(datagrams, "(I)V", 0);
    List<Integer> ports = new ArrayList<>();
    for (Object o : List.of(made, bound, byFactory, vm.call(open, "socket", "()" + server))) ports.add((int) vm.call(o, "getLocalPort", "()I"));
    int datagram = (int) vm.call(udp, "getLocalPort", "()I");
    vm.threads.close();
    for (int port : ports) new ServerSocket(port).close();
    new DatagramSocket(datagram).close();
  }

  /** Answers every request with a line that has no colon, and sends the first to /end. */
  private static ServerSocket oddServer(int port, List<String> asked) throws IOException {
    ServerSocket srv = new ServerSocket(port, 10, InetAddress.getByName("127.0.0.1"));
    Thread t = new Thread(() -> {
      try {
        for (;;) try (Socket s = srv.accept()) {
          BufferedReader in = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.ISO_8859_1));
          String first = in.readLine();
          if (first == null) continue; // no request came on it
          asked.add(first);
          while (!in.readLine().isEmpty()) { /* the headers */ }
          s.getOutputStream().write(((first.contains(" /end ") ? "HTTP/1.1 200 OK\r\n" : "HTTP/1.1 302 Found\r\n") + "no colon here\r\nLocation: /end\r\n"
              + "Set-Cookie: odd=1\r\nConnection: close\r\nContent-Length: 0\r\n\r\n").getBytes(StandardCharsets.ISO_8859_1));
        }
      } catch (IOException closed) { /* the test is over */ }
    }, "odd-server");
    t.setDaemon(true);
    t.start();
    return srv;
  }

  /**
   * What Android's connection does with headers, redirects and cookies, whoever listens. From the source of
   * android-17.0.0_r1: HttpEngine.followUpRequest and networkRequest, HttpURLConnectionImpl, both in external/okhttp.
   */
  private static void checkAsOnAPhone(Path dir) throws Exception {
    int closed;
    try (ServerSocket s = new ServerSocket(0)) { closed = s.getLocalPort(); }
    List<String> asked = Collections.synchronizedList(new ArrayList<>());
    HttpServer srv = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
    int port = srv.getAddress().getPort();
    srv.createContext("/", ex -> {
      StringBuilder line = new StringBuilder(ex.getRequestMethod() + " " + ex.getRequestURI() + " "
          + new String(ex.getRequestBody().readAllBytes(), StandardCharsets.UTF_8));
      for (String name : List.of("Host", "Origin", "Access-Control-Request-Method", "Via", "User-Agent", "X-App", "Authorization", "Cookie",
          "Content-Type", "Content-Length", "Transfer-Encoding"))
        if (ex.getRequestHeaders().containsKey(name)) line.append('|').append(name).append('=').append(String.join(",", ex.getRequestHeaders().get(name)));
      asked.add(line.toString());
      String[] path = ex.getRequestURI().getPath().split("/"); // /STATUS/where to
      int status = path[1].matches("\\d+") ? Integer.parseInt(path[1]) : 200;
      if (path[1].equals("hops")) {
        int left = Integer.parseInt(path[2]);
        status = left == 0 ? 200 : 302;
        if (left > 0) ex.getResponseHeaders().add("Location", "/hops/" + (left - 1));
      } else if (status != 200) {
        ex.getResponseHeaders().add("Location", switch (path[2]) {
          case "other" -> "http://localhost:" + port + "/end";
          case "https" -> "https://127.0.0.1:" + port + "/end";
          case "closed" -> "http://localhost:" + closed + "/end";
          case "app" -> "market://details";
          default -> "/end";
        });
      }
      ex.getResponseHeaders().add("Set-Cookie", "at" + path[1] + "=1; Path=/; HttpOnly");
      ex.sendResponseHeaders(status, ex.getRequestMethod().equals("HEAD") ? -1 : 4);
      if (!ex.getRequestMethod().equals("HEAD")) ex.getResponseBody().write("body".getBytes(StandardCharsets.UTF_8));
      ex.close();
    });
    srv.start();
    try {
      String host = "127.0.0.1:" + port, site = "http://" + host;
      List<String> wrong = new ArrayList<>();
      for (String watch : List.of("nothing", "record", "inspector", "rule")) {
        Vm vm = new Vm(List.of(), "dev.apksim.test");
        Connectivity.Profile.ONLINE.initialize(vm);
        if (watch.equals("record")) vm.net.startRecord(dir.resolve("phone.har"), MatchConfig.DEFAULT);
        else if (!watch.equals("nothing")) vm.net.inspector.configure(true, 16);
        if (watch.equals("rule")) Connectivity.command(vm, "rule add * * patch 0 - " + Base64.getEncoder().encodeToString("{}".getBytes(StandardCharsets.UTF_8)) + " -");
        String agent = "|User-Agent=" + vm.system.property("http.agent");
        java.util.function.BiConsumer<Object, Object> same = (want, got) -> {
          if (!Objects.equals(want, got)) wrong.add(watch + "\n  expected " + want + "\n  got      " + got);
        };

        // The headers that the JDK calls restricted.
        asked.clear();
        connection(vm, "GET", site + "/x", "Origin", "https://app.test", "Access-Control-Request-Method", "PUT", "Via", "1.1 app").getResponseCode();
        same.accept(List.of("GET /x |Host=" + host + "|Origin=https://app.test|Access-Control-Request-Method=PUT|Via=1.1 app" + agent), List.copyOf(asked));

        // Its own Host, after a redirect too, including on JDK 24.
        asked.clear();
        same.accept(200, code(connection(vm, "GET", site + "/302/same", "Host", "app.test")));
        same.accept(List.of("GET /302/same |Host=app.test" + agent, "GET /end |Host=app.test" + agent), List.copyOf(asked));

        asked.clear();
        HttpURLConnection many = connection(vm, "GET", site + "/x", "Host", "app.test");
        many.addRequestProperty("X-App", "first");
        many.addRequestProperty("X-App", "second");
        same.accept(200, code(many));
        same.accept(List.of("GET /x |Host=app.test" + agent + "|X-App=first,second"), List.copyOf(asked));
        same.accept("second", many.getRequestProperty("x-app")); // the last one, as HttpURLConnectionImpl has it

        if (watch.equals("nothing")) {
          asked.clear();
          // A replay fetch can supply an empty byte array even though the GET had no body.
          GuestHttp.executeLive(vm, "GET", site + "/x", List.of(), new byte[0], null, null, 0, 0, 8192, null);
          same.accept(List.of("GET /x |Host=" + host + agent), List.copyOf(asked));
        }

        // A null value changes nothing.
        asked.clear();
        HttpURLConnection none = connection(vm, "GET", site + "/x", "X-App", "mine");
        none.setRequestProperty("X-App", null);
        none.addRequestProperty("X-App", null);
        none.setRequestProperty("Origin", null);
        same.accept("mine", none.getRequestProperty("X-App"));
        same.accept(200, code(none));
        same.accept(List.of("GET /x |Host=" + host + agent + "|X-App=mine"), List.copyOf(asked));

        // Every method but GET and HEAD becomes a GET, without the headers about the body. Credentials stay on the same server.
        String[] own = {"Content-Type", "text/plain", "X-App", "mine", "Authorization", "Bearer mine", "Cookie", "own=1", "Origin", "https://app.test"};
        String kept = "|Origin=https://app.test" + agent + "|X-App=mine", sign = "|Authorization=Bearer mine";
        for (int status : new int[] {300, 301, 302, 303}) for (String method : List.of("POST", "PUT", "DELETE", "OPTIONS")) for (String to : List.of("same", "other")) {
          asked.clear();
          HttpURLConnection c = connection(vm, method, site + "/" + status + "/" + to, own);
          if (!method.equals("OPTIONS")) {
            c.setDoOutput(true);
            if (method.equals("PUT")) c.setFixedLengthStreamingMode(4);
            if (method.equals("DELETE")) c.setChunkedStreamingMode(0);
            try (OutputStream out = c.getOutputStream()) { out.write("name".getBytes(StandardCharsets.UTF_8)); }
          }
          same.accept(200, code(c));
          same.accept("GET /end |Host=" + (to.equals("same") ? host + kept + sign : "localhost:" + port + kept) + "|Cookie=own=1", asked.size() < 2 ? asked : asked.get(1));
        }

        // A 307 and a 308 are followed for a GET and a HEAD only.
        for (int status : new int[] {307, 308}) for (String method : List.of("GET", "HEAD", "POST", "PUT", "DELETE")) {
          asked.clear();
          HttpURLConnection c = connection(vm, method, site + "/" + status + "/same", "X-App", "mine");
          if (method.startsWith("P")) {
            c.setDoOutput(true);
            c.getOutputStream().write("name".getBytes(StandardCharsets.UTF_8));
          }
          boolean follows = method.equals("GET") || method.equals("HEAD");
          same.accept(method + " " + (follows ? 200 : status), method + " " + code(c));
          same.accept(follows ? 2 : 1, asked.size());
          if (follows) same.accept(method + " /end |Host=" + host + agent + "|X-App=mine", asked.get(asked.size() - 1));
          else same.accept("/end", c.getHeaderField("Location"));
          if (watch.equals("nothing")) same.accept(follows ? "/end" : "/" + status + "/same", c.getURL().getPath());
        }

        // The app gets a redirect that leaves the protocol, and any other if it asked for that.
        for (String to : List.of("https", "app")) same.accept(302, code(connection(vm, "GET", site + "/302/" + to)));
        HttpURLConnection c = connection(vm, "GET", site + "/302/same");
        c.setInstanceFollowRedirects(false);
        same.accept(302, code(c));

        // Twenty redirects, and no more.
        same.accept(200, code(connection(vm, "GET", site + "/hops/20")));
        asked.clear();
        c = connection(vm, "GET", site + "/hops/21", "Host", "app.test");
        same.accept("java.net.ProtocolException: Too many follow-up requests: 21", code(c));
        same.accept(302, code(c)); // told once, then the app has the last answer
        same.accept("/hops/0", c.getHeaderField("Location"));
        same.accept("body", new String(c.getInputStream().readAllBytes(), StandardCharsets.UTF_8));
        same.accept(21, asked.size());

        // An output stream that there is not, or no longer, does not fail the request.
        asked.clear();
        c = connection(vm, "GET", site + "/x");
        for (int i = 0; i < 2; i++) {
          String no = start(c, true);
          check(no != null && no.startsWith("java.net.ProtocolException"), watch + ": " + no);
          same.accept(200, code(c));
        }
        same.accept("body", new String(c.getInputStream().readAllBytes(), StandardCharsets.UTF_8));
        same.accept(1, asked.size());

        // An app with a cookie handler sees every cookie, and its own header is sent beside the kept ones.
        cookies(vm, new CookieManager());
        same.accept(200, code(connection(vm, "GET", site + "/302/same")));
        asked.clear();
        c = connection(vm, "GET", site + "/x", "Cookie", "own=1");
        same.accept("atx=1; Path=/; HttpOnly", c.getHeaderField("Set-Cookie"));
        same.accept(List.of("atx=1; Path=/; HttpOnly"), c.getHeaderFields().entrySet().stream().filter(e -> "Set-Cookie".equalsIgnoreCase(e.getKey())).findFirst().map(Map.Entry::getValue).orElse(null));
        for (int i = 1; c.getHeaderFieldKey(i) != null; i++)
          if (c.getHeaderFieldKey(i).equalsIgnoreCase("Set-Cookie")) same.accept("atx=1; Path=/; HttpOnly", c.getHeaderField(i));
        same.accept(List.of("GET /x |Host=" + host + agent + "|Cookie=own=1,at302=1; atend=1"), List.copyOf(asked));

        // A request that failed stays failed: nothing is sent again, and no cookie goes to another server.
        asked.clear();
        c = connection(vm, "POST", site + "/302/closed");
        c.setDoOutput(true);
        c.getOutputStream().write("name".getBytes(StandardCharsets.UTF_8));
        Object why = code(c);
        check(why instanceof String s && s.startsWith("java.net.ConnectException"), watch + ": " + why);
        same.accept(null, c.getHeaderField("Location"));
        same.accept(null, c.getHeaderFields().get(null));
        same.accept(why, code(c));
        for (boolean out : new boolean[] {false, true}) same.accept(why, start(c, out));
        same.accept(1, asked.size());

        // An app's own handler gets the headers under names in any case, of every answer.
        AppCookies app = new AppCookies();
        cookies(vm, app);
        c = connection(vm, "GET", site + "/302/same", "X-App", "mine");
        same.accept(List.of("atend=1; Path=/; HttpOnly"), c.getHeaderFields().get("set-COOKIE"));
        same.accept(List.of("get /302/same [mine]", "put /302/same [at302=1; Path=/; HttpOnly]", "get /end [mine]", "put /end [atend=1; Path=/; HttpOnly]"), app.told);

        // A line without a colon hides none of those after it.
        List<String> lines = Collections.synchronizedList(new ArrayList<>());
        app.told.clear();
        try (ServerSocket odd = oddServer(0, lines)) {
          same.accept(200, code(connection(vm, "GET", "http://127.0.0.1:" + odd.getLocalPort() + "/odd")));
        }
        same.accept(List.of("GET /odd HTTP/1.1", "GET /end HTTP/1.1"), lines);
        same.accept(List.of("get /odd null", "put /odd [odd=1]", "get /end null", "put /end [odd=1]"), app.told);

        // A server can close the connection of the app's connect() before the request comes: a GET goes out on another, a POST fails.
        for (boolean out : new boolean[] {false, true}) {
          int idle;
          try (ServerSocket s = new ServerSocket(0, 10, InetAddress.getByName("127.0.0.1"))) {
            idle = s.getLocalPort();
            c = connection(vm, out ? "POST" : "GET", "http://127.0.0.1:" + idle + "/end");
            c.setDoOutput(out);
            same.accept(null, start(c, out));
            s.accept().close();
          }
          lines.clear();
          try (ServerSocket odd = oddServer(idle, lines)) { same.accept(out, code(c) instanceof String); }
          same.accept(out ? List.of() : List.of("GET /end HTTP/1.1"), lines);
        }

        // Disconnected between a redirect and the next request: that one is never sent.
        if (watch.equals("nothing")) {
          asked.clear();
          HttpURLConnection[] cut = new HttpURLConnection[1];
          cookies(vm, new AppCookies() {
            @Override public Map<String, List<String>> get(URI uri, Map<String, List<String>> headers) {
              if (uri.getPath().equals("/end")) cut[0].disconnect();
              return Map.of();
            }
          });
          cut[0] = connection(vm, "HEAD", site + "/302/same");
          for (int i = 0; i < 2; i++) same.accept("java.net.SocketException: Socket closed", code(cut[0]));
          same.accept(null, cut[0].getHeaderField("Set-Cookie"));
          same.accept(1, asked.size());

          // Disconnected while it connects, for the app's request or a redirect's: that one is never sent either.
          cookies(vm, null);
          ProxySelector before = ProxySelector.getDefault(); // which the JDK asks on its way to a server
          try {
            ProxySelector.setDefault(new ProxySelector() {
              @Override public List<Proxy> select(URI uri) {
                if (uri.getPath().equals("/end")) cut[0].disconnect();
                return List.of(Proxy.NO_PROXY);
              }
              @Override public void connectFailed(URI uri, SocketAddress to, IOException e) {}
            });
            for (String path : List.of("/end", "/302/same")) {
              asked.clear();
              cut[0] = connection(vm, "GET", site + path);
              for (int i = 0; i < 2; i++) same.accept("java.net.SocketException: Socket closed", code(cut[0]));
              same.accept(path.equals("/end") ? 0 : 1, asked.size());
            }
          } finally {
            ProxySelector.setDefault(before);
          }

          // One that could not connect stays failed, though the server is there when the app asks.
          for (boolean out : new boolean[] {false, true}) {
            int free;
            try (ServerSocket s = new ServerSocket(0)) { free = s.getLocalPort(); } // one that closes late could still answer the next
            c = connection(vm, "POST", "http://127.0.0.1:" + free + "/late");
            c.setDoOutput(out);
            String failed = start(c, out);
            check(failed != null && failed.startsWith("java.net.ConnectException"), "connecting: " + failed);
            lines.clear();
            try (ServerSocket late = oddServer(free, lines)) {
              same.accept(failed, code(c));
              same.accept(failed, start(c, out));
            }
            same.accept(List.of(), lines);
          }

        }

        // Once there is an answer, connect() does nothing, whether the server is still there or not. disconnect() leaves it.
        try (ServerSocket odd = oddServer(0, lines)) {
          c = connection(vm, "GET", "http://127.0.0.1:" + odd.getLocalPort() + "/end");
          same.accept(200, code(c));
        }
        kept(c, same);
        if (watch.equals("record")) Connectivity.command(vm, "save");
      }
      // So it is with a mapped host, a trusted certificate and in a replay.
      for (String watch : List.of("map", "trust", "replay")) {
        Vm vm = new Vm(List.of(), "dev.apksim.test");
        Connectivity.Profile.ONLINE.initialize(vm);
        switch (watch) {
          case "map" -> vm.net.map("mapped.test=" + host);
          case "trust" -> vm.net.trust(dir.resolve("server.pem").toString());
          default -> HarReplay.install(vm, HarReplay.load(dir.resolve("phone.har")));
        }
        HttpURLConnection c = connection(vm, "GET", watch.equals("map") ? "http://mapped.test/x" : site + "/x");
        expect(200, c.getResponseCode());
        kept(c, (want, got) -> {
          if (!Objects.equals(want, got)) wrong.add(watch + ": expected " + want + ", got " + got);
        });
      }
      check(wrong.isEmpty(), wrong.size() + " unlike a phone's:\n" + String.join("\n", wrong));
    } finally {
      srv.stop(0);
    }
  }

  /** An answer of 200 that C has is there after disconnect() too, as HttpURLConnectionImpl.disconnect only cancels the engine. */
  private static void kept(HttpURLConnection c, java.util.function.BiConsumer<Object, Object> same) {
    String field = c.getHeaderField(1);
    Map<String, List<String>> fields = c.getHeaderFields();
    c.disconnect();
    same.accept(null, start(c, false));
    same.accept(200, code(c));
    same.accept("HTTP/1.1 200", String.valueOf(c.getHeaderField(0)).replaceFirst("(200).*", "$1"));
    same.accept(field, c.getHeaderField(1));
    same.accept(fields, c.getHeaderFields());
    same.accept(true, field != null && fields.size() > 1);
  }

  /** A recorded sign-in must replay the redirect's cookie, not just its final page. */
  private static void checkRedirectHops(Path dir, String site, List<String> asked) throws Exception {
    Path har = dir.resolve("redirect.har");
    MatchConfig cfg = new MatchConfig(Set.of("method", "url", "body", "headers"), Set.of(),
        Set.of("user-agent"), MatchConfig.parseRedact("-Cookie,-Set-Cookie"), false, true, false);
    for (String mode : List.of("record", "replay")) {
      Vm vm = new Vm(List.of(), "dev.apksim.test");
      Connectivity.Profile.ONLINE.initialize(vm);
      if (mode.equals("record")) vm.net.startRecord(har, cfg);
      else HarReplay.install(vm, HarReplay.load(har, cfg, HarReplay.UnmatchedPolicy.FAIL, null));
      CookieManager cookies = new CookieManager();
      cookies(vm, cookies);
      asked.clear();
      HttpURLConnection login = (HttpURLConnection) GuestNet.url(vm, null, site + "/login302").openConnection();
      login.setDoOutput(true);
      login.setRequestProperty("X-App", "mine");
      login.setRequestProperty("Authorization", "Bearer test");
      login.connect();
      expect("mine", login.getRequestProperty("x-app"));
      expect("Bearer test", login.getRequestProperty("Authorization"));
      try (OutputStream out = login.getOutputStream()) { out.write(1); }
      expect(200, login.getResponseCode());
      expect("/home", new String(login.getInputStream().readAllBytes(), StandardCharsets.UTF_8));
      if (mode.equals("record")) {
        expect(2, asked.size());
        check(asked.get(1).startsWith("GET /home ") && asked.get(1).contains("sid=in-302"), "missing login cookie");
        String saved = Connectivity.command(vm, "save");
        check(saved.startsWith("saved 2 entries"), saved);
      } else {
        expect(0, asked.size());
        expect("replay, 2 replayed, 0 unmatched", vm.replay.status());
      }
      expect(site + "/home", login.getURL().toExternalForm());
      check(cookies.getCookieStore().getCookies().stream().anyMatch(c -> c.getName().equals("sid") && c.getValue().equals("in-302")),
          mode + " lost the redirect's cookie");
    }

    Vm vm = new Vm(List.of(), "dev.apksim.test");
    Connectivity.Profile.ONLINE.initialize(vm);
    vm.net.inspector.configure(true, 16);
    String target = "myapp://callback?code=demo";
    String callback = Base64.getEncoder().encodeToString(("Location: " + target + "\n").getBytes(StandardCharsets.US_ASCII));
    Connectivity.command(vm, "rule add GET */auth 302 0 - - " + callback);
    HttpURLConnection auth = (HttpURLConnection) GuestNet.url(vm, null, site + "/auth").openConnection();
    expect(302, auth.getResponseCode());
    expect(target, auth.getHeaderField("Location"));
    String location = Base64.getEncoder().encodeToString("Location: /home\n".getBytes(StandardCharsets.US_ASCII));
    Connectivity.command(vm, "rule add GET */start 302 0 - - " + location);
    asked.clear();
    expect("302 ", send(vm, "GET", site + "/start", null, c -> c.setInstanceFollowRedirects(false)));
    expect("200 /home", send(vm, "GET", site + "/start", null));
    expect(1, asked.size());
    Connectivity.command(vm, "rule add GET */home 302 0 - - " + location);
    try {
      send(vm, "GET", site + "/start", null);
      throw new AssertionError("redirect loop returned a response");
    } catch (IOException expected) {
      expect("Too many follow-up requests: 21", expected.getMessage());
    }

    expect("ok", Connectivity.command(vm, "rule clear"));
    // A 302 after a streamed POST becomes a GET without the upload, as in JdkHttp.
    for (boolean inspect : new boolean[]{false, true}) for (boolean chunked : new boolean[]{false, true}) {
      vm.net.inspector.configure(inspect, 16);
      HttpURLConnection upload = (HttpURLConnection) GuestNet.url(vm, null, site + "/login302").openConnection();
      upload.setDoOutput(true);
      if (chunked) upload.setChunkedStreamingMode(32);
      else upload.setFixedLengthStreamingMode(1);
      asked.clear();
      try (OutputStream out = upload.getOutputStream()) { out.write(1); }
      expect(200, upload.getResponseCode());
      expect(site + "/home", upload.getURL().toExternalForm());
      upload.getInputStream().close();
      expect(2, asked.size());
      check(asked.get(1).startsWith("GET /home body= "), asked.toString());
    }
  }

  /** Streaming is observable before the app closes its output. The reply survives disconnect. */
  private static void checkCustomHostStreaming(HttpServer srv, String site) throws Exception {
    Vm vm = new Vm(List.of(), "dev.apksim.test");
    Connectivity.Profile.ONLINE.initialize(vm);
    for (boolean chunked : new boolean[]{false, true}) {
      String path = chunked ? "/stream-chunks" : "/stream-fixed";
      CountDownLatch first = new CountDownLatch(1);
      srv.createContext(path, ex -> {
        try {
          var h = ex.getRequestHeaders();
          boolean framing = chunked ? "chunked".equals(h.getFirst("Transfer-Encoding")) : "2".equals(h.getFirst("Content-Length"));
          if (framing && "app.test".equals(h.getFirst("Host")) && ex.getRequestBody().read() == 1) first.countDown();
          int last = ex.getRequestBody().read();
          ex.getResponseHeaders().add("X-Reply", "received");
          ex.sendResponseHeaders(last == 2 && ex.getRequestBody().read() == -1 ? 200 : 400, -1);
        } finally { ex.close(); }
      });
      HttpURLConnection c = JdkHttp.open(vm, new URL(site + path), Proxy.NO_PROXY);
      c.setDoOutput(true);
      if (chunked) c.setChunkedStreamingMode(64);
      else c.setFixedLengthStreamingMode(2L);
      c.setRequestProperty("Host", "app.test");
      try (var out = c.getOutputStream()) {
        out.write(1);
        check(!first.await(200, TimeUnit.MILLISECONDS), "a small write is a packet of its own for " + path);
        out.flush();
        check(first.await(3, TimeUnit.SECONDS), "missing streamed byte for " + path);
        out.write(2);
      }
      expect(200, c.getResponseCode());
      c.disconnect();
      expect(200, c.getResponseCode());
      expect("received", c.getHeaderField("X-Reply"));
    }
    HttpURLConnection missing = JdkHttp.open(vm, new URL(site + "/stream-fixed"), Proxy.NO_PROXY);
    missing.setRequestProperty("Host", "app.test");
    missing.setDoOutput(true);
    missing.setFixedLengthStreamingMode(2);
    try {
      missing.getResponseCode();
      throw new AssertionError("accepted a missing fixed-length body");
    } catch (IOException expected) {
      check(expected.getMessage().contains("insufficient data"), expected.toString());
    } finally { missing.disconnect(); }
    HttpURLConnection longer = JdkHttp.open(vm, new URL(site + "/stream-fixed"), Proxy.NO_PROXY);
    longer.setRequestProperty("Host", "app.test");
    longer.setDoOutput(true);
    longer.setFixedLengthStreamingMode(2);
    OutputStream out = longer.getOutputStream();
    out.write(new byte[2]);
    try {
      out.write(3);
      throw new AssertionError("accepted a byte more than the fixed length");
    } catch (IOException expected) {
      check(expected.getMessage().contains("too many bytes"), expected.toString());
    } finally { longer.disconnect(); }

    // JDK 24's sender has no read timeout when the app sets none. A recorder that came meanwhile does not wait for a stalled redirect.
    CountDownLatch over = new CountDownLatch(1);
    srv.createContext("/stream-stalled", ex -> {
      boolean end = ex.getRequestURI().getQuery() != null;
      if (!end) ex.getResponseHeaders().add("Location", "/stream-stalled?end");
      ex.sendResponseHeaders(end ? 200 : 302, end ? -1 : 10);
      if (!end) {
        ex.getResponseBody().write(1);
        ex.getResponseBody().flush();
        try { over.await(20, TimeUnit.SECONDS); } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
      }
      ex.close();
    });
    URL stalled = new URL(site + "/stream-stalled");
    HttpURLConnection moved = GuestHttp.open(vm, stalled, new GuestRequest(vm, stalled));
    vm.net.inspector.configure(true, 16);
    try { expect(200, soon(moved)); } finally { over.countDown(); }
  }

  /** C's status, or why there is none, within 5 s: it has no read timeout. */
  private static Object soon(HttpURLConnection c) throws Exception {
    FutureTask<Object> task = new FutureTask<>(() -> code(c));
    Thread waiting = new Thread(task, "apksim-test-http-soon");
    waiting.setDaemon(true);
    waiting.start();
    return task.get(5, TimeUnit.SECONDS);
  }

  /** An upload that is on the wire already, in whole or in part, when the app asks for the answer. */
  private static void checkEarlyWire(Path dir, String site, List<String> asked) throws Exception {
    Semaphore done = new Semaphore(0);
    try (ServerSocket srv = new ServerSocket(0, 10, InetAddress.getByName("127.0.0.1"))) {
      // It answers a head at once, before the body, or resets the connection then.
      Thread t = new Thread(() -> {
        try {
          for (;;) try (Socket s = srv.accept()) {
            InputStream in = s.getInputStream();
            StringBuilder head = new StringBuilder();
            for (int b; head.indexOf("\r\n\r\n") < 0 && (b = in.read()) >= 0; ) head.append((char) b);
            if (head.isEmpty()) continue; // no request came on it
            boolean reset = head.indexOf(" /reset ") > 0;
            if (reset) {
              s.setSoLinger(true, 0);
              s.close();
            } else {
              s.getOutputStream().write("HTTP/1.1 200 OK\r\nX-Reply: early\r\nContent-Length: 0\r\n\r\n".getBytes(StandardCharsets.ISO_8859_1));
              // Read the two bytes before letting the client redirect. Closing with the reply unread can reset
              // the socket, so a read to EOF could end the server before it accepts /reset.
              expect(2, in.readNBytes(2).length);
            }
            done.release();
          }
        } catch (IOException over) { /* the test is over */ }
      }, "early-server");
      t.setDaemon(true);
      t.start();
      String early = "http://127.0.0.1:" + srv.getLocalPort();

      // The answer that is there already is the upload's.
      Vm vm = new Vm(List.of(), "dev.apksim.test");
      Connectivity.Profile.ONLINE.initialize(vm);
      HttpURLConnection c = uploading(vm, early + "/up");
      c.getOutputStream().close();
      check(done.tryAcquire(5, TimeUnit.SECONDS), "no upload");
      expect(200, soon(c));
      expect("early", c.getHeaderField("X-Reply"));
      c.disconnect();

      // A rule that came meanwhile, which closes the connections, redirects to another server. That one is asked.
      c = uploading(vm, early + "/moved");
      c.getOutputStream().close();
      check(done.tryAcquire(5, TimeUnit.SECONDS), "no upload");
      vm.net.inspector.configure(true, 16);
      Connectivity.command(vm, "rule add POST */moved 302 0 - - "
          + Base64.getEncoder().encodeToString(("Location: " + site + "/home\n").getBytes(StandardCharsets.US_ASCII)));
      asked.clear();
      expect(200, soon(c));
      expect("/home", new String(c.getInputStream().readAllBytes(), StandardCharsets.UTF_8));
      expect(1, asked.size());
      Connectivity.command(vm, "rule clear");
      vm.net.inspector.configure(false, 16);

      // The rest of an upload cannot be sent. A recorder that came meanwhile has the request with the reason.
      c = uploading(vm, early + "/reset");
      check(done.tryAcquire(5, TimeUnit.SECONDS), "no upload");
      vm.net.inspector.configure(true, 16);
      vm.net.startRecord(dir.resolve("early.har"), MatchConfig.DEFAULT);
      Object why = soon(c);
      check(why.toString().startsWith("java.net.SocketException"), why.toString());
      expect(List.of("POST /reset 0 |" + why), exchanges(vm));
      check(Connectivity.command(vm, "failures").startsWith("1 failed"), Connectivity.command(vm, "failures"));
      Connectivity.command(vm, "save");
    }
  }

  /** An upload of two bytes as JDK 24's sender streams it: the head is sent, and the body waits for a flush. */
  private static HttpURLConnection uploading(Vm vm, String url) throws IOException {
    URL u = new URL(url);
    HttpURLConnection c = GuestHttp.open(vm, u, new GuestRequest(vm, u));
    c.setDoOutput(true);
    c.setFixedLengthStreamingMode(2L);
    c.getOutputStream().write(new byte[2]);
    return c;
  }

  /** A server that could not be reached while recording cannot be reached in the replay, for the app's request or a redirect's. */
  private static void checkConnectFailure(Path dir, HttpServer srv, String site) throws Exception {
    int closed;
    try (ServerSocket s = new ServerSocket(0)) { closed = s.getLocalPort(); }
    srv.createContext("/down", ex -> {
      ex.getResponseHeaders().add("Location", "http://localhost:" + closed + "/end");
      ex.sendResponseHeaders(302, -1);
      ex.close();
    });
    Path har = dir.resolve("unreachable.har");
    List<Object> want = null;
    for (String mode : List.of("record", "replay")) {
      Vm vm = new Vm(List.of(), "dev.apksim.test");
      Connectivity.Profile.ONLINE.initialize(vm);
      if (mode.equals("record")) vm.net.startRecord(har, MatchConfig.DEFAULT);
      else HarReplay.install(vm, HarReplay.load(har));
      List<Object> got = new ArrayList<>();
      for (boolean out : new boolean[] {false, true}) {
        HttpURLConnection c = connection(vm, "POST", "http://127.0.0.1:" + closed + "/x");
        c.setDoOutput(out);
        got.add(start(c, out));
        got.add(code(c));
      }
      for (String url : List.of("http://127.0.0.1:" + closed + "/x", site + "/down")) got.add(code(connection(vm, "GET", url)));
      for (Object why : got) check(why != null && why.toString().startsWith("java.net.ConnectException"), mode + ": " + got);
      if (want == null) want = got;
      expect(want, got);
      if (mode.equals("record")) Connectivity.command(vm, "save");
      else expect("replay, 1 replayed, 0 unmatched", vm.replay.status());
    }
  }

  /** What VM has recorded: the requests, the status, the body and why there is no whole answer. */
  @SuppressWarnings("unchecked")
  private static List<String> exchanges(Vm vm) throws Exception {
    var recorded = GuestNetwork.class.getDeclaredField("recorded");
    recorded.setAccessible(true);
    return List.copyOf((List<HarFile.Entry>) recorded.get(vm.net)).stream()
        .map(e -> e.method + " " + e.url.replaceAll("^http://[^/]*", "") + " " + e.status + " " + new String(e.respBody, StandardCharsets.UTF_8) + "|" + e.error).toList();
  }

  private static String failure(InputStream in) {
    try { return "read " + in.read(); } catch (IOException e) { return e.toString(); }
  }

  /** Runs READ on a thread of its own, disconnects C once SENT, and expects that READ fails. */
  private static void disconnect(HttpURLConnection c, java.util.concurrent.Callable<?> read, Semaphore sent) throws Exception {
    FutureTask<Object> task = new FutureTask<>(read::call);
    new Thread(task, "apksim-test-http-disconnect").start();
    check(sent.tryAcquire(5, TimeUnit.SECONDS), "server never received request");
    Thread.sleep(100); // the answer so far has come, and the thread reads on
    c.disconnect();
    try { throw new AssertionError("disconnected request got " + task.get(5, TimeUnit.SECONDS)); }
    catch (ExecutionException e) { if (!(e.getCause() instanceof IOException)) throw e; }
  }

  /**
   * A request that has no whole answer: the app disconnects, the server hangs up or is late, before its status or halfway.
   * The recording says why, and a replay does not take the part for the whole.
   */
  private static void checkDisconnect(Path dir, HttpServer srv, String site) throws Exception {
    Semaphore sent = new Semaphore(0), over = new Semaphore(0);
    for (String path : List.of("/whole", "/chunks")) srv.createContext(path, ex -> {
      ex.sendResponseHeaders(200, path.equals("/whole") ? 10 : 0);
      ex.getResponseBody().write("whole body".getBytes(StandardCharsets.UTF_8));
      ex.getResponseBody().flush();
      ex.close(); // sends the last chunk
    });
    for (String path : List.of("/wait", "/half", "/gone", "/cut")) srv.createContext(path, ex -> {
      if (!path.equals("/wait") && !path.equals("/gone")) {
        ex.sendResponseHeaders(200, 10);
        ex.getResponseBody().write("half".getBytes(StandardCharsets.UTF_8));
        ex.getResponseBody().flush();
      }
      sent.release();
      try { if (!path.equals("/gone") && !path.equals("/cut")) over.tryAcquire(20, TimeUnit.SECONDS); }
      catch (InterruptedException e) { Thread.currentThread().interrupt(); }
      finally { ex.close(); }
    });
    // A rule that changes the body reads it whole before the app has an answer. Without one the app reads it as it comes.
    // With an Authenticator it reads it from the JDK's connection.
    for (String by : List.of("app", "authenticator", "rule")) try {
      boolean rule = by.equals("rule"), auth = by.equals("authenticator");
      Path har = dir.resolve("disconnect" + by + ".har");
      Vm vm = new Vm(List.of(), "dev.apksim.test");
      Connectivity.Profile.ONLINE.initialize(vm);
      vm.net.startRecord(har, MatchConfig.DEFAULT);
      vm.net.inspector.configure(true, 16);
      if (auth) vm.callStatic("Ljava/net/Authenticator;", "setDefault", "(Ljava/net/Authenticator;)V", new Authenticator() {});
      if (rule) Connectivity.command(vm, "rule add * * patch 0 - " + Base64.getEncoder().encodeToString("{}".getBytes(StandardCharsets.UTF_8)) + " -");
      List<String> want = new ArrayList<>();
      HttpURLConnection c = connection(vm, "GET", site + "/wait");
      disconnect(c, c::getResponseCode, sent);
      want.add("GET /wait 0 |closed by the app");
      HttpURLConnection half = connection(vm, "GET", site + "/half");
      disconnect(half, () -> rule ? half.getResponseCode() : half.getInputStream().readAllBytes(), sent);
      want.add("GET /half 200 " + (rule ? "" : "half") + "|closed by the app");
      sent.drainPermits();
      // Between two reads. An app that parses a body need not read its end, and one that wants the status reads nothing.
      if (!rule) for (String path : List.of("/half", "/whole", "/chunks")) {
        for (int read : path.equals("/half") ? new int[] {4} : new int[] {0, 4, 10}) {
          HttpURLConnection part = connection(vm, "GET", site + path);
          expect(200, part.getResponseCode());
          InputStream in = part.getInputStream();
          expect((path.equals("/half") ? "half" : "whole body").substring(0, read), new String(in.readNBytes(read), StandardCharsets.UTF_8));
          Thread.sleep(100); // the rest of it has come
          if (read == 10 && path.equals("/whole")) expect(0, in.available());
          part.disconnect();
          if (read == 4) check(!failure(in).startsWith("read"), path + " goes on after disconnect()");
          // The JDK's connection does not tell whether the last chunk is here.
          want.add("GET " + path + " 200 " + (path.equals("/half") ? "half|closed by the app" : "whole body|" + (auth && path.equals("/chunks") ? "closed by the app" : null)));
        }
      }
      // Read to its end, which closes the connection of an observed request.
      try (InputStream in = connection(vm, "GET", site + "/whole").getInputStream()) {
        expect("whole body", new String(in.readAllBytes(), StandardCharsets.UTF_8));
        expect(0, in.available());
      }
      want.add("GET /whole 200 " + "whole body|null");
      sent.drainPermits();
      expect(want, exchanges(vm));
      expect("0 failed", Connectivity.command(vm, "failures")); // the app's own doing

      for (String path : List.of("/gone", "/wait")) {
        c = connection(vm, "GET", site + path);
        c.setReadTimeout(200);
        Object why = code(c);
        check(why.toString().startsWith("java.") && why.toString().contains("SocketTimeoutException") == path.equals("/wait"), path + ": " + why);
        want.add("GET " + path + " 0 |" + why);
      }
      for (String path : List.of("/cut", "/half")) {
        c = connection(vm, "GET", site + path);
        c.setReadTimeout(200);
        Object why;
        if (rule) why = code(c);
        else try (InputStream in = c.getInputStream()) {
          expect("half", new String(in.readNBytes(4), StandardCharsets.UTF_8));
          why = failure(in);
        }
        check(why.toString().startsWith("java.") && why.toString().contains("SocketTimeoutException") == path.equals("/half"), path + ": " + why);
        want.add("GET " + path + " 200 " + (rule ? "" : "half") + "|" + why);
      }
      expect(want, exchanges(vm));
      check(Connectivity.command(vm, "failures").startsWith("4 failed"), Connectivity.command(vm, "failures"));
      Connectivity.command(vm, "save");
      Vm replay = new Vm(List.of(), "dev.apksim.test");
      Connectivity.Profile.ONLINE.initialize(replay);
      HarReplay.install(replay, HarReplay.load(har));
      for (String path : List.of("/wait", "/cut", "/half")) expect(599, connection(replay, "GET", site + path).getResponseCode());
      if (!rule) for (String path : auth ? List.of("/whole") : List.of("/whole", "/chunks")) expect("200 whole body", send(replay, "GET", site + path, null));
    } finally {
      over.release(10);
      Thread.sleep(50);
      over.drainPermits();
      sent.drainPermits();
    }
  }

  /** A GET over a socket, as OkHttp sends it: the status line's code, and the Location or null. */
  private static String[] socketGet(Vm vm, int port, String path, boolean cookie) throws IOException {
    try (GuestSocket s = new GuestSocket(vm)) {
      s.connect(new InetSocketAddress("127.0.0.1", port), 5000);
      s.getOutputStream().write(("GET " + path + " HTTP/1.1\r\nHost: 127.0.0.1:" + port + "\r\n" + (cookie ? "Cookie: in=1\r\n" : "") + "Connection: close\r\n\r\n").getBytes(StandardCharsets.ISO_8859_1));
      String location = null, status = null;
      for (String line : new String(s.getInputStream().readAllBytes(), StandardCharsets.ISO_8859_1).split("\r\n")) {
        if (status == null) status = line.split(" ")[1];
        if (line.toLowerCase(Locale.ROOT).startsWith("location: ")) location = line.substring(10);
      }
      return new String[] {status, location};
    }
  }

  /** The same with redirects followed by the app, 20 at most, over sockets or with an HttpURLConnection for each. */
  private static Object followed(Vm vm, int port, String path, boolean socket) throws Exception {
    for (int i = 0; i <= 20; i++) {
      String[] got;
      if (socket) got = socketGet(vm, port, path, i > 0);
      else {
        HttpURLConnection c = connection(vm, "GET", "http://127.0.0.1:" + port + path);
        c.setInstanceFollowRedirects(false);
        got = new String[] {String.valueOf(c.getResponseCode()), c.getHeaderField("Location")};
      }
      if (got[1] == null) return Integer.valueOf(got[0]);
      path = got[1];
    }
    return "java.net.ProtocolException: Too many follow-up requests: 21";
  }

  /** A page that redirects to itself, or to one that leads back, until its cookie is there: a replay that fetches it asks again. */
  private static void checkFetchedLoop(Path dir, HttpServer srv, String site) throws Exception {
    List<String> asked = Collections.synchronizedList(new ArrayList<>());
    for (String path : List.of("/page", "/signin", "/old", "/loop")) srv.createContext(path, ex -> {
      String uri = ex.getRequestURI().toString(), cookie = ex.getRequestHeaders().getFirst("Cookie");
      asked.add(uri);
      boolean in = cookie != null && cookie.contains("in=1");
      String to = switch (path) {
        case "/page" -> in ? null : uri.equals("/page") ? "/page" : "/signin?to=" + ex.getRequestURI().getQuery();
        case "/signin" -> "/page?" + ex.getRequestURI().getQuery().substring(3);
        case "/old" -> "/home";
        default -> "/loop";
      };
      if (to != null) ex.getResponseHeaders().add("Location", to);
      if (uri.equals("/page") || path.equals("/signin")) ex.getResponseHeaders().add("Set-Cookie", "in=1; Path=/");
      byte[] body = "page".getBytes(StandardCharsets.UTF_8);
      ex.sendResponseHeaders(to == null ? 200 : 302, body.length);
      ex.getResponseBody().write(body);
      ex.close();
    });
    Path empty = dir.resolve("loop-in.har");
    Files.writeString(empty, "{\"log\":{\"entries\":[]}}");
    List<String> wrong = new ArrayList<>();
    for (String client : List.of("url", "url by hand", "socket")) for (String watch : List.of("nothing", "fetch", "replay")) {
      for (String path : List.of("/page", "/page?a", "/old", "/loop")) {
        Path out = dir.resolve("loop-out-" + (client + path).replaceAll("\\W", "") + ".har");
        Vm vm = new Vm(List.of(), "dev.apksim.test");
        Connectivity.Profile.ONLINE.initialize(vm);
        if (watch.equals("fetch")) HarReplay.install(vm, HarReplay.load(empty, MatchConfig.DEFAULT, HarReplay.UnmatchedPolicy.FETCH, out));
        if (watch.equals("replay")) HarReplay.install(vm, HarReplay.load(out));
        cookies(vm, new CookieManager());
        java.util.concurrent.Callable<Object> ask = client.equals("url") ? () -> code(connection(vm, "GET", site + path))
            : () -> followed(vm, srv.getAddress().getPort(), path, client.equals("socket"));
        java.util.function.BiConsumer<Object, Object> same = (want, got) -> {
          if (!Objects.equals(want, got)) wrong.add(client + " " + watch + " " + path + ": expected " + want + ", got " + got);
        };
        asked.clear();
        if (path.equals("/loop")) {
          if (watch.equals("replay")) continue;
          same.accept("java.net.ProtocolException: Too many follow-up requests: 21", ask.call());
          same.accept(21, asked.size());
          continue;
        }
        List<String> chain = path.equals("/page") ? List.of("/page", "/page") : path.equals("/old") ? List.of("/old") : List.of("/page?a", "/signin?to=a", "/page?a");
        same.accept(200, ask.call());
        same.accept(watch.equals("replay") ? List.of() : chain, List.copyOf(asked));
        // The app asks once more: what was fetched is not asked for again.
        same.accept(200, ask.call());
        if (watch.equals("fetch")) same.accept(chain, List.copyOf(asked));
      }
    }
    check(wrong.isEmpty(), String.join("\n", wrong));
  }

  /** A shaped connection costs one profile's delays, whoever else listens to it. */
  private static void checkShapedOnce(Path dir) throws Exception {
    HttpServer srv = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
    srv.createContext("/", ex -> {
      ex.getRequestBody().readAllBytes();
      ex.sendResponseHeaders(200, 100);
      ex.getResponseBody().write(new byte[100]);
      ex.close();
    });
    srv.start();
    try {
      int port = srv.getAddress().getPort();
      String address = "http://127.0.0.1:" + port + "/shaped";
      Path empty = dir.resolve("empty.har");
      Files.writeString(empty, "{\"log\":{\"entries\":[]}}");
      for (String watch : List.of("nothing", "record", "inspector", "map", "fetch")) {
        Vm vm = new Vm(List.of(), "dev.apksim.test");
        FakeClock clock = new FakeClock();
        vm.state(Traffic.Delay.class, ignored -> clock);
        Connectivity.Profile.ONLINE.initialize(vm);
        switch (watch) {
          case "record" -> vm.net.startRecord(dir.resolve("shaped.har"), MatchConfig.DEFAULT);
          case "inspector" -> vm.net.inspector.configure(true, 16);
          case "map" -> vm.net.map("127.0.0.1=127.0.0.1:" + port);
          case "fetch" -> HarReplay.install(vm, HarReplay.load(empty, MatchConfig.DEFAULT, HarReplay.UnmatchedPolicy.FETCH, dir.resolve("shaped-out.har")));
        }
        Connectivity.command(vm, "latency 100");
        URL url = GuestNet.url(vm, null, address);
        Object c = vm.call(url, "openConnection", "()Ljava/net/URLConnection;");
        InputStream in = (InputStream) vm.call(c, "getInputStream", "()Ljava/io/InputStream;");
        expect(100, in.readAllBytes().length);
        expect(watch + " 200", watch + " " + clock.ms); // the connection's round trip and the answer's
        Connectivity.command(vm, "bandwidth 8"); // a byte a millisecond
        c = vm.call(GuestNet.url(vm, null, address + "2"), "openConnection", "()Ljava/net/URLConnection;");
        vm.call(c, "setDoOutput", "(Z)V", 1);
        try (OutputStream out = (OutputStream) vm.call(c, "getOutputStream", "()Ljava/io/OutputStream;")) { out.write(new byte[50]); }
        in = (InputStream) vm.call(c, "getInputStream", "()Ljava/io/InputStream;");
        expect(100, in.readAllBytes().length);
        expect(watch + " 350", watch + " " + clock.ms);
        if (watch.equals("record")) Connectivity.command(vm, "save");
      }

      // A socket that a rule answers is shaped as a socket, not once more for the request sent on.
      Vm vm = new Vm(List.of(), "dev.apksim.test");
      FakeClock clock = new FakeClock();
      vm.state(Traffic.Delay.class, ignored -> clock);
      Connectivity.Profile.ONLINE.initialize(vm);
      vm.net.inspector.configure(true, 16);
      vm.net.map("shaped.example.test=127.0.0.1:" + port);
      Connectivity.command(vm, "rule add GET *shaped.example.test* patch 0 - " + Base64.getEncoder().encodeToString("{}".getBytes(StandardCharsets.UTF_8)) + " -");
      Connectivity.command(vm, "latency 100");
      try (GuestSocket sock = new GuestSocket(vm)) {
        sock.connect(new InetSocketAddress(GuestNet.addresses(vm, "shaped.example.test")[0], 80), 5000);
        check(sock.wire != null, "the rule does not concern the socket");
        sock.getOutputStream().write("GET / HTTP/1.1\r\nHost: shaped.example.test\r\n\r\n".getBytes(StandardCharsets.ISO_8859_1));
        check(sock.getInputStream().readAllBytes().length > 100, "no answer");
      }
      expect(200L, clock.ms);
    } finally {
      srv.stop(0);
    }
  }

  public static void main(String[] args) throws Exception {
    Path dir = Files.createTempDirectory("art-net-parity-");
    try {
      checkPortsEndWithTheGuest();
      checkPostOnce();
      checkHostMapAndTrust(dir);
      checkMissingAuthority(dir);
      checkRefusedOnce(dir);
      checkAnswersWithoutABody(dir);
      checkDefaultsOfTheApp(dir);
      checkTrustAdds(dir);
      checkHeadersNetrcAndDownload(dir);
      checkRecordRedactReplayAndFetch(dir);
      checkControlCommandsAndInspector(dir);
      checkAsOnAPhone(dir);
      checkCookiesAndRedirects(dir);
      checkShapedOnce(dir);
      System.out.println("ART guest network parity passed");
    } finally {
      try (var walk = Files.walk(dir)) {
        walk.sorted(Comparator.reverseOrder()).forEach(p -> { try { Files.deleteIfExists(p); } catch (IOException ignored) {} });
      }
    }
  }
}
