package dev.apksim.net;

import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * One connection of a page's whose requests the app may answer itself (WebViewClient.shouldInterceptRequest): HTTP/1.1,
 * read one request at a time. The app is asked first, so a host that does not exist can have pages; the server is reached
 * only for what the app leaves, and carried as it answers. {@link PageProxy} has the rest: who may connect, where to,
 * and why that failed.
 */
final class PageReader {
  /** Which WebView a request is of: a header webview.m's rules put on it, which no server gets from here. */
  static final String TAG = "X-Apksim-View";
  /** Linux WebView.postUrl form id header, stripped and rewritten into a real POST here. */
  static final String POST_TAG = "X-Apksim-Post";

  static final Set<Integer> REDIRECTS = Set.of(301, 302, 303, 307, 308);
  /** Of an app's answer: what this connection says for itself, and what Chromium does not take from there. */
  static final Set<String> NOT_THE_APPS = Set.of("content-length", "transfer-encoding", "connection", "keep-alive", "upgrade", "trailer",
      "set-cookie", "content-encoding");
  /** A kept connection the server has not heard on for this long is not trusted with a request that cannot be sent twice. */
  private static final long FRESH = 1_000_000_000L;
  private static final long NOT_AGAIN = 10_000_000_000L;

  /** Where redirects have led: a device does not ask about those. And what the app left to a server that then was not there. */
  static final class Memory {
    private record Key(long profile, String view, String url) {}
    private final Map<Key, Long> led = new LinkedHashMap<>(), left = new LinkedHashMap<>();

    private static void put(Map<Key, Long> in, Key key) {
      in.remove(key);
      in.put(key, System.nanoTime());
      if (in.size() > 200) in.remove(in.keySet().iterator().next());
    }

    synchronized void leads(PageProxy.Ask from, String to) {
      put(led, key(from, to));
    }

    synchronized boolean ledTo(PageProxy.Ask a) {
      Long at = led.remove(key(a, a.url()));
      return at != null && System.nanoTime() - at < NOT_AGAIN;
    }

    synchronized void failed(PageProxy.Ask a) {
      put(left, key(a, a.url()));
    }

    synchronized boolean justLeft(PageProxy.Ask a) {
      Long at = left.remove(key(a, a.url()));
      return at != null && System.nanoTime() - at < PageProxy.sameFailureMs * 1_000_000L;
    }

    /** The app asks for `url` itself: it is asked about that, wherever a redirect was about to lead. */
    synchronized void anew(long profile, String url) {
      String address = plain(url);
      led.keySet().removeIf(k -> k.profile == profile && k.url.equals(address));
      left.keySet().removeIf(k -> k.profile == profile);
    }

    private static Key key(PageProxy.Ask ask, String url) {
      String view = ask.view();
      int dot = view == null ? -1 : view.lastIndexOf('.');  // after it: whether it is the page itself
      return new Key(ask.profile(), dot < 0 ? view : view.substring(0, dot), plain(url));
    }

    private static String plain(String url) {
      int hash = url.indexOf('#');
      return hash < 0 ? url : url.substring(0, hash);
    }
  }

  private final PageProxy proxy;
  private final PageProxy.Conn c;
  private final Socket page;
  private final Input in;
  private final OutputStream out;
  private final String origin;
  private final PageProxy.Way way;

  private Socket up;
  private InputStream fromServer;
  private OutputStream toServer;
  private long used;  // when `up` last answered; 0: it has not yet

  PageReader(PageProxy proxy, PageProxy.Conn c, Socket page, byte[] first, PageProxy.Way way) throws IOException {
    this.proxy = proxy;
    this.c = c;
    this.page = page;
    this.in = new Input(first, page.getInputStream());
    this.out = page.getOutputStream();
    this.way = way;
    boolean usual = way.port() == (way.tls() ? 443 : 80);
    String host = way.host().contains(":") ? "[" + way.host() + "]" : way.host();
    this.origin = (way.tls() ? "https://" : "http://") + host + (usual ? "" : ":" + way.port());
  }

  /** What the page says, which one thread may wait for while another answers. */
  private static final class Input extends InputStream {
    private final InputStream from;
    private byte[] have;
    private int at;

    Input(byte[] first, InputStream from) {
      this.have = first;
      this.from = from;
    }

    /** Waits until there is something to read. False: the page has ended. */
    synchronized boolean more() throws IOException {
      while (at >= have.length) {
        byte[] b = new byte[1 << 14];
        int n = from.read(b);
        if (n < 0) return false;
        have = n == b.length ? b : java.util.Arrays.copyOf(b, n);
        at = 0;
      }
      return true;
    }

    @Override public synchronized int read() throws IOException {
      return more() ? have[at++] & 0xff : -1;
    }

    @Override public synchronized int read(byte[] b, int off, int len) throws IOException {
      if (len == 0) return 0;
      if (!more()) return -1;
      int n = Math.min(len, have.length - at);
      System.arraycopy(have, at, b, off, n);
      at += n;
      return n;
    }
  }

  record Head(String first, List<String> lines) {
    static Head read(InputStream in) throws IOException {
      String first = DeviceProxy.line(in, 256 * 1024);  // an address may hold a whole picture
      if (first == null) return null;
      List<String> lines = new ArrayList<>();
      for (int left = 256 * 1024; ; ) {  // as much as Chromium takes
        String l = DeviceProxy.line(in, left);
        if (l == null) throw new EOFException("ended within the headers");
        if (l.isEmpty()) return new Head(first, lines);
        if ((left -= l.length()) <= 0) throw new IOException("headers too long");
        lines.add(l);
      }
    }

    String get(String name) {
      for (String l : lines) if (is(l, name)) return l.substring(name.length() + 1).strip();
      return null;
    }

    static boolean is(String line, String name) {
      return line.length() > name.length() && line.charAt(name.length()) == ':' && line.regionMatches(true, 0, name, 0, name.length());
    }

    boolean says(String name, String word) {
      String v = get(name);
      return v != null && v.toLowerCase(Locale.ROOT).contains(word);
    }

    /** How much follows: a number of bytes, or CHUNKED, or -1 where nothing says so. */
    long length() throws IOException {
      if (says("Transfer-Encoding", "chunked")) return CHUNKED;
      String n = get("Content-Length");
      if (n == null) return -1;
      if (!n.matches("[0-9]{1,18}")) throw new IOException("no length: " + n);
      return Long.parseLong(n);
    }

    byte[] bytes() {
      StringBuilder b = new StringBuilder(first).append("\r\n");
      for (String l : lines) b.append(l).append("\r\n");
      return b.append("\r\n").toString().getBytes(StandardCharsets.ISO_8859_1);
    }
  }

  static final long CHUNKED = -2;

  /** Until the page or a server ends it. */
  void run() throws IOException {
    try {
      while (in.more()) {
        c.within(PageProxy.headMs);
        Head head = Head.read(in);
        c.due = 0;
        if (head == null || !one(head)) return;
      }
    } finally {
      drop();
    }
  }

  /** Answers one request. False: the connection is not to be used again. */
  private boolean one(Head head) throws IOException {
    String[] p = head.first.split(" ");
    if (p.length != 3 || !p[2].startsWith("HTTP/1.") || !p[1].startsWith("/") && !p[1].equals("*")) {
      say("400 Bad Request", "Content-Length: 0\r\nConnection: close\r\n");
      return false;
    }
    String view = head.get(TAG);
    head.lines.removeIf(l -> Head.is(l, TAG));
    String postTag = head.get(POST_TAG);
    head.lines.removeIf(l -> Head.is(l, POST_TAG));
    byte[] postBody = c.socks && postTag != null ? PageProxy.takePost(postTag, proxy.password(), origin + p[1]) : null;
    if (postBody != null) {
      p[0] = "POST";
      head.lines.removeIf(l -> Head.is(l, "Content-Type") || Head.is(l, "Content-Length") || Head.is(l, "Cache-Control"));
      head.lines.add("Content-Type: application/x-www-form-urlencoded");
      head.lines.add("Content-Length: " + postBody.length);
      head = new Head("POST " + p[1] + " " + p[2], head.lines);
    }
    boolean socket = head.says("Upgrade", "websocket");  // which a device does not ask about
    long body = postBody != null ? 0 : head.length();
    if (body == -1) body = 0;
    PageProxy.Ask ask = null;
    if (!socket) {
      ask = new PageProxy.Ask(p[0], origin + p[1], view, headers(head), c.profile);
      boolean askHere = proxy.asks(way.host(), way.tls()) || (c.socks && way.host().equals("localhost"));
      PageProxy.Asker asker = askHere ? proxy.asker() : null;
      boolean again = proxy.memory.justLeft(ask);  // WebKit's own second try
      if (asker != null && !again && !proxy.memory.ledTo(ask)) {
        PageProxy.Answer a = asker.ask(ask);
        if (a != null) {
          Thread rest = rest(body, null);
          boolean goesOn;
          try (InputStream from = a.body()) {
            goesOn = answer(a, p[0].equals("HEAD"));
          }
          return goesOn && ended(rest, 0);
        }
      }
    }
    return forward(head, p[0], body, postBody, ask, socket);
  }

  private static Map<String, String> headers(Head head) {
    Map<String, String> h = new LinkedHashMap<>();
    for (String l : head.lines) {
      int colon = l.indexOf(':');
      if (colon > 0) h.put(l.substring(0, colon), l.substring(colon + 1).strip());
    }
    return h;
  }

  private void say(String status, String headers) throws IOException {
    out.write(("HTTP/1.1 " + status + "\r\n" + headers + "\r\n").getBytes(StandardCharsets.ISO_8859_1));
    out.flush();
  }

  // ------------------------------------------------------------------ the app's answer

  private boolean answer(PageProxy.Answer a, boolean headOnly) throws IOException {
    byte[] piece = new byte[1 << 14];
    // A stream that cannot be read at all is no answer. Read before the page is told that there is one.
    int n = a.body() == null ? -1 : a.body().read(piece);
    boolean none = headOnly || a.status() == 204 || a.status() == 304 || a.status() < 200;
    StringBuilder h = new StringBuilder();
    for (Map.Entry<String, String> e : a.headers().entrySet()) {
      String name = e.getKey();
      if (name == null || e.getValue() == null || !name.matches("[!#$%&'*+.^_`|~0-9A-Za-z-]+") || NOT_THE_APPS.contains(name.toLowerCase(Locale.ROOT))) continue;
      h.append(name).append(": ").append(oneLine(e.getValue())).append("\r\n");
    }
    boolean closeAfter = c.socks && way.host().equals("localhost");
    if (closeAfter) h.append("Connection: close\r\n");
    if (!none) h.append("Transfer-Encoding: chunked\r\n");
    say(a.status() + " " + oneLine(a.reason()), h.toString());
    if (none) return !closeAfter;
    for (; n >= 0; n = a.body().read(piece)) {
      if (n == 0) continue;
      out.write((Integer.toHexString(n) + "\r\n").getBytes(StandardCharsets.US_ASCII));
      out.write(piece, 0, n);
      out.write('\r');
      out.write('\n');
      out.flush();
    }
    out.write("0\r\n\r\n".getBytes(StandardCharsets.US_ASCII));
    out.flush();
    return !closeAfter;
  }

  static String oneLine(String s) {
    return s == null ? "" : s.replaceAll("[\\x00-\\x1f\\x7f]+", " ");
  }

  // ------------------------------------------------------------------ the server's

  /**
   * Reads what is left of a request, to the server if there is one, and waits for the next: a page that ends meanwhile wants no
   * answer any more, and nothing else would notice.
   */
  private Thread rest(long body, OutputStream to) {
    return Thread.ofVirtual().name("apksim-webview-conn").start(() -> {
      try {
        carry(in, to, body, true);
        if (!in.more()) c.reset();
      } catch (IOException e) {
        c.reset();
      }
    });
  }

  private boolean ended(Thread rest, long ms) {
    try {
      rest.join(ms);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      return false;
    }
    return !c.closed();
  }

  private void drop() {
    // The tap hears of the end from the stream.
    PageProxy.quiet(up);
    PageProxy.quiet(fromServer);
    up = null;
    fromServer = null;
    toServer = null;
  }

  private void reach() throws IOException {
    drop();
    up = proxy.reach(c, way);
    fromServer = new java.io.BufferedInputStream(Net.inputStream(up), 1 << 14);
    toServer = Net.outputStream(up);
    used = 0;
  }

  private boolean forward(Head head, String method, long body, byte[] postBody, PageProxy.Ask ask, boolean socket) throws IOException {
    boolean twice = body == 0 && postBody == null && !method.equals("POST") && !method.equals("PATCH");
    Head answer = null;
    Thread rest = null;
    String[] s;
    try {
      while (answer == null) {
        if (up != null && (socket || !twice && System.nanoTime() - used > FRESH)) drop();
        boolean kept = up != null;
        if (!kept) reach();
        try {
          toServer.write(head.bytes());
          if (postBody != null && postBody.length > 0) toServer.write(postBody);
          toServer.flush();
          if (!socket && rest == null) rest = rest(body, postBody != null ? null : toServer);
          answer = Head.read(fromServer);
          if (answer == null) throw new EOFException("the server closed the connection without an answer");
        } catch (IOException e) {
          if (kept && twice && !c.closed()) {  // it had closed that one, as servers do with one nobody uses
            drop();
            continue;
          }
          throw e;
        }
      }
      while (answer.first.matches("HTTP/1\\.[01] 1(?!01)\\d\\d.*")) {  // more to come
        out.write(answer.bytes());
        out.flush();
        answer = Head.read(fromServer);
        if (answer == null) throw new EOFException("the server closed the connection without an answer");
      }
      s = answer.first.split(" ", 3);
      if (s.length < 2 || !s[0].startsWith("HTTP/1.") || !s[1].matches("[0-9]{3}")) throw new IOException("no HTTP answer");
    } catch (IOException e) {
      if (up != null) proxy.lost(c, way, e);  // else its own word, from `reach`
      if (ask != null && (!c.closed() || c.late)) proxy.memory.failed(ask);  // not of what the page gave up
      c.reset();
      throw e;
    }
    int status = Integer.parseInt(s[1]);
    if (socket) {
      out.write(answer.bytes());
      out.flush();
      PageProxy.pipe(c, page, up, new byte[0], in, fromServer);
      return false;
    }
    String to = answer.get("Location");
    if (to != null && REDIRECTS.contains(status)) proxy.memory.leads(ask, resolved(ask.url(), to));
    boolean none = method.equals("HEAD") || status == 204 || status == 304;
    long length = none ? 0 : answer.length();
    boolean last = answer.says("Connection", "close") || s[0].equals("HTTP/1.0") && !answer.says("Connection", "keep-alive");
    out.write(answer.bytes());
    out.flush();
    try {
      carry(fromServer, out, length, false);
    } catch (IOException e) {
      c.reset();  // cut: it must not look whole
      throw e;
    }
    used = System.nanoTime();
    if (last || length == -1) {
      page.shutdownOutput();
      ended(rest, 2000);  // closed at once, what the page has not read yet could be lost
      return false;
    }
    return ended(rest, 0);
  }

  private static final Pattern PARTS = Pattern.compile("(?i)(?:([a-z][a-z0-9+.-]*):)?(?://([^/?#]*))?([^?#]*)(\\?[^#]*)?(#.*)?", Pattern.DOTALL);

  /** Where an answer leads, with its #place, as browsers write an address: java.net.URI refuses what they leave as it is (| and { in a query). */
  static String resolved(String from, String to) {
    Matcher base = PARTS.matcher(from), m = PARTS.matcher(to.strip().replaceAll("[\t\r\n]", ""));
    if (!base.matches() || !m.matches() || base.group(1) == null || base.group(2) == null) return to;
    if (m.group(1) != null && !(m.group(1).matches("(?i)https?") && m.group(2) != null)) return to;  // an app's own
    String scheme = (m.group(1) != null ? m.group(1) : base.group(1)).toLowerCase(Locale.ROOT), at = m.group(2), path = m.group(3), query = m.group(4);
    if (at == null) {
      at = base.group(2);
      if (path.isEmpty()) {
        path = base.group(3);
        if (query == null) query = base.group(4);
      } else if (!path.startsWith("/")) {
        path = base.group(3).substring(0, base.group(3).lastIndexOf('/') + 1) + path;
      }
    }
    at = at.substring(at.lastIndexOf('@') + 1).toLowerCase(Locale.ROOT);
    String usual = scheme.equals("https") ? ":443" : ":80";
    if (at.endsWith(usual)) at = at.substring(0, at.length() - usual.length());
    return scheme + "://" + at + escaped(straight(path), " \"<>`{}^") + (query == null ? "" : escaped(query, " \"<>'")) + (m.group(5) == null ? "" : escaped(m.group(5), " \"<>`"));
  }

  /** Without "." and "..". */
  private static String straight(String path) {
    List<String> all = new ArrayList<>();
    String[] parts = path.split("/", -1);
    for (int i = path.startsWith("/") ? 1 : 0; i < parts.length; i++) {
      boolean last = i + 1 == parts.length, up = parts[i].matches("(?i)(\\.|%2e){2}");
      if (up && !all.isEmpty()) all.removeLast();
      if (!up && !parts[i].matches("(?i)\\.|%2e")) all.add(parts[i]);
      else if (last) all.add("");
    }
    return "/" + String.join("/", all);
  }

  /** What an address may not hold; a header's text has a byte in each character. */
  private static String escaped(String s, String not) {
    StringBuilder b = new StringBuilder();
    for (char c : s.toCharArray()) {
      if (c > ' ' && c < 0x7f && not.indexOf(c) < 0 || c > 0xff) b.append(c);
      else b.append(String.format("%%%02X", (int) c));
    }
    return b.toString();
  }

  /** As much as `length` says, as it is. -1: until it ends. `to` null: nobody wants it. */
  private void carry(InputStream from, OutputStream to, long length, boolean asking) throws IOException {
    byte[] b = new byte[1 << 14];
    if (length == CHUNKED) {
      while (true) {
        String size = DeviceProxy.line(from, 4096);
        if (size == null) throw new EOFException("cut");
        String digits = size.split(";", 2)[0].strip();
        if (!digits.matches("[0-9A-Fa-f]{1,15}")) throw new IOException("no size of a chunk");
        put(to, (size + "\r\n").getBytes(StandardCharsets.ISO_8859_1), -1, asking);
        long n = Long.parseLong(digits, 16);
        if (n == 0) break;
        some(from, to, n + 2, b, asking);
      }
      String l;
      do {
        l = DeviceProxy.line(from, 16 * 1024);
        if (l == null) throw new EOFException("cut");
        put(to, (l + "\r\n").getBytes(StandardCharsets.ISO_8859_1), -1, asking);
      } while (!l.isEmpty());
    } else if (length < 0) {
      for (int n; (n = from.read(b)) >= 0; ) put(to, b, n, asking);
    } else {
      some(from, to, length, b, asking);
    }
  }

  private void some(InputStream from, OutputStream to, long left, byte[] b, boolean asking) throws IOException {
    while (left > 0) {
      int n = from.read(b, 0, (int) Math.min(left, b.length));
      if (n < 0) throw new EOFException("cut");
      put(to, b, n, asking);
      left -= n;
    }
  }

  private void put(OutputStream to, byte[] b, int n, boolean asking) throws IOException {
    if (to == null) return;
    if (asking) c.within(PageProxy.stuckMs);  // a server that takes nothing
    to.write(b, 0, n < 0 ? b.length : n);
    to.flush();
    if (asking) c.due = 0;
  }
}
