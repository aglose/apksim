package dev.apksim.webview;

import android.net.Uri;
import android.os.LocaleList;
import dev.apksim.net.PageFetch;
import dev.apksim.net.PageProxy;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Pages at localhost of an app that answers requests itself (Capacitor's, Cordova's). WebKit goes there without PageProxy, so nobody
 * would hear of the request; their view leaves all of the page's scheme to webview.m's WebTasks instead, which asks here. The app comes
 * first (PageRequests), then the server, by {@link PageFetch}: whatever host it is, as a view leaves a scheme to us or does not.
 */
final class PageHandled {
  private PageHandled() {}

  /** NSURLErrorDomain's, for webview.m: PageErrors has the proxy's word for what is behind them. */
  private static final int UNKNOWN = -1, LOST = -1005, NO_BODY = -1021;
  /** The task goes on by another call. */
  private static final int LED = 1;

  /** What a task has on its way. */
  private static final class Call {
    private PageFetch fetch;
    private boolean gone;

    synchronized PageFetch fetch() throws IOException {
      if (gone) throw new IOException("the page wants it no more");
      return fetch = new PageFetch(Mac.proxy);
    }

    synchronized void end() {
      gone = true;
      if (fetch != null) fetch.close();
    }
  }

  private static final Map<Long, Call> calls = new ConcurrentHashMap<>();

  /** Whether a page at this address would go past the proxy, and is left to us where the app answers requests itself. */
  static boolean itself(String url) {
    Uri uri = Uri.parse(url);
    String scheme = String.valueOf(uri.getScheme()).toLowerCase(Locale.ROOT);
    int usual = scheme.equals("https") ? 443 : scheme.equals("http") ? 80 : 0;
    return usual != 0 && "localhost".equalsIgnoreCase(uri.getHost()) && (uri.getPort() < 0 || uri.getPort() == usual);
  }

  /** `v` null: its WebView is gone. `asked`: address, method, names and values. `led`: by a server, which the app is not asked about. */
  static void start(SimWebView v, long id, long key, String[] asked, boolean main, boolean led) {
    Call call = new Call();
    calls.put(key, call);
    PageFiles.pool.execute(() -> {
      int failed = UNKNOWN;
      try {
        if (v != null) failed = answer(v, key, call, ask(v, id, asked, main), main, led);
      } catch (IOException e) {
        failed = LOST;
      } catch (Throwable e) {
        System.err.println("[apksim] webview: " + asked[0] + ": " + e);
      } finally {
        calls.remove(key, call);
      }
      if (failed != LED) Mac.nativeTaskEnd(key, failed);
    });
  }

  static void gone(long key) {
    Call call = calls.remove(key);
    if (call != null) PageFiles.pool.execute(call::end);  // not on the thread all events come by
  }

  private static PageProxy.Ask ask(SimWebView v, long id, String[] asked, boolean main) {
    Map<String, String> headers = new LinkedHashMap<>();
    for (int i = 2; i + 1 < asked.length; i += 2) if (!asked[i].equalsIgnoreCase("X-Apksim-View")) headers.put(asked[i], asked[i + 1]);  // PageReader.TAG
    int hash = asked[0].indexOf('#');
    return new PageProxy.Ask(asked[1], hash < 0 ? asked[0] : asked[0].substring(0, hash), Mac.mark(id, main), headers, v.profileId());
  }

  /** The app's answer, or null; it hears of what it leaves. */
  private static PageProxy.Answer theApps(SimWebView v, PageProxy.Ask ask) throws IOException {
    if (v.asks()) return PageRequests.ask(ask);
    v.leaves(ask.url());
    return null;
  }

  private static int answer(SimWebView v, long key, Call call, PageProxy.Ask ask, boolean main, boolean led) throws IOException {
    // For another site WebKit may begin anew, in another process: then nothing else says that it was led there.
    PageProxy.Answer a = Mac.proxy.ledTo(ask) || led ? null : theApps(v, ask);
    if (a != null) {
      Map<String, String> headers = new LinkedHashMap<>();
      a.headers().forEach((name, value) -> {
        if (PageFetch.theApps(name)) headers.put(name, value);
      });
      return send(key, ask, a, headers, main);
    }
    byte[] body = List.of("GET", "HEAD").contains(ask.method()) ? null : Mac.nativeTaskBody(key);
    if (body == null && value(ask.headers(), "Content-Type").toLowerCase(Locale.ROOT).startsWith("multipart/")) {
      System.err.println("[apksim] webview: " + ask.url() + " was not sent: WebKit does not hand over the files or Blobs a form or a worker posts from a page at localhost");
      return NO_BODY;
    }
    try (PageFetch fetch = call.fetch()) {
      a = fetch.answer(asWebKit(ask), body);
      String to = PageFetch.leads(ask, a);
      if (to != null) {
        a.body().close();
        Mac.proxy.leads(ask, to);
        Mac.nativeTaskRedirect(key, a.status(), list(a.headers()), to);
        return LED;
      }
      return send(key, ask, a, a.headers(), main);
    }
  }

  /** With what WebKit's network process adds to a request, which it has not seen. */
  private static PageProxy.Ask asWebKit(PageProxy.Ask ask) {
    if (!value(ask.headers(), "Accept-Language").isEmpty()) return ask;
    Map<String, String> headers = new LinkedHashMap<>(ask.headers());
    headers.put("Accept-Language", languages());
    return new PageProxy.Ask(ask.method(), ask.url(), ask.view(), headers, ask.profile());
  }

  /** The device's, as Chromium says them: en-US,en;q=0.9. */
  private static String languages() {
    Set<String> all = new LinkedHashSet<>();
    LocaleList list = LocaleList.getDefault();
    for (int i = 0; i < list.size(); i++) {
      all.add(list.get(i).toLanguageTag());
      if (i + 1 == list.size() || !list.get(i + 1).getLanguage().equals(list.get(i).getLanguage())) all.add(list.get(i).getLanguage());
    }
    StringBuilder b = new StringBuilder();
    int q = 10;
    for (String l : all) {
      b.append(b.isEmpty() ? "" : ",").append(l);
      if (q < 10) b.append(";q=0.").append(q);
      if (q > 1) q--;
    }
    return b.toString();
  }

  private static String value(Map<String, String> headers, String name) {
    for (Map.Entry<String, String> h : headers.entrySet()) if (h.getKey().equalsIgnoreCase(name)) return h.getValue();
    return "";
  }

  private static String[] list(Map<String, String> headers) {
    List<String> all = new ArrayList<>();
    headers.forEach((name, value) -> all.addAll(List.of(name, value)));
    return all.toArray(new String[0]);
  }

  private static int send(long key, PageProxy.Ask ask, PageProxy.Answer a, Map<String, String> headers, boolean main) throws IOException {
    boolean none = ask.method().equals("HEAD") || a.status() == 204 || a.status() == 304;
    try (InputStream from = a.body()) {
      // Only this scope closes the app's stream, including when the response has no body.
      InputStream in = from == null || none ? InputStream.nullInputStream() : from;
      // A buffered read may wait for the next chunk even with an entire event in hand.
      byte[] piece = new byte[1 << 16];
      int first = 0;
      Map<String, String> all = new LinkedHashMap<>(headers);
      if (value(all, "Content-Type").isEmpty() && a.status() != 204) {  // WebKit would take the page for a file
        // URLConnection examines up to 16 bytes. A short first read can end in the middle of "<html>".
        first = in.readNBytes(piece, 0, 16);
        String type = first == 0 ? "text/plain" : PageFiles.type(String.valueOf(Uri.parse(ask.url()).getPath()), new ByteArrayInputStream(piece, 0, first));
        all.put("Content-Type", main && type.equals("application/octet-stream") ? "text/plain" : type);
      }
      if (!Mac.nativeTaskAnswer(key, a.status(), list(all))) return 0;
      if (first > 0 && !Mac.nativeTaskData(key, piece, first)) return 0;
      for (int n; (n = in.read(piece)) >= 0; ) if (n > 0 && !Mac.nativeTaskData(key, piece, n)) return 0;
    }
    return 0;
  }

  /** {@code <a download>}: the app's DownloadListener hears what is there, as WebKit's own download would tell of it. */
  static void file(SimWebView v, long id, String[] asked) {
    if (v == null) return;
    PageFiles.pool.execute(() -> {
      PageProxy.Ask ask = ask(v, id, asked, false);
      try {
        for (int led = 0; led <= 20; led++) {
          PageProxy.Answer a = led > 0 ? null : theApps(v, ask);
          try (PageFetch fetch = new PageFetch(Mac.proxy)) {
            if (a == null) a = fetch.answer(asWebKit(ask), null);
            if (a.body() != null) a.body().close();
            String to = PageFetch.leads(ask, a);
            if (to == null) {
              String length = value(a.headers(), "Content-Length"), type = value(a.headers(), "Content-Type").split(";", 2)[0].strip();
              String disposition = value(a.headers(), "Content-Disposition");
              if (a.status() < 400) v.download(ask.url(), disposition, type, length.matches("[0-9]{1,18}") ? Long.parseLong(length) : -1);
              return;
            }
            if (!to.matches("(?i)https?:.*")) return;
            ask = new PageProxy.Ask("GET", to, ask.view(), Map.of("User-Agent", value(ask.headers(), "User-Agent")), ask.profile());
          }
        }
      } catch (IOException e) {
        // nothing is there, which an app does not hear of
      } catch (RuntimeException e) {
        System.err.println("[apksim] webview: " + asked[0] + ": " + e);
      }
    });
  }
}
