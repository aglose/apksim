package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.webview.BrowserProvider;
import dev.apksim.webview.Mac;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.Socket;
import java.net.URI;
import java.time.ZonedDateTime;
import java.time.format.DateTimeFormatter;
import java.time.format.DateTimeParseException;
import java.util.Base64;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Page favicon discovery, fetching, caching, and delivery for ART WebView.
 * Discovers head {@code <link rel=icon>} entries (last first, up to 16) or falls back to {@code /favicon.ico},
 * for an app with an {@code onReceivedIcon} of its own (one in a {@code data:} address is there for any),
 * delivers decoded guest Bitmaps to {@code WebChromeClient.onReceivedIcon}, and respects mixed-content,
 * {@code blockNetworkLoads}, 404 suppression, and explicit {@code Cache-Control: public, max-age=...} caching.
 */
final class WebIcons {
  private static final int MOST = 4 << 20;
  private static final int MAX_PIXELS = 1024 * 1024;
  private static final int MAX_CACHE_ENTRIES = 16;
  private static final int MAX_CACHE_BYTES = 256 * 1024;

  private static final String LINKS = """
      (() => {
        const links = document.head?.children, seen = new Set();
        for (let i = (links?.length || 0) - 1; i >= 0 && seen.size < 16; i--) {
          const e = links[i];
          if (e.localName === 'link' && /(^|\\s)icon(\\s|$)/i.test(e.rel) && e.getAttribute('href')
              && (!e.media || matchMedia(e.media).matches)) seen.add(e.href);
        }
        const l = [...seen];
        return [location.protocol].concat(l.length || !/^https?:$/.test(location.protocol) ? l : [new URL('/favicon.ico', location.href).href]).join('\\n');
      })()""";

  private final Web view;
  private final Set<String> missing = new HashSet<>();
  private final Set<Socket> open = ConcurrentHashMap.newKeySet();
  private volatile int page;

  private record Key(String url, String agent, int generation) {}
  private record Saved(Obj icon, long until) {}
  private final LinkedHashMap<Key, Saved> saved = new LinkedHashMap<>(16, 0.75f, true);
  private int generation;

  WebIcons(Web view) {
    this.view = view;
  }

  void clear() {
    generation++;
    saved.clear();
    missing.clear();
  }

  void left() {
    page++;
    for (Socket s : open) {
      WebRequests.pool.execute(() -> {
        try { s.close(); } catch (IOException ignored) {}
      });
    }
  }

  void finished(BrowserProvider.Page browser) {
    if (browser == null || view.isDestroyed()) return;
    int of = page;
    String userAgent = view.userAgent();
    boolean blocked = view.blockNetworkLoads();
    boolean mixed = view.mixedContentMode() != 1; // MIXED_CONTENT_NEVER_ALLOW == 1
    int cacheMode = view.cacheMode();
    browser.evaluate(LINKS, true, said -> view.vm.framework.loopers.postMain(() -> {
      if (of != page || view.isDestroyed() || said == null) return;
      String links = unquoteJsonString(said);
      if (links == null || links.isEmpty()) return;
      String[] all = links.split("\n");
      if (all.length < 2) return;
      // A request nobody waits for would still be one that the app hears of, and its server.
      boolean allowHttpFetch = view.takesIcons() && (view.asks() || Mac.artTasks() && Mac.online());
      for (int i = 1; i < all.length && i <= 16; i++) {
        String iconUrl = all[i];
        if (iconUrl.regionMatches(true, 0, "data:", 0, 5)) {
          WebRequests.pool.execute(() -> inside(of, iconUrl));
          continue;
        }
        if (!allowHttpFetch) continue;
        if (!iconUrl.matches("(?i)https?://.*") || missing.contains(iconUrl)) continue;
        boolean secure = all[0].equals("https:") && !mixed;
        if (secure && plain(iconUrl)) continue;
        Key key = new Key(iconUrl, userAgent, generation);
        boolean cache = !blocked && cacheMode != 2 // LOAD_NO_CACHE == 2
            && iconUrl.length() <= 4096 && userAgent != null && userAgent.length() <= 4096 && !hasUserInfo(iconUrl);
        if (cache && reuse(key)) {
          if (of != page) return;
          continue;
        }
        if (!cache) saved.remove(key);
        Map<String, String> headers = new LinkedHashMap<>();
        headers.put("Accept", "image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8");
        if (userAgent != null) headers.put("User-Agent", userAgent);
        WebRequests.pool.execute(() -> fetch(of, iconUrl, headers, blocked, secure, cache ? key : null));
      }
    }));
  }

  private boolean reuse(Key key) {
    Saved hit = saved.get(key);
    if (hit == null) return false;
    if (System.nanoTime() - hit.until < 0 && !isRecycled(hit.icon)) {
      view.icon(hit.icon);
      return true;
    }
    saved.remove(key);
    return false;
  }

  private boolean isRecycled(Obj icon) {
    try { return (int) view.vm.call(icon, "isRecycled", "()Z") != 0; }
    catch (Throwable ignored) { return true; }
  }

  private void fetch(int of, String url, Map<String, String> headers, boolean blocked, boolean secure, Key key) {
    long since = System.nanoTime();
    if (of != page || view.isDestroyed()) return;
    try {
      if (view.asks()) {
        Obj r = view.intercept(url, "GET", headers, false, true);
        if (r != null) {
          WebRequests.Answer a = WebRequests.answer(view.vm, r);
          if (a.body != null) try (InputStream in = a.body) {
            if (a.status >= 400) {
              String mime = headerValue(a.headers, "Content-Type").split(";", 2)[0].strip();
              refused(of, url, a.status, a.reason, mime, a.headers);
            } else {
              show(of, in, null, null);  // the app is asked again for the next page
            }
          }
          return;
        }
      } else {
        view.leaves(url);
      }
      if (blocked || !view.internet()) {
        then(of, () -> view.failedPart(url, "GET", blocked ? WebErrors.BLOCKED : WebErrors.OFFLINE));
        return;
      }
      String current = url;
      for (int led = 0; led <= 20; led++) {
        if (of != page || view.isDestroyed()) return;
        Socket[] tracked = new Socket[1];
        boolean[] setsCookie = new boolean[1];
        try (WebTransport.Response resp = view.vm.webTransport.fetch(view.vm, view.profileId(), current, "GET", headers, null, null,
            cookie -> setsCookie[0] = true, s -> { tracked[0] = s; open.add(s); })) {
          String location = headerValue(resp.headers(), "Location");
          if (!location.isEmpty() && (resp.status() == 301 || resp.status() == 302 || resp.status() == 303
              || resp.status() == 307 || resp.status() == 308)) {
            String next = resolveUrl(current, location);
            if (next != null && next.matches("(?i)https?://.*")) {
              if (secure && plain(next)) return;
              current = next;
              continue;
            }
          }
          if (resp.status() < 400) {
            show(of, resp.body(), key, led == 0 && resp.status() == 200 && !setsCookie[0] ? resp.headers() : null);
            return;
          }
          String mime = headerValue(resp.headers(), "Content-Type").split(";", 2)[0].strip();
          refused(of, url, resp.status(), Web.reason(resp.status()), mime, resp.headers());
          return;
        } finally {
          if (tracked[0] != null) open.remove(tracked[0]);
        }
      }
    } catch (IOException e) {
      then(of, () -> view.failedPart(url, "GET", WebErrors.of("NSURLErrorDomain", -1005, url, view.vm.webTransport, since)));
    } catch (RuntimeException e) {
      System.err.println("[apksim] webview: icon " + url + ": " + e);
    }
  }

  private void inside(int of, String url) {
    if (of != page || url.length() > MOST * 2) return;
    int comma = url.indexOf(',');
    if (comma < 0 || !url.substring(0, comma).toLowerCase(Locale.ROOT).endsWith(";base64")) return;
    try {
      String payload = Web.decode(url.substring(comma + 1));
      byte[] bytes = Base64.getMimeDecoder().decode(payload);
      show(of, new ByteArrayInputStream(bytes), null, null);
    } catch (IOException | IllegalArgumentException ignored) {}
  }

  private void show(int of, InputStream in, Key key, Map<String, String> headers) throws IOException {
    long ttl = key == null ? 0 : lifetime(headers);
    long until = System.nanoTime() + ttl;
    byte[] all = in.readNBytes(MOST + 1);
    if (of != page || all.length == 0 || all.length > MOST) return;
    Images.Info info;
    try {
      info = Images.info(new ByteArrayInputStream(all));
    } catch (IOException | Images.Bad e) {
      return;
    }
    if (info == null || info.width() <= 0 || info.height() <= 0
        || (long) info.width() * info.height() > MAX_PIXELS) return;
    then(of, () -> {
      Obj icon = Bitmaps.resource(view.vm, all, 0);
      if (icon == null) return;
      if (ttl > 0 && key.generation == generation) {
        int bytes = (int) view.vm.call(icon, "getAllocationByteCount", "()I");
        if (bytes <= MAX_CACHE_BYTES) {
          saved.put(key, new Saved(icon, until));
          if (saved.size() > MAX_CACHE_ENTRIES) {
            var it = saved.entrySet().iterator();
            if (it.hasNext()) { it.next(); it.remove(); }
          }
        }
      }
      view.icon(icon);
    });
  }

  private void refused(int of, String url, int status, String reason, String type, Map<String, String> headers) {
    then(of, () -> {
      if (status == 404) missing.add(url);
      view.iconRefused(url, status, reason, type, headers);
    });
  }

  private void then(int of, Runnable r) {
    view.vm.framework.loopers.postMain(() -> {
      if (of == page && !view.isDestroyed()) r.run();
    });
  }

  private static boolean plain(String url) { return url.regionMatches(true, 0, "http:", 0, 5); }

  private static boolean hasUserInfo(String url) {
    try { return URI.create(url).getUserInfo() != null; }
    catch (IllegalArgumentException e) { return true; }
  }

  private static String resolveUrl(String base, String to) {
    try { return URI.create(base).resolve(to).toString(); }
    catch (IllegalArgumentException e) { return null; }
  }

  private static String headerValue(Map<String, String> headers, String name) {
    if (headers == null) return "";
    for (var e : headers.entrySet()) {
      if (e.getKey() != null && e.getKey().equalsIgnoreCase(name) && e.getValue() != null) return e.getValue();
    }
    return "";
  }

  static long lifetime(Map<String, String> headers) {
    if (headers == null) return 0;
    Set<String> seen = new HashSet<>();
    for (var e : headers.entrySet()) {
      String name = e.getKey();
      if (name == null || e.getValue() == null || !seen.add(name.toLowerCase(Locale.ROOT))) return 0;
      if ("Vary".equalsIgnoreCase(name) || "Set-Cookie".equalsIgnoreCase(name) || "Pragma".equalsIgnoreCase(name)) return 0;
    }
    boolean shared = false;
    long seconds = -1;
    try {
      String cc = headerValue(headers, "Cache-Control");
      if (cc.isEmpty()) return 0;
      for (String part : cc.split(",")) {
        String rule = part.strip().toLowerCase(Locale.ROOT);
        if (rule.equals("public")) shared = true;
        else if (rule.startsWith("max-age=") && seconds == -1 && rule.substring(8).matches("[0-9]+"))
          seconds = Long.parseLong(rule.substring(8));
        else return 0;
      }
      if (!shared || seconds <= 0) return 0;
      String age = headerValue(headers, "Age"), date = headerValue(headers, "Date");
      long used = age.isEmpty() ? 0 : Long.parseLong(age);
      if (used < 0 || used >= seconds) return 0;
      long left = Math.min(300, seconds - used) * 1000;
      if (!date.isEmpty()) {
        long sent = ZonedDateTime.parse(date, DateTimeFormatter.RFC_1123_DATE_TIME).toInstant().toEpochMilli();
        long elapsed = Math.max(0, System.currentTimeMillis() - sent);
        left = Math.min(left, Math.multiplyExact(seconds, 1000) - elapsed);
      }
      return Math.max(0, left) * 1_000_000L;
    } catch (NumberFormatException | DateTimeParseException | ArithmeticException e) {
      return 0;
    }
  }

  private static String unquoteJsonString(String json) {
    String s = json.trim();
    if (s.length() < 2 || s.charAt(0) != '"' || s.charAt(s.length() - 1) != '"') return null;
    StringBuilder out = new StringBuilder(s.length());
    for (int i = 1; i < s.length() - 1; i++) {
      char c = s.charAt(i);
      if (c != '\\') { out.append(c); continue; }
      if (++i >= s.length() - 1) break;
      char esc = s.charAt(i);
      switch (esc) {
        case '"', '\\', '/' -> out.append(esc);
        case 'b' -> out.append('\b');
        case 'f' -> out.append('\f');
        case 'n' -> out.append('\n');
        case 'r' -> out.append('\r');
        case 't' -> out.append('\t');
        case 'u' -> {
          if (i + 4 < s.length() - 1) {
            try {
              out.append((char) Integer.parseInt(s.substring(i + 1, i + 5), 16));
              i += 4;
            } catch (NumberFormatException ignored) {}
          }
        }
        default -> out.append(esc);
      }
    }
    return out.toString();
  }
}
