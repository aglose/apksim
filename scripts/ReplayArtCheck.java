package dev.apksim;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.HexFormat;
import java.util.List;
import java.util.Map;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

/** scripts/check-replay-art.sh: what Replay makes of a journal with ART's keys, and of the same one with the default runtime's. */
public final class ReplayArtCheck {
  private static final long WALL = 1_700_000_000_000L;
  private static final String CHECKPOINT = "\"checkpoint\":{\"uptime\":1000,\"wall\":" + WALL + "},\"window\":{\"to\":" + (WALL + 1000) + ",\"uptimeAtSave\":2000}";

  /** A line of each journal, or null for none there, and what both are read as: null for nothing. */
  private record Line(String art, String own, SimWindow.Event event) {}

  private static final List<Line> LINES = List.of(
      touch("down", SimWindow.DOWN, 100, 200, 0, false),
      touch("pointer-down", SimWindow.POINTER_DOWN, 300, 400, 1, true),
      touch("pointer-move", SimWindow.POINTER_MOVE, 110, 210, 0, true),
      touch("move", SimWindow.MOVE, 310, 410, 1, true),
      touch("pointer-up", SimWindow.POINTER_UP, 110, 210, 0, true),
      touch("up", SimWindow.UP, 320, 420, 2, true),
      touch("down", SimWindow.DOWN, 5, 6, 0, false),
      touch("cancel", SimWindow.CANCEL, 5, 6, 0, false),
      new Line("\"ev\":\"key\",\"code\":29,\"meta\":1", "\"ev\":\"key\",\"type\":" + SimWindow.KEY + ",\"x\":1,\"y\":0,\"v\":29", new SimWindow.Event(SimWindow.KEY, 1, 0, 29)),
      new Line("\"ev\":\"char\",\"v\":104", "\"ev\":\"char\",\"type\":" + SimWindow.CHAR + ",\"x\":0,\"y\":0,\"v\":104", new SimWindow.Event(SimWindow.CHAR, 0, 0, 104)),
      new Line("\"ev\":\"char\",\"ch\":\"i\"", null, new SimWindow.Event(SimWindow.CHAR, 0, 0, 'i')),
      new Line("\"ev\":\"char\",\"redacted\":true", "\"ev\":\"char\",\"type\":" + SimWindow.CHAR + ",\"redacted\":true", new SimWindow.Event(SimWindow.CHAR, 0, 0, 'x')),
      new Line("\"ev\":\"of-a-later-version\",\"x\":1,\"y\":2", null, null),
      touch("pointer-down", SimWindow.POINTER_DOWN, 1, 2, 32, true, null),  // no such finger
      touch("close", SimWindow.CLOSE, 0, 0, 0, false, null));

  private static Line touch(String ev, int type, int x, int y, int v, boolean says) {
    return touch(ev, type, x, y, v, says, new SimWindow.Event(type, x, y, v));
  }

  /** {@code says}: ART's line has the `v`, which it leaves out as 0 of some events. */
  private static Line touch(String ev, int type, int x, int y, int v, boolean says, SimWindow.Event event) {
    String at = ",\"x\":" + x + ",\"y\":" + y, name = "\"ev\":\"" + ev + "\"";
    return new Line(name + at + (says ? ",\"v\":" + v : ""), name + ",\"type\":" + type + at + ",\"v\":" + v, event);
  }

  public static void main(String[] args) throws Exception {
    // Old ART bundles give dpi alone. An explicit density still takes precedence.
    checkDevice(Map.of("width", 1050, "height", 2100, "dpi", 420), "400x800@2.625");
    checkDevice(Map.of("width", 2100, "height", 1050, "dpi", 420, "rotation", 1), "400x800@2.625");
    checkDevice(Map.of("width", 1050, "height", 2100, "density", 0, "dpi", 420), "400x800@2.625");
    checkDevice(Map.of("width", 800, "height", 1600, "density", 2, "dpi", 420), "400x800@2");
    checkDevice(Map.of("width", 800, "height", 1600), "400x800@2");
    Path root = Path.of(args[0]), apk = root.resolve("app.apk");
    try (var z = new ZipOutputStream(Files.newOutputStream(apk))) {
      z.putNextEntry(new ZipEntry("AndroidManifest.xml"));
      Files.copy(Path.of(args[1]), z);
    }
    for (boolean art : new boolean[] {true, false}) {
      // The cutoff is between two lines: by wall time, which both have to be dated for.
      check(root, apk, art, 1000, LINES.size());
      check(root, apk, art, 45, 4);
    }
    System.out.println("PASS: a recording of ART's is replayed as the events it has, at their times");
  }

  private static void checkDevice(Map<String, Object> device, String want) {
    List<String> got = ReplayPlan.deviceOptions(device);
    if (!got.equals(List.of("--device", want))) throw new AssertionError(device + " gave " + got);
  }

  private static void check(Path root, Path apk, boolean art, long until, int lines) throws Exception {
    StringBuilder journal = new StringBuilder();
    List<String> want = new ArrayList<>(), got = new ArrayList<>();
    for (int i = 0; i < LINES.size(); i++) {
      Line line = LINES.get(i);
      String says = art ? line.art : line.own;
      if (says == null) continue;
      long t = 1010 + 10 * i, wall = WALL + 10 + 10 * i;
      journal.append("{\"t\":").append(t).append(art ? ",\"wall\":" : ",\"w\":").append(wall).append(',').append(says).append("}\n");
      if (line.event != null && i < lines) want.add(t + " " + wall + " " + line.event);
    }
    Path bundle = root.resolve("recording.apkrec"), dir = Files.createTempDirectory(root, "replay");
    String hash = HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(Files.readAllBytes(apk)));
    java.io.ByteArrayOutputStream stateBytes = new java.io.ByteArrayOutputStream();
    try (var dos = new java.io.DataOutputStream(stateBytes)) {
      dos.writeInt(2);
      for (String act : new String[] {"fixture.audit.MainActivity", "fixture.audit.DetailActivity"}) {
        dos.writeUTF(act);
        dos.writeInt(-1);
        dos.writeInt(-1);
      }
    }
    try (var z = new ZipOutputStream(Files.newOutputStream(bundle))) {
      entry(z, "manifest.json", "{\"format\":\"apksim-flight-recording/1\",\"package\":\"fixture.audit\",\"apkSha256\":\"" + hash + "\"," + CHECKPOINT + "}");
      entry(z, "input.jsonl", journal.toString());
      z.putNextEntry(new ZipEntry("checkpoint/state.bin"));
      z.write(stateBytes.toByteArray());
    }
    ReplayPlan.hosted(bundle, apk, dir, until, "live", command -> true);
    var load = Replay.class.getDeclaredConstructor(Path.class);
    load.setAccessible(true);
    Replay replay = load.newInstance(dir);
    var stateField = Replay.class.getDeclaredField("state");
    stateField.setAccessible(true);
    byte[] state = (byte[]) stateField.get(replay);
    var bytesMethod = Replay.class.getDeclaredMethod("bytes", java.io.DataInputStream.class);
    bytesMethod.setAccessible(true);
    try (var in = new java.io.DataInputStream(new java.io.ByteArrayInputStream(state))) {
      int n = in.readInt();
      if (n != 2) throw new AssertionError("state.bin count: " + n);
      for (int i = 0; i < n; i++) {
        String name = in.readUTF();
        if (bytesMethod.invoke(null, in) != null || bytesMethod.invoke(null, in) != null) {
          throw new AssertionError("expected null intent/state for ART checkpoint " + name);
        }
      }
    }
    var items = Replay.class.getDeclaredField("items");
    items.setAccessible(true);
    for (Object o : (List<?>) items.get(replay)) {
      Replay.Item item = (Replay.Item) o;
      got.add(item.t() + " " + item.w() + " " + item.event());
    }
    if (!got.equals(want)) {
      System.err.println("FAIL: " + (art ? "ART's" : "the default runtime's") + " journal up to +" + until + " ms\nread   " + got + "\nwanted " + want);
      System.exit(1);
    }
  }

  private static void entry(ZipOutputStream z, String name, String text) throws Exception {
    z.putNextEntry(new ZipEntry(name));
    z.write(text.getBytes(StandardCharsets.UTF_8));
  }
}
