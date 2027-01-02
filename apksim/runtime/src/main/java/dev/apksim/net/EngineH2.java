package dev.apksim.net;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;

/**
 * An answered connection whose client speaks HTTP/2 alone (issue 703; docs/network.md "HTTP/2 clients"): gRPC, OkHttp with
 * prior knowledge. The engine is an HTTP/2 server to the app and an HTTP/2 client to the server, and carries the streams
 * one by one: a stream an inspector rule answers never reaches the server, one a rule slows goes on after its latency, a
 * patched one's answer is held and merged, and every other is passed on as it comes, frame by frame, with its trailers,
 * resets and interim answers, so streaming calls in both directions stay streams.
 *
 * <p>Flow control is each side's own. A connection's window is given back as bytes arrive, so one stalled stream cannot
 * stop the others; a stream's as its bytes go on, so a slow reader still holds the sender back (after at most a window
 * held here). PINGs are passed on, so a keep-alive reaches the other end. Stream numbers differ between the two sides,
 * since a slowed stream goes on later than it came. Server push is declined.
 */
final class EngineH2 {
  static final String PREFACE_LINE = "PRI * HTTP/2.0";
  private static final int DATA = 0, HEADERS = 1, RST_STREAM = 3, SETTINGS = 4, PUSH_PROMISE = 5, PING = 6, GOAWAY = 7, WINDOW_UPDATE = 8,
      CONTINUATION = 9;
  private static final int END_STREAM = 0x1, ACK = 0x1, END_HEADERS = 0x4, PADDED = 0x8, PRIORITY = 0x20;
  private static final int NO_ERROR = 0, INTERNAL_ERROR = 2, REFUSED_STREAM = 7, CANCEL = 8;
  private static final int MAX_FRAME = 16384, START_WINDOW = 65535;
  private static final int CONN_WINDOW = 16 << 20, UP_STREAM_WINDOW = 1 << 20, APP_STREAM_WINDOW = 256 << 10;
  /** A request body that stops for this long is answered by a rule without its end (a stream the app keeps open). */
  private static final int BODY_IDLE_MS = 500;
  /** A server's connection that went away: how long what it had sent may take to reach the app. */
  private static final int DRAIN_MS = 5000;

  private final NetEngine.Conn conn;
  private final Side app, up;
  /** Guards all the state below, and every stream's. */
  private final Object lock = new Object();
  private final Map<Integer, Stream> appStreams = new HashMap<>(), upStreams = new HashMap<>();
  private int lastAppId, nextUpId = 1;
  /** Our SETTINGS went to the app (nothing else may go first); acknowledgements of the app's that waited for it. */
  private boolean appStarted, upStarted, upReady, upGone, upLost, appGoneAway, closed;
  private int pendingAcks;

  /** `conn`: the connection, its preface's first line read. */
  EngineH2(NetEngine.Conn conn) {
    this.conn = conn;
    app = new Side(conn.cin, conn.cout, APP_STREAM_WINDOW);
    up = conn.up == null || conn.deferred != null ? null : new Side(conn.uin, conn.uout, UP_STREAM_WINDOW);
  }

  /** One of the two connections. */
  private final class Side {
    final InputStream in;
    final OutputStream out;
    final int streamWindow;
    final Hpack hpack = new Hpack();
    /** What is to be written: control frames, and as much data as the other end's windows allow. An empty array ends it. */
    final LinkedBlockingQueue<byte[]> queue = new LinkedBlockingQueue<>();
    long window = START_WINDOW;
    int initialWindow = START_WINDOW, maxStreams = Integer.MAX_VALUE, owed;
    boolean tableCleared;
    // The reader's: a header block in progress.
    ByteArrayOutputStream block;
    int blockStream;
    boolean blockEnds;

    Side(InputStream in, OutputStream out, int streamWindow) {
      this.in = in;
      this.out = out;
      this.streamWindow = streamWindow;
    }

    void start() {
      Thread.ofVirtual().name("apksim-net-h2-writer").start(() -> {
        try {
          while (true) {
            byte[] f = queue.take();
            if (f.length == 0) break;
            out.write(f);
            if (queue.isEmpty()) out.flush();
          }
          out.flush();
        } catch (IOException e) {
          // the other end is gone
        } catch (InterruptedException e) {
          Thread.currentThread().interrupt();
        }
        // Ended on purpose or broken: no more can be said on it. The reader of the same connection sees it closed.
        conn.close();
      });
    }

    void frame(int type, int flags, int stream, byte[] payload) {
      queue.add(bytes(type, flags, stream, payload, 0, payload.length));
    }
  }

  private static byte[] bytes(int type, int flags, int stream, byte[] p, int off, int len) {
    byte[] f = new byte[9 + len];
    f[0] = (byte) (len >> 16);
    f[1] = (byte) (len >> 8);
    f[2] = (byte) len;
    f[3] = (byte) type;
    f[4] = (byte) flags;
    put32(f, 5, stream);
    System.arraycopy(p, off, f, 9, len);
    return f;
  }

  private static void put32(byte[] b, int at, long v) {
    for (int i = 0; i < 4; i++) b[at + i] = (byte) (v >> (24 - 8 * i));
  }

  private static byte[] int32(long v) {
    byte[] b = new byte[4];
    put32(b, 0, v);
    return b;
  }

  private static long get32(byte[] b, int at) {
    return (b[at] & 0xffL) << 24 | (b[at + 1] & 0xff) << 16 | (b[at + 2] & 0xff) << 8 | (b[at + 3] & 0xff);
  }

  /** A stream on one side. */
  private static final class Half {
    final int id;
    long window;
    int owed;
    boolean sentEnd, gotEnd;

    Half(int id, long window) {
      this.id = id;
      this.window = window;
    }
  }

  private enum Kind { HEAD, DATA, RESET, LOST }

  /** Something that came on a stream, in order. `flow`: what it took of the window. */
  private record Ev(Kind kind, List<String[]> fields, byte[] data, int flow, boolean end, long code) {}

  // ------------------------------------------------------------------ the connection

  /** Carries the connection until it ends. The rest of the preface is still to be read. */
  void run() throws IOException {
    byte[] rest = conn.cin.readNBytes(8);
    if (!new String(rest, StandardCharsets.ISO_8859_1).equals("\r\nSM\r\n\r\n")) throw new IOException("not an HTTP/2 preface");
    conn.watching = false;
    app.start();
    try {
      read(app);
    } finally {
      List<Stream> left;
      synchronized (lock) {
        closed = true;
        left = new ArrayList<>(appStreams.values());
        for (Stream s : left) {
          s.over = true;
          s.req.add(LOST);
          s.resp.add(LOST);
        }
        lock.notifyAll();
      }
      for (Stream s : left) s.emit(upLost ? "the server closed the connection before the answer was whole" : Tap.CLOSED_BY_APP);
      app.queue.add(new byte[0]);
      if (up != null) up.queue.add(new byte[0]);
    }
  }

  private static final Ev LOST = new Ev(Kind.LOST, null, null, 0, true, 0);

  /** The app's first SETTINGS are in: the server's connection begins with ours. */
  private void startUp(long headerListSize) {
    if (up == null) {
      startApp(List.of());
      return;
    }
    upStarted = true;
    up.queue.add(TapHttp2.PREFACE);
    ByteArrayOutputStream s = new ByteArrayOutputStream();
    setting(s, 2, 0);  // no pushes
    setting(s, 4, up.streamWindow);
    if (headerListSize >= 0) setting(s, 6, headerListSize);
    up.frame(SETTINGS, 0, 0, s.toByteArray());
    up.frame(WINDOW_UPDATE, 0, 0, int32(CONN_WINDOW - START_WINDOW));
    up.start();
    Thread.ofVirtual().name("apksim-net-h2-server").start(() -> {
      String why = "the server closed the connection";
      try {
        read(up);
      } catch (IOException e) {
        why = "the server's connection failed: " + e;
        if (!conn.closed) trace(why);
      } catch (RuntimeException e) {
        why = "the server's connection failed: " + e;
        Net.log("network: " + conn.host + ":" + conn.port + " HTTP/2: " + e);
      }
      lost(why);
    });
  }

  private void trace(String what) {
    if (Boolean.getBoolean("apksim.networkTrace")) Net.log("network: " + conn.host + ":" + conn.port + " HTTP/2: " + what);
  }

  private static void setting(ByteArrayOutputStream s, int id, long v) {
    s.write(id >> 8);
    s.write(id);
    s.writeBytes(int32(v));
  }

  /** Our SETTINGS to the app: the server's limits (streams at once, header size, extended CONNECT) with our windows. */
  private void startApp(List<long[]> server) {
    ByteArrayOutputStream s = new ByteArrayOutputStream();
    setting(s, 4, app.streamWindow);
    for (long[] v : server) setting(s, (int) v[0], v[1]);
    app.frame(SETTINGS, 0, 0, s.toByteArray());
    app.frame(WINDOW_UPDATE, 0, 0, int32(CONN_WINDOW - START_WINDOW));
    for (; pendingAcks > 0; pendingAcks--) app.frame(SETTINGS, ACK, 0, new byte[0]);
    appStarted = true;
    lock.notifyAll();
  }

  /** The server's side is over: what it sent reaches the app, then the app's connection closes as it would have. */
  private void lost(String why) {
    boolean forwarded;
    synchronized (lock) {
      if (closed || upLost) return;
      upLost = upGone = true;
      if (appStarted && !appGoneAway) goAway(NO_ERROR, new byte[0]);
      forwarded = upStreams.values().stream().anyMatch(st -> !st.a.sentEnd);
      for (Stream s : upStreams.values()) s.resp.add(new Ev(Kind.LOST, null, null, 0, true, 0));
      lock.notifyAll();
      // Gone before its SETTINGS: nothing was said to the app, so nothing is waited for. With calls cut off, the app must see its connection go, as it would have; a stream the server never saw was
      // refused (safe to send again) and one a rule is still to answer gets its answer first.
      long until = System.nanoTime() + DRAIN_MS * 1_000_000L;
      try {
        while (appStarted && !closed && (forwarded ? upStreams : appStreams).values().stream().anyMatch(st -> !st.a.sentEnd) && (!forwarded || System.nanoTime() < until)) lock.wait(100);
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      }
    }
    trace(why);
    app.queue.add(new byte[0]);
  }

  private void goAway(long code, byte[] debug) {
    appGoneAway = true;
    byte[] p = new byte[8 + debug.length];
    put32(p, 0, lastAppId);
    put32(p, 4, code);
    System.arraycopy(debug, 0, p, 8, debug.length);
    app.frame(GOAWAY, 0, 0, p);
  }

  // ------------------------------------------------------------------ frames in

  private void read(Side s) throws IOException {
    while (true) {
      byte[] h = s.in.readNBytes(9);
      if (h.length < 9) return;
      int len = (h[0] & 0xff) << 16 | (h[1] & 0xff) << 8 | (h[2] & 0xff);
      if (len > MAX_FRAME) throw new IOException("an HTTP/2 frame of " + len + " bytes");
      byte[] p = s.in.readNBytes(len);
      if (p.length < len) return;
      frame(s, h[3] & 0xff, h[4] & 0xff, (int) (get32(h, 5) & 0x7fffffff), p);
    }
  }

  private void frame(Side s, int type, int flags, int id, byte[] p) throws IOException {
    if (s.block != null && (type != CONTINUATION || id != s.blockStream)) throw new IOException("a header block interrupted by frame type " + type);
    switch (type) {
      case DATA -> {
        int from = 0, to = p.length;
        if ((flags & PADDED) != 0) {
          if (p.length < 1 || (p[0] & 0xff) > p.length - 1) throw new IOException("a DATA frame's padding is longer than the frame");
          from = 1;
          to -= p[0] & 0xff;
        }
        byte[] d = from == 0 && to == p.length ? p : java.util.Arrays.copyOfRange(p, from, to);
        synchronized (lock) {
          s.owed += p.length;
          if (s.owed >= CONN_WINDOW / 4 && (s != app || appStarted)) {
            s.frame(WINDOW_UPDATE, 0, 0, int32(s.owed));
            s.owed = 0;
          }
        }
        arrived(s, id, new Ev(Kind.DATA, null, d, p.length, (flags & END_STREAM) != 0, 0));
      }
      case HEADERS -> {
        int from = 0, to = p.length;
        if ((flags & PADDED) != 0) {
          if (p.length < 1) throw new IOException("a padded frame with no padding length");
          to -= p[from++] & 0xff;
        }
        if ((flags & PRIORITY) != 0) from += 5;
        if (to < from) throw new IOException("a header frame shorter than its own fields");
        s.blockStream = id;
        s.blockEnds = (flags & END_STREAM) != 0;
        s.block = new ByteArrayOutputStream();
        s.block.write(p, from, to - from);
        if ((flags & END_HEADERS) != 0) head(s);
      }
      case CONTINUATION -> {
        if (s.block == null) throw new IOException("a CONTINUATION with no header block before it");
        s.block.write(p, 0, p.length);
        if (s.block.size() > Tap.MAX_HEAD) throw new IOException("a header block over " + (Tap.MAX_HEAD >> 10) + " KB");
        if ((flags & END_HEADERS) != 0) head(s);
      }
      case RST_STREAM -> {
        if (p.length != 4) throw new IOException("a RST_STREAM of " + p.length + " bytes");
        if (s == app) appReset(id, get32(p, 0));
        else upReset(id, get32(p, 0));
      }
      case SETTINGS -> settings(s, flags, p);
      case PUSH_PROMISE -> throw new IOException("a push that was declined");
      case PING -> {
        synchronized (lock) {
          Side other = s == app ? up : app;
          if (other != null && (other == app ? appStarted : upStarted && !upLost)) other.frame(PING, flags, 0, p);
          else if ((flags & ACK) == 0) s.frame(PING, ACK, 0, p);
        }
      }
      case GOAWAY -> {
        if (s == up && p.length >= 8) upGoAway((int) (get32(p, 0) & 0x7fffffff), get32(p, 4), java.util.Arrays.copyOfRange(p, 8, p.length));
      }
      case WINDOW_UPDATE -> {
        if (p.length != 4) throw new IOException("a WINDOW_UPDATE of " + p.length + " bytes");
        long n = get32(p, 0) & 0x7fffffff;
        synchronized (lock) {
          if (id == 0) {
            s.window += n;
          } else {
            Half h = half(s, id);
            if (h != null) h.window += n;
          }
          lock.notifyAll();
        }
      }
      default -> {
        // PRIORITY and extensions: hints between neighbours
      }
    }
  }

  private Half half(Side s, int id) {
    Stream st = (s == app ? appStreams : upStreams).get(id);
    return st == null ? null : s == app ? st.a : st.u;
  }

  private void settings(Side s, int flags, byte[] p) throws IOException {
    if ((flags & ACK) != 0) return;
    if (p.length % 6 != 0) throw new IOException("a SETTINGS frame of " + p.length + " bytes");
    synchronized (lock) {
      List<long[]> passed = new ArrayList<>();
      long headerList = -1;
      for (int i = 0; i + 6 <= p.length; i += 6) {
        int id = (p[i] & 0xff) << 8 | p[i + 1] & 0xff;
        long v = get32(p, i + 2);
        switch (id) {
          case 3 -> s.maxStreams = (int) Math.min(v, Integer.MAX_VALUE);
          case 4 -> {
            if (v > Integer.MAX_VALUE) throw new IOException("an initial window of " + v);
            long d = v - s.initialWindow;
            s.initialWindow = (int) v;
            for (Stream st : (s == app ? appStreams : upStreams).values()) (s == app ? st.a : st.u).window += d;
          }
          case 6 -> headerList = v;
          default -> { }
        }
        if (id == 3 || id == 6 || id == 8) passed.add(new long[] {id, v});
      }
      if (s == up) {
        s.frame(SETTINGS, ACK, 0, new byte[0]);
        upReady = true;
        if (!appStarted) {
          startApp(passed);
        } else if (!passed.isEmpty()) {
          ByteArrayOutputStream b = new ByteArrayOutputStream();
          for (long[] v : passed) setting(b, (int) v[0], v[1]);
          app.frame(SETTINGS, 0, 0, b.toByteArray());
        }
      } else {
        if (appStarted) s.frame(SETTINGS, ACK, 0, new byte[0]);
        else pendingAcks++;
        if (!upStarted && !appStarted) startUp(headerList);
      }
      lock.notifyAll();
    }
  }

  private void head(Side s) throws IOException {
    byte[] b = s.block.toByteArray();
    s.block = null;
    List<String[]> fields = s.hpack.decode(b, 0, b.length);
    Ev e = new Ev(Kind.HEAD, fields, null, 0, s.blockEnds, 0);
    int id = s.blockStream;
    if (s == app) {
      synchronized (lock) {
        if (!appStreams.containsKey(id)) {
          if (id <= lastAppId) return;  // a stream that is over: its trailers
          if (id % 2 == 0) throw new IOException("the app opened stream " + id);
          lastAppId = id;
          if (upGone || appGoneAway) {
            app.frame(RST_STREAM, 0, id, int32(REFUSED_STREAM));  // begun before it heard of the GOAWAY
            return;
          }
          Stream st = new Stream(id, fields);
          appStreams.put(id, st);
          st.a.gotEnd = e.end;
          if (e.end) st.req.add(new Ev(Kind.DATA, null, new byte[0], 0, true, 0));
          Thread.ofVirtual().name("apksim-net-h2-stream").start(st::run);
          return;
        }
      }
    }
    arrived(s, id, e);
  }

  /** Data or trailers of a stream, or the server's answer, to whoever carries it on. */
  private void arrived(Side s, int id, Ev e) {
    synchronized (lock) {
      Stream st = (s == app ? appStreams : upStreams).get(id);
      if (st == null) return;
      (s == app ? st.a : st.u).gotEnd |= e.end;
      (s == app ? st.req : st.resp).add(e);
    }
  }

  private void appReset(int id, long code) {
    Stream st;
    synchronized (lock) {
      st = appStreams.remove(id);
      if (st == null) return;
      st.over = true;
      st.req.add(LOST);
      st.resp.add(LOST);
      if (st.u != null && upStreams.remove(st.u.id) != null) up.frame(RST_STREAM, 0, st.u.id, int32(code));
      lock.notifyAll();
    }
    st.emit("the app reset the stream: " + TapHttp2.error(code));
  }

  private void upReset(int id, long code) {
    synchronized (lock) {
      Stream st = upStreams.get(id);
      if (st == null) return;
      st.upReset = true;
      upStreams.remove(id);
      if (!st.a.sentEnd) st.resp.add(new Ev(Kind.RESET, null, null, 0, true, code));  // behind what came before it
      else if (appStreams.remove(st.a.id) != null) app.frame(RST_STREAM, 0, st.a.id, int32(code));  // answered: the app may stop sending
      lock.notifyAll();
    }
  }

  private void upGoAway(int last, long code, byte[] debug) {
    synchronized (lock) {
      upGone = true;
      if (!appGoneAway && appStarted) goAway(code, debug);
      for (Stream st : new ArrayList<>(upStreams.values())) {
        if (st.u.id <= last) continue;
        upStreams.remove(st.u.id);
        st.upReset = true;
        st.resp.add(new Ev(Kind.RESET, null, null, 0, true, REFUSED_STREAM));  // never taken: the app may send it again
      }
      lock.notifyAll();
    }
  }

  // ------------------------------------------------------------------ frames out

  /** Every field a literal, never indexed: valid whatever the other end's table. The first block says the table is unused. */
  private static byte[] encode(Side s, List<String[]> fields) {
    ByteArrayOutputStream b = new ByteArrayOutputStream(256);
    if (!s.tableCleared) {
      s.tableCleared = true;
      b.write(0x20);
    }
    for (String[] f : fields) {
      b.write(0);
      string(b, f[0]);
      string(b, f[1]);
    }
    return b.toByteArray();
  }

  private static void string(ByteArrayOutputStream b, String s) {
    byte[] v = s.getBytes(StandardCharsets.ISO_8859_1);
    int n = v.length;
    if (n < 127) {
      b.write(n);
    } else {
      b.write(127);
      for (n -= 127; n >= 128; n >>= 7) b.write(n & 0x7f | 0x80);
      b.write(n);
    }
    b.writeBytes(v);
  }

  /** Under the lock: a header block, with its CONTINUATIONs as one piece, since nothing may come between them. */
  private void headers(Side s, Half h, List<String[]> fields, boolean end) {
    byte[] b = encode(s, fields);
    ByteArrayOutputStream f = new ByteArrayOutputStream(b.length + 32);
    int off = 0;
    do {
      int n = Math.min(b.length - off, MAX_FRAME);
      boolean first = off == 0;
      int flags = (first && end ? END_STREAM : 0) | (off + n == b.length ? END_HEADERS : 0);
      f.writeBytes(bytes(first ? HEADERS : CONTINUATION, flags, h.id, b, off, n));
      off += n;
    } while (off < b.length);
    s.queue.add(f.toByteArray());
    if (end) h.sentEnd = true;
  }

  /** Data as the other end's windows allow, waiting for them; false when the stream is over meanwhile. */
  private boolean data(Side s, Stream st, byte[] d, boolean end) {
    int off = 0;
    do {
      int n;
      synchronized (lock) {
        Half h = s == app ? st.a : st.u;
        while (true) {
          if (closed || st.over || s == up && (st.upReset || upLost)) return false;
          if (off == d.length || Math.min(s.window, h.window) > 0) break;
          try {
            lock.wait();
          } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            return false;
          }
        }
        n = (int) Math.min(Math.min(d.length - off, MAX_FRAME), Math.max(0, Math.min(s.window, h.window)));
        int kbps = s == app ? Net.conditions.downKbps() : Net.conditions.upKbps();
        if (kbps > 0) n = Math.min(n, Math.max(512, kbps * 16));
        s.window -= n;
        h.window -= n;
        boolean last = off + n == d.length;
        if (kbps <= 0) {
          if (n > 0 || end && last) s.queue.add(bytes(DATA, end && last ? END_STREAM : 0, h.id, d, off, n));
          if (end && last) sentEnd(s, st);
          off += n;
          continue;
        }
      }
      // Shaped: the slice waits out its time on the link first; its place in the windows is already taken.
      Conditions.pace(n, s == app ? Net.conditions.downKbps() : Net.conditions.upKbps());
      synchronized (lock) {
        if (closed || st.over || s == up && (st.upReset || upLost)) {
          s.window += n;  // never sent
          lock.notifyAll();
          return false;
        }
        boolean last = off + n == d.length;
        if (n > 0 || end && last) s.queue.add(bytes(DATA, end && last ? END_STREAM : 0, (s == app ? st.a : st.u).id, d, off, n));
        if (end && last) sentEnd(s, st);
        off += n;
      }
    } while (off < d.length);
    return true;
  }

  private void sentEnd(Side s, Stream st) {
    (s == app ? st.a : st.u).sentEnd = true;
    settle(st);
  }

  /** Under the lock: a stream whose two directions have ended is over on that side. */
  private void settle(Stream st) {
    if (st.a.sentEnd && st.a.gotEnd) appStreams.remove(st.a.id);
    if (st.u != null && st.u.sentEnd && st.u.gotEnd) upStreams.remove(st.u.id);
    lock.notifyAll();
  }

  /** Bytes of a stream went on (or were dropped): its sender may send as many more. */
  private void consumed(Side s, Stream st, int flow) {
    if (flow == 0) return;
    synchronized (lock) {
      Half h = s == app ? st.a : st.u;
      h.owed += flow;
      if (h.owed < s.streamWindow / 4 || h.gotEnd || st.over || closed) return;
      s.frame(WINDOW_UPDATE, 0, h.id, int32(h.owed));
      h.owed = 0;
    }
  }

  // ------------------------------------------------------------------ one stream

  private final class Stream {
    final Half a;
    Half u;
    /** What the app sent after the request's head, and what the server sent. */
    final LinkedBlockingQueue<Ev> req = new LinkedBlockingQueue<>(), resp = new LinkedBlockingQueue<>();
    final List<String[]> head;
    final Tap.Ex x = new Tap.Ex();
    Inspector.Rule rule;
    long addedMs;
    String patchNote;
    /** Nothing more may be sent to the app on it (the app reset it, or the connection is gone); the server reset it. */
    boolean over, upReset;
    private boolean emitted;

    Stream(int id, List<String[]> head) {
      this.head = head;
      a = new Half(id, app.initialWindow);
    }

    String field(String name) {
      return Tap.header(head, name);
    }

    void run() {
      try {
        carry();
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      } catch (IOException | RuntimeException e) {
        Net.log("network: " + conn.host + ":" + conn.port + " HTTP/2 stream " + a.id + ": " + e);
        fail(INTERNAL_ERROR, String.valueOf(e));
      }
    }

    /** The app is told the stream failed, and so is the server. */
    void fail(int code, String why) {
      emit(why);
      synchronized (lock) {
        if (!over && appStreams.remove(a.id) != null) app.frame(RST_STREAM, 0, a.id, int32(code));
        over = true;
        if (u != null && upStreams.remove(u.id) != null) up.frame(RST_STREAM, 0, u.id, int32(CANCEL));
        req.add(LOST);
        resp.add(LOST);
        lock.notifyAll();
      }
    }

    private void carry() throws IOException, InterruptedException {
      synchronized (lock) {
        while (!appStarted && !over && !closed && !upLost) lock.wait();
        if (over || closed || !appStarted) return;
      }
      String method = field(":method"), path = field(":path"), authority = field(":authority"), scheme = field(":scheme");
      if (authority == null) authority = field("host");
      if (authority == null) authority = conn.tlsHost + (conn.port == (conn.tls ? 443 : 80) ? "" : ":" + conn.port);
      x.method = method == null ? "" : method;
      x.version = "HTTP/2";
      x.url = path == null ? authority : (scheme == null ? conn.tls ? "https" : "http" : scheme) + "://" + authority + path;
      x.reqHeaders = TapHttp2.plain(head);
      Conditions c = Net.conditions;
      if (c.offline() || c.reset()) {
        if (!c.offline()) Net.log("network: reset " + x.method + " " + x.url + " (" + c.name() + ")");
        conn.close();
        return;
      }
      rule = Inspector.on && path != null ? Inspector.match(x.method, x.url) : null;
      if (rule != null && rule.latencyMs > 0) {
        addedMs = rule.latencyMs;
        long until = System.nanoTime() + rule.latencyMs * 1_000_000L, left;
        synchronized (lock) {
          while (!over && !closed && (left = (until - System.nanoTime()) / 1_000_000) > 0) lock.wait(left);
          if (over || closed) return;
        }
      }
      x.t0 = System.nanoTime();
      if (rule != null && rule.fail != null) {
        failed();
      } else if (rule != null && rule.answers()) {
        answer();
      } else if (up == null) {
        // The server is not there (Conn.inspected) and no rule answers this request: the failure, as over HTTP/1.1.
        String why = conn.deferred == null ? "no server" : conn.deferred.trim();
        List<String[]> h = new ArrayList<>();
        h.add(new String[] {":status", "502"});
        h.add(new String[] {"x-apksim-error", why});
        x.status = 502;
        x.respHeaders = TapHttp2.plain(h);
        x.tFirst = System.nanoTime();
        emit(null);
        synchronized (lock) {
          if (!over && !closed) {
            headers(app, a, h, true);
            settle(this);
          }
        }
        drop();
      } else {
        forward();
      }
    }

    /** A fail rule: the request is read whole, then this stream alone fails: the connection's others are not the rule's. */
    private void failed() throws InterruptedException {
      for (boolean whole = false; !whole; ) {
        Ev e = req.poll(BODY_IDLE_MS, TimeUnit.MILLISECONDS);
        if (e == null) break;  // a stream the app keeps open: failed with what came
        if (e.kind == Kind.LOST) return;
        if (e.kind == Kind.DATA) {
          if (x.reqBody == null) x.reqBody = new Tap.Body(true);
          x.reqBody.add(e.data, 0, e.data.length);
          consumed(app, this, e.flow);
        }
        whole = e.end;
      }
      // Never answered: the row comes when the app gives the stream or the connection up.
      if (!rule.fail.equals("timeout")) fail(INTERNAL_ERROR, Inspector.FAILURES.get(rule.fail));
    }

    // ---------------------------------------------------------------- answered by a rule

    /** A mock's or a forward rule's answer, made by the HTTP/1.1 engine's own code and sent as HTTP/2. */
    private void answer() throws IOException, InterruptedException {
      if ("100-continue".equalsIgnoreCase(field("expect"))) {
        synchronized (lock) {
          if (over || closed) return;
          headers(app, a, List.<String[]>of(new String[] {":status", "100"}), false);
        }
      }
      NetEngine.Capture body = new NetEngine.Capture(Tap.MAX_BODY);
      boolean any = false, whole = false;
      while (!whole) {
        Ev e = req.poll(BODY_IDLE_MS, TimeUnit.MILLISECONDS);
        if (e == null) break;  // a stream the app keeps open: answered with what came
        if (e.kind == Kind.LOST) return;
        if (e.kind == Kind.DATA) {
          any |= e.data.length > 0;
          body.write(e.data, 0, e.data.length);
          consumed(app, this, e.flow);
        }
        whole = e.end;
      }
      NetEngine.Request r = new NetEngine.Request();
      r.method = x.method;
      r.target = field(":path");
      r.version = "HTTP/2";
      r.url = x.url;
      for (String[] h : x.reqHeaders) if (!h[0].equalsIgnoreCase("expect")) r.headers.add(h);
      r.body = body.kept();
      r.bodySha = body.sha256();
      r.hasBody = any;
      r.bodyTruncated = body.truncated();
      r.read = true;
      ByteArrayOutputStream raw = new ByteArrayOutputStream();
      synchronized (this) {
        emitted = true;  // the row is the engine's
      }
      conn.answerFor(r, rule, addedMs, raw);
      InputStream in = new ByteArrayInputStream(raw.toByteArray());
      List<String[]> h = new ArrayList<>();
      h.add(new String[] {":status", NetEngine.trimEol(NetEngine.readLineBytes(in)).split(" ")[1]});
      boolean grpc = false;
      for (String l; !(l = NetEngine.trimEol(NetEngine.readLineBytes(in))).isEmpty(); ) {
        int colon = l.indexOf(':');
        String name = l.substring(0, colon).trim().toLowerCase(Locale.ROOT), value = l.substring(colon + 1).trim();
        if (CONNECTION_HEADERS.contains(name)) continue;
        if (name.equals("content-type")) grpc = value.toLowerCase(Locale.ROOT).startsWith("application/grpc");
        h.add(new String[] {name, value});
      }
      byte[] d = in.readAllBytes();
      // gRPC reads its status from the trailers once a message came (without one, from the head alone).
      List<String[]> trailers = new ArrayList<>();
      if (grpc && d.length > 0) {
        h.removeIf(f -> f[0].equals("content-length"));
        for (String[] f : h) if (f[0].startsWith("grpc-status") || f[0].equals("grpc-message")) trailers.add(f);
        h.removeAll(trailers);
        if (Tap.header(trailers, "grpc-status") == null) trailers.add(new String[] {"grpc-status", "0"});
      }
      synchronized (lock) {
        if (over || closed) return;
        headers(app, a, h, d.length == 0);
        settle(this);
      }
      if (d.length > 0 && data(app, this, d, trailers.isEmpty()) && !trailers.isEmpty()) {
        synchronized (lock) {
          if (over || closed) return;
          headers(app, a, trailers, true);
          settle(this);
        }
      }
      if (!whole) drop();
    }

    /** What the app still sends on an answered stream, until it ends it. */
    private void drop() throws InterruptedException {
      while (true) {
        Ev e = req.take();
        if (e.kind == Kind.LOST) return;
        consumed(app, this, e.flow);
        if (e.end) {
          synchronized (lock) {
            settle(this);
          }
          return;
        }
      }
    }

    // ---------------------------------------------------------------- passed on to the server

    private void forward() throws IOException, InterruptedException {
      // A request with no body ends with its head.
      Ev first = req.peek();
      boolean ends = first != null && first.kind == Kind.DATA && first.end && first.data.length == 0 && first.flow == 0;
      synchronized (lock) {
        while (!over && !closed && !upGone && (!upReady || upStreams.size() >= up.maxStreams)) lock.wait();
        if (over || closed) return;
        if (upGone) {
          over = true;
          if (appStreams.remove(a.id) != null) app.frame(RST_STREAM, 0, a.id, int32(REFUSED_STREAM));
          lock.notifyAll();
          return;  // never sent: the app sends it again on a new connection
        }
        u = new Half(nextUpId, up.initialWindow);
        nextUpId += 2;
        upStreams.put(u.id, this);
        headers(up, u, head, ends);
      }
      Thread.ofVirtual().name("apksim-net-h2-answer").start(() -> {
        try {
          answered();
        } catch (InterruptedException e) {
          Thread.currentThread().interrupt();
        } catch (IOException | RuntimeException e) {
          Net.log("network: " + conn.host + ":" + conn.port + " HTTP/2 stream " + a.id + ": " + e);
          fail(INTERNAL_ERROR, String.valueOf(e));
        }
      });
      if (ends) {
        sentAll();
        return;
      }
      while (true) {
        Ev e = req.take();
        if (e.kind == Kind.LOST) return;
        if (e.kind == Kind.HEAD) {
          synchronized (lock) {
            if (over || closed || upReset || upLost) return;
            headers(up, u, e.fields, e.end);
            settle(this);
          }
        } else {
          synchronized (this) {
            if (x.reqBody == null) x.reqBody = new Tap.Body(true);
            x.reqBody.add(e.data, 0, e.data.length);
          }
          boolean sent = data(up, this, e.data, e.end);
          consumed(app, this, e.flow);
          if (!sent && !upReset) return;  // reset by the server after its answer: the rest of the body is dropped
        }
        if (e.end) {
          sentAll();
          return;
        }
      }
    }

    private void sentAll() {
      synchronized (this) {
        x.reqDone = true;
        x.tSent = System.nanoTime();
      }
      synchronized (lock) {
        settle(this);
      }
    }

    /** The server's answer, to the app as it comes; a patch rule's is held until it is whole. */
    private void answered() throws IOException, InterruptedException {
      List<String[]> held = null;
      ByteArrayOutputStream heldBody = null;
      boolean began = false;
      while (true) {
        Ev e = resp.take();
        switch (e.kind) {
          case LOST -> {
            synchronized (lock) {
              if (over) return;  // the app ended it, or everything did
            }
            emit("the server closed the connection before the answer was whole");
            synchronized (lock) {
              over = true;  // the app's connection closes next (lost())
              appStreams.remove(a.id);
              upStreams.remove(u.id);
              req.add(LOST);
              lock.notifyAll();
            }
            return;
          }
          case RESET -> {
            if (held != null) pass(held, heldBody.toByteArray(), null, false);
            emit("the server reset the stream: " + TapHttp2.error(e.code));
            synchronized (lock) {
              if (!over && appStreams.remove(a.id) != null) app.frame(RST_STREAM, 0, a.id, int32(e.code));
              over = true;
              req.add(LOST);
              lock.notifyAll();
            }
            return;
          }
          case HEAD -> {
            if (!began) {
              int status = status(e.fields);
              Conditions.sleep(Net.conditions.rtt());
              if (status >= 100 && status < 200 && !e.end) {
                synchronized (lock) {
                  if (over || closed) return;
                  headers(app, a, e.fields, false);
                }
                continue;
              }
              began = true;
              synchronized (this) {
                x.status = status;
                x.respVersion = "HTTP/2";
                x.respHeaders = TapHttp2.plain(e.fields);
                x.tFirst = System.nanoTime();
              }
              if (rule != null && rule.patching) {
                patchNote = e.end ? "the answer has no body" : ResponsePatch.headProblem(x.method, response(e.fields, -1));
                if (patchNote == null) {
                  held = e.fields;
                  heldBody = new ByteArrayOutputStream();
                  continue;
                }
              }
              if (e.end) emit(null);
              if (!send(e.fields, e.end)) return;
            } else {
              synchronized (this) {
                x.trailers = TapHttp2.plain(e.fields);
              }
              if (held != null) {
                if (!patch(held, heldBody.toByteArray(), false)) return;
                held = null;
              }
              emit(null);
              if (!send(e.fields, true)) return;
            }
          }
          case DATA -> {
            if (held != null) {
              heldBody.write(e.data, 0, e.data.length);
              consumed(up, this, e.flow);
              if (e.end) {
                patch(held, heldBody.toByteArray(), true);
                return;
              }
              if (heldBody.size() > ResponsePatch.LIMIT) {
                patchNote = "the body is over " + ResponsePatch.LIMIT / (1024 * 1024) + " MB";
                if (!pass(held, heldBody.toByteArray(), null, false)) return;
                held = null;
                heldBody = null;
              }
              continue;
            }
            capture(e.data);
            if (e.end) emit(null);
            if (!data(app, this, e.data, e.end)) return;
            consumed(up, this, e.flow);
          }
        }
        if (e.end) {
          synchronized (lock) {
            settle(this);
          }
          return;
        }
      }
    }

    private void capture(byte[] d) {
      synchronized (this) {
        if (x.respBody == null) x.respBody = new Tap.Body(false);
        x.respBody.add(d, 0, d.length);
      }
    }

    private boolean send(List<String[]> fields, boolean end) {
      synchronized (lock) {
        if (over || closed) return false;
        headers(app, a, fields, end);
        settle(this);
        return true;
      }
    }

    /** The held answer, merged with the rule's patch when it can be; with `end`, the stream's end too. */
    private boolean patch(List<String[]> fields, byte[] body, boolean end) throws IOException {
      NetEngine.Response r = response(fields, body.length);
      ResponsePatch.Outcome o = ResponsePatch.apply(x.method, r, new ByteArrayInputStream(body), rule.patch, rule.id);
      if (!o.patched) {
        patchNote = o.note;
        return pass(fields, body, null, end);
      }
      patchNote = "";
      List<String[]> h = new ArrayList<>();
      for (String[] f : fields) if (f[0].startsWith(":")) h.add(f);
      for (String[] f : o.resp.headers) h.add(new String[] {f[0].toLowerCase(Locale.ROOT), f[1]});
      return pass(h, o.src.readAllBytes(), TapHttp2.plain(h), end);
    }

    private boolean pass(List<String[]> fields, byte[] body, List<String[]> shown, boolean end) {
      if (shown != null) {
        synchronized (this) {
          x.respHeaders = shown;
        }
      }
      capture(body);
      if (end) emit(null);
      return send(fields, false) && data(app, this, body, end);
    }

    private int status(List<String[]> fields) {
      try {
        return Integer.parseInt(String.valueOf(Tap.header(fields, ":status")).trim());
      } catch (NumberFormatException e) {
        return 0;
      }
    }

    /** The answer's head as the patch code reads one; with a length, the body's as held. */
    private NetEngine.Response response(List<String[]> fields, int length) {
      NetEngine.Response r = new NetEngine.Response();
      r.status = status(fields);
      r.text = "";
      for (String[] f : TapHttp2.plain(fields)) {
        if (length < 0 || !f[0].equalsIgnoreCase("content-length") && !f[0].equalsIgnoreCase("transfer-encoding")) r.headers.add(f);
      }
      if (length >= 0) r.headers.add(new String[] {"content-length", String.valueOf(length)});
      return r;
    }

    /** The exchange, to the inspector and the recording, once: just before its end reaches the app, so a save after it has it. */
    void emit(String error) {
      Recording.Entry e;
      synchronized (this) {
        if (emitted || x.t0 == 0) return;  // t0: it had not begun
        emitted = true;
        // The app gave it up, but only for the rule.
        if (rule != null && "timeout".equals(rule.fail)) error = Inspector.FAILURES.get(rule.fail);
        e = Tap.entry(x, System.nanoTime(), error, false);
      }
      e.reqHeaders = Tap.redacted(e.reqHeaders);
      e.respHeaders = Tap.redacted(e.respHeaders);
      if (e.trailers != null) e.trailers = Tap.redacted(e.trailers);
      Net.noteFailure(e);
      conn.add(e, rule == null ? 0 : rule.id, addedMs, false, rule == null || !rule.patching ? null : patchNote == null ? "the answer never came" : patchNote);
    }
  }

  private static final java.util.Set<String> CONNECTION_HEADERS = java.util.Set.of("connection", "keep-alive", "proxy-connection", "transfer-encoding", "upgrade");
}
