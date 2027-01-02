package dev.apksim.art;

import java.awt.image.BufferedImage;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;
import java.util.zip.ZipFile;
import javax.imageio.ImageIO;

/**
 * Unit tests for Wave 2 Stream 5 ART host-tooling and observability parity:
 * Main CLI option parsing, ArtWatchdog, ArtTracer/ArtPerfettoWriter, ArtRecorder,
 * Inspection (`ui` commands), and image `diff`.
 */
public final class ToolingParityTest {
  public static void main(String[] args) throws Exception {
    Path tmp = Files.createTempDirectory("apksim-art-tooling-test-");
    try {
      testMainParse(tmp);
      testWatchdog();
      testPerfettoTracerAndProtobuf(tmp);
      testFlightRecorder(tmp);
      testRecordedFingers(tmp);
      testInspectionAndDiff(tmp);
      System.out.println("ToolingParityTest: all 6 suites passed");
    } finally {
      deleteTree(tmp);
    }
  }

  private static void testMainParse(Path tmp) throws Exception {
    Path dummyApk = tmp.resolve("app.apk");
    Path dummyTest = tmp.resolve("test.apk");
    Files.write(dummyApk, new byte[0]);
    Files.write(dummyTest, new byte[0]);

    // Valid interactive tooling options
    new Main().parse(new String[]{
        "--headless", "--snapshot", "--shot", tmp.resolve("s.png").toString(), "--exit-after-first-frame",
        "--anr-timeout", "10", "--ui-inspect", "names,recompositions,attributes",
        "--trace", tmp.resolve("t.perfetto-trace").toString(), "--trace-samples",
        "--rec", "all", "--rec-window", "120", "--rec-checkpoint", "15",
        "--rec-crash-dir", tmp.resolve("crashes").toString(), "--rec-crash-id", "crash-1",
        "--debug", "5005",
        dummyApk.toString()
    });

    // Valid instrumentation options with --realtime-clock, --precise-waits, --rec
    new Main().parse(new String[]{
        "--instrument", dummyTest.toString(), "--realtime-clock", "--precise-waits", "auto",
        "--rec", "net,db", dummyApk.toString()
    });

    // Invalid option combinations must throw IllegalArgumentException
    expectParseError("--trace-samples without --trace",
        "--trace-samples", dummyApk.toString());
    expectParseError("--anr-timeout negative",
        "--anr-timeout", "-1", dummyApk.toString());
    expectParseError("--ui-inspect unknown token",
        "--ui-inspect", "unknown", dummyApk.toString());
    expectParseError("--rec unknown channel",
        "--rec", "bogus", dummyApk.toString());
    expectParseError("--rec-crash-id path traversal",
        "--rec-crash-id", "../escape", dummyApk.toString());
    expectParseError("--realtime-clock without --instrument",
        "--realtime-clock", dummyApk.toString());
    expectParseError("--precise-waits bad value",
        "--instrument", dummyTest.toString(), "--precise-waits", "maybe", dummyApk.toString());
  }

  private static void expectParseError(String what, String... args) {
    try {
      new Main().parse(args);
    } catch (IllegalArgumentException expected) {
      return;
    }
    throw new AssertionError("expected IllegalArgumentException for: " + what);
  }

  private static void testWatchdog() {
    check(ArtWatchdog.hostOwned("shot"), "shot is host-owned");
    check(ArtWatchdog.hostOwned("trace"), "trace is host-owned");
    check(ArtWatchdog.hostOwned("rec"), "rec is host-owned");
    check(ArtWatchdog.hostOwned("ui"), "ui is host-owned");
    check(ArtWatchdog.hostOwned("diff"), "diff is host-owned");
    check(!ArtWatchdog.hostOwned("tap"), "tap is app-owned");

    // Disabled watchdog never starts a thread or halts.
    ArtWatchdog off = new ArtWatchdog(0);
    off.turn(true);
    off.turn(false);
    off.hold();
    off.release();
    off.idle();
    off.stop();

    // Active watchdog cleanly tracks turns, holds, and stops without triggering.
    ArtWatchdog wd = new ArtWatchdog(30);
    wd.turn(true);
    wd.turn(false);
    wd.hold();
    wd.release();
    wd.idle();
    wd.stop();
  }

  private static void testPerfettoTracerAndProtobuf(Path tmp) throws Exception {
    check(!ArtTracer.enabled, "tracer off initially");
    check(ArtTracer.status().equals("trace off"), "status when off");

    Vm vm = new Vm(List.of(), "dev.apksim.toolingtest");
    Path traceFile = tmp.resolve("unit.perfetto-trace");

    String started = ArtTracer.command(vm, "start " + traceFile + " --samples 5");
    check(started.startsWith("tracing to "), started);
    check(ArtTracer.enabled, "tracer enabled");
    check(ArtTracer.command(vm, "start " + traceFile).startsWith("error: already tracing"), "duplicate start refused");
    check(ArtTracer.command(vm, "status").startsWith("tracing to "), "status while active");

    // Exercise android.os.Trace platform hooks
    check(Integer.valueOf(1).equals(ArtTracer.call(vm, "isEnabled()Z", new Object[0])), "Trace.isEnabled()");
    ArtTracer.call(vm, "beginSection(Ljava/lang/String;)V", new Object[]{"UnitSection"});
    ArtTracer.call(vm, "beginAsyncSection(Ljava/lang/String;I)V", new Object[]{"AsyncWork", 42});
    ArtTracer.call(vm, "setCounter(Ljava/lang/String;J)V", new Object[]{"apksim.frames", 7L});
    ArtTracer.call(vm, "instant(JLjava/lang/String;)V", new Object[]{0L, "UnitInstant"});
    ArtTracer.call(vm, "endAsyncSection(Ljava/lang/String;I)V", new Object[]{"AsyncWork", 42});
    ArtTracer.call(vm, "endSection()V", new Object[0]);
    Thread.sleep(30); // let sampler capture at least one stack sample

    String stopped = ArtTracer.command(vm, "stop");
    check(stopped.startsWith("trace saved to "), stopped);
    check(!ArtTracer.enabled, "tracer disabled after stop");
    check(Integer.valueOf(0).equals(ArtTracer.call(vm, "isEnabled()Z", new Object[0])), "Trace.isEnabled() false");
    check(ArtTracer.command(vm, "stop").startsWith("error: not tracing"), "double stop refused");

    byte[] bytes = Files.readAllBytes(traceFile);
    check(bytes.length > 50, "trace file non-empty");
    Map<String, Integer> stats = parsePerfettoStats(bytes);
    check(stats.get("packets") >= 6, "packets: " + stats);
    check(stats.get("processDescriptors") >= 1, "process descriptor: " + stats);
    check(stats.get("trackEvents") >= 5, "track events: " + stats);
    check(stats.get("samples") >= 1, "stack samples: " + stats);
    check(stats.get("pkgMatch") >= 1, "process name matches package: " + stats);

    // Also test in-memory stopToBytes
    check(ArtTracer.start(vm, null, false, 5L).startsWith("tracing to (memory)"), "memory start");
    ArtTracer.beginSection("apksim", "Host.render");
    ArtTracer.endSection("apksim");
    byte[] mem = ArtTracer.stopToBytes();
    check(mem.length > 20 && parsePerfettoStats(mem).get("trackEvents") >= 2, "memory bytes valid");
  }

  private static void testFlightRecorder(Path tmp) throws Exception {
    ArtRecorder.resetStaticFlags();
    Set<String> parsed = new LinkedHashSet<>();
    check(ArtRecorder.parseChannels("all", parsed) && parsed.size() == 5, "parse all");
    parsed.clear();
    check(ArtRecorder.parseChannels("input,db+values", parsed) && parsed.contains("db+values"), "parse db+values");
    check(!ArtRecorder.parseChannels("invalid_channel", new LinkedHashSet<>()), "reject invalid");

    Vm vm = new Vm(List.of(), "dev.apksim.toolingtest");
    Framework fw = vm.framework;
    ArtRecorder.Config cfg = new ArtRecorder.Config();
    ArtRecorder.parseChannels("input,logcat,db,net", cfg.channels);
    cfg.windowSec = 60;
    cfg.crashDir = tmp.resolve("crash-out");
    cfg.crashId = "unit-crash";

    ArtRecorder rec = new ArtRecorder(vm, null, cfg);
    vm.recorder = rec;
    check(rec.command(fw, "status").startsWith("rec: input logcat net db"), rec.command(fw, "status"));
    check(rec.command(fw, "window 90").equals("window: 90s"), "window update");

    // Write a dummy file and a -shm file into guest storage to verify checkpoint/data.zip filtering
    vm.storage.create("/data/user/0/dev.apksim.toolingtest/files", true, true);
    try (OutputStream out = vm.storage.create("/data/user/0/dev.apksim.toolingtest/files/note.txt")) {
      out.write("hello".getBytes(StandardCharsets.UTF_8));
    }
    try (OutputStream out = vm.storage.create("/data/user/0/dev.apksim.toolingtest/files/test.db-shm")) {
      out.write("skipme".getBytes(StandardCharsets.UTF_8));
    }

    String noAct = rec.command(fw, "checkpoint now");
    check(noAct.startsWith("error: no activity"), noAct);
    fw.launch("Landroid/app/Activity;");

    String cp = rec.command(fw, "checkpoint now");
    check(cp.startsWith("checkpoint #"), cp);
    String ver = rec.command(fw, "checkpoint verify");
    check(ver.contains(" ok:"), ver);

    // Record events after checkpoint (input.jsonl begins at the checkpoint uptime)
    rec.recordTouch(0, 100, 200);
    rec.recordTouch(5, 0, 11, 12);
    rec.recordTouch(6, 0, 13, 14);
    rec.recordTouch(2, 4, 15, 16);
    rec.recordTouch(1, 100, 200);
    rec.recordType("secretpw", true, false);
    rec.recordType("abc", false, false);
    rec.recordCommand("clipboard", "set super-secret-clipboard");
    rec.recordCommand("notifications", "reply 1 my-secret-reply");
    rec.recordCommand("open", "apksim://inspect");
    rec.recordLog("I", "UnitTag", "hello recorder", null);
    rec.recordDb("/data/user/0/dev.apksim.toolingtest/databases/trips.db", "query",
        "SELECT * FROM trips WHERE name=?", new Object[]{"SecretTripValue"});

    Path bundle = tmp.resolve("unit.apkrec");
    String sv = rec.command(fw, "save 60 " + bundle);
    check(sv.startsWith("saving "), sv);
    rec.awaitSaves();
    check(Files.isRegularFile(bundle), "bundle written");

    try (ZipFile z = new ZipFile(bundle.toFile())) {
      check(z.getEntry(ArtCheckpoint.ENTRY) != null, ArtCheckpoint.ENTRY);
      String manifest = readEntry(z, "manifest.json");
      check(manifest.contains("\"format\":\"apksim-flight-recording/1\""), manifest);
      check(manifest.contains("\"package\":\"dev.apksim.toolingtest\""), manifest);
      check(manifest.contains("\"artStateVersion\":1"), manifest);
      String input = readEntry(z, "input.jsonl");
      check(input.contains("\"ev\":\"down\"") && input.contains("\"ev\":\"up\""), input);
      check(input.contains("\"ev\":\"down\",\"x\":100,\"y\":200}"), "first finger has no id: " + input);
      check(input.contains("\"ev\":\"pointer-down\",\"x\":11,\"y\":12,\"v\":0}"), "further finger down: " + input);
      check(input.contains("\"ev\":\"pointer-up\",\"x\":13,\"y\":14,\"v\":0}"), "finger lifted: " + input);
      check(input.contains("\"ev\":\"move\",\"x\":15,\"y\":16,\"v\":4}"), "another finger moves: " + input);
      check(input.contains("\"redacted\":true"), "password redacted: " + input);
      check(!input.contains("super-secret-clipboard"), "clipboard excluded");
      check(!input.contains("my-secret-reply") && input.contains("<15 characters>"), "reply redacted: " + input);
      String logcat = readEntry(z, "logcat.txt");
      check(logcat.contains("I/UnitTag: hello recorder"), logcat);
      String db = readEntry(z, "db.jsonl");
      check(db.contains("trips.db") && !db.contains("SecretTripValue"), "db values excluded by default: " + db);
      byte[] dataZip = z.getInputStream(z.getEntry("checkpoint/data.zip")).readAllBytes();
      try (var zis = new java.util.zip.ZipInputStream(new ByteArrayInputStream(dataZip))) {
        Set<String> names = new HashSet<>();
        for (var e = zis.getNextEntry(); e != null; e = zis.getNextEntry()) names.add(e.getName());
        check(names.contains("package"), "data.zip has package");
        check(names.stream().anyMatch(n -> n.endsWith("note.txt")), "data.zip has note.txt: " + names);
        check(names.stream().noneMatch(n -> n.endsWith("-shm") || n.endsWith("-journal")), "data.zip excludes -shm/-journal");
      }
    }

    // Clear + turn off logcat
    check(rec.command(fw, "off logcat").equals("logcat: off"), "off logcat");
    check(rec.command(fw, "clear").equals("cleared"), "clear");
    Path cleared = tmp.resolve("cleared.apkrec");
    rec.command(fw, "save 60 " + cleared);
    rec.awaitSaves();
    try (ZipFile z = new ZipFile(cleared.toFile())) {
      check(readEntry(z, "logcat.txt").isEmpty(), "logcat empty after clear");
      check(z.getEntry("db.jsonl") == null, "db.jsonl absent after clear");
    }

    // Crash auto-save
    rec.saveCrash(fw, "java.lang.RuntimeException: boom");
    Path crashFile = cfg.crashDir.resolve("unit-crash.apkrec");
    check(Files.isRegularFile(crashFile), "crash bundle written");
    try (ZipFile z = new ZipFile(crashFile.toFile())) {
      String man = readEntry(z, "manifest.json");
      check(man.contains("\"crash\":\"java.lang.RuntimeException: boom\""), man);
    }
    ArtRecorder.resetStaticFlags();
  }

  /** What the touch commands record: every finger that moved, and the last release with its finger's id + 1 when it was named. */
  private static void testRecordedFingers(Path tmp) throws Exception {
    ArtRecorder.resetStaticFlags();
    Vm vm = new Vm(List.of(), "dev.apksim.toolingtest");
    vm.networkAllowed = vm.network = false;
    Framework fw = vm.framework;
    fw.launch("Landroid/app/Activity;");
    ArtRecorder.Config cfg = new ArtRecorder.Config();
    ArtRecorder.parseChannels("input", cfg.channels);
    ArtRecorder rec = new ArtRecorder(vm, null, cfg);
    vm.recorder = rec;
    check(rec.command(fw, "checkpoint now").startsWith("checkpoint #1"), "checkpoint before recorded fingers");
    List<String> lines = List.of(
        "down 10 20", "move 11 21", "second-down 30 40 1 0 12 22", "move id 1 31 41", "move 13 23 1 32 42", "move id 1 33 43 0 14 24",
        "second-up 15 25 0 1 34 44", "move id 1 35 45", "up 36 46 1",
        "down 50 60 3", "up 51 61", "down 52 62", "up 53 63 0", "down 54 64", "second-down 1 2 1 9 3 4", "second-down 300 400 1 0 10 20 0 30 40", "move 1 2 1 3 4", "cancel 0 0",
        // Pointer 0 lifts first of three, and the last one is not pointer 0 either.
        "down 10 11", "second-down 20 21 1", "second-down 30 31 2", "second-up 12 13 0", "move id 1 22 23 2 32 33", "second-up 24 25 1",
        "move id 2 34 35", "up 36 37 2",
        // An up without an ID ends the whole gesture from the lowest finger that is left.
        "down 10 11", "second-down 20 21 1", "second-down 30 31 31", "second-up 12 13 0", "up 26 27",
        "down 40 41 31", "up 42 43 31",
        // A cancel names the lowest finger that is left, where it was.
        "down 10 11", "second-down 20 21 1", "second-down 30 31 2", "second-up 12 13 0", "cancel 0 0");
    Set<String> refused = Set.of("second-down 1 2 1 9 3 4", "second-down 300 400 1 0 10 20 0 30 40", "move 1 2 1 3 4");
    for (String line : lines) {
      String answer = fw.command("touch " + line);
      check(answer.equals("ok") != refused.contains(line), line + ": " + answer);
    }
    rec.recordTouch(3, -1, 7, 8); // every finger where it was
    rec.recordTouch(3, 0, 7, 8);
    Path bundle = tmp.resolve("fingers.apkrec");
    rec.command(fw, "save 60 " + bundle);
    rec.awaitSaves();
    try (ZipFile z = new ZipFile(bundle.toFile())) {
      byte[] state = z.getInputStream(z.getEntry("checkpoint/state.bin")).readAllBytes();
      try (var in = new java.io.DataInputStream(new ByteArrayInputStream(state))) {
        check(in.readInt() == 1, "state.bin count");
        check(in.readUTF().equals("android.app.Activity"), "state.bin activity");
        check(in.readInt() == -1 && in.readInt() == -1, "state.bin intent/bundle lengths");
      }
      List<String> events = new ArrayList<>();
      for (String line : readEntry(z, "input.jsonl").split("\n"))
        if (line.contains("\"ev\"")) events.add(line.substring(line.indexOf("\"ev\":") + 5).replaceAll("\"(x|y)\":|[\"}]", "").replace("v:", "v").replace(',', ' '));
      List<String> expected = List.of(
          "down 10 20", "move 11 21", "pointer-move 12 22 v0", "pointer-down 30 40 v1", "move 31 41 v1",
          "pointer-move 13 23 v0", "move 32 42 v1", "pointer-move 33 43 v1", "move 14 24",
          "pointer-move 34 44 v1", "pointer-up 15 25 v0", "move 35 45 v1", "up 36 46 v2",
          "down 50 60 v3", "up 51 61", "down 52 62", "up 53 63 v1", "down 54 64", "cancel 54 64",
          "down 10 11", "pointer-down 20 21 v1", "pointer-down 30 31 v2", "pointer-up 12 13 v0", "pointer-move 22 23 v1", "move 32 33 v2",
          "pointer-up 24 25 v1", "move 34 35 v2", "up 36 37 v3",
          "down 10 11", "pointer-down 20 21 v1", "pointer-down 30 31 v31", "pointer-up 12 13 v0", "pointer-move 26 27 v1", "pointer-up 30 31 v31", "up 26 27",
          "down 40 41 v31", "up 42 43 v32",
          "down 10 11", "pointer-down 20 21 v1", "pointer-down 30 31 v2", "pointer-up 12 13 v0", "cancel 20 21 v1", "cancel 7 8 v-1", "cancel 7 8");
      check(events.equals(expected), "recorded " + events);
    }
    rec.command(fw, "clear");
    check(fw.command("pinch 200 200 100 200 20").equals("ok"), "pinch ok");
    Path pinchBundle = tmp.resolve("pinch.apkrec");
    rec.command(fw, "save 60 " + pinchBundle);
    rec.awaitSaves();
    try (ZipFile z = new ZipFile(pinchBundle.toFile())) {
      String input = readEntry(z, "input.jsonl");
      check(!input.contains("\"cmd\":[\"pinch\""), "pinch is not recorded twice as a command: " + input);
      check(input.contains("\"ev\":\"down\"") && input.contains("\"ev\":\"pointer-down\"") && input.contains("\"ev\":\"up\""), "pinch records touch events: " + input);
    }
    ArtRecorder.resetStaticFlags();
  }

  private static void testInspectionAndDiff(Path tmp) throws Exception {
    Vm vm = new Vm(List.of(), "dev.apksim.toolingtest");
    Framework fw = vm.framework;
    Inspection insp = new Inspection();

    String st = insp.command(fw, "");
    check(st.contains("\"rev\":") && st.contains("\"attributes\":\"off\""), st);
    String r1 = insp.command(fw, "rev");
    check(r1.startsWith("{\"rev\":"), r1);
    check(insp.command(fw, "attributes on").contains("\"attributes\":\"on\"") && fw.recordAttributes, "attributes on");
    check(insp.command(fw, "attributes off").contains("\"attributes\":\"off\"") && !fw.recordAttributes, "attributes off");
    check(insp.command(fw, "names on").contains("\"names\":\"unavailable\""), "names unavailable");
    check(insp.command(fw, "recompositions on").contains("\"recompositions\":\"unavailable\""), "recompositions unavailable");
    check(insp.command(fw, "stats reset").equals("{\"ok\":true}"), "stats reset");
    check(insp.command(fw, "node v99999").startsWith("error: no node"), "unknown node error");
    check(insp.command(fw, "at 5000 5000").contains("\"id\":null"), "miss point returns id:null");

    // Atomic file export must preserve a sibling .part file
    Path outFile = tmp.resolve("tree.json");
    Path part = tmp.resolve("tree.json.part");
    Files.writeString(part, "keep-me");
    String exp = insp.command(fw, "tree " + outFile);
    check(exp.contains("\"file\":") && Files.isRegularFile(outFile), exp);
    check(Files.readString(part).equals("keep-me"), ".part preserved");
    String treeJson = Files.readString(outFile);
    check(treeJson.contains("\"display\":") && treeJson.contains("\"windows\":"), treeJson);

    // Since unchanged
    long rev = insp.rev(fw);
    check(insp.command(fw, "tree since=" + rev).equals("{\"rev\":" + rev + ",\"unchanged\":true}"), "unchanged");

    // Image diff command
    fw.noActivity = true;
    Path a = tmp.resolve("a.png"), b = tmp.resolve("b.png"), map = tmp.resolve("diff.png");
    BufferedImage imgA = new BufferedImage(4, 4, BufferedImage.TYPE_INT_ARGB);
    BufferedImage imgB = new BufferedImage(4, 4, BufferedImage.TYPE_INT_ARGB);
    for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) {
      imgA.setRGB(x, y, 0xff112233);
      imgB.setRGB(x, y, 0xff112233);
    }
    ImageIO.write(imgA, "png", a.toFile());
    ImageIO.write(imgB, "png", b.toFile());
    String same = fw.command("diff " + a + " " + b);
    check(same.equals("size 4x4 pixels=0 total=16 maxDelta=0 changed=0"), same);
    imgB.setRGB(1, 2, 0xffff2233);
    ImageIO.write(imgB, "png", b.toFile());
    String diff = fw.command("diff " + a + " " + b + " " + map + " 0");
    check(diff.contains("pixels=1") && diff.contains("maxDelta=238") && Files.isRegularFile(map), diff);
  }

  private static String readEntry(ZipFile z, String name) throws IOException {
    var e = z.getEntry(name);
    if (e == null) throw new AssertionError("missing zip entry: " + name);
    try (InputStream in = z.getInputStream(e)) {
      return new String(in.readAllBytes(), StandardCharsets.UTF_8);
    }
  }

  /** Minimal protobuf wire parser for perfetto.protos.Trace to verify packet structure. */
  private static Map<String, Integer> parsePerfettoStats(byte[] data) {
    Map<String, Integer> s = new HashMap<>();
    for (String k : List.of("packets", "processDescriptors", "trackEvents", "samples", "pkgMatch")) s.put(k, 0);
    int pos = 0;
    while (pos < data.length) {
      long[] tag = varint(data, pos); pos = (int) tag[1];
      int field = (int) (tag[0] >>> 3), wt = (int) (tag[0] & 7);
      check(field == 1 && wt == 2, "top-level Trace.packet field=" + field + " wt=" + wt);
      long[] len = varint(data, pos); pos = (int) len[1];
      int end = pos + (int) len[0];
      s.merge("packets", 1, Integer::sum);
      int p = pos;
      while (p < end) {
        long[] pt = varint(data, p); p = (int) pt[1];
        int pf = (int) (pt[0] >>> 3), pwt = (int) (pt[0] & 7);
        if (pwt == 0) { p = (int) varint(data, p)[1]; }
        else if (pwt == 1) { p += 8; }
        else if (pwt == 2) {
          long[] pl = varint(data, p); p = (int) pl[1];
          int pend = p + (int) pl[0];
          if (pf == 60) {
            String raw = new String(data, p, pend - p, StandardCharsets.UTF_8);
            if (raw.contains("dev.apksim.toolingtest")) {
              s.merge("processDescriptors", 1, Integer::sum);
              s.merge("pkgMatch", 1, Integer::sum);
            }
          } else if (pf == 11) {
            s.merge("trackEvents", 1, Integer::sum);
          } else if (pf == 66) {
            s.merge("samples", 1, Integer::sum);
          }
          p = pend;
        } else if (pwt == 5) { p += 4; }
        else throw new AssertionError("bad wire type " + pwt);
      }
      pos = end;
    }
    return s;
  }

  private static long[] varint(byte[] b, int pos) {
    long v = 0; int shift = 0;
    while (true) {
      int x = b[pos++] & 0xff;
      v |= (long) (x & 0x7f) << shift;
      if ((x & 0x80) == 0) return new long[]{v, pos};
      shift += 7;
    }
  }

  private static void check(boolean ok, String msg) {
    if (!ok) throw new AssertionError(msg);
  }

  private static void deleteTree(Path root) throws IOException {
    if (!Files.exists(root)) return;
    try (var walk = Files.walk(root)) {
      walk.sorted(Comparator.reverseOrder()).forEach(p -> {
        try { Files.deleteIfExists(p); } catch (IOException ignored) {}
      });
    }
  }
}
