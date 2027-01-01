package dev.apksim.net;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Base64;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLSocket;

/**
 * Inspector rules on HTTP/2 connections (issue 703, {@link EngineH2}): a small HTTP/2 server and client of its own, over TLS
 * (ALPN h2 alone) and in the clear. Run by {@link H2TunnelCheck} (scripts/check-h2-tunnel.sh).
 */
final class H2RuleCheck {
  private H2RuleCheck() {}

  private static int failures;
  /** The server closes before it has said anything. */
  private static volatile boolean dieEarly;
  /** Requests that reached the server, by path. */
  private static final Map<String, AtomicInteger> served = new ConcurrentHashMap<>();
  private static final Map<String, String> resets = new ConcurrentHashMap<>();

  private static void check(boolean ok, String what) {
    System.out.println((ok ? "ok   " : "FAIL ") + "h2: " + what);
    if (!ok) failures++;
  }

  static int run(InetAddress lan, SSLContext server, SSLContext client) throws Exception {
    for (boolean tls : new boolean[] {true, false}) {
      ServerSocket ss = tls ? server.getServerSocketFactory().createServerSocket(0, 5, lan) : new ServerSocket(0, 5, lan);
      if (ss instanceof javax.net.ssl.SSLServerSocket t) {
        SSLParameters sp = t.getSSLParameters();
        sp.setApplicationProtocols(new String[] {"h2"});
        t.setSSLParameters(sp);
      }
      Thread a = new Thread(() -> {
        while (true) {
          try {
            Socket c = ss.accept();
            Thread.ofVirtual().start(() -> serve(c));
          } catch (IOException e) {
            return;
          }
        }
      });
      a.setDaemon(true);
      a.start();
      cases(lan, ss.getLocalPort(), tls ? client : null);
      dieEarly = true;
      try (Client c = new Client(lan, ss.getLocalPort(), tls ? client : null)) {
        long t0 = System.nanoTime();
        c.call("GET", "/plain", null, true);
        check(c.closed && System.nanoTime() - t0 < 10_000_000_000L, "a server that goes before its SETTINGS: the app's connection closes");
      }
      dieEarly = false;
      ss.close();
      // On Linux an accept already in progress can still take the next connection after close().
      // Wait for the listener to exit before using its port to test a refused connection.
      a.join();
      Net.command(new String[] {"network", "rule", "clear"});
      if (!tls) failures(lan, ss.getLocalPort());  // with no server either
      missing(lan, ss.getLocalPort(), tls ? client : null);
      Net.command(new String[] {"network", "rule", "clear"});
    }
    return failures;
  }

  private static String b64(String s) {
    return Base64.getEncoder().encodeToString(s.getBytes(StandardCharsets.UTF_8));
  }

  private static int rule(String pattern, String status, String latency, String type, String body, String headers) {
    String r = Net.command(new String[] {"network", "rule", "add", "*", pattern, status, latency, type, body, headers});
    check(r.startsWith("{"), "rule added: " + r);
    return Integer.parseInt(r.replaceAll("^\\{\"id\":(\\d+).*", "$1"));
  }

  private static boolean row(String part, String other) {
    return Inspector.eventsForCheck().stream().anyMatch(e -> e.contains(part) && e.contains(other) && e.contains("HTTP/2"));
  }

  private static int hits(int id) {
    String l = Net.command(new String[] {"network", "rule", "list"});
    return Integer.parseInt(l.replaceAll(".*\"id\":" + id + ",.*?\"hits\":(\\d+).*", "$1"));
  }

  private static void cases(InetAddress lan, int port, SSLContext tls) throws Exception {
    String how = tls == null ? "in the clear" : "over TLS";
    int mock = rule("*/mock", "418", "0", "application/json", b64("{\"mocked\":1}"), b64("X-Extra: yes"));
    int patch = rule("*/json", "patch", "0", "-", b64("{\"b\":{\"c\":3},\"gone\":null}"), "-");
    int slow = rule("*/slow", "0", "1500", "-", "-", "-");
    int grpc = rule("*/grpc", "200", "0", "application/grpc", b64("\0\0\0\0\2hi"), b64("grpc-status: 5\ngrpc-message: none"));
    int grpcFail = rule("*/grpcfail", "200", "0", "application/grpc", "-", b64("grpc-status: 14"));
    try (Client c = new Client(lan, port, tls)) {
      served.clear();
      Answer m = c.call("POST", "/mock", "body".getBytes(), true);
      check(m.status() == 418 && m.text().equals("{\"mocked\":1}") && "yes".equals(m.head("x-extra")) && String.valueOf(mock).equals(m.head("x-apksim-rule"))
          && "12".equals(m.head("content-length")), how + ": a mock's status, body and headers (" + m + ")");
      check(!served.containsKey("/mock") && hits(mock) == 1 && row("/mock", "\"rule\":" + mock), how + ": a mocked request never reaches the server, is a hit and a row");
      check(Inspector.eventsForCheck().stream().anyMatch(e -> e.contains("/mock") && e.contains("\"reqBytes\":4")), how + ": the row has the request's body");
      Answer p = c.call("GET", "/json", null, true);
      check(p.status() == 200 && p.text().equals("{\"a\":1,\"b\":{\"c\":3}}") && String.valueOf(p.body.size()).equals(p.head("content-length")) && "t".equals(p.trailers.get("x-trailer")),
          how + ": a patched JSON answer, its length and trailers (" + p + ")");
      check(hits(patch) == 1 && row("/json", "\"patched\":true"), how + ": the patch is a hit and a row");
      // The slow one is asked first; the fast one, on the same connection, is answered before it.
      long t0 = System.nanoTime();
      int s1 = c.begin("GET", "/slow", true), s2 = c.begin("GET", "/plain", true);
      Answer fast = c.await(s2);
      long fastMs = (System.nanoTime() - t0) / 1_000_000;
      Answer late = c.await(s1);
      long slowMs = (System.nanoTime() - t0) / 1_000_000;
      // The delay and this clock round apart: 1499 ms was seen.
      check(fast.status() == 200 && late.status() == 200 && slowMs >= 1490 && fastMs < 1400 && hits(slow) == 1, how + ": a slowed request holds back no other (" + fastMs + " ms, " + slowMs + " ms)");
      check(row("/slow", "\"addedMs\":1500") && row("/plain", "\"status\":200"), how + ": both are rows, the latency said");
      Answer e = c.call("POST", "/echo", "hello h2".getBytes(), true);
      check(e.text().equals("hello h2") && "0".equals(e.trailers.get("grpc-status")), how + ": a request no rule takes keeps its body and trailers (" + e + ")");
      // A stream both sides keep open: each message comes back before the next goes.
      int bidi = c.begin("POST", "/chat", false);
      c.data(bidi, "one".getBytes(), false);
      boolean first = c.awaitBody(bidi, 3);
      c.data(bidi, "two".getBytes(), true);
      check(first && c.await(bidi).text().equals("onetwo"), how + ": a bidirectional stream streams");
      byte[] big = new byte[600_000];
      for (int i = 0; i < big.length; i++) big[i] = (byte) ('a' + i % 26);
      check(java.util.Arrays.equals(c.call("POST", "/echo", big, true).body.toByteArray(), big), how + ": 600 KB each way, over every window");
      Answer r = c.call("GET", "/reset", null, true);
      check(r.reset == 11, how + ": the server's reset reaches the app with its code (" + r.reset + ")");
      int cancelled = c.begin("GET", "/hang", true);
      for (int i = 0; i < 100 && !served.containsKey("/hang"); i++) Thread.sleep(20);
      c.frame(3, 0, cancelled, new byte[] {0, 0, 0, 8});
      for (int i = 0; i < 100 && !resets.containsKey("/hang"); i++) Thread.sleep(20);
      check("8".equals(resets.remove("/hang")), how + ": the app's reset reaches the server with its code");
      int cut = rule("*/cut", "fail", "0", "reset", "-", "-"), never = rule("*/never", "fail", "0", "timeout", "-", "-");
      Answer failed = c.call("POST", "/cut", "x".getBytes(), true);
      check(failed.reset > 0 && failed.headers.isEmpty() && !served.containsKey("/cut") && hits(cut) == 1 && row("/cut", "a rule reset the connection") && row("/cut", "\"reqBytes\":1"),
          how + ": a fail rule resets the one stream (" + failed + ")");
      int waiting = c.begin("POST", "/never", false);
      c.data(waiting, big, true);
      check(c.call("GET", "/plain", null, true).status() == 200 && !c.answers.get(waiting).headed && !c.answers.get(waiting).done, how + ": a timed out request has no answer, and holds back no other");
      c.frame(3, 0, waiting, new byte[] {0, 0, 0, 8});
      for (int i = 0; i < 100 && !row("/never", "\"rule\":" + never); i++) Thread.sleep(20);
      check(row("/never", "\"rule\":" + never) && row("/never", Inspector.FAILURES.get("timeout")) && row("/never", "\"reqBytes\":600000") && !served.containsKey("/never"), how + ": and is a row once the app gave up");
      Answer g = c.call("POST", "/grpc", "x".getBytes(), true);
      check(g.status() == 200 && g.body.size() == 7 && "5".equals(g.trailers.get("grpc-status")) && "none".equals(g.trailers.get("grpc-message")) && g.head("content-length") == null,
          how + ": a gRPC mock's status is in its trailers (" + g + ")");
      Answer f = c.call("POST", "/grpcfail", "x".getBytes(), true);
      check("14".equals(f.head("grpc-status")) && f.trailers.isEmpty(), how + ": with no message, in its head (" + f + ")");
      rule("*/sized", "200", "0", "text/plain", b64("x".repeat(25_000)), "-");
      Net.command(new String[] {"network", "bandwidth", "100"});
      long p0 = System.nanoTime();
      Answer sized = c.call("GET", "/sized", null, true);
      long sizedMs = (System.nanoTime() - p0) / 1_000_000;
      Net.command(new String[] {"network", "online"});
      check(sized.body.size() == 25_000 && sizedMs >= 1800 && sizedMs < 3600, how + ": a mock's body takes its time on a slow link once (" + sizedMs + " ms for 2000)");
      int open = c.begin("POST", "/mock", false);
      check(c.await(open).status() == 418, how + ": a stream the app keeps open is answered all the same");
      c.frame(6, 0, 0, "12345678".getBytes());
      for (int i = 0; i < 100 && c.pong == null; i++) Thread.sleep(20);
      check("12345678".equals(c.pong) && served.containsKey("ping"), how + ": a PING goes to the server and back");
      Answer bye = c.call("GET", "/goaway", null, true);
      for (int i = 0; i < 100 && !c.closed; i++) Thread.sleep(20);
      check(bye.status() == 200 && c.goaway && c.closed, how + ": the server's GOAWAY and close reach the app after its answer");
    }
  }

  /** How an HTTP/1.1 request ends under a rule: "answer", "eof", "reset" or "timeout" (after 400 ms). */
  private static String http1(InetAddress lan, int port, String path) throws IOException {
    Socket s = Net.inMemory ? Net.createSocket(javax.net.SocketFactory.getDefault()) : new Socket();
    try (s) {
      Net.connect(s, new InetSocketAddress(lan, port), 5000);
      s.setSoTimeout(400);
      InputStream in = s.getInputStream();
      s.getOutputStream().write(("POST " + path + " HTTP/1.1\r\nHost: fixture.test\r\nContent-Length: 2\r\n\r\nhi").getBytes(StandardCharsets.US_ASCII));
      s.getOutputStream().flush();
      return in.read() < 0 ? "eof" : "answer";
    } catch (java.net.SocketTimeoutException e) {
      return "timeout";
    } catch (java.net.SocketException e) {
      return "reset";
    }
  }

  private static void failures(InetAddress lan, int port) throws Exception {
    for (String how : new String[] {"reset", "eof", "timeout"}) {
      int id = rule("*/one-" + how, "fail", "0", how, "-", "-");
      String got = http1(lan, port, "/one-" + how);
      check(got.equals(Net.inMemory && how.equals("reset") ? "eof" : how), "HTTP/1.1: a request failed by " + how + " (" + got + ")");
      String row = "\"rule\":" + id;
      for (int i = 0; i < 100 && Inspector.eventsForCheck().stream().noneMatch(e -> e.contains(row)); i++) Thread.sleep(20);
      check(Inspector.eventsForCheck().stream().anyMatch(e -> e.contains(row) && e.contains("\"status\":0") && e.contains(Inspector.FAILURES.get(how)) && e.contains("\"reqBytes\":2")), "HTTP/1.1: and is a row that says so");
    }
  }

  /** No server: what a rule answers is answered, anything else is a 502. */
  private static void missing(InetAddress lan, int port, SSLContext tls) throws Exception {
    String how = tls == null ? "in the clear" : "over TLS";
    rule("*/mock", "200", "0", "text/plain", b64("here"), "-");
    try (Client c = new Client(lan, port, tls)) {
      check(c.call("GET", "/mock", null, true).text().equals("here"), how + ": a mock for a server that is not there");
      Answer plain = c.call("GET", "/plain", null, true);
      check(plain.status() == 502, how + ": a request no rule answers fails as the connect did (" + plain + ")");
    }
  }

  // ------------------------------------------------------------------ a client

  private static final class Answer {
    final Map<String, String> headers = new HashMap<>(), trailers = new HashMap<>();
    final ByteArrayOutputStream body = new ByteArrayOutputStream();
    boolean headed, done;
    long reset = -1;

    int status() {
      return Integer.parseInt(headers.getOrDefault(":status", "0"));
    }

    String head(String n) {
      return headers.get(n);
    }

    String text() {
      return body.toString(StandardCharsets.ISO_8859_1);
    }

    @Override
    public String toString() {
      return headers + " " + (body.size() < 200 ? text().replaceAll("[^ -~]", "?") : body.size() + " bytes") + " " + trailers + (reset >= 0 ? " reset " + reset : "");
    }
  }

  private static byte[] block(String... kv) {
    ByteArrayOutputStream b = new ByteArrayOutputStream();
    for (int i = 0; i < kv.length; i += 2) {
      b.write(0);
      for (int j = 0; j < 2; j++) {
        b.write(kv[i + j].length());
        b.writeBytes(kv[i + j].getBytes(StandardCharsets.ISO_8859_1));
      }
    }
    return b.toByteArray();
  }

  private static void write(OutputStream out, int type, int flags, int id, byte[] p) throws IOException {
    ByteArrayOutputStream f = new ByteArrayOutputStream();
    f.write(p.length >> 16);
    f.write(p.length >> 8);
    f.write(p.length);
    f.write(type);
    f.write(flags);
    for (int s = 24; s >= 0; s -= 8) f.write(id >> s);
    f.writeBytes(p);
    synchronized (out) {
      out.write(f.toByteArray());
      out.flush();
    }
  }

  private static byte[] int32(int v) {
    return new byte[] {(byte) (v >> 24), (byte) (v >> 16), (byte) (v >> 8), (byte) v};
  }

  private static int get32(byte[] b, int at) {
    return (b[at] & 0xff) << 24 | (b[at + 1] & 0xff) << 16 | (b[at + 2] & 0xff) << 8 | b[at + 3] & 0xff;
  }

  /** One end's data sending: what its peer's windows allow, as HTTP/2 has it. */
  private static final class Windows {
    private long conn = 65535;
    private long initial = 65535;
    private final Map<Integer, Long> stream = new HashMap<>();

    synchronized void update(int id, int n) {
      if (id == 0) conn += n;
      else stream.merge(id, initial + n, (a, b) -> a + n);
      notifyAll();
    }

    synchronized void settings(byte[] p) {
      for (int i = 0; i + 6 <= p.length; i += 6) {
        if (p[i + 1] != 4) continue;
        int v = get32(p, i + 2);
        for (Map.Entry<Integer, Long> e : stream.entrySet()) e.setValue(e.getValue() + v - initial);
        initial = v;
      }
      notifyAll();
    }

    synchronized int take(int id, int want) throws InterruptedException {
      if (!stream.containsKey(id)) stream.put(id, initial);
      long until = System.nanoTime() + 10_000_000_000L;
      while (conn <= 0 || stream.get(id) <= 0) {
        if (System.nanoTime() > until) throw new IllegalStateException("no window for 10 s");
        wait(500);
      }
      int n = (int) Math.min(Math.min(want, 16384), Math.min(conn, stream.get(id)));
      conn -= n;
      stream.merge(id, (long) -n, Long::sum);
      return n;
    }
  }

  private static void send(OutputStream out, Windows w, int id, byte[] d, boolean end) throws IOException, InterruptedException {
    int off = 0;
    while (off < d.length) {
      int n = w.take(id, d.length - off);
      write(out, 0, end && off + n == d.length ? 1 : 0, id, java.util.Arrays.copyOfRange(d, off, off + n));
      off += n;
    }
    if (d.length == 0 && end) write(out, 0, 1, id, d);
  }

  private static final class Client implements AutoCloseable {
    final Socket s;
    final OutputStream out;
    final Windows w = new Windows();
    final Map<Integer, Answer> answers = new ConcurrentHashMap<>();
    final String authority, scheme;
    volatile String pong;
    volatile boolean goaway, closed;
    int next = 1;

    Client(InetAddress lan, int port, SSLContext tls) throws Exception {
      Socket plain = Net.inMemory ? Net.createSocket(javax.net.SocketFactory.getDefault()) : new Socket();
      Net.connect(plain, new InetSocketAddress(lan, port), 5000);
      Socket sock = plain;
      if (tls != null) {
        SSLSocket t = (SSLSocket) Net.createSocket(tls.getSocketFactory(), plain, "fixture.test", port, true);
        SSLParameters p = t.getSSLParameters();
        p.setApplicationProtocols(new String[] {"h2"});
        t.setSSLParameters(p);
        t.startHandshake();
        check("h2".equals(t.getApplicationProtocol()), "the client gets h2 (" + t.getApplicationProtocol() + ")");
        check(t.getSession().getPeerCertificates().length > 0, "and a server's certificates");
        sock = t;
      }
      s = sock;
      scheme = tls == null ? "http" : "https";
      authority = "fixture.test:" + port;
      out = s.getOutputStream();
      InputStream in = s.getInputStream();
      out.write(TapHttp2.PREFACE);
      write(out, 4, 0, 0, new byte[] {0, 4, 0, 0, 64, 0});  // a 16 KB window: the answers must wait for it
      Thread.ofVirtual().start(() -> {
        Hpack hp = new Hpack();
        try {
          while (true) {
            byte[] h = in.readNBytes(9);
            if (h.length < 9) break;
            byte[] p = in.readNBytes((h[0] & 0xff) << 16 | (h[1] & 0xff) << 8 | h[2] & 0xff);
            int flags = h[4], id = get32(h, 5) & 0x7fffffff;
            Answer a = answers.get(id);
            switch (h[3]) {
              case 0 -> {
                if (p.length > 0) {
                  write(out, 8, 0, 0, int32(p.length));
                  write(out, 8, 0, id, int32(p.length));
                }
                synchronized (a) {
                  a.body.writeBytes(p);
                }
              }
              case 1 -> {
                List<String[]> f = hp.decode(p, 0, p.length);
                synchronized (a) {
                  for (String[] x : f) (a.headed ? a.trailers : a.headers).put(x[0], x[1]);
                  a.headed = true;
                }
              }
              case 3 -> {
                synchronized (a) {
                  a.reset = get32(p, 0) & 0xffffffffL;
                  a.done = true;
                  a.notifyAll();
                }
              }
              case 4 -> {
                if ((flags & 1) == 0) {
                  w.settings(p);
                  write(out, 4, 1, 0, new byte[0]);
                }
              }
              case 6 -> {
                if ((flags & 1) != 0) pong = new String(p);
              }
              case 7 -> goaway = true;
              case 8 -> w.update(id, get32(p, 0));
              default -> { }
            }
            if ((h[3] == 0 || h[3] == 1) && (flags & 1) != 0 || a != null && h[3] == 0) {
              synchronized (a) {
                a.done |= (flags & 1) != 0;
                a.notifyAll();
              }
            }
          }
        } catch (IOException | RuntimeException e) {
          // the connection ended
        }
        closed = true;
        for (Answer a : answers.values()) {
          synchronized (a) {
            a.done = true;
            a.notifyAll();
          }
        }
      });
    }

    void frame(int type, int flags, int id, byte[] p) throws IOException {
      write(out, type, flags, id, p);
    }

    int begin(String method, String path, boolean end) throws IOException {
      int id = next;
      next += 2;
      answers.put(id, new Answer());
      write(out, 1, 4 | (end ? 1 : 0), id, block(":method", method, ":scheme", scheme, ":authority", authority, ":path", path, "te", "trailers"));
      return id;
    }

    void data(int id, byte[] d, boolean end) throws Exception {
      send(out, w, id, d, end);
    }

    Answer call(String method, String path, byte[] body, boolean end) throws Exception {
      int id = begin(method, path, body == null);
      if (body != null) data(id, body, end);
      return await(id);
    }

    Answer await(int id) throws InterruptedException {
      Answer a = answers.get(id);
      long until = System.nanoTime() + 15_000_000_000L;
      synchronized (a) {
        while (!a.done && System.nanoTime() < until) a.wait(500);
      }
      return a;
    }

    boolean awaitBody(int id, int n) throws InterruptedException {
      Answer a = answers.get(id);
      long until = System.nanoTime() + 5_000_000_000L;
      synchronized (a) {
        while (a.body.size() < n && System.nanoTime() < until) a.wait(500);
        return a.body.size() >= n;
      }
    }

    @Override
    public void close() throws IOException {
      s.close();
    }
  }

  // ------------------------------------------------------------------ a server

  static void serve(Socket c) {
    try (c) {
      InputStream in = c.getInputStream();
      OutputStream out = c.getOutputStream();
      in.readNBytes(TapHttp2.PREFACE.length);
      if (dieEarly) {
        Thread.sleep(300);
        return;
      }
      write(out, 4, 0, 0, new byte[] {0, 3, 0, 0, 0, 100});
      Windows w = new Windows();
      Hpack hp = new Hpack();
      Map<Integer, String> paths = new ConcurrentHashMap<>();
      Map<Integer, java.util.concurrent.LinkedBlockingQueue<byte[]>> bodies = new ConcurrentHashMap<>();
      while (true) {
        byte[] h = in.readNBytes(9);
        if (h.length < 9) return;
        byte[] p = in.readNBytes((h[0] & 0xff) << 16 | (h[1] & 0xff) << 8 | h[2] & 0xff);
        int flags = h[4], id = get32(h, 5) & 0x7fffffff;
        switch (h[3]) {
          case 0 -> {
            if (p.length > 0) {
              write(out, 8, 0, 0, int32(p.length));
              write(out, 8, 0, id, int32(p.length));
              bodies.get(id).add(p);
            }
            if ((flags & 1) != 0) bodies.get(id).add(new byte[0]);
          }
          case 1 -> {
            String path = "";
            for (String[] f : hp.decode(p, 0, p.length)) if (f[0].equals(":path")) path = f[1];
            paths.put(id, path);
            bodies.put(id, new java.util.concurrent.LinkedBlockingQueue<>());
            if ((flags & 1) != 0) bodies.get(id).add(new byte[0]);
            served.computeIfAbsent(path, k -> new AtomicInteger()).incrementAndGet();
            String q = path;
            Thread.ofVirtual().start(() -> {
              try {
                answer(c, out, w, id, q, bodies.get(id));
              } catch (Exception e) {
                // the connection ended
              }
            });
          }
          case 3 -> resets.put(paths.get(id), String.valueOf(get32(p, 0)));
          case 4 -> {
            if ((flags & 1) == 0) {
              w.settings(p);
              write(out, 4, 1, 0, new byte[0]);
            }
          }
          case 6 -> {
            served.put("ping", new AtomicInteger(1));
            write(out, 6, 1, 0, p);
          }
          case 8 -> w.update(id, get32(p, 0));
          default -> { }
        }
      }
    } catch (IOException | InterruptedException e) {
      // the connection ended
    }
  }

  private static void answer(Socket c, OutputStream out, Windows w, int id, String path, java.util.concurrent.LinkedBlockingQueue<byte[]> body) throws Exception {
    switch (path) {
      case "/json" -> {
        write(out, 1, 4, id, block(":status", "200", "content-type", "application/json; charset=utf-8", "content-length", "21"));
        send(out, w, id, "{\"a\":1,\"gone\":true}  ".getBytes(), false);
        write(out, 1, 5, id, block("x-trailer", "t"));
      }
      case "/echo", "/chat" -> {
        write(out, 1, 4, id, block(":status", "200"));
        for (byte[] d; (d = body.take()).length > 0; ) send(out, w, id, d, false);
        write(out, 1, 5, id, block("grpc-status", "0"));
      }
      case "/reset" -> write(out, 3, 0, id, int32(11));
      case "/hang" -> { }
      case "/goaway" -> {
        write(out, 1, 4, id, block(":status", "200"));
        byte[] g = new byte[8];
        System.arraycopy(int32(id), 0, g, 0, 4);
        write(out, 7, 0, 0, g);
        send(out, w, id, "bye".getBytes(), true);
        Thread.sleep(200);
        c.close();
      }
      default -> {
        write(out, 1, 4, id, block(":status", "200"));
        if (path.equals("/later")) Thread.sleep(1500);
        send(out, w, id, path.getBytes(), true);
      }
    }
  }
}
