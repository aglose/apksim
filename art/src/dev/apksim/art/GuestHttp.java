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
 * traffic shaping, and offline gating.
 */
final class GuestHttp {
  private static final int DEFAULT_TIMEOUT = 30_000;
  private static final int MAX_REDIRECTS = 5;

  private GuestHttp() {}

  static HttpURLConnection open(Vm vm, URL url) {
    Exchange x = new Exchange(vm, url);
    return "https".equalsIgnoreCase(url.getProtocol()) ? new Secure(x) : new Plain(x);
  }

  /** Execute one live HTTP/1.1 exchange (used by GuestHttp, RuleWire, and replay fetch:OUT). */
  record LiveResult(int status, String reason, List<Header> headers, byte[] rawBody, byte[] decodedBody,
                    boolean gzip, Certificate[] certs, long elapsedMs) {}

  static LiveResult executeLive(Vm vm, String method, String urlString, List<Header> reqHeaders, byte[] reqBody,
                                SSLSocketFactory customFactory, HostnameVerifier customVerifier,
                                int connectTimeout, int readTimeout, boolean followRedirects) throws IOException {
    String currentUrl = urlString;
    String currentMethod = method;
    byte[] currentBody = reqBody;
    List<Header> currentHeaders = reqHeaders == null ? List.of() : reqHeaders;
    long t0 = System.nanoTime();
    for (int hop = 0; hop <= MAX_REDIRECTS; hop++) {
      URL u = new URL(currentUrl);
      boolean secure = "https".equalsIgnoreCase(u.getProtocol());
      if (!secure && !"http".equalsIgnoreCase(u.getProtocol())) throw new IOException("unsupported protocol: " + u.getProtocol());
      String host = u.getHost();
      int port = u.getPort() > 0 ? u.getPort() : u.getDefaultPort();
      GuestNetwork.Route mapped = vm.net.routeForHost(host);
      String connectHost = mapped != null ? mapped.host() : host;
      int connectPort = mapped != null && mapped.port() > 0 ? mapped.port() : port;

      Socket raw = new Socket(Proxy.NO_PROXY);
      boolean ok = false;
      try {
        if (!Connectivity.track(vm, raw)) throw new UnknownHostException("Unable to resolve host \"" + host + "\"");
        Traffic traffic = Connectivity.profile(vm) == dev.apksim.net.TrafficProfile.ONLINE ? null : new Traffic(vm);
        int cTimeout = connectTimeout > 0 ? connectTimeout : DEFAULT_TIMEOUT;
        int left = traffic == null ? cTimeout : traffic.connect(cTimeout);
        long c0 = System.nanoTime();
        try {
          raw.connect(new InetSocketAddress(connectHost, connectPort), left);
        } catch (IOException e) {
          vm.net.recordConnectFailure(host, port, e, System.currentTimeMillis(), (System.nanoTime() - c0) / 1_000_000L);
          throw e;
        }
        int rTimeout = readTimeout > 0 ? readTimeout : DEFAULT_TIMEOUT;
        raw.setSoTimeout(rTimeout);
        Socket wire = raw;
        Certificate[] certs = null;
        if (secure) {
          SSLSocketFactory factory = customFactory != null ? customFactory : vm.net.defaultSslSocketFactory();
          SSLSocket ssl = (SSLSocket) factory.createSocket(raw, host, port, true);
          SSLParameters params = ssl.getSSLParameters();
          if (customVerifier == null) params.setEndpointIdentificationAlgorithm("HTTPS");
          ssl.setSSLParameters(params);
          ssl.startHandshake();
          if (customVerifier != null && !customVerifier.verify(host, ssl.getSession())) {
            throw new SSLPeerUnverifiedException("Hostname " + host + " not verified");
          }
          try { certs = ssl.getSession().getPeerCertificates(); } catch (SSLPeerUnverifiedException ignored) {}
          wire = ssl;
        }
        OutputStream out = wire.getOutputStream();
        if (traffic != null) out = traffic.output(out);
        String path = u.getFile();
        if (path == null || path.isEmpty()) path = "/";
        StringBuilder head = new StringBuilder(currentMethod).append(' ').append(path).append(" HTTP/1.1\r\nHost: ").append(host);
        if (port != u.getDefaultPort()) head.append(':').append(port);
        head.append("\r\nConnection: close\r\n");
        boolean hasUa = false, hasCl = false;
        for (Header h : currentHeaders) {
          String k = h.name().toLowerCase(Locale.ROOT);
          if (k.equals("host") || k.equals("connection") || k.equals("transfer-encoding")) continue;
          if (k.equals("user-agent")) hasUa = true;
          if (k.equals("content-length")) hasCl = true;
          head.append(h.name()).append(": ").append(h.value()).append("\r\n");
        }
        if (!hasUa) {
          String ua = vm.system.property("http.agent");
          if (ua != null && !ua.isEmpty()) head.append("User-Agent: ").append(ua).append("\r\n");
        }
        if (!hasCl && (currentBody != null && currentBody.length > 0 || "POST".equalsIgnoreCase(currentMethod) || "PUT".equalsIgnoreCase(currentMethod))) {
          head.append("Content-Length: ").append(currentBody == null ? 0 : currentBody.length).append("\r\n");
        }
        out.write(head.append("\r\n").toString().getBytes(StandardCharsets.ISO_8859_1));
        if (currentBody != null && currentBody.length > 0) out.write(currentBody);
        out.flush();

        InputStream in = wire.getInputStream();
        if (traffic != null) in = traffic.input(in, rTimeout);
        BufferedInputStream bin = new BufferedInputStream(in);
        int status;
        String reason;
        List<Header> respHeaders = new ArrayList<>();
        do {
          String statusLine = readLine(bin);
          if (statusLine == null || !statusLine.startsWith("HTTP/1.")) throw new IOException("invalid HTTP status: " + statusLine);
          String[] parts = statusLine.split(" ", 3);
          status = Integer.parseInt(parts[1]);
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
        boolean noBody = "HEAD".equalsIgnoreCase(currentMethod) || status == 204 || status == 304;
        byte[] rawBody;
        if (noBody) rawBody = new byte[0];
        else if (te != null && te.toLowerCase(Locale.ROOT).contains("chunked")) rawBody = readChunked(bin);
        else if (cl != null && cl.matches("[0-9]{1,18}")) rawBody = readExact(bin, Integer.parseInt(cl));
        else rawBody = bin.readAllBytes();

        wire.close();
        ok = true;

        if (followRedirects && (status == 301 || status == 302 || status == 303 || status == 307 || status == 308)) {
          String loc = headerValue(respHeaders, "Location");
          if (loc != null && !loc.isEmpty()) {
            URL next = new URL(u, loc);
            if (status == 303 || ((status == 301 || status == 302) && "POST".equalsIgnoreCase(currentMethod))) {
              currentMethod = "GET";
              currentBody = new byte[0];
            }
            if (!u.getHost().equalsIgnoreCase(next.getHost()) || port != (next.getPort() > 0 ? next.getPort() : next.getDefaultPort())
                || !u.getProtocol().equalsIgnoreCase(next.getProtocol())) {
              List<Header> safe = new ArrayList<>();
              for (Header h : currentHeaders) {
                String k = h.name().toLowerCase(Locale.ROOT);
                if (!k.equals("authorization") && !k.equals("cookie")) safe.add(h);
              }
              currentHeaders = safe;
            }
            currentUrl = next.toExternalForm();
            continue;
          }
        }

        boolean gzip = ce != null && ce.strip().matches("(?i)(x-)?gzip");
        byte[] decoded = rawBody;
        boolean decodedGzip = false;
        if (gzip && rawBody.length > 0) {
          try (GZIPInputStream gis = new GZIPInputStream(new ByteArrayInputStream(rawBody))) {
            decoded = gis.readAllBytes();
            decodedGzip = true;
          } catch (IOException ignored) {}
        }
        return new LiveResult(status, reason, List.copyOf(respHeaders), rawBody, decoded, decodedGzip, certs,
            (System.nanoTime() - t0) / 1_000_000L);
      } finally {
        if (!ok) try { raw.close(); } catch (IOException ignored) {}
      }
    }
    throw new IOException("too many redirects");
  }

  /** Apply inspector rules and/or execute live, returning a Reply and recording in GuestNetwork. */
  static Reply dispatchLive(Vm vm, String method, String url, List<Header> reqHeaders, byte[] reqBody,
                            SSLSocketFactory customFactory, HostnameVerifier customVerifier,
                            int connectTimeout, int readTimeout, boolean followRedirects,
                            Certificate[][] outCerts) throws IOException {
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
    String targetUrl = url;
    boolean forwarded = false;
    if (rule != null && rule.forward != null) {
      forwarded = true;
      targetUrl = rule.rebase ? GuestInspector.rebaseUrl(rule.forward, url) : rule.forward;
      if (targetUrl == null) {
        byte[] msg = "invalid rebase path".getBytes(StandardCharsets.UTF_8);
        List<Header> hs = List.of(new Header("Content-Type", "text/plain"), new Header("Content-Length", String.valueOf(msg.length)));
        HarFile.Entry e = makeEntry(wallStart, 0, method, url, reqHeaders, reqBody, 502, "Bad Gateway", hs, msg, false);
        vm.net.record(e, null, rule.id, addedMs, true, null);
        return new Reply(502, "Bad Gateway", hs, msg);
      }
    }
    LiveResult res = executeLive(vm, method, targetUrl, reqHeaders, reqBody, customFactory, customVerifier,
        connectTimeout, readTimeout, followRedirects);
    if (outCerts != null && outCerts.length > 0) outCerts[0] = res.certs;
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
    vm.net.record(e, res.certs, rule != null ? rule.id : 0, addedMs, forwarded, patchOutcome);
    return new Reply(res.status, res.reason, List.copyOf(outHeaders), wireBody);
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

  private static byte[] readChunked(InputStream in) throws IOException {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    for (;;) {
      String line = readLine(in);
      if (line == null) throw new EOFException("truncated chunked body");
      int size = Integer.parseInt(line.split(";", 2)[0].trim(), 16);
      if (size == 0) {
        while (true) {
          String trailer = readLine(in);
          if (trailer == null || trailer.isEmpty()) break;
        }
        return out.toByteArray();
      }
      out.write(readExact(in, size));
      readLine(in); // trailing CRLF
    }
  }

  // ---- HttpURLConnection / HttpsURLConnection backed by executeLive/dispatchLive ----

  private static final class Exchange {
    final Vm vm;
    final URL url;
    final ByteArrayOutputStream out = new ByteArrayOutputStream();
    List<Header> reqHeaders = List.of();
    Reply reply;
    InputStream in;
    Certificate[] certs;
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

    synchronized Reply answer(HttpURLConnection c, SSLSocketFactory sf, HostnameVerifier hv) throws IOException {
      check();
      if (reply == null) {
        c.connect();
        Certificate[][] certHolder = new Certificate[1][];
        boolean follow = c.getInstanceFollowRedirects() && HttpURLConnection.getFollowRedirects();
        reply = dispatchLive(vm, c.getRequestMethod(), url.toExternalForm(), reqHeaders, out.toByteArray(),
            sf, hv, c.getConnectTimeout(), c.getReadTimeout(), follow, certHolder);
        certs = certHolder[0];
        in = new ByteArrayInputStream(reply.body());
      }
      return reply;
    }

    String header(HttpURLConnection c, SSLSocketFactory sf, HostnameVerifier hv, String name) {
      try {
        Reply r = answer(c, sf, hv);
        if (name == null) return "HTTP/1.1 " + r.status() + " " + r.reason();
        for (int i = r.headers().size() - 1; i >= 0; i--) {
          Header h = r.headers().get(i);
          if (name.equalsIgnoreCase(h.name())) return h.value();
        }
      } catch (IOException e) { return null; }
      return null;
    }

    String indexed(HttpURLConnection c, SSLSocketFactory sf, HostnameVerifier hv, int i, boolean key) {
      if (i == 0) return key ? null : header(c, sf, hv, null);
      try {
        var hs = answer(c, sf, hv).headers();
        if (i < 1 || i > hs.size()) return null;
        Header h = hs.get(i - 1);
        return key ? h.name() : h.value();
      } catch (IOException e) { return null; }
    }

    Map<String, List<String>> headers(HttpURLConnection c, SSLSocketFactory sf, HostnameVerifier hv) {
      try {
        Map<String, List<String>> all = new LinkedHashMap<>();
        Reply r = answer(c, sf, hv);
        all.put(null, List.of("HTTP/1.1 " + r.status() + " " + r.reason()));
        for (Header h : r.headers()) all.computeIfAbsent(h.name(), k -> new ArrayList<>()).add(h.value());
        all.replaceAll((k, v) -> List.copyOf(v));
        return Collections.unmodifiableMap(all);
      } catch (IOException e) { return Map.of(); }
    }
  }

  private static final class Plain extends HttpURLConnection {
    private final Exchange x;
    Plain(Exchange x) { super(x.url); this.x = x; }
    @Override public void connect() throws IOException {
      x.check();
      if (!connected) { x.captureHeaders(this); connected = true; }
    }
    @Override public void disconnect() { x.closed = true; connected = false; }
    @Override public boolean usingProxy() { return false; }
    @Override public OutputStream getOutputStream() throws IOException {
      if (!getDoOutput() || x.reply != null) throw new ProtocolException("request does not accept output");
      if (method.equals("GET")) method = "POST";
      connect();
      return x.out;
    }
    @Override public int getResponseCode() throws IOException { return x.answer(this, null, null).status(); }
    @Override public String getResponseMessage() throws IOException { return x.answer(this, null, null).reason(); }
    @Override public InputStream getInputStream() throws IOException {
      if (getResponseCode() >= 400) throw new FileNotFoundException(url.toString());
      return x.in;
    }
    @Override public InputStream getErrorStream() { return x.reply != null && x.reply.status() >= 400 ? x.in : null; }
    @Override public String getHeaderField(String name) { return x.header(this, null, null, name); }
    @Override public String getHeaderFieldKey(int i) { return x.indexed(this, null, null, i, true); }
    @Override public String getHeaderField(int i) { return x.indexed(this, null, null, i, false); }
    @Override public Map<String, List<String>> getHeaderFields() { return x.headers(this, null, null); }
  }

  private static final class Secure extends HttpsURLConnection {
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
    @Override public void disconnect() { x.closed = true; connected = false; }
    @Override public boolean usingProxy() { return false; }
    @Override public OutputStream getOutputStream() throws IOException {
      if (!getDoOutput() || x.reply != null) throw new ProtocolException("request does not accept output");
      if (method.equals("GET")) method = "POST";
      connect();
      return x.out;
    }
    @Override public int getResponseCode() throws IOException { return x.answer(this, customFactory, customVerifier).status(); }
    @Override public String getResponseMessage() throws IOException { return x.answer(this, customFactory, customVerifier).reason(); }
    @Override public InputStream getInputStream() throws IOException {
      if (getResponseCode() >= 400) throw new FileNotFoundException(url.toString());
      return x.in;
    }
    @Override public InputStream getErrorStream() { return x.reply != null && x.reply.status() >= 400 ? x.in : null; }
    @Override public String getHeaderField(String name) { return x.header(this, customFactory, customVerifier, name); }
    @Override public String getHeaderFieldKey(int i) { return x.indexed(this, customFactory, customVerifier, i, true); }
    @Override public String getHeaderField(int i) { return x.indexed(this, customFactory, customVerifier, i, false); }
    @Override public Map<String, List<String>> getHeaderFields() { return x.headers(this, customFactory, customVerifier); }
    @Override public String getCipherSuite() { return "TLS_AES_256_GCM_SHA384"; }
    @Override public Certificate[] getLocalCertificates() { return null; }
    @Override public Certificate[] getServerCertificates() throws SSLPeerUnverifiedException {
      if (x.certs == null || x.certs.length == 0) throw new SSLPeerUnverifiedException("no server certificates");
      return x.certs.clone();
    }
  }
}
