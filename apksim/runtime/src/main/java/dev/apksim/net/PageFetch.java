package dev.apksim.net;

import java.io.ByteArrayInputStream;
import java.io.EOFException;
import java.io.FilterInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.PushbackInputStream;
import java.net.InetAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.zip.GZIPInputStream;

/**
 * One request of a page's that this process sends itself, as WebKit has handed it over (webview.m, WebTasks): it goes where {@link PageProxy}
 * would have it go, by the same routes, recordings and rules, and why it failed is known there. This Mac's own addresses are reached too,
 * where a page has no need of the proxy. HTTP/1.1, a connection for each. {@link #close} ends it from any thread.
 */
public final class PageFetch implements AutoCloseable {
  private static final Pattern ADDRESS = Pattern.compile("(?i)(https?)://(?:[^/?#@]*@)?(\\[[^\\]/?#]*\\]|[^/?#:]*)(?::(\\d{0,5}))?([^#]*)(?:#.*)?");
  /** What this connection says for itself. */
  private static final Set<String> NOT_THE_PAGES = Set.of("host", "connection", "keep-alive", "proxy-connection", "transfer-encoding", "content-length", "upgrade", "te", "trailer", "cookie");
  /** Of an answer: what was this connection's alone. Cookies are not kept yet. */
  private static final Set<String> NOT_THE_ANSWERS = Set.of("transfer-encoding", "connection", "keep-alive", "upgrade", "trailer", "set-cookie");

  private final PageProxy proxy;
  private final PageProxy.Conn c = new PageProxy.Conn(null);
  private volatile InputStream upstream;

  private boolean setsCookie;

  /** An icon must not be reused if the response set a cookie. The value stays out of the answer. */
  public boolean setsCookie() {
    return setsCookie;
  }

  public PageFetch(PageProxy proxy) {
    this.proxy = proxy;
    c.here = true;
  }

  /** What the server answers, whatever its status: its body is read as it comes. Nothing but the answer's end or {@link #close} ends the connection. */
  public PageProxy.Answer answer(PageProxy.Ask ask, byte[] body) throws IOException {
    Matcher m = ADDRESS.matcher(ask.url());
    if (!m.matches() || m.group(2).isEmpty()) throw new IOException("no address: " + ask.url());
    boolean tls = m.group(1).equalsIgnoreCase("https");
    String host = PageProxy.name(m.group(2));
    int port = m.group(3) == null || m.group(3).isEmpty() ? tls ? 443 : 80 : Integer.parseInt(m.group(3));
    InetAddress literal = PageProxy.literal(host);
    PageProxy.Way way = new PageProxy.Way(host, port, tls, Net.route(host), literal);
    Socket up = null;
    try {
      up = proxy.reach(c, way);
      InputStream in = upstream = new java.io.BufferedInputStream(Net.inputStream(up), 1 << 14);
      OutputStream out = Net.outputStream(up);
      out.write(head(ask, m, tls, port, body));
      IOException write = null;
      try {
        if (body != null) out.write(body);
        out.flush();
      } catch (IOException e) {
        // A server may already have sent a 413 and stopped reading the upload.
        if (body == null || c.closed()) throw e;
        write = e;
        up.setSoTimeout(2000);
      }
      PageReader.Head head;
      do {
        head = PageReader.Head.read(in);
        if (head == null) throw write != null ? write : new EOFException("the server closed the connection without an answer");
      } while (head.first().matches("HTTP/1\\.[01] 1\\d\\d.*"));
      if (write != null) up.setSoTimeout(0);
      return answer(head, ask.method(), in);
    } catch (IOException e) {
      if (up != null) proxy.lost(c, way, e);  // reach records its own failures
      close();
      throw e;
    }
  }

  private static byte[] head(PageProxy.Ask ask, Matcher url, boolean tls, int port, byte[] body) {
    String path = url.group(4), host = url.group(2).toLowerCase(Locale.ROOT);
    StringBuilder b = new StringBuilder(ask.method()).append(' ').append(path.startsWith("/") ? path : "/" + path).append(" HTTP/1.1\r\n");
    b.append("Host: ").append(host).append(port == (tls ? 443 : 80) ? "" : ":" + port).append("\r\n");
    boolean encoding = false;
    for (Map.Entry<String, String> h : ask.headers().entrySet()) {
      String name = h.getKey().toLowerCase(Locale.ROOT);
      if (NOT_THE_PAGES.contains(name)) continue;
      encoding |= name.equals("accept-encoding");
      b.append(h.getKey()).append(": ").append(PageReader.oneLine(h.getValue())).append("\r\n");
    }
    if (!encoding) b.append("Accept-Encoding: ").append(ask.headers().keySet().stream().anyMatch("Range"::equalsIgnoreCase) ? "identity" : "gzip").append("\r\n");
    if (body != null || !Set.of("GET", "HEAD", "OPTIONS", "DELETE").contains(ask.method())) b.append("Content-Length: ").append(body == null ? 0 : body.length).append("\r\n");
    return b.append("Connection: close\r\n\r\n").toString().getBytes(StandardCharsets.ISO_8859_1);
  }

  private PageProxy.Answer answer(PageReader.Head head, String method, InputStream in) throws IOException {
    String[] s = head.first().split(" ", 3);
    if (s.length < 2 || !s[0].startsWith("HTTP/1.") || !s[1].matches("[0-9]{3}")) throw new IOException("no HTTP answer");
    int status = Integer.parseInt(s[1]);
    boolean none = method.equals("HEAD") || status == 204 || status == 304;
    long length = none ? 0 : head.length();
    boolean gzip = !none && head.get("Content-Encoding") != null && head.get("Content-Encoding").strip().matches("(?i)(x-)?gzip");
    Map<String, String> headers = new java.util.TreeMap<>(String.CASE_INSENSITIVE_ORDER);
    for (String l : head.lines()) {
      int colon = l.indexOf(':');
      if (colon <= 0) continue;
      String name = l.substring(0, colon).strip(), lower = name.toLowerCase(Locale.ROOT);
      if (lower.equals("set-cookie")) setsCookie = true;
      if (NOT_THE_ANSWERS.contains(lower) || gzip && (lower.equals("content-encoding") || lower.equals("content-length"))) continue;
      headers.merge(name, l.substring(colon + 1).strip(), (one, other) -> lower.equals("content-length") ? one : one + ", " + other);
    }
    InputStream from = none ? new ByteArrayInputStream(new byte[0]) : length == PageReader.CHUNKED ? new Chunks(in) : length < 0 ? in : new Some(in, length);
    InputStream whole = new FilterInputStream(from) {
      @Override public void close() {
        PageFetch.this.close();
      }
    };
    return new PageProxy.Answer(status, s.length > 2 ? s[2] : "", new LinkedHashMap<>(headers), gzip ? new Gzip(whole) : whole);
  }

  /** GZIPInputStream reads its header in the constructor. A server may send the first event much later. */
  private static final class Gzip extends InputStream {
    private final PushbackInputStream raw;
    private InputStream decoded;

    Gzip(InputStream in) {
      raw = new PushbackInputStream(in);
    }

    private InputStream stream() throws IOException {
      if (decoded == null) {
        int first = raw.read();
        if (first >= 0) raw.unread(first);
        decoded = first < 0 ? raw : new GZIPInputStream(raw, 1 << 13);
      }
      return decoded;
    }

    @Override public int read() throws IOException {
      return stream().read();
    }

    @Override public int read(byte[] b, int off, int len) throws IOException {
      return len == 0 ? 0 : stream().read(b, off, len);
    }

    @Override public void close() throws IOException {
      (decoded == null ? raw : decoded).close();
    }
  }

  /** Where an answer leads, or null: it does not. */
  public static String leads(PageProxy.Ask ask, PageProxy.Answer a) {
    String to = a.headers().get("Location");
    if (to == null) for (Map.Entry<String, String> h : a.headers().entrySet()) if (h.getKey().equalsIgnoreCase("Location")) to = h.getValue();
    return to != null && PageReader.REDIRECTS.contains(a.status()) ? PageReader.resolved(ask.url(), to) : null;
  }

  /** Not so for what a replayed recording lacks: asking for it would be the run's failure, unless `--network-unmatched fetch:FILE` has it fetched. */
  public static boolean answerable(PageProxy.Ask ask) {
    Recording r = Net.recording;
    if (Net.mode != Net.Mode.REPLAY || r == null || Net.fetched != null) return true;
    java.util.List<String[]> headers = new java.util.ArrayList<>();
    ask.headers().forEach((name, value) -> headers.add(new String[] {name, value}));
    if (ask.headers().keySet().stream().noneMatch("Accept-Encoding"::equalsIgnoreCase)) headers.add(new String[] {"Accept-Encoding", "gzip"});  // as `head` sends it
    return r.has(ask.method(), ask.url(), headers);
  }

  /** Whether an answer of the app's has a say in this header. */
  public static boolean theApps(String name) {
    return !PageReader.NOT_THE_APPS.contains(name.toLowerCase(Locale.ROOT));
  }

  @Override public void close() {
    proxy.ends(c);
    PageProxy.quiet(upstream);  // after the raw socket, so TLS cannot wait for its peer; the tap sees the end
  }

  /** As many bytes as were announced, or an error: what was cut must not look whole. */
  private static final class Some extends FilterInputStream {
    private long left;

    Some(InputStream in, long left) {
      super(in);
      this.left = left;
    }

    @Override public int read() throws IOException {
      byte[] b = new byte[1];
      return read(b, 0, 1) < 0 ? -1 : b[0] & 0xff;
    }

    @Override public int read(byte[] b, int off, int len) throws IOException {
      if (left == 0) return -1;
      if (len == 0) return 0;
      int n = in.read(b, off, (int) Math.min(len, left));
      if (n < 0) throw new EOFException("cut");
      left -= n;
      return n;
    }
  }

  private static final class Chunks extends FilterInputStream {
    private long left;  // of this chunk
    private boolean first = true, ended;

    Chunks(InputStream in) {
      super(in);
    }

    @Override public int read() throws IOException {
      byte[] b = new byte[1];
      return read(b, 0, 1) < 0 ? -1 : b[0] & 0xff;
    }

    @Override public int read(byte[] b, int off, int len) throws IOException {
      if (len == 0) return 0;
      if (left == 0 && !ended) next();
      if (ended) return -1;
      int n = in.read(b, off, (int) Math.min(len, left));
      if (n < 0) throw new EOFException("cut");
      left -= n;
      return n;
    }

    private void next() throws IOException {
      if (!first && !line(16).isEmpty()) throw new IOException("a chunk is longer than it said");
      first = false;
      String digits = line(4096).split(";", 2)[0].strip();
      if (!digits.matches("[0-9A-Fa-f]{1,15}")) throw new IOException("no size of a chunk");
      left = Long.parseLong(digits, 16);
      if (left > 0) return;
      while (!line(16 * 1024).isEmpty()) {}
      ended = true;
    }

    private String line(int most) throws IOException {
      String l = DeviceProxy.line(in, most);
      if (l == null) throw new EOFException("cut");
      return l;
    }
  }
}
