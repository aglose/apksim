package dev.apksim.webview;

import android.content.res.AssetManager;
import android.net.Uri;
import android.webkit.WebResourceResponse;
import android.webkit.WebViewClient;
import dev.apksim.net.PageProxy;
import java.io.ByteArrayInputStream;
import java.io.EOFException;
import java.io.FileInputStream;
import java.io.FilterInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.PushbackInputStream;
import java.io.SequenceInputStream;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.Future;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * WebViewClient.shouldInterceptRequest: PageProxy asks here about each request before its server hears of it, and {@link PageFiles}
 * about a file. The app's code runs on threads of its own, one for each request that waits, as on a device: it may take its time,
 * and nothing of apksim's is locked meanwhile.
 */
final class PageRequests {
  private PageRequests() {}

  /** On what the Mac's media system asks for, and on nothing else. */
  private static final String MEDIA = "x-playback-session-id";

  /** What WebKit says that Chromium keeps from the app, or does not say at all by then. */
  private static final Set<String> UNSAID = Set.of("host", "connection", "cookie", "accept-encoding", "accept-language", "content-length", "priority", MEDIA);

  private static final Map<Class<?>, Boolean> ASKS = new ConcurrentHashMap<>();

  /** Whether this client has a shouldInterceptRequest of its own: only then are requests read. */
  static boolean asks(WebViewClient client) {
    return client != null && ASKS.computeIfAbsent(client.getClass(), c -> {
      try {
        for (Class<?> last : new Class<?>[] {android.webkit.WebResourceRequest.class, String.class}) {
          if (c.getMethod("shouldInterceptRequest", android.webkit.WebView.class, last).getDeclaringClass() != WebViewClient.class) return true;
        }
        return false;
      } catch (NoSuchMethodException e) {
        throw new AssertionError(e);
      } catch (LinkageError e) {  // a client that names a class the app lacks, in some method nobody calls: WebView does not look
        return true;
      }
    });
  }

  static PageProxy.Answer ask(PageProxy.Ask a) throws IOException {
    SimWebView v = of(a);
    if (v == null) return null;
    Map<String, String> headers = new LinkedHashMap<>();
    a.headers().forEach((name, value) -> {
      String n = name.toLowerCase(Locale.ROOT);
      if (!UNSAID.contains(n) && !n.startsWith("sec-fetch-")) headers.put(name, value);
    });
    // Only Chromium says so of the app's own loads too: Capacitor and others know a page by it.
    if (headers.entrySet().stream().anyMatch(h -> h.getKey().equalsIgnoreCase("Accept") && h.getValue().startsWith("text/html,application/xhtml+xml")))
      headers.putIfAbsent("Upgrade-Insecure-Requests", "1");
    boolean main = a.view() != null && a.view().endsWith(".1");
    Future<WebResourceResponse> f = PageFiles.pool.submit(() -> v.intercept(a.url(), a.method(), headers, main, true));
    WebResourceResponse r;
    try {
      r = f.get();
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new IOException("interrupted");
    } catch (ExecutionException e) {  // the app's own exception, which its main thread has by now
      throw new IOException(e.getCause());
    }
    return r == null ? null : part(a, answer(r));
  }

  /** WebKit omits the mark on a preflight. Only consider views of the store that made the connection. */
  private static SimWebView of(PageProxy.Ask a) {
    if (a.view() != null) {
      SimWebView v = Mac.marked(a.view());
      return v != null && v.profileId() == a.profile() ? v : null;
    }
    String origin = a.headers().get("Origin");
    if (origin == null || !a.method().equals("OPTIONS")) return null;  // of a view whose client does not ask
    List<SimWebView> all = Mac.views(a.profile());
    if (all.size() == 1) return all.get(0);
    for (SimWebView v : all) if (v.asks() && v.isAt(origin)) return v;
    return null;
  }

  /** What `r` says as a server would. */
  static PageProxy.Answer answer(WebResourceResponse r) {
    boolean nothing = r.getData() == null;
    int status = nothing ? 404 : r.getStatusCode() == 0 ? 200 : r.getStatusCode();
    Map<String, String> headers = new LinkedHashMap<>();
    String mime = r.getMimeType(), encoding = r.getEncoding();
    boolean typed = mime != null && !mime.isEmpty();
    if (typed) headers.put("Content-Type", encoding == null || encoding.isEmpty() || mime.contains(";") ? mime : mime + "; charset=" + encoding);
    if (r.getResponseHeaders() != null) {
      r.getResponseHeaders().forEach((name, value) -> {
        if (name != null && value != null && !(typed && name.equalsIgnoreCase("Content-Type"))) headers.put(name, value);
      });
    }
    String reason = nothing ? "Not Found" : r.getReasonPhrase();
    return new PageProxy.Answer(status, reason == null || reason.isEmpty() ? "OK" : reason, headers, r.getData());
  }

  private static final Pattern RANGE = Pattern.compile("bytes=(\\d{1,18})-(\\d{0,18})");
  private static final int MOST = 64 << 20;

  /**
   * The part of the app's answer that was asked for. As in Chromium the app gives all of it, whatever its status and headers say (Capacitor
   * answers 206 with the whole file), and the page has what is there from where the part begins; a stream with nothing from there is no answer.
   * But the Mac's player takes only a server's answer: 206, with how much it is a part of, and that much. So the stream is read to its end
   * where it does not say how long it is. And it asks for more parts than a device's, so there one the app has skipped or cut itself is taken as it is.
   */
  private static PageProxy.Answer part(PageProxy.Ask a, PageProxy.Answer whole) throws IOException {
    String range = null;
    boolean media = false;
    for (Map.Entry<String, String> h : a.headers().entrySet()) {
      if (h.getKey().equalsIgnoreCase("Range")) range = h.getValue();
      media |= h.getKey().equalsIgnoreCase(MEDIA);
    }
    Matcher m = range == null ? null : RANGE.matcher(range);
    if (m == null || !m.matches() || whole.body() == null || whole.status() != 200 && whole.status() != 206) return whole;
    long from = Long.parseLong(m.group(1)), to = m.group(2).isEmpty() ? Long.MAX_VALUE - 1 : Long.parseLong(m.group(2));
    if (to < from) return whole;
    InputStream in = whole.body();
    try {
      if (!media) {
        if (from == 0) return whole;
        skip(in, from);
        PushbackInputStream rest = new PushbackInputStream(in);
        int first = rest.read();
        if (first < 0) throw new EOFException("the app's answer ends where the part that was asked for begins");
        rest.unread(first);
        return new PageProxy.Answer(whole.status(), whole.reason(), whole.headers(), rest);
      }
      Map<String, String> headers = new LinkedHashMap<>(whole.headers());
      String said = null;
      for (Map.Entry<String, String> h : whole.headers().entrySet()) if (h.getKey().equalsIgnoreCase("Content-Range")) said = h.getValue();
      headers.keySet().removeIf(n -> n.equalsIgnoreCase("Content-Range") || n.equalsIgnoreCase("Accept-Ranges"));
      Matcher s = said == null ? null : SAID.matcher(said);
      long end = -1, total = -1;  // as the app says them
      if (s != null && s.matches() && Long.parseLong(s.group(1)) == from && Long.parseLong(s.group(2)) >= from && Long.parseLong(s.group(2)) < Long.parseLong(s.group(3))) {
        end = Long.parseLong(s.group(2));
        total = Long.parseLong(s.group(3));
      }
      long size = sized(in) ? in.available() : -1;
      boolean there = total >= 0 && from == 0 && size < 0;  // the stream begins with the part, whether it is all of the file or not
      if (size < 0 && !there) {
        int most = total < 0 ? MOST : (int) Math.min(MOST, total - from + 1);  // one more than a stream the app has skipped can have
        byte[] all = in.readNBytes(most);
        if (all.length < most) {
          in.close();
          in = new ByteArrayInputStream(all);
          size = all.length;
        } else {
          in = new SequenceInputStream(new ByteArrayInputStream(all), in);
          if (total < 0) return new PageProxy.Answer(200, "OK", headers, in);
          size = total;
        }
      }
      there |= total >= 0 && size != total && (size == end - from + 1 || size == total - from);
      if (there) {
        size = total;
        to = Math.min(to, end);
      }
      to = Math.min(to, size - 1);
      headers.put("Accept-Ranges", "bytes");
      headers.put("Content-Range", from < size ? "bytes " + from + "-" + to + "/" + size : "bytes */" + size);
      if (from < size && !there) skip(in, from);
      return new PageProxy.Answer(from < size ? 206 : 416, from < size ? "Partial Content" : "Range Not Satisfiable", headers, new Part(in, from < size ? to - from + 1 : 0));
    } catch (IOException | RuntimeException e) {
      in.close();
      throw e;
    }
  }

  private static final Pattern SAID = Pattern.compile("bytes (\\d{1,18})-(\\d{1,18})/(\\d{1,18})");

  /** Whether what is available of a stream is all there is of it: not so of a pipe, which has what was written until now. */
  private static boolean sized(InputStream in) {
    if (in instanceof ByteArrayInputStream || in instanceof AssetManager.AssetInputStream) return true;
    if (!(in instanceof FileInputStream f)) return false;
    try {
      f.getChannel().position();
      return true;
    } catch (IOException | RuntimeException e) {
      return false;
    }
  }

  /** To where a part begins, which has to be within the stream. */
  private static void skip(InputStream in, long from) throws IOException {
    for (long left = from; left > 0; ) {
      long n = in.skip(left);
      if (n <= 0) {
        if (in.read() < 0) throw new EOFException("the app's answer ends before the part that was asked for");
        n = 1;
      }
      left -= n;
    }
  }

  private static final class Part extends FilterInputStream {
    private long left;

    Part(InputStream in, long length) {
      super(in);
      left = length;
    }

    @Override public int read() throws IOException {
      int b = left > 0 ? in.read() : -1;
      if (b >= 0) left--;
      return b;
    }

    @Override public int read(byte[] b, int off, int len) throws IOException {
      if (len == 0) return 0;
      int n = left > 0 ? in.read(b, off, (int) Math.min(len, left)) : -1;
      if (n > 0) left -= n;
      return n;
    }
  }

  /** Whether `intercept` is asked about this address, or something in between does not let it. Only where the client has the method. */
  static boolean asked(String scheme, String url) {
    Uri uri = Uri.parse(url);
    if (scheme.equals("file")) return !PageFiles.ofTheApk(uri.getPath());
    PageProxy proxy = Mac.proxy;
    String host = uri.getHost();
    return List.of("http", "https").contains(scheme) && proxy != null && host != null
        && (proxy.asks(host, scheme.equals("https")) || (!dev.apksim.HostOs.MAC && host.equalsIgnoreCase("localhost")));
  }
}
