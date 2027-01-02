package dev.apksim.net;

import dev.apksim.Answers;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Iterator;
import java.util.Set;
import java.util.concurrent.TimeUnit;

/** Plain JVM check for network save, with no sockets. Run in a fresh process by scripts/check-net-fetch.sh. */
public final class NetSaveCheck {
  private static int failures;

  private static void check(boolean ok, String what) {
    System.out.println((ok ? "ok   " : "FAIL ") + what);
    if (!ok) failures++;
  }

  private static Recording.Entry entry(int n) {
    Recording.Entry e = new Recording.Entry();
    e.method = "GET";
    e.url = "https://example.test/" + n;
    e.status = 200;
    return e;
  }

  private static String save() {
    return Net.command(new String[] {"network", "save"});
  }

  private static boolean failed(String answer) throws Exception {
    var method = Answers.class.getDeclaredMethod("isFailed", String.class);
    method.setAccessible(true);
    return (boolean) method.invoke(null, answer);
  }

  private static void exercise(Path path, boolean fetch) throws Exception {
    Recording r = new Recording(path, new Recording.Match(Set.of("method", "url"), Set.of(), Set.of(), Set.of()));
    if (fetch) {
      Net.mode = Net.Mode.REPLAY;
      Net.fetched = r;
      r.tapless = true;
    } else {
      Net.recording = r;
    }
    r.add(entry(1));
    String first = save();
    check(!failed(first) && first.equals("saved 1 entries to " + path), first);
    byte[] before = Files.readAllBytes(path);
    r.add(entry(2));
    Path tmp = Files.createDirectory(path.resolveSibling(path.getFileName() + ".apksim-tmp"));
    String error = save();
    check(failed(error) && error.startsWith("error:") && error.contains(path.toString()), "failed write: " + error);
    check(Arrays.equals(before, Files.readAllBytes(path)), "the previous HAR survived");
    Files.delete(tmp);
    Net.flush();  // no new exchange or forced save to mark it dirty again
    check(Recording.load(path, r.match).size() == 2, "exit retries the failed write");

    // A clean recording still has to try the rename for an explicit save.
    Path backup = Files.move(path, path.resolveSibling(path.getFileName() + ".previous"));
    Files.createDirectory(path);
    String rename = save();
    check(failed(rename) && rename.startsWith("error:") && Files.isDirectory(path), "failed rename: " + rename);
    Files.delete(path);
    Files.move(backup, path);
    String retry = save();
    check(!failed(retry) && retry.equals("saved 2 entries to " + path) && !Files.exists(tmp), "explicit retry succeeded");

    // Let another thread add an entry after the save has taken its snapshot, as it encodes the third response.
    // Waiting on r releases the recording monitor even when the encoder still holds it.
    Recording.Entry third = entry(3);
    third.respHeaders = new ArrayList<>() {
      @Override public Iterator<String[]> iterator() {
        synchronized (r) {
          if (r.size() == 3) {
            Thread.ofVirtual().name("apksim-net-save-check").start(() -> {
              synchronized (r) {
                r.add(entry(4));
                r.notifyAll();
              }
            });
            long end = System.nanoTime() + TimeUnit.SECONDS.toNanos(5);
            try {
              while (r.size() == 3) {
                long left = end - System.nanoTime();
                if (left <= 0) throw new AssertionError("concurrent add timed out");
                TimeUnit.NANOSECONDS.timedWait(r, left);
              }
            } catch (InterruptedException e) {
              throw new AssertionError(e);
            }
          }
        }
        return super.iterator();
      }
    };
    r.add(third);
    String answer = save();
    check(r.size() == 4 && Recording.load(path, r.match).size() == 3, "one entry arrived after the snapshot");
    check(!failed(answer) && answer.equals("saved 3 entries to " + path), "snapshot count: " + answer);
    check(save().equals("saved 4 entries to " + path) && Recording.load(path, r.match).size() == 4, "a later save includes it");
  }

  public static void main(String[] args) throws Exception {
    Path dir = Files.createTempDirectory("net-save-");
    try {
      exercise(dir.resolve("record.har"), false);
      exercise(dir.resolve("fetch.har"), true);
    } finally {
      try (var files = Files.list(dir)) {
        for (Path file : files.toList()) Files.delete(file);
      }
      Files.delete(dir);
    }
    if (failures != 0) throw new AssertionError(failures + " network save checks failed");
  }
}
