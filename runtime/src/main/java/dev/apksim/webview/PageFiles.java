package dev.apksim.webview;

import android.content.Context;
import android.content.res.AssetFileDescriptor;
import android.net.Uri;
import android.util.TypedValue;
import android.webkit.MimeTypeMap;
import android.webkit.WebResourceResponse;
import dev.apksim.net.PageProxy;
import java.io.BufferedInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.InputStream;
import java.net.URLConnection;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * What a page asks of the app and not of the web: {@code file:///android_asset/}, {@code file:///android_res/}, other files, and
 * {@code content:}. WebKit leaves each to webview.m's PageTasks, which asks here (EV_TASK). Read on threads of their own, as the
 * other end may be a provider of the app's that takes its time.
 */
final class PageFiles {
  private PageFiles() {}

  /** PageErrors has Android's words for these; webview.m passes them through WebKit as an error of this domain. */
  static final String DOMAIN = "apksim.file";
  static final int DENIED = 1, NOT_FOUND = 2, BROKEN = 3;

  private static final AtomicInteger threads = new AtomicInteger();
  static final ExecutorService pool = Executors.newCachedThreadPool(r -> {
    Thread t = new Thread(r, "apksim-webview-io-" + threads.incrementAndGet());
    t.setDaemon(true);
    return t;
  });

  static boolean local(String scheme) {
    return scheme.equals("file") || scheme.equals("content");
  }

  /** `v` null: its WebView is gone. */
  static void start(SimWebView v, long key, String url, String range, boolean main) {
    pool.execute(() -> {
      int failed = DENIED;
      try {
        Uri uri = Uri.parse(url);
        // As a device: about a file first, unless the app may show none, and about the rest only where there is none.
        boolean first = "file".equalsIgnoreCase(uri.getScheme()) && !ofTheApk(uri.getPath());
        if (v == null || first && v.getSettings().getAllowFileAccess() && theApps(v, key, url, range, main)) failed = v == null ? DENIED : 0;
        else {
          try {
            failed = answer(v, key, uri, range);
          } catch (FileNotFoundException | RuntimeException e) {  // whatever a provider throws is nothing there (AndroidProtocolHandler)
            if (first) throw e;
            if (!v.asks()) v.leaves(url);  // heard of only now that there is nothing, as on a device
            if (!theApps(v, key, url, range, main)) throw e;
            failed = 0;
          }
        }
      } catch (FileNotFoundException e) {
        failed = NOT_FOUND;
      } catch (SecurityException e) {  // the provider's word
        failed = DENIED;
      } catch (IOException e) {
        failed = BROKEN;
      } catch (Throwable e) {
        System.err.println("[apksim] webview: " + url + ": " + e);
        failed = BROKEN;
      }
      Mac.nativeTaskEnd(key, failed);
    });
  }

  /** What a device opens without a word to the app: it asks, and says onLoadResource, only where there is nothing. */
  static boolean unasked(String url) {
    Uri uri = Uri.parse(url);
    return "content".equalsIgnoreCase(uri.getScheme()) || "file".equalsIgnoreCase(uri.getScheme()) && ofTheApk(uri.getPath());
  }

  static boolean ofTheApk(String path) {
    return path != null && (path.startsWith("/android_asset/") || path.startsWith("/android_res/"));
  }

  /** Whether the app has answered this itself (shouldInterceptRequest). */
  private static boolean theApps(SimWebView v, long key, String url, String range, boolean main) throws IOException {
    WebResourceResponse r = v.intercept(url, "GET", range.isEmpty() ? new java.util.HashMap<>() : new java.util.HashMap<>(java.util.Map.of("Range", range)), main);
    if (r == null) return false;
    PageProxy.Answer a = PageRequests.answer(r);
    java.util.List<String> headers = new java.util.ArrayList<>();
    a.headers().forEach((name, value) -> headers.addAll(java.util.List.of(name, value)));
    try (InputStream in = a.body()) {
      if (!Mac.nativeTaskAnswer(key, a.status(), headers.toArray(new String[0])) || in == null) return true;
      byte[] piece = new byte[65536];
      for (int n; (n = in.read(piece)) >= 0; ) if (n > 0 && !Mac.nativeTaskData(key, piece, n)) return true;
    }
    return true;
  }

  private record Found(InputStream in, String type, long length) {}

  private static int answer(SimWebView v, long key, Uri uri, String range) throws IOException {
    String path = uri.getPath() == null ? "" : uri.getPath();
    Found found;
    if ("content".equalsIgnoreCase(uri.getScheme())) {
      if (!v.getSettings().getAllowContentAccess()) return DENIED;
      found = content(v.context(), uri);
    } else if (path.startsWith("/android_asset/")) {  // these two whatever setAllowFileAccess says
      found = whole(v.context().getAssets().open(path.substring("/android_asset/".length())));
    } else if (path.startsWith("/android_res/")) {
      found = whole(resource(v.context(), path));
    } else {
      if (!v.getSettings().getAllowFileAccess()) return DENIED;
      File file = new File(path);
      if (!file.isFile()) throw new FileNotFoundException(path);
      found = new Found(new FileInputStream(file), null, file.length());
    }
    try (InputStream in = new BufferedInputStream(found.in(), 65536)) {
      String type = found.type() != null ? found.type() : type(path, in);
      long from = 0, to = found.length() - 1;
      Matcher part = RANGE.matcher(range);  // a video's: the Mac's media system plays nothing it cannot have in parts
      boolean some = found.length() > 0 && part.matches() && Long.parseLong(part.group(1)) <= to
          && (part.group(2).isEmpty() || Long.parseLong(part.group(2)) >= Long.parseLong(part.group(1)));
      if (some) {
        from = Long.parseLong(part.group(1));
        if (!part.group(2).isEmpty()) to = Math.min(to, Long.parseLong(part.group(2)));
        in.skipNBytes(from);
      }
      if (!Mac.nativeTaskResponse(key, type, some ? to - from + 1 : found.length(), some ? "bytes " + from + "-" + to + "/" + found.length() : null)) return 0;
      byte[] piece = new byte[65536];
      long left = some ? to - from + 1 : Long.MAX_VALUE;
      for (int n; left > 0 && (n = in.read(piece, 0, (int) Math.min(left, piece.length))) >= 0; left -= n) {
        if (n > 0 && !Mac.nativeTaskData(key, piece, n)) return 0;  // the page wants no more of it
      }
    }
    return 0;
  }

  private static final Pattern RANGE = Pattern.compile("bytes=(\\d{1,18})-(\\d{0,18})");

  /** An asset's stream says how much there is of it. */
  private static Found whole(InputStream in) throws IOException {
    return new Found(in, null, in.available());
  }

  private static Found content(Context context, Uri uri) throws IOException {
    String type = context.getContentResolver().getType(uri);
    AssetFileDescriptor file = context.getContentResolver().openAssetFileDescriptor(uri, "r");
    if (file == null) throw new FileNotFoundException(uri.toString());
    return new Found(file.createInputStream(), type, file.getLength());
  }

  /** android_res/TYPE/NAME.anything: the file a resource is. */
  private static InputStream resource(Context context, String path) throws IOException {
    String[] parts = path.split("/");
    if (parts.length != 4) throw new FileNotFoundException(path);
    int dot = parts[3].indexOf('.');
    int id = context.getResources().getIdentifier(dot < 0 ? parts[3] : parts[3].substring(0, dot), parts[2], context.getPackageName());
    if (id == 0) throw new FileNotFoundException(path);
    TypedValue value = new TypedValue();
    context.getResources().getValue(id, value, true);
    if (value.type != TypedValue.TYPE_STRING) throw new FileNotFoundException(path);  // a colour, say
    try {
      return context.getResources().openRawResource(id);
    } catch (android.content.res.Resources.NotFoundException e) {
      throw new FileNotFoundException(path);
    }
  }

  /** By the name, or else by how it begins. */
  static String type(String path, InputStream in) throws IOException {
    String name = path.substring(path.lastIndexOf('/') + 1), end = name.substring(name.lastIndexOf('.') + 1).toLowerCase(Locale.ROOT);
    String type = switch (end) {
      case "html", "htm" -> "text/html";
      case "js", "mjs" -> "text/javascript";
      case "css" -> "text/css";
      case "json", "map" -> "application/json";
      case "svg" -> "image/svg+xml";
      case "wasm" -> "application/wasm";
      default -> name.contains(".") ? MimeTypeMap.getSingleton().getMimeTypeFromExtension(end) : null;
    };
    if (type == null) type = URLConnection.guessContentTypeFromStream(in);
    return type == null ? "application/octet-stream" : type;
  }
}
