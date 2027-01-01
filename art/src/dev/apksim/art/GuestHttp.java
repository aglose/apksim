package dev.apksim.art;

import dev.apksim.net.HarFile;
import dev.apksim.net.HarFile.Header;
import dev.apksim.net.HarFile.Reply;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.cert.Certificate;
import java.util.*;
import java.util.zip.GZIPInputStream;
import javax.net.ssl.*;

/**
 * In-process HTTP/1.1 & HTTPS URLConnection backed by GuestSocket, honoring --network-host,
 * --network-trust, recording, inspector rules (mock, latency, forward/rebase, JSON patch),
 * and offline gating. Headers, cookies and redirects are as in the JDK's own connection, which an app has
 * when nothing listens. Traffic shaping is the caller's: GuestNet's for a URL connection, GuestSocket's
 * for a socket and HarReplay's for a request it fetches.
 */
final class GuestHttp {
  private static final int DEFAULT_TIMEOUT = 30_000;
  private static final int MAX_REQUESTS = 20; // redirects included
  private static final int MAX_TEE_BYTES = 8 * 1024 * 1024;

  /** Marker for connections already recorded by GuestHttp / GuestNetwork. */
  interface Observed {}

  private GuestHttp() {}

  static HttpURLConnection open(Vm vm, URL url) {
    Exchange x = new Exchange(vm, url);
    return "https".equalsIgnoreCase(url.getProtocol()) ? new Secure(x) : new Plain(x);
  }

  /** Execute one live HTTP/1.1 exchange (used by GuestHttp, ReplayWire, and replay fetch:OUT). */
  record LiveResult(int status, String reason, List<Header> headers, byte[] rawBody, byte[] decodedBody,
                    boolean gzip, Certificate[] certs, String cipherSuite, long elapsedMs) {}

  static LiveResult executeLive(Vm vm, String method, String urlString, List<Header> reqHeaders, byte[] reqBody,
                                SSLSocketFactory customFactory, HostnameVerifier customVerifier,
                                int connectTimeout, int readTimeout, boolean followRedirects,
                                long maxBodyBytes, GuestRequest request) throws IOException {
    Opened opened = openLive(vm, method, urlString, reqHeaders, reqBody, customFactory, customVerifier,
        connectTimeout, readTimeout, followRedirects, request);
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

  private static Opened openLive(Vm vm, String method, String urlString, List<Header> reqHeaders, byte[] reqBody,
                                 SSLSocketFactory customFactory, HostnameVerifier customVerifier,
                                 int connectTimeout, int readTimeout, boolean followRedirects,
                                 GuestRequest request) throws IOException {
    String currentUrl = urlString;
    String currentMethod = method;
    byte[] currentBody = reqBody;
    List<Header> currentHeaders = reqHeaders == null ? List.of() : reqHeaders;
    long t0 = System.nanoTime();
    HostnameVerifier defaultVerifier = HttpsURLConnection.getDefaultHostnameVerifier();
    for (int hop = 0; hop < MAX_REQUESTS; hop++) {
      URL u = new URL(currentUrl);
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
        if (!Connectivity.track(vm, raw)) throw new UnknownHostException("Unable to resolve host \"" + host + "\"");
        int cTimeout = connectTimeout > 0 ? connectTimeout : DEFAULT_TIMEOUT;
        long c0 = System.nanoTime();
        try {
          raw.connect(new InetSocketAddress(connectHost, connectPort), cTimeout);
        } catch (IOException e) {
          vm.net.recordConnectFailure(host, port, e, System.currentTimeMillis(), (System.nanoTime() - c0) / 1_000_000L);
          throw e;
        }
        int rTimeout = readTimeout > 0 ? readTimeout : DEFAULT_TIMEOUT;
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
          cipherSuite = session.getCipherSuite();
          try { certs = session.getPeerCertificates(); } catch (SSLPeerUnverifiedException ignored) {}
          wire = ssl;
        }
        OutputStream out = wire.getOutputStream();
        String path = u.getFile();
        if (path == null || path.isEmpty()) path = "/";
        StringBuilder head = new StringBuilder(currentMethod).append(' ').append(path).append(" HTTP/1.1\r\nHost: ").append(host);
        if (port != u.getDefaultPort()) head.append(':').append(port);
        head.append("\r\nConnection: close\r\n");
        boolean hasUa = false, hasBody = currentBody != null && currentBody.length > 0;
        for (Header h : currentHeaders) {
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
        if (hasBody) {
          head.append("Content-Length: ").append(currentBody == null ? 0 : currentBody.length).append("\r\n");
        }
        out.write(head.append("\r\n").toString().getBytes(StandardCharsets.ISO_8859_1));
        if (currentBody != null && currentBody.length > 0) out.write(currentBody);
        out.flush();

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

        // Same-protocol redirects only (never HTTP <-> HTTPS), as Android's and the JDK's. The JDK hands a 308 to the app.
        if (followRedirects && (status >= 300 && status <= 303 || status == 307)) {
          String loc = headerValue(respHeaders, "Location");
          if (loc != null && !loc.isEmpty()) {
            URL next = new URL(u, loc);
            if (u.getProtocol().equalsIgnoreCase(next.getProtocol())) {
              wire.close();
              if (request != null) request.answer(respHeaders);
              if (status < 307 && "POST".equalsIgnoreCase(currentMethod)) {
                // The JDK starts the new request without the app's headers, which were about the body among others.
                currentMethod = "GET";
                currentBody = null;
                currentHeaders = List.of();
              }
              if (!u.getHost().equalsIgnoreCase(next.getHost())
                  || port != (next.getPort() > 0 ? next.getPort() : next.getDefaultPort())) {
                List<Header> safe = new ArrayList<>();
                for (Header h : currentHeaders) {
                  String k = h.name().toLowerCase(Locale.ROOT);
                  if (!k.equals("authorization") && !k.equals("cookie")) safe.add(h);
                }
                currentHeaders = safe;
                if (request != null) request.forget();
              }
              if (request != null) currentHeaders = request.next(next, currentHeaders);
              currentUrl = next.toExternalForm();
              continue;
            }
          }
        }

        String te = headerValue(respHeaders, "Transfer-Encoding");
        String cl = headerValue(respHeaders, "Content-Length");
        String ce = headerValue(respHeaders, "Content-Encoding");
        boolean noBody = "HEAD".equalsIgnoreCase(currentMethod) || status == 204 || status == 304;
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
        return new Opened(wire, bin, status, reason, List.copyOf(respHeaders), noBody, chunked, contentLength, gzip,
            certs, cipherSuite, t0);
      } finally {
        if (!handedOff) try { raw.close(); } catch (IOException ignored) {}
      }
    }
    throw new IOException("too many redirects");
  }

  /** Apply inspector rules and/or execute live, returning a Reply and recording in GuestNetwork. */
  static Reply dispatchLive(Vm vm, String method, String url, List<Header> reqHeaders, byte[] reqBody,
                            SSLSocketFactory customFactory, HostnameVerifier customVerifier,
                            int connectTimeout, int readTimeout, boolean followRedirects,
                            Certificate[][] outCerts) throws IOException {
    return dispatchLive(vm, method, url, reqHeaders, reqBody, customFactory, customVerifier,
        connectTimeout, readTimeout, followRedirects, outCerts, null, null);
  }

  static Reply dispatchLive(Vm vm, String method, String url, List<Header> reqHeaders, byte[] reqBody,
                            SSLSocketFactory customFactory, HostnameVerifier customVerifier,
                            int connectTimeout, int readTimeout, boolean followRedirects,
                            Certificate[][] outCerts, String[] outCipher, GuestRequest request) throws IOException {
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
    if (rule != null && rule.forward != null) return forward(vm, rule, method, url, reqHeaders, reqBody, wallStart, addedMs);
    LiveResult res = executeLive(vm, method, url, reqHeaders, reqBody, customFactory, customVerifier,
        connectTimeout, readTimeout, followRedirects, -1L, request);
    if (outCerts != null && outCerts.length > 0) outCerts[0] = res.certs;
    if (outCipher != null && outCipher.length > 0) outCipher[0] = res.cipherSuite;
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
    private final InputStream in;
    private int remaining;
    private boolean eof;
    private boolean needCrlf;

    ChunkedInputStream(InputStream in) { this.in = in; }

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
  }

  /** Tees a live HTTP response stream into GuestNetwork without blocking SSE or large responses. */
  private static final class TeeStream extends InputStream {
    private final InputStream delegate;
    private final Socket wire;
    private final ByteArrayOutputStream captured = new ByteArrayOutputStream();
    private final Vm vm;
    private final long wallStart, t0, addedMs;
    private final int ruleId, status;
    private final boolean forwarded, gzip;
    private final String method, url, reason;
    private final List<Header> reqHeaders, respHeaders;
    private final byte[] reqBody;
    private final Certificate[] certs;
    private boolean finished;

    TeeStream(InputStream delegate, Socket wire, Vm vm, long wallStart, long t0, int ruleId, long addedMs,
              boolean forwarded, String method, String url, List<Header> reqHeaders, byte[] reqBody,
              int status, String reason, List<Header> respHeaders, boolean gzip, Certificate[] certs) {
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
    }

    @Override public int read() throws IOException {
      int b = delegate.read();
      if (b >= 0) {
        if (captured.size() < MAX_TEE_BYTES) captured.write(b);
      } else {
        finish();
      }
      return b;
    }

    @Override public int read(byte[] b, int off, int len) throws IOException {
      int n = delegate.read(b, off, len);
      if (n > 0) {
        int room = MAX_TEE_BYTES - captured.size();
        if (room > 0) captured.write(b, off, Math.min(n, room));
      } else if (n < 0) {
        finish();
      }
      return n;
    }

    @Override public int available() throws IOException { return delegate.available(); }

    @Override public void close() throws IOException {
      finish();
    }

    synchronized void finish() {
      if (finished) return;
      finished = true;
      try { wire.close(); } catch (IOException ignored) {}
      byte[] raw = captured.toByteArray();
      byte[] decoded = raw;
      boolean decodedGzip = false;
      if (gzip && raw.length > 0) {
        try (GZIPInputStream gis = new GZIPInputStream(new ByteArrayInputStream(raw))) {
          decoded = gis.readAllBytes();
          decodedGzip = true;
        } catch (IOException ignored) {}
      }
      HarFile.Entry e = makeEntry(wallStart, (System.nanoTime() - t0) / 1_000_000L, method, url,
          reqHeaders, reqBody, status, reason, respHeaders, decoded, decodedGzip);
      vm.net.record(e, certs, ruleId, addedMs, forwarded, null, status < 500);
    }
  }

  // ---- HttpURLConnection / HttpsURLConnection backed by streaming openLive or dispatchLive ----

  private static final class Exchange {
    final Vm vm;
    final URL url;
    final GuestRequest request = new GuestRequest();
    final ByteArrayOutputStream out = new ByteArrayOutputStream();
    boolean output; // the app asked for OUT
    List<Header> reqHeaders = List.of();
    int status = -1;
    String reason = "";
    List<Header> respHeaders = List.of();
    InputStream in;
    TeeStream tee;
    Certificate[] certs;
    String cipherSuite;
    volatile boolean closed;

    Exchange(Vm vm, URL url) { this.vm = vm; this.url = url; }

    void check() throws IOException {
      if (closed) throw new IOException("disconnected");
      if (!Connectivity.online(vm)) throw new UnknownHostException("Unable to resolve host \"" + url.getHost() + "\"");
    }

    void captureHeaders(HttpURLConnection c) {
      List<Header> captured = new ArrayList<>();
      c.getRequestProperties().forEach((k, vs) -> {
        if (k != null && vs != null) for (String v : vs) captured.add(new Header(k, v));
      });
      reqHeaders = List.copyOf(captured);
    }

    synchronized void answer(HttpURLConnection c, SSLSocketFactory sf, HostnameVerifier hv) throws IOException {
      check();
      if (status >= 0) return;
      c.connect();
      String method = c.getRequestMethod();
      String urlStr = url.toExternalForm();
      byte[] reqBody = output ? out.toByteArray() : null;
      boolean follow = c.getInstanceFollowRedirects() && HttpURLConnection.getFollowRedirects();
      GuestInspector.Rule rule = vm.net.inspector.match(method, urlStr);
      reqHeaders = request.first(c, reqHeaders, reqBody);
      // Buffer only when an inspector rule answers or patches the body; stream everything else live.
      if (rule != null && (rule.answers() || rule.patching)) {
        Certificate[][] certHolder = new Certificate[1][];
        String[] cipherHolder = new String[1];
        Reply reply = dispatchLive(vm, method, urlStr, reqHeaders, reqBody, sf, hv,
            c.getConnectTimeout(), c.getReadTimeout(), follow, certHolder, cipherHolder, request);
        status = reply.status();
        reason = reply.reason();
        respHeaders = reply.headers();
        certs = certHolder[0];
        cipherSuite = cipherHolder[0];
        in = new ByteArrayInputStream(reply.body());
        request.answer(respHeaders);
        return;
      }
      long wallStart = System.currentTimeMillis();
      long addedMs = 0;
      if (rule != null && rule.latencyMs > 0) {
        try { Thread.sleep(rule.latencyMs); } catch (InterruptedException e) { Thread.currentThread().interrupt(); throw new InterruptedIOException(); }
        addedMs = rule.latencyMs;
      }
      Opened opened = openLive(vm, method, urlStr, reqHeaders, reqBody, sf, hv,
          c.getConnectTimeout(), c.getReadTimeout(), follow, request);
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
            status, reason, respHeaders, opened.gzip, certs);
        in = tee;
      }
      request.answer(respHeaders);
    }

    void close() {
      closed = true;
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
        Map<String, List<String>> all = new LinkedHashMap<>();
        all.put(null, List.of("HTTP/1.1 " + status + " " + reason));
        for (Header h : respHeaders) all.computeIfAbsent(h.name(), k -> new ArrayList<>()).add(h.value());
        all.replaceAll((k, v) -> List.copyOf(v));
        return Collections.unmodifiableMap(all);
      } catch (IOException e) { return Map.of(); }
    }
  }

  private static final class Plain extends HttpURLConnection implements Observed {
    private final Exchange x;
    Plain(Exchange x) { super(x.url); this.x = x; }
    @Override public void connect() throws IOException {
      x.check();
      if (!connected) { x.captureHeaders(this); connected = true; }
    }
    @Override public void disconnect() { x.close(); connected = false; }
    @Override public boolean usingProxy() { return false; }
    @Override public OutputStream getOutputStream() throws IOException {
      if (!getDoOutput() || x.status >= 0) throw new ProtocolException("request does not accept output");
      if (method.equals("GET")) method = "POST";
      connect();
      x.output = true;
      return x.out;
    }
    @Override public int getResponseCode() throws IOException { x.answer(this, null, null); return x.status; }
    @Override public String getResponseMessage() throws IOException { x.answer(this, null, null); return x.reason; }
    @Override public InputStream getInputStream() throws IOException {
      if (getResponseCode() >= 400) throw new FileNotFoundException(url.toString());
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
    Secure(Exchange x) { super(x.url); this.x = x; }
    @Override public void setSSLSocketFactory(SSLSocketFactory sf) { super.setSSLSocketFactory(sf); customFactory = sf; }
    @Override public void setHostnameVerifier(HostnameVerifier v) { super.setHostnameVerifier(v); customVerifier = v; }
    @Override public void connect() throws IOException {
      x.check();
      if (!connected) { x.captureHeaders(this); connected = true; }
    }
    @Override public void disconnect() { x.close(); connected = false; }
    @Override public boolean usingProxy() { return false; }
    @Override public OutputStream getOutputStream() throws IOException {
      if (!getDoOutput() || x.status >= 0) throw new ProtocolException("request does not accept output");
      if (method.equals("GET")) method = "POST";
      connect();
      x.output = true;
      return x.out;
    }
    @Override public int getResponseCode() throws IOException { x.answer(this, customFactory, customVerifier); return x.status; }
    @Override public String getResponseMessage() throws IOException { x.answer(this, customFactory, customVerifier); return x.reason; }
    @Override public InputStream getInputStream() throws IOException {
      if (getResponseCode() >= 400) throw new FileNotFoundException(url.toString());
      return x.in;
    }
    @Override public InputStream getErrorStream() { return x.status >= 400 ? x.in : null; }
    @Override public String getHeaderField(String name) { return x.header(this, customFactory, customVerifier, name); }
    @Override public String getHeaderFieldKey(int i) { return x.indexed(this, customFactory, customVerifier, i, true); }
    @Override public String getHeaderField(int i) { return x.indexed(this, customFactory, customVerifier, i, false); }
    @Override public Map<String, List<String>> getHeaderFields() { return x.headers(this, customFactory, customVerifier); }
    @Override public String getCipherSuite() { return x.cipherSuite; }
    @Override public Certificate[] getLocalCertificates() { return null; }
    @Override public Certificate[] getServerCertificates() throws SSLPeerUnverifiedException {
      if (x.certs == null || x.certs.length == 0) throw new SSLPeerUnverifiedException("no server certificates");
      return x.certs.clone();
    }
  }
}
