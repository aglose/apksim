package dev.apksim.webview;

import java.awt.image.BufferedImage;
import java.awt.image.DataBufferInt;
import java.io.IOException;
import java.nio.*;
import java.nio.file.*;
import java.security.SecureRandom;
import java.util.*;
import java.util.concurrent.*;
import java.util.function.LongSupplier;

/** Trusted, explicitly opted-in local browser. No provider discovery on the guest class path. */
public final class Mac {
  private Mac() {}
  public static final String PAGE_KEY = PageScripts.KEY;
  public static final String CHROMIUM = "130.0.6723.102";
  public static final String TREE = PageScripts.TREE, NO_READING = PageScripts.NO_READING, BODIES = PageScripts.BODIES;
  private static volatile boolean online, delegated;
  public static boolean online() { return online; }
  public static boolean artTasks() { return delegated; }
  public static volatile java.util.function.LongConsumer onTaskGone;
  private static final Map<Long, Long> busyPages = new ConcurrentHashMap<>();
  private static NativeBrowser provider;
  private static Object guest;
  private static LongSupplier clockOffset;

  // WebKit uses the host wall clock. Remember the guest deadline of each
  // persistent cookie until WebKit reports a new expiry or removes the cookie.
  private record CookieKey(String name, String domain, String path) {}
  private record Deadline(long host, long guest, boolean written) {
    // Only a native write can round the expiry down to whole seconds.
    boolean matches(long observed) { return observed == host || written && Math.abs(host - observed) < 1000; }
  }
  private static final Map<Long, Map<CookieKey, Deadline>> deadlines = new HashMap<>();
  private static final Set<Long> prepared = new HashSet<>();
  private static long nextProfile;
  public static synchronized long nextProfile() { return ++nextProfile; }
  public static synchronized boolean profiles() { return provider != null && provider.name().equals("webkit-macos"); }

  // Each store belongs to just one guest until reset. Check the identity under
  // the same lock as reset, including on calls from the guest's worker threads.
  public static synchronized void attach(Object owner, LongSupplier offset, long profile) {
    if (guest != null && guest != owner) throw new IllegalStateException("WebView guest still active");
    guest = owner;
    clockOffset = offset;
    if (profile != 0 && prepared.add(profile)) nativePrepareProfile(profile);
  }

  public static synchronized void accept(Object owner, long profile, boolean accept) {
    if (guest == owner) nativeAcceptCookies(accept, profile);
  }

  public static synchronized boolean cookie(Object owner, long profile, boolean delete, String name, String value, String domain,
      String path, boolean secure, String sameSite, long expires) {
    if (guest != owner || name == null || value == null || domain == null || path == null || sameSite == null) return false;
    // WebKit uses host epoch seconds. Zero means a session cookie on both sides.
    long host = expires == 0 ? 0 : expires - clockOffset.getAsLong();
    if (!nativeCookie(delete, name, value, domain, path, secure, false, sameSite, host / 1000.0, profile)) return false;
    CookieKey key = new CookieKey(name, domain, path);
    Map<CookieKey, Deadline> store = deadlines.computeIfAbsent(profile, ignored -> new HashMap<>());
    if (delete || expires == 0) store.remove(key);
    else store.put(key, new Deadline(host, expires, true));
    return true;
  }

  public static synchronized void filled(Object owner, long profile) {
    if (guest == owner) nativeCookiesFilled(profile);
  }

  public static synchronized void clearStorage(Object owner, long profile) {
    if (guest == owner && provider != null) nativeClearStorage(profile);
  }

  public static synchronized String[] cookies(Object owner, long profile) {
    if (guest != owner) return null;
    String[] fields = nativeCookies(250, profile);
    if (fields == null) return null;
    long offset = clockOffset.getAsLong();
    Map<CookieKey, Deadline> previous = deadlines.getOrDefault(profile, Map.of());
    Map<CookieKey, Deadline> current = new HashMap<>();
    // Eight fields per row, with an optional leading "lost" marker.
    for (int i = fields.length % 8; i < fields.length; i += 8) {
      if (fields[i + 7].isEmpty()) continue; // session cookie
      CookieKey key = new CookieKey(fields[i], fields[i + 2], fields[i + 3]);
      long host = Long.parseLong(fields[i + 7]);
      Deadline old = previous.get(key);
      long guestExpiry = old != null && old.matches(host) ? old.guest : host + offset;
      long adjusted = guestExpiry - offset;
      boolean expired = adjusted <= System.currentTimeMillis();
      boolean written = false;
      if (expired || Math.abs(adjusted - host) >= 1000) {
        // Move WebKit's expiry too, so script cannot keep reading a cookie
        // that has already expired on the guest's clock.
        if (nativeCookie(expired, key.name, fields[i + 1], key.domain, key.path, !fields[i + 4].isEmpty(),
            !fields[i + 5].isEmpty(), fields[i + 6], (expired ? host : adjusted) / 1000.0, profile) && !expired) {
          host = adjusted;
          written = true;
        }
      }
      fields[i + 7] = Long.toString(guestExpiry);
      current.put(key, new Deadline(host, guestExpiry, written));
    }
    deadlines.put(profile, current);
    return fields;
  }

  public static void busy(long id, boolean busy) {
    busy(id, busy ? Long.MAX_VALUE : 0L);
  }

  public static void busy(long id, long untilNanos) {
    if (untilNanos == 0L) busyPages.remove(id);
    else busyPages.put(id, untilNanos);
  }

  public static boolean loading() {
    if (busyPages.isEmpty()) return false;
    long now = System.nanoTime();
    for (long until : busyPages.values()) {
      if (until == Long.MAX_VALUE || now < until) return true;
    }
    return false;
  }

  public static synchronized void reset() {
    if (provider != null) {
      provider.closePages();
      prepared.clear();
      deadlines.clear();
      guest = null;
      clockOffset = null;
      nativeReset();
    }
    busyPages.clear();
  }

  public static boolean installed() {
    try { library(); return true; }
    catch (Exception e) { return false; }
  }

  private static Path library() throws IOException, java.net.URISyntaxException {
    String os = System.getProperty("os.name", "");
    if (!os.equals("Mac OS X") || !System.getProperty("os.arch").equals("aarch64")
        || Integer.parseInt(System.getProperty("os.version").split("[.]")[0]) < 14)
      throw new IOException("WebView requires macOS 14+ on Apple Silicon");
    String libName = "libwebview.dylib";
    // Never load from CWD, a guest slot, PATH or a system property.
    Path jar = Path.of(Mac.class.getProtectionDomain().getCodeSource().getLocation().toURI()).toRealPath();
    Path lib = jar.resolveSibling("runtime").resolve(libName);
    if (!Files.isRegularFile(jar) || !Files.isDirectory(lib.getParent(), LinkOption.NOFOLLOW_LINKS)
        || !Files.isRegularFile(lib, LinkOption.NOFOLLOW_LINKS)) {
      throw new IOException("WebView requires runtime/" + libName + " next to the ART jar");
    }
    return lib;
  }

  public static synchronized BrowserProvider require() throws IOException {
    return provider == null ? require(false, false) : provider;
  }

  public static synchronized BrowserProvider require(boolean allowWeb) throws IOException {
    return require(allowWeb, allowWeb);
  }

  // The process has one immutable WebKit policy, including across instrumentation resets.
  public static synchronized BrowserProvider require(boolean delegateHttp, boolean allowNet) throws IOException {
    if (provider != null) {
      if (delegated != delegateHttp || online != allowNet) throw new IOException("WebView mode already selected");
      return provider;
    }
    String prefix = "apksim-bridge-" + Long.toHexString(new SecureRandom().nextLong()) + ":";
    try {
      System.load(library().toString());
      Path rules = Files.createTempDirectory("apksim-art-webview-");
      Runtime.getRuntime().addShutdownHook(new Thread(() -> {
        try (var paths = Files.walk(rules)) {
          for (Path path : paths.sorted(Comparator.reverseOrder()).toList()) Files.deleteIfExists(path);
        } catch (IOException ignored) {}
      }, "apksim-art-webview-cleanup"));
      if (!nativeInit(prefix, rules.toString(), PageScripts.KEY, PageScripts.PAGE, PageScripts.WATCH, false)) {
        throw new IOException("WebView requires a logged-in macOS session");
      }
      if (delegateHttp) nativeArtTasks();
      delegated = delegateHttp;
      online = allowNet;
      provider = new NativeBrowser("webkit-macos", prefix, busyPages::remove);
      return provider;
    } catch (LinkageError | java.net.URISyntaxException e) {
      throw new IOException("WebView native adapter unavailable", e);
    }
  }

  public static void evaluateInFrame(long id, long frameToken, String expectedOrigin, String script) {
    if (provider != null) nativeEvaluateFrame(id, frameToken, expectedOrigin, script);
  }

  public static void refuseTask(long key) { nativeTaskEnd(key, -1102); }
  static void taskGone(long key) {
    var cb = onTaskGone;
    if (cb != null) cb.accept(key);
  }

  public static BufferedImage copyBgra(int width, int height, ByteBuffer bgra) {
    BufferedImage image = new BufferedImage(Math.max(1, width), Math.max(1, height), BufferedImage.TYPE_INT_ARGB_PRE);
    if (width > 0 && height > 0 && bgra != null && bgra.remaining() >= width * height * 4) {
      int[] pixels = ((DataBufferInt) image.getRaster().getDataBuffer()).getData();
      bgra.duplicate().order(ByteOrder.LITTLE_ENDIAN).asIntBuffer().get(pixels);
    }
    return image;
  }

  // ---- JNI entrypoints matching native/webview.m ----

  static native boolean nativeInit(String prefix, String rules, String key, String page, String watch, boolean test);
  static native void nativeReset();
  private static native void nativePrepareProfile(long profile);
  private static native void nativeClearStorage(long profile);
  private static native void nativeAcceptCookies(boolean accept, long profile);
  private static native boolean nativeCookie(boolean delete, String name, String value, String domain, String path,
      boolean secure, boolean httpOnly, String sameSite, double expires, long profile);
  private static native String[] nativeCookies(int ms, long profile);
  static native void nativeCookiesFilled(long profile);
  static native Object[] nativeNextEvent();
  static native void nativeFree(long address, long length);
  static native void nativeFrameDone(long id);
  static native void nativeCreate(long id, int w, int h, int openWidth, boolean openHeight, float density, String agent, boolean dark, String[] handled, long before, long profile);
  static native void nativeDestroy(long id);
  static native void nativeResize(long id, int w, int h, int openWidth, boolean openHeight, float density);
  static native void nativeShown(long id, boolean shown);
  static native void nativeRoom(long id, boolean enough);  // Linux, which this engine has no pages on
  static native void nativeTransparent(long id, boolean transparent);
  static native void nativeLoad(long id, long token, byte[] data, String mime, String base, String agent, String script, boolean js, boolean dark, long form, long item, boolean anew, String[] headers, String encoding, boolean files);
  static native void nativePost(long id, long form, byte[] url, byte[] body);
  static native void nativeClearHistory(long id);
  static native void nativeStop(long id, long token, boolean say);
  static native void nativeDecide(long id, long decision, boolean allow);
  static native void nativeEvaluate(long id, String script, long callback, boolean watch);
  private static native void nativeEvaluateFrame(long id, long frameToken, String expectedOrigin, String script);
  static native void nativeCall(long id, long token, String script, boolean watch, boolean touch);
  static native void nativeTap(long id, long token, String script, float x, float y);
  static native void nativeText(long id, long token, int what, String text, int start, int length);
  static native void nativeCommand(long id, long token, String name, String clip);
  static native void nativeKey(long id, long token, boolean down, int code, String types, int modifiers, boolean repeat, String command, String clip);
  static native void nativeFocus(long id, boolean focused);
  static native void nativeAnswer(long call, String result);
  private static native void nativeArtTasks();
  public static native boolean nativeTaskResponse(long key, String type, long length, String part);
  public static native boolean nativeTaskAnswer(long key, int status, String[] headers);
  public static native byte[] nativeTaskBody(long key);
  public static native void nativeTaskRedirect(long key, int status, String[] headers, String to);
  public static native boolean nativeTaskData(long key, byte[] data, int length);
  public static native void nativeTaskEnd(long key, int failed);
}
