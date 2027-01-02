package dev.apksim.net;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.function.Supplier;

import static java.nio.charset.StandardCharsets.US_ASCII;
import static java.nio.charset.StandardCharsets.UTF_8;

/** A reply arrives during a HAR snapshot. Run in its own JVM by scripts/check-net-tap.sh. */
public final class HarSnapshotCheck {
  private static void check(boolean ok, String message) {
    if (!ok) throw new AssertionError(message);
  }

  private static void sync(Runnable work) {
    check(Tap.sync(work, 2000), "tap timeout");
  }

  private static void feed(Tap.Conn c, boolean out, byte[] bytes) {
    c.feed(out, bytes, 0, bytes.length);
  }

  // Queue the answer after the real decoder copies the pending rows, before Tap.unfinished's
  // latch opens. The tap must then decode it before it handles Tap.connections.
  private static final class Gap implements Tap.Decoder {
    final Tap.Conn c;
    final Tap.Decoder decoder;
    final byte[] reply;
    volatile int copied = -1;

    Gap(Tap.Conn c, byte[] reply) {
      this.c = c;
      this.decoder = c.decoder;
      this.reply = reply;
    }

    public String protocol() { return decoder.protocol(); }
    public void bytes(boolean out, byte[] data, long at) throws IOException { decoder.bytes(out, data, at); }
    public void end(boolean eof, String error, long at) { decoder.end(eof, error, at); }

    public void unfinished(List<Recording.Entry> out) {
      decoder.unfinished(out);
      copied = out.size();
      c.decoder = decoder;
      feed(c, false, reply);
    }
  }

  private static byte[] join(byte[]... parts) {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    for (byte[] part : parts) out.writeBytes(part);
    return out.toByteArray();
  }

  private static byte[] frame(int type, int flags, int stream, int... data) {
    byte[] f = new byte[9 + data.length];
    f[2] = (byte) data.length;
    f[3] = (byte) type;
    f[4] = (byte) flags;
    f[8] = (byte) stream;
    for (int i = 0; i < data.length; i++) f[9 + i] = (byte) data[i];
    return f;
  }

  private static byte[] get(int stream) {
    // HPACK indexed GET, http, / and literal :authority x.test.
    return frame(1, 5, stream, 0x82, 0x86, 0x84, 1, 6, 'x', '.', 't', 'e', 's', 't');
  }

  private static String save(Path path) throws IOException {
    String result = Net.command(new String[] {"network", "save"});
    check(result.startsWith("saved "), result);
    return Files.readString(path);
  }

  private static void expect(String name, Tap.Conn c, String json, List<String> expected) {
    Map<?, ?> log = (Map<?, ?>) ((Map<?, ?>) Json.parse(json)).get("log");
    List<String> actual = new ArrayList<>();
    for (Object item : (List<?>) log.get("entries")) {
      Map<?, ?> row = (Map<?, ?>) item;
      Map<?, ?> request = (Map<?, ?>) row.get("request"), response = (Map<?, ?>) row.get("response");
      check("GET".equals(request.get("method")) && "http://x.test/".equals(request.get("url"))
          && Integer.toString(c.id).equals(row.get("connection")), name + " wrong request");
      String state = Boolean.TRUE.equals(row.get("_apksimUnfinished")) ? "pending" : "final";
      String body = (String) ((Map<?, ?>) response.get("content")).get("text");
      int status = ((Number) response.get("status")).intValue();
      actual.add(state + " " + status + (body.isEmpty() ? "" : " " + body)
          + (row.containsKey("_apksimError") ? " " + row.get("_apksimError") : ""));
    }
    // Identical requests can have the same start time. Check the body on the right row either way.
    Collections.sort(actual);
    check(actual.equals(expected), name + " got " + actual + ", wanted " + expected);
  }

  private static void run(Path path, String name, byte[] requests, byte[] initial, byte[] reply, byte[] last,
      List<String> before, List<String> during, List<String> after) throws IOException {
    name = (path == null ? "capture " : "save ") + name;
    Recording r = Net.recording = new Recording(path,
        new Recording.Match(Set.of("method", "url", "body"), Set.of(), Set.of(), Net.redact));
    Tap.Conn c = new Tap.Conn(null, "x.test", 80, false, 0);
    c.swept = true;  // No backing socket for the idle sweep. End explicitly.
    feed(c, true, requests);
    if (initial != null) feed(c, false, initial);
    expect(name, c, path == null ? new String(Net.captured(w -> true).get(), UTF_8) : save(path), before);
    List<Recording.Entry> pending = Tap.unfinished();
    Gap gap = new Gap(c, reply);
    sync(() -> c.decoder = gap);
    Supplier<byte[]> captured = path == null ? Net.captured(w -> true) : null;
    String saved = path == null ? null : save(path);
    int left = last == null ? 0 : 1;
    check(gap.copied == before.size() && r.size() == before.size() - left && Tap.inFlight() == left, name + " missed gap");
    if (last != null) feed(c, false, last);
    sync(() -> {});
    check(r.size() == after.size() && Tap.inFlight() == 0, name + " missing reply");
    // The deferred HAR must still show what was selected before the last reply.
    expect(name, c, path == null ? new String(captured.get(), UTF_8) : saved, during);
    if (path == null) {
      expect(name, c, new String(Net.captured(w -> true).get(), UTF_8), after);
      // Another snapshot may still hold the copies from before the gap.
      expect(name, c, r.harLater(w -> true, pending, List.of(), null, null).get(), after);
      // Put only the earlier copies inside the capture interval. An excluded final row cannot replace one.
      for (Recording.Entry e : pending) e.wallMs = 1;
      expect(name, c, r.harLater(w -> w == 1, pending, List.of(), null, null).get(), before);
      expect(name, c, r.harLater(w -> false, pending, List.of(), null, null).get(), List.of());
    } else {
      String settled = save(path);
      expect(name, c, settled, after);
      check(settled.equals(save(path)), name + " repeat save");
    }
    c.end(true, null);
    sync(() -> {});
  }

  private static void cases(Path path) throws IOException {
    byte[] get = "GET / HTTP/1.1\r\nHost: x.test\r\n\r\n".getBytes(US_ASCII);
    byte[] ok = "HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n".getBytes(US_ASCII);
    String open = "pending 0", done = "final 200", reset = "final 0 the server reset the stream: CANCEL";
    List<String> pair = List.of(open, open), one = List.of(done, open), both = List.of(done, done);
    run(path, "single", get, null, ok, null, List.of(open), List.of(done), List.of(done));
    run(path, "pipeline", join(get, get), null, ok, ok, pair, one, both);
    run(path, "both replies", join(get, get), null, join(ok, ok), null, pair, both, both);

    byte[] settings = frame(4, 0, 0);
    byte[] h2 = join(TapHttp2.PREFACE, settings, get(1), get(3));
    byte[] first = frame(1, 5, 1, 0x88);
    run(path, "stream 3 first", h2, null, join(settings, frame(1, 5, 3, 0x88)), first, pair, one, both);
    run(path, "reset", h2, null, join(settings, frame(3, 0, 3, 0, 0, 0, 8)), first, pair,
        List.of(reset, open), List.of(reset, done));
    byte[] partial = join(settings, frame(1, 4, 1, 0x88), frame(0, 0, 1, 'A'), frame(1, 4, 3, 0x88), frame(0, 0, 3, 'B'));
    run(path, "partial bodies", h2, partial, frame(0, 1, 3, '!'), frame(0, 1, 1, '?'),
        List.of("pending 200 A", "pending 200 B"), List.of("final 200 B!", "pending 200 A"),
        List.of("final 200 A?", "final 200 B!"));
  }

  public static void main(String[] args) throws Exception {
    // Only explicit saves may replace the file while this JVM checks its contents.
    var flag = Net.class.getDeclaredField("flushPending");
    flag.setAccessible(true);
    flag.setBoolean(null, true);
    Tap.set(true);
    Path path = Files.createTempFile("har-snapshot", ".har");
    try {
      cases(null);
      cases(path);
      System.out.println("ok   HAR snapshots during HTTP/1 and HTTP/2 replies");
    } finally {
      Files.deleteIfExists(path);
    }
  }
}
