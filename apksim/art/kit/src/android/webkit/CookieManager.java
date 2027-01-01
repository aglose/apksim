package android.webkit;

import android.os.Handler;
import android.os.Looper;
import android.util.AtomicFile;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.text.ParsePosition;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Base64;
import java.util.Date;
import java.util.List;
import java.util.Locale;
import java.util.TimeZone;

/** The app's CookieManager, scoped to the guest and its data slot. */
public class CookieManager {
  private static final class Holder { static final CookieManager ONE = new CookieManager(); }
  private static boolean files;

  private static final class Cookie {
    String name, value, domain, path, sameSite = "";
    boolean httpOnly, local;
    String key() { return (whole ? "" : ".") + domain + ":" + path.length() + ":" + path + name; }
    boolean whole, secure; // whole: only the host that set it
    long until = Long.MAX_VALUE;
    boolean session = true;
  }
  private final List<Cookie> all = new ArrayList<>();
  private boolean accept = true;
  private final java.util.Map<WebView, Boolean> others = new java.util.WeakHashMap<>();

  private final String filename;
  public CookieManager() { this(null); }
  private CookieManager(String key) {
    filename = key == null ? "apksim-cookies.tsv" : "apksim-cookies-" + java.util.UUID.fromString(key) + ".tsv";
    load();
  }
  public static CookieManager getInstance() { return Holder.ONE; }
  @Override protected Object clone() throws CloneNotSupportedException { throw new CloneNotSupportedException("doesn't implement Cloneable"); }

  // The VM attaches each profile once, before it queues its first offline page.
  // WebKit handles document.cookie itself, including domain, path and origin checks.
  private boolean attached;
  private native void policy(boolean enabled);
  private native boolean send(boolean delete, String name, String value, String domain, String path,
      boolean secure, String sameSite, long expires);
  private native void filled();
  private native String[] snapshot();

  private synchronized void attachPages() {
    if (attached) return;
    attached = true;
    fill();
  }

  private void share(Cookie c, boolean delete) {
    // No requests leave this store. Keep HttpOnly only in the guest: WebKit
    // hides such cookies from reads but allows script to replace one here.
    c.local = c.httpOnly || !send(delete, c.name, c.value, c.whole ? c.domain : "." + c.domain, c.path, c.secure,
        c.sameSite, c.session ? 0 : c.until);
  }

  private void fill() {
    policy(accept);
    if (!accept) return;
    removeExpiredCookie();
    for (Cookie c : all) share(c, false);
    filled();
  }

  private void refresh() {
    if (!attached || !accept) return;
    String[] fields = snapshot();
    if (fields == null) return; // Initial fill pending or WebKit timed out.
    boolean lost = fields.length % 8 == 1;
    java.util.Map<String, Cookie> incoming = new java.util.LinkedHashMap<>();
    for (int i = lost ? 1 : 0; i < fields.length; i += 8) {
      Cookie c = new Cookie();
      c.name = fields[i];
      c.value = fields[i + 1];
      c.whole = !fields[i + 2].startsWith(".");
      c.domain = (c.whole ? fields[i + 2] : fields[i + 2].substring(1)).toLowerCase(Locale.ROOT);
      c.path = fields[i + 3];
      c.secure = !fields[i + 4].isEmpty();
      c.httpOnly = !fields[i + 5].isEmpty();
      c.sameSite = fields[i + 6];
      c.session = fields[i + 7].isEmpty();
      if (!c.session) c.until = Long.parseLong(fields[i + 7]);
      incoming.put(c.key(), c);
    }
    // Preserve creation order and cookies Foundation declined (e.g. nameless).
    // A new WebKit network process cannot tell which cookies the old one deleted.
    List<Cookie> merged = new ArrayList<>();
    for (Cookie c : all) {
      Cookie page = incoming.remove(c.key());
      if (c.httpOnly && page != null && c.until > System.currentTimeMillis()) {
        share(page, true);
        merged.add(c);
      } else if (page != null) merged.add(page);
      else if (lost || c.local) merged.add(c);
    }
    all.clear();
    all.addAll(merged);
    all.addAll(incoming.values());
    if (lost) fill();
  }

  public synchronized void setAcceptCookie(boolean value) {
    if (accept == value) return;
    if (attached && !value) {
      refresh();
      for (Cookie c : all) if (!c.local) share(c, true);
    }
    accept = value;
    if (attached) fill();
  }
  public synchronized boolean acceptCookie() { return accept; }
  public void setAcceptThirdPartyCookies(WebView view, boolean value) { others.put(view, value); }
  public boolean acceptThirdPartyCookies(WebView view) { return Boolean.TRUE.equals(others.get(view)); }
  public static boolean allowFileSchemeCookies() { return files; }
  public static void setAcceptFileSchemeCookies(boolean value) { files = value; }

  // Parse the authority and path separately. Android accepts host names with underscores,
  // unescaped query text and backslashes in web URLs. Never ask the network to resolve a host.
  private static final class Address {
    final String host, path;
    final boolean secure;
    Address(String host, String path, boolean tls) {
      this.host = host;
      this.path = path;
      secure = tls || host.equals("localhost") || host.endsWith(".localhost") || host.equals("[::1]")
          || host.matches("127(\\.[0-9]{1,3}){3}");
    }
  }

  private static String canonicalHost(String host) {
    if (host.endsWith(".")) host = host.substring(0, host.length() - 1);
    if (host.startsWith("[")) return host.matches("\\[[0-9a-fA-F:.]+\\]") ? host.toLowerCase(Locale.ROOT) : null;
    // IDNA 2003 maps these into other sites' names. Refuse them rather than merge their cookie jars.
    if (host.matches(".*[\u00df\u1e9e\u03c2\u200c\u200d].*")) return null;
    try { host = java.net.IDN.toASCII(host, java.net.IDN.ALLOW_UNASSIGNED); }
    catch (IllegalArgumentException e) { return null; }
    return host.matches("[a-zA-Z0-9_-]+(\\.[a-zA-Z0-9_-]+)*") ? host.toLowerCase(Locale.ROOT) : null;
  }

  private static Address address(String raw) {
    if (raw == null) return null;
    String s = raw.trim().replace('\\', '/');
    int split = s.indexOf("://");
    String scheme = split < 0 ? "http" : s.substring(0, split).toLowerCase(Locale.ROOT);
    if (!scheme.equals("http") && !scheme.equals("https")) return null;
    int start = split < 0 ? 0 : split + 3, end = start;
    while (end < s.length() && "/?#".indexOf(s.charAt(end)) < 0) end++;
    String host = s.substring(start, end);
    host = host.substring(host.lastIndexOf('@') + 1);
    int port = host.indexOf(':', host.startsWith("[") ? host.indexOf(']') + 1 : 0);
    if (port >= 0) {
      String number = host.substring(port + 1);
      if (!number.isEmpty() && (!number.matches("[0-9]{1,5}") || Integer.parseInt(number) > 65535)) return null;
      host = host.substring(0, port);
    }
    host = canonicalHost(host);
    if (host == null) return null;
    int to = end;
    while (to < s.length() && "?#".indexOf(s.charAt(to)) < 0) to++;
    return new Address(host, to == end ? "/" : s.substring(end, to), scheme.equals("https"));
  }

  private static boolean matches(String host, String domain) {
    return host.equals(domain) || (!host.matches("[0-9.]+") && !host.startsWith("[") && host.endsWith("." + domain));
  }

  private static boolean valid(Cookie c) {
    String pair = c.name + c.value;
    return !pair.isEmpty() && pair.getBytes(StandardCharsets.UTF_8).length <= 4096
        && pair.indexOf('\r') < 0 && pair.indexOf('\n') < 0 && pair.indexOf(';') < 0;
  }

  public void setCookie(String url, String text) { put(url, text); }
  public void setCookie(String url, String text, ValueCallback<Boolean> done) { tell(done, put(url, text)); }

  private static void tell(ValueCallback<Boolean> done, boolean value) {
    if (done == null) return;
    Looper mine = Looper.myLooper();
    if (mine == null) throw new IllegalStateException("CookieManager.setCookie with a callback needs a thread with a Looper");
    new Handler(mine).post(() -> done.onReceiveValue(value));
  }

  private synchronized boolean put(String url, String text) {
    if (url == null || text == null) return false;
    Address from = address(url);
    if (from == null) return false;
    String host = from.host;
    String[] parts = text.split(";");
    if (parts.length == 0) return false;
    Cookie c = new Cookie();
    int eq = parts[0].indexOf('=');
    c.name = eq < 0 ? "" : parts[0].substring(0, eq).trim();
    c.value = parts[0].substring(eq + 1).trim();
    if (!valid(c)) return false;
    c.domain = host;
    c.whole = true;
    String path = from.path;
    c.path = path.lastIndexOf('/') <= 0 ? "/" : path.substring(0, path.lastIndexOf('/'));
    boolean aged = false;
    for (int i = 1; i < parts.length; i++) {
      eq = parts[i].indexOf('=');
      String key = (eq < 0 ? parts[i] : parts[i].substring(0, eq)).trim().toLowerCase(Locale.ROOT), value = eq < 0 ? "" : parts[i].substring(eq + 1).trim();
      switch (key) {
        case "domain":
          String domain = value.toLowerCase(Locale.ROOT);
          if (domain.startsWith(".")) domain = domain.substring(1);
          if (domain.isEmpty()) break;
          domain = canonicalHost(domain);
          if (domain == null || !matches(host, domain)) return false;
          c.domain = domain;
          c.whole = false;
          break;
        case "path": if (value.startsWith("/")) c.path = value; break;
        case "secure": c.secure = true; break;
        case "httponly": c.httpOnly = true; break;
        case "samesite":
          if (value.matches("(?i)lax|strict|none")) c.sameSite = value.toLowerCase(Locale.ROOT);
          break;
        case "max-age":
          try {
            long seconds = Long.parseLong(value);
            c.until = seconds <= 0 ? 0 : System.currentTimeMillis() + Math.min(seconds, 400L * 86400) * 1000;
            c.session = false;
            aged = true;
          } catch (NumberFormatException e) { /* a bad attribute is ignored */ }
          break;
        case "expires":
          Date at = aged ? null : date(value);
          if (at != null) { c.until = at.getTime(); c.session = false; }
          break;
        default: break;
      }
    }
    if (c.secure && !from.secure) return false;
    refresh();
    boolean expired = c.until <= System.currentTimeMillis();
    int at = all.size();
    boolean replaced = false;
    for (int i = 0; i < all.size(); i++) {
      Cookie old = all.get(i);
      if (old.name.equals(c.name) && old.domain.equals(c.domain) && old.whole == c.whole && old.path.equals(c.path)) {
        if (attached && accept && !old.local && (c.httpOnly || expired)) share(old, true);
        all.remove(i);
        at = i;
        replaced = true;
        break;
      }
    }
    if (!expired) {
      all.add(at, c);
      if (attached && accept) share(c, false);
    } else if (replaced) save(); // Do not resurrect an explicitly deleted cookie on restart.
    return true;
  }
  private static Date date(String text) {
    for (String format : new String[]{"EEE, dd MMM yyyy HH:mm:ss zzz", "EEE, dd-MMM-yy HH:mm:ss zzz", "EEE, dd-MMM-yyyy HH:mm:ss zzz", "EEE MMM dd HH:mm:ss yyyy"}) {
      SimpleDateFormat f = new SimpleDateFormat(format, Locale.US);
      f.setTimeZone(TimeZone.getTimeZone("GMT"));
      Date at = f.parse(text, new ParsePosition(0));
      if (at != null) return at;
    }
    return null;
  }

  public synchronized String getCookie(String url) {
    Address to = address(url);
    if (to == null) return null;
    refresh();
    String host = to.host, path = to.path;
    removeExpiredCookie();
    List<Cookie> found = new ArrayList<>();
    for (Cookie c : all) {
      if (c.whole ? !host.equals(c.domain) : !matches(host, c.domain)) continue;
      if (!path.equals(c.path) && !path.startsWith(c.path.endsWith("/") ? c.path : c.path + "/")) continue;
      if (c.secure && !to.secure) continue;
      int at = found.size();
      while (at > 0 && found.get(at - 1).path.length() < c.path.length()) at--; // the most specific first
      found.add(at, c);
    }
    if (found.isEmpty()) return null;
    StringBuilder out = new StringBuilder();
    for (Cookie c : found) out.append(out.length() == 0 ? "" : "; ").append(c.name.isEmpty() ? "" : c.name + "=").append(c.value);
    return out.toString();
  }
  public synchronized boolean hasCookies() { refresh(); removeExpiredCookie(); return !all.isEmpty(); }
  public synchronized void removeSessionCookie() { removeSessionCookies(null); }
  public synchronized void removeSessionCookies(ValueCallback<Boolean> done) {
    refresh();
    if (attached && accept) for (Cookie c : all) if (c.session && !c.local) share(c, true);
    boolean some = all.removeIf(c -> c.session);
    if (some) save();
    tell(done, some);
  }
  public synchronized void removeAllCookie() { removeAllCookies(null); }
  public synchronized void removeAllCookies(ValueCallback<Boolean> done) {
    refresh();
    if (attached && accept) for (Cookie c : all) if (!c.local) share(c, true);
    boolean some = !all.isEmpty();
    all.clear();
    save();
    tell(done, some);
  }
  public synchronized void removeExpiredCookie() {
    long now = System.currentTimeMillis();
    all.removeIf(c -> c.until <= now);
  }
  // These files are in the virtual app data directory. Only a guest data slot can keep
  // them between launches. The temporary WebKit store never uses a host browser profile.
  private AtomicFile store() {
    android.app.Application app = android.app.ActivityThread.currentApplication();
    return app == null || app.getDataDir() == null ? null : new AtomicFile(new File(app.getDataDir(), filename));
  }

  private static String encode(String s) {
    return Base64.getEncoder().encodeToString(s.getBytes(StandardCharsets.UTF_8));
  }
  private static String decode(String s) {
    return new String(Base64.getDecoder().decode(s), StandardCharsets.UTF_8);
  }

  private void load() {
    AtomicFile file = store();
    if (file == null || !file.getBaseFile().isFile() || file.getBaseFile().length() > 16L * 1024 * 1024) return;
    try {
      String text = new String(file.readFully(), StandardCharsets.UTF_8);
      for (String line : text.split("\n")) {
        String[] col = line.split("\t", -1);
        if (col.length < 8 || !col[1].matches("[01]") || !col[3].matches("[01]") || !col[4].matches("[01]")) continue;
        try {
          Cookie c = new Cookie();
          c.domain = canonicalHost(col[0]);
          c.whole = col[1].equals("1");
          c.path = decode(col[2]);
          c.secure = col[3].equals("1");
          c.httpOnly = col[4].equals("1");
          c.session = col[5].equals("session");
          if (!c.session) c.until = Long.parseLong(col[5]);
          c.name = decode(col[6]);
          c.value = decode(col[7]);
          if (col.length > 8 && col[8].matches("(?i)lax|strict|none")) c.sameSite = col[8];
          if (c.domain != null && c.path.startsWith("/") && valid(c) && c.until > System.currentTimeMillis()) all.add(c);
        } catch (IllegalArgumentException ignored) {} // Skip invalid dates or Base64 without losing the rest.
      }
    } catch (IOException ignored) {}
  }

  public synchronized void flush() { refresh(); save(); }

  private void save() {
    AtomicFile file = store();
    if (file == null) return;
    removeExpiredCookie();
    if (all.isEmpty()) { file.delete(); return; }
    FileOutputStream out = null;
    try {
      out = file.startWrite();
      for (Cookie c : all) {
        String line = String.join("\t", c.domain, c.whole ? "1" : "0", encode(c.path),
            c.secure ? "1" : "0", c.httpOnly ? "1" : "0", c.session ? "session" : Long.toString(c.until),
            encode(c.name), encode(c.value), c.sameSite);
        out.write((line + "\n").getBytes(StandardCharsets.UTF_8));
      }
      file.finishWrite(out);
    } catch (IOException ignored) { file.failWrite(out); }
  }
}
