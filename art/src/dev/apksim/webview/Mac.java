package dev.apksim.webview;

import java.awt.image.BufferedImage;
import java.awt.image.DataBufferInt;
import java.io.IOException;
import java.lang.ref.*;
import java.nio.*;
import java.nio.file.*;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;

/**
 * The offline subset of native/webview.m for the optional standalone jar. No nativeOpen, host files,
 * cookie import or JavaScript bridge. A page is always loaded from bytes with an opaque base.
 */
public final class Mac implements AutoCloseable {
  public interface Client {
    void post(Runnable event);
    void picture(BufferedImage image);
    void finished(String title, int height);
    void failed(String error);
  }

  private static final Map<Long, WeakReference<Mac>> pages = new ConcurrentHashMap<>();
  private static final AtomicLong ids = new AtomicLong();
  private static Cleaner cleaner;
  private final long id = ids.incrementAndGet();
  private final Client client;
  private boolean finished, painted, visible = true;

  /** Called from the guest main thread, where the page and picture callbacks run. */
  public static boolean loading() {
    for (var ref : pages.values()) {
      Mac page = ref.get();
      if (page != null && (!page.finished || page.visible && !page.painted || !page.callbacks.isEmpty())) return true;
    }
    return false;
  }
  private final Cleaner.Cleanable clean;
  private final Map<Long, java.util.function.Consumer<String>> callbacks = new HashMap<>();

  public static synchronized void require() throws IOException {
    if (cleaner != null) return;
    if (!System.getProperty("os.name").equals("Mac OS X")
        || !System.getProperty("os.arch").equals("aarch64") || Integer.parseInt(System.getProperty("os.version").split("[.]")[0]) < 14)
      throw new IOException("offline WebView needs macOS 14+ on Apple Silicon");
    try {
      // Never load from the working directory, a guest slot, PATH or a system property.
      Path jar = Path.of(Mac.class.getProtectionDomain().getCodeSource().getLocation().toURI()).toRealPath();
      Path lib = jar.resolveSibling("runtime").resolve("libwebview.dylib");
      if (!Files.isRegularFile(jar) || !Files.isDirectory(lib.getParent(), LinkOption.NOFOLLOW_LINKS)
          || !Files.isRegularFile(lib, LinkOption.NOFOLLOW_LINKS))
        throw new IOException("offline WebView needs runtime/libwebview.dylib next to the ART jar");
      System.load(lib.toString());
      Path rules = Files.createTempDirectory("apksim-art-webview-");
      Runtime.getRuntime().addShutdownHook(new Thread(() -> {
        try (var paths = Files.walk(rules)) {
          for (Path path : paths.sorted(Comparator.reverseOrder()).toList()) Files.deleteIfExists(path);
        } catch (IOException ignored) {}
      }, "apksim-art-webview-cleanup"));
      if (!nativeInit(UUID.randomUUID().toString(), rules.toString(), PageScripts.KEY, PageScripts.PAGE, PageScripts.WATCH, false))
        throw new IOException("offline WebView needs a logged-in macOS session");
      nativeCookiesFilled(0);
      cleaner = Cleaner.create(r -> daemon(r, "apksim-art-webview-cleaner"));
      daemon(Mac::events, "apksim-art-webview").start();
    } catch (LinkageError | java.net.URISyntaxException e) {
      throw new IOException("offline WebView unavailable", e);
    }
  }

  private static Thread daemon(Runnable task, String name) {
    Thread t = new Thread(task, name);
    t.setDaemon(true);
    return t;
  }

  public Mac(Client client, int width, int height, String agent, String html, boolean js) {
    this.client = client;
    long key = id;
    clean = cleaner.register(this, () -> { pages.remove(key); nativeDestroy(key); });
    pages.put(id, new WeakReference<>(this));
    nativeCreate(id, side(width), side(height), 0, false, 2, agent, false, new String[0], 0, 0);
    nativeShown(id, true);
    nativeLoad(id, 1, html.getBytes(java.nio.charset.StandardCharsets.UTF_8), "text/html", "about:blank", agent,
        null, js, false, 0, 0, false, null, "utf-8");
  }

  private static int side(int n) { return Math.min(4096, Math.max(1, n)); }

  public void resize(int width, int height) { nativeResize(id, side(width), side(height), 0, false, 2); }
  public void tap(float x, float y) { nativeTap(id, ids.incrementAndGet(), "void 0", x / 2, y / 2); }
  public void shown(boolean visible) { this.visible = visible; nativeShown(id, visible); }
  public void evaluate(String script, java.util.function.Consumer<String> result) {
    long key = result == null ? 0 : ids.incrementAndGet();
    if (result != null) callbacks.put(key, result);
    nativeEvaluate(id, script, key, false);
  }

  @Override public void close() {
    callbacks.clear();
    clean.clean();
  }

  private static void events() {
    for (;;) {
      Object[] event = nativeNextEvent();
      long[] n = (long[]) event[0];
      String[] s = (String[]) event[1];
      long id = n[1], key = n[2];
      WeakReference<Mac> ref = pages.get(id);
      Mac page = ref == null ? null : ref.get();
      switch ((int) n[0]) {
        case 6 -> nativeDecide(id, key, false); // no navigations from the page
        case 7 -> nativeAnswer(key, "null");
        case 26, 27 -> nativeTaskEnd(key, -1102); // no file: or content: requests
        case 9 -> {
          try {
            if (page == null) { nativeFrameDone(id); continue; }
            BufferedImage image = new BufferedImage((int) n[2], (int) n[3], BufferedImage.TYPE_INT_ARGB_PRE);
            int[] pixels = ((DataBufferInt) image.getRaster().getDataBuffer()).getData();
            ((ByteBuffer) event[2]).order(ByteOrder.LITTLE_ENDIAN).asIntBuffer().get(pixels);
            page.client.post(() -> {
              try {
                if (pages.containsKey(id)) {
                  page.painted = true;
                  page.client.picture(image);
                }
              }
              finally { nativeFrameDone(id); }
            });
          } finally { nativeFree(n[5], n[6]); }
        }
        case 4, 5, 8, 12 -> {
          if (page == null) continue;
          page.client.post(() -> {
            if (!pages.containsKey(id)) return;
            switch ((int) n[0]) {
              case 4 -> {
                page.finished = true;
                page.client.finished(s[1], (int) n[3]);
              }
              case 8 -> {
                var callback = page.callbacks.remove(key);
                if (callback != null) callback.accept(s[0]);
              }
              default -> page.client.failed(s.length == 0 ? "offline WebView failed" : s[0]);
            }
          });
        }
      }
    }
  }

  private static native boolean nativeInit(String prefix, String rules, String key, String page, String watch, boolean test);
  private static native void nativeCookiesFilled(long profile);
  private static native void nativeCreate(long id, int w, int h, int openWidth, boolean openHeight, float density,
      String agent, boolean dark, String[] handled, long before, long profile);
  private static native void nativeResize(long id, int w, int h, int openWidth, boolean openHeight, float density);
  private static native void nativeShown(long id, boolean shown);
  private static native void nativeLoad(long id, long token, byte[] data, String mime, String base, String agent, String script,
      boolean js, boolean dark, long form, long item, boolean anew, String[] headers, String encoding);
  private static native void nativeDestroy(long id);
  private static native void nativeEvaluate(long id, String script, long callback, boolean watch);
  private static native void nativeTap(long id, long token, String script, float x, float y);
  private static native Object[] nativeNextEvent();
  private static native void nativeFree(long address, long length);
  private static native void nativeFrameDone(long id);
  private static native void nativeDecide(long id, long decision, boolean allow);
  private static native void nativeAnswer(long call, String result);
  private static native void nativeTaskEnd(long key, int failed);
}
