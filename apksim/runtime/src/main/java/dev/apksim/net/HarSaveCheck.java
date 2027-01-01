package dev.apksim.net;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Random;
import java.util.Set;
import java.util.concurrent.locks.LockSupport;

/**
 * Checks that a recording's file, whose saves copy what the last one encoded (docs/internals/network.md "Saving a
 * recording"), is byte for byte what encoding all of it gives: after random runs of exchanges added in and out of order,
 * WebSocket messages, certificates and saves, with the file cut short, written over, replaced or deleted by somebody
 * else between two saves and during one, and after saves that failed. Also that it does copy, that entries added while it
 * saves are in the next one, and that no descriptor stays open. Run by scripts/check-har-save.sh (a number: the seed);
 * exits 1 on any failure.
 */
public final class HarSaveCheck {
  private static int failures;
  private static Random random;

  private static void check(boolean ok, String what) {
    System.out.println((ok ? "ok   " : "FAIL ") + what);
    if (!ok) failures++;
  }

  private static Recording recording(Path f, boolean tapless) {
    Recording r = new Recording(f, new Recording.Match(Set.of("method", "url", "body"), Set.of(), Set.of(), Set.of("cookie", "authorization")));
    r.tapless = tapless;
    return r;
  }

  private static byte[] body(int size) {
    byte[] b = new byte[size];
    random.nextBytes(b);
    int kind = random.nextInt(3);
    if (kind == 0) return b;  // base64
    if (kind == 1) return "é\"\\\n\t漢😀 }],\"entries\": [".repeat(size / 30).getBytes(StandardCharsets.UTF_8);
    for (int i = 0; i < size; i++) b[i] = (byte) (i % 12 == 0 ? '"' : 'a' + (b[i] & 15));
    return b;
  }

  private static Recording.Entry entry(long wall) {
    Recording.Entry e = new Recording.Entry();
    e.wallMs = wall;
    e.started = java.time.Instant.ofEpochMilli(wall).toString();
    e.method = random.nextBoolean() ? "GET" : "POST";
    e.url = "https://example.test/é/" + wall + "?q=%22" + random.nextInt(9) + "&bad=%zz";
    e.reqHeaders.add(new String[] {"Accept", "\"entries\": ["});
    if (e.method.equals("POST")) e.reqBody = body(random.nextInt(3000));
    e.status = 200;
    e.respHeaders.add(new String[] {"Content-Type", "application/json"});
    // Now and then larger than the buffer the file is written through.
    e.respBody = body(random.nextInt(10) == 0 ? 100_000 + random.nextInt(200_000) : random.nextInt(4000));
    if (random.nextInt(8) == 0) e.error = "cut short";
    if (random.nextInt(8) == 0) e.unfinished = true;
    if (random.nextInt(8) == 0) e.secretResp = List.of(new String[][] {{"Set-Cookie", "s=" + wall}});
    if (random.nextInt(6) == 0) e.ws = Collections.synchronizedList(new ArrayList<>());
    return e;
  }

  /** The file as it is written with nothing copied: every entry encoded, in one piece. */
  private static byte[] whole(Recording r) {
    List<Recording.Entry> all = new ArrayList<>(r.entries);
    all.sort(java.util.Comparator.comparingLong(e -> e.wallMs));
    return Json.write(r.harRoot(all, r.certificates, r.tapless ? null : List.of(), null, null)).getBytes(StandardCharsets.UTF_8);
  }

  private static boolean same(Recording r) throws IOException {
    return java.util.Arrays.equals(Files.readAllBytes(r.path), whole(r));
  }

  private static boolean fails(Recording r) {
    try {
      r.save();
      return false;
    } catch (IOException expected) {
      return true;
    }
  }

  /** What somebody else does to the file, through a channel to the file as it was. */
  private static void spoil(FileChannel c) throws IOException {
    long size = c.size();
    if (random.nextBoolean()) c.truncate((long) (size * random.nextDouble()));
    else c.write(ByteBuffer.wrap("SPOILED".repeat(1 + random.nextInt(3000)).getBytes(StandardCharsets.UTF_8)), (long) (size * random.nextDouble()));
  }

  private static void sequence(Path dir, int n) throws Exception {
    Path f = dir.resolve("rec" + n + ".har"), tmp = dir.resolve("rec" + n + ".har.apksim-tmp");
    Recording r = recording(f, n % 2 == 0);
    List<String> did = new ArrayList<>();
    for (int step = 0; step < 120; step++) {
      int op = random.nextInt(17);
      switch (op) {
        case 0, 1, 2, 3 -> r.add(entry(1_700_000_000_000L + step * 10));
        case 4 -> r.add(entry(1_700_000_000_000L + random.nextInt(1200)));  // out of order, or at the same time
        case 5, 6 -> {
          for (Recording.Entry e : r.entries) {
            if (e.ws == null) continue;
            e.ws.add(new Recording.WsMessage(random.nextBoolean(), step, 1 + random.nextInt(2), body(random.nextInt(200)), 5, random.nextBoolean()));
            if (e.ws.size() > 3) e.ws.remove(0);
          }
        }
        case 7 -> r.certificates("h" + random.nextInt(4), List.of("cert" + step));
        case 8 -> r.notKept("GET", "https://example.test/" + step, 401, "why");
        case 9, 10, 11 -> r.save();
        case 12 -> {  // spoiled between two saves; the same size and the old time put back must not hide it
          if (Files.exists(f)) {
            var time = Files.getLastModifiedTime(f);
            Thread.sleep(10);  // Linux keeps file times to a few ms
            try (FileChannel c = FileChannel.open(f, StandardOpenOption.WRITE)) {
              if (random.nextBoolean()) spoil(c);
              else c.write(ByteBuffer.wrap("X".getBytes(StandardCharsets.UTF_8)), c.size() / 2);
            }
            Files.setLastModifiedTime(f, time);
          }
        }
        case 13 -> {  // replaced by another file, as long
          if (Files.exists(f)) {
            Path other = dir.resolve("other");
            Files.write(other, new byte[(int) Files.size(f)]);
            Files.move(other, f, StandardCopyOption.REPLACE_EXISTING);
          }
        }
        case 14 -> Files.deleteIfExists(f);
        case 15 -> {  // spoiled while it is copied
          if (!Files.exists(f)) break;
          Thread.sleep(10);  // as above: the save before it may be in the same tick
          try (FileChannel c = FileChannel.open(f, StandardOpenOption.WRITE)) {
            long wait = random.nextInt(3_000_000);
            Thread t = new Thread(() -> {
              LockSupport.parkNanos(wait);
              try {
                spoil(c);
              } catch (IOException e) {
                throw new java.io.UncheckedIOException(e);
              }
            });
            t.start();
            r.save();
            t.join();
          }
        }
        default -> {  // a save that cannot write, then one that cannot put its file in place
          Files.deleteIfExists(tmp);  // a failed save leaves it: the next one writes over it
          Files.createDirectory(tmp);
          if (!fails(r)) throw new IllegalStateException("saved over a folder");
          Files.delete(tmp);
          Path aside = dir.resolve("aside");
          boolean was = Files.exists(f);
          if (was) Files.move(f, aside);
          Files.createDirectories(f.resolve("in the way"));
          if (!fails(r)) throw new IllegalStateException("renamed over a folder");
          Files.delete(f.resolve("in the way"));
          Files.delete(f);
          if (was) Files.move(aside, f);
        }
      }
      did.add(String.valueOf(op));
      if (op >= 9 && op <= 11 || op == 15 && Files.exists(f)) {
        if (!same(r)) {
          check(false, "run " + n + " is what a whole encoding gives, after " + String.join(" ", did));
          return;
        }
      }
    }
    r.save();
    if (!same(r)) check(false, "run " + n + " is what a whole encoding gives at its end, after " + String.join(" ", did));
    if (Files.exists(tmp)) check(false, "run " + n + " leaves no temporary file");
  }

  private static int descriptors() {
    String[] open = new java.io.File("/dev/fd").list();
    return open == null ? -1 : open.length;
  }

  public static void main(String[] args) throws Exception {
    long seed = args.length > 0 ? Long.parseLong(args[0]) : System.nanoTime();
    random = new Random(seed);
    Path dir = Files.createTempDirectory("apksim-har-save");
    try {
      // ---- it copies: an entry changed behind its back (none is, in a recording) shows which bytes were written
      Recording r = recording(dir.resolve("copied.har"), true);
      for (int i = 0; i < 5; i++) {
        Recording.Entry e = entry(i);
        e.ws = null;
        e.unfinished = false;
        r.add(e);
      }
      r.save();
      check(same(r), "a first save is what a whole encoding gives");
      r.entries.get(2).statusText = "encoded again";
      r.add(entry(9));
      r.save();
      check(!Files.readString(r.path).contains("encoded again"), "a second save copies the entries the first encoded");
      Files.delete(r.path);
      r.save();
      check(same(r), "with its file deleted, a save encodes all of it");

      // Two same-size replacements in one filesystem tick can reuse the original inode
      // and both times. Model the matching stamp without depending on filesystem timing.
      Path other = dir.resolve("replacement");
      byte[] changed = Files.readAllBytes(r.path);
      java.util.Arrays.fill(changed, (byte) 'X');
      Files.write(other, changed);
      Files.move(other, r.path, StandardCopyOption.REPLACE_EXISTING);
      var stamp = Recording.class.getDeclaredField("writtenStamp");
      stamp.setAccessible(true);
      stamp.set(r, Files.readAttributes(r.path, "unix:dev,ino,size,lastModifiedTime,ctime"));
      r.save();
      check(same(r), "a same-size replacement with matching metadata cannot supply stale entries");

      // ---- a thread the app interrupted (a crash on it saves on the way out) writes the file, whole and copied
      Recording cut = recording(dir.resolve("interrupted.har"), true);
      for (int i = 0; i < 3; i++) {
        Recording.Entry e = entry(i);
        e.ws = null;
        e.unfinished = false;
        cut.add(e);
        Thread.currentThread().interrupt();
        boolean failed = fails(cut), kept = Thread.interrupted();
        check(!failed && kept && same(cut), "save " + (i + 1) + " on an interrupted thread writes the file and leaves the interrupt");
      }
      cut.entries.get(0).statusText = "encoded again";
      Thread.currentThread().interrupt();
      boolean lost = fails(cut);
      Thread.interrupted();
      check(!lost && !Files.readString(cut.path).contains("encoded again"), "and copies what the save before it encoded");

      // ---- random runs, against the whole encoding
      int before = failures, open = descriptors(), runs = 30;
      for (int n = 0; n < runs; n++) sequence(dir, n);
      check(failures == before, runs + " random runs of 120 steps are byte for byte what a whole encoding gives (seed " + seed + ")");
      int left = descriptors() - open;
      check(left < 10, "no descriptor stays open after them: " + left + " more");

      // ---- entries added while it saves
      Recording busy = recording(dir.resolve("busy.har"), true);
      List<Recording.Entry> more = new ArrayList<>();
      for (int i = 0; i < 400; i++) more.add(entry(i));
      Thread adds = new Thread(() -> {
        for (Recording.Entry e : more) {
          busy.add(e);
          LockSupport.parkNanos(200_000);
        }
      });
      adds.start();
      boolean read = true;
      while (adds.isAlive()) {
        busy.save();
        read &= Json.parse(Files.readString(busy.path)) != null;
      }
      adds.join();
      busy.save();
      check(read && same(busy), "saved again and again while 400 entries are added: always whole, and all of them at the end");
    } finally {
      try (var files = Files.walk(dir)) {
        for (Path p : files.sorted(java.util.Comparator.reverseOrder()).toList()) Files.delete(p);
      }
    }
    System.out.println(failures == 0 ? "HAR save check passed" : failures + " failed");
    System.exit(failures == 0 ? 0 : 1);
  }
}
