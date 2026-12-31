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
import java.util.*;
import java.util.concurrent.atomic.AtomicReference;
import javax.net.ssl.*;

/**
 * Focused unit tests for ART's full guest network engine parity:
 * --network-host & --network-trust across HttpURLConnection, Socket, SSLContext/TrustManagerFactory & AndroidCAStore;
 * --header, --header-file & --netrc download auth + cross-origin redirect stripping;
 * HAR recording, redaction, replay matching, fetch:OUT & .secrets;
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

  private static SSLServerSocket startTlsServer(Path p12, String responseBody) throws Exception {
    KeyStore ks = KeyStore.getInstance("PKCS12");
    try (InputStream in = Files.newInputStream(p12)) { ks.load(in, "changeit".toCharArray()); }
    KeyManagerFactory kmf = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
    kmf.init(ks, "changeit".toCharArray());
    SSLContext ctx = SSLContext.getInstance("TLS");
    ctx.init(kmf.getKeyManagers(), null, null);
    SSLServerSocket server = (SSLServerSocket) ctx.getServerSocketFactory().createServerSocket(0, 16, InetAddress.getByName("127.0.0.1"));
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
          byte[] body = (responseBody + ":" + host).getBytes(StandardCharsets.UTF_8);
          String resp = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: " + body.length
              + "\r\nConnection: close\r\n\r\n";
          OutputStream os = client.getOutputStream();
          os.write(resp.getBytes(StandardCharsets.ISO_8859_1));
          os.write(body);
          os.flush();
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

  public static void main(String[] args) throws Exception {
    Path dir = Files.createTempDirectory("art-net-parity-");
    try {
      checkHostMapAndTrust(dir);
      checkHeadersNetrcAndDownload(dir);
      checkRecordRedactReplayAndFetch(dir);
      checkControlCommandsAndInspector(dir);
      System.out.println("ART guest network parity passed");
    } finally {
      try (var walk = Files.walk(dir)) {
        walk.sorted(Comparator.reverseOrder()).forEach(p -> { try { Files.deleteIfExists(p); } catch (IOException ignored) {} });
      }
    }
  }
}
