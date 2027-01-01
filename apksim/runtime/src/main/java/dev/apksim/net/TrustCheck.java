package dev.apksim.net;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.PrintStream;
import java.net.HttpURLConnection;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyStore;
import java.util.Collections;
import java.util.Map;
import java.util.WeakHashMap;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.SSLSocketFactory;

/**
 * Checks what is said of a server whose certificate an authority signed that the app does not trust (docs/internals/network.md
 * "Certificate authorities"), the way translated app code meets it: through Net's hooks, against a server on this machine with
 * an authority made here. In every mode each request is one failure of `network failures`, and the log names the authority once.
 * `direct`: nothing on, then the inspector; `record`, and `fetch`: a replay that fetches what it lacks; `trust`: recording with
 * --network-trust, and `store`: -Djavax.net.ssl.trustStore, where nothing fails. Run by scripts/check-net-trust.sh; exits 1 on any failure.
 */
public final class TrustCheck {
  private static final String HOST = "secure.trust.test";
  private static final ByteArrayOutputStream LOG = new ByteArrayOutputStream();
  private static int failures;
  private static int port;

  private static void check(boolean ok, String what) {
    System.out.println((ok ? "ok   " : "FAIL ") + what);
    if (!ok) failures++;
  }

  private interface Request { String send() throws Exception; }

  /** With an app's socket, its handshake started by the app or left to the first byte sent. */
  private static String socket(SSLSocketFactory factory, boolean started) throws IOException {
    Socket raw = new Socket();
    Net.connect(raw, new InetSocketAddress(HOST, port), 5000);
    try (SSLSocket s = (SSLSocket) Net.createSocket(factory, raw, HOST, port, true)) {
      if (started) s.startHandshake();
      OutputStream out = Net.outputStream(s);
      out.write(("GET /a HTTP/1.1\r\nHost: " + HOST + ":" + port + "\r\n\r\n").getBytes(StandardCharsets.ISO_8859_1));
      out.flush();
      return String.valueOf(Net.readLine(Net.inputStream(s)));
    }
  }

  private static String url() throws IOException {
    HttpURLConnection c = (HttpURLConnection) Net.openConnection(URI.create("https://" + HOST + ":" + port + "/a").toURL());
    return "HTTP/1.1 " + c.getResponseCode();
  }

  /** Each way an app makes TLS: the answer's first line starts with [want], and [failed] says what `network failures` has of it. */
  private static void all(String when, String want, String failed) throws Exception {
    SSLContext made = SSLContext.getInstance("TLS");
    Net.initTls(made, null, null, null);
    Map<String, Request> ways = new java.util.LinkedHashMap<>();
    ways.put("the default factory", () -> socket((SSLSocketFactory) Net.defaultTlsFactory(), true));
    ways.put("the default context", () -> socket(Net.defaultTls().getSocketFactory(), true));
    ways.put("a context of the app's", () -> socket(made.getSocketFactory(), true));
    ways.put("a handshake the first byte starts", () -> socket(made.getSocketFactory(), false));
    ways.put("HttpURLConnection", TrustCheck::url);
    for (Map.Entry<String, Request> w : ways.entrySet()) {
      NetFailures.command(true);
      String got;
      try {
        got = w.getValue().send();
      } catch (IOException e) {
        got = "refused";
      }
      Thread.sleep(100);  // the tap reads what passed on its own thread
      String said = NetFailures.command(false);
      check(got.startsWith(want) && said.startsWith(failed), when + ", " + w.getKey() + ": " + got + ", " + said);
    }
  }

  private static long named(String issuer) {
    return LOG.toString(StandardCharsets.UTF_8).lines().filter(l -> l.contains("does not trust the authority") && l.contains(issuer)).count();
  }

  public static void main(String[] args) throws Exception {
    String mode = args[0];
    Path dir = Path.of(args[1]);
    PrintStream err = System.err;
    System.setErr(new PrintStream(LOG, true, StandardCharsets.UTF_8));
    DeviceCa authority = DeviceCa.inMemory();
    String issuer = authority.certificate().getSubjectX500Principal().getName();
    Path pem = dir.resolve("ca.pem"), store = dir.resolve("store.p12");
    Files.writeString(pem, authority.pem());
    KeyStore ks = KeyStore.getInstance("PKCS12");
    ks.load(null, null);
    ks.setCertificateEntry("ca", authority.certificate());
    try (OutputStream out = Files.newOutputStream(store)) {
      ks.store(out, "changeit".toCharArray());
    }

    Map<Socket, String> names = Collections.synchronizedMap(new WeakHashMap<>());
    SSLContext serving = authority.serving(names);
    ServerSocket server = new ServerSocket(0, 50, InetAddress.getLoopbackAddress());
    port = server.getLocalPort();
    Thread t = new Thread(() -> {
      while (true) {
        try (Socket raw = server.accept(); SSLSocket s = (SSLSocket) serving.getSocketFactory().createSocket(raw, null, true)) {
          names.put(s, HOST);
          InputStream in = s.getInputStream();
          for (String l; (l = Net.readLine(in)) != null && !l.isEmpty(); ) {}
          s.getOutputStream().write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok".getBytes(StandardCharsets.ISO_8859_1));
        } catch (IOException e) {
          // refused by the client
        }
      }
    });
    t.setDaemon(true);
    t.start();

    String one = "1 failed: " + HOST + " TLS handshake failed: the certificate's authority is not trusted: " + issuer;
    if (mode.equals("store")) {
      System.setProperty("javax.net.ssl.trustStore", store.toString());
      System.setProperty("javax.net.ssl.trustStorePassword", "changeit");
    }
    if (mode.equals("record") || mode.equals("trust")) System.setProperty("apksim.network", "record:" + dir.resolve("out.har"));
    if (mode.equals("trust")) System.setProperty("apksim.networkTrust", pem.toString());
    if (mode.equals("fetch")) {
      Path in = dir.resolve("in.har");
      Files.writeString(in, "{\"log\":{\"version\":\"1.2\",\"entries\":[]}}");
      System.setProperty("apksim.network", "replay:" + in);
      System.setProperty("apksim.networkUnmatched", "fetch:" + dir.resolve("fetched.har"));
    }
    System.setProperty("apksim.networkHost", HOST + "=127.0.0.1:" + port);
    Net.configure();
    switch (mode) {
      case "direct" -> {
        all("relayed", "refused", one);
        check(named(issuer) == 1, "five requests in, the log names " + issuer + " once");
        Inspector.on = true;
        Net.capture(true, true);
        all("the inspector on", "refused", one);
      }
      case "record" -> all("recording", "refused", one);
      case "fetch" -> all("fetching what a replay lacks", "HTTP/1.1 599", "1 failed: network replay: no recorded response for GET https://" + HOST);
      default -> all(mode, "HTTP/1.1 200", "0 failed");
    }
    String log = LOG.toString(StandardCharsets.UTF_8);
    boolean refused = !mode.equals("trust") && !mode.equals("store");
    check(named(issuer) == (refused ? 1 : 0), refused ? "the log names " + issuer + " once" : "the log names no authority");
    if (refused) check(log.contains("--jvm -Djavax.net.ssl.trustStore=") && log.contains("trustStorePassword"), "and how to add it");
    if (failures > 0) err.println(log);
    System.out.println(failures == 0 ? "all ok" : failures + " FAILED");
    System.exit(failures == 0 ? 0 : 1);
  }
}
