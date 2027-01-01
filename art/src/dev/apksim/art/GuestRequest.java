package dev.apksim.art;

import dev.apksim.net.HarFile;
import dev.apksim.net.HarFile.Header;
import java.io.IOException;
import java.net.CookieHandler;
import java.net.HttpURLConnection;
import java.net.URI;
import java.net.URISyntaxException;
import java.net.URL;
import java.time.Instant;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.util.*;

/**
 * The headers of a connection whose request apksim writes itself: what the JDK's own HttpURLConnection adds to the app's,
 * and the app's CookieHandler, asked and told as by that one. So a server is sent the same, and an app stays signed in,
 * whether or not anything listens to its network.
 */
final class GuestRequest {
  private static final DateTimeFormatter DATE = DateTimeFormatter.ofPattern("EEE, dd MMM yyyy HH:mm:ss 'GMT'", Locale.US).withZone(ZoneOffset.UTC);
  static final String ACCEPT = Runtime.version().feature() < 19 ? HarFile.OLD_ACCEPT : HarFile.ACCEPT;
  private final CookieHandler handler = CookieHandler.getDefault(); // the one there was when the app opened the connection
  private String own; // what the app itself put in the Cookie header
  private boolean asked;
  private URL at;
  private final List<Header> every = new ArrayList<>(); // what each request has unless the app set it, redirects included

  /** The first request's headers, from the APP's. BODY is null when the app never asked for the output stream. */
  List<Header> first(HttpURLConnection c, List<Header> app, byte[] body) throws IOException {
    if (!c.getUseCaches()) {
      every.add(new Header("Cache-Control", "no-cache"));
      every.add(new Header("Pragma", "no-cache"));
    }
    every.add(new Header("Accept", ACCEPT));
    if (c.getIfModifiedSince() != 0) every.add(new Header("If-Modified-Since", DATE.format(Instant.ofEpochMilli(c.getIfModifiedSince()))));
    List<Header> sent = new ArrayList<>(app);
    // How the body is framed is the connection's to say: an announced one that is not sent leaves the server waiting.
    sent.removeIf(h -> h.name().equalsIgnoreCase("Content-Length") || h.name().equalsIgnoreCase("Transfer-Encoding"));
    if (body != null) {
      if (!c.getRequestMethod().equals("PUT")) add(sent, new Header("Content-Type", "application/x-www-form-urlencoded"));
      sent.add(new Header("Content-Length", String.valueOf(body.length)));
    }
    return next(c.getURL(), sent);
  }

  private static void add(List<Header> headers, Header h) {
    for (Header set : headers) if (set.name().equalsIgnoreCase(h.name())) return;
    headers.add(h);
  }

  /** The headers to send to URL: APP's with what every request has, and the cookies kept for it before the app's own. */
  List<Header> next(URL url, List<Header> app) throws IOException {
    at = url;
    List<Header> sent = new ArrayList<>(app);
    for (Header h : every) add(sent, h);
    if (handler == null) return List.copyOf(sent);
    List<Header> out = new ArrayList<>();
    List<String> cookies = new ArrayList<>();
    Map<String, List<String>> shown = new LinkedHashMap<>();
    for (Header h : sent) {
      if (h.name().equalsIgnoreCase("Cookie")) { cookies.add(h.value()); continue; }
      out.add(h);
      if (!h.name().equalsIgnoreCase("Authorization") && !h.name().equalsIgnoreCase("Proxy-Authorization"))
        shown.computeIfAbsent(h.name(), k -> new ArrayList<>()).add(h.value());
    }
    if (!asked && !cookies.isEmpty()) own = String.join("; ", cookies);
    asked = true;
    URI uri = uri(url);
    String value = own;
    if (uri != null) for (var kept : handler.get(uri, shown).entrySet()) {
      if (!"Cookie".equalsIgnoreCase(kept.getKey()) || kept.getValue() == null || kept.getValue().isEmpty()) continue;
      value = String.join("; ", kept.getValue()) + (own == null ? "" : ";" + own);
    }
    if (value != null) out.add(new Header("Cookie", value));
    return List.copyOf(out);
  }

  /** The answer to the last request. */
  void answer(List<Header> headers) throws IOException {
    URI uri = handler == null ? null : uri(at);
    if (uri == null) return;
    Map<String, List<String>> all = new LinkedHashMap<>();
    for (Header h : headers) all.computeIfAbsent(h.name(), k -> new ArrayList<>()).add(h.value());
    handler.put(uri, all);
  }

  /** A redirect to another host or port: what the app wrote for the first is not for that one. */
  void forget() { own = null; }

  private static URI uri(URL url) {
    try { return url.toURI(); } catch (URISyntaxException e) {
      // A query may hold characters that a URI has to quote.
      try { return new URI(url.getProtocol(), url.getAuthority(), url.getPath(), url.getQuery(), null); }
      catch (URISyntaxException bad) { return null; }
    }
  }
}
