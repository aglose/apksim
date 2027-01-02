package dev.apksim.art;

import dev.apksim.ArtInspector.Json;
import java.awt.image.BufferedImage;
import java.io.*;
import java.net.HttpURLConnection;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.security.MessageDigest;
import java.time.Instant;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;
import java.util.zip.ZipOutputStream;

/**
 * Flight recorder for the ART engine (`--rec`, `--rec-window`, `--rec-checkpoint`, `--rec-crash-dir`,
 * `--rec-crash-id`, and `rec` control command).
 *
 * <p>Strictly passive: when a channel is off, hooks return after a single volatile read. When on, events are
 * kept in bounded time-window rings and never mutate guest state or trigger extra app work.
 */
final class ArtRecorder {
  static volatile boolean inputOn;
  static volatile boolean logcatOn;
  static volatile boolean netOn;
  static volatile boolean dbOn;
  static volatile boolean dbValuesOn;
  static volatile boolean screenOn;

  private static final int MAX_RING_ITEMS = 50_000;
  private static final int MAX_SCREEN_FRAMES = 600;
  private static final int SCREEN_FPS = 5;
  private static final long SCREEN_INTERVAL_MS = 1000L / SCREEN_FPS;
  private static final DateTimeFormatter TS_FMT = DateTimeFormatter.ofPattern("yyyyMMdd-HHmmss").withZone(ZoneOffset.UTC);

  static final class Config {
    final Set<String> channels = new LinkedHashSet<>();
    int windowSec = 60;
    int checkpointSec;
    Path crashDir;
    String crashId;

    boolean active() { return !channels.isEmpty(); }
  }

  private record InputEntry(long wallMs, long uptimeMs, String jsonLine) {}
  private record LogEntry(long wallMs, String line) {}
  private record DbEntry(long wallMs, String jsonLine) {}
  private record NetEntry(long wallMs, String jsonEntry) {}
  private record ScreenFrame(long wallMs, long uptimeMs, BufferedImage image) {}

  private record Checkpoint(
      int id,
      long wallMs,
      long uptimeMs,
      String reason,
      List<String> activities,
      String qualifiers,
      int width,
      int height,
      int dpi,
      int rotation,
      String appearance,
      String locale,
      float fontScale,
      String timezone,
      byte[] stackJson,
      byte[] stateBin,
      byte[] dataZip,
      byte[] artStateBin) {}

  private final Vm vm;
  private final Path apk;
  private volatile String apkSha256;
  private final Path crashDir;
  private final String crashId;
  private volatile int windowSec;
  private volatile int checkpointSec;
  private final AtomicInteger nextCheckpointId = new AtomicInteger();
  private final AtomicInteger saveSeq = new AtomicInteger();
  private final java.util.concurrent.atomic.AtomicBoolean crashSaved = new java.util.concurrent.atomic.AtomicBoolean();

  private final ArrayDeque<InputEntry> inputs = new ArrayDeque<>();
  private final ArrayDeque<LogEntry> logs = new ArrayDeque<>();
  private final ArrayDeque<DbEntry> dbs = new ArrayDeque<>();
  private final ArrayDeque<NetEntry> nets = new ArrayDeque<>();
  private final ArrayDeque<ScreenFrame> screens = new ArrayDeque<>();
  private final List<Checkpoint> checkpoints = new ArrayList<>();
  private final Set<HttpURLConnection> seenHttp = Collections.newSetFromMap(new WeakHashMap<>());

  private volatile long clearedAtMs;
  private volatile long lastInputWallMs;
  private volatile long lastScreenWallMs;
  private volatile long lastFrameWallMs;
  private volatile int lastCheckedFrame = -1;
  private volatile boolean hadInputSinceCheckpoint;
  private volatile String lastSaveNote;
  private final Set<Thread> activeSaves = ConcurrentHashMap.newKeySet();

  ArtRecorder(Vm vm, Path apk, Config cfg) {
    this.vm = vm;
    this.apk = apk;
    this.windowSec = cfg.windowSec;
    this.checkpointSec = cfg.checkpointSec;
    this.crashDir = cfg.crashDir;
    this.crashId = cfg.crashId;
    applyChannels(cfg.channels, true);
  }

  private String apkSha256() {
    String h = apkSha256;
    if (h == null) {
      h = sha256Hex(apk);
      apkSha256 = h;
    }
    return h;
  }

  static void resetStaticFlags() {
    inputOn = logcatOn = netOn = dbOn = dbValuesOn = screenOn = false;
  }

  static boolean parseChannels(String spec, Set<String> out) {
    if (spec == null || spec.isBlank()) return false;
    if (spec.equals("off")) { out.clear(); return true; }
    for (String raw : spec.split("[,\\s]+")) {
      String c = raw.trim();
      if (c.isEmpty()) continue;
      switch (c) {
        case "all" -> out.addAll(List.of("input", "logcat", "net", "db", "screen"));
        case "input", "logcat", "net", "db", "db+values", "screen" -> out.add(c);
        default -> { return false; }
      }
    }
    return !out.isEmpty();
  }

  private void applyChannels(Collection<String> chs, boolean on) {
    for (String c : chs) {
      switch (c) {
        case "all" -> {
          inputOn = on; logcatOn = on; netOn = on; dbOn = on; screenOn = on;
          if (!on) dbValuesOn = false;
        }
        case "input" -> inputOn = on;
        case "logcat" -> logcatOn = on;
        case "net" -> netOn = on;
        case "db" -> { dbOn = on; if (!on) dbValuesOn = false; }
        case "db+values" -> { dbOn = on; dbValuesOn = on; }
        case "screen" -> screenOn = on;
      }
    }
  }

  boolean anyChannelOn() {
    return inputOn || logcatOn || netOn || dbOn || screenOn;
  }

  // ---- passive recording hooks ----

  void recordLog(String level, String tag, String msg, String stackTrace) {
    if (!logcatOn) return;
    long now = System.currentTimeMillis();
    String line = level + "/" + tag + ": " + msg;
    synchronized (logs) {
      logs.addLast(new LogEntry(now, line));
      if (stackTrace != null && !stackTrace.isEmpty()) {
        for (String sl : stackTrace.split("\n")) {
          if (!sl.isEmpty()) logs.addLast(new LogEntry(now, level + "/" + tag + ": " + sl));
        }
      }
      trimLogs(now);
    }
  }

  void recordTouch(int action, float x, float y) { recordTouch(action, 0, x, y); }

  /** Not one of MotionEvent's: where a finger is that goes out with the next event of the others. */
  static final int POINTER_MOVE = 255;

  /**
   * One finger of a touch: the one that goes down, moves or lifts, else the first. {@code v} is its pointer id, and for
   * the last finger's "up" the id + 1, or 0 when the command named none (docs/flight-recorder.md).
   */
  void recordTouch(int action, int v, float x, float y) {
    if (!inputOn) return;
    int masked = action & 255;
    String ev = switch (masked) {
      case 0 -> "down";
      case 1 -> "up";
      case 2 -> "move";
      case 3 -> "cancel";
      case 5 -> "pointer-down";
      case 6 -> "pointer-up";
      case POINTER_MOVE -> "pointer-move";
      default -> null;
    };
    if (ev == null) return;
    long wall = System.currentTimeMillis();
    long up = vm.framework.now();
    Json j = new Json(96);
    j.obj().kv("t", up).kv("wall", wall).kv("ev", ev).kv("x", Math.round(x)).kv("y", Math.round(y));
    if (v != 0 || masked >= 5) j.kv("v", v);
    j.endObj();
    addInput(wall, up, j.toString());
  }

  void recordKey(int code, int meta, boolean password) {
    if (!inputOn) return;
    long wall = System.currentTimeMillis();
    long up = vm.framework.now();
    Json j = new Json(96);
    j.obj().kv("t", up).kv("wall", wall).kv("ev", "key");
    if (password) {
      j.kv("redacted", true);
    } else {
      j.kv("code", code);
      if (meta != 0) j.kv("meta", meta);
    }
    j.endObj();
    addInput(wall, up, j.toString());
  }

  void recordType(String text, boolean password, boolean pasted) {
    if (!inputOn || text == null) return;
    long wall = System.currentTimeMillis();
    long up = vm.framework.now();
    for (int i = 0; i < text.length(); i++) {
      Json j = new Json(96);
      j.obj().kv("t", up).kv("wall", wall).kv("ev", "char");
      if (pasted) j.kv("pasted", true);
      if (password || pasted) j.kv("redacted", true);
      else j.kv("v", (int) text.charAt(i));
      j.endObj();
      addInput(wall, up, j.toString());
    }
  }

  void recordCommand(String verb, String arg) {
    if (!inputOn) return;
    // Never record clipboard secrets; redact notification reply payloads; skip passive inspection/rec commands.
    if (verb.equals("clipboard") || verb.equals("rec") || verb.equals("ui") || verb.equals("nodes")
        || verb.equals("viewtree") || verb.equals("ping") || verb.equals("stats") || verb.equals("frames")
        || verb.equals("fps") || verb.equals("activity") || verb.equals("stack") || verb.equals("settle")
        || verb.equals("shot") || verb.equals("trace") || verb.equals("quit")) {
      return;
    }
    List<String> parts = new ArrayList<>();
    parts.add(verb);
    if (arg != null && !arg.isBlank()) {
      if (verb.equals("notifications") && arg.startsWith("reply ")) {
        String[] tok = arg.split("\\s+", 3);
        parts.add(tok[0]);
        if (tok.length > 1) parts.add(tok[1]);
        if (tok.length > 2) parts.add("<" + tok[2].length() + " characters>");
      } else {
        for (String p : arg.trim().split("\\s+")) parts.add(p);
      }
    }
    long wall = System.currentTimeMillis();
    long up = vm.framework.now();
    Json j = new Json(128);
    j.obj().kv("t", up).kv("wall", wall).key("cmd").arr();
    for (String p : parts) j.str(p);
    j.endArr().endObj();
    addInput(wall, up, j.toString());
  }

  private void addInput(long wall, long up, String line) {
    lastInputWallMs = wall;
    hadInputSinceCheckpoint = true;
    synchronized (inputs) {
      inputs.addLast(new InputEntry(wall, up, line));
      trimInputs(wall);
    }
  }

  void recordDb(String dbPath, String op, String sql, Object[] args) {
    if (!dbOn) return;
    long now = System.currentTimeMillis();
    String dbName = dbPath == null ? ":memory:" : dbPath.substring(dbPath.lastIndexOf('/') + 1);
    Json j = new Json(256);
    j.obj().kv("t", now).kv("db", dbName).kv("op", op).kv("sql", sql == null ? "" : sql);
    int argc = args == null ? 0 : args.length;
    j.kv("argsCount", argc);
    if (dbValuesOn && argc > 0) {
      j.key("args").arr();
      for (Object a : args) {
        if (a == null) j.str(null);
        else if (a instanceof Number n) j.num(n.longValue());
        else if (a instanceof byte[] b) j.str("<blob:" + b.length + ">");
        else j.str(String.valueOf(a));
      }
      j.endArr();
    }
    j.endObj();
    synchronized (dbs) {
      dbs.addLast(new DbEntry(now, j.toString()));
      trimDbs(now);
    }
  }

  /** Passively records an already-observed HTTP exchange (HttpURLConnection, OkHttp, or raw Socket). */
  void recordHarEntry(dev.apksim.net.HarFile.Entry entry) {
    if (!netOn || entry == null) return;
    try {
      long now = entry.wallMs > 0 ? entry.wallMs : System.currentTimeMillis();
      Json j = new Json(512);
      j.obj().kv("startedDateTime", entry.started != null ? entry.started : Instant.ofEpochMilli(now).toString())
          .kv("time", Math.max(0, entry.timeMs));
      j.key("request").obj().kv("method", entry.method == null ? "GET" : entry.method)
          .kv("url", entry.url == null ? "" : entry.url)
          .kv("httpVersion", "HTTP/1.1").key("headers").arr();
      writeHarHeaders(j, entry.reqHeaders);
      j.endArr().kv("headersSize", -1).kv("bodySize", entry.reqBody == null ? 0 : entry.reqBody.length).endObj();
      j.key("response").obj().kv("status", entry.status).kv("statusText", entry.statusText == null ? "" : entry.statusText)
          .kv("httpVersion", "HTTP/1.1").key("headers").arr();
      writeHarHeaders(j, entry.respHeaders);
      String mime = "";
      if (entry.respHeaders != null) {
        for (dev.apksim.net.HarFile.Header h : entry.respHeaders) {
          if (h.name().equalsIgnoreCase("Content-Type")) { mime = h.value(); break; }
        }
      }
      int respSize = entry.respBody == null ? 0 : entry.respBody.length;
      j.endArr().key("content").obj().kv("size", respSize).kv("mimeType", mime).endObj()
          .kv("redirectURL", "").kv("headersSize", -1).kv("bodySize", respSize).endObj();
      j.key("cache").obj().endObj().key("timings").obj().kv("send", 0).kv("wait", Math.max(0, entry.timeMs)).kv("receive", 0).endObj().endObj();
      synchronized (nets) {
        nets.addLast(new NetEntry(now, j.toString()));
        trimNets(now);
      }
    } catch (Throwable ignored) {
      // Strictly passive: never break guest network calls.
    }
  }

  private static void writeHarHeaders(Json j, List<dev.apksim.net.HarFile.Header> headers) {
    if (headers == null) return;
    for (dev.apksim.net.HarFile.Header h : headers) {
      if (h == null || h.name() == null) continue;
      boolean redact = h.name().equalsIgnoreCase("authorization") || h.name().equalsIgnoreCase("cookie")
          || h.name().equalsIgnoreCase("set-cookie") || h.name().equalsIgnoreCase("proxy-authorization");
      j.obj().kv("name", h.name()).kv("value", redact ? "REDACTED" : (h.value() == null ? "" : h.value())).endObj();
    }
  }

  void recordHttp(HttpURLConnection http) {
    if (!netOn || http == null) return;
    synchronized (seenHttp) {
      if (!seenHttp.add(http)) return;
    }
    try {
      long now = System.currentTimeMillis();
      String method = http.getRequestMethod();
      String url = http.getURL() == null ? "" : http.getURL().toString();
      // Read only already-present response metadata; never trigger a network round-trip.
      Map<String, List<String>> respHdrs = http.getHeaderFields();
      int status = 0;
      String statusText = "";
      List<String> statusLine = respHdrs == null ? null : respHdrs.get(null);
      if (statusLine != null && !statusLine.isEmpty() && statusLine.get(0) != null) {
        String[] parts = statusLine.get(0).split(" ", 3);
        if (parts.length >= 2) {
          try { status = Integer.parseInt(parts[1]); } catch (NumberFormatException ignored) {}
          if (parts.length > 2) statusText = parts[2];
        }
      }
      Json j = new Json(512);
      j.obj().kv("startedDateTime", Instant.ofEpochMilli(now).toString()).kv("time", 0);
      j.key("request").obj().kv("method", method == null ? "GET" : method).kv("url", url)
          .kv("httpVersion", "HTTP/1.1").key("headers").arr();
      j.endArr().kv("headersSize", -1).kv("bodySize", -1).endObj();
      j.key("response").obj().kv("status", status).kv("statusText", statusText)
          .kv("httpVersion", "HTTP/1.1").key("headers").arr();
      if (respHdrs != null) writeHeaders(j, respHdrs);
      j.endArr().key("content").obj().kv("size", Math.max(0, http.getContentLengthLong()))
          .kv("mimeType", http.getContentType() == null ? "" : http.getContentType()).endObj()
          .kv("redirectURL", "").kv("headersSize", -1).kv("bodySize", -1).endObj();
      j.key("cache").obj().endObj().key("timings").obj().kv("send", 0).kv("wait", 0).kv("receive", 0).endObj().endObj();
      synchronized (nets) {
        nets.addLast(new NetEntry(now, j.toString()));
        trimNets(now);
      }
    } catch (Throwable ignored) {
      // Strictly passive: never break guest network calls.
    }
  }

  private static void writeHeaders(Json j, Map<String, List<String>> headers) {
    for (Map.Entry<String, List<String>> e : headers.entrySet()) {
      String name = e.getKey();
      if (name == null || e.getValue() == null) continue;
      boolean redact = name.equalsIgnoreCase("authorization") || name.equalsIgnoreCase("cookie")
          || name.equalsIgnoreCase("set-cookie") || name.equalsIgnoreCase("proxy-authorization");
      for (String v : e.getValue()) {
        j.obj().kv("name", name).kv("value", redact ? "REDACTED" : (v == null ? "" : v)).endObj();
      }
    }
  }

  void onFrame(Framework app) {
    long now = System.currentTimeMillis();
    lastFrameWallMs = now;
    if (!screenOn) return;
    if (now - lastScreenWallMs < SCREEN_INTERVAL_MS) return;
    lastScreenWallMs = now;
    try {
      BufferedImage img = app.render();
      // Copy into a compact scaled image so Scratch can reuse its full-size buffer immediately.
      int sw = img.getWidth(), sh = img.getHeight();
      double scale = Math.min(1.0, 960.0 / Math.max(1, Math.max(sw, sh)));
      int dw = Math.max(1, (int) Math.round(sw * scale));
      int dh = Math.max(1, (int) Math.round(sh * scale));
      BufferedImage copy = new BufferedImage(dw, dh, BufferedImage.TYPE_INT_RGB);
      var g = copy.createGraphics();
      try { g.drawImage(img, 0, 0, dw, dh, null); }
      finally { g.dispose(); Scratch.done(img); }
      synchronized (screens) {
        screens.addLast(new ScreenFrame(now, app.now(), copy));
        trimScreens(now);
      }
    } catch (Throwable ignored) {}
  }

  /** Called from Main's idle loop and before inputs to take periodic at-rest checkpoints when configured. */
  void maybeCheckpoint(Framework app, boolean beforeInput) {
    int interval = checkpointSec;
    if (interval <= 0 || app.stack.isEmpty() || app.finished()) return;
    long now = System.currentTimeMillis();
    int f = app.frames();
    if (f != lastCheckedFrame) {
      lastCheckedFrame = f;
      lastFrameWallMs = now;
    }
    Checkpoint last;
    synchronized (checkpoints) {
      last = checkpoints.isEmpty() ? null : checkpoints.get(checkpoints.size() - 1);
    }
    if (last == null) {
      if (!beforeInput && f > 0 && now - lastFrameWallMs >= 400) {
        try { takeCheckpoint(app, "first", false); } catch (IOException ignored) {}
      }
      return;
    }
    long elapsed = now - last.wallMs;
    if (elapsed < interval * 1000L) return;
    if (beforeInput) {
      if (hadInputSinceCheckpoint) {
        try { takeCheckpoint(app, "before input", false); } catch (IOException ignored) {}
      }
      return;
    }
    if (hadInputSinceCheckpoint && now - lastFrameWallMs >= 400 && now - lastInputWallMs >= 400) {
      try { takeCheckpoint(app, "periodic", false); } catch (IOException ignored) {}
    }
  }

  // ---- checkpoints ----

  private Checkpoint takeCheckpoint(Framework app, String reason, boolean strict) throws IOException {
    int id = nextCheckpointId.incrementAndGet();
    long wall = System.currentTimeMillis();
    long up = app.now();
    byte[] artStateBin = null;
    if (strict) {
      artStateBin = ArtCheckpoint.capture(vm, app, apkSha256(), id, wall, up);
    } else {
      try {
        artStateBin = ArtCheckpoint.capture(vm, app, apkSha256(), id, wall, up);
      } catch (IOException ignored) {
        // Passive periodic/crash checkpoints fall back to stack names + storage when capture preconditions do not hold.
      }
    }

    List<String> activities = new ArrayList<>();
    for (Screen s : app.stack) if (!s.finishing) activities.add(s.name());
    Collections.reverse(activities);
    String qualifiers = Configs.of(vm).description();

    // checkpoint/stack.json
    Json sj = new Json(256);
    sj.obj().kv("id", id).kv("uptime", up).kv("wall", wall).kv("reason", reason).key("activities").arr();
    for (String a : activities) sj.str(a);
    sj.endArr().endObj();
    byte[] stackJson = sj.toString().getBytes(StandardCharsets.UTF_8);

    // checkpoint/state.bin: default-engine compatible header (activity count, UTF class name, -1 intent, -1 state)
    ByteArrayOutputStream sb = new ByteArrayOutputStream(128);
    try (DataOutputStream dos = new DataOutputStream(sb)) {
      dos.writeInt(activities.size());
      for (String a : activities) {
        dos.writeUTF(a);
        dos.writeInt(-1);
        dos.writeInt(-1);
      }
    } catch (IOException ignored) {}
    byte[] stateBin = sb.toByteArray();

    // checkpoint/data.zip: package + slot/... excluding -shm and -journal
    if (artStateBin == null) {
      try { app.context.savePreferences(); } catch (IOException ignored) {}
    }
    ByteArrayOutputStream dz = new ByteArrayOutputStream(4096);
    try (ZipOutputStream zos = new ZipOutputStream(dz)) {
      vm.storage.writeCheckpointZip(zos, app.context.pkg, app.database);
    } catch (IOException ignored) {}
    byte[] dataZip = dz.toByteArray();

    String appearance = app.context.nightMode == 2 ? "dark" : "light";
    String locale = Configs.of(vm).locale().toLanguageTag();
    String tz = TimeZone.getDefault().getID();
    Checkpoint cp = new Checkpoint(id, wall, up, reason, List.copyOf(activities), qualifiers,
        app.width, app.height, app.dpi, app.rotation, appearance, locale, app.fontScale, tz,
        stackJson, stateBin, dataZip, artStateBin);
    synchronized (checkpoints) {
      checkpoints.add(cp);
      while (checkpoints.size() > 8) checkpoints.remove(0);
    }
    hadInputSinceCheckpoint = false;
    System.err.println("[apksim] rec: checkpoint #" + id + " (" + reason + ", " + activities.size()
        + " activities, data " + ((dataZip.length + 1023) / 1024) + " KB)");
    return cp;
  }

  // ---- control command ----

  String command(Framework app, String rawArg) {
    String trimmed = rawArg == null ? "" : rawArg.strip();
    if (trimmed.isEmpty() || trimmed.equals("status")) return status(app);
    int sp = trimmed.indexOf(' ');
    String verb = sp < 0 ? trimmed : trimmed.substring(0, sp);
    String rest = sp < 0 ? "" : trimmed.substring(sp + 1).strip();
    if (verb.equals("save")) return saveCommand(app, rest);
    String[] a = trimmed.split("\\s+");
    return switch (a[0]) {
      case "on", "off" -> {
        boolean on = a[0].equals("on");
        List<String> list = new ArrayList<>();
        if (a.length == 1) list.add("all");
        else {
          for (int i = 1; i < a.length; i++) {
            Set<String> parsed = new LinkedHashSet<>();
            if (!parseChannels(a[i], parsed)) yield "error: unknown channel: " + a[i];
            list.addAll(parsed);
          }
        }
        applyChannels(list, on);
        if (a.length == 2) yield a[1] + ": " + (on ? "on" : "off");
        yield status(app);
      }
      case "window" -> {
        if (a.length != 2) yield "error: usage: rec window SECONDS";
        try {
          int s = Integer.parseInt(a[1]);
          if (s < 1 || s > 3600) yield "error: rec window takes 1-3600";
          windowSec = s;
          yield "window: " + s + "s";
        } catch (NumberFormatException e) { yield "error: usage: rec window SECONDS"; }
      }
      case "checkpoint" -> checkpointCommand(app, a);
      case "clear" -> {
        long now = System.currentTimeMillis();
        clearedAtMs = now;
        synchronized (inputs) { inputs.clear(); }
        synchronized (logs) { logs.clear(); }
        synchronized (dbs) { dbs.clear(); }
        synchronized (nets) { nets.clear(); }
        synchronized (screens) { screens.clear(); }
        yield "cleared";
      }
      default -> "error: usage: rec [status | on|off [CHANNEL...] | window S | checkpoint [now|every S|off|verify] | save [SECONDS] [FILE] | clear]";
    };
  }

  private String checkpointCommand(Framework app, String[] a) {
    if (a.length < 2) return "error: usage: rec checkpoint now|every S|off|verify";
    return switch (a[1]) {
      case "now" -> {
        try {
          Checkpoint cp = takeCheckpoint(app, "manual", true);
          yield "checkpoint #" + cp.id + " (" + cp.activities.size() + " activities, data "
              + ((cp.artStateBin.length + 1023) / 1024) + " KB)";
        } catch (IOException e) {
          yield "error: " + e.getMessage();
        }
      }
      case "every" -> {
        if (a.length != 3) yield "error: usage: rec checkpoint every SECONDS";
        try {
          int s = Integer.parseInt(a[2]);
          if (s < 1 || s > 3600) yield "error: rec checkpoint every takes 1-3600";
          checkpointSec = s;
          yield "checkpoint: every " + s + "s";
        } catch (NumberFormatException e) { yield "error: usage: rec checkpoint every SECONDS"; }
      }
      case "off" -> { checkpointSec = 0; yield "checkpoint: off"; }
      case "verify" -> {
        Checkpoint cp;
        synchronized (checkpoints) {
          cp = checkpoints.isEmpty() ? null : checkpoints.get(checkpoints.size() - 1);
        }
        if (cp == null) yield "error: no checkpoint yet";
        int files = 0;
        try (ZipInputStream zis = new ZipInputStream(new ByteArrayInputStream(cp.dataZip))) {
          while (zis.getNextEntry() != null) files++;
        } catch (IOException e) {
          yield "error: corrupt checkpoint: " + e.getMessage();
        }
        String stateSummary = String.join(", ", cp.activities);
        if (cp.artStateBin != null) {
          try {
            stateSummary = ArtCheckpoint.verify(vm, cp.artStateBin);
          } catch (IOException e) {
            yield "error: corrupt checkpoint: " + e.getMessage();
          }
        }
        yield "checkpoint #" + cp.id + " ok: " + stateSummary + " data " + files + " files";
      }
      default -> "error: usage: rec checkpoint now|every S|off|verify";
    };
  }

  private String status(Framework app) {
    List<String> on = new ArrayList<>();
    if (inputOn) on.add("input");
    if (logcatOn) on.add("logcat");
    if (netOn) on.add("net");
    if (dbOn) on.add(dbValuesOn ? "db+values" : "db");
    if (screenOn) on.add("screen");
    StringBuilder sb = new StringBuilder("rec: ");
    sb.append(on.isEmpty() ? "off" : String.join(" ", on));
    sb.append(" (window ").append(windowSec).append("s");
    long now = System.currentTimeMillis();
    synchronized (checkpoints) {
      if (!checkpoints.isEmpty()) {
        sb.append(", checkpoints:");
        for (Checkpoint cp : checkpoints) {
          long ago = Math.max(0, (now - cp.wallMs) / 1000L);
          sb.append(" #").append(cp.id).append(' ').append(ago).append("s ago (").append(cp.reason).append(')');
        }
      }
      if (checkpointSec > 0 && !checkpoints.isEmpty()) {
        Checkpoint last = checkpoints.get(checkpoints.size() - 1);
        if (now - last.wallMs >= checkpointSec * 1000L && now - lastFrameWallMs < 400) {
          sb.append(", one is due, waiting: the screen is drawing");
        }
      }
    }
    if (lastSaveNote != null) sb.append(", last save: ").append(lastSaveNote);
    sb.append(')');
    return sb.toString();
  }

  private String saveCommand(Framework app, String rest) {
    int sec = windowSec;
    String fileArg = null;
    if (!rest.isEmpty()) {
      int sp = rest.indexOf(' ');
      String first = sp < 0 ? rest : rest.substring(0, sp);
      if (first.matches("[0-9]+")) {
        sec = Math.min(3600, Integer.parseInt(first));
        if (sp >= 0) {
          String tail = rest.substring(sp + 1).strip();
          if (!tail.isEmpty()) fileArg = tail;
        }
      } else {
        fileArg = rest;
      }
    }
    Path dest;
    try {
      if (fileArg != null) {
        dest = Standby.path(fileArg);
      } else {
        Path dir = defaultSaveDir();
        Files.createDirectories(dir);
        Path realDir = dir.toRealPath();
        String stem = app.context.pkg + "-" + TS_FMT.format(Instant.now());
        int seq = saveSeq.incrementAndGet();
        dest = realDir.resolve(stem + "-" + seq + ".apkrec");
      }
      Path parent = dest.getParent();
      if (parent != null) Files.createDirectories(parent);
    } catch (IOException e) {
      return "error: cannot prepare save path: " + e.getMessage();
    }

    BundleData bundle = snapshotBundle(app, sec, null);
    if (sec == 0 && bundle.checkpoint == null) {
      return "error: no checkpoint yet";
    }
    String cpDesc = bundle.checkpoint == null ? "no checkpoint" : "from checkpoint #" + bundle.checkpoint.id;
    lastSaveNote = "writing " + dest;
    long t0 = System.nanoTime();
    Thread writer = new Thread(() -> {
      try {
        long size = writeBundle(dest, bundle);
        long ms = Math.max(1, (System.nanoTime() - t0) / 1_000_000L);
        lastSaveNote = dest + " (" + ((size + 1023) / 1024) + " KB in " + ms + " ms)";
      } catch (IOException e) {
        lastSaveNote = "failed: " + e.getMessage();
      } finally {
        activeSaves.remove(Thread.currentThread());
      }
    }, "apksim-art-rec-save");
    writer.setDaemon(false);
    activeSaves.add(writer);
    writer.start();
    return "saving " + dest + " (" + sec + " s, " + cpDesc + ")";
  }

  /** Wait for any in-flight async `rec save` threads before JVM exit (e.g. `rec save` followed immediately by `quit`). */
  void awaitSaves() {
    for (Thread t : List.copyOf(activeSaves)) {
      try { t.join(30_000); }
      catch (InterruptedException e) { Thread.currentThread().interrupt(); return; }
    }
  }

  /** Synchronously writes a crash bundle when an uncaught guest exception terminates the app. */
  void saveCrash(Framework app, String crashText) {
    if (!anyChannelOn() || !crashSaved.compareAndSet(false, true)) return;
    try {
      Path dir = crashDir != null ? crashDir : defaultSaveDir();
      Files.createDirectories(dir);
      String name = (crashId != null && !crashId.isBlank()
          ? crashId : app.context.pkg + "-" + TS_FMT.format(Instant.now()) + "-crash") + ".apkrec";
      if (crashId != null && crashId.endsWith(".apkrec")) name = crashId;
      Path dest = dir.resolve(name).toAbsolutePath();
      // Ensure a checkpoint exists if none was taken yet so the crash bundle is replayable.
      boolean needCp;
      synchronized (checkpoints) { needCp = checkpoints.isEmpty() && !app.stack.isEmpty(); }
      if (needCp) takeCheckpoint(app, "crash", false);
      BundleData bundle = snapshotBundle(app, windowSec, crashText);
      long size = writeBundle(dest, bundle);
      System.err.println("[apksim] rec: crash bundle saved to " + dest + " (" + ((size + 1023) / 1024) + " KB)");
    } catch (Throwable e) {
      System.err.println("[apksim] rec: failed to save crash bundle: " + e.getMessage());
    }
  }

  private static Path defaultSaveDir() {
    String state = System.getProperty("apksim.state");
    if (state != null && !state.isBlank()) return Path.of(state, "screenshots").toAbsolutePath();
    return Path.of(System.getProperty("java.io.tmpdir"), "apksim-screenshots").toAbsolutePath();
  }

  // ---- bundle assembly & writing ----

  private record BundleData(
      String pkg,
      String apkSha256,
      long fromMs,
      long toMs,
      List<String> channels,
      Checkpoint checkpoint,
      String crash,
      List<InputEntry> inputs,
      List<LogEntry> logs,
      List<DbEntry> dbs,
      List<NetEntry> nets,
      List<ScreenFrame> screens,
      boolean includeLogcat,
      boolean includeDb,
      boolean includeNet,
      boolean includeScreen) {}

  private BundleData snapshotBundle(Framework app, int sec, String crash) {
    long to = System.currentTimeMillis();
    long from = Math.max(clearedAtMs, to - sec * 1000L);
    Checkpoint cp = null;
    synchronized (checkpoints) {
      for (int i = checkpoints.size() - 1; i >= 0; i--) {
        Checkpoint c = checkpoints.get(i);
        if (c.wallMs >= clearedAtMs) { cp = c; if (sec == 0 || c.wallMs <= from) break; }
      }
    }
    long minInputUptime = cp == null ? Long.MIN_VALUE : cp.uptimeMs;
    List<InputEntry> inCopy = new ArrayList<>();
    synchronized (inputs) {
      for (InputEntry e : inputs) if (e.wallMs >= from && e.uptimeMs >= minInputUptime) inCopy.add(e);
    }
    List<LogEntry> logCopy = new ArrayList<>();
    synchronized (logs) {
      for (LogEntry e : logs) if (e.wallMs >= from) logCopy.add(e);
    }
    List<DbEntry> dbCopy = new ArrayList<>();
    synchronized (dbs) {
      for (DbEntry e : dbs) if (e.wallMs >= from) dbCopy.add(e);
    }
    List<NetEntry> netCopy = new ArrayList<>();
    synchronized (nets) {
      for (NetEntry e : nets) if (e.wallMs >= from) netCopy.add(e);
    }
    List<ScreenFrame> scrCopy = new ArrayList<>();
    synchronized (screens) {
      for (ScreenFrame e : screens) if (e.wallMs >= from) scrCopy.add(e);
    }
    List<String> chs = new ArrayList<>();
    if (inputOn) chs.add("input");
    if (logcatOn) chs.add("logcat");
    if (netOn) chs.add("net");
    if (dbOn) chs.add(dbValuesOn ? "db+values" : "db");
    if (screenOn) chs.add("screen");
    return new BundleData(app.context.pkg, apkSha256(), from, to, chs, cp, crash,
        inCopy, logCopy, dbCopy, netCopy, scrCopy,
        logcatOn || !logCopy.isEmpty(), dbOn && !dbCopy.isEmpty(), netOn || !netCopy.isEmpty(), screenOn && !scrCopy.isEmpty());
  }

  private static long writeBundle(Path dest, BundleData b) throws IOException {
    Path parent = dest.toAbsolutePath().getParent();
    if (parent != null) Files.createDirectories(parent);
    Path tmp = Files.createTempFile(parent, ".apksim-rec-", ".tmp");
    try {
      try (ZipOutputStream zos = new ZipOutputStream(new BufferedOutputStream(Files.newOutputStream(tmp), 65536))) {
        // manifest.json
        Json m = new Json(1024);
        m.obj().kv("format", "apksim-flight-recording/1")
            .kv("package", b.pkg)
            .kv("apkSha256", b.apkSha256)
            .key("window").obj().kv("from", b.fromMs).kv("to", b.toMs).endObj()
            .key("channels").arr();
        for (String c : b.channels) m.str(c);
        m.endArr();
        if (b.checkpoint != null) {
          Checkpoint cp = b.checkpoint;
          m.key("checkpoint").obj()
              .kv("id", cp.id).kv("uptime", cp.uptimeMs).kv("wall", cp.wallMs).kv("reason", cp.reason);
          if (cp.artStateBin != null) m.kv("artStateVersion", ArtCheckpoint.VERSION);
          m.key("activities").arr();
          for (String act : cp.activities) m.str(act);
          m.endArr().key("device").obj()
              .kv("qualifiers", cp.qualifiers).kv("width", cp.width).kv("height", cp.height).kv("dpi", cp.dpi)
              .kv("rotation", cp.rotation).kv("appearance", cp.appearance).kv("locale", cp.locale)
              .kv("fontScale", cp.fontScale).kv("timezone", cp.timezone)
              .endObj().endObj();
        }
        if (b.crash != null) m.kv("crash", b.crash);
        m.endObj();
        putBytes(zos, "manifest.json", m.toString().getBytes(StandardCharsets.UTF_8));

        // input.jsonl
        StringBuilder inSb = new StringBuilder();
        for (InputEntry e : b.inputs) inSb.append(e.jsonLine).append('\n');
        putBytes(zos, "input.jsonl", inSb.toString().getBytes(StandardCharsets.UTF_8));

        // logcat.txt (always written so callers can assert empty after clear)
        StringBuilder logSb = new StringBuilder();
        for (LogEntry e : b.logs) logSb.append(e.line).append('\n');
        putBytes(zos, "logcat.txt", logSb.toString().getBytes(StandardCharsets.UTF_8));

        // db.jsonl
        if (!b.dbs.isEmpty()) {
          StringBuilder dbSb = new StringBuilder();
          for (DbEntry e : b.dbs) dbSb.append(e.jsonLine).append('\n');
          putBytes(zos, "db.jsonl", dbSb.toString().getBytes(StandardCharsets.UTF_8));
        }

        // network.har
        if (b.includeNet) {
          StringBuilder har = new StringBuilder("{\"log\":{\"version\":\"1.2\",\"creator\":{\"name\":\"apksim-art\",\"version\":\"1\"},\"entries\":[");
          for (int i = 0; i < b.nets.size(); i++) {
            if (i > 0) har.append(',');
            har.append(b.nets.get(i).jsonEntry);
          }
          har.append("]}}");
          putBytes(zos, "network.har", har.toString().getBytes(StandardCharsets.UTF_8));
        }

        // screen.avi + screen-times.txt
        if (b.includeScreen && !b.screens.isEmpty()) {
          writeScreenAvi(zos, b);
        }

        // checkpoint/*
        if (b.checkpoint != null) {
          putBytes(zos, "checkpoint/stack.json", b.checkpoint.stackJson);
          putBytes(zos, "checkpoint/state.bin", b.checkpoint.stateBin);
          putBytes(zos, "checkpoint/data.zip", b.checkpoint.dataZip);
          if (b.checkpoint.artStateBin != null) {
            putBytes(zos, ArtCheckpoint.ENTRY, b.checkpoint.artStateBin);
          }
        }
      }
      long size = Files.size(tmp);
      try { Files.move(tmp, dest, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE); }
      catch (AtomicMoveNotSupportedException e) { Files.move(tmp, dest, StandardCopyOption.REPLACE_EXISTING); }
      tmp = null;
      return size;
    } finally {
      if (tmp != null) try { Files.deleteIfExists(tmp); } catch (IOException ignored) {}
    }
  }

  private static void writeScreenAvi(ZipOutputStream zos, BundleData b) throws IOException {
    ScreenFrame first = b.screens.get(0);
    int w = first.image.getWidth(), h = first.image.getHeight();
    Path aviTmp = Files.createTempFile("apksim-rec-avi-", ".avi");
    Files.deleteIfExists(aviTmp);
    StringBuilder times = new StringBuilder();
    try {
      long t0 = Math.max(b.fromMs, first.wallMs);
      try (ArtMovie movie = new ArtMovie(aviTmp, w, h, SCREEN_FPS)) {
        for (ScreenFrame sf : b.screens) {
          long elapsed = Math.max(0, sf.wallMs - t0);
          movie.frame(sf.image, elapsed);
          times.append(sf.wallMs).append('\n');
        }
        movie.hold(Math.max(0, b.toMs - t0 + SCREEN_INTERVAL_MS));
      }
      putBytes(zos, "screen.avi", Files.readAllBytes(aviTmp));
      putBytes(zos, "screen-times.txt", times.toString().getBytes(StandardCharsets.UTF_8));
    } finally {
      Files.deleteIfExists(aviTmp);
    }
  }

  private static void putBytes(ZipOutputStream zos, String name, byte[] data) throws IOException {
    zos.putNextEntry(new ZipEntry(name));
    zos.write(data);
    zos.closeEntry();
  }

  // ---- ring trimming & helpers ----

  private long cutoff(long now) { return Math.max(clearedAtMs, now - windowSec * 1000L - 5_000L); }
  private void trimInputs(long now) {
    long c = cutoff(now);
    while (inputs.size() > MAX_RING_ITEMS || (!inputs.isEmpty() && inputs.peekFirst().wallMs < c)) inputs.removeFirst();
  }
  private void trimLogs(long now) {
    long c = cutoff(now);
    while (logs.size() > MAX_RING_ITEMS || (!logs.isEmpty() && logs.peekFirst().wallMs < c)) logs.removeFirst();
  }
  private void trimDbs(long now) {
    long c = cutoff(now);
    while (dbs.size() > MAX_RING_ITEMS || (!dbs.isEmpty() && dbs.peekFirst().wallMs < c)) dbs.removeFirst();
  }
  private void trimNets(long now) {
    long c = cutoff(now);
    while (nets.size() > MAX_RING_ITEMS || (!nets.isEmpty() && nets.peekFirst().wallMs < c)) nets.removeFirst();
  }
  private void trimScreens(long now) {
    long c = cutoff(now);
    while (screens.size() > MAX_SCREEN_FRAMES || (!screens.isEmpty() && screens.peekFirst().wallMs < c)) screens.removeFirst();
  }

  static String sha256Hex(Path path) {
    if (path == null || !Files.isRegularFile(path)) return "0".repeat(64);
    try {
      MessageDigest md = MessageDigest.getInstance("SHA-256");
      try (InputStream in = Files.newInputStream(path)) {
        byte[] buf = new byte[65536];
        for (int n; (n = in.read(buf)) > 0;) md.update(buf, 0, n);
      }
      byte[] digest = md.digest();
      StringBuilder sb = new StringBuilder(64);
      for (byte x : digest) sb.append(String.format(Locale.ROOT, "%02x", x & 0xff));
      return sb.toString();
    } catch (Exception e) {
      return "0".repeat(64);
    }
  }
}
