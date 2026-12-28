package dev.apksim.webview;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.net.Uri;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import dev.apksim.net.PageFetch;
import dev.apksim.net.PageProxy;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.Base64;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import org.json.JSONException;
import org.json.JSONTokener;

/**
 * The icon of a page, which a device asks for after onPageFinished (Chromium's IconHelper): the last {@code <link rel=icon>} in the head
 * and then those before it, or else the site's /favicon.ico. An app hears of it as of any part of the page, and gets what is there.
 * WebKit asks for none in a WKWebView. It is fetched here and not by the page, so that no page needs the web for its icon alone: where
 * the web is closed nothing is asked. A recording made without it is not asked either, as a request it lacks fails a test run.
 */
final class PageIcons {
  private static final int MOST = 4 << 20;
  /** The page's scheme, then in the page's order, the first to ask for first. `media` as Chromium has it; a page's content security policy is not looked at. */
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

  private final SimWebView view;
  private final Set<String> missing = new HashSet<>();  // 404: not asked for again by this view, after a reload neither
  private final Set<PageFetch> open = ConcurrentHashMap.newKeySet();
  private volatile int page;

  PageIcons(SimWebView view) {
    this.view = view;
  }

  /** The page is another one, or going: a server that does not answer holds nothing of it. Main thread, as all here but `fetch`. */
  void left() {
    page++;
    for (PageFetch fetch : open) PageFiles.pool.execute(fetch::close);
  }

  void finished(long id, WebSettings settings) {
    int of = page;
    String userAgent = settings.getUserAgentString();
    boolean blocked = settings.getBlockNetworkLoads(), mixed = settings.getMixedContentMode() != WebSettings.MIXED_CONTENT_NEVER_ALLOW;
    Mac.evaluate(id, LINKS, true, said -> {
      if (of != page) return;
      String links;
      try {
        links = String.valueOf(new JSONTokener(said).nextValue());
      } catch (JSONException e) {
        return;
      }
      String[] all = links.split("\n");
      for (int i = 1; i < all.length && i <= 16; i++) {
        String url = all[i];
        if (url.regionMatches(true, 0, "data:", 0, 5)) PageFiles.pool.execute(() -> inside(of, url));
        if (!url.matches("(?i)https?://.*") || missing.contains(url)) continue;
        boolean secure = all[0].equals("https:") && !mixed;
        if (secure && plain(url)) continue;
        Map<String, String> headers = new LinkedHashMap<>();
        headers.put("Accept", "image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8");
        headers.put("User-Agent", userAgent);
        PageFiles.pool.execute(() -> fetch(of, url, headers, blocked, secure));
      }
    });
  }

  private void fetch(int of, String url, Map<String, String> headers, boolean blocked, boolean secure) {
    long since = System.nanoTime();
    if (of != page) return;
    try {
      if (view.asks()) {
        WebResourceResponse r = view.intercept(url, "GET", headers, false);
        if (r != null) {
          if (r.getData() != null) try (InputStream in = r.getData()) {
            if (r.getStatusCode() >= 400) refused(of, url, r.getStatusCode(), r.getReasonPhrase(), r.getMimeType(), r.getResponseHeaders() == null ? new LinkedHashMap<>() : r.getResponseHeaders());
            else show(of, in);
          }
          return;
        }
      } else {
        view.leaves(url);
      }
      if (blocked || !view.internet()) {
        then(of, () -> view.failedPart(url, "GET", blocked ? PageErrors.BLOCKED : PageErrors.OFFLINE));
        return;
      }
      PageProxy.Ask ask = PageHandled.asWebKit(new PageProxy.Ask("GET", url, null, headers));
      for (int led = 0; led <= 20; led++) {
        if (!PageFetch.answerable(ask)) return;
        PageProxy proxy = Mac.proxy();
        if (proxy == null) return;
        PageFetch fetch = new PageFetch(proxy);
        open.add(fetch);
        try (fetch) {
          if (of != page) return;
          PageProxy.Answer a = fetch.answer(ask, null);
          String to = PageFetch.leads(ask, a);
          if (to != null && to.matches("(?i)https?://.*")) {
            if (secure && plain(to)) return;
            ask = new PageProxy.Ask("GET", to, null, ask.headers());
            continue;
          }
          if (a.status() < 400) {
            show(of, a.body());
            return;
          }
          refused(of, url, a.status(), SimWebView.reason(a.status()), PageHandled.value(a.headers(), "Content-Type").split(";", 2)[0].strip(), a.headers());
          return;
        } finally {
          open.remove(fetch);
        }
      }
    } catch (IOException e) {
      then(of, () -> view.failedPart(url, "GET", PageErrors.of("NSURLErrorDomain", -1005, url, since)));
    } catch (RuntimeException e) {
      System.err.println("[apksim] webview: the icon " + url + ": " + e);
    }
  }

  /** Not for an https: page that allows no mixed content, by way of a redirect neither. */
  private static boolean plain(String url) {
    return url.regionMatches(true, 0, "http:", 0, 5);
  }

  private void refused(int of, String url, int status, String reason, String type, Map<String, String> headers) {
    then(of, () -> {
      if (status == 404) missing.add(url);
      view.iconRefused(url, status, reason, type, headers);
    });
  }

  /** The picture of a data: address, which nobody is asked for. */
  private void inside(int of, String url) {
    if (of != page || url.length() > MOST * 2) return;
    int comma = url.indexOf(',');
    if (comma < 0 || !url.substring(0, comma).toLowerCase(Locale.ROOT).endsWith(";base64")) return;
    try {
      show(of, new ByteArrayInputStream(Base64.getMimeDecoder().decode(Uri.decode(url.substring(comma + 1)))));
    } catch (IOException | IllegalArgumentException e) {
      // no picture, as one of a server's that is none
    }
  }

  private void show(int of, InputStream in) throws IOException {
    byte[] all = in.readNBytes(MOST + 1);
    if (of != page || all.length > MOST) return;
    BitmapFactory.Options bounds = new BitmapFactory.Options();
    bounds.inJustDecodeBounds = true;
    BitmapFactory.decodeByteArray(all, 0, all.length, bounds);
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0 || (long) bounds.outWidth * bounds.outHeight > 1024 * 1024) return;
    Bitmap icon = BitmapFactory.decodeByteArray(all, 0, all.length);
    if (icon != null) then(of, () -> view.icon(icon));
  }

  private void then(int of, Runnable r) {
    Mac.onMain(() -> {
      if (of == page) r.run();
    });
  }
}
