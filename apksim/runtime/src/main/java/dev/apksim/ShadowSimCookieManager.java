package dev.apksim;

import android.app.Application;
import android.webkit.CookieManager;
import android.webkit.ValueCallback;
import android.webkit.WebView;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.time.DateTimeException;
import java.time.ZoneOffset;
import java.time.ZonedDateTime;
import java.util.ArrayList;
import java.util.Base64;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.WeakHashMap;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.Resetter;
import org.robolectric.shadows.ShadowCookieManager;

/**
 * Replaces Robolectric's RoboCookieManager with an RFC 6265-compliant CookieManager that defaults acceptCookie() to
 * true, enforces Domain and Path attributes, reports accurately whether removeAllCookies/removeSessionCookies removed
 * anything, and keeps cookies in the app's data directory: on flush(), once a web page has loaded, and as the app ends.
 *
 * <p>Pages on a Mac ({@link Pages}) have WebKit's cookies, and those are the same as the ones here: from the app's first
 * web page on, what is changed here is changed there too, and what is read here is read from there first.
 */
@Implements(CookieManager.class)
public class ShadowSimCookieManager extends ShadowCookieManager {
  private static SimCookieManager instance;
  private static List<SimCookieManager> named;

  private static String namedFile(UUID file) {
    return "apksim-cookies-" + file + ".tsv";
  }

  /** A separate jar for each loaded AndroidX profile. The app can supply a name but never a path. */
  public static synchronized CookieManager named(UUID file) {
    SimCookieManager m = new SimCookieManager(namedFile(file));
    m.load();
    if (named == null) named = new ArrayList<>();
    named.add(m);
    SlotDevice.cookies = ShadowSimCookieManager::flushAll;
    return m;
  }

  public static void deleteNamed(UUID file) {
    try {
      Files.deleteIfExists(RuntimeEnvironment.getApplication().getDataDir().toPath().resolve(namedFile(file)));
    } catch (IOException e) {
      System.err.println("[apksim] webview: could not remove the deleted profile's cookies: " + e);
    }
  }

  private static void flushAll() {
    List<SimCookieManager> others;
    synchronized (ShadowSimCookieManager.class) {
      others = named == null ? List.of() : List.copyOf(named);
    }
    pageLoaded();
    for (SimCookieManager m : others) m.flush();
  }

  @Implementation
  protected static synchronized CookieManager getInstance() {
    if (instance == null) {
      instance = new SimCookieManager("apksim-cookies.tsv");
      instance.load();
      SlotDevice.cookies = ShadowSimCookieManager::flushAll;
    }
    return instance;
  }

  @Resetter
  public static synchronized void reset() {
    instance = null;
    named = null;
    ShadowCookieManager.resetCookies();
  }

  /** The cookies web pages have. Every call but {@link #all} only queues, in order with the loads of pages. */
  public interface Pages {
    /** False if WebKit has no such cookie (one without a name, say): it is then for the app alone. */
    boolean set(Cookie c);

    void delete(Cookie c);

    /** Whether pages may have cookies. */
    void accept(boolean accept);

    /** What was set before this is there now: {@link #all} answers from here on. */
    void filled();

    /** Null: not filled yet, or no answer in time. */
    All all();

    /** `lost`: those of before are no longer there, and what is has come since. */
    record All(List<Cookie> cookies, boolean lost) {}
  }

  /** Before a web page loads: it finds the app's cookies. Again for the first page after a test's reset. */
  public static void share(CookieManager manager, Pages with) {
    SimCookieManager m = (SimCookieManager) (manager == null ? getInstance() : manager);
    synchronized (m.store) {
      m.pages = with;
      m.fill();
    }
  }

  /** A web page has loaded, or the app ends: its cookies are to last if the app never asks for them. Waits for WebKit. */
  public static void pageLoaded() {
    SimCookieManager m;
    synchronized (ShadowSimCookieManager.class) {
      m = instance;
    }
    if (m != null) m.flush();
  }

  /** A cookie; {@code expiresAt} is {@link #SESSION} for one without a date, else epoch milliseconds. */
  public record Cookie(String name, String value, String domain, boolean hostOnly, String path, boolean secure, boolean httpOnly,
      String sameSite, long expiresAt) {
    public static final long SESSION = Long.MIN_VALUE;

    boolean isExpired(long now) {
      return expiresAt != SESSION && expiresAt <= now;
    }

    String headerPair() {
      return name.isEmpty() ? value : name + "=" + value;
    }

    /** One replaces the other. */
    boolean replaces(Cookie c) {
      return name.equals(c.name) && domain.equals(c.domain()) && hostOnly == c.hostOnly && path.equals(c.path);
    }
  }

  private static final class SimCookieManager extends android.webkit.RoboCookieManager {
    private static final long SESSION = Cookie.SESSION;
    private final String fileName;
    private Pages pages;

    SimCookieManager(String fileName) {
      this.fileName = fileName;
    }

    private static final String[] MONTHS = {
        "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"
    };

    /** All cookies in the order they were made; while pages have them too ({@link #shared}), as of the last look at theirs. */
    private final List<Cookie> store = new ArrayList<>();
    /** Those WebKit would not have. */
    private final List<Cookie> notInPages = new ArrayList<>();
    /** What the file has. */
    private List<String> saved = List.of();
    /** Whether pages have these cookies: from {@link #fill} on, but not while the app accepts none. */
    private boolean shared;
    /** What pages were last told of {@link #accept}; null: they have not been given anything. */
    private Boolean told;
    private final Map<WebView, Boolean> thirdParty = Collections.synchronizedMap(new WeakHashMap<>());
    private volatile boolean accept = true;
    private volatile boolean allowFileScheme = false;

    private static final class ParsedUrl {
      final String scheme;
      final String host;
      final String path;

      ParsedUrl(String scheme, String host, String path) {
        this.scheme = scheme;
        this.host = host;
        this.path = path;
      }
    }

    @Override
    public void setAcceptCookie(boolean accept) {
      synchronized (store) {
        if (this.accept == accept) return;
        if (!accept) look();
        this.accept = accept;
        if (pages != null) fill();
      }
    }

    /**
     * Gives pages the cookies there are. An app that accepts none has them to itself (pages send none and cannot set any, as in
     * Chromium), so then pages get none.
     */
    void fill() {
      synchronized (store) {
        if (told != null && told == accept) return;
        told = accept;
        Pages p = pages;
        if (accept) {
          p.accept(true);
          purgeExpiredLocked(System.currentTimeMillis());
          notInPages.clear();
          for (Cookie c : store) give(p, c);
          p.filled();
        } else {
          for (Cookie c : store) p.delete(c);
          p.accept(false);
        }
        shared = accept;
      }
    }

    private void give(Pages p, Cookie c) {
      if (!p.set(c)) notInPages.add(c);
    }

    /** Takes over what pages have set, changed and removed. */
    private void look() {
      if (!shared) return;
      Pages.All theirs = pages.all();
      if (theirs == null) return;
      if (theirs.lost()) {
        store.removeIf(c -> theirs.cookies().stream().anyMatch(c::replaces));
        store.addAll(theirs.cookies());
        told = null;
        fill();
        return;
      }
      List<Cookie> left = new ArrayList<>(theirs.cookies());
      List<Cookie> now = new ArrayList<>();
      for (Cookie c : store) {
        int at = 0;
        while (at < left.size() && !left.get(at).replaces(c)) at++;
        if (at < left.size()) now.add(left.remove(at));
        else if (notInPages.contains(c)) now.add(c);
      }
      now.addAll(left);
      store.clear();
      store.addAll(now);
    }

    private void remove(java.util.function.Predicate<Cookie> which) {
      for (Cookie c : List.copyOf(store)) {
        if (!which.test(c)) continue;
        store.remove(c);
        if (!notInPages.remove(c) && shared) pages.delete(c);
      }
    }

    /** Chromium's: to the Looper of the thread that asks, after the call, never within it. */
    private static java.util.function.Consumer<Boolean> later(ValueCallback<Boolean> callback) {
      if (callback == null) return r -> {};
      android.os.Looper looper = android.os.Looper.myLooper();
      if (looper == null) throw new IllegalStateException("new CookieManager.Callback must be created on a thread with a running Looper");
      return r -> new android.os.Handler(looper).post(() -> callback.onReceiveValue(r));
    }

    @Override
    public boolean acceptCookie() {
      return accept;
    }

    @Override
    public void setAcceptThirdPartyCookies(WebView webview, boolean accept) {
      if (webview != null) thirdParty.put(webview, accept);
    }

    @Override
    public boolean acceptThirdPartyCookies(WebView webview) {
      Boolean v = webview == null ? null : thirdParty.get(webview);
      return v != null && v;
    }

    @Override
    public void setCookie(String url, String value) {
      setCookie(url, value, null);
    }

    @Override
    public void setCookie(String url, String value, ValueCallback<Boolean> callback) {
      java.util.function.Consumer<Boolean> done = later(callback);
      done.accept(storeCookie(url, value));
    }

    private boolean storeCookie(String url, String header) {
      if (url == null || header == null) return false;
      ParsedUrl u = parseUrl(url);
      if (u == null) return false;
      if ("file".equalsIgnoreCase(u.scheme) && !allowFileScheme) return false;

      String[] parts = header.split(";");
      String first = parts[0].trim();
      if (first.isEmpty()) return false;
      String name;
      String value;
      int eq = first.indexOf('=');
      if (eq < 0) {
        name = "";
        value = first;
      } else {
        name = first.substring(0, eq).trim();
        value = first.substring(eq + 1).trim();
      }
      if (name.isEmpty() && value.isEmpty()) return false;
      if ((name + value).getBytes(StandardCharsets.UTF_8).length > 4096) return false;

      long now = System.currentTimeMillis();
      String domainAttr = null;
      String pathAttr = null;
      boolean secure = false;
      boolean httpOnly = false;
      String sameSite = "";
      boolean hasMaxAge = false;
      long maxAgeExpires = SESSION;
      long expiresAttr = SESSION;

      for (int i = 1; i < parts.length; i++) {
        String attr = parts[i].trim();
        if (attr.isEmpty()) continue;
        int aeq = attr.indexOf('=');
        String attrName = (aeq < 0 ? attr : attr.substring(0, aeq)).trim().toLowerCase(Locale.ROOT);
        String attrVal = aeq < 0 ? "" : attr.substring(aeq + 1).trim();
        switch (attrName) {
          case "domain" -> {
            if (!attrVal.isEmpty()) domainAttr = attrVal;
          }
          case "path" -> {
            if (attrVal.startsWith("/")) pathAttr = attrVal;
          }
          case "secure" -> secure = true;
          case "httponly" -> httpOnly = true;
          case "samesite" -> sameSite = switch (attrVal.toLowerCase(Locale.ROOT)) {
            case "strict" -> "strict";
            case "lax" -> "lax";
            default -> "";  // "none" is what WebKit takes a cookie for that does not say
          };
          case "max-age" -> {
            Long secs = parseMaxAge(attrVal);
            if (secs != null) {
              hasMaxAge = true;
              if (secs <= 0) {
                maxAgeExpires = 0L;
              } else {
                long delta = secs > (Long.MAX_VALUE - now) / 1000L ? Long.MAX_VALUE - now : secs * 1000L;
                maxAgeExpires = now + delta;
              }
            }
          }
          case "expires" -> {
            Long parsed = parseExpires(attrVal);
            if (parsed != null) expiresAttr = parsed;
          }
          default -> {}
        }
      }

      if (secure && u.scheme.equals("http") && !isThisMachine(u.host) && PermissionGuards.targetSdk() >= 30) return false;

      String domain;
      boolean hostOnly;
      if (domainAttr != null) {
        String d = domainAttr.startsWith(".") ? domainAttr.substring(1) : domainAttr;
        d = d.toLowerCase(Locale.ROOT);
        if (d.isEmpty() || !domainMatches(u.host, d)) return false;
        domain = d;
        hostOnly = false;
      } else {
        domain = u.host;
        hostOnly = true;
      }

      String path = pathAttr != null ? pathAttr : defaultPath(u.path);
      long expiresAt = hasMaxAge ? maxAgeExpires : expiresAttr;
      Cookie cookie = new Cookie(name, value, domain, hostOnly, path, secure, httpOnly, sameSite, expiresAt);

      synchronized (store) {
        purgeExpiredLocked(now);
        if (cookie.isExpired(now)) {
          look();  // a page may have set it since
          remove(cookie::replaces);
        } else {
          store.removeIf(cookie::replaces);
          notInPages.removeIf(cookie::replaces);
          store.add(cookie);
          if (shared) give(pages, cookie);
        }
      }
      return true;
    }

    @Override
    public String getCookie(String url) {
      return getCookie(url, false);
    }

    @Override
    public String getCookie(String url, boolean privateBrowsing) {
      if (url == null) return null;
      ParsedUrl u = parseUrl(url);
      if (u == null) return null;
      boolean safe = u.scheme.equals("https") || isThisMachine(u.host);
      long now = System.currentTimeMillis();
      List<Cookie> matched = new ArrayList<>();
      synchronized (store) {
        look();
        purgeExpiredLocked(now);
        for (Cookie c : store) {
          if (c.secure() && !safe) continue;
          if (c.hostOnly() ? !u.host.equals(c.domain()) : !domainMatches(u.host, c.domain())) continue;
          if (!pathMatches(u.path, c.path())) continue;
          matched.add(c);
        }
      }
      if (matched.isEmpty()) return null;
      matched.sort((a, b) -> Integer.compare(b.path().length(), a.path().length()));
      StringBuilder sb = new StringBuilder();
      for (int i = 0; i < matched.size(); i++) {
        if (i > 0) sb.append("; ");
        sb.append(matched.get(i).headerPair());
      }
      return sb.toString();
    }

    @Override
    public void removeSessionCookie() {
      removeSessionCookies(null);
    }

    @Override
    public void removeSessionCookies(ValueCallback<Boolean> callback) {
      java.util.function.Consumer<Boolean> done = later(callback);
      boolean removed;
      long now = System.currentTimeMillis();
      synchronized (store) {
        look();
        purgeExpiredLocked(now);
        int had = store.size();
        remove(c -> c.expiresAt() == SESSION);
        removed = store.size() < had;
        if (removed) write();
      }
      done.accept(removed);
    }

    @Override
    public void removeAllCookie() {
      removeAllCookies(null);
    }

    @Override
    public void removeAllCookies(ValueCallback<Boolean> callback) {
      java.util.function.Consumer<Boolean> done = later(callback);
      boolean removed;
      long now = System.currentTimeMillis();
      synchronized (store) {
        look();
        purgeExpiredLocked(now);
        removed = !store.isEmpty();
        remove(c -> true);
        write();
      }
      done.accept(removed);
    }

    @Override
    public boolean hasCookies() {
      return hasCookies(false);
    }

    @Override
    public boolean hasCookies(boolean privateBrowsing) {
      long now = System.currentTimeMillis();
      synchronized (store) {
        look();
        purgeExpiredLocked(now);
        return !store.isEmpty();
      }
    }

    @Override
    public void removeExpiredCookie() {
      long now = System.currentTimeMillis();
      synchronized (store) {
        purgeExpiredLocked(now);
      }
    }

    @Override
    public void flush() {
      synchronized (store) {
        look();
        purgeExpiredLocked(System.currentTimeMillis());
        write();
      }
    }

    /** Cookies without a date too: Android's WebView has them again after the app was closed. */
    private void write() {
      Path file = storeFile();
      if (file == null) return;
      List<String> lines = new ArrayList<>();
      Base64.Encoder enc = Base64.getEncoder();
      for (Cookie c : store) {
        lines.add(String.join("\t",
            c.domain(),
            c.hostOnly() ? "1" : "0",
            enc.encodeToString(c.path().getBytes(StandardCharsets.UTF_8)),
            c.secure() ? "1" : "0",
            c.httpOnly() ? "1" : "0",
            c.expiresAt() == SESSION ? "session" : Long.toString(c.expiresAt()),
            enc.encodeToString(c.name().getBytes(StandardCharsets.UTF_8)),
            enc.encodeToString(c.value().getBytes(StandardCharsets.UTF_8)),
            c.sameSite()));
      }
      if (lines.equals(saved)) return;
      try {
        if (lines.isEmpty()) {
          Files.deleteIfExists(file);
        } else {
          Path parent = file.getParent();
          if (parent != null) Files.createDirectories(parent);
          Path tmp = file.resolveSibling(fileName + ".tmp");
          Files.write(tmp, lines, StandardCharsets.UTF_8);
          Files.move(tmp, file, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
        }
        saved = lines;
      } catch (IOException ignored) {
      }
    }

    @Override
    protected boolean allowFileSchemeCookiesImpl() {
      return allowFileScheme;
    }

    @Override
    protected void setAcceptFileSchemeCookiesImpl(boolean accept) {
      this.allowFileScheme = accept;
    }

    private void purgeExpiredLocked(long now) {
      store.removeIf(c -> c.isExpired(now));
      notInPages.removeIf(c -> c.isExpired(now));
    }

    private void load() {
      Path file = storeFile();
      if (file == null || !Files.isRegularFile(file)) return;
      long now = System.currentTimeMillis();
      Base64.Decoder dec = Base64.getDecoder();
      try {
        List<String> lines = Files.readAllLines(file, StandardCharsets.UTF_8);
        synchronized (store) {
          saved = lines;
          for (String line : lines) {
            String[] cols = line.split("\t", -1);
            if (cols.length < 8) continue;
            try {
              String domain = cols[0];
              boolean hostOnly = "1".equals(cols[1]);
              String path = new String(dec.decode(cols[2]), StandardCharsets.UTF_8);
              boolean secure = "1".equals(cols[3]);
              boolean httpOnly = "1".equals(cols[4]);
              long expiresAt = cols[5].equals("session") ? SESSION : Long.parseLong(cols[5]);
              String name = new String(dec.decode(cols[6]), StandardCharsets.UTF_8);
              String value = new String(dec.decode(cols[7]), StandardCharsets.UTF_8);
              Cookie c = new Cookie(name, value, domain, hostOnly, path, secure, httpOnly, cols.length > 8 ? cols[8] : "", expiresAt);
              if (!c.isExpired(now)) store.add(c);
            } catch (IllegalArgumentException ignored) {
            }
          }
        }
      } catch (IOException ignored) {
      }
    }

    private Path storeFile() {
      Application app = RuntimeEnvironment.getApplication();
      if (app == null || app.getDataDir() == null) return null;
      return app.getDataDir().toPath().resolve(fileName);
    }

    /** By hand, as pages have addresses java.net.URI does not take: {@code a_b.example.com}, {@code ?state=a|b}. */
    private static ParsedUrl parseUrl(String raw) {
      String s = raw.trim();
      int colon = s.indexOf("://");
      String scheme = colon < 0 ? "http" : s.substring(0, colon).toLowerCase(Locale.ROOT);
      if (!scheme.matches("[a-z][a-z0-9+.-]*")) return null;
      String rest = colon < 0 ? s : s.substring(colon + 3);
      int end = 0;
      while (end < rest.length() && "/?#\\".indexOf(rest.charAt(end)) < 0) end++;
      String host = rest.substring(0, end);
      host = host.substring(host.lastIndexOf('@') + 1);
      int port = host.startsWith("[") ? host.indexOf(']') + 1 : host.indexOf(':');
      if (port > 0 || port == 0 && host.startsWith(":")) {
        if (!host.substring(port).matches("(:[0-9]*)?")) return null;
        host = host.substring(0, port);
      }
      if (host.endsWith(".")) host = host.substring(0, host.length() - 1);  // as WebKit has it
      if (!host.startsWith("[")) {
        if (host.matches(".*[\u00df\u1e9e\u03c2\u200c\u200d].*")) return null;  // java.net.IDN would make another site's name of it (ss for \u00df)
        try {
          host = java.net.IDN.toASCII(host, java.net.IDN.ALLOW_UNASSIGNED);
        } catch (IllegalArgumentException e) {
          return null;
        }
      }
      if (host.isEmpty() ? !scheme.equals("file") : host.matches(".*[\\s<>%^|\"`{}].*")) return null;
      int to = end;
      while (to < rest.length() && "?#".indexOf(rest.charAt(to)) < 0) to++;
      String path = rest.substring(end, to).replace('\\', '/');
      return new ParsedUrl(scheme, host.toLowerCase(Locale.ROOT), path.isEmpty() ? "/" : path);
    }

    private static boolean domainMatches(String requestHost, String cookieDomain) {
      if (requestHost.equals(cookieDomain)) return true;
      if (isIpAddress(requestHost)) return false;
      return requestHost.endsWith("." + cookieDomain);
    }

    /** Chromium trusts it without TLS. */
    private static boolean isThisMachine(String host) {
      return host.equals("localhost") || host.endsWith(".localhost") || host.equals("[::1]") || host.startsWith("127.") && isIpAddress(host);
    }

    private static boolean isIpAddress(String host) {
      if (host.indexOf(':') >= 0) return true; // IPv6
      int dots = 0;
      for (int i = 0; i < host.length(); i++) {
        char c = host.charAt(i);
        if (c == '.') dots++;
        else if (c < '0' || c > '9') return false;
      }
      return dots == 3;
    }

    private static String defaultPath(String requestPath) {
      if (requestPath == null || requestPath.isEmpty() || requestPath.charAt(0) != '/') return "/";
      int lastSlash = requestPath.lastIndexOf('/');
      return lastSlash <= 0 ? "/" : requestPath.substring(0, lastSlash);
    }

    private static boolean pathMatches(String requestPath, String cookiePath) {
      if (requestPath.equals(cookiePath)) return true;
      if (requestPath.startsWith(cookiePath)) {
        if (cookiePath.endsWith("/")) return true;
        return requestPath.charAt(cookiePath.length()) == '/';
      }
      return false;
    }

    private static Long parseMaxAge(String val) {
      if (val.isEmpty()) return null;
      int start = val.charAt(0) == '-' ? 1 : 0;
      if (start == val.length()) return null;
      for (int i = start; i < val.length(); i++) {
        char c = val.charAt(i);
        if (c < '0' || c > '9') return null;
      }
      try {
        return Long.parseLong(val);
      } catch (NumberFormatException e) {
        return val.charAt(0) == '-' ? Long.MIN_VALUE : Long.MAX_VALUE;
      }
    }

    /** RFC 6265 section 5.1.1 cookie-date parser. */
    private static Long parseExpires(String val) {
      if (val.isEmpty()) return null;
      int hour = -1, minute = -1, second = -1;
      int day = -1, month = -1, year = -1;
      int n = val.length();
      int i = 0;
      while (i < n) {
        while (i < n && isDateDelim(val.charAt(i))) i++;
        int start = i;
        while (i < n && !isDateDelim(val.charAt(i))) i++;
        if (start == i) break;
        String tok = val.substring(start, i);
        if (hour < 0 && tok.indexOf(':') > 0) {
          String[] hms = tok.split(":");
          if (hms.length == 3) {
            int h = parseDigits(hms[0], 1, 2);
            int m = parseDigits(hms[1], 1, 2);
            int s = parseDigits(hms[2], 1, 2);
            if (h >= 0 && m >= 0 && s >= 0) {
              hour = h;
              minute = m;
              second = s;
              continue;
            }
          }
        }
        if (day < 0) {
          int d = parseDigits(tok, 1, 2);
          if (d >= 1 && d <= 31) {
            day = d;
            continue;
          }
        }
        if (month < 0 && tok.length() >= 3) {
          String prefix = tok.substring(0, 3).toLowerCase(Locale.ROOT);
          for (int m = 0; m < MONTHS.length; m++) {
            if (MONTHS[m].equals(prefix)) {
              month = m + 1;
              break;
            }
          }
          if (month > 0) continue;
        }
        if (year < 0) {
          int y = parseDigits(tok, 2, 4);
          if (y >= 0 && (tok.length() == 2 || tok.length() == 4)) {
            year = y;
          }
        }
      }
      if (year >= 70 && year <= 99) year += 1900;
      else if (year >= 0 && year <= 69) year += 2000;
      if (day < 1 || day > 31 || year < 1601 || month < 1 || hour < 0 || hour > 23 || minute > 59 || second > 59) {
        return null;
      }
      try {
        return ZonedDateTime.of(year, month, day, hour, minute, second, 0, ZoneOffset.UTC).toInstant().toEpochMilli();
      } catch (DateTimeException e) {
        return null;
      }
    }

    private static boolean isDateDelim(char c) {
      return c == 0x09 || (c >= 0x20 && c <= 0x2F) || (c >= 0x3B && c <= 0x40)
          || (c >= 0x5B && c <= 0x60) || (c >= 0x7B && c <= 0x7E);
    }

    private static int parseDigits(String s, int minLen, int maxLen) {
      if (s.length() < minLen || s.length() > maxLen) return -1;
      int v = 0;
      for (int i = 0; i < s.length(); i++) {
        char c = s.charAt(i);
        if (c < '0' || c > '9') return -1;
        v = v * 10 + (c - '0');
      }
      return v;
    }
  }
}
