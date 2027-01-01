package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.webview.Mac;
import java.io.*;
import java.net.Socket;
import java.net.URLConnection;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Handles EV_TASK (file/content), EV_WEB_TASK (http/https), EV_TASK_GONE, and EV_FETCH for ART WebView. */
final class WebRequests {
  private static final int UNKNOWN = -1, LOST = -1005, NO_BODY = -1021, LED = 1;
  private static final String MEDIA = "x-playback-session-id";
  private static final Set<String> UNSAID = Set.of("host", "connection", "cookie", "accept-encoding",
      "accept-language", "content-length", "priority", MEDIA);
  private static final Set<String> HOP_BY_HOP = Set.of("connection", "keep-alive", "proxy-connection",
      "transfer-encoding", "upgrade", "te", "trailer");
  private static final Set<String> CORS_SAFE = Set.of("accept", "accept-language", "content-language", "range",
      "host", "origin", "referer", "user-agent", "cookie", "connection", "accept-encoding", "cache-control",
      "pragma", "priority", "dnt", "upgrade-insecure-requests", "if-modified-since", "if-none-match",
      "if-match", "if-unmodified-since", "if-range", MEDIA);
  private static final Set<String> CORS_SAFE_CT = Set.of("application/x-www-form-urlencoded",
      "multipart/form-data", "text/plain");
  private static final Pattern RANGE = Pattern.compile("bytes=(\\d{1,18})-(\\d{0,18})");
  private static final Pattern SAID = Pattern.compile("bytes (\\d{1,18})-(\\d{1,18})/(\\d{1,18})");
  private static final int MOST = 64 << 20;

  private static final AtomicInteger threads = new AtomicInteger();
  static final ExecutorService pool = Executors.newCachedThreadPool(r -> {
    Thread t = new Thread(r, "apksim-webview-io-" + threads.incrementAndGet());
    t.setDaemon(true);
    return t;
  });

  private static final class Call {
    private Socket socket;
    private Closeable stream;
    private boolean gone;

    synchronized void track(Socket s) throws IOException {
      if (gone) { s.close(); throw new IOException("cancelled"); }
      socket = s;
    }

    synchronized void track(Closeable s) throws IOException {
      if (gone) { s.close(); throw new IOException("cancelled"); }
      stream = s;
    }

    synchronized boolean cancelled() { return gone; }

    synchronized void end() {
      gone = true;
      closeQuietly(socket);
      closeQuietly(stream);
    }
  }

  private static final Map<Long, Call> calls = new ConcurrentHashMap<>();

  static {
    Mac.onTaskGone = WebRequests::gone;
  }

  static void gone(long key) {
    Call c = calls.remove(key);
    if (c != null) pool.execute(c::end);
  }

  static boolean local(String scheme) { return scheme.equals("file") || scheme.equals("content"); }
  static boolean ofTheApk(String path) { return path != null && (path.startsWith("/android_asset/") || path.startsWith("/android_res/")); }
  /** What a device opens without a word to the app: it asks, and says onLoadResource, only where there is nothing. */
  static boolean unasked(String scheme, String path) { return scheme.equals("content") || scheme.equals("file") && ofTheApk(path); }
  // ---- EV_TASK (file:// and content://) ----

  static void startFile(Web v, long key, String url, String range, boolean main) {
    pool.execute(() -> {
      int failed = WebErrors.FILE_DENIED;
      try {
        if (v != null && !v.isDestroyed()) {
          Obj uri = GuestUri.parse(url);
          String scheme = str(v.vm.call(uri, "getScheme", "()Ljava/lang/String;"));
          String path = str(v.vm.call(uri, "getPath", "()Ljava/lang/String;"));
          boolean first = "file".equalsIgnoreCase(scheme) && !ofTheApk(path);
          if (first && v.allowFileAccess() && answerInterceptedFile(v, key, url, range, main)) {
            failed = 0;
          } else {
            try {
              failed = answerFile(v, key, uri, scheme, path, range);
            } catch (FileNotFoundException | SecurityException e) {
              if (first || !answerMissingFile(v, key, url, range, main)) throw e;
              failed = 0;
            } catch (Vm.Thrown t) {
              // Whatever a provider throws is nothing there (AndroidProtocolHandler).
              if (first || !answerMissingFile(v, key, url, range, main)) {
                Throwable cause = t.getCause();
                throw cause instanceof FileNotFoundException || cause instanceof SecurityException ? (Exception) cause : t;
              }
              failed = 0;
            }
          }
        }
      } catch (FileNotFoundException e) {
        failed = WebErrors.FILE_NOT_FOUND;
      } catch (SecurityException e) {
        failed = WebErrors.FILE_DENIED;
      } catch (IOException e) {
        failed = WebErrors.FILE_BROKEN;
      } catch (Throwable e) {
        System.err.println("[apksim] webview: " + url + ": " + e);
        failed = WebErrors.FILE_BROKEN;
      }
      Mac.nativeTaskEnd(key, failed);
    });
  }

  /** There is nothing at `url`, which the app hears of only now, as on a device. */
  private static boolean answerMissingFile(Web v, long key, String url, String range, boolean main) throws IOException {
    if (!v.asks()) v.leaves(url);
    return answerInterceptedFile(v, key, url, range, main);
  }

  private static boolean answerInterceptedFile(Web v, long key, String url, String range, boolean main) throws IOException {
    Map<String, String> headers = range.isEmpty() ? new LinkedHashMap<>() : new LinkedHashMap<>(Map.of("Range", range));
    Obj r = v.intercept(url, "GET", headers, main, true);
    if (r == null) return false;
    Answer a = answer(v.vm, r);
    try (InputStream in = a.body) {
      if (!Mac.nativeTaskAnswer(key, a.status, list(a.headers)) || in == null) return true;
      byte[] piece = new byte[65536];
      for (int n; (n = in.read(piece)) >= 0; ) if (n > 0 && !Mac.nativeTaskData(key, piece, n)) return true;
    }
    return true;
  }

  private record Found(InputStream in, String type, long length) {}

  private static int answerFile(Web v, long key, Obj uri, String scheme, String path, String range) throws IOException {
    Vm vm = v.vm;
    Found found;
    if ("content".equalsIgnoreCase(scheme)) {
      if (!v.allowContentAccess()) return WebErrors.FILE_DENIED;
      found = openContent(vm, v.context, uri);
    } else if (path.startsWith("/android_asset/")) {
      String rel = path.substring("/android_asset/".length());
      if (rel.isEmpty() || rel.endsWith("/")) throw new FileNotFoundException(path);
      Object assets = vm.call(v.context, "getAssets", "()Landroid/content/res/AssetManager;");
      Object stream = callIO(() -> vm.call(assets, "open", "(Ljava/lang/String;)Ljava/io/InputStream;", rel));
      InputStream in = adaptStream(vm, stream);
      found = new Found(in, null, in.available());
    } else if (path.startsWith("/android_res/")) {
      InputStream in = openResource(vm, v.context, path);
      found = new Found(in, null, in.available());
    } else {
      if (!v.allowFileAccess()) return WebErrors.FILE_DENIED;
      Obj file = vm.construct("Ljava/io/File;", "(Ljava/lang/String;)V", path);
      if ((int) vm.call(file, "isFile", "()Z") == 0) throw new FileNotFoundException(path);
      long length = (long) vm.call(file, "length", "()J");
      found = new Found(vm.storage.open(path), null, length);
    }
    try (InputStream in = new BufferedInputStream(found.in, 65536)) {
      String type = found.type != null ? found.type : mimeType(path, in);
      long from = 0, to = found.length - 1;
      Matcher part = RANGE.matcher(range);
      boolean some = found.length > 0 && part.matches() && Long.parseLong(part.group(1)) <= to
          && (part.group(2).isEmpty() || Long.parseLong(part.group(2)) >= Long.parseLong(part.group(1)));
      if (some) {
        from = Long.parseLong(part.group(1));
        if (!part.group(2).isEmpty()) to = Math.min(to, Long.parseLong(part.group(2)));
        skipFully(in, from);
      }
      if (!Mac.nativeTaskResponse(key, type, some ? to - from + 1 : found.length,
          some ? "bytes " + from + "-" + to + "/" + found.length : null)) return 0;
      byte[] piece = new byte[65536];
      long left = some ? to - from + 1 : Long.MAX_VALUE;
      for (int n; left > 0 && (n = in.read(piece, 0, (int) Math.min(left, piece.length))) >= 0; left -= n) {
        if (n > 0 && !Mac.nativeTaskData(key, piece, n)) return 0;
      }
    }
    return 0;
  }

  private static Found openContent(Vm vm, Object context, Obj uri) throws IOException {
    Object resolver = vm.call(context, "getContentResolver", "()Landroid/content/ContentResolver;");
    String type = (String) callIO(() -> vm.call(resolver, "getType", "(Landroid/net/Uri;)Ljava/lang/String;", uri));
    Object afd = callIO(() -> vm.call(resolver, "openAssetFileDescriptor",
        "(Landroid/net/Uri;Ljava/lang/String;)Landroid/content/res/AssetFileDescriptor;", uri, "r"));
    if (afd == null) throw new FileNotFoundException(uri.toString());
    long length = (long) vm.call(afd, "getLength", "()J");
    Object stream = callIO(() -> vm.call(afd, "createInputStream", "()Ljava/io/FileInputStream;"));
    return new Found(adaptStream(vm, stream), type, length);
  }

  private static InputStream openResource(Vm vm, Object context, String path) throws IOException {
    String[] parts = path.split("/");
    if (parts.length != 4) throw new FileNotFoundException(path);
    int dot = parts[3].indexOf('.');
    String resName = dot < 0 ? parts[3] : parts[3].substring(0, dot);
    Object resources = vm.call(context, "getResources", "()Landroid/content/res/Resources;");
    int id = (int) vm.call(resources, "getIdentifier", "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)I",
        resName, parts[2], vm.framework.context.pkg);
    if (id == 0) throw new FileNotFoundException(path);
    Obj value = vm.construct("Landroid/util/TypedValue;");
    vm.call(resources, "getValue", "(ILandroid/util/TypedValue;Z)V", id, value, 1);
    if ((int) Beans.value(value, "type", "I") != 3) throw new FileNotFoundException(path);
    Object stream = callIO(() -> vm.call(resources, "openRawResource", "(I)Ljava/io/InputStream;", id));
    if (stream == null) throw new FileNotFoundException(path);
    return adaptStream(vm, stream);
  }

  // ---- EV_WEB_TASK (http:// and https://) ----

  static void startWeb(Web v, long id, long key, String[] asked, boolean main, boolean led) {
    Call call = new Call();
    calls.put(key, call);
    pool.execute(() -> {
      int failed = UNKNOWN;
      try {
        if (v != null && !v.isDestroyed()) failed = answerWeb(v, id, key, call, asked, main, led);
      } catch (WebTransport.TransportException e) {
        failed = e.nsError;
      } catch (IOException e) {
        failed = LOST;
      } catch (Throwable e) {
        System.err.println("[apksim] webview: " + (asked.length > 0 ? asked[0] : "?") + ": " + e);
      } finally {
        calls.remove(key, call);
      }
      if (failed != LED) Mac.nativeTaskEnd(key, failed);
    });
  }

  private static int answerWeb(Web v, long id, long key, Call call, String[] asked, boolean main, boolean led) throws IOException {
    int hash = asked[0].indexOf('#');
    String url = hash < 0 ? asked[0] : asked[0].substring(0, hash);
    String method = asked[1];
    Map<String, String> headers = new LinkedHashMap<>();
    for (int i = 2; i + 1 < asked.length; i += 2) {
      if (!asked[i].equalsIgnoreCase("X-Apksim-View")) headers.put(asked[i], asked[i + 1]);
    }
    boolean redirected = led || v.vm.webTransport.ledTo(id, url);
    if (!main && !redirected && !method.equalsIgnoreCase("OPTIONS") && !preflight(v, url, method, headers, call)) {
      return LOST;
    }
    if (!redirected) {
      Answer app = tryIntercept(v, url, method, headers, main);
      if (app != null) {
        Map<String, String> outHeaders = new LinkedHashMap<>();
        app.headers.forEach((name, value) -> {
          if (!HOP_BY_HOP.contains(name.toLowerCase(Locale.ROOT))) outHeaders.put(name, value);
        });
        return send(key, call, url, method, app.status, outHeaders, app.body, main);
      }
    }
    byte[] body = List.of("GET", "HEAD").contains(method) ? null : Mac.nativeTaskBody(key);
    if (body == null && value(headers, "Content-Type").toLowerCase(Locale.ROOT).startsWith("multipart/")) {
      return NO_BODY;
    }
    String cookie = v.cookieFor(url);
    try (WebTransport.Response res = v.vm.webTransport.fetch(v.vm, v.profileId(), url, method, headers, body, cookie,
        setCookie -> v.keepCookie(url, setCookie), sock -> { try { call.track(sock); } catch (IOException e) { throw new UncheckedIOException(e); } })) {
      String to = WebTransport.redirectTarget(url, res);
      if (to != null) {
        v.vm.webTransport.leads(id, to);
        Mac.nativeTaskRedirect(key, res.status(), list(res.headers()), to);
        return LED;
      }
      return send(key, call, url, method, res.status(), res.headers(), res.body(), main);
    } catch (UncheckedIOException e) {
      throw e.getCause();
    }
  }

  private static boolean preflight(Web v, String url, String method, Map<String, String> headers, Call call) throws IOException {
    String origin = value(headers, "Origin");
    if (origin.isEmpty() || origin.equals("null")) return true;
    String targetOrigin = originOf(url);
    if (targetOrigin == null || origin.equalsIgnoreCase(targetOrigin)) return true;
    List<String> unsafe = new ArrayList<>();
    for (var h : headers.entrySet()) {
      String n = h.getKey().toLowerCase(Locale.ROOT);
      if (CORS_SAFE.contains(n) || n.startsWith("sec-")) continue;
      if (n.equals("content-type")) {
        String essence = h.getValue().split(";", 2)[0].strip().toLowerCase(Locale.ROOT);
        if (CORS_SAFE_CT.contains(essence)) continue;
      }
      unsafe.add(n);
    }
    String upper = method.toUpperCase(Locale.ROOT);
    boolean simpleMethod = upper.equals("GET") || upper.equals("HEAD") || upper.equals("POST");
    if (simpleMethod && unsafe.isEmpty()) return true;
    Collections.sort(unsafe);
    Map<String, String> pre = new LinkedHashMap<>();
    pre.put("Origin", origin);
    pre.put("Access-Control-Request-Method", upper);
    if (!unsafe.isEmpty()) pre.put("Access-Control-Request-Headers", String.join(", ", unsafe));
    String ua = value(headers, "User-Agent");
    if (!ua.isEmpty()) pre.put("User-Agent", ua);
    int status;
    Map<String, String> respHeaders;
    Answer app = tryIntercept(v, url, "OPTIONS", pre, false);
    if (app != null) {
      status = app.status;
      respHeaders = app.headers;
      if (app.body != null) closeQuietly(app.body);
    } else {
      try (WebTransport.Response res = v.vm.webTransport.fetch(v.vm, v.profileId(), url, "OPTIONS", pre, null, null,
          ignored -> {}, sock -> { try { call.track(sock); } catch (IOException e) { throw new UncheckedIOException(e); } })) {
        status = res.status();
        respHeaders = res.headers();
      } catch (UncheckedIOException e) {
        throw e.getCause();
      }
    }
    if (status < 200 || status >= 300) return false;
    String acao = value(respHeaders, "Access-Control-Allow-Origin");
    if (!acao.equals("*") && !acao.equalsIgnoreCase(origin)) return false;
    if (!simpleMethod) {
      String acam = value(respHeaders, "Access-Control-Allow-Methods");
      Set<String> allowedMethods = new HashSet<>();
      for (String part : acam.split(",")) allowedMethods.add(part.strip().toUpperCase(Locale.ROOT));
      if (!allowedMethods.contains("*") && !allowedMethods.contains(upper)) return false;
    }
    if (!unsafe.isEmpty()) {
      String acah = value(respHeaders, "Access-Control-Allow-Headers");
      Set<String> allowed = new HashSet<>();
      for (String part : acah.split(",")) allowed.add(part.strip().toLowerCase(Locale.ROOT));
      if (!allowed.contains("*")) {
        for (String req : unsafe) if (!allowed.contains(req)) return false;
      }
    }
    return true;
  }

  private static String originOf(String url) {
    try {
      java.net.URL u = new java.net.URL(url);
      String sc = u.getProtocol().toLowerCase(Locale.ROOT);
      int p = u.getPort();
      int def = sc.equals("https") ? 443 : 80;
      return sc + "://" + u.getHost().toLowerCase(Locale.ROOT) + (p < 0 || p == def ? "" : ":" + p);
    } catch (java.net.MalformedURLException e) {
      return null;
    }
  }

  private static Answer tryIntercept(Web v, String url, String method, Map<String, String> rawHeaders, boolean main) throws IOException {
    if (!v.asks() || WebTransport.thisMacHost(url)) {
      v.leaves(url);
      return null;
    }
    Map<String, String> filtered = new LinkedHashMap<>();
    rawHeaders.forEach((name, value) -> {
      String n = name.toLowerCase(Locale.ROOT);
      if (!UNSAID.contains(n) && !n.startsWith("sec-fetch-")) filtered.put(name, value);
    });
    if (filtered.entrySet().stream().anyMatch(h -> h.getKey().equalsIgnoreCase("Accept")
        && h.getValue().startsWith("text/html,application/xhtml+xml"))) {
      filtered.putIfAbsent("Upgrade-Insecure-Requests", "1");
    }
    Obj r = v.intercept(url, method, filtered, main, true);
    if (r == null) return null;
    return part(rawHeaders, answer(v.vm, r));
  }

  // ---- EV_FETCH (<a download>) ----

  static void downloadFile(Web v, long id, String[] asked) {
    if (v == null || v.isDestroyed() || asked.length < 2) return;
    pool.execute(() -> {
      int hash = asked[0].indexOf('#');
      String url = hash < 0 ? asked[0] : asked[0].substring(0, hash);
      String method = asked[1];
      Map<String, String> headers = new LinkedHashMap<>();
      for (int i = 2; i + 1 < asked.length; i += 2) {
        if (!asked[i].equalsIgnoreCase("X-Apksim-View")) headers.put(asked[i], asked[i + 1]);
      }
      try {
        for (int hops = 0; hops <= 20; hops++) {
          Answer app = hops > 0 ? null : tryIntercept(v, url, method, headers, false);
          if (app != null) {
            if (app.body != null) app.body.close();
            reportDownload(v, url, app.status, app.headers);
            return;
          }
          String current = url;
          String cookie = v.cookieFor(current);
          try (WebTransport.Response res = v.vm.webTransport.fetch(v.vm, v.profileId(), current, method, headers, null, cookie,
              setCookie -> v.keepCookie(current, setCookie), ignored -> {})) {
            String to = WebTransport.redirectTarget(url, res);
            if (to == null) {
              reportDownload(v, url, res.status(), res.headers());
              return;
            }
            if (!to.matches("(?i)https?:.*")) return;
            url = to;
            method = "GET";
            String ua = value(headers, "User-Agent");
            headers = ua.isEmpty() ? Map.of() : Map.of("User-Agent", ua);
          }
        }
      } catch (IOException | RuntimeException ignored) {}
    });
  }

  private static void reportDownload(Web v, String url, int status, Map<String, String> headers) {
    if (status >= 400) return;
    String length = value(headers, "Content-Length");
    String type = value(headers, "Content-Type").split(";", 2)[0].strip();
    String disposition = value(headers, "Content-Disposition");
    v.download(url, disposition, type, length.matches("[0-9]{1,18}") ? Long.parseLong(length) : -1);
  }

  // ---- Response conversion, range slicing, streaming ----

  static final class Answer {
    final int status;
    final String reason;
    final Map<String, String> headers;
    final InputStream body;
    final boolean sized;
    Answer(int status, String reason, Map<String, String> headers, InputStream body, boolean sized) {
      this.status = status; this.reason = reason; this.headers = headers; this.body = body; this.sized = sized;
    }
  }

  static Answer answer(Vm vm, Obj r) {
    Object data = vm.call(r, "getData", "()Ljava/io/InputStream;");
    boolean nothing = data == null;
    int code = (int) vm.call(r, "getStatusCode", "()I");
    int status = nothing ? 404 : code == 0 ? 200 : code;
    Map<String, String> headers = new LinkedHashMap<>();
    String mime = (String) vm.call(r, "getMimeType", "()Ljava/lang/String;");
    String encoding = (String) vm.call(r, "getEncoding", "()Ljava/lang/String;");
    boolean typed = mime != null && !mime.isEmpty();
    if (typed) headers.put("Content-Type", encoding == null || encoding.isEmpty() || mime.contains(";") ? mime : mime + "; charset=" + encoding);
    Object map = vm.call(r, "getResponseHeaders", "()Ljava/util/Map;");
    if (map instanceof Map<?, ?> m) {
      m.forEach((k, val) -> {
        if (k != null && val != null && !(typed && k.toString().equalsIgnoreCase("Content-Type")))
          headers.put(k.toString(), val.toString());
      });
    } else if (map instanceof Obj o) {
      Object entries = vm.call(o, "entrySet", "()Ljava/util/Set;");
      Object it = vm.call(entries, "iterator", "()Ljava/util/Iterator;");
      while ((int) vm.call(it, "hasNext", "()Z") != 0) {
        Object entry = vm.call(it, "next", "()Ljava/lang/Object;");
        Object k = vm.call(entry, "getKey", "()Ljava/lang/Object;");
        Object val = vm.call(entry, "getValue", "()Ljava/lang/Object;");
        if (k != null && val != null && !(typed && k.toString().equalsIgnoreCase("Content-Type")))
          headers.put(k.toString(), val.toString());
      }
    }
    String reason = nothing ? "Not Found" : (String) vm.call(r, "getReasonPhrase", "()Ljava/lang/String;");
    InputStream in = nothing ? null : adaptStream(vm, data);
    return new Answer(status, reason == null || reason.isEmpty() ? "OK" : reason, headers, in, isSized(data));
  }

  private static Answer part(Map<String, String> reqHeaders, Answer whole) throws IOException {
    String range = null;
    boolean media = false;
    for (var h : reqHeaders.entrySet()) {
      if (h.getKey().equalsIgnoreCase("Range")) range = h.getValue();
      media |= h.getKey().equalsIgnoreCase(MEDIA);
    }
    Matcher m = range == null ? null : RANGE.matcher(range);
    if (m == null || !m.matches() || whole.body == null || whole.status != 200 && whole.status != 206) return whole;
    long from = Long.parseLong(m.group(1)), to = m.group(2).isEmpty() ? Long.MAX_VALUE - 1 : Long.parseLong(m.group(2));
    if (to < from) return whole;
    InputStream in = whole.body;
    try {
      if (!media) {
        if (from == 0) return whole;
        skipFully(in, from);
        PushbackInputStream rest = new PushbackInputStream(in);
        int first = rest.read();
        if (first < 0) throw new EOFException("stream ends before range");
        rest.unread(first);
        return new Answer(whole.status, whole.reason, whole.headers, rest, false);
      }
      Map<String, String> headers = new LinkedHashMap<>(whole.headers);
      String said = null;
      for (var h : whole.headers.entrySet()) if (h.getKey().equalsIgnoreCase("Content-Range")) said = h.getValue();
      headers.keySet().removeIf(n -> n.equalsIgnoreCase("Content-Range") || n.equalsIgnoreCase("Accept-Ranges"));
      Matcher s = said == null ? null : SAID.matcher(said);
      long end = -1, total = -1;
      if (s != null && s.matches() && Long.parseLong(s.group(1)) == from && Long.parseLong(s.group(2)) >= from
          && Long.parseLong(s.group(2)) < Long.parseLong(s.group(3))) {
        end = Long.parseLong(s.group(2));
        total = Long.parseLong(s.group(3));
      }
      long size = whole.sized ? in.available() : -1;
      boolean there = total >= 0 && from == 0 && size < 0;
      if (size < 0 && !there) {
        int most = total < 0 ? MOST : (int) Math.min(MOST, total - from + 1);
        byte[] all = in.readNBytes(most);
        if (all.length < most) {
          in.close();
          in = new ByteArrayInputStream(all);
          size = all.length;
        } else {
          in = new SequenceInputStream(new ByteArrayInputStream(all), in);
          if (total < 0) return new Answer(200, "OK", headers, in, false);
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
      if (from < size && !there) skipFully(in, from);
      return new Answer(from < size ? 206 : 416, from < size ? "Partial Content" : "Range Not Satisfiable",
          headers, new PartStream(in, from < size ? to - from + 1 : 0), false);
    } catch (IOException | RuntimeException e) {
      in.close();
      throw e;
    }
  }

  private static int send(long key, Call call, String url, String method, int status,
      Map<String, String> headers, InputStream from, boolean main) throws IOException {
    boolean none = method.equals("HEAD") || status == 204 || status == 304;
    if (from != null) call.track(from);
    try (InputStream closeMe = from) {
      InputStream in = from == null || none ? InputStream.nullInputStream() : from;
      byte[] piece = new byte[1 << 16];
      int first = 0;
      Map<String, String> all = new LinkedHashMap<>(headers);
      if (value(all, "Content-Type").isEmpty() && status != 204) {
        first = in.readNBytes(piece, 0, 16);
        String path = urlPath(url);
        String type = first == 0 ? "text/plain" : mimeType(path, new ByteArrayInputStream(piece, 0, first));
        all.put("Content-Type", main && type.equals("application/octet-stream") ? "text/plain" : type);
      }
      if (call.cancelled() || !Mac.nativeTaskAnswer(key, status, list(all))) return 0;
      if (first > 0 && !Mac.nativeTaskData(key, piece, first)) return 0;
      for (int n; !call.cancelled() && (n = in.read(piece)) >= 0; ) {
        if (n > 0 && !Mac.nativeTaskData(key, piece, n)) return 0;
      }
    }
    return 0;
  }

  private static boolean isSized(Object streamObj) {
    if (streamObj instanceof ByteArrayInputStream) return true;
    if (streamObj instanceof FileInputStream f) {
      try { f.getChannel().position(); return true; } catch (IOException | RuntimeException e) { return false; }
    }
    if (streamObj instanceof Obj o && o.data instanceof InputStream in) return isSized(in);
    return false;
  }

  private static InputStream adaptStream(Vm vm, Object obj) {
    if (obj instanceof InputStream in) return in;
    Obj o = (Obj) obj;
    if (o.data instanceof InputStream in && !vm.hasMethod(o, "read", "([BII)I")
        && !vm.hasMethod(o, "read", "()I") && !vm.hasMethod(o, "close", "()V")) return in;
    return new InputStream() {
      @Override public int read() throws IOException {
        return (int) callIO(() -> vm.call(o, "read", "()I"));
      }
      @Override public int read(byte[] b, int off, int len) throws IOException {
        return (int) callIO(() -> vm.call(o, "read", "([BII)I", b, off, len));
      }
      @Override public long skip(long n) throws IOException {
        return (long) callIO(() -> vm.call(o, "skip", "(J)J", n));
      }
      @Override public int available() throws IOException {
        return (int) callIO(() -> vm.call(o, "available", "()I"));
      }
      @Override public void close() throws IOException {
        callIO(() -> vm.call(o, "close", "()V"));
      }
    };
  }

  private static Object callIO(java.util.function.Supplier<Object> call) throws IOException {
    try {
      return call.get();
    } catch (Vm.Thrown t) {
      if (t.getCause() instanceof IOException io) throw io;
      if (t.getCause() instanceof SecurityException se) throw se;
      throw t;
    }
  }

  private static void skipFully(InputStream in, long from) throws IOException {
    for (long left = from; left > 0; ) {
      long n = in.skip(left);
      if (n <= 0) {
        if (in.read() < 0) throw new EOFException("stream ends before range");
        n = 1;
      }
      left -= n;
    }
  }

  private static final class PartStream extends FilterInputStream {
    private long left;
    PartStream(InputStream in, long length) { super(in); left = length; }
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

  static String mimeType(String path, InputStream in) throws IOException {
    String name = path.substring(path.lastIndexOf('/') + 1);
    int dot = name.lastIndexOf('.');
    String end = dot < 0 ? "" : name.substring(dot + 1).toLowerCase(Locale.ROOT);
    String type = switch (end) {
      case "html", "htm" -> "text/html";
      case "js", "mjs" -> "text/javascript";
      case "css" -> "text/css";
      case "json", "map" -> "application/json";
      case "svg" -> "image/svg+xml";
      case "wasm" -> "application/wasm";
      case "png" -> "image/png";
      case "jpg", "jpeg" -> "image/jpeg";
      case "gif" -> "image/gif";
      case "webp" -> "image/webp";
      case "mp4" -> "video/mp4";
      case "webm" -> "video/webm";
      case "txt" -> "text/plain";
      case "xml" -> "application/xml";
      case "pdf" -> "application/pdf";
      default -> null;
    };
    if (type == null && in != null) type = URLConnection.guessContentTypeFromStream(in);
    return type == null ? "application/octet-stream" : type;
  }

  private static String urlPath(String url) {
    try {
      String p = new java.net.URI(url).getPath();
      return p == null ? "" : p;
    } catch (Exception e) {
      return "";
    }
  }

  private static String str(Object o) { return o == null ? "" : o.toString(); }

  private static String value(Map<String, String> headers, String name) {
    for (var h : headers.entrySet()) if (h.getKey().equalsIgnoreCase(name)) return h.getValue();
    return "";
  }

  private static String[] list(Map<String, String> headers) {
    List<String> all = new ArrayList<>(headers.size() * 2);
    headers.forEach((name, value) -> { all.add(name); all.add(value); });
    return all.toArray(new String[0]);
  }

  private static void closeQuietly(Closeable c) {
    try { if (c != null) c.close(); } catch (IOException ignored) {}
  }
}
