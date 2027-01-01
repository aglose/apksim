package dev.apksim.art;

import dev.apksim.net.HarFile;
import dev.apksim.net.HarFile.Header;
import dev.apksim.net.HarFile.Reply;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.cert.Certificate;
import java.util.*;
import java.util.concurrent.locks.ReentrantLock;
import java.util.zip.GZIPInputStream;
import javax.net.ssl.*;

/**
 * In-process HTTP/1.1 & HTTPS URLConnection backed by GuestSocket, honoring --network-host,
 * --network-trust, recording, inspector rules (mock, latency, forward/rebase, JSON patch),
 * and offline gating. Headers, cookies and redirects are as in JdkHttp's connection, which an app has
 * when nothing listens: GuestRequest's. Traffic shaping is the caller's: GuestNet's for a URL connection, GuestSocket's
 * for a socket and HarReplay's for a request it fetches.
 */
final class GuestHttp {
  private static final int DEFAULT_TIMEOUT = 30_000;
  private static final String CLOSED_BY_APP = "closed by the app"; // as the default engine's Tap
  private static final int MAX_TEE_BYTES = 8 * 1024 * 1024;

  /** Marker for connections already recorded by GuestHttp / GuestNetwork. */
  interface Observed {}

  private GuestHttp() {}

  static HttpURLConnection open(Vm vm, URL url) {
    return open(vm, url, null);
  }

  static HttpURLConnection open(Vm vm, URL url, GuestRequest request) {
    Exchange x = new Exchange(vm, url, request);
    return "https".equalsIgnoreCase(url.getProtocol()) ? new Secure(x) : new Plain(x);
  }

  /** Execute one live HTTP/1.1 exchange (used by GuestHttp, ReplayWire, and replay fetch:OUT). */
  record LiveResult(int status, String reason, List<Header> headers, byte[] rawBody, byte[] decodedBody,
                    boolean gzip, Certificate[] certs, String cipherSuite, long elapsedMs) {}

  static LiveResult executeLive(Vm vm, String method, String urlString, List<Header> reqHeaders, byte[] reqBody,
                                SSLSocketFactory customFactory, HostnameVerifier customVerifier,
                                int connectTimeout, int readTimeout, long maxBodyBytes, Exchange owner) throws IOException {
    Opened opened = openLive(vm, method, urlString, reqHeaders, reqBody, customFactory, customVerifier,
        connectTimeout, readTimeout, owner);
    try {
      boolean chunked = opened.chunked;
      byte[] rawBody;
      if (opened.noBody) {
        rawBody = new byte[0];
      } else if (chunked) {
        rawBody = readAllCapped(new ChunkedInputStream(opened.bin), maxBodyBytes);
      } else if (opened.contentLength >= 0) {
        if (maxBodyBytes >= 0 && opened.contentLength > maxBodyBytes) {
          throw new IOException("HTTP response body exceeds " + maxBodyBytes + " byte limit");
        }
        if (opened.contentLength > Integer.MAX_VALUE) {
          throw new IOException("HTTP response body too large to buffer: " + opened.contentLength);
        }
        rawBody = readExact(opened.bin, (int) opened.contentLength);
      } else {
        rawBody = readAllCapped(opened.bin, maxBodyBytes);
      }
      List<Header> outHeaders = opened.headers;
      if (chunked) {
        outHeaders = new ArrayList<>(opened.headers);
        outHeaders.removeIf(h -> h.name().equalsIgnoreCase("Transfer-Encoding")
            || h.name().equalsIgnoreCase("Content-Length"));
        outHeaders.add(new Header("Content-Length", String.valueOf(rawBody.length)));
        outHeaders = List.copyOf(outHeaders);
      }
      byte[] decoded = rawBody;
      boolean decodedGzip = false;
      if (opened.gzip && rawBody.length > 0) {
        try (GZIPInputStream gis = new GZIPInputStream(new ByteArrayInputStream(rawBody))) {
          decoded = gis.readAllBytes();
          decodedGzip = true;
        } catch (IOException ignored) {}
      }
      return new LiveResult(opened.status, opened.reason, outHeaders, rawBody, decoded, decodedGzip,
          opened.certs, opened.cipherSuite, (System.nanoTime() - opened.t0) / 1_000_000L);
    } finally {
      try { opened.wire.close(); } catch (IOException ignored) {}
    }
  }

  private record Opened(Socket wire, BufferedInputStream bin, int status, String reason, List<Header> headers,
                        boolean noBody, boolean chunked, long contentLength, boolean gzip,
                        Certificate[] certs, String cipherSuite, long t0) {}

  private record Transport(Socket wire, Certificate[] certs, String cipherSuite, long t0) {}

  // An ordinary URLConnection defaults to waiting indefinitely. Keep the existing limit
  // on exchanges made for recording, inspection and replay.
  private static int timeout(int value, Exchange owner) {
    return value > 0 || (owner != null && owner.delegated) ? value : DEFAULT_TIMEOUT;
  }

  private static Transport dial(Vm vm, URL u, SSLSocketFactory customFactory, HostnameVerifier customVerifier,
                                int connectTimeout, int readTimeout, Exchange owner) throws IOException {
    long t0 = System.nanoTime();
    HostnameVerifier defaultVerifier = HttpsURLConnection.getDefaultHostnameVerifier();
    boolean secure = "https".equalsIgnoreCase(u.getProtocol());
    if (!secure && !"http".equalsIgnoreCase(u.getProtocol())) throw new IOException("unsupported protocol: " + u.getProtocol());
    String host = u.getHost();
    int port = u.getPort() > 0 ? u.getPort() : u.getDefaultPort();
    GuestNetwork.Route mapped = vm.net.routeForHost(host);
    String connectHost = mapped != null ? mapped.host() : host;
    int connectPort = mapped != null && mapped.port() > 0 ? mapped.port() : port;

    Socket raw = new Socket(Proxy.NO_PROXY);
    boolean handedOff = false;
    try {
      if (owner != null && owner.delegated) raw.setTcpNoDelay(true);
      if (owner != null) owner.track(raw);
      if (!Connectivity.track(vm, raw)) throw new UnknownHostException("Unable to resolve host \"" + host + "\"");
      int cTimeout = timeout(connectTimeout, owner);
      long c0 = System.nanoTime();
      try {
        raw.connect(new InetSocketAddress(connectHost, connectPort), cTimeout);
      } catch (IOException e) {
        if (owner == null || !owner.closed)
          vm.net.recordConnectFailure(host, port, e, System.currentTimeMillis(), (System.nanoTime() - c0) / 1_000_000L);
        throw e;
      }
      int rTimeout = timeout(readTimeout, owner);
      raw.setSoTimeout(rTimeout);
      Socket wire = raw;
      Certificate[] certs = null;
      String cipherSuite = null;
      if (secure) {
        SSLSocketFactory factory = customFactory != null ? customFactory : vm.net.defaultSslSocketFactory();
        SSLSocket ssl = (SSLSocket) factory.createSocket(raw, host, port, true);
        boolean customNonDefault = customVerifier != null && customVerifier != defaultVerifier;
        SSLParameters params = ssl.getSSLParameters();
        if (!customNonDefault) params.setEndpointIdentificationAlgorithm("HTTPS");
        ssl.setSSLParameters(params);
        ssl.startHandshake();
        if (customNonDefault && !customVerifier.verify(host, ssl.getSession())) {
          throw new SSLPeerUnverifiedException("Hostname " + host + " not verified");
        }
        SSLSession session = ssl.getSession();
        if (owner != null) owner.session = session;
        cipherSuite = session.getCipherSuite();
        try { certs = session.getPeerCertificates(); } catch (SSLPeerUnverifiedException ignored) {}
        wire = ssl;
      }
      handedOff = true;
      return new Transport(wire, certs, cipherSuite, t0);
    } finally {
      if (!handedOff) try { raw.close(); } catch (IOException ignored) {}
    }
  }

  private static void writeHead(Vm vm, URL u, String method, List<Header> reqHeaders, OutputStream out,
                                long length, boolean chunked) throws IOException {
    String host = u.getHost();
    int port = u.getPort() > 0 ? u.getPort() : u.getDefaultPort();
    String path = u.getFile();
    if (path == null || path.isEmpty()) path = "/";
    StringBuilder head = new StringBuilder(method).append(' ').append(path).append(" HTTP/1.1\r\nHost: ");
    String named = headerValue(reqHeaders, "Host"); // the app's own
    head.append(named != null ? named : port != u.getDefaultPort() ? host + ":" + port : host);
    head.append("\r\nConnection: close\r\n");
    boolean hasUa = false, hasBody = length >= 0;
    for (Header h : reqHeaders) {
      String k = h.name().toLowerCase(Locale.ROOT);
      if (k.equals("host") || k.equals("connection")) continue;
      if (k.equals("user-agent")) hasUa = true;
      if (k.equals("content-length") || k.equals("transfer-encoding")) { hasBody = true; continue; } // its length is below
      head.append(h.name()).append(": ").append(h.value()).append("\r\n");
    }
    if (!hasUa) {
      String ua = vm.system.property("http.agent");
      if (ua != null && !ua.isEmpty()) head.append("User-Agent: ").append(ua).append("\r\n");
    }
    if (chunked) head.append("Transfer-Encoding: chunked\r\n");
    else if (hasBody) {
      head.append("Content-Length: ").append(Math.max(length, 0)).append("\r\n");
    }
    out.write(head.append("\r\n").toString().getBytes(StandardCharsets.ISO_8859_1));
  }

  /** A direct upload on the JDK 24 Host path. Closing the body leaves the socket open for the reply. */
  private static final class Upload extends OutputStream {
    final OutputStream wire;
    final List<Header> headers;
    final byte[] frame;
    long left;
    boolean closed;

    Upload(OutputStream wire, List<Header> headers, long length, int chunk) {
      this.wire = wire;
      this.headers = headers;
      frame = chunk < 0 ? null : new byte[chunk + 12];
      left = length;
    }

    @Override public void write(int b) throws IOException { write(new byte[]{(byte) b}, 0, 1); }
    @Override public void write(byte[] b, int off, int len) throws IOException {
      Objects.checkFromIndexSize(off, len, b.length);
      if (closed) throw new IOException("Stream is closed");
      if (len == 0) return;
      if (frame == null) {
        if (len > left) throw abort("too many bytes written");
        wire.write(b, off, len);
        left -= len;
        return;
      }
      // One bounded write per chunk, even when a large write bypasses BufferedOutputStream.
      while (len > 0) {
        int n = Math.min(len, frame.length - 12);
        byte[] prefix = (Integer.toHexString(n) + "\r\n").getBytes(StandardCharsets.US_ASCII);
        System.arraycopy(prefix, 0, frame, 0, prefix.length);
        System.arraycopy(b, off, frame, prefix.length, n);
        frame[prefix.length + n] = 13;
        frame[prefix.length + n + 1] = 10;
        wire.write(frame, 0, prefix.length + n + 2);
        off += n;
        len -= n;
      }
    }
    private IOException abort(String message) {
      closed = true;
      try { wire.close(); } catch (IOException ignored) {}
      return new IOException(message);
    }
    @Override public void flush() throws IOException { wire.flush(); }
    @Override public void close() throws IOException {
      if (closed) return;
      if (left > 0) throw abort("insufficient data written");
      closed = true;
      if (frame != null) wire.write("0\r\n\r\n".getBytes(StandardCharsets.US_ASCII));
      flush();
    }
  }

  /** Whether the server has closed a connection that nothing was sent on, asked as the JDK asks of one that it kept. */
  private static boolean gone(Socket wire) {
    try {
      wire.setSoTimeout(1);
      wire.getInputStream().read(); // the end, or an answer to no request
      return true;
    } catch (SocketTimeoutException quiet) { return false; }
    catch (IOException broken) { return true; }
  }

  private static Opened openLive(Vm vm, String method, String urlString, List<Header> reqHeaders, byte[] reqBody,
                                 SSLSocketFactory customFactory, HostnameVerifier customVerifier,
                                 int connectTimeout, int readTimeout, Exchange owner) throws IOException {
    URL u = new URL(urlString);
    Transport transport = owner == null ? null : owner.pending;
    // A POST fails then, as with nothing on. The head and body of an upload are on the wire already, and not here to send again.
    if (transport != null && reqBody == null && owner.upload == null && gone(transport.wire)) {
      owner.discardPending();
      transport = null;
    }
    if (owner != null) owner.pending = null;
    if (transport == null) transport = dial(vm, u, customFactory, customVerifier, connectTimeout, readTimeout, owner);
    Socket wire = transport.wire;
    boolean handedOff = false;
    try {
      if (owner != null) owner.sent = true;
      wire.setSoTimeout(timeout(readTimeout, owner));
      OutputStream out = wire.getOutputStream();
      if (owner == null || owner.upload == null) {
        writeHead(vm, u, method, reqHeaders, out, reqBody == null || reqBody.length == 0 ? -1 : reqBody.length, false);
        if (reqBody != null && reqBody.length > 0) out.write(reqBody);
        out.flush();
      } else {
        owner.upload = null; // the first request is already on the wire, redirects have no body
      }

      BufferedInputStream bin = new BufferedInputStream(wire.getInputStream());
      int status;
      String reason;
      List<Header> respHeaders = new ArrayList<>();
      do {
        String statusLine = readLine(bin);
        if (statusLine == null || !statusLine.startsWith("HTTP/1.")) throw new IOException("invalid HTTP status: " + statusLine);
        String[] parts = statusLine.split(" ", 3);
        if (parts.length < 2) throw new IOException("invalid HTTP status: " + statusLine);
        try { status = Integer.parseInt(parts[1]); }
        catch (NumberFormatException e) { throw new IOException("invalid HTTP status code: " + parts[1], e); }
        reason = parts.length > 2 ? parts[2] : "";
        respHeaders.clear();
        for (;;) {
          String line = readLine(bin);
          if (line == null || line.isEmpty()) break;
          int colon = line.indexOf(':');
          if (colon > 0) respHeaders.add(new Header(line.substring(0, colon).trim(), line.substring(colon + 1).trim()));
        }
      } while (status >= 100 && status < 200);

      String te = headerValue(respHeaders, "Transfer-Encoding");
      String cl = headerValue(respHeaders, "Content-Length");
      String ce = headerValue(respHeaders, "Content-Encoding");
      boolean noBody = "HEAD".equalsIgnoreCase(method) || status == 204 || status == 304;
      boolean chunked = !noBody && te != null && te.toLowerCase(Locale.ROOT).contains("chunked");
      long contentLength = -1L;
      if (!noBody && !chunked && cl != null) {
        try {
          long parsed = Long.parseLong(cl.trim());
          if (parsed < 0) throw new IOException("negative Content-Length: " + cl);
          contentLength = parsed;
        } catch (NumberFormatException e) {
          throw new IOException("invalid Content-Length: " + cl, e);
        }
      }
      boolean gzip = ce != null && ce.strip().matches("(?i)(x-)?gzip");
      handedOff = true;
      Opened opened = new Opened(wire, bin, status, reason, List.copyOf(respHeaders), noBody, chunked, contentLength, gzip,
          transport.certs, transport.cipherSuite, transport.t0);
      if (owner != null) owner.begun = opened;
      return opened;
    } finally {
      if (!handedOff) try { wire.close(); } catch (IOException ignored) {}
    }
  }

  /** A fail rule's request: {@link #end} waits where the rule says so, keeps the row and gives what the app's read throws. */
  static final class RuleFailure extends IOException {
    private final Vm vm;
    private final GuestInspector.Rule rule;
    private final HarFile.Entry entry;
    private final long addedMs, t0 = System.nanoTime();

    RuleFailure(Vm vm, GuestInspector.Rule rule, HarFile.Entry entry, long addedMs) {
      super(GuestInspector.FAILURES.get(rule.fail));
      this.vm = vm;
      this.rule = rule;
      this.entry = entry;
      this.addedMs = addedMs;
    }

    /** {@code readTimeout}: the app's, 0 for none. {@code gone}: whether the app gave the connection up meanwhile. */
    IOException end(int readTimeout, java.util.function.BooleanSupplier gone) {
      boolean waits = rule.fail.equals("timeout");
      try {
        while (waits && !gone.getAsBoolean() && (readTimeout == 0 || System.nanoTime() - t0 < readTimeout * 1_000_000L)) Thread.sleep(10);
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      }
      entry.timeMs = (System.nanoTime() - t0) / 1_000_000;
      entry.error = getMessage();
      vm.net.record(entry, null, rule.id, addedMs, false, null);
      if (waits) return gone.getAsBoolean() ? new SocketException("Socket closed")
          : Thread.currentThread().isInterrupted() ? new InterruptedIOException("interrupted") : new SocketTimeoutException("timeout");
      return rule.fail.equals("reset") ? new SocketException("Connection reset")
          : new IOException("unexpected end of stream on " + entry.url, new EOFException("\\n not found: limit=0 content="));
    }

    boolean eof() { return rule.fail.equals("eof"); }
  }

  /** Apply inspector rules and/or execute live, returning a Reply and recording in GuestNetwork. */
  static Reply dispatchLive(Vm vm, String method, String url, List<Header> reqHeaders, byte[] reqBody,
                            SSLSocketFactory customFactory, HostnameVerifier customVerifier,
                            int connectTimeout, int readTimeout, Exchange owner) throws IOException {
    long wallStart = System.currentTimeMillis();
    GuestInspector.Rule rule = vm.net.inspector.match(method, url);
    long addedMs = 0;
    if (rule != null && rule.latencyMs > 0) {
      try { Thread.sleep(rule.latencyMs); } catch (InterruptedException e) { Thread.currentThread().interrupt(); throw new InterruptedIOException(); }
      addedMs = rule.latencyMs;
    }
    if (rule != null && rule.status > 0) {
      List<Header> hs = new ArrayList<>();
      hs.add(new Header("Content-Type", rule.type));
      hs.addAll(rule.headers);
      hs.add(new Header("Content-Length", String.valueOf(rule.body.length)));
      hs.add(new Header("X-Apksim-Rule", String.valueOf(rule.id)));
      HarFile.Entry e = makeEntry(wallStart, 0, method, url, reqHeaders, reqBody, rule.status, statusText(rule.status), hs, rule.body, false);
      vm.net.record(e, null, rule.id, addedMs, false, null);
      return new Reply(rule.status, statusText(rule.status), List.copyOf(hs), "HEAD".equalsIgnoreCase(method) ? new byte[0] : rule.body);
    }
    if (rule != null && rule.fail != null) throw new RuleFailure(vm, rule,
        makeEntry(wallStart, 0, method, url, reqHeaders, reqBody, 0, "", List.of(), new byte[0], false), addedMs);
    if (rule != null && rule.forward != null) return forward(vm, rule, method, url, reqHeaders, reqBody, wallStart, addedMs);
    LiveResult res = executeLive(vm, method, url, reqHeaders, reqBody, customFactory, customVerifier,
        connectTimeout, readTimeout, -1L, owner);
    if (owner != null) {
      owner.certs = res.certs;
      owner.cipherSuite = res.cipherSuite;
    }
    List<Header> outHeaders = new ArrayList<>(res.headers);
    byte[] wireBody = res.rawBody;
    byte[] recordBody = res.decodedBody;
    boolean recordGzip = res.gzip;
    String patchOutcome = null;
    if (rule != null && rule.patching) {
      if (res.status >= 200 && res.status < 300) {
        byte[] patched = GuestInspector.applyPatch(res.decodedBody, rule.patch);
        if (patched != null) {
          wireBody = recordBody = patched;
          recordGzip = false;
          outHeaders.removeIf(h -> h.name().equalsIgnoreCase("Content-Encoding") || h.name().equalsIgnoreCase("Content-Length") || h.name().equalsIgnoreCase("Transfer-Encoding"));
          outHeaders.add(new Header("Content-Length", String.valueOf(patched.length)));
          patchOutcome = "";
        } else {
          patchOutcome = "not JSON";
        }
      } else {
        patchOutcome = "status " + res.status;
      }
    }
    HarFile.Entry e = makeEntry(wallStart, res.elapsedMs, method, url, reqHeaders, reqBody, res.status, res.reason, outHeaders, recordBody, recordGzip);
    vm.net.record(e, res.certs, rule != null ? rule.id : 0, addedMs, false, patchOutcome);
    return new Reply(res.status, res.reason, List.copyOf(outHeaders), wireBody);
  }

  private static final java.util.Set<String> HOP_HEADERS = java.util.Set.of("host", "content-length", "connection", "keep-alive",
      "transfer-encoding", "te", "trailer", "upgrade", "expect", "http2-settings");
  private static final int FORWARD_BODY_MAX = 16 * 1024 * 1024;

  /**
   * A forward rule's answer, as the default engine's (`NetEngine.answerForward`): the target gets the method, the body and
   * the headers but the connection's own and the ones recordings redact, with `X-Apksim-Original-Url` naming where the app
   * sent it. One that cannot be reached is a 502 with the reason. Redirects are the app's to follow.
   */
  private static Reply forward(Vm vm, GuestInspector.Rule rule, String method, String url, List<Header> reqHeaders,
                               byte[] reqBody, long wallStart, long addedMs) throws IOException {
    long t0 = System.nanoTime();
    int status;
    byte[] body;
    List<Header> headers = new ArrayList<>();
    try {
      if (reqBody != null && reqBody.length > FORWARD_BODY_MAX)
        throw new IOException("a request body over " + FORWARD_BODY_MAX + " bytes is not forwarded");
      String target = rule.rebase ? GuestInspector.rebaseUrl(rule.forward, url) : rule.forward;
      if (target == null) throw new IOException("the app's path cannot be added to a rebase target (dot segments, empty segments, ';', '\\' or an encoded '.', '/' or '\\')");
      List<String[]> sent = new ArrayList<>();
      java.util.Set<String> redacted = vm.net.redact();
      for (Header h : reqHeaders == null ? List.<Header>of() : reqHeaders) {
        String n = h.name().toLowerCase(Locale.ROOT);
        if (HOP_HEADERS.contains(n) || n.startsWith("proxy-") || n.startsWith("x-apksim-") || redacted.contains(n)) continue;
        sent.add(new String[] {h.name(), h.value()});
      }
      sent.add(new String[] {"X-Apksim-Original-Url", url});
      var r = dev.apksim.net.ForwardSend.send(method, target, sent, reqBody == null || reqBody.length == 0 ? null : reqBody, FORWARD_BODY_MAX);
      status = r.status();
      body = r.body();
      boolean head = method.equalsIgnoreCase("HEAD");
      for (String[] h : r.headers()) {
        String n = h[0].toLowerCase(Locale.ROOT);
        // A HEAD's Content-Length is the size a GET would have.
        boolean size = head && n.equals("content-length");
        if (!size && (HOP_HEADERS.contains(n) || n.startsWith(":") || n.startsWith("proxy-") || n.equals("x-apksim-rule"))) continue;
        headers.add(new Header(h[0], h[1]));
      }
      if (!head && status != 204 && status != 304) headers.add(new Header("Content-Length", String.valueOf(body.length)));
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new InterruptedIOException("interrupted while forwarding");
    } catch (IOException | RuntimeException e) {
      String error = ("forward to " + rule.forward + " failed: " + (e.getMessage() == null ? e.getClass().getSimpleName() : e.getMessage()))
          .replaceAll("[^\\x20-\\x7e]", " ");
      status = 502;
      body = (error + "\n").getBytes(StandardCharsets.UTF_8);
      headers.clear();
      headers.add(new Header("Content-Type", "text/plain; charset=utf-8"));
      headers.add(new Header("X-Apksim-Error", error));
      headers.add(new Header("Content-Length", String.valueOf(body.length)));
      System.err.println("[apksim] network inspector: rule " + rule.id + ": " + error);
    }
    headers.add(new Header("X-Apksim-Rule", String.valueOf(rule.id)));
    List<Header> out = List.copyOf(headers);
    vm.net.record(makeEntry(wallStart, (System.nanoTime() - t0) / 1_000_000L, method, url, reqHeaders, reqBody, status,
        statusText(status), out, body, false), null, rule.id, addedMs, true, null);
    return new Reply(status, statusText(status), out, method.equalsIgnoreCase("HEAD") ? new byte[0] : body);
  }

  private static HarFile.Entry makeEntry(long wallStart, long ms, String method, String url, List<Header> reqHeaders,
                                         byte[] reqBody, int status, String reason, List<Header> respHeaders,
                                         byte[] respBody, boolean gzip) {
    HarFile.Entry e = new HarFile.Entry();
    e.wallMs = wallStart;
    e.started = java.time.Instant.ofEpochMilli(wallStart).toString();
    e.timeMs = ms;
    e.method = method;
    e.url = url;
    e.reqHeaders = reqHeaders == null ? List.of() : reqHeaders;
    e.reqBody = reqBody == null ? new byte[0] : reqBody;
    e.reqSha = HarFile.hash(e.reqBody);
    e.status = status;
    e.statusText = reason == null ? "" : reason;
    e.respHeaders = respHeaders;
    e.respBody = respBody;
    e.gzip = gzip;
    return e;
  }

  static String statusText(int code) {
    return switch (code) {
      case 200 -> "OK";
      case 201 -> "Created";
      case 204 -> "No Content";
      case 301 -> "Moved Permanently";
      case 302 -> "Found";
      case 304 -> "Not Modified";
      case 400 -> "Bad Request";
      case 401 -> "Unauthorized";
      case 403 -> "Forbidden";
      case 404 -> "Not Found";
      case 500 -> "Internal Server Error";
      case 502 -> "Bad Gateway";
      case 599 -> "No Recorded Response";
      default -> "";
    };
  }

  private static String headerValue(List<Header> hs, String name) {
    for (int i = hs.size() - 1; i >= 0; i--) if (hs.get(i).name().equalsIgnoreCase(name)) return hs.get(i).value();
    return null;
  }

  private static String readLine(InputStream in) throws IOException {
    ByteArrayOutputStream b = new ByteArrayOutputStream(64);
    int c;
    while ((c = in.read()) != -1) {
      if (c == '\n') break;
      b.write(c);
      if (b.size() > 65536) throw new IOException("HTTP line too long");
    }
    if (c == -1 && b.size() == 0) return null;
    String s = b.toString(StandardCharsets.ISO_8859_1);
    return s.endsWith("\r") ? s.substring(0, s.length() - 1) : s;
  }

  private static byte[] readExact(InputStream in, int length) throws IOException {
    byte[] buf = new byte[length];
    int got = 0;
    while (got < length) {
      int n = in.read(buf, got, length - got);
      if (n < 0) throw new EOFException("truncated HTTP body");
      got += n;
    }
    return buf;
  }

  private static byte[] readAllCapped(InputStream in, long maxBytes) throws IOException {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    byte[] buf = new byte[16384];
    long total = 0;
    int n;
    while ((n = in.read(buf)) >= 0) {
      total += n;
      if (maxBytes >= 0 && total > maxBytes) {
        throw new IOException("HTTP response body exceeds " + maxBytes + " byte limit");
      }
      out.write(buf, 0, n);
    }
    return out.toByteArray();
  }

  /** Streaming HTTP/1.1 chunked decoder. */
  private static final class ChunkedInputStream extends InputStream {
    private InputStream in;
    private int remaining;
    private boolean eof;
    private boolean needCrlf;

    ChunkedInputStream(InputStream in) { this.in = in; }

    // A slow chunk header or endless trailers could otherwise outlive the whole drain budget
    // inside one read(), even with a socket timeout between consecutive bytes.
    void limitFraming(long deadline) {
      in = new FilterInputStream(in) {
        @Override public int read() throws IOException {
          if (System.nanoTime() - deadline >= 0) throw new SocketTimeoutException();
          return super.read();
        }
      };
    }

    private boolean nextChunk() throws IOException {
      if (eof) return false;
      if (needCrlf) {
        readLine(in);
        needCrlf = false;
      }
      String line = readLine(in);
      if (line == null) throw new EOFException("truncated chunked body");
      int size;
      try { size = Integer.parseInt(line.split(";", 2)[0].trim(), 16); }
      catch (NumberFormatException e) { throw new IOException("invalid chunk size: " + line, e); }
      if (size < 0) throw new IOException("negative chunk size: " + size);
      if (size == 0) {
        for (;;) {
          String trailer = readLine(in);
          if (trailer == null || trailer.isEmpty()) break;
        }
        eof = true;
        return false;
      }
      remaining = size;
      needCrlf = true;
      return true;
    }

    @Override public int read() throws IOException {
      byte[] one = new byte[1];
      return read(one, 0, 1) < 0 ? -1 : (one[0] & 0xff);
    }

    @Override public int read(byte[] b, int off, int len) throws IOException {
      Objects.checkFromIndexSize(off, len, b.length);
      if (len == 0) return 0;
      if (remaining == 0 && !nextChunk()) return -1;
      int n = in.read(b, off, Math.min(len, remaining));
      if (n < 0) throw new EOFException("truncated chunk data");
      remaining -= n;
      return n;
    }
  }

  /** Fixed Content-Length streaming reader. */
  private static final class LimitedInputStream extends InputStream {
    private final InputStream in;
    private long remaining;

    LimitedInputStream(InputStream in, long length) {
      this.in = in;
      this.remaining = length;
    }

    @Override public int read() throws IOException {
      if (remaining <= 0) return -1;
      int b = in.read();
      if (b < 0) throw new EOFException("truncated HTTP body");
      remaining--;
      return b;
    }

    @Override public int read(byte[] b, int off, int len) throws IOException {
      Objects.checkFromIndexSize(off, len, b.length);
      if (len == 0) return 0;
      if (remaining <= 0) return -1;
      int n = in.read(b, off, (int) Math.min(len, remaining));
      if (n < 0) throw new EOFException("truncated HTTP body");
      remaining -= n;
      return n;
    }

    @Override public int available() throws IOException { return remaining <= 0 ? 0 : (int) Math.min(remaining, in.available()); }
  }

  /** Tees a live HTTP response stream into GuestNetwork without blocking SSE or large responses. */
  private static final class TeeStream extends InputStream {
    private final InputStream delegate;
    private final Closeable wire;
    private final ByteArrayOutputStream captured = new ByteArrayOutputStream();
    private final Vm vm;
    private final long wallStart, t0, addedMs;
    private final int ruleId, status;
    private final boolean forwarded, gzip;
    private final String method, url, reason;
    private final List<Header> reqHeaders, respHeaders;
    private final byte[] reqBody;
    private final Certificate[] certs;
    private final Exchange owner;
    private final ReentrantLock io = new ReentrantLock(); // held during a read
    private volatile boolean cut; // disconnected before the end
    private volatile String error; // of the last read
    private volatile boolean ended;
    private long received;
    private boolean drained; // bytes the app has not read were taken for the entry
    private boolean finished;
    private boolean truncated;

    TeeStream(InputStream delegate, Closeable wire, Vm vm, long wallStart, long t0, int ruleId, long addedMs,
              boolean forwarded, String method, String url, List<Header> reqHeaders, byte[] reqBody,
              int status, String reason, List<Header> respHeaders, boolean gzip, Certificate[] certs, Exchange owner) {
      this.delegate = delegate;
      this.wire = wire;
      this.vm = vm;
      this.wallStart = wallStart;
      this.t0 = t0;
      this.ruleId = ruleId;
      this.addedMs = addedMs;
      this.forwarded = forwarded;
      this.method = method;
      this.url = url;
      this.reqHeaders = reqHeaders;
      this.reqBody = reqBody;
      this.status = status;
      this.reason = reason;
      this.respHeaders = respHeaders;
      this.gzip = gzip;
      this.certs = certs;
      this.owner = owner;
    }

    @Override public int read() throws IOException {
      byte[] one = new byte[1];
      return read(one, 0, 1) < 0 ? -1 : one[0] & 0xff;
    }

    @Override public int read(byte[] b, int off, int len) throws IOException {
      io.lock();
      try {
        if (drained) throw new SocketException("Socket closed");
        return take(b, off, len);
      } catch (IOException e) {
        error = owner.closed ? CLOSED_BY_APP : e.toString();
        if (!(e instanceof SocketTimeoutException)) finish(); // after that one the app can read on
        throw e;
      } finally { io.unlock(); }
    }

    private int take(byte[] b, int off, int len) throws IOException {
      int n = delegate.read(b, off, len);
      error = null;
      if (n > 0) {
        received += n;
        int room = MAX_TEE_BYTES - captured.size();
        if (room > 0) captured.write(b, off, Math.min(n, room));
      } else if (n < 0) {
        ended = true;
        finish();
      }
      return n;
    }

    @Override public int available() throws IOException { return delegate.available(); }

    @Override public void close() throws IOException {
      finish();
    }

    // A redirect must still work when its optional body stalls, ends early or never ends.
    void follow() {
      truncated = vm.net.observing() && !drain(250);
      finish();
    }

    /** The app disconnects. One that has all it wants need not read to the end, so the rest is no failure if it is here. */
    void disconnected() {
      if (!io.tryLock()) { // another thread reads
        cut = true;
        return;
      }
      try {
        if (ended || !vm.net.observing()) return;
        int read = captured.size();
        cut = !drain(100);
        drained = cut || captured.size() > read;
      } finally { io.unlock(); }
    }

    /** Takes the rest of the body, waiting MS for it. False when that was not all. */
    private boolean drain(int ms) {
      byte[] buffer = new byte[8192];
      io.lock();
      try {
        if (!(wire instanceof Socket socket)) {
          // HttpURLConnection exposes no socket deadline. Keep only its already available bytes.
          while (captured.size() < MAX_TEE_BYTES && delegate.available() > 0) {
            if (take(buffer, 0, Math.min(Math.min(buffer.length, delegate.available()), MAX_TEE_BYTES - captured.size())) <= 0) break;
          }
        } else {
          long deadline = System.nanoTime() + ms * 1_000_000L;
          int limit = socket.getSoTimeout(); // 0 is none
          socket.setSoTimeout(limit == 0 ? ms : Math.min(ms, limit));
          if (delegate instanceof ChunkedInputStream chunks) chunks.limitFraming(deadline);
          while (System.nanoTime() - deadline < 0) {
            int room = MAX_TEE_BYTES - captured.size();
            int n = take(buffer, 0, Math.min(buffer.length, room + 1));
            if (n < 0 || n > room) break;
          }
        }
      } catch (IOException ignored) {
      } finally { io.unlock(); }
      return ended || !(wire instanceof Socket) && Long.toString(received).equals(headerValue(respHeaders, "Content-Length"));
    }

    synchronized void finish() {
      if (finished) return;
      finished = true;
      // Or another thread closes the stream during a read. What an app leaves unread and closes itself is no failure.
      if (error == null && !ended && (cut || io.isLocked() && !io.isHeldByCurrentThread())) error = CLOSED_BY_APP;
      try { wire.close(); } catch (IOException ignored) {}
      byte[] raw = captured.toByteArray();
      byte[] decoded = raw;
      boolean decodedGzip = false;
      if (gzip && raw.length > 0) {
        try (GZIPInputStream gis = new GZIPInputStream(new ByteArrayInputStream(raw))) {
          decoded = readAllCapped(gis, MAX_TEE_BYTES);
          decodedGzip = true;
        } catch (IOException ignored) {}
      }
      HarFile.Entry e = makeEntry(wallStart, (System.nanoTime() - t0) / 1_000_000L, method, url,
          reqHeaders, reqBody, status, reason, respHeaders, decoded, decodedGzip);
      // A followed redirect is replayable from its headers. Never serve a partial entity.
      if (truncated) {
        e.redirectBodyTruncated = true;
        e.respBody = new byte[0];
      }
      e.error = error;
      vm.net.record(e, certs, ruleId, addedMs, forwarded, null, status < 500 && !CLOSED_BY_APP.equals(error));
    }
  }

  // ---- HttpURLConnection / HttpsURLConnection backed by streaming openLive or dispatchLive ----

  private static final class Exchange {
    final Vm vm;
    final URL url;
    final GuestRequest request;
    final boolean delegated;
    final ByteArrayOutputStream out = new ByteArrayOutputStream();
    boolean output; // the app asked for OUT
    Upload upload;
    OutputStream stream;
    private volatile Socket active;
    private Transport pending; // connected, awaiting the first response
    private boolean sent; // this hop's request
    private Opened begun; // its answer
    private volatile HttpURLConnection authenticating;
    private final ResponseCache cache;
    int status = -1;
    String reason = "";
    List<Header> respHeaders = List.of();
    InputStream in;
    volatile TeeStream tee;
    Certificate[] certs;
    SSLSession session;
    String cipherSuite;
    private volatile IOException failure; // no request is sent again, as on a phone
    volatile boolean closed;

    Exchange(Vm vm, URL url, GuestRequest request) {
      this.vm = vm;
      this.url = url;
      delegated = request != null;
      this.request = delegated ? request : new GuestRequest(vm, url);
      cache = GuestHttpCallbacks.cache(vm);
    }

    /** An answer stays the app's after disconnect() too, as on a phone: HttpURLConnectionImpl only cancels the engine, which has it. */
    boolean answered() { return status >= 0 && failure == null; }

    void check() throws IOException {
      if (closed) throw new IOException("disconnected");
      if (failure != null) throw failure;
      if (!Connectivity.online(vm)) throw new UnknownHostException("Unable to resolve host \"" + url.getHost() + "\"");
    }

    void track(Socket socket) throws IOException {
      active = socket;
      check();
    }

    synchronized void connect(HttpURLConnection c, SSLSocketFactory sf, HostnameVerifier hv) throws IOException {
      check();
      request.capture(c);
      // A GET can still become a POST. Leave the socket unopened if a rule or cache may answer.
      String method = c.getRequestMethod(), target = url.toExternalForm();
      if (vm.replay != null || vm.net.inspector.answers(method, target)
          || (c.getDoOutput() && method.equals("GET") && vm.net.inspector.answers("POST", target))
          || (c.getUseCaches() && cache != null)
          || (vm.net.routeForHost(url.getHost()) == null && GuestHttpCallbacks.authenticator(vm) != null)) return;
      try {
        pending = dial(vm, url, sf, hv, c.getConnectTimeout(), c.getReadTimeout(), this);
        certs = pending.certs;
        cipherSuite = pending.cipherSuite;
      } catch (IOException e) {
        throw failure = e;
      }
    }

    private void discardPending() {
      if (pending == null) return;
      try { pending.wire.close(); } catch (IOException ignored) {}
      pending = null;
    }

    synchronized OutputStream output(HttpURLConnection c, long length, int chunk) throws IOException {
      output = true;
      if (!delegated || pending == null || (length < 0 && chunk < 0)) return out;
      if (stream != null) return stream;
      try {
        List<Header> headers = request.streaming(c, length, chunk >= 0);
        OutputStream wire = pending.wire.getOutputStream();
        writeHead(vm, request.url, request.method, headers, wire, length, chunk >= 0);
        int size = Math.min(chunk, 65536);
        // Small writes are no packets of their own. A fixed length is checked before the buffer, at the write that is too long.
        upload = new Upload(chunk >= 0 ? wire : new BufferedOutputStream(wire, 8192), headers, length, size);
        stream = chunk >= 0 ? new BufferedOutputStream(upload, size) : upload;
        return stream;
      } catch (IOException e) {
        discardPending();
        throw failure = e;
      }
    }

    synchronized void answer(HttpURLConnection c, SSLSocketFactory sf, HostnameVerifier hv) throws IOException {
      if (answered()) return;
      check();
      try {
        c.connect();
        byte[] body = output && upload == null ? out.toByteArray() : null;
        List<Header> headers = upload == null ? request.first(c, body) : upload.headers;
        while (true) {
          check();
          sent = upload != null; // its head, by output()
          begun = null;
          vm.net.refused.remove();
          long start = System.currentTimeMillis();
          try {
            if (sent) stream.close();
            exchange(c, sf, hv, headers, body);
          } catch (IOException e) {
            // One that could not connect has an entry of its own.
            if ((closed || sent) && tee == null && !failedByRule) {
              HarFile.Entry failed = makeEntry(start, System.currentTimeMillis() - start, request.method,
                  request.url.toExternalForm(), headers, body, begun == null ? 0 : begun.status, begun == null ? "" : begun.reason,
                  begun == null ? List.of() : begun.headers, new byte[0], false);
              failed.error = closed ? CLOSED_BY_APP : e.toString();
              vm.net.record(failed, certs, 0, 0, false, null, !closed && !vm.net.refused.get());
            }
            throw e;
          }
          check();
          headers = request.next(c, status, respHeaders);
          if (headers == null) break;
          if (tee != null) tee.follow();
          finish();
          tee = null;
          in = null;
          certs = null;
          cipherSuite = null;
          session = null;
          authenticating = null;
          status = -1;
          body = null;
          discardPending(); // a rule answered, so nothing was asked on it
          upload = null;
        }
      } catch (IOException e) {
        finish();
        throw failure = e;
      } finally {
        discardPending();
      }
      if (!delegated) request.tooMany(); // otherwise JdkHttp throws it once, after saving the last response
    }

    private boolean failedByRule;

    private void exchange(HttpURLConnection c, SSLSocketFactory sf, HostnameVerifier hv,
                          List<Header> reqHeaders, byte[] reqBody) throws IOException {
      String method = request.method, urlStr = request.url.toExternalForm();
      GuestInspector.Rule rule = vm.net.inspector.find(method, urlStr);
      // Buffer only when an inspector rule answers or patches the body; stream everything else live.
      if (rule != null && (rule.answers() || rule.patching)) {
        certs = null;
        cipherSuite = null;
        Reply reply;
        try {
          reply = dispatchLive(vm, method, urlStr, reqHeaders, reqBody, sf, hv, c.getConnectTimeout(), c.getReadTimeout(), this);
        } catch (RuleFailure e) {
          failedByRule = true; // it keeps the request's row
          throw e.end(c.getReadTimeout(), () -> closed);
        }
        status = reply.status();
        reason = reply.reason();
        respHeaders = reply.headers();
        in = new ByteArrayInputStream(reply.body());
        return;
      }
      if (rule != null) rule.hits.incrementAndGet(); // dispatchLive counts its own
      long wallStart = System.currentTimeMillis();
      long addedMs = 0;
      if (rule != null && rule.latencyMs > 0) {
        try { Thread.sleep(rule.latencyMs); } catch (InterruptedException e) { Thread.currentThread().interrupt(); throw new InterruptedIOException(); }
        addedMs = rule.latencyMs;
      }
      // Inspector answers and body edits take precedence. A cache hit makes no wire request.
      URI uri = null;
      if (cache != null && c.getUseCaches()) {
        try { uri = request.url.toURI(); } catch (URISyntaxException ignored) {}
      }
      if (uri != null) {
        GuestHttpCallbacks.Hit hit = GuestHttpCallbacks.lookup(cache, uri, method, reqHeaders);
        if (hit != null) {
          status = hit.status();
          reason = hit.reason();
          respHeaders = hit.headers();
          certs = null;
          cipherSuite = null;
          in = hit.body();
          if (hit.secure() != null) {
            cipherSuite = hit.secure().getCipherSuite();
            try { certs = hit.secure().getServerCertificateChain().toArray(Certificate[]::new); }
            catch (SSLPeerUnverifiedException ignored) {}
          }
          return;
        }
      }
      Authenticator auth = GuestHttpCallbacks.authenticator(vm);
      if (auth != null && pending == null && vm.net.routeForHost(request.url.getHost()) == null) {
        authenticated(c, sf, hv, reqHeaders, reqBody, auth, wallStart, rule, addedMs);
      } else {
        direct(c, sf, hv, reqHeaders, reqBody, wallStart, rule, addedMs);
      }
      if (uri != null && (status == 200 || status == 203 || status == 206 || status == 300 || status == 301 || status == 410))
        in = GuestHttpCallbacks.store(cache, uri, c, in);
    }

    /** Let the JDK handle challenges on this hop only. Redirects still pass through the inspector. */
    private void authenticated(HttpURLConnection c, SSLSocketFactory sf, HostnameVerifier hv,
                               List<Header> headers, byte[] body, Authenticator auth, long start,
                               GuestInspector.Rule rule, long addedMs) throws IOException {
      long t0 = System.nanoTime();
      String target = request.url.toExternalForm();
      HttpURLConnection hop = (HttpURLConnection) new URL(target).openConnection(Proxy.NO_PROXY);
      authenticating = hop;
      boolean handedOff = false;
      try {
        check();
        if (!Connectivity.track(vm, hop)) throw new UnknownHostException(request.url.getHost());
        hop.setAuthenticator(auth);
        hop.setUseCaches(c.getUseCaches() && ResponseCache.getDefault() == null);
        hop.setInstanceFollowRedirects(false);
        hop.setRequestMethod(request.method);
        hop.setConnectTimeout(timeout(c.getConnectTimeout(), this));
        hop.setReadTimeout(timeout(c.getReadTimeout(), this));
        if (hop instanceof HttpsURLConnection ssl) {
          ssl.setSSLSocketFactory(sf != null ? sf : vm.net.defaultSslSocketFactory());
          if (hv != null) ssl.setHostnameVerifier(hv);
        }
        if (headerValue(headers, "User-Agent") == null) hop.setRequestProperty("User-Agent", vm.system.property("http.agent"));
        for (Header h : headers) if (!GuestRequest.frames(h.name())) hop.addRequestProperty(h.name(), h.value());
        if (body != null) hop.setDoOutput(true);
        // Distinguish a timeout while connecting from one waiting for the response.
        try {
          hop.connect();
        } catch (SocketTimeoutException e) {
          connectFailed(e, start, t0);
          throw e;
        }
        // A zero-length answer can release the JDK's connection as soon as it reads the status.
        if (hop instanceof HttpsURLConnection ssl) {
          session = ssl.getSSLSession().orElse(null);
          certs = ssl.getServerCertificates();
          cipherSuite = ssl.getCipherSuite();
        }
        sent = true;
        if (body != null) {
          try (OutputStream out = hop.getOutputStream()) { out.write(body); }
        }
        status = hop.getResponseCode();
        reason = hop.getResponseMessage();
        List<Header> fields = new ArrayList<>();
        for (int i = 1; hop.getHeaderField(i) != null; i++) {
          String key = hop.getHeaderFieldKey(i);
          if (key != null) fields.add(new Header(key, hop.getHeaderField(i)));
        }
        respHeaders = List.copyOf(fields);
        if (status >= 500) vm.net.noteFailure(request.method + " " + target + ": " + status);
        InputStream stream = status >= 400 ? hop.getErrorStream() : hop.getInputStream();
        long length = headerValue(fields, "Transfer-Encoding") == null ? hop.getContentLengthLong() : -1;
        if (stream != null && length >= 0) stream = new LimitedInputStream(stream, length); // JDK 17 takes an early end for the end
        boolean gzip = "gzip".equalsIgnoreCase(headerValue(fields, "Content-Encoding"));
        tee = new TeeStream(stream == null ? InputStream.nullInputStream() : stream, hop::disconnect,
            vm, start, t0, rule == null ? 0 : rule.id, addedMs, false, request.method, target, headers, body,
            status, reason, respHeaders, gzip, certs, this);
        in = tee;
        if (stream == null || request.method.equals("HEAD") || status == 204 || status == 304) {
          tee.finish();
          in = InputStream.nullInputStream();
        }
        handedOff = true;
      } catch (ConnectException | UnknownHostException | NoRouteToHostException e) {
        connectFailed(e, start, t0);
        throw e;
      } finally {
        if (!handedOff) hop.disconnect();
      }
    }

    private void connectFailed(IOException e, long start, long t0) {
      URL targetUrl = request.url;
      if (!closed) vm.net.recordConnectFailure(targetUrl.getHost(),
          targetUrl.getPort() < 0 ? targetUrl.getDefaultPort() : targetUrl.getPort(), e,
          start, (System.nanoTime() - t0) / 1_000_000L);
    }

    private void direct(HttpURLConnection c, SSLSocketFactory sf, HostnameVerifier hv,
                        List<Header> reqHeaders, byte[] reqBody, long wallStart,
                        GuestInspector.Rule rule, long addedMs) throws IOException {
      String method = request.method, urlStr = request.url.toExternalForm();
      Opened opened = openLive(vm, method, urlStr, reqHeaders, reqBody, sf, hv,
          c.getConnectTimeout(), c.getReadTimeout(), this);
      status = opened.status;
      reason = opened.reason;
      respHeaders = opened.headers;
      certs = opened.certs;
      cipherSuite = opened.cipherSuite;
      if (opened.noBody) {
        try { opened.wire.close(); } catch (IOException ignored) {}
        HarFile.Entry e = makeEntry(wallStart, (System.nanoTime() - opened.t0) / 1_000_000L, method, urlStr,
            reqHeaders, reqBody, status, reason, respHeaders, new byte[0], false);
        vm.net.record(e, certs, rule != null ? rule.id : 0, addedMs, false, null);
        in = new ByteArrayInputStream(new byte[0]);
      } else {
        if (status >= 500) vm.net.noteFailure(method + " " + urlStr + ": " + status);
        InputStream bodyStream = opened.chunked ? new ChunkedInputStream(opened.bin)
            : opened.contentLength >= 0 ? new LimitedInputStream(opened.bin, opened.contentLength)
            : opened.bin;
        tee = new TeeStream(bodyStream, opened.wire, vm, wallStart, opened.t0,
            rule != null ? rule.id : 0, addedMs, false, method, urlStr, reqHeaders, reqBody,
            status, reason, respHeaders, opened.gzip, certs, this);
        in = tee;
      }
    }

    void close() {
      closed = true;
      TeeStream t = tee;
      if (t != null) t.disconnected();
      Socket socket = active;
      if (socket != null) try { socket.close(); } catch (IOException ignored) {}
      HttpURLConnection hop = authenticating;
      if (hop != null) hop.disconnect();
      finish();
    }

    private void finish() {
      InputStream stream = in;
      if (stream != null) try { stream.close(); } catch (IOException ignored) {}
      TeeStream t = tee;
      if (t != null) t.finish();
    }

    String header(HttpURLConnection c, SSLSocketFactory sf, HostnameVerifier hv, String name) {
      try {
        answer(c, sf, hv);
        if (name == null) return "HTTP/1.1 " + status + " " + reason;
        for (int i = respHeaders.size() - 1; i >= 0; i--) {
          Header h = respHeaders.get(i);
          if (name.equalsIgnoreCase(h.name())) return h.value();
        }
      } catch (IOException e) { return null; }
      return null;
    }

    String indexed(HttpURLConnection c, SSLSocketFactory sf, HostnameVerifier hv, int i, boolean key) {
      if (i == 0) return key ? null : header(c, sf, hv, null);
      try {
        answer(c, sf, hv);
        if (i < 1 || i > respHeaders.size()) return null;
        Header h = respHeaders.get(i - 1);
        return key ? h.name() : h.value();
      } catch (IOException e) { return null; }
    }

    Map<String, List<String>> headers(HttpURLConnection c, SSLSocketFactory sf, HostnameVerifier hv) {
      try {
        answer(c, sf, hv);
        return GuestRequest.multimap(respHeaders, "HTTP/1.1 " + status + " " + reason);
      } catch (IOException e) { return Collections.emptyMap(); }
    }
  }

  private static final class Plain extends HttpURLConnection implements Observed {
    private final Exchange x;
    Plain(Exchange x) { super(x.url); this.x = x; }
    // A null value is ignored, as on a phone.
    @Override public void setRequestProperty(String name, String value) { if (value != null) super.setRequestProperty(name, value); }
    @Override public void addRequestProperty(String name, String value) { if (value != null) super.addRequestProperty(name, value); }
    @Override public URL getURL() { return x.request.url; }
    @Override public String getRequestProperty(String key) {
      return connected ? x.request.property(key) : super.getRequestProperty(key);
    }
    @Override public void connect() throws IOException {
      if (x.answered()) return;
      x.check();
      if (!connected) { x.connect(this, null, null); connected = true; }
    }
    @Override public void disconnect() { x.close(); connected = false; }
    @Override public boolean usingProxy() { return false; }
    @Override public OutputStream getOutputStream() throws IOException {
      if (!getDoOutput() || x.status >= 0) throw new ProtocolException("request does not accept output");
      if (method.equals("GET")) method = "POST";
      connect();
      return x.output(this, fixedContentLengthLong, chunkLength);
    }
    @Override public int getResponseCode() throws IOException { x.answer(this, null, null); return x.status; }
    @Override public String getResponseMessage() throws IOException { x.answer(this, null, null); return x.reason; }
    @Override public InputStream getInputStream() throws IOException {
      if (getResponseCode() >= 400) throw new FileNotFoundException(getURL().toString());
      return x.in;
    }
    @Override public InputStream getErrorStream() { return x.status >= 400 ? x.in : null; }
    @Override public String getHeaderField(String name) { return x.header(this, null, null, name); }
    @Override public String getHeaderFieldKey(int i) { return x.indexed(this, null, null, i, true); }
    @Override public String getHeaderField(int i) { return x.indexed(this, null, null, i, false); }
    @Override public Map<String, List<String>> getHeaderFields() { return x.headers(this, null, null); }
  }

  private static final class Secure extends HttpsURLConnection implements Observed {
    private final Exchange x;
    private SSLSocketFactory customFactory;
    private HostnameVerifier customVerifier;
    Secure(Exchange x) { super(x.url); this.x = x; setSSLSocketFactory(x.vm.net.defaultHttpsFactory()); }
    // A null value is ignored, as on a phone.
    @Override public void setRequestProperty(String name, String value) { if (value != null) super.setRequestProperty(name, value); }
    @Override public void addRequestProperty(String name, String value) { if (value != null) super.addRequestProperty(name, value); }
    @Override public void setSSLSocketFactory(SSLSocketFactory sf) { super.setSSLSocketFactory(sf); customFactory = sf; }
    @Override public void setHostnameVerifier(HostnameVerifier v) { super.setHostnameVerifier(v); customVerifier = v; }
    @Override public URL getURL() { return x.request.url; }
    @Override public String getRequestProperty(String key) {
      return connected ? x.request.property(key) : super.getRequestProperty(key);
    }
    @Override public void connect() throws IOException {
      if (x.answered()) return;
      x.check();
      if (!connected) { x.connect(this, customFactory, customVerifier); connected = true; }
    }
    @Override public void disconnect() { x.close(); connected = false; }
    @Override public boolean usingProxy() { return false; }
    @Override public OutputStream getOutputStream() throws IOException {
      if (!getDoOutput() || x.status >= 0) throw new ProtocolException("request does not accept output");
      if (method.equals("GET")) method = "POST";
      connect();
      return x.output(this, fixedContentLengthLong, chunkLength);
    }
    @Override public int getResponseCode() throws IOException { x.answer(this, customFactory, customVerifier); return x.status; }
    @Override public String getResponseMessage() throws IOException { x.answer(this, customFactory, customVerifier); return x.reason; }
    @Override public InputStream getInputStream() throws IOException {
      if (getResponseCode() >= 400) throw new FileNotFoundException(getURL().toString());
      return x.in;
    }
    @Override public InputStream getErrorStream() { return x.status >= 400 ? x.in : null; }
    @Override public String getHeaderField(String name) { return x.header(this, customFactory, customVerifier, name); }
    @Override public String getHeaderFieldKey(int i) { return x.indexed(this, customFactory, customVerifier, i, true); }
    @Override public String getHeaderField(int i) { return x.indexed(this, customFactory, customVerifier, i, false); }
    @Override public Map<String, List<String>> getHeaderFields() { return x.headers(this, customFactory, customVerifier); }
    @Override public String getCipherSuite() { return x.cipherSuite; }
    @Override public Optional<SSLSession> getSSLSession() { return Optional.ofNullable(x.session); }
    @Override public Certificate[] getLocalCertificates() { return x.session == null ? null : x.session.getLocalCertificates(); }
    @Override public Certificate[] getServerCertificates() throws SSLPeerUnverifiedException {
      if (x.certs == null || x.certs.length == 0) throw new SSLPeerUnverifiedException("no server certificates");
      return x.certs.clone();
    }
  }
}
