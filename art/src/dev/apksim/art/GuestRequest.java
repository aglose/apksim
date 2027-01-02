package dev.apksim.art;

import dev.apksim.net.HarFile;
import dev.apksim.net.HarFile.Header;
import java.io.IOException;
import java.net.CookieHandler;
import java.net.HttpURLConnection;
import java.net.MalformedURLException;
import java.net.ProtocolException;
import java.net.URI;
import java.net.URISyntaxException;
import java.net.URL;
import java.time.Instant;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.util.*;

/**
 * The requests that one of the app's connections makes: the first and those that its redirects lead to, with the app's
 * CookieHandler asked and told of each, all as by Android's own connection (external/okhttp in android-17.0.0_r1:
 * `HttpEngine.networkRequest`, `receiveHeaders` and `followUpRequest`). So a server is sent the same, and an app stays
 * signed in, whether or not anything listens to its network.
 */
final class GuestRequest {
  private static final DateTimeFormatter DATE = DateTimeFormatter.ofPattern("EEE, dd MMM yyyy HH:mm:ss 'GMT'", Locale.US).withZone(ZoneOffset.UTC);
  static final String ACCEPT = Runtime.version().feature() < 19 ? HarFile.OLD_ACCEPT : HarFile.ACCEPT;
  private static final int MAX_FOLLOW_UPS = 20;
  private final CookieHandler handler; // the one there was when the app opened the connection
  private List<Header> headers = List.of(); // without the kept cookies
  private List<Header> properties = List.of();
  private int followed;
  private ProtocolException tooMany;
  /** The request being made. */
  URL url;
  String method;

  GuestRequest(Vm vm, URL url) {
    this.url = url;
    handler = vm.system.cookies == null ? null : (CookieHandler) vm.bridge.toHost(vm.system.cookies, CookieHandler.class);
  }

  // URLConnection lists a header's values newest first on some JDKs (17), oldest first
  // on others (23 and 24). Check the local implementation once, without opening a connection.
  private static final class Values {
    static final boolean REVERSED;
    static {
      var sample = new java.net.URLConnection(null) { @Override public void connect() {} };
      sample.addRequestProperty("X-Test", "one");
      sample.addRequestProperty("X-Test", "two");
      REVERSED = sample.getRequestProperties().get("X-Test").get(0).equals("two");
    }
  }

  void capture(HttpURLConnection c) {
    List<Header> captured = new ArrayList<>();
    c.getRequestProperties().forEach((k, vs) -> {
      if (k == null || vs == null) return;
      if (vs.size() > 1 && Values.REVERSED) {
        var values = vs.listIterator(vs.size());
        while (values.hasPrevious()) captured.add(new Header(k, values.previous()));
      } else for (String v : vs) captured.add(new Header(k, v));
    });
    properties = List.copyOf(captured);
  }

  String property(String name) {
    String value = null; // the last one, as on a phone and before connecting
    for (Header h : properties) if (h.name().equalsIgnoreCase(name)) value = h.value();
    return value;
  }

  List<Header> first(HttpURLConnection c, byte[] body) throws IOException {
    return first(c, properties, body);
  }

  /** Save the final answer's cookies too. redirect itself handles intermediate answers. */
  List<Header> next(HttpURLConnection c, int status, List<Header> response) throws IOException {
    List<Header> next = c.getInstanceFollowRedirects() ? redirect(status, response) : null;
    if (next == null) answer(response);
    return next;
  }

  /** The first request's headers, from the APP's. BODY is null when the app never asked for the output stream, or when the JDK sends it. */
  List<Header> first(HttpURLConnection c, List<Header> app, byte[] body) throws IOException {
    return first(c, app, body == null ? -1 : body.length, false);
  }

  List<Header> streaming(HttpURLConnection c, long length, boolean chunked) throws IOException {
    return first(c, properties, length, chunked);
  }

  private List<Header> first(HttpURLConnection c, List<Header> app, long length, boolean chunked) throws IOException {
    url = c.getURL();
    followed = 0;
    method = c.getRequestMethod();
    List<Header> sent = new ArrayList<>(app);
    sent.removeIf(h -> frames(h.name()));
    if (chunked || length >= 0) {
      if (!method.equals("PUT")) add(sent, new Header("Content-Type", "application/x-www-form-urlencoded"));
      sent.add(chunked ? new Header("Transfer-Encoding", "chunked") : new Header("Content-Length", String.valueOf(length)));
    }
    if (!c.getUseCaches()) {
      add(sent, new Header("Cache-Control", "no-cache"));
      add(sent, new Header("Pragma", "no-cache"));
    }
    add(sent, new Header("Accept", ACCEPT));
    if (c.getIfModifiedSince() != 0) add(sent, new Header("If-Modified-Since", DATE.format(Instant.ofEpochMilli(c.getIfModifiedSince()))));
    headers = sent;
    return withCookies();
  }

  /**
   * The headers of the request that an answer redirects to, whose address and method are then URL and METHOD, or null when
   * the answer is the app's. It never has a body.
   */
  List<Header> redirect(int status, List<Header> answer) throws IOException {
    boolean safe = method.equals("GET") || method.equals("HEAD");
    if (!(status >= 300 && status <= 303 || (status == 307 || status == 308) && safe)) return null;
    String location = null;
    for (Header h : answer) if (h.name().equalsIgnoreCase("Location")) location = h.value();
    URL next;
    try { next = location == null ? null : new URL(url, location); }
    catch (MalformedURLException e) { next = null; }
    // Never from HTTP to HTTPS or back.
    if (next == null || !next.getProtocol().equalsIgnoreCase(url.getProtocol())) return null;
    if (++followed > MAX_FOLLOW_UPS) {
      tooMany = new ProtocolException("Too many follow-up requests: " + followed);
      return null;
    }
    answer(answer);
    if (!safe && !method.equals("TRACE")) {
      method = "GET";
      headers.removeIf(h -> frames(h.name()) || h.name().equalsIgnoreCase("Content-Type"));
    }
    if (!next.getHost().equalsIgnoreCase(url.getHost()) || port(next) != port(url)) headers.removeIf(h -> h.name().equalsIgnoreCase("Authorization"));
    url = next;
    return withCookies();
  }

  /** Once there is an answer: a redirect too many is thrown once, and is then the app's answer. */
  void tooMany() throws ProtocolException {
    ProtocolException e = tooMany;
    tooMany = null;
    if (e != null) throw e;
  }

  private static int port(URL url) { return url.getPort() > 0 ? url.getPort() : url.getDefaultPort(); }

  /** How the body is framed is the connection's to say: an announced one that is not sent leaves the server waiting. */
  static boolean frames(String name) { return name.equalsIgnoreCase("Content-Length") || name.equalsIgnoreCase("Transfer-Encoding"); }

  private static void add(List<Header> headers, Header h) {
    for (Header set : headers) if (set.name().equalsIgnoreCase(h.name())) return;
    headers.add(h);
  }

  /** The kept cookies are a header of their own beside the app's. */
  private List<Header> withCookies() throws IOException {
    List<Header> sent = new ArrayList<>(headers);
    URI uri = handler == null ? null : uri(url);
    if (uri != null) for (var kept : handler.get(uri, multimap(headers, null)).entrySet())
      if ("Cookie".equalsIgnoreCase(kept.getKey()) && kept.getValue() != null && !kept.getValue().isEmpty())
        sent.add(new Header("Cookie", String.join("; ", kept.getValue())));
    return List.copyOf(sent);
  }

  /** The answer to the last request. */
  void answer(List<Header> headers) throws IOException {
    URI uri = handler == null ? null : uri(url);
    if (uri != null) handler.put(uri, multimap(headers, null));
  }

  /** HEADERS as Android's OkHeaders.toMultimap has them: names in any case, and under null the STATUS line unless it is null. */
  static Map<String, List<String>> multimap(List<Header> headers, String status) {
    Map<String, List<String>> all = new TreeMap<>(Comparator.nullsFirst(String.CASE_INSENSITIVE_ORDER));
    for (Header h : headers) all.computeIfAbsent(h.name(), k -> new ArrayList<>()).add(h.value());
    if (status != null) all.put(null, List.of(status));
    all.replaceAll((k, v) -> List.copyOf(v));
    return Collections.unmodifiableMap(all);
  }

  static URI uri(URL url) {
    try { return url.toURI(); } catch (URISyntaxException e) {
      // A query may hold characters that a URI has to quote.
      try { return new URI(url.getProtocol(), url.getAuthority(), url.getPath(), url.getQuery(), null); }
      catch (URISyntaxException bad) { return null; }
    }
  }
}
