package dev.apksim.art;

import dev.apksim.net.HarFile;
import dev.apksim.net.HarFile.Header;
import dev.apksim.net.HarFile.MatchConfig;
import dev.apksim.net.HarFile.MatchResult;
import dev.apksim.net.HarFile.Reply;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.cert.Certificate;
import java.security.cert.CertificateException;
import java.security.cert.CertificateFactory;
import java.util.*;
import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SSLPeerUnverifiedException;
import javax.net.ssl.SSLSocketFactory;

/** An immutable recording can start many guests. Requests, counters and test failures are local to one. */
final class HarReplay {
  enum UnmatchedPolicy { FAIL, RESPOND, FETCH }

  private static final long MAX_FETCH_BODY = 32L * 1024 * 1024;
  private final HarFile file;
  private final HarFile.Cursor cursor;
  private final UnmatchedPolicy policy;
  private final Path fetchOut;
  private final List<String> misses = new ArrayList<>();
  private record Fetched(Reply repeat, String location, String to) {} // where a redirect leads, and the key of that request
  private final Map<String, Fetched> fetchedCache = new HashMap<>();
  private final Map<String, java.util.concurrent.CompletableFuture<Reply>> inFlightFetch = new HashMap<>();
  private final List<HarFile.Entry> fetchedEntries = new ArrayList<>();
  private final Map<String, List<byte[]>> fetchedCerts = new LinkedHashMap<>();
  private final List<Map<String, Object>> notKept = new ArrayList<>();
  private final Map<String, Boolean> redactedSites = new HashMap<>(); // site -> hadSecret
  private int served, missed, fetchedCount;
  private volatile boolean fetchDirty;

  private HarReplay(HarFile file, UnmatchedPolicy policy, Path fetchOut) {
    this.file = file;
    this.cursor = file.new Cursor();
    this.policy = policy;
    this.fetchOut = fetchOut;
  }

  static HarReplay load(Path path) throws IOException {
    return load(path, MatchConfig.DEFAULT, UnmatchedPolicy.FAIL, null);
  }

  static HarReplay load(Path path, MatchConfig config, UnmatchedPolicy policy, Path fetchOut) throws IOException {
    return new HarReplay(HarFile.read(path, config), policy == null ? UnmatchedPolicy.FAIL : policy, fetchOut);
  }

  static void install(Vm vm, HarReplay template) {
    if (template == null) return;
    // Freeze the initial radio profile before disabling every physical socket (including ARM64).
    Connectivity.radios(vm);
    vm.network = false;
    vm.replay = new HarReplay(template.file, template.policy, template.fetchOut);
  }

  boolean hasFetchFile() { return policy == UnmatchedPolicy.FETCH && fetchOut != null; }

  static String takeUnmatched(Vm vm) {
    if (vm.replay == null || vm.replay.policy == UnmatchedPolicy.RESPOND) return null;
    String result = vm.replay.unmatched(true);
    return result.isEmpty() ? null : result;
  }

  synchronized String status() {
    StringBuilder b = new StringBuilder("replay, ").append(served).append(" replayed");
    if (policy == UnmatchedPolicy.FETCH) {
      b.append(", ").append(fetchedCount).append(" fetched");
      if (!notKept.isEmpty()) b.append(", ").append(notKept.size()).append(" fetched and not kept (401/403 after a replayed sign-in)");
    }
    return b.append(", ").append(missed).append(" unmatched").toString();
  }

  synchronized String unmatched(boolean clear) {
    String result = String.join(" | ", misses);
    if (clear) misses.clear();
    return result;
  }

  IOException connectFailure(String host, int port) {
    String err = cursor.connectFailure(host, port);
    if (err == null) return null;
    int colon = err.indexOf(": ");
    String cls = colon < 0 ? err : err.substring(0, colon);
    String msg = colon < 0 ? "" : err.substring(colon + 2);
    cls = cls.substring(cls.lastIndexOf('.') + 1);
    return switch (cls) {
      case "UnknownHostException" -> new UnknownHostException(msg);
      case "SocketTimeoutException" -> new SocketTimeoutException(msg);
      case "NoRouteToHostException" -> new NoRouteToHostException(msg);
      case "SocketException" -> new SocketException(msg);
      default -> new ConnectException(msg);
    };
  }

  Reply request(Vm vm, String method, String url, byte[] bytes) {
    return request(vm, method, url, List.of(), bytes, null);
  }

  Reply request(String method, String url, byte[] bytes) {
    return request(null, method, url, List.of(), bytes, null);
  }

  Reply request(Vm vm, String method, String url, List<Header> reqHeaders, byte[] bytes, SSLSocketFactory sslFactory) {
    MatchResult match;
    synchronized (this) {
      match = cursor.match(method, url, reqHeaders, bytes);
      if (match.reply() != null) {
        served++;
        if (match.hadRedactedHeader()) {
          String site = siteOf(url);
          if (site != null) redactedSites.put(site, match.hadSecretHeader());
        }
      }
    }
    if (match.reply() != null) {
      if (file.config().recordedTiming() && match.timeMs() > 0 && vm != null) {
        Traffic.Delay delay = vm.state(Traffic.Delay.class, ignored -> Thread::sleep);
        try { delay.sleep(match.timeMs()); } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
      }
      return match.reply();
    }
    if (policy == UnmatchedPolicy.FETCH && vm != null) {
      Reply fetched = fetchUnmatched(vm, method, url, reqHeaders, bytes, sslFactory);
      if (fetched != null) return fetched;
    }
    String message = "no recorded response for " + method + " " + url;
    System.err.println("[apksim] network replay: " + message);
    if (match.closest() != null) System.err.println("         closest: " + match.closest());
    if (match.hint() != null) System.err.println("         " + match.hint());
    if (vm != null) vm.net.noteFailure("replay unmatched: " + method + " " + url);
    synchronized (this) {
      missed++;
      if (misses.size() < 500) misses.add(message);
    }
    byte[] body = message.getBytes(StandardCharsets.UTF_8);
    return new Reply(599, "No Recorded Response", List.of(new Header("X-Apksim-Replay", "unmatched"),
        new Header("Content-Type", "text/plain; charset=utf-8"), new Header("Content-Length", Integer.toString(body.length))), body);
  }

  private String fetchKey(String method, String url, byte[] body) {
    return method.toUpperCase(Locale.ROOT) + " " + HarFile.normalize(url, file.config().ignoreQuery()) + " " + HarFile.hash(body);
  }

  private Reply fetchUnmatched(Vm vm, String method, String url, List<Header> reqHeaders, byte[] body, SSLSocketFactory sslFactory) {
    String cacheKey = fetchKey(method, url, body);
    java.util.concurrent.CompletableFuture<Reply> pending = null;
    java.util.concurrent.CompletableFuture<Reply> mine = null;
    synchronized (this) {
      Fetched cached = fetchedCache.get(cacheKey);
      if (cached != null) {
        served++;
        return cached.repeat();
      }
      pending = inFlightFetch.get(cacheKey);
      if (pending == null) {
        mine = new java.util.concurrent.CompletableFuture<>();
        inFlightFetch.put(cacheKey, mine);
      }
    }
    if (pending != null) {
      try {
        Reply joined = pending.get();
        if (joined != null) synchronized (this) { served++; }
        return joined;
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
        return null;
      } catch (java.util.concurrent.ExecutionException e) {
        return null;
      }
    }
    Reply result = null;
    Fetched kept = null;
    try {
      long wallStart = System.currentTimeMillis();
      GuestHttp.LiveResult res;
      vm.net.fetching.set(true);
      try { res = GuestHttp.executeLive(vm, method, url, reqHeaders, body, sslFactory, null, 30_000, 30_000, MAX_FETCH_BODY, null); }
      finally { vm.net.fetching.remove(); }
      String site = siteOf(url);
      Boolean hadSecret = site == null ? null : redactedSites.get(site);
      boolean lostCred = hadSecret != null && (res.status() == 401 || (!hadSecret && res.status() == 403));

      List<Header> secretHeaders = new ArrayList<>();
      Set<String> redact = file.config().redact();
      for (Header h : res.headers()) {
        if (redact.contains(h.name().toLowerCase(Locale.ROOT))) secretHeaders.add(h);
      }
      List<Header> outHeaders = new ArrayList<>();
      for (Header h : res.headers()) {
        String lower = h.name().toLowerCase(Locale.ROOT);
        if (Set.of("connection", "transfer-encoding", "x-apksim-replay", "keep-alive", "trailer").contains(lower)) continue;
        if (lower.equals("content-length") && !"HEAD".equalsIgnoreCase(method)) continue;
        if (lower.equals("content-encoding") && res.gzip()) continue;
        outHeaders.add(h);
      }
      byte[] answerBody = "HEAD".equalsIgnoreCase(method) ? new byte[0] : res.decodedBody();
      if (!"HEAD".equalsIgnoreCase(method)) outHeaders.add(new Header("Content-Length", String.valueOf(answerBody.length)));
      if (file.config().replayMark()) outHeaders.add(new Header("X-Apksim-Replay", "fetched"));
      Reply reply = new Reply(res.status(), res.reason(), List.copyOf(outHeaders), answerBody);

      synchronized (this) {
        fetchedCount++;
        if (lostCred) {
          if (notKept.size() < 100) {
            Map<String, Object> m = new LinkedHashMap<>();
            m.put("method", method);
            m.put("url", url);
            m.put("status", res.status());
            m.put("reason", hadSecret ? "401 after replayed secrets" : "401/403 after redacted sign-in");
            notKept.add(m);
          }
          System.err.println("[apksim] network fetch: " + res.status() + " for " + method + " " + url + " is not kept");
        } else {
          HarFile.Entry e = new HarFile.Entry();
          e.wallMs = wallStart;
          e.started = java.time.Instant.ofEpochMilli(wallStart).toString();
          e.timeMs = res.elapsedMs();
          e.method = method;
          e.url = url;
          e.reqHeaders = reqHeaders == null ? List.of() : reqHeaders;
          e.reqBody = body == null ? new byte[0] : body;
          e.reqSha = HarFile.hash(e.reqBody);
          e.status = res.status();
          e.statusText = res.reason();
          e.respHeaders = res.headers();
          e.respBody = res.decodedBody();
          e.gzip = res.gzip();
          if (!secretHeaders.isEmpty()) e.secretResp = List.copyOf(secretHeaders);
          fetchedEntries.add(e);
          if (res.certs() != null && res.certs().length > 0) {
            try {
              String h = URI.create(url).getHost();
              if (h != null) {
                List<byte[]> chain = new ArrayList<>(res.certs().length);
                for (Certificate c : res.certs()) chain.add(c.getEncoded());
                fetchedCerts.put(h.toLowerCase(Locale.ROOT), List.copyOf(chain));
              }
            } catch (Exception ignored) {}
          }
          List<Header> repeatHeaders = new ArrayList<>(outHeaders);
          repeatHeaders.removeIf(h -> h.name().equalsIgnoreCase("X-Apksim-Replay"));
          if (file.config().replayMark()) repeatHeaders.add(new Header("X-Apksim-Replay", "recorded"));
          Reply repeat = new Reply(res.status(), res.reason(), List.copyOf(repeatHeaders), answerBody);
          String location = redirect(url, reply);
          boolean same = res.status() >= 307 || method.equalsIgnoreCase("GET") || method.equalsIgnoreCase("HEAD");
          kept = new Fetched(repeat, location, location == null ? null : fetchKey(same ? method : "GET", location, same ? body : new byte[0]));
          fetchDirty = true;
        }
      }
      flushFetched();
      result = reply;
      return reply;
    } catch (IOException e) {
      System.err.println("[apksim] network fetch failed for " + method + " " + url + ": " + e);
      return null;
    } finally {
      // Publish only when a follower can no longer join this same pending redirect.
      synchronized (this) {
        if (result != null && kept != null) fetchedCache.put(cacheKey, kept);
        inFlightFetch.remove(cacheKey, mine);
      }
      if (mine != null) mine.complete(result);
    }
  }

  /** Where an answer redirects to, or null. */
  private static String redirect(String url, Reply reply) {
    String location = null;
    for (Header h : reply.headers()) if (h.name().equalsIgnoreCase("Location")) location = h.value();
    if (reply.status() / 100 != 3 || location == null) return null;
    try { return new URL(new URL(url), location).toExternalForm(); }
    catch (MalformedURLException e) { return null; } // an app's own scheme
  }

  /**
   * Before a request that follows a redirect, or can: one over a socket does not say. When the kept answers would lead it
   * back here, it must get the site's next answer. Any other is kept, also a newer one that another connection fetched.
   * With EXACT the request may be a repeat of the app's, and follows a redirect only if it is for the very address in it.
   */
  synchronized void follow(String method, String url, byte[] body, boolean exact) {
    if (fetchedCache.isEmpty()) return;
    String first = fetchKey(method, url, body), key = first;
    Set<String> seen = new HashSet<>();
    for (Fetched kept; seen.add(key) && (kept = fetchedCache.get(key)) != null && kept.to != null; ) {
      key = kept.to;
      if (key.equals(first) && (!exact || url.equals(kept.location))) fetchedCache.remove(first);
    }
  }

  // Fetches of different keys may finish together. Serialize publication, not the requests.
  private final Object writer = new Object();

  void flushFetched() {
    synchronized (writer) {
      if (hasFetchFile() && fetchDirty) writeFetched(true);
    }
  }

  String saveFetchedCommand() {
    synchronized (writer) {
      if (!hasFetchFile()) return "error: not recording to a file";
      return writeFetched(false);
    }
  }

  private String writeFetched(boolean background) {
    List<HarFile.Entry> entries;
    Map<String, List<byte[]>> certs;
    List<Map<String, Object>> nk;
    synchronized (this) {
      fetchDirty = false;
      entries = new ArrayList<>(fetchedEntries);
      certs = new LinkedHashMap<>(fetchedCerts);
      nk = new ArrayList<>(notKept);
    }
    try {
      int count = HarFile.write(fetchOut, entries, certs, file.config().redact(), nk, true);
      return "saved " + count + " entries to " + fetchOut;
    } catch (IOException e) {
      fetchDirty = true;
      if (background) System.err.println("[apksim] network fetch: cannot write " + fetchOut + ": " + e);
      return "error: cannot write " + fetchOut + ": " + e;
    }
  }

  private static String siteOf(String url) {
    try {
      String h = URI.create(url).getHost();
      if (h == null) return null;
      String[] parts = h.toLowerCase(Locale.ROOT).split("\\.");
      return parts.length >= 2 ? parts[parts.length - 2] + "." + parts[parts.length - 1] : h.toLowerCase(Locale.ROOT);
    } catch (IllegalArgumentException e) {
      return null;
    }
  }

  Certificate[] certificates(String host) throws SSLPeerUnverifiedException {
    try {
      var factory = CertificateFactory.getInstance("X.509");
      var data = file.certificates(host);
      if (data.isEmpty()) {
        synchronized (this) {
          data = fetchedCerts.getOrDefault(host.toLowerCase(Locale.ROOT), List.of());
        }
      }
      if (data.isEmpty()) throw new SSLPeerUnverifiedException("No recorded certificate for " + host);
      Certificate[] chain = new Certificate[data.size()];
      for (int i = 0; i < chain.length; i++) chain[i] = factory.generateCertificate(new ByteArrayInputStream(data.get(i)));
      return chain;
    } catch (CertificateException bad) { throw new SSLPeerUnverifiedException(bad.getMessage()); }
  }

  HttpURLConnection open(Vm vm, URL url) {
    Exchange exchange = new Exchange(vm, url);
    return url.getProtocol().equals("https") ? new Secure(exchange) : new Plain(exchange);
  }

  private static final class Exchange {
    final Vm vm;
    final URL url;
    final GuestRequest request;
    final ByteArrayOutputStream out = new ByteArrayOutputStream();
    boolean output; // the app asked for OUT
    private volatile IOException failure;
    Reply reply;
    Traffic traffic;
    InputStream in;
    volatile boolean closed;

    Exchange(Vm vm, URL url) { this.vm = vm; this.url = url; request = new GuestRequest(vm, url); }

    void check() throws IOException {
      if (closed) throw new IOException("disconnected");
      if (failure != null) throw failure;
      if (!Connectivity.online(vm)) throw failure = new UnknownHostException(url.getHost());
    }
    void connect(HttpURLConnection connection) throws IOException {
      check();
      request.capture(connection);
      try {
        if (!Connectivity.track(vm, connection)) throw new UnknownHostException(url.getHost());
        traffic = Connectivity.traffic(vm, connection);
        if (traffic != null) traffic.connect(connection.getConnectTimeout());
        check();
        reach(url);
      } catch (IOException e) {
        throw failure = e;
      }
    }

    /** A server that the recording could not connect to, and has no answer from, cannot be reached now either, as by a socket. */
    private void reach(URL to) throws IOException {
      int port = to.getPort() > 0 ? to.getPort() : to.getDefaultPort();
      IOException recorded = vm.replay.connectFailure(to.getHost(), port);
      if (recorded == null) return;
      vm.net.noteFailure(to.getHost() + ":" + port + " connect failed: " + recorded);
      throw recorded;
    }

    OutputStream upload() { output = true; return traffic == null ? out : traffic.output(out); }

    synchronized Reply answer(HttpURLConnection connection, SSLSocketFactory sf) throws IOException {
      if (reply != null) return reply; // also after disconnect(), as on a phone
      check();
      try {
        connection.connect();
        byte[] body = output ? out.toByteArray() : null;
        List<Header> sent = request.first(connection, body);
        for (boolean first = true; ; first = false) {
          if (traffic != null) traffic.reply(connection.getReadTimeout());
          check();
          String target = request.url.toExternalForm();
          byte[] bytes = body == null ? new byte[0] : body;
          vm.replay.follow(request.method, target, bytes, first); // an app can follow redirects by itself
          Reply response = vm.replay.request(vm, request.method, target, sent, bytes, sf);
          check();
          sent = request.next(connection, response.status(), response.headers());
          if (sent != null) reach(request.url);
          body = null;
          if (sent == null) {
            reply = response;
            in = new ByteArrayInputStream(reply.body());
            if (traffic != null) in = traffic.input(in, connection.getReadTimeout());
            break;
          }
        }
      } catch (IOException e) {
        failure = e;
        throw e;
      }
      request.tooMany();
      return reply;
    }
    String header(HttpURLConnection connection, SSLSocketFactory sf, String name) {
      try {
        Reply r = answer(connection, sf);
        if (name == null) return "HTTP/1.1 " + r.status() + " " + r.reason();
        for (int i = r.headers().size() - 1; i >= 0; i--) {
          Header h = r.headers().get(i);
          if (name.equalsIgnoreCase(h.name())) return h.value();
        }
      } catch (IOException e) { return null; }
      return null;
    }
    String indexed(HttpURLConnection connection, SSLSocketFactory sf, int i, boolean key) {
      if (i == 0) return key ? null : header(connection, sf, null);
      try {
        var headers = answer(connection, sf).headers();
        if (i < 1 || i > headers.size()) return null;
        Header h = headers.get(i - 1);
        return key ? h.name() : h.value();
      } catch (IOException e) { return null; }
    }
    Map<String, List<String>> headers(HttpURLConnection connection, SSLSocketFactory sf) {
      try {
        Reply r = answer(connection, sf);
        return GuestRequest.multimap(r.headers(), "HTTP/1.1 " + r.status() + " " + r.reason());
      } catch (IOException e) { return Collections.emptyMap(); }
    }
  }

  private static final class Plain extends HttpURLConnection {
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
      if (x.reply != null) return;
      if (connected) x.check();
      else { x.connect(this); connected = true; }
    }
    @Override public void disconnect() { x.closed = true; connected = false; }
    @Override public boolean usingProxy() { return false; }
    @Override public OutputStream getOutputStream() throws IOException {
      if (!getDoOutput() || x.reply != null) throw new ProtocolException("request does not accept output");
      if (method.equals("GET")) method = "POST";
      connect();
      return x.upload();
    }
    @Override public int getResponseCode() throws IOException { return x.answer(this, null).status(); }
    @Override public String getResponseMessage() throws IOException { return x.answer(this, null).reason(); }
    @Override public InputStream getInputStream() throws IOException {
      if (getResponseCode() >= 400) throw new FileNotFoundException(getURL().toString());
      return x.in;
    }
    @Override public InputStream getErrorStream() { return x.reply != null && x.reply.status() >= 400 ? x.in : null; }
    @Override public String getHeaderField(String name) { return x.header(this, null, name); }
    @Override public String getHeaderFieldKey(int i) { return x.indexed(this, null, i, true); }
    @Override public String getHeaderField(int i) { return x.indexed(this, null, i, false); }
    @Override public Map<String, List<String>> getHeaderFields() { return x.headers(this, null); }
  }

  private static final class Secure extends HttpsURLConnection {
    private final Exchange x;
    private SSLSocketFactory customFactory;
    Secure(Exchange x) { super(x.url); this.x = x; setSSLSocketFactory(x.vm.net.defaultHttpsFactory()); }
    // A null value is ignored, as on a phone.
    @Override public void setRequestProperty(String name, String value) { if (value != null) super.setRequestProperty(name, value); }
    @Override public void addRequestProperty(String name, String value) { if (value != null) super.addRequestProperty(name, value); }
    @Override public void setSSLSocketFactory(SSLSocketFactory sf) { super.setSSLSocketFactory(sf); customFactory = sf; }
    @Override public URL getURL() { return x.request.url; }
    @Override public String getRequestProperty(String key) {
      return connected ? x.request.property(key) : super.getRequestProperty(key);
    }
    @Override public void connect() throws IOException {
      if (x.reply != null) return;
      if (connected) x.check();
      else { x.connect(this); connected = true; }
    }
    @Override public void disconnect() { x.closed = true; connected = false; }
    @Override public boolean usingProxy() { return false; }
    @Override public OutputStream getOutputStream() throws IOException {
      if (!getDoOutput() || x.reply != null) throw new ProtocolException("request does not accept output");
      if (method.equals("GET")) method = "POST";
      connect();
      return x.upload();
    }
    @Override public int getResponseCode() throws IOException { return x.answer(this, customFactory).status(); }
    @Override public String getResponseMessage() throws IOException { return x.answer(this, customFactory).reason(); }
    @Override public InputStream getInputStream() throws IOException {
      if (getResponseCode() >= 400) throw new FileNotFoundException(getURL().toString());
      return x.in;
    }
    @Override public InputStream getErrorStream() { return x.reply != null && x.reply.status() >= 400 ? x.in : null; }
    @Override public String getHeaderField(String name) { return x.header(this, customFactory, name); }
    @Override public String getHeaderFieldKey(int i) { return x.indexed(this, customFactory, i, true); }
    @Override public String getHeaderField(int i) { return x.indexed(this, customFactory, i, false); }
    @Override public Map<String, List<String>> getHeaderFields() { return x.headers(this, customFactory); }
    @Override public String getCipherSuite() { throw new UnsupportedOperationException("cipher suite not stored in HAR"); }
    @Override public Certificate[] getLocalCertificates() { return null; }
    @Override public Certificate[] getServerCertificates() throws SSLPeerUnverifiedException { return x.vm.replay.certificates(getURL().getHost()); }
  }
}
