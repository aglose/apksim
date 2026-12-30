package dev.apksim.webview;

import java.awt.image.BufferedImage;
import java.awt.image.DataBufferInt;
import java.io.IOException;
import java.nio.*;
import java.nio.file.*;
import java.security.SecureRandom;
import java.util.*;
import java.util.concurrent.*;

/** Trusted, explicitly opted-in local browser. No provider discovery on the guest class path. */
public final class Mac {
  private Mac() {}
  public static final String PAGE_KEY = PageScripts.KEY;
  private static final Set<Long> busyPages = ConcurrentHashMap.newKeySet();
  private static NativeBrowser provider;

  public static void busy(long id, boolean busy) {
    if (busy) busyPages.add(id);
    else busyPages.remove(id);
  }

  public static boolean loading() { return !busyPages.isEmpty(); }

  public static synchronized void reset() {
    if (provider != null) {
      provider.closePages();
      nativeReset();
      nativeCookiesFilled(0);
    }
    busyPages.clear();
  }

  public static synchronized BrowserProvider require() throws IOException {
    if (provider != null) return provider;
    String os = System.getProperty("os.name", "");
    if (!os.equals("Mac OS X") || !System.getProperty("os.arch").equals("aarch64")
        || Integer.parseInt(System.getProperty("os.version").split("[.]")[0]) < 14)
      throw new IOException("Offline WebView requires macOS 14+ on Apple Silicon");
    String libName = "libwebview.dylib";
    String prefix = "apksim-bridge-" + Long.toHexString(new SecureRandom().nextLong()) + ":";
    try {
      // Never load from CWD, a guest slot, PATH or a system property.
      Path jar = Path.of(Mac.class.getProtectionDomain().getCodeSource().getLocation().toURI()).toRealPath();
      Path lib = jar.resolveSibling("runtime").resolve(libName);
      if (!Files.isRegularFile(jar) || !Files.isDirectory(lib.getParent(), LinkOption.NOFOLLOW_LINKS)
          || !Files.isRegularFile(lib, LinkOption.NOFOLLOW_LINKS)) {
        throw new IOException("WebView requires runtime/" + libName + " next to the ART jar");
      }
      System.load(lib.toString());
      Path rules = Files.createTempDirectory("apksim-art-webview-");
      Runtime.getRuntime().addShutdownHook(new Thread(() -> {
        try (var paths = Files.walk(rules)) {
          for (Path path : paths.sorted(Comparator.reverseOrder()).toList()) Files.deleteIfExists(path);
        } catch (IOException ignored) {}
      }, "apksim-art-webview-cleanup"));
      if (!nativeInit(prefix, rules.toString(), PageScripts.KEY, PageScripts.PAGE, PageScripts.WATCH, false)) {
        throw new IOException(os.equals("Mac OS X")
            ? "WebView requires a logged-in macOS session"
            : "WebView native runtime could not initialize");
      }
      nativeCookiesFilled(0);
      provider = new NativeBrowser("webkit-macos", prefix, busyPages::remove);
      return provider;
    } catch (LinkageError | java.net.URISyntaxException e) {
      throw new IOException("WebView native adapter unavailable", e);
    }
  }

  public static void refuseTask(long key) { nativeTaskEnd(key, -1102); }
  static void taskGone(long key) {}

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
  static native void nativeLoad(long id, long token, byte[] data, String mime, String base, String agent, String script, boolean js, boolean dark, long form, long item, boolean anew, String[] headers, String encoding);
  static native void nativePost(long id, long form, byte[] url, byte[] body);
  static native void nativeClearHistory(long id);
  static native void nativeStop(long id, long token, boolean say);
  static native void nativeDecide(long id, long decision, boolean allow);
  static native void nativeEvaluate(long id, String script, long callback, boolean watch);
  static native void nativeCall(long id, long token, String script, boolean watch, boolean touch);
  static native void nativeTap(long id, long token, String script, float x, float y);
  static native void nativeText(long id, long token, int what, String text, int start, int length);
  static native void nativeCommand(long id, long token, String name, String clip);
  static native void nativeKey(long id, long token, boolean down, int code, String types, int modifiers, boolean repeat, String command, String clip);
  static native void nativeFocus(long id, boolean focused);
  static native void nativeAnswer(long call, String result);
  static native void nativeTaskEnd(long key, int failed);
}
