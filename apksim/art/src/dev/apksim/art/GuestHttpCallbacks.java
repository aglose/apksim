package dev.apksim.art;

import dev.apksim.net.HarFile.Header;
import java.io.*;
import java.net.*;
import java.util.*;
import javax.net.ssl.*;

/** Defaults belong to the guest. Never install app callbacks on the host JVM. */
final class GuestHttpCallbacks {
  private volatile Object cache, authenticator;
  private Authenticator delegate;

  private synchronized void setAuthenticator(Object app) {
    authenticator = app;
    delegate = null;
  }

  static GuestHttpCallbacks of(Vm vm) {
    return vm.state(GuestHttpCallbacks.class, ignored -> new GuestHttpCallbacks());
  }

  static void install(HostHooks.Table t) {
    String rc = "Ljava/net/ResponseCache;", auth = "Ljava/net/Authenticator;";
    t.on(rc, "getDefault()" + rc, (vm, self, a) -> of(vm).cache);
    t.on(rc, "setDefault(" + rc + ")V", (vm, self, a) -> { of(vm).cache = a[0]; return null; });
    t.on(auth, "getDefault()" + auth, (vm, self, a) -> of(vm).authenticator);
    t.on(auth, "setDefault(" + auth + ")V", (vm, self, a) -> { of(vm).setAuthenticator(a[0]); return null; });
    String host = "Ljava/lang/String;", args = "Ljava/net/InetAddress;I" + host.repeat(3);
    String extra = "Ljava/net/URL;Ljava/net/Authenticator$RequestorType;";
    for (String sig : List.of(args, host + args, host + args + extra, auth + host + args + extra)) {
      t.on(auth, "requestPasswordAuthentication(" + sig + ")Ljava/net/PasswordAuthentication;", (vm, self, a) -> {
        Object chosen = a.length == 9 && a[0] != null ? a[0] : of(vm).authenticator;
        if (chosen == null) return null;
        Authenticator app = (Authenticator) vm.bridge.toHost(chosen, Authenticator.class);
        int i = a.length == 5 ? 0 : a.length == 9 ? 2 : 1;
        return app.requestPasswordAuthenticationInstance(i == 0 ? null : (String) a[i - 1],
            (InetAddress) vm.bridge.toHost(a[i], InetAddress.class), (int) a[i + 1],
            (String) a[i + 2], (String) a[i + 3], (String) a[i + 4],
            a.length < 8 ? null : (URL) vm.bridge.toHost(a[i + 5], URL.class),
            a.length < 8 ? Authenticator.RequestorType.SERVER : (Authenticator.RequestorType) a[i + 6]);
      });
    }
  }

  static boolean hasCache(Vm vm) { return of(vm).cache != null; }

  static ResponseCache cache(Vm vm) {
    Object app = of(vm).cache;
    return app == null ? null : (ResponseCache) vm.bridge.toHost(app, ResponseCache.class);
  }

  static Authenticator authenticator(Vm vm) {
    GuestHttpCallbacks state = of(vm);
    return state.authenticator == null ? null : state.delegate(vm);
  }

  // The JDK keys its authentication cache by the authenticator. Give each installation its own
  // identity and give the callback a guest URL, so opening it still goes through GuestNet.
  private synchronized Authenticator delegate(Vm vm) {
    if (authenticator == null || delegate != null) return delegate;
    Authenticator app = (Authenticator) vm.bridge.toHost(authenticator, Authenticator.class);
    return delegate = new Authenticator() {
      @Override protected PasswordAuthentication getPasswordAuthentication() {
        URL url = getRequestingURL();
        try {
          if (url != null) url = GuestNet.url(vm, null, url.toExternalForm());
        } catch (IOException e) { return null; }
        return app.requestPasswordAuthenticationInstance(getRequestingHost(), getRequestingSite(),
            getRequestingPort(), getRequestingProtocol(), getRequestingPrompt(), getRequestingScheme(),
            url, getRequestorType());
      }
    };
  }

  record Hit(int status, String reason, List<Header> headers, InputStream body, SecureCacheResponse secure) {}

  static Hit lookup(ResponseCache cache, URI uri, String method, List<Header> sent) {
    try {
      CacheResponse hit = cache.get(uri, method, GuestRequest.multimap(sent, null));
      if (hit == null || ("https".equalsIgnoreCase(uri.getScheme()) && !(hit instanceof SecureCacheResponse))) return null;
      Map<String, List<String>> fields = hit.getHeaders();
      if (fields == null) return null;
      List<Header> headers = new ArrayList<>();
      String line = null;
      for (var field : fields.entrySet()) {
        if (field.getValue() == null) continue;
        for (String value : field.getValue()) {
          if (field.getKey() == null) line = value;
          else headers.add(new Header(field.getKey(), value));
        }
      }
      if (line == null || !line.startsWith("HTTP/")) return null;
      String[] parts = line.split(" ", 3);
      if (parts.length < 2 || !parts[1].matches("[1-5][0-9][0-9]")) return null;
      InputStream body = hit.getBody();
      return body == null ? null : new Hit(Integer.parseInt(parts[1]), parts.length == 3 ? parts[2] : "",
          List.copyOf(headers), body, hit instanceof SecureCacheResponse secure ? secure : null);
    } catch (IOException ignored) { return null; }
  }

  /** A partial read must never publish a truncated cache entry. Cache failures leave the live stream usable. */
  static InputStream store(ResponseCache cache, URI uri, HttpURLConnection connection, InputStream body) {
    CacheRequest request = null;
    try {
      request = cache.put(uri, connection);
      if (request == null) return body;
      OutputStream sink = request.getBody();
      if (sink != null) {
        long length = connection.getHeaderField("Transfer-Encoding") == null ? connection.getContentLengthLong() : -1;
        return new Copy(body, request, sink, "HEAD".equals(connection.getRequestMethod()) ? 0 : length);
      }
    } catch (IOException ignored) {
      if (request != null) request.abort();
    }
    return body;
  }

  private static final class Copy extends InputStream {
    final InputStream source;
    final CacheRequest request;
    final OutputStream sink;
    boolean done;

    long remaining;

    Copy(InputStream source, CacheRequest request, OutputStream sink, long length) {
      this.source = source;
      this.request = request;
      this.sink = sink;
      remaining = length;
      if (length == 0) copy(null, 0, -1);
    }

    private synchronized void abort() {
      if (!done) { done = true; request.abort(); }
    }

    private synchronized void copy(byte[] bytes, int offset, int count) {
      if (done) return;
      try {
        if (count < 0 && remaining > 0 || remaining >= 0 && count > remaining) { abort(); return; }
        if (count > 0) {
          sink.write(bytes, offset, count);
          if (remaining >= 0) remaining -= count;
        }
        if (count < 0 || remaining == 0) { sink.close(); done = true; }
      } catch (IOException ignored) { abort(); }
    }

    @Override public int read() throws IOException {
      byte[] one = new byte[1];
      return read(one, 0, 1) < 0 ? -1 : one[0] & 255;
    }
    @Override public int read(byte[] bytes, int offset, int length) throws IOException {
      try {
        int n = source.read(bytes, offset, length);
        copy(bytes, offset, n);
        return n;
      } catch (IOException e) { abort(); throw e; }
    }
    @Override public int available() throws IOException { return source.available(); }
    @Override public void close() throws IOException {
      try { abort(); } finally { source.close(); }
    }
  }
}
