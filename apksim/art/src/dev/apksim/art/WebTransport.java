package dev.apksim.art;

import dev.apksim.net.TlsTrust;
import dev.apksim.webview.Mac;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.security.cert.CertificateException;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.Consumer;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.zip.GZIPInputStream;
import javax.net.ssl.*;

/** One HTTP/1.1 exchange per WebKit scheme task. All sockets belong to the VM, including mapped hosts.
 * WebKit handles the next hop so that the WebViewClient can decline it. */
final class WebTransport {
  private record Route(String host, int port) {}
  record ProxyRule(String schemeFilter, String proxyScheme, String host, int port, boolean direct) {}
  record ProxyOverride(List<ProxyRule> rules, List<String> bypassRules, boolean reverseBypass) {}
  enum Reason { UNKNOWN_HOST, UNREACHABLE, OFFLINE, BLOCKED, REFUSED, RESET, TIMED_OUT, BAD_CERTIFICATE, TLS, OTHER }
  record Failure(Reason reason, String message, long at) {}

  private final Map<String, Route> routes = new HashMap<>();
  private volatile ProxyOverride proxyOverride;
  private final Map<Long, ProxyOverride> profileProxies = new ConcurrentHashMap<>();
  private final Map<String, Failure> failures = new ConcurrentHashMap<>();
  private final Map<String, Long> led = new ConcurrentHashMap<>();
  private SSLSocketFactory tls;
  private static final Set<String> CONNECTION = Set.of("host", "connection", "keep-alive", "proxy-connection",
      "proxy-authorization", "content-length", "transfer-encoding", "te", "trailer", "upgrade", "accept-encoding", "cookie");
  private static final int TIMEOUT = 30_000;

  void map(String text) {
    int eq = text.indexOf('=');
    if (eq <= 0) throw new IllegalArgumentException("--network-host expects NAME=HOST[:PORT]");
    String to = text.substring(eq + 1);
    URI uri = URI.create("http://" + to);
    if (uri.getHost() == null || !to.equals(uri.getRawAuthority()) || uri.getUserInfo() != null ||
        uri.getPort() == 0 || uri.getPort() > 65535) throw new IllegalArgumentException("bad --network-host");
    routes.put(host(text.substring(0, eq)), new Route(uri.getHost(), uri.getPort()));
  }

  private static String host(String name) {
    return (name.startsWith("[") && name.endsWith("]") ? name.substring(1, name.length() - 1) : name).toLowerCase(Locale.ROOT);
  }

  // --network-trust: the JDK's authorities and the file's, for this browser alone.
  void trust(X509TrustManager trust, Consumer<TlsTrust.Refusal> told) throws GeneralSecurityException {
    tls = TlsTrust.context(trust, told).getSocketFactory();
  }

  void forgetFailures() { failures.clear(); }

  void setProxyOverride(String[][] rawRules, String[] rawBypass, boolean reverseBypass) {
    setProxyOverride(0L, rawRules, rawBypass, reverseBypass);
  }

  void setProxyOverride(long profileId, String[][] rawRules, String[] rawBypass, boolean reverseBypass) {
    if (rawRules == null) throw new Vm.Thrown(new IllegalArgumentException("proxyRules must not be null"));
    List<ProxyRule> rules = new ArrayList<>(rawRules.length);
    for (String[] entry : rawRules) {
      if (entry == null || entry.length != 2 || entry[0] == null || entry[1] == null)
        throw new Vm.Thrown(new IllegalArgumentException("Invalid proxy rule"));
      String filter = entry[0].trim().toLowerCase(Locale.ROOT);
      if (!filter.equals("*") && !filter.equals("http") && !filter.equals("https"))
        throw new Vm.Thrown(new IllegalArgumentException("Invalid proxy scheme filter: " + entry[0]));
      String target = entry[1].trim();
      if (target.equalsIgnoreCase("direct://")) {
        rules.add(new ProxyRule(filter, "direct", "", -1, true));
        continue;
      }
      try {
        String normalized = target.contains("://") ? target : "http://" + target;
        URI uri = URI.create(normalized);
        String pScheme = uri.getScheme() == null ? "http" : uri.getScheme().toLowerCase(Locale.ROOT);
        if (!pScheme.equals("http") && !pScheme.equals("https"))
          throw new IllegalArgumentException("Unsupported proxy scheme: " + pScheme);
        String pHost = uri.getHost();
        if (pHost == null || pHost.isEmpty()) throw new IllegalArgumentException("Missing proxy host: " + target);
        int pPort = uri.getPort();
        if (pPort < 0) pPort = pScheme.equals("https") ? 443 : 80;
        if (pPort <= 0 || pPort > 65535) throw new IllegalArgumentException("Invalid proxy port: " + target);
        rules.add(new ProxyRule(filter, pScheme, host(pHost), pPort, false));
      } catch (IllegalArgumentException e) {
        throw new Vm.Thrown(new IllegalArgumentException("Invalid proxy URL: " + target, e));
      }
    }
    List<String> bypass = new ArrayList<>();
    if (rawBypass != null) {
      for (String b : rawBypass) {
        if (b == null || b.trim().isEmpty())
          throw new Vm.Thrown(new IllegalArgumentException("Invalid bypass rule"));
        bypass.add(b.trim());
      }
    }
    ProxyOverride parsed = new ProxyOverride(List.copyOf(rules), List.copyOf(bypass), reverseBypass);
    if (profileId == 0L) proxyOverride = parsed;
    else profileProxies.put(profileId, parsed);
  }

  void clearProxyOverride() { clearProxyOverride(0L); }

  void clearProxyOverride(long profileId) {
    if (profileId == 0L) proxyOverride = null;
    else profileProxies.remove(profileId);
  }

  ProxyOverride proxyOverride() { return proxyOverride; }
  ProxyOverride proxyOverride(long profileId) {
    if (profileId != 0L) {
      ProxyOverride specific = profileProxies.get(profileId);
      if (specific != null) return specific;
    }
    return proxyOverride;
  }

  ProxyRule selectProxy(String scheme, String targetHost, int targetPort) {
    return selectProxy(0L, scheme, targetHost, targetPort);
  }

  ProxyRule selectProxy(long profileId, String scheme, String targetHost, int targetPort) {
    ProxyOverride cfg = proxyOverride(profileId);
    if (cfg == null || cfg.rules().isEmpty()) return null;
    String sc = scheme == null ? "http" : scheme.toLowerCase(Locale.ROOT);
    String h = host(targetHost);
    boolean subtractLoopback = false;
    boolean matchedBypass = false;
    for (String rule : cfg.bypassRules()) {
      if (rule.equalsIgnoreCase("<-loopback>")) {
        subtractLoopback = true;
      } else if (matchesBypass(rule, sc, h, targetPort)) {
        matchedBypass = true;
      }
    }
    if (cfg.reverseBypass()) {
      if (!matchedBypass) return null;
    } else {
      if (matchedBypass) return null;
      if (!subtractLoopback && isLoopbackHost(h)) return null;
    }
    for (ProxyRule r : cfg.rules()) {
      if (r.schemeFilter().equals("*") || r.schemeFilter().equals(sc)) {
        return r.direct() ? null : r;
      }
    }
    return null;
  }

  private static boolean isLoopbackHost(String h) {
    return h.equals("localhost") || h.endsWith(".localhost") || h.equals("127.0.0.1") || h.equals("::1");
  }

  private static boolean matchesBypass(String rule, String scheme, String h, int port) {
    String r = rule.toLowerCase(Locale.ROOT);
    if (r.equals("*")) return true;
    if (r.equals("<local>")) return h.indexOf('.') < 0 || isLoopbackHost(h);
    int schemeSep = r.indexOf("://");
    if (schemeSep > 0) {
      String ruleScheme = r.substring(0, schemeSep);
      if (!ruleScheme.equals(scheme)) return false;
      r = r.substring(schemeSep + 3);
    }
    int rulePort = -1;
    if (r.startsWith("[")) {
      int close = r.indexOf(']');
      if (close > 0) {
        if (close + 1 < r.length() && r.charAt(close + 1) == ':') {
          try { rulePort = Integer.parseInt(r.substring(close + 2)); } catch (NumberFormatException ignored) { return false; }
        }
        r = r.substring(1, close);
      }
    } else {
      int colon = r.lastIndexOf(':');
      if (colon > 0 && r.indexOf(':') == colon) {
        try { rulePort = Integer.parseInt(r.substring(colon + 1)); } catch (NumberFormatException ignored) { return false; }
        r = r.substring(0, colon);
      }
    }
    if (rulePort != -1 && rulePort != port) return false;
    if (r.startsWith("*.")) {
      String suffix = r.substring(1);
      return h.endsWith(suffix) || h.equals(r.substring(2));
    }
    if (r.startsWith(".")) return h.endsWith(r);
    if (r.contains("*")) {
      String regex = Pattern.quote(r).replace("*", "\\E.*\\Q");
      return h.matches(regex);
    }
    return h.equals(r);
  }

  private Socket wrapTls(Vm vm, Socket socket, String sniHost, int port) throws IOException {
    SSLSocketFactory factory = tls == null ? vm.net.defaultSslSocketFactory() : tls;
    SSLSocket layer = (SSLSocket) factory.createSocket(socket, sniHost, port, true);
    SSLParameters parameters = layer.getSSLParameters();
    parameters.setEndpointIdentificationAlgorithm("HTTPS");
    layer.setSSLParameters(parameters);
    layer.startHandshake();
    return layer;
  }

  private static void tunnelConnect(Socket socket, String targetHost, int targetPort) throws IOException {
    String authority = targetHost.indexOf(':') >= 0 ? "[" + targetHost + "]:" + targetPort : targetHost + ":" + targetPort;
    String req = "CONNECT " + authority + " HTTP/1.1\r\nHost: " + authority + "\r\nProxy-Connection: Keep-Alive\r\n\r\n";
    OutputStream out = socket.getOutputStream();
    out.write(req.getBytes(StandardCharsets.ISO_8859_1));
    out.flush();
    InputStream in = socket.getInputStream();
    String first = line(in, 8192);
    if (!first.matches("HTTP/1[.][01] 2[0-9][0-9]( .*|)")) {
      throw new IOException("Proxy CONNECT failed: " + first);
    }
    for (;;) {
      String hdr = line(in, 8192);
      if (hdr.isEmpty()) break;
    }
  }

  private static String key(String host, int port) { return host(host) + ":" + port; }

  private void record(String host, int port, Reason reason, String message) {
    failures.put(key(host, port), new Failure(reason, message == null ? "" : message, System.nanoTime()));
  }

  Failure failure(String url, long since) {
    try {
      URL u = new URL(url);
      if (u.getHost() == null || u.getHost().isEmpty()) return null;
      int port = u.getPort() < 0 ? u.getDefaultPort() : u.getPort();
      Failure f = failures.get(key(u.getHost(), port));
      return f != null && f.at >= since ? f : null;
    } catch (MalformedURLException e) {
      return null;
    }
  }

  void leads(long viewId, String to) {
    led.put(viewId + ":" + to, System.nanoTime());
    if (led.size() > 256) {
      long cutoff = System.nanoTime() - 10_000_000_000L;
      led.values().removeIf(t -> t < cutoff);
    }
  }

  boolean ledTo(long viewId, String url) {
    Long at = led.remove(viewId + ":" + url);
    return at != null && System.nanoTime() - at < 10_000_000_000L;
  }

  void forgetLeads(long viewId) {
    String prefix = viewId + ":";
    led.keySet().removeIf(k -> k.startsWith(prefix));
  }

  /** Whether the host of {@code url} is a literal IP address belonging to this machine (not localhost). */
  static boolean thisMacHost(String url) {
    try {
      String h = new URL(url).getHost();
      if (h == null || h.isEmpty()) return false;
      String clean = host(h);
      if (clean.equals("localhost")) return false;
      if (!isLiteralIp(clean)) return false;
      InetAddress a = InetAddress.getByName(clean);
      return a.isLoopbackAddress() || a.isAnyLocalAddress() || NetworkInterface.getByInetAddress(a) != null;
    } catch (IOException e) {
      return false;
    }
  }

  private static boolean isLiteralIp(String h) {
    if (h.indexOf(':') >= 0) return true;
    int dots = 0;
    for (int i = 0; i < h.length(); i++) {
      char c = h.charAt(i);
      if (c == '.') dots++;
      else if (c < '0' || c > '9') return false;
    }
    return dots == 3;
  }

  record Opened(Socket socket, InputStream in, OutputStream out, String accept, String protocol) {}

  Opened openSocket(Vm vm, String httpUrl, String origin, String cookie, String userAgent,
      String wsKey, List<String> protocols, Consumer<Socket> track) throws IOException {
    return openSocket(vm, 0L, httpUrl, origin, cookie, userAgent, wsKey, protocols, track);
  }

  Opened openSocket(Vm vm, long profileId, String httpUrl, String origin, String cookie, String userAgent,
      String wsKey, List<String> protocols, Consumer<Socket> track) throws IOException {
    URL url;
    try { url = new URL(httpUrl); }
    catch (MalformedURLException e) { throw new TransportException(-1000, e); }
    String host = host(url.getHost());
    int port = url.getPort() < 0 ? url.getDefaultPort() : url.getPort();
    if (!vm.nativeWebView || !Mac.online() || !vm.network || !vm.networkAllowed || vm.replay != null
        || vm.framework.context.permission("android.permission.INTERNET") != 0) {
      record(host, port, Reason.OFFLINE, "offline");
      throw new TransportException(-1009, "offline");
    }
    boolean secure = url.getProtocol().equals("https");
    ProxyRule proxyRule = selectProxy(profileId, url.getProtocol(), host, port);
    Route route = proxyRule != null
        ? routes.getOrDefault(proxyRule.host(), new Route(proxyRule.host(), proxyRule.port()))
        : routes.getOrDefault(host, new Route(host, port));
    Socket socket = new Socket(Proxy.NO_PROXY);
    try {
      track.accept(socket);
      if (!Connectivity.track(vm, socket)) throw new TransportException(-1009, "offline");
      Traffic traffic = new Traffic(vm);
      int timeout = traffic.connect(TIMEOUT);
      socket.connect(new InetSocketAddress(route.host, route.port < 0 ? port : route.port), timeout);
      socket.setSoTimeout(TIMEOUT);
      if (proxyRule != null) {
        if (proxyRule.proxyScheme().equals("https")) {
          socket = wrapTls(vm, socket, proxyRule.host(), proxyRule.port());
          track.accept(socket);
        }
        tunnelConnect(socket, url.getHost(), port);
      }
      socket.setSoTimeout(0);
      if (secure) {
        SSLSocketFactory factory = tls == null ? vm.net.defaultSslSocketFactory() : tls;
        SSLSocket layer = (SSLSocket) factory.createSocket(socket, host, port, true);
        SSLParameters parameters = layer.getSSLParameters();
        parameters.setEndpointIdentificationAlgorithm("HTTPS");
        layer.setSSLParameters(parameters);
        layer.startHandshake();
        socket = layer;
        track.accept(socket);
      }
      OutputStream out = socket.getOutputStream();
      String path = url.getFile();
      validateWebSocketHead(path, url.getHost(), wsKey, origin, userAgent, cookie, protocols);
      StringBuilder head = new StringBuilder("GET ").append(path.startsWith("/") ? path : "/" + path)
          .append(" HTTP/1.1\r\nHost: ").append(url.getHost());
      if (port != url.getDefaultPort()) head.append(':').append(port);
      head.append("\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: ")
          .append(wsKey).append("\r\n");
      if (origin != null && !origin.isEmpty() && !origin.equals("null")) head.append("Origin: ").append(origin).append("\r\n");
      if (userAgent != null && !userAgent.isEmpty()) head.append("User-Agent: ").append(userAgent).append("\r\n");
      if (cookie != null && !cookie.isEmpty()) head.append("Cookie: ").append(cookie).append("\r\n");
      if (!protocols.isEmpty()) head.append("Sec-WebSocket-Protocol: ").append(String.join(", ", protocols)).append("\r\n");
      out.write(head.append("\r\n").toString().getBytes(StandardCharsets.ISO_8859_1));
      out.flush();
      BufferedInputStream in = new BufferedInputStream(socket.getInputStream());
      String first = line(in, 8192);
      if (!first.matches("HTTP/1[.][01] 101( .*|)")) throw new IOException("WebSocket handshake failed: " + first);
      String accept = null, proto = null;
      for (;;) {
        String h = line(in, 8192);
        if (h.isEmpty()) break;
        int colon = h.indexOf(':');
        if (colon <= 0) continue;
        String k = h.substring(0, colon).strip(), v = h.substring(colon + 1).strip();
        if (k.equalsIgnoreCase("Sec-WebSocket-Accept")) accept = v;
        else if (k.equalsIgnoreCase("Sec-WebSocket-Protocol")) proto = v;
      }
      return new Opened(socket, in, out, accept, proto);
    } catch (IOException | RuntimeException e) {
      closeQuietly(socket);
      throw e instanceof IOException io ? io : new IOException(e);
    }
  }

  record Response(int status, String reason, Map<String, String> headers, InputStream body) implements AutoCloseable {
    @Override public void close() throws IOException { body.close(); }
  }

  static final class TransportException extends IOException {
    final int nsError;
    TransportException(int nsError, Throwable cause) { super(cause); this.nsError = nsError; }
    TransportException(int nsError, String msg) { super(msg); this.nsError = nsError; }
  }

  static void validateWebSocketHead(String path, String host, String wsKey, String origin, String userAgent,
      String cookie, List<String> protocols) throws IOException {
    if (!safeHeaderValue(path) || !safeHeaderValue(host) || !safeHeaderValue(wsKey))
      throw new IOException("invalid WebSocket request target");
    if (origin != null && !origin.isEmpty() && !origin.equals("null") && !safeHeaderValue(origin))
      throw new IOException("invalid WebSocket Origin");
    if (userAgent != null && !userAgent.isEmpty() && !safeHeaderValue(userAgent))
      throw new IOException("invalid WebSocket User-Agent");
    if (cookie != null && !cookie.isEmpty() && !safeHeaderValue(cookie))
      throw new IOException("invalid WebSocket Cookie");
    if (protocols != null && !protocols.isEmpty()) {
      Set<String> seen = new HashSet<>();
      for (String p : protocols) {
        if (p == null || !p.matches("[!#$%&'*+.^_`|~0-9A-Za-z-]+") || !seen.add(p))
          throw new IOException("invalid WebSocket subprotocol");
      }
    }
  }

  private static boolean safeHeaderValue(String value) {
    return value != null && value.chars().allMatch(c -> c == 9 || c >= 32 && c <= 255 && c != 127);
  }

  static boolean header(String name, String value) {
    return name.matches("[!#$%&'*+.^_`|~0-9A-Za-z-]+") && !CONNECTION.contains(name.toLowerCase(Locale.ROOT))
        && safeHeaderValue(value);
  }

  Response fetch(Vm vm, String address, String method, Map<String, String> headers, byte[] body,
      String cookie, Consumer<String> keep, Consumer<Socket> track) throws IOException {
    return fetch(vm, 0L, address, method, headers, body, cookie, keep, track);
  }

  Response fetch(Vm vm, long profileId, String address, String method, Map<String, String> headers, byte[] body,
      String cookie, Consumer<String> keep, Consumer<Socket> track) throws IOException {
    URL url;
    try {
      url = new URL(address);
    } catch (MalformedURLException e) {
      throw new TransportException(-1000, e);
    }
    String host = host(url.getHost());
    int port = url.getPort() < 0 ? url.getDefaultPort() : url.getPort();
    if (!vm.nativeWebView || !Mac.online() || !vm.network || !vm.networkAllowed || vm.replay != null
        || vm.framework.context.permission("android.permission.INTERNET") != 0) {
      record(host, port, Reason.OFFLINE, "offline");
      throw new TransportException(-1009, "offline");
    }
    return sendHttp(vm, profileId, url, host, port, method, headers, body, cookie, keep, track);
  }

  Response sendHttp(Vm vm, long profileId, URL url, String host, int port, String method, Map<String, String> headers,
      byte[] body, String cookie, Consumer<String> keep, Consumer<Socket> track) throws IOException {
    String address = url.toString();
    boolean secure = url.getProtocol().equals("https");
    if ((!secure && !url.getProtocol().equals("http")) || !method.matches("[A-Za-z-]+") || method.equalsIgnoreCase("CONNECT")
        || !address.chars().allMatch(c -> c > 32 && c < 127)) throw new TransportException(-1000, "bad url");
    ProxyRule proxyRule = selectProxy(profileId, url.getProtocol(), host, port);
    Route route = proxyRule != null
        ? routes.getOrDefault(proxyRule.host(), new Route(proxyRule.host(), proxyRule.port()))
        : routes.getOrDefault(host, new Route(host, port));
    Socket socket = new Socket(Proxy.NO_PROXY);
    try {
      track.accept(socket);
      if (!Connectivity.track(vm, socket)) {
        record(host, port, Reason.OFFLINE, "offline");
        throw new TransportException(-1009, "offline");
      }
      Traffic traffic = new Traffic(vm);
      int timeout = traffic.connect(TIMEOUT);
      socket.connect(new InetSocketAddress(route.host, route.port < 0 ? port : route.port), timeout);
      socket.setSoTimeout(TIMEOUT);
      if (proxyRule != null && proxyRule.proxyScheme().equals("https")) {
        socket = wrapTls(vm, socket, proxyRule.host(), proxyRule.port());
        track.accept(socket);
      }
      if (proxyRule != null && secure) {
        tunnelConnect(socket, url.getHost(), port);
      }
      if (secure) {
        socket = wrapTls(vm, socket, host, port);
        track.accept(socket);
      }
      OutputStream out = traffic.output(socket.getOutputStream());
      String path = url.getFile();
      String reqTarget = proxyRule != null && !secure
          ? "http://" + url.getHost() + (port != url.getDefaultPort() ? ":" + port : "") + (path.startsWith("/") ? path : "/" + path)
          : (path.startsWith("/") ? path : "/" + path);
      StringBuilder head = new StringBuilder(method).append(' ').append(reqTarget)
          .append(" HTTP/1.1\r\nHost: ").append(url.getHost());
      if (port != url.getDefaultPort()) head.append(':').append(port);
      boolean hasRange = headers.keySet().stream().anyMatch("Range"::equalsIgnoreCase);
      head.append("\r\nConnection: close\r\nAccept-Encoding: ").append(hasRange ? "identity" : "gzip").append("\r\n");
      boolean hasLang = false;
      for (var e : headers.entrySet()) {
        if (e.getKey().equalsIgnoreCase("Accept-Language")) hasLang = true;
        if (header(e.getKey(), e.getValue())) head.append(e.getKey()).append(": ").append(e.getValue()).append("\r\n");
      }
      if (!hasLang) {
        String lang = languages(vm);
        if (!lang.isEmpty()) head.append("Accept-Language: ").append(lang).append("\r\n");
      }
      if (cookie != null && !cookie.isEmpty() && header("Value", cookie)) head.append("Cookie: ").append(cookie).append("\r\n");
      if (body != null || method.equals("POST")) head.append("Content-Length: ").append(body == null ? 0 : body.length).append("\r\n");
      out.write(head.append("\r\n").toString().getBytes(StandardCharsets.ISO_8859_1));
      if (body != null) out.write(body);
      out.flush();
      return response(new BufferedInputStream(traffic.input(socket.getInputStream(), TIMEOUT)), method, keep, socket);
    } catch (TransportException e) {
      closeQuietly(socket);
      throw e;
    } catch (IOException | RuntimeException e) {
      closeQuietly(socket);
      throw classify(host, port, e);
    }
  }

  private TransportException classify(String host, int port, Throwable e) {
    if (e instanceof UnknownHostException) {
      record(host, port, Reason.UNKNOWN_HOST, e.getMessage());
      return new TransportException(-1003, e);
    }
    if (e instanceof ConnectException) {
      record(host, port, Reason.REFUSED, e.getMessage());
      return new TransportException(-1004, e);
    }
    if (e instanceof SocketTimeoutException) {
      record(host, port, Reason.TIMED_OUT, e.getMessage());
      return new TransportException(-1001, e);
    }
    if (e instanceof NoRouteToHostException) {
      record(host, port, Reason.UNREACHABLE, e.getMessage());
      return new TransportException(-1004, e);
    }
    if (e instanceof SSLException) {
      boolean cert = hasCertCause(e);
      String msg = leafMessage(e);
      record(host, port, cert ? Reason.BAD_CERTIFICATE : Reason.TLS, msg);
      return new TransportException(cert ? -1202 : -1200, e);
    }
    if (e instanceof EOFException || (e.getMessage() != null && e.getMessage().toLowerCase(Locale.ROOT).contains("reset"))) {
      record(host, port, Reason.RESET, e.getMessage());
      return new TransportException(-1005, e);
    }
    record(host, port, Reason.OTHER, e.getMessage());
    return new TransportException(-1005, e);
  }

  private static boolean hasCertCause(Throwable t) {
    for (Throwable c = t; c != null; c = c.getCause()) {
      if (c instanceof CertificateException || c instanceof CertPathExceptionMarker) return true;
      String n = c.getClass().getSimpleName();
      if (n.contains("Cert") || n.contains("ValidatorException")) return true;
      String m = c.getMessage();
      if (m != null && (m.contains("subject alternative") || m.contains("No name matching") || m.contains("PKIX"))) return true;
    }
    return false;
  }
  private static final class CertPathExceptionMarker extends Exception {}

  private static String leafMessage(Throwable t) {
    StringBuilder b = new StringBuilder();
    for (Throwable c = t; c != null; c = c.getCause()) {
      if (c.getMessage() != null) {
        if (!b.isEmpty()) b.append(": ");
        b.append(c.getMessage());
      }
    }
    return b.toString();
  }

  private static void closeQuietly(Closeable c) {
    try { if (c != null) c.close(); } catch (IOException ignored) {}
  }

  static String languages(Vm vm) {
    Locale l = vm.resources.locale();
    if (l == null) return "en-US,en;q=0.9";
    String tag = l.toLanguageTag(), lang = l.getLanguage();
    return tag.equals(lang) || lang.isEmpty() ? tag : tag + "," + lang + ";q=0.9";
  }

  private static String line(InputStream in, int limit) throws IOException {
    ByteArrayOutputStream b = new ByteArrayOutputStream();
    while (b.size() < limit) {
      int c = in.read();
      if (c == -1) throw new EOFException();
      if (c == '\n') return b.toString(StandardCharsets.ISO_8859_1).stripTrailing();
      b.write(c);
    }
    throw new IOException("HTTP line too long");
  }

  static Response response(InputStream in, String method, Consumer<String> keep) throws IOException {
    return response(in, method, keep, null);
  }

  static Response response(InputStream in, String method, Consumer<String> keep, Socket socket) throws IOException {
    int status, left = 256 * 1024;
    String reason = "OK";
    Map<String, String> fields = new TreeMap<>(String.CASE_INSENSITIVE_ORDER);
    do {
      String first = line(in, 8192);
      if (!first.matches("HTTP/1[.][01] [1-9][0-9][0-9]( .*|)")) throw new IOException("invalid HTTP status");
      status = Integer.parseInt(first.substring(9, 12));
      reason = first.length() > 13 ? first.substring(13).trim() : "";
      left -= first.length() + 2;
      fields.clear();
      for (;;) {
        String h = line(in, left);
        if (h.isEmpty()) break;
        left -= h.length() + 2;
        int colon = h.indexOf(':');
        if (colon <= 0) throw new IOException("invalid HTTP field");
        String key = h.substring(0, colon), value = h.substring(colon + 1).strip();
        if (key.equalsIgnoreCase("Set-Cookie")) keep.accept(value);
        else if (!key.equalsIgnoreCase("Connection")) fields.merge(key, value, (a,b) -> a + ", " + b);
      }
    } while (status >= 100 && status < 200);
    String encoding = fields.remove("Transfer-Encoding"), length = fields.get("Content-Length");
    boolean chunked = "chunked".equalsIgnoreCase(encoding);
    if (encoding != null && !chunked || length != null && (chunked || !length.matches("[0-9]{1,18}")))
      throw new IOException("invalid HTTP framing");
    boolean none = method.equals("HEAD") || status == 204 || status == 304;
    String ce = fields.get("Content-Encoding");
    boolean gzip = !none && ce != null && ce.strip().matches("(?i)(x-)?gzip");
    if (gzip) {
      fields.remove("Content-Encoding");
      fields.remove("Content-Length");
    }
    InputStream raw = new FilterInputStream(in) {
      long remaining = none ? 0 : chunked ? 0 : length == null ? -1 : Long.parseLong(length);
      boolean ended = none, first = true;
      @Override public int read() throws IOException {
        byte[] one = new byte[1];
        return read(one, 0, 1) < 0 ? -1 : one[0] & 255;
      }
      @Override public int read(byte[] bytes, int off, int size) throws IOException {
        if (size == 0) return 0;
        if (ended) return -1;
        if (chunked && remaining == 0) {
          if (!first && !line(in, 2).isEmpty()) throw new IOException("invalid HTTP chunk");
          first = false;
          String n = line(in, 4096).split(";", 2)[0];
          if (!n.matches("[0-9a-fA-F]{1,15}")) throw new IOException("invalid HTTP chunk size");
          remaining = Long.parseLong(n, 16);
        }
        if (remaining == 0) { ended = true; return -1; }
        int count = in.read(bytes, off, remaining < 0 ? size : (int) Math.min(size, remaining));
        if (remaining > 0) {
          if (count < 0) throw new EOFException();
          remaining -= count;
        }
        return count;
      }
      @Override public void close() throws IOException {
        try { super.close(); }
        finally { if (socket != null) socket.close(); }
      }
    };
    return new Response(status, reason, fields, gzip ? new LazyGzip(raw) : raw);
  }

  /** Defers GZIPInputStream header read until first byte arrives (needed for slow/SSE gzip streams). */
  private static final class LazyGzip extends InputStream {
    private final PushbackInputStream raw;
    private InputStream decoded;
    LazyGzip(InputStream in) { raw = new PushbackInputStream(in); }
    private InputStream stream() throws IOException {
      if (decoded == null) {
        int first = raw.read();
        if (first >= 0) raw.unread(first);
        decoded = first < 0 ? raw : new GZIPInputStream(raw, 1 << 13);
      }
      return decoded;
    }
    @Override public int read() throws IOException { return stream().read(); }
    @Override public int read(byte[] b, int off, int len) throws IOException { return len == 0 ? 0 : stream().read(b, off, len); }
    @Override public void close() throws IOException { (decoded == null ? raw : decoded).close(); }
  }

  private static final Pattern URI_PARTS = Pattern.compile("^(?:([a-zA-Z][a-zA-Z0-9+.-]*):)?(?://([^/?#]*))?([^?#]*)(\\?[^#]*)?(#.*)?$");

  static String redirectTarget(String requestUrl, Response r) {
    if (r.status != 301 && r.status != 302 && r.status != 303 && r.status != 307 && r.status != 308) return null;
    String location = r.headers.get("Location");
    if (location == null || location.isEmpty()) return null;
    return resolveLocation(requestUrl, location);
  }

  static String resolveLocation(String from, String to) {
    String clean = to.strip().replaceAll("[\t\r\n]", "");
    Matcher base = URI_PARTS.matcher(from), m = URI_PARTS.matcher(clean);
    if (!base.matches() || !m.matches() || base.group(1) == null || base.group(2) == null) return clean;
    if (m.group(1) != null && !(m.group(1).matches("(?i)https?") && m.group(2) != null)) return clean;
    String scheme = (m.group(1) != null ? m.group(1) : base.group(1)).toLowerCase(Locale.ROOT);
    String at = m.group(2), path = m.group(3), query = m.group(4);
    if (at == null) {
      at = base.group(2);
      if (path.isEmpty()) {
        path = base.group(3);
        if (query == null) query = base.group(4);
      } else if (!path.startsWith("/")) {
        path = base.group(3).substring(0, base.group(3).lastIndexOf('/') + 1) + path;
      }
    }
    at = at.substring(at.lastIndexOf('@') + 1).toLowerCase(Locale.ROOT);
    String usual = scheme.equals("https") ? ":443" : ":80";
    if (at.endsWith(usual)) at = at.substring(0, at.length() - usual.length());
    return scheme + "://" + at + straightPath(path) + (query == null ? "" : query) + (m.group(5) == null ? "" : m.group(5));
  }

  private static String straightPath(String path) {
    List<String> all = new ArrayList<>();
    String[] parts = path.split("/", -1);
    for (int i = path.startsWith("/") ? 1 : 0; i < parts.length; i++) {
      boolean last = i + 1 == parts.length, up = parts[i].matches("(?i)(\\.|%2e){2}");
      if (up && !all.isEmpty()) all.remove(all.size() - 1);
      if (up || parts[i].matches("(?i)\\.|%2e")) { if (last) all.add(""); }
      else all.add(parts[i]);
    }
    return "/" + String.join("/", all);
  }
}
