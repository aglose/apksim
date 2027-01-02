package dev.apksim.art;

import dev.apksim.net.HarFile.Header;
import dev.apksim.net.HarFile.Reply;
import java.io.*;
import java.net.*;
import java.util.*;
import javax.net.ssl.SSLSocketFactory;
import static java.nio.charset.StandardCharsets.ISO_8859_1;

/** HTTP/1 over a guest socket for HAR replay or inspector rules. Reading after writing a request consumes
 * its bytes and serves one recorded, mocked, or live-dispatched answer. */
final class ReplayWire extends InputStream {
  private final Vm vm;
  final InetSocketAddress peer;
  final boolean liveRules;
  final ByteArrayOutputStream request = new ByteArrayOutputStream();
  private InputStream response;
  private boolean secure;
  private SSLSocketFactory sslFactory;
  private volatile boolean closed;
  /** The socket's SO_TIMEOUT, for a request that a rule leaves without an answer. */
  private final Timeout readTimeout;

  interface Timeout { int call() throws IOException; }

  ReplayWire(Vm vm, InetSocketAddress peer, boolean liveRules, Timeout readTimeout) {
    this.readTimeout = readTimeout;
    this.vm = vm;
    this.peer = peer;
    this.liveRules = liveRules;
  }

  void secure() throws IOException { secure(null); }

  void secure(SSLSocketFactory factory) throws IOException {
    if (request.size() != 0 || response != null) throw new ProtocolException("already speaking HTTP");
    secure = true;
    sslFactory = factory;
  }

  @Override public void close() { closed = true; }

  @Override public int read() throws IOException {
    if (closed) throw new SocketException("Socket closed");
    if (response == null) response = answer();
    return response.read();
  }

  @Override public int read(byte[] b, int off, int len) throws IOException {
    if (closed) throw new SocketException("Socket closed");
    Objects.checkFromIndexSize(off, len, b.length);
    if (len == 0) return 0;
    if (response == null) response = answer();
    return response.read(b, off, len);
  }

  @Override public int available() throws IOException { return response == null ? 0 : response.available(); }

  private static String line(ByteArrayInputStream in) throws IOException {
    StringBuilder text = new StringBuilder();
    for (int b; (b = in.read()) >= 0;) {
      if (b == '\n') return text.toString();
      if (b != '\r') text.append((char) b);
      if (text.length() > 65536) throw new ProtocolException("HTTP header too long");
    }
    throw new ProtocolException("HAR replay expected an HTTP/1 request");
  }

  private InputStream answer() throws IOException {
    if (!Connectivity.online(vm)) throw new SocketException("network unavailable");
    ByteArrayInputStream in = new ByteArrayInputStream(request.toByteArray());
    request.reset();
    String[] words = line(in).split(" ", 3);
    if (words.length != 3 || !words[2].startsWith("HTTP/1.")) throw new ProtocolException("HAR replay requires HTTP/1");
    String host = null;
    int length = 0;
    boolean chunked = false;
    List<Header> reqHeaders = new ArrayList<>();
    for (String header; !(header = line(in)).isEmpty();) {
      int colon = header.indexOf(':');
      if (colon < 1) throw new ProtocolException("malformed HTTP header");
      String name = header.substring(0, colon).trim();
      String value = header.substring(colon + 1).trim();
      reqHeaders.add(new Header(name, value));
      switch (name.toLowerCase(Locale.ROOT)) {
        case "host" -> host = value;
        case "content-length" -> length = size(value, 10);
        case "transfer-encoding" -> {
          if (!value.equalsIgnoreCase("chunked")) throw new ProtocolException("unsupported transfer encoding");
          chunked = true;
        }
      }
    }
    if (host == null || host.isEmpty()) throw new ProtocolException("missing HTTP Host");
    String url = words[1].startsWith("/") ? (secure ? "https://" : "http://") + host + words[1] : words[1];
    byte[] body;
    if (chunked) {
      ByteArrayOutputStream decoded = new ByteArrayOutputStream();
      for (;;) {
        int count = size(line(in).split(";", 2)[0], 16);
        if (count == 0) {
          while (!line(in).isEmpty()) { /* request trailers do not enter the match */ }
          break;
        }
        if (count > in.available()) throw new ProtocolException("short chunk");
        decoded.write(in.readNBytes(count));
        if (!line(in).isEmpty()) throw new ProtocolException("invalid chunk terminator");
      }
      body = decoded.toByteArray();
    } else {
      if (length > in.available()) throw new ProtocolException("short HTTP body");
      body = in.readNBytes(length);
    }
    if (in.available() != 0) throw new ProtocolException("pipelined HTTP requests are unsupported");
    if (!liveRules) vm.replay.follow(words[0], url, body, false); // a client may write the address in its own way
    Reply reply;
    try {
      reply = liveRules
          ? GuestHttp.dispatchLive(vm, words[0], url, reqHeaders, body, sslFactory, null, 30_000, 30_000, null)
          : vm.replay.request(vm, words[0], url, reqHeaders, body, sslFactory);
    } catch (GuestHttp.RuleFailure e) {
      IOException end = e.end(readTimeout.call(), () -> closed);
      if (e.eof()) return InputStream.nullInputStream();
      throw end;
    }
    StringBuilder out = new StringBuilder("HTTP/1.1 ").append(reply.status()).append(' ').append(reply.reason()).append("\r\n");
    boolean noBody = "HEAD".equalsIgnoreCase(words[0]) || reply.status() == 204 || reply.status() == 304;
    boolean hasCl = false;
    for (var h : reply.headers()) {
      String lower = h.name().toLowerCase(Locale.ROOT);
      if (lower.equals("connection") || lower.equals("transfer-encoding")) continue;
      if (lower.equals("content-length")) {
        if (!noBody) {
          out.append("Content-Length: ").append(reply.body().length).append("\r\n");
          hasCl = true;
          continue;
        }
        hasCl = true;
      }
      out.append(h.name()).append(": ").append(h.value()).append("\r\n");
    }
    if (!noBody && !hasCl) out.append("Content-Length: ").append(reply.body().length).append("\r\n");
    out.append("Connection: close\r\n\r\n");
    return new SequenceInputStream(new ByteArrayInputStream(out.toString().getBytes(ISO_8859_1)),
        new ByteArrayInputStream(noBody ? new byte[0] : reply.body()));
  }

  private static int size(String s, int radix) throws ProtocolException {
    try {
      int n = Integer.parseInt(s.trim(), radix);
      if (n >= 0) return n;
    } catch (NumberFormatException e) { /* invalid length */ }
    throw new ProtocolException("invalid HTTP body length");
  }
}
