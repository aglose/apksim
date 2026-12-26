package dev.apksim.serve;

import dev.apksim.ApkCache;
import java.io.IOException;
import java.nio.channels.FileChannel;
import java.nio.channels.FileLock;
import java.nio.channels.OverlappingFileLockException;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.security.SecureRandom;
import java.time.Instant;
import java.time.ZoneId;
import java.time.format.DateTimeFormatter;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.function.Predicate;
import java.util.stream.Stream;

/**
 * What `apksim beam` keeps on this Mac, and for how long (docs/beam.md, "What the Mac keeps"). Builds
 * (`STATE/beam/uploads/<sha256>.apk`) are held while a session, a grant or a saved session names them, then
 * `keep-days` after their last session ended, and deleted with their apksim cache entry. A session's data slot is
 * erased when it ends unless it is saved ("Keep on this Mac", or `save-sessions`): then the slot is renamed to
 * `k<id>-0` (a name no beam session takes) and described in `STATE/beam/saved/<id>.json`, and `apksim beam run ID`
 * opens it later as an ordinary local launch.
 *
 * Settings are in `STATE/beam/config.json` (`apksim beam config`), read at the agent's start; `apksim beam`'s
 * `--keep-days`, `--save-sessions` and `--keep-saved-days` override them for one run.
 */
final class BeamStore {
  static final long DAY_MS = 24 * 3_600_000L;
  /** A build last started or stored this recently is kept whatever `keep-days` says: its grant may still be used. */
  static final long GRACE_MS = 3 * 60_000L;
  private static final SecureRandom RANDOM = new SecureRandom();

  /** `keep-saved-days` when the config does not say (issue 382): a session unused for a week is erased. */
  static final double DEFAULT_KEEP_SAVED_DAYS = 7;

  /**
   * `keep-days`, `save-sessions`, `keep-saved-days` (negative: never), and `rec`: the flight recorder channels a beam
   * session starts with (`input` by default, `all`, a list such as `input,logcat`, or `off`), and `inspect-network`
   * (`off` by default): the network inspector shows the page that started a session the app's traffic. `on`: every session
   * runs it; `optional` (issue 371): a start that asks (`/beam/start`'s `"inspect": true`) gets it, the others do not.
   */
  record Config(double keepDays, boolean saveSessions, double keepSavedDays, String rec, String inspectNetwork, boolean allowAdb, List<String> forwardAllow, String allowLoopback, int max, boolean devices, boolean devicesInspect, String switchVersion) {
    static final Config DEFAULT = new Config(2, false, DEFAULT_KEEP_SAVED_DAYS, "input", "off", false, List.of(), "", 0, false, false, "before");

    Config(double keepDays, boolean saveSessions, double keepSavedDays) {
      this(keepDays, saveSessions, keepSavedDays, DEFAULT_REC, "off", false, List.of(), "", 0, false, false, "before");
    }

    Config withRec(String r) {
      return new Config(keepDays, saveSessions, keepSavedDays, r, inspectNetwork, allowAdb, forwardAllow, allowLoopback, max, devices, devicesInspect, switchVersion);
    }

    Config withInspect(String mode) {
      return new Config(keepDays, saveSessions, keepSavedDays, rec, mode, allowAdb, forwardAllow, allowLoopback, max, devices, devicesInspect, switchVersion);
    }

    Config withAdb(boolean on) {
      return new Config(keepDays, saveSessions, keepSavedDays, rec, inspectNetwork, on, forwardAllow, allowLoopback, max, devices, devicesInspect, switchVersion);
    }

    Config withLoopback(String ports) {
      return new Config(keepDays, saveSessions, keepSavedDays, rec, inspectNetwork, allowAdb, forwardAllow, ports, max, devices, devicesInspect, switchVersion);
    }

    Config withForwardAllow(List<String> prefixes) {
      return new Config(keepDays, saveSessions, keepSavedDays, rec, inspectNetwork, allowAdb, List.copyOf(prefixes), allowLoopback, max, devices, devicesInspect, switchVersion);
    }

    Config withDevices(boolean on) {
      return new Config(keepDays, saveSessions, keepSavedDays, rec, inspectNetwork, allowAdb, forwardAllow, allowLoopback, max, on, devicesInspect, switchVersion);
    }

    Config withDevicesInspect(boolean on) {
      return new Config(keepDays, saveSessions, keepSavedDays, rec, inspectNetwork, allowAdb, forwardAllow, allowLoopback, max, devices, on, switchVersion);
    }

    Config withSwitchVersion(String when) {
      return new Config(keepDays, saveSessions, keepSavedDays, rec, inspectNetwork, allowAdb, forwardAllow, allowLoopback, max, devices, devicesInspect, when);
    }

    Config withMax(int n) {
      return new Config(keepDays, saveSessions, keepSavedDays, rec, inspectNetwork, allowAdb, forwardAllow, allowLoopback, n, devices, devicesInspect, switchVersion);
    }

    /** The sessions the agent runs at once (issue 569): `max`, else {@link #DEFAULT_MAX}. */
    int maxSessions() {
      return max > 0 ? max : DEFAULT_MAX;
    }

    String describe() {
      return "max " + maxSessions() + ", keep-days " + num(keepDays) + ", save-sessions " + (saveSessions ? "on" : "off") + ", keep-saved-days "
          + (keepSavedDays < 0 ? "never" : num(keepSavedDays)) + ", rec " + rec
          + ", inspect-network " + inspectNetwork + ", allow-adb " + (allowAdb ? "on" : "off")
          + ", forward-allow " + (forwardAllow.isEmpty() ? "none" : String.join(" ", forwardAllow))
          + ", allow-loopback " + (allowLoopback.isEmpty() ? "off" : allowLoopback) + ", devices " + (devices ? "on" : "off")
          + ", devices-inspect " + (devicesInspect ? "on" : "off") + ", switch-version " + switchVersion;
    }
  }

  static final String DEFAULT_REC = "input";

  /** `max` when the config does not say (issue 569): the agent runs on the visitor's own machine, so 4 (it was 2; serve keeps its own default). */
  static final int DEFAULT_MAX = 4;
  /** The most `config max` takes: each session is ~1.6 GB resident, and more than a machine runs is only a refusal later. */
  static final int MAX_LIMIT = 64;

  /** At most this many loopback ports may be opened (each is a rule of every beamed instance's sandbox profile). */
  static final int LOOPBACK_MAX = 16;

  /**
   * An `allow-loopback` value as the config keeps it: ports 1-65535, sorted, without repeats, comma separated, at most
   * {@link #LOOPBACK_MAX}; `off` or an empty value is "" (none). Null when it is not that.
   */
  static String ports(String v) {
    if (v == null) return null;
    if (v.isEmpty() || v.equals("off")) return "";
    java.util.TreeSet<Integer> out = new java.util.TreeSet<>();
    for (String p : v.split(",", -1)) {
      if (!p.matches("[0-9]{1,5}")) return null;
      int n = Integer.parseInt(p);
      if (n < 1 || n > 65535) return null;
      out.add(n);
    }
    if (out.size() > LOOPBACK_MAX) return null;
    return out.stream().map(String::valueOf).collect(java.util.stream.Collectors.joining(","));
  }

  /** The loopback ports a beamed instance may reach now, read from the config at each use (the agent's own port never). */
  List<Integer> loopbackNow(int agentPort) {
    String v = readConfig().allowLoopback();
    List<Integer> out = new ArrayList<>();
    if (!v.isEmpty()) for (String p : v.split(",")) if (Integer.parseInt(p) != agentPort) out.add(Integer.parseInt(p));
    return out;
  }

  /** A `rec` setting: `off`, `all`, or flight recorder channels (`input,logcat`), normalised; null if it is none of those. */
  static String recSetting(String v) {
    if (v == null) return null;
    if (v.equals("off") || v.equals("all")) return v;
    java.util.LinkedHashSet<String> out = new java.util.LinkedHashSet<>();
    for (String ch : v.split(",", -1)) {
      if (!Set.of("input", "logcat", "net", "db", "db+values", "screen").contains(ch)) return null;
      out.add(ch);
    }
    return String.join(",", out);
  }

  private final Path state;
  private final Path beamDir;
  private final Path savedDir;
  private final Path configFile;
  private final Path cacheRoot;
  private final Path dataRoot;
  volatile Config config;

  BeamStore(Path state) {
    this.state = state;
    this.beamDir = state.resolve("beam");
    this.savedDir = beamDir.resolve("saved");
    this.configFile = beamDir.resolve("config.json");
    this.cacheRoot = state.resolve("cache");
    this.dataRoot = state.resolve("cache/data");
    this.config = readConfig();
  }

  /** A JSON number as a whole number (the parser reads every number as a double). */
  static long whole(Object o) {
    return o instanceof Number n ? n.longValue() : 0;
  }

  static String num(double d) {
    return d == Math.rint(d) ? Long.toString((long) d) : Double.toString(d);
  }

  // ---------------------------------------------------------------- config

  /**
   * Whether a page may have an adb device and the full shell now (issue 397): read from the config file at each use, so
   * `apksim beam config allow-adb off` takes them away from the next start and the next shell command of a running
   * agent, not only after its restart.
   */
  boolean allowAdbNow() {
    return readConfig().allowAdb();
  }

  /**
   * Whether a page may list this Mac's adb devices and run a session on one (issue 626), read at each use as
   * {@link #allowAdbNow} is. A site that drives a device sees everything on it, more than a sandboxed session shows,
   * so this is the owner's choice apart from trusting the site.
   */
  boolean devicesNow() {
    return readConfig().devices();
  }

  /**
   * Whether a device session may run the network inspector (issue 707), read at each start. Apart from `devices`: the
   * inspector changes the device's proxy setting for as long as the session runs, and a proxy on a real device carries
   * every app's traffic, not only the session's.
   */
  boolean devicesInspectNow() {
    Config c = readConfig();
    return c.devices() && c.devicesInspect();
  }

  Config readConfig() {
    Config c = Config.DEFAULT;
    try {
      if (Files.isRegularFile(configFile) && Json.parse(Files.readString(configFile)) instanceof Map<?, ?> m) {
        double keep = m.get("keep-days") instanceof Number n && n.doubleValue() >= 0 ? n.doubleValue() : c.keepDays();
        boolean save = m.get("save-sessions") instanceof Boolean b ? b : c.saveSessions();
        // Absent: the default (7 days). "never", or anything else that is not a number of days: never.
        double saved = !m.containsKey("keep-saved-days") ? c.keepSavedDays()
            : m.get("keep-saved-days") instanceof Number n && n.doubleValue() >= 0 ? n.doubleValue() : -1;
        String rec = m.get("rec") instanceof String r && recSetting(r) != null ? recSetting(r) : c.rec();
        c = new Config(keep, save, saved, rec, inspectMode(m.get("inspect-network"), c.inspectNetwork()), Boolean.TRUE.equals(m.get("allow-adb")), forwardList(m.get("forward-allow")),
            m.get("allow-loopback") instanceof String l && ports(l) != null ? ports(l) : "",
            m.get("max") instanceof Number mx && mx.intValue() >= 1 && mx.intValue() <= MAX_LIMIT ? mx.intValue() : 0,
            Boolean.TRUE.equals(m.get("devices")), Boolean.TRUE.equals(m.get("devices-inspect")),
            m.get("switch-version") instanceof String w && VersionSwitch.WHEN.contains(w) ? w : c.switchVersion());
      }
    } catch (IOException | RuntimeException e) {
      System.err.println("[beam] cannot read " + configFile + " (using the defaults): " + e.getMessage());
    }
    return c;
  }

  void writeConfig(Config c) throws IOException {
    writeConfigFile(c);
    config = c;
  }

  /** Writes the file only, leaving the agent's in-memory settings (its startup flags) as they are. */
  void writeConfigFile(Config c) throws IOException {
    String json = "{\n  \"keep-days\": " + num(c.keepDays()) + ",\n  \"save-sessions\": " + c.saveSessions()
        + ",\n  \"keep-saved-days\": " + (c.keepSavedDays() < 0 ? "\"never\"" : num(c.keepSavedDays())) + ",\n  \"rec\": \"" + c.rec() + "\",\n  \"inspect-network\": \"" + c.inspectNetwork() + "\",\n  \"allow-adb\": " + c.allowAdb()
        + ",\n  \"forward-allow\": [" + c.forwardAllow().stream().map(Http::q).collect(java.util.stream.Collectors.joining(", ")) + "]"
        + ",\n  \"allow-loopback\": \"" + c.allowLoopback() + "\""
        + (c.max() > 0 ? ",\n  \"max\": " + c.max() : "") + ",\n  \"devices\": " + c.devices() + ",\n  \"devices-inspect\": " + c.devicesInspect() + ",\n  \"switch-version\": \"" + c.switchVersion() + "\"\n}\n";
    writeAtomically(configFile, json);
  }

  /** A `max` value (1 to {@link #MAX_LIMIT}), or null. */
  static Integer maxValue(String v) {
    try {
      int n = Integer.parseInt(v);
      return n >= 1 && n <= MAX_LIMIT ? n : null;
    } catch (NumberFormatException | NullPointerException e) {
      return null;
    }
  }

  /** A `keep-days` or `keep-saved-days` value (`never` only where allowed: -1), or null. */
  static Double days(String v, boolean neverAllowed) {
    if (v == null) return null;
    if (neverAllowed && v.equals("never")) return -1.0;
    try {
      double d = Double.parseDouble(v);
      return d >= 0 && d <= 36500 && !Double.isNaN(d) ? d : null;
    } catch (NumberFormatException e) {
      return null;
    }
  }

  private static final Set<String> FORWARD_WARNED = java.util.concurrent.ConcurrentHashMap.newKeySet();

  static List<String> forwardList(Object v) {
    List<String> out = new ArrayList<>();
    if (v instanceof List<?> l) {
      for (Object o : l) {
        if (!(o instanceof String p) || out.contains(p)) continue;
        try {
          new ForwardAllow().add(p);
          out.add(p);
        } catch (IllegalArgumentException e) {
          if (FORWARD_WARNED.add(p)) System.err.println("[beam] config forward-allow: ignoring " + e.getMessage());
        }
      }
    }
    return out;
  }

  /** The prefixes a beam session's forward rules may name, read from the config file at each use (`apksim beam config forward-allow`). */
  ForwardAllow forwardAllowNow() {
    ForwardAllow a = new ForwardAllow();
    for (String p : readConfig().forwardAllow()) a.add(p);
    return a;
  }

  /** A config file's `inspect-network`: a mode, or an older file's true/false. */
  static String inspectMode(Object v, String dflt) {
    if (v instanceof Boolean b) return b ? "on" : "off";
    return v instanceof String m && List.of("on", "off", "optional").contains(m) ? m : dflt;
  }

  /** `on|off` (true/false accepted), or null. */
  static Boolean onOff(String v) {
    if (v == null) return null;
    return switch (v) {
      case "on", "true" -> Boolean.TRUE;
      case "off", "false" -> Boolean.FALSE;
      default -> null;
    };
  }

  private static void writeAtomically(Path file, String text) throws IOException {
    Files.createDirectories(file.getParent());
    Path tmp = file.resolveSibling(file.getFileName() + "." + ProcessHandle.current().pid() + ".tmp");
    Files.writeString(tmp, text, StandardCharsets.UTF_8);
    Files.move(tmp, file, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
  }

  // ---------------------------------------------------------------- the agent's lock

  private FileChannel agentChannel;

  /**
   * Taken by the agent for as long as it runs (`STATE/beam/agent.lock`, with its port in it), so two agents never
   * sweep each other's builds and `apksim beam sweep` leaves a running agent's alone. False when another holds it.
   */
  boolean lockAgent(int port) throws IOException {
    Files.createDirectories(beamDir);
    FileChannel ch = FileChannel.open(beamDir.resolve("agent.lock"), StandardOpenOption.CREATE, StandardOpenOption.READ,
        StandardOpenOption.WRITE);
    FileLock l;
    try {
      l = ch.tryLock();
    } catch (OverlappingFileLockException e) {
      l = null;
    }
    if (l == null) {
      ch.close();
      return false;
    }
    ch.truncate(0);
    ch.write(java.nio.ByteBuffer.wrap((port + "\n").getBytes(StandardCharsets.UTF_8)), 0);
    agentChannel = ch;  // held until the process ends
    return true;
  }

  /**
   * What the lock file says while the agent holds it: its port, or "exiting" once a launchd agent has gone idle and is
   * about to end ({@link #agentPort} then answers -2, so `apksim beam status` does not connect: a connection queued as
   * it ends makes launchd start it again at once).
   */
  void agentState(String s) {
    FileChannel ch = agentChannel;
    if (ch == null) return;
    try {
      ch.truncate(0);
      ch.write(java.nio.ByteBuffer.wrap((s + "\n").getBytes(StandardCharsets.UTF_8)), 0);
      ch.force(false);
    } catch (IOException e) {
      // status may then connect once more: harmless
    }
  }

  /** The running agent's port, -2 while it is exiting (see {@link #agentState}), or -1 when none runs. */
  int agentPort() {
    Path f = beamDir.resolve("agent.lock");
    if (!Files.exists(f)) return -1;
    try (FileChannel ch = FileChannel.open(f, StandardOpenOption.READ, StandardOpenOption.WRITE)) {
      FileLock l = ch.tryLock();
      if (l != null) {
        l.release();
        return -1;
      }
      String s = Files.readString(f).strip();
      return s.equals("exiting") ? -2 : s.matches("\\d{1,5}") ? Integer.parseInt(s) : 0;
    } catch (OverlappingFileLockException e) {
      return 0;
    } catch (IOException e) {
      return -1;
    }
  }

  // ---------------------------------------------------------------- saved sessions

  /** A partial list is useful for finding a session, but cannot tell us that a build is unused. */
  private record SavedScan(List<Map<String, Object>> records, boolean complete) {}

  private SavedScan scanSaved() {
    List<Map<String, Object>> out = new ArrayList<>();
    if (Files.notExists(savedDir, java.nio.file.LinkOption.NOFOLLOW_LINKS)) return new SavedScan(out, true);
    boolean complete = true;
    try (DirectoryStream<Path> d = Files.newDirectoryStream(savedDir, "*.json")) {
      for (Path p : d) {
        String name = p.getFileName().toString();
        if (!name.matches("[0-9a-f]{12}\\.json")) continue;
        try {
          if (!(Json.parse(Files.readString(p)) instanceof Map<?, ?> m)
              || !(m.get("id") instanceof String id) || !name.equals(id + ".json")) {
            throw new IOException("missing or mismatched saved session id");
          }
          if (!(m.get("sha256") instanceof String h) || !h.matches("[0-9a-f]{64}")) {
            throw new IOException("missing or invalid saved build hash");
          }
          Map<String, Object> rec = new LinkedHashMap<>();
          m.forEach((k, v) -> rec.put(String.valueOf(k), v));
          out.add(rec);
        } catch (IOException | RuntimeException e) {
          complete = false;
          System.err.println("[beam] cannot read " + p + ": " + e.getMessage());
        }
      }
    } catch (IOException | java.nio.file.DirectoryIteratorException | SecurityException e) {
      complete = false;
      System.err.println("[beam] cannot list " + savedDir + ": " + e.getMessage());
    }
    out.sort(Comparator.comparingLong(r -> r.get("saved") instanceof Number n ? n.longValue() : 0));
    return new SavedScan(out, complete);
  }

  List<Map<String, Object>> saved() {
    return scanSaved().records();
  }

  Map<String, Object> saved(String id) {
    if (id == null || !id.matches("[0-9a-f]{12}")) return null;
    for (Map<String, Object> r : saved()) if (r.get("id").equals(id)) return r;
    return null;
  }

  static final class IncompleteSavedScan extends RuntimeException {
    IncompleteSavedScan() {
      super("skipping build cleanup because some saved sessions could not be read");
    }
  }

  /** Require all holds before the sweep can remove any build or cache. */
  Set<String> savedBuilds() {
    SavedScan scan = scanSaved();
    if (!scan.complete()) throw new IncompleteSavedScan();
    Set<String> s = new java.util.HashSet<>();
    for (Map<String, Object> r : scan.records()) s.add((String) r.get("sha256"));
    return s;
  }

  /** What a session leaves for its saved record: the slot, what it ran, and where it came from. */
  record Leaving(Path slot, String app, String sha256, List<String> launch, String device, String appearance,
      String locale, String fontScale, String permissions, String site, List<String> signers, String kind, String label) {}

  /**
   * Keeps a session's data slot (its instance has exited): renamed to `k<id>-0`, its `.device` beside it too, and
   * described in `saved/<id>.json`. The new id, or null when the slot cannot be kept (then the caller erases it, and
   * nothing of it is left under another name). Synchronized with {@link #sweep}: a sweep sees either the session
   * running or its record, never neither, so it cannot delete the build a session is being saved with.
   */
  synchronized String save(Leaving s) {
    Path dir = s.slot().toAbsolutePath().normalize();
    String slotName = dir.getFileName().toString();
    if (!dir.startsWith(dataRoot.toAbsolutePath().normalize()) || !(slotName.startsWith("beam-") || slotName.matches("bm[0-9a-f]{12}-[0-9]+"))) return null;
    byte[] b = new byte[6];
    RANDOM.nextBytes(b);
    String id = HexFormat.of().formatHex(b);
    Path target = dir.resolveSibling("k" + id + "-0");
    Path device = dir.resolveSibling(dir.getFileName() + ".device");
    Path deviceTarget = target.resolveSibling(target.getFileName() + ".device");
    try (FileChannel ch = FileChannel.open(dir.resolve(".lock"), StandardOpenOption.CREATE, StandardOpenOption.WRITE)) {
      FileLock l;
      try {
        l = ch.tryLock();
      } catch (OverlappingFileLockException e) {
        l = null;
      }
      if (l == null) return null;  // another instance holds it (it took the slot with --fresh): nothing of ours is left
      boolean deviceMoved = false;
      boolean slotMoved = false;
      try {
        // The .device folder first, while the slot still has its name and its lock: once the slot is renamed, another
        // session may take beam-N and, with --fresh, empty beam-N.device.
        if (Files.isDirectory(device)) {
          Files.move(device, deviceTarget, StandardCopyOption.ATOMIC_MOVE);
          deviceMoved = true;
        }
        Files.move(dir, target, StandardCopyOption.ATOMIC_MOVE);
        slotMoved = true;
        long now = System.currentTimeMillis();
        StringBuilder j = new StringBuilder("{\n");
        field(j, "id", id);
        field(j, "app", s.app());
        field(j, "sha256", s.sha256());
        field(j, "package", dir.getParent().getFileName().toString());
        field(j, "device", s.device());
        field(j, "kind", s.kind());  // the kind it ran with (a skin's, an app's --device-kind, or its size's)
        field(j, "appearance", s.appearance());
        field(j, "locale", s.locale());
        field(j, "fontscale", s.fontScale());
        field(j, "permissions", s.permissions());
        field(j, "site", s.site());
        field(j, "label", s.label());  // the page's own tag for this setup (issue 380), listed in GET /beam/saved
        list(j, "launch", s.launch());
        // Who signed its build (issue 181): a newer build may start on this data only if the same key signed it, which
        // is then checked against this even after the saved build itself is gone.
        if (s.signers() != null) list(j, "signers", s.signers());
        j.append("  \"saved\": ").append(now).append(",\n  \"lastUsed\": ").append(now).append("\n}\n");
        writeAtomically(savedDir.resolve(id + ".json"), j.toString());
        return id;
      } catch (IOException | RuntimeException e) {
        System.err.println("[beam] could not keep " + dir + ": " + e);
        // Back where they were, for the caller to erase; what cannot go back (its name taken meanwhile) goes now, so
        // no data is left under a name nothing lists.
        if (slotMoved) putBack(target, dir);
        if (deviceMoved) putBack(deviceTarget, device);
        return null;
      } finally {
        l.release();
      }
    } catch (IOException | RuntimeException e) {
      System.err.println("[beam] could not keep " + dir + ": " + e);
      return null;
    }
  }

  private static void putBack(Path moved, Path original) {
    try {
      Files.move(moved, original, StandardCopyOption.ATOMIC_MOVE);
    } catch (IOException | RuntimeException e) {
      deleteTree(moved);
    }
  }

  private static void list(StringBuilder j, String k, List<String> v) {
    j.append("  ").append(Http.q(k)).append(": [");
    for (int i = 0; i < v.size(); i++) j.append(i > 0 ? ", " : "").append(Http.q(v.get(i)));
    j.append("],\n");
  }

  private static void field(StringBuilder j, String k, String v) {
    if (v != null) j.append("  ").append(Http.q(k)).append(": ").append(Http.q(v)).append(",\n");
  }

  /**
   * Issue 181: a saved session reopened in a tab ran on a copy of its slot (`bm<hex>-0`, the only kind of slot the beam
   * sandbox lets an instance touch besides `beam-N`, so a site's app never reaches the saved data of another site's);
   * once its instance has exited, the copy takes the saved slot's place (`k<id>-0` and its `.device`), as a device keeps
   * what the app wrote. False when it cannot: the saved session is open (`apksim beam run`) or being forgotten, the copy
   * is not there, or a rename fails; the caller then keeps the copy as a new saved session (if it is there), so nothing
   * the app wrote is lost and the saved one is as it was.
   *
   * The session's own lock (`saved/<id>.lock`) is taken exclusively for the swap, by a caller that holds none on it: a
   * `run` holds it shared for as long as it runs, so none is open now and none can start (and recreate `k<id>-0`, whose
   * name is free between the two renames) until the swap is done; `forget` and the expiry sweep wait too. A `run` that
   * opened it after the copy was made (`copiedAt`: the record's {@link #changed} then) may have written to it: the copy
   * is then not put back over it but kept as a new saved session by the caller.
   *
   * The saved slot as it was goes to `beam/writeback/` (which no sweep empties) and is deleted once the copy is in its
   * place; if a rename fails and cannot be undone, it stays there, named in the log, as it may be the only copy.
   */
  synchronized boolean writeBack(Path copy, Map<String, Object> rec, long copiedAt) {
    Path dir = copy.toAbsolutePath().normalize();
    String id = String.valueOf(rec.get("id"));
    if (!id.matches("[0-9a-f]{12}") || !dir.startsWith(dataRoot.toAbsolutePath().normalize())
        || !dir.getFileName().toString().matches("bm[0-9a-f]{12}-0") || !dir.getParent().getFileName().toString().equals(rec.get("package"))) {
      return false;
    }
    Path target = dir.resolveSibling("k" + id + "-0");
    Path device = dir.resolveSibling(dir.getFileName() + ".device"), deviceTarget = target.resolveSibling(target.getFileName() + ".device");
    // The copy must be there (a plain folder): its app may have removed it, and the saved slot is moved aside only for it.
    if (!Files.isDirectory(dir, java.nio.file.LinkOption.NOFOLLOW_LINKS)) return false;
    Path trash = beamDir.resolve("writeback").resolve("old-" + id + "-" + Long.toHexString(System.nanoTime()));
    List<FileChannel> open = new ArrayList<>();
    boolean dropTrash = true;
    SavedHold own = null;
    try {
      own = hold(id, true);
      if (own == null) return false;  // a `run` has it open, or a copy for a newer build is being read
      Map<String, Object> now = saved(id);
      if (now == null) return false;  // forgotten while the session ran
      if (changed(now) != copiedAt) {
        System.err.println("[beam] saved session " + id + " was opened by apksim beam run since the tab's copy was made: the copy is kept as a new one");
        return false;
      }
      // The copy's lock (its instance has gone) and the saved slot's (no `run` has it open), both held while they swap.
      for (Path p : List.of(dir, target)) {
        if (!Files.isDirectory(p, java.nio.file.LinkOption.NOFOLLOW_LINKS)) continue;
        FileChannel ch = FileChannel.open(p.resolve(".lock"), StandardOpenOption.CREATE, StandardOpenOption.WRITE);
        open.add(ch);
        FileLock l;
        try {
          l = ch.tryLock();
        } catch (OverlappingFileLockException e) {
          l = null;
        }
        if (l == null) return false;
      }
      Files.createDirectories(trash);
      List<Path[]> done = new ArrayList<>();  // renames made, undone in reverse if a later one fails
      try {
        for (Path[] m : List.of(new Path[] {deviceTarget, trash.resolve("device")}, new Path[] {target, trash.resolve("slot")},
            new Path[] {device, deviceTarget}, new Path[] {dir, target})) {
          // Only the copy itself is required (a missing one undoes the rest): the .device folders and the old slot may not exist.
          if (m[0] != dir && !Files.exists(m[0], java.nio.file.LinkOption.NOFOLLOW_LINKS)) continue;
          Files.move(m[0], m[1], StandardCopyOption.ATOMIC_MOVE);
          done.add(m);
        }
      } catch (IOException | RuntimeException e) {
        System.err.println("[beam] could not put " + dir + " back as saved session " + id + ": " + e);
        for (int i = done.size() - 1; i >= 0; i--) {
          try {
            Files.move(done.get(i)[1], done.get(i)[0], StandardCopyOption.ATOMIC_MOVE);
          } catch (IOException | RuntimeException ex) {
            System.err.println("[beam] could not undo " + done.get(i)[0] + ": what was there is kept in " + trash + " (saved session " + id + ")");
            dropTrash = false;  // what is there may be the only copy of something
          }
        }
        return false;
      }
      used(id);
      changing(id);
      return true;
    } catch (IOException | RuntimeException e) {
      System.err.println("[beam] could not put " + dir + " back as saved session " + id + ": " + e);
      return false;
    } finally {
      for (FileChannel ch : open) {
        try {
          ch.close();
        } catch (IOException e) {
          // released with the process
        }
      }
      if (dropTrash) deleteTree(trash);  // the saved slot as it was before this session (never through a link)
      if (own != null) own.close();
    }
  }

  /** The saved sessions that came from this site (issue 181's `GET /beam/saved`), newest use first. */
  List<Map<String, Object>> savedFrom(String origin) {
    return savedFrom(origin, null);
  }

  /** As {@link #savedFrom(String)}, only those saved with this label when one is given (`GET /beam/saved?label=`). */
  List<Map<String, Object>> savedFrom(String origin, String label) {
    List<Map<String, Object>> out = new ArrayList<>();
    for (Map<String, Object> r : saved()) if (origin.equals(r.get("site")) && (label == null || label.equals(r.get("label")))) out.add(r);
    out.sort(Comparator.comparingLong((Map<String, Object> r) -> r.get("lastUsed") instanceof Number n ? n.longValue() : 0).reversed());
    return out;
  }

  /** When a saved session's data last changed (`changed` in its record: a `run`, a write-back), or 0 for never. */
  static long changed(Map<String, Object> rec) {
    return rec != null && rec.get("changed") instanceof Number n ? n.longValue() : 0;
  }

  /**
   * Notes that a saved session's data may change now (`apksim beam run` opening it, a tab's write-back): a tab's copy
   * made before is then not written back over it ({@link #writeBack}), so what the run wrote is not lost. A new value
   * every time, even within one millisecond.
   */
  synchronized void changing(String id) {
    Path f = savedDir.resolve(id + ".json");
    try {
      String text = Files.readString(f);
      long now = Math.max(System.currentTimeMillis(), changed(saved(id)) + 1);
      text = text.contains("\"changed\": ") ? text.replaceFirst("\"changed\": \\d+", "\"changed\": " + now)
          : text.replaceFirst("(\"lastUsed\": \\d+)", "$1,\n  \"changed\": " + now);
      writeAtomically(f, text);
    } catch (IOException e) {
      System.err.println("[beam] cannot note a change of " + id + ": " + e.getMessage());
    }
  }

  /** Notes a saved session's use (`run`): `keep-saved-days` counts from it. */
  void used(String id) {
    Path f = savedDir.resolve(id + ".json");
    try {
      String text = Files.readString(f);
      writeAtomically(f, text.replaceFirst("\"lastUsed\": \\d+", "\"lastUsed\": " + System.currentTimeMillis()));
    } catch (IOException e) {
      System.err.println("[beam] cannot note the use of " + id + ": " + e.getMessage());
    }
  }

  /** The saved session's slots (`k<id>-N`, from `run`s side by side) and their `.device` folders. */
  private List<Path> slots(Map<String, Object> rec) throws IOException {
    List<Path> out = new ArrayList<>();
    if (!(rec.get("package") instanceof String pkg) || !pkg.matches("[A-Za-z0-9._]{1,255}")) return out;
    Path dir = dataRoot.resolve(pkg);
    if (!Files.isDirectory(dir)) return out;
    String prefix = "k" + rec.get("id") + "-";
    try (DirectoryStream<Path> d = Files.newDirectoryStream(dir)) {
      for (Path p : d) {
        String n = p.getFileName().toString();
        if (n.startsWith(prefix) && n.substring(prefix.length()).matches("\\d+(\\.device)?")) out.add(p);
      }
    }
    out.sort(null);
    return out;
  }

  Path stateDir() {
    return state;
  }

  /** The saved session's first slot (`k<id>-0`), whether or not it exists; null for a record without a usable package. */
  Path slotOf(Map<String, Object> rec) {
    if (!(rec.get("package") instanceof String pkg) || !pkg.matches("[A-Za-z0-9._]{1,255}")) return null;
    if (!(rec.get("id") instanceof String id) || !id.matches("[0-9a-f]{12}")) return null;
    return dataRoot.resolve(pkg).resolve("k" + id + "-0");
  }

  /** Bytes the saved session's data takes. */
  long size(Map<String, Object> rec) {
    long total = 0;
    try {
      for (Path p : slots(rec)) {
        try (Stream<Path> all = Files.walk(p)) {
          total += all.filter(Files::isRegularFile).mapToLong(f -> f.toFile().length()).sum();
        }
      }
    } catch (IOException | java.io.UncheckedIOException e) {
      // as far as it got
    }
    return total;
  }

  /**
   * A hold on a saved session's lock (`saved/<id>.lock`): shared by each `run` and each tab that has it open or is
   * copying it, exclusive to `forget` and a tab's write-back. Taken only through {@link #hold}: within one process,
   * closing any channel to a file releases every lock the process has on it (POSIX), so the process keeps one channel
   * per saved session, counts its shared holders, and closes it when the last lets go.
   */
  final class SavedHold implements AutoCloseable {
    private final String id;
    private boolean closed;

    private SavedHold(String id) {
      this.id = id;
    }

    @Override
    public void close() {
      synchronized (holds) {
        if (closed) return;
        closed = true;
        Held h = holds.get(id);
        if (h == null || --h.count > 0) return;
        holds.remove(id);
        try {
          h.ch.close();  // the last holder here: nothing else of this process's is on that file
        } catch (IOException e) {
          // released with the process
        }
      }
    }
  }

  private static final class Held {
    final FileChannel ch;
    final boolean exclusive;
    int count = 1;

    Held(FileChannel ch, boolean exclusive) {
      this.ch = ch;
      this.exclusive = exclusive;
    }
  }

  private final Map<String, Held> holds = new java.util.HashMap<>();

  /**
   * Takes a saved session's lock, shared or exclusive, without waiting; null when another holds it in a way that
   * excludes this (here or in another process). A shared hold joins one this process has.
   */
  SavedHold hold(String id, boolean exclusive) throws IOException {
    if (id == null || !id.matches("[0-9a-f]{12}")) return null;
    synchronized (holds) {
      Held h = holds.get(id);
      if (h != null) {
        if (exclusive || h.exclusive) return null;
        h.count++;
        return new SavedHold(id);
      }
      Files.createDirectories(savedDir);
      FileChannel ch = FileChannel.open(savedDir.resolve(id + ".lock"), StandardOpenOption.CREATE, StandardOpenOption.READ,
          StandardOpenOption.WRITE);
      FileLock l;
      try {
        l = ch.tryLock(0, Long.MAX_VALUE, !exclusive);
      } catch (IOException | RuntimeException e) {
        ch.close();  // no other channel of this process is on the file (none in holds): closing it releases nothing else
        throw e;
      }
      if (l == null) {
        ch.close();
        return null;
      }
      holds.put(id, new Held(ch, exclusive));
      return new SavedHold(id);
    }
  }

  /** One per saved session: copies of it are read one at a time (each takes its slot's `.lock`). */
  private final Map<String, Object> copying = new java.util.concurrent.ConcurrentHashMap<>();

  Object copyMonitor(String id) {
    return copying.computeIfAbsent(id, k -> new Object());
  }

  /**
   * Erases a saved session: its slots (none may be open: `run` holds the session's lock and its slot's), then its
   * record. Null when it is gone, else why it was not.
   */
  String forget(Map<String, Object> rec) {
    String sid = String.valueOf(rec.get("id"));
    if (!sid.matches("[0-9a-f]{12}")) return "not a saved session";
    try (SavedHold own = hold(sid, true)) {
      if (own == null) return "it is open (apksim beam run, or a tab): quit it first";
      if (!Files.exists(savedDir.resolve(sid + ".json"))) {  // erased since the record was read (another delete, the sweep)
        Files.deleteIfExists(savedDir.resolve(sid + ".lock"));
        return null;
      }
      String why = forgetLocked(rec);
      if (why == null) Files.deleteIfExists(savedDir.resolve(sid + ".lock"));
      return why;
    } catch (IOException e) {
      return e.toString();
    }
  }

  /** The result of {@link #forgetAll}: what was erased and what was skipped, each with the reason. */
  record Forgotten(List<Map<String, Object>> erased, List<String[]> skipped) {}

  /**
   * Erases every saved session `match` accepts (issue 382), skipping those that are open, and tells the catalog each
   * one's build is no longer held by it (the `keep-days` hold starts).
   */
  Forgotten forgetAll(Predicate<Map<String, Object>> match, Catalog catalog) {
    List<Map<String, Object>> erased = new ArrayList<>();
    List<String[]> skipped = new ArrayList<>();
    for (Map<String, Object> r : saved()) {
      if (!match.test(r)) continue;
      String why = forget(r);
      if (why == null) {
        erased.add(r);
        if (r.get("sha256") instanceof String h) catalog.released(h);
      } else {
        skipped.add(new String[] {String.valueOf(r.get("id")), String.valueOf(r.getOrDefault("app", "?")), why});
      }
    }
    return new Forgotten(erased, skipped);
  }

  private String forgetLocked(Map<String, Object> rec) {
    try {
      List<Path> all = slots(rec);
      List<FileChannel> open = new ArrayList<>();
      try {
        for (Path p : all) {
          if (p.getFileName().toString().endsWith(".device")) continue;
          FileChannel ch = FileChannel.open(p.resolve(".lock"), StandardOpenOption.CREATE, StandardOpenOption.WRITE);
          open.add(ch);
          FileLock l;
          try {
            l = ch.tryLock();
          } catch (OverlappingFileLockException e) {
            l = null;
          }
          if (l == null) return "it is open (apksim beam run): quit it first";
        }
        for (Path p : all) SlotPack.deleteTree(p);  // never through a link
      } finally {
        for (FileChannel ch : open) ch.close();
      }
      Files.deleteIfExists(savedDir.resolve(rec.get("id") + ".json"));
      return null;
    } catch (IOException | RuntimeException e) {
      return e.toString();
    }
  }

  // ---------------------------------------------------------------- the sweep

  /**
   * Forgets saved sessions unused for `keep-saved-days`, then deletes builds nothing keeps once `keep-days` have
   * passed since their last session ended, each with its apksim cache entry. `inUse` names the builds a running
   * session or a live grant holds. Synchronized: the timer, session ends and starts all call it.
   */
  synchronized void sweep(Catalog catalog, Predicate<String> inUse) {
    Config c = config;
    long now = System.currentTimeMillis();
    if (c.keepSavedDays() >= 0) {
      for (Map<String, Object> r : saved()) {
        long last = r.get("lastUsed") instanceof Number n ? n.longValue() : 0;
        if (now - last < c.keepSavedDays() * DAY_MS) continue;
        String why = forget(r);
        if (why == null) {
          System.err.printf("[beam] forgot saved session %s (%s): unused for %s days%n", r.get("id"), r.get("app"), num(c.keepSavedDays()));
          if (r.get("sha256") instanceof String h) catalog.released(h);
        }
      }
    }
    sweepBuilds(catalog, inUse, (long) (c.keepDays() * DAY_MS));
  }

  /** Re-read the holds after expiry or a filtered forget. Only the regular sweep expires saved sessions. */
  private void sweepBuilds(Catalog catalog, Predicate<String> inUse, long keepBuildMillis) {
    Set<String> saved = savedBuilds();
    List<String> gone = catalog.sweepBuilds(sha -> saved.contains(sha) || inUse.test(sha), keepBuildMillis, GRACE_MS);
    for (String name : gone) {
      try {
        boolean all = ApkCache.remove(cacheRoot, name);
        System.err.printf("[beam] deleted build %s%s%n", name.substring(0, 12), all ? " and its cache entry" : " (its cache entry is in use: later)");
      } catch (IOException e) {
        System.err.println("[beam] could not remove the cache entry of " + name + ": " + e);
      }
    }
    // The agent's own per-build caches (translated classes, BeamStore's sibling Serve.beamCache) of builds now gone, and
    // out folders of beamed instances that have exited (a session's end moves them; one that ended the agent leaves them).
    Path cacheDir = beamDir.resolve("cache");
    if (Files.isDirectory(cacheDir)) {
      try (DirectoryStream<Path> d = Files.newDirectoryStream(cacheDir)) {
        for (Path p : d) {
          String n = p.getFileName().toString();
          if (n.matches("[0-9a-f]{64}") && !catalog.hasBuild(n)) deleteTree(p);
        }
      } catch (IOException e) {
        // the next sweep
      }
    }
    // What a session's end took from an instance and left (the agent ended meanwhile): not one being read now.
    Path importDir = beamDir.resolve("import");
    if (Files.isDirectory(importDir)) {
      long now = System.currentTimeMillis();
      try (DirectoryStream<Path> d = Files.newDirectoryStream(importDir)) {
        for (Path p : d) {
          if (Files.getLastModifiedTime(p, java.nio.file.LinkOption.NOFOLLOW_LINKS).toMillis() < now - 3_600_000L) deleteTree(p);
        }
      } catch (IOException e) {
        // the next sweep
      }
    }
    Path outDir = beamDir.resolve("out");
    if (Files.isDirectory(outDir)) {
      try (DirectoryStream<Path> d = Files.newDirectoryStream(outDir)) {
        for (Path p : d) {
          String n = p.getFileName().toString();
          if (!n.matches("\\d{1,10}")) continue;
          boolean alive = ProcessHandle.of(Long.parseLong(n)).map(ProcessHandle::isAlive).orElse(false);
          if (!alive) deleteTree(p);
        }
      } catch (IOException e) {
        // the next sweep
      }
    }
    // A cache entry an earlier sweep left (in use then) whose build is gone: named by a build's hash, which no other
    // launch's file is but a serve upload of the same build (`STATE/serve/uploads`), whose entry stays.
    try (DirectoryStream<Path> d = Files.newDirectoryStream(cacheRoot, "*.apk-*")) {
      for (Path p : d) {
        String n = p.getFileName().toString();
        if (!n.matches("[0-9a-f]{64}\\.apk-[0-9a-f]{16}")) continue;
        String sha = n.substring(0, 64);
        if (catalog.hasBuild(sha) || Files.exists(state.resolve("serve/uploads").resolve(sha + ".apk"))) continue;
        ApkCache.remove(cacheRoot, n.substring(0, 68));
      }
    } catch (IOException e) {
      // the next sweep
    }
  }

  /** Deletes a folder and what is in it, never through a link at any level (SlotPack.deleteTree). Best effort. */
  static void deleteTree(Path dir) {
    if (!Files.exists(dir, java.nio.file.LinkOption.NOFOLLOW_LINKS)) return;  // nothing there yet (a build's first cache entry)
    SlotPack.deleteTree(dir);
  }

  // ---------------------------------------------------------------- apksim beam saved|run|forget|config|sweep

  private static final DateTimeFormatter WHEN = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm").withZone(ZoneId.systemDefault());

  /** The command line's subcommands (`trust` is {@link Beam#trustCommand}). Returns the exit code. */
  static int command(Path root, Path state, Path launcher, String cmd, List<String> args) throws IOException, InterruptedException {
    BeamStore store = new BeamStore(state);
    Catalog catalog = new Catalog(List.of(), state, "beam", Long.MAX_VALUE);
    switch (cmd) {
      case "saved" -> {
        List<Map<String, Object>> all = store.saved();
        if (all.isEmpty()) {
          System.out.println("no saved sessions (\"Keep on this Mac\" in the page saves one; apksim beam config save-sessions on saves every one)");
          return 0;
        }
        System.out.printf("%-12s  %-24s  %-32s  %-16s  %8s  %s%n", "ID", "APP", "SITE", "SAVED", "DATA", "BUILD");
        for (Map<String, Object> r : all) {
          long when = r.get("saved") instanceof Number n ? n.longValue() : 0;
          String sha = r.get("sha256") instanceof String h ? h : "";
          System.out.printf("%-12s  %-24s  %-32s  %-16s  %6.1f MB  %s%n", r.get("id"), r.getOrDefault("app", "?"),
              r.getOrDefault("site", "?"), WHEN.format(Instant.ofEpochMilli(when)), store.size(r) / 1048576.0,
              catalog.hasBuild(sha) ? "here" : "gone (beam it again to bring it back)");
        }
        return 0;
      }
      case "run" -> {
        if (args.isEmpty()) return usage();
        Map<String, Object> r = store.saved(args.get(0));
        if (r == null) {
          System.err.println("apksim beam run: no saved session " + args.get(0) + " (apksim beam saved lists them)");
          return 1;
        }
        String sha = r.get("sha256") instanceof String h ? h : "";
        if (!catalog.hasBuild(sha)) {
          System.err.println("apksim beam run: the build of " + r.get("id") + " (" + r.get("app") + ") is no longer on this Mac;"
              + " running it again from " + r.getOrDefault("site", "its site") + " in the browser brings it back, data kept");
          return 1;
        }
        List<String> cmdLine = new ArrayList<>(List.of(launcher.toString(), "--data-slots", "k" + r.get("id"), "--no-autofill"));
        List<String> launch = new ArrayList<>();
        if (r.get("launch") instanceof List<?> l) for (Object o : l) launch.add(String.valueOf(o));
        // Checked again (the record is a file anyone here could edit). First the app's own options (its --device was its
        // default: the session's device is recorded), then what the session ended with (device, appearance, locale,
        // font scale, as its tab last set them), then options given here, which win.
        // A skin it was started with that this Mac no longer has is dropped rather than refusing the run (issue 246).
        for (int i = launch.size() - 2; i >= 0; i--) {
          if (launch.get(i).equals("--skin") && Serve.skin(launch.get(i + 1)) == null) {
            launch.remove(i + 1);
            launch.remove(i);
          }
        }
        List<String> own = Catalog.launchOptions(launch);
        // `--skin NAME` given here without --device: the skin's device, as a launch takes it, not the recorded one.
        List<String> given = args.subList(1, args.size());
        // `--skin off` only takes the frame away: the recorded device stays.
        int gs = given.lastIndexOf("--skin");
        boolean skinDevice = gs >= 0 && gs + 1 < given.size() && !given.get(gs + 1).equals("off") && !given.contains("--device");
        // The device it runs on: given here, else the given skin's, else the recorded one, else the app's own. The app's
        // own --device-kind (a skin's, from Serve.skinAsDevice, or its author's) goes with its own --device only: a
        // tablet given here is not made a watch. A --device-kind given here comes last and wins.
        int od = own.lastIndexOf("--device"), gd = given.lastIndexOf("--device");
        String ownDevice = od >= 0 && od + 1 < own.size() ? own.get(od + 1) : null;
        // A skin given here (with or without --device): on its own device it decides the kind, as a launch's does.
        dev.apksim.skin.Skin givenSkin = gs >= 0 && gs + 1 < given.size() && !given.get(gs + 1).equals("off") ? Serve.skin(given.get(gs + 1)) : null;
        String runDevice = gd >= 0 && gd + 1 < given.size() ? given.get(gd + 1)
            : skinDevice ? (givenSkin != null ? givenSkin.device : "")
            : r.get("device") instanceof String d ? d : ownDevice;
        // The kind the session ran with on its recorded device, when it runs on that device again: it replaces the app's
        // own (the session's skin may have decided another), before what is given here.
        String recKind = r.get("device") instanceof String d && d.equals(runDevice) && r.get("kind") instanceof String k
            && List.of("phone", "foldable", "tablet", "desktop", "tv", "watch").contains(k) ? k : null;
        boolean ownKind = !skinDevice && recKind == null && !(givenSkin != null && givenSkin.device.equals(runDevice))
            && (runDevice == null || runDevice.equals(ownDevice));
        for (int i = 0; i < own.size(); i++) {
          if (own.get(i).equals("--device-kind") && !ownKind) i++;
          else if (own.get(i).equals("--device") && (r.get("device") instanceof String || skinDevice)) i++;
          else if (own.get(i).equals("--skin") && given.contains("--skin")) i++;
          else cmdLine.add(own.get(i));
        }
        if (r.get("device") instanceof String d && !skinDevice) cmdLine.addAll(List.of("--device", d));
        if (recKind != null && !(givenSkin != null && givenSkin.device.equals(runDevice))) cmdLine.addAll(List.of("--device-kind", recKind));
        if (r.get("appearance") instanceof String a && (a.equals("dark") || a.equals("light"))) cmdLine.addAll(List.of("--appearance", a));
        if (r.get("locale") instanceof String l && l.matches("[a-z]{2,3}(-[A-Z]{2})?")) cmdLine.addAll(List.of("--locale", l));
        if (r.get("fontscale") instanceof String f && f.matches("[0-2](\\.\\d{1,2})?")) cmdLine.addAll(List.of("--font-scale", f));
        if (r.get("permissions") instanceof String p && (p.equals("grant") || p.equals("deny"))) cmdLine.addAll(List.of("--permissions", p));
        cmdLine.addAll(args.subList(1, args.size()));
        // As a tab's session got it (issue 171): the record keeps the app's own options, not what the agent added.
        SharedDataLibs.addFlag(cmdLine, catalog.buildFile(sha), sha, String.valueOf(r.get("app")), System.err::println);
        cmdLine.add(catalog.buildFile(sha).toString());
        // Held (shared: runs of one session side by side) until the launch ends: forget and the expiry sweep take it
        // exclusively, so neither erases a session that is open or opening.
        try (SavedHold held = store.hold(String.valueOf(r.get("id")), false)) {
          if (held == null) {
            System.err.println("apksim beam run: " + r.get("id") + " is busy (being forgotten, or a tab's session is being put back into it): try again");
            return 1;
          }
          store.used(String.valueOf(r.get("id")));
          // Held shared until it ends, so a tab's write-back (exclusive) cannot happen meanwhile; marked, so one whose
          // copy was made before this does not overwrite what this run writes.
          store.changing(String.valueOf(r.get("id")));
          int code = new ProcessBuilder(cmdLine).inheritIO().start().waitFor();
          store.used(String.valueOf(r.get("id")));
          store.changing(String.valueOf(r.get("id")));  // again at its end: a copy made while it started is refused too
          return code;
        }
      }
      case "to-device" -> {
        return DeviceHandoff.command(store, catalog, args);
      }
      case "device-proxy" -> {
        // Issue 707: devices whose proxy setting a session's inspector holds, and those of sessions that are gone put back.
        Path dir = state.resolve("beam").resolve("device-proxy");
        List<DeviceProxyGuard.Marker> all = DeviceProxyGuard.markers(dir);
        if (all.isEmpty()) {
          System.out.println("no device's proxy setting is held by a session's network inspector");
          return 0;
        }
        for (DeviceProxyGuard.Marker m : all) {
          System.out.printf("%s: proxy %s (it was %s), %s%n", m.serial(), m.ours(), m.was(), m.ownerAlive() ? "its session runs (pid " + m.pid() + ")" : "its session is gone");
        }
        int waiting = DeviceProxyGuard.recover(dir);
        for (DeviceProxyGuard.Marker m : all) {
          if (!m.ownerAlive() && !Files.exists(DeviceProxyGuard.file(dir, m.serial()))) System.out.println(m.serial() + ": put back to " + m.was());
        }
        if (waiting > 0) {
          System.out.println(waiting + " not attached now: attach the device and run this again (the agent does it by itself while it runs), or on the device's own"
              + " shell: settings put global http_proxy :0");
          return 1;
        }
        return 0;
      }
      case "forget" -> {
        if (!args.isEmpty() && args.get(0).equals("--all")) return forgetAllCommand(store, catalog, args.subList(1, args.size()));
        if (args.size() != 1) return usage();
        Map<String, Object> r = store.saved(args.get(0));
        if (r == null) {
          System.err.println("apksim beam forget: no saved session " + args.get(0));
          return 1;
        }
        String why = store.forget(r);
        if (why != null) {
          System.err.println("apksim beam forget: " + why);
          return 1;
        }
        if (r.get("sha256") instanceof String h) catalog.released(h);
        System.out.println("forgot " + r.get("id") + " (" + r.get("app") + "); its build is kept "
            + num(store.config.keepDays()) + " days from now unless another session uses it");
        return 0;
      }
      case "config" -> {
        Config c = store.config;
        Beam beam = new Beam(state);
        boolean changed = false;
        for (int i = 0; i < args.size(); i += 2) {
          String k = args.get(i), v = i + 1 < args.size() ? args.get(i + 1) : null;
          switch (k) {
            // Issue 177: where the agent may download a build a page names (`source`), read at every start (no restart).
            case "allow-download", "disallow-download" -> {
              String p = Beam.downloadPrefix(v);
              if (p == null) {
                System.err.println("apksim beam config " + k + ": takes a URL prefix such as https://artifacts.example.com/builds/"
                    + " (https; http only on 127.0.0.1 or localhost; no user, query or fragment)");
                return 2;
              }
              beam.setDownload(p, k.equals("allow-download"));
              System.out.println((k.equals("allow-download") ? "downloads allowed from " : "downloads no longer allowed from ") + p);
            }
            // Issue 429: the addresses a start's --network-host may point a host at (read at every start).
            case "allow-host", "disallow-host" -> {
              if (HostAllow.parse(v) == null) {
                System.err.println("apksim beam config " + k + ": takes ADDR[:PORT] (a host name, an IPv4 address or [IPV6], and a port of 1 to 65535)");
                return 2;
              }
              beam.setHost(v, k.equals("allow-host"));
              System.out.println((k.equals("allow-host") ? "apps may be pointed at " : "apps may no longer be pointed at ") + HostAllow.parse(v));
            }
            // Issue 743: an environment variable every beamed app gets (an SDK's switch: BUDDY_SONAR_DISABLED=true keeps
            // Flipper from retrying a desktop app that is not there), `env NAME=` or `unset-env NAME` to remove one,
            // `env none` for none. Read at each session's start (no restart).
            case "env", "unset-env" -> {
              if (v == null) return usage();
              if (k.equals("env") && v.equals("none")) {
                BeamEnv.set(state, null, null, true);
                System.out.println("no environment variables for beamed apps");
                break;
              }
              int eq = v.indexOf('=');
              String name = k.equals("unset-env") ? v : eq < 0 ? null : v.substring(0, eq);
              String value = k.equals("unset-env") || eq < 0 || eq == v.length() - 1 ? null : v.substring(eq + 1);
              if (name == null) {
                System.err.println("apksim beam config env: takes NAME=VALUE (NAME= removes it), or none");
                return 2;
              }
              String why = BeamEnv.refuse(name);
              if (why == null && value != null) why = BeamEnv.refuseValue(value);
              if (why == null && value != null && !BeamEnv.read(state).containsKey(name) && BeamEnv.read(state).size() >= BeamEnv.MAX_VARS) {
                why = "at most " + BeamEnv.MAX_VARS + " variables";
              }
              if (why != null) {
                System.err.println("apksim beam config " + k + ": " + why);
                return 2;
              }
              BeamEnv.set(state, name, value, false);
              System.out.println(value != null ? "beamed apps get " + name + "=" + value : "beamed apps no longer get " + name);
            }
            case "keep-days" -> {
              Double d = days(v, false);
              if (d == null) return usage();
              c = new Config(d, c.saveSessions(), c.keepSavedDays(), c.rec(), c.inspectNetwork(), c.allowAdb(), c.forwardAllow(), c.allowLoopback(), c.max(), c.devices(), c.devicesInspect(), c.switchVersion());
              changed = true;
            }
            case "save-sessions" -> {
              Boolean b = onOff(v);
              if (b == null) return usage();
              c = new Config(c.keepDays(), b, c.keepSavedDays(), c.rec(), c.inspectNetwork(), c.allowAdb(), c.forwardAllow(), c.allowLoopback(), c.max(), c.devices(), c.devicesInspect(), c.switchVersion());
              changed = true;
            }
            case "keep-saved-days" -> {
              Double d = days(v, true);
              if (d == null) return usage();
              c = new Config(c.keepDays(), c.saveSessions(), d, c.rec(), c.inspectNetwork(), c.allowAdb(), c.forwardAllow(), c.allowLoopback(), c.max(), c.devices(), c.devicesInspect(), c.switchVersion());
              changed = true;
            }
            case "inspect-network" -> {
              String mode = v == null ? null : switch (v) {
                case "on", "true" -> "on";
                case "off", "false" -> "off";
                case "optional" -> "optional";
                default -> null;
              };
              if (mode == null) return usage();
              c = c.withInspect(mode);
              changed = true;
            }
            // Issue 397: a start may ask for an adb device on this Mac's loopback ("adb": true), and a page's `shell`
            // message runs the whole adb shell in its session, not only am start, am broadcast and settings.
            case "allow-adb" -> {
              Boolean b = onOff(v);
              if (b == null) return usage();
              c = c.withAdb(b);
              changed = true;
            }
            // Issue 626: a trusted site's page may list this Mac's adb devices and mirror and drive one in a session.
            case "devices" -> {
              Boolean b = onOff(v);
              if (b == null) return usage();
              c = c.withDevices(b);
              changed = true;
            }
            // Issue 707: a device session may run the network inspector (the device's proxy setting is changed meanwhile).
            case "devices-inspect" -> {
              Boolean b = onOff(v);
              if (b == null) return usage();
              c = c.withDevicesInspect(b);
              changed = true;
            }
            // Issue 768: when a version switch a page asked for (and the owner confirmed) happens; `off`: no page may ask.
            case "switch-version" -> {
              if (v == null || !VersionSwitch.WHEN.contains(v)) return usage();
              c = c.withSwitchVersion(v);
              changed = true;
            }
            // Issue 426: where a session's forward rules (a page's `inspect rule add ... forward`) may send the app's requests.
            // This agent sends them, so a loopback target (a backend on this Mac) works without opening the app's sandbox.
            case "forward-allow", "forward-disallow" -> {
              if (v == null) return usage();
              List<String> now = new ArrayList<>(c.forwardAllow());
              if (k.equals("forward-allow") && v.equals("none")) {
                now.clear();
              } else {
                try {
                  new ForwardAllow().add(v);
                } catch (IllegalArgumentException e) {
                  System.err.println("apksim beam config " + k + ": " + e.getMessage());
                  return 2;
                }
                if (k.equals("forward-allow")) {
                  if (!now.contains(v)) now.add(v);
                } else if (!now.remove(v)) {
                  System.err.println("apksim beam config forward-disallow: " + v + " is not in the list (as written: " + (now.isEmpty() ? "none" : String.join(" ", now)) + ")");
                  return 2;
                }
              }
              c = c.withForwardAllow(now);
              changed = true;
            }
            // Issue 428: named loopback ports a beamed app may connect to (a backend run on this Mac), `off` for none.
            // Opened in the sandbox profile of each instance started after this; never the agent's port.
            case "allow-loopback" -> {
              String ps = ports(v);
              if (ps == null) {
                System.err.println("apksim beam config allow-loopback: takes ports 1-65535 separated by commas (at most " + LOOPBACK_MAX + ") or off");
                return 2;
              }
              int ap = store.agentPort();
              if (ap > 0 && Arrays.asList(ps.split(",")).contains(String.valueOf(ap))) {
                System.err.println("apksim beam config allow-loopback: " + ap + " is the running agent's own port, which no app may reach");
                return 2;
              }
              c = c.withLoopback(ps);
              changed = true;
            }
            // Issue 569: the sessions the agent runs at once, read at its start (`apksim beam install --max N` writes the same).
            case "max" -> {
              Integer n = maxValue(v);
              if (n == null) {
                System.err.println("apksim beam config max: takes a number of sessions from 1 to " + MAX_LIMIT);
                return 2;
              }
              c = c.withMax(n);
              changed = true;
            }
            case "rec" -> {
              String r = recSetting(v);
              if (r == null) return usage();
              c = c.withRec(r);
              changed = true;
            }
            default -> {
              return usage();
            }
          }
        }
        if (changed) store.writeConfig(c);
        System.out.println(c.describe() + (changed && store.agentPort() >= 0 ? "  (the running agent reads it at its next start)" : ""));
        List<String> dl = beam.downloads();
        List<String> hosts = beam.hosts();
        System.out.println("network hosts: " + (hosts.isEmpty() ? "none (a start's --network-host is refused)" : String.join(", ", hosts)));
        System.out.println("downloads from: " + (dl.isEmpty() ? "none (the agent fetches builds only from the page's own server)" : String.join(", ", dl)));
        System.out.println("environment: " + BeamEnv.describe(BeamEnv.read(state)));
        return 0;
      }
      case "status" -> {
        // What the agent is doing, what it lets in, and what it keeps.
        int port = store.agentPort();
        if (port > 0) {
          try {
            java.net.http.HttpResponse<String> r = java.net.http.HttpClient.newHttpClient().send(
                java.net.http.HttpRequest.newBuilder(java.net.URI.create("http://127.0.0.1:" + port + "/beam/status"))
                    .timeout(java.time.Duration.ofSeconds(5)).build(), java.net.http.HttpResponse.BodyHandlers.ofString());
            if (r.statusCode() == 200 && Json.parse(r.body()) instanceof Map<?, ?> st) {
              List<?> ss = st.get("sessions") instanceof List<?> l ? l : List.of();
              System.out.printf("agent: running on 127.0.0.1:%d, %d of %d sessions%n", port, ss.size(), whole(st.get("max")));
              for (Object o : ss) {
                if (o instanceof Map<?, ?> x) System.out.printf("  %s  %-24s from %-32s %s%s, pid %d, idle %d s%n", x.get("id"), x.get("app"),
                    x.get("site"), x.get("device"), Boolean.TRUE.equals(x.get("keep")) ? ", kept when it ends" : "", whole(x.get("pid")), whole(x.get("idleS")));
              }
            } else {
              System.out.println("agent: running (port " + port + "), status unavailable (" + r.statusCode() + ")");
            }
          } catch (IOException e) {
            System.out.println("agent: holds its lock (port " + port + ") but does not answer: " + e.getMessage());
          }
        } else {
          System.out.println(port == 0 ? "agent: a sweep is running" : port == -2 ? "agent: exiting, idle (launchd starts it again for the next page)"
              : "agent: not running (apksim beam starts it)");
        }
        Map<String, String> trust = new Beam(state).trust();
        List<String> always = trust.entrySet().stream().filter(e -> e.getValue().equals("always")).map(Map.Entry::getKey).toList();
        List<String> never = trust.entrySet().stream().filter(e -> e.getValue().equals("never")).map(Map.Entry::getKey).toList();
        System.out.println("sites allowed: " + (always.isEmpty() ? "none" : String.join(", ", always))
            + (never.isEmpty() ? "" : "; refused: " + String.join(", ", never)));
        List<String> dl = new Beam(state).downloads();
        if (!dl.isEmpty()) System.out.println("downloads from: " + String.join(", ", dl));
        List<String> nh = new Beam(state).hosts();
        if (!nh.isEmpty()) System.out.println("network hosts: " + String.join(", ", nh));
        Map<String, String> env = BeamEnv.read(state);
        if (!env.isEmpty()) System.out.println("environment: " + BeamEnv.describe(env));
        long bytes = 0;
        int builds = 0;
        Path uploads = state.resolve("beam/uploads");
        if (Files.isDirectory(uploads)) {
          try (DirectoryStream<Path> d = Files.newDirectoryStream(uploads, "*.apk")) {
            for (Path p : d) {
              builds++;
              bytes += Files.size(p);
            }
          }
        }
        System.out.printf("builds: %d (%.1f MB), held %s days after their last session%n", builds, bytes / 1048576.0, num(store.config.keepDays()));
        System.out.println("saved sessions: " + store.saved().size() + (store.saved().isEmpty() ? "" : " (apksim beam saved)"));
        System.out.println("keeps: " + store.config.describe());
        System.out.println(BeamLaunchd.state());
        return 0;
      }
      case "stop" -> {
        // Ends the running agent (launchd starts the current release again at the next page's request).
        int port = store.agentPort();
        if (port <= 0) {
          System.out.println(port == -1 ? "agent: not running" : "agent: " + (port == 0 ? "a sweep is running" : "already exiting"));
          return 0;
        }
        try {
          java.net.http.HttpResponse<String> r = java.net.http.HttpClient.newHttpClient().send(
              java.net.http.HttpRequest.newBuilder(java.net.URI.create("http://127.0.0.1:" + port + "/beam/stop"
                  + (args.contains("--force") ? "?force=1" : ""))).timeout(java.time.Duration.ofSeconds(5))
                  .POST(java.net.http.HttpRequest.BodyPublishers.noBody()).build(), java.net.http.HttpResponse.BodyHandlers.ofString());
          System.out.println(r.statusCode() == 200 ? "agent: stopping" : "agent: not stopped: " + r.body().strip());
          return r.statusCode() == 200 ? 0 : 1;
        } catch (IOException | InterruptedException e) {
          System.out.println("agent: holds its lock (port " + port + ") but does not answer: " + e.getMessage());
          return 1;
        }
      }
      case "sweep" -> {
        int port = store.agentPort();
        if (port >= 0) {
          System.out.println("the agent" + (port > 0 ? " on port " + port : "") + " is running and sweeps by itself");
          return 0;
        }
        if (!store.lockAgent(0)) {
          System.out.println("an agent just started: it sweeps by itself");
          return 0;
        }
        store.sweep(catalog, sha -> false);
        return 0;
      }
      default -> {
        return usage();
      }
    }
  }

  /** `apksim beam forget --all [--site ORIGIN] [--app PREFIX] [--builds]` (issue 382). */
  private static int forgetAllCommand(BeamStore store, Catalog catalog, List<String> args) throws IOException {
    String site = null, app = null;
    boolean builds = false;
    for (int i = 0; i < args.size(); i++) {
      switch (args.get(i)) {
        case "--site" -> {
          if (++i >= args.size()) return usage();
          site = args.get(i);
        }
        case "--app" -> {
          if (++i >= args.size()) return usage();
          app = args.get(i);
        }
        case "--builds" -> builds = true;
        default -> {
          return usage();
        }
      }
    }
    String fs = site, fa = app;
    if (builds) {
      // A running agent knows which builds its sessions use; without it nothing does.
      int port = store.agentPort();
      if (port >= 0) {
        System.err.println("apksim beam forget --all --builds: the agent is running" + (port > 0 ? " (port " + port + ")" : "")
            + " and knows which builds its sessions use: run `apksim beam stop` first, or leave out --builds (its sweep removes them after keep-days)");
        return 1;
      }
      if (!store.lockAgent(0)) {
        System.err.println("apksim beam forget --all --builds: an agent just started: leave out --builds");
        return 1;
      }
    }
    Forgotten f = store.forgetAll(r -> (fs == null || fs.equals(r.get("site")))
        && (fa == null || String.valueOf(r.getOrDefault("app", "")).startsWith(fa)), catalog);
    for (Map<String, Object> r : f.erased()) System.out.println("forgot " + r.get("id") + " (" + r.getOrDefault("app", "?") + ")");
    for (String[] s : f.skipped()) System.out.println("skipped " + s[0] + " (" + s[1] + "): " + s[2]);
    if (f.erased().isEmpty() && f.skipped().isEmpty()) System.out.println("nothing matched (--site takes the origin as `apksim beam saved` shows it)");
    System.out.println(f.erased().size() + " erased, " + f.skipped().size() + " skipped"
        + (!builds && !f.erased().isEmpty() ? "; their builds are kept " + num(store.config.keepDays()) + " days from now unless another session uses them" : ""));
    if (builds) {
      store.sweepBuilds(catalog, sha -> false, 0);
      System.out.println("builds no saved session keeps were removed");
    }
    return f.skipped().isEmpty() ? 0 : 1;
  }

  static final String USAGE = """
      usage: apksim beam saved                  the sessions kept on this Mac
             apksim beam run ID [OPTIONS]       opens one in apksim's window, with the data it left
             apksim beam to-device ID [-s SERIAL] [--data] [--settings KEYS|all] [--install replace|skip] [--yes] [--dry-run]
                                                moves one onto an attached adb device (docs/beam.md "Moving a session to a device")
             apksim beam device-proxy           devices whose proxy setting a device session's network inspector holds; puts back those
                                                whose session is gone (the agent does so by itself; docs/beam.md "The inspector on a device")
             apksim beam forget ID              erases one (its build then gets the keep-days hold)
             apksim beam forget --all [--site ORIGIN] [--app PREFIX] [--builds]
                                                erases every saved session (of one site, or whose app starts with PREFIX); one a tab has
                                                open is skipped; --builds (agent stopped) also removes, now, the builds nothing keeps
             apksim beam config [max N] [keep-days N] [save-sessions on|off] [keep-saved-days N|never] [rec input|all|off|CHANNELS]
                                [inspect-network on|optional|off]   (a trusted page sees the app's HTTP(S) traffic: of every session, or only of a start that asks)
                                [allow-adb on|off]   (every trusted site's page may ask for an adb device on this Mac's loopback and run any adb shell command in its session)
                                [devices on|off]   (every trusted site's page may list this Mac's adb devices and mirror and drive one in a session: issue 626)
                                [devices-inspect on|off]   (a device session may run the network inspector: the device's proxy setting points at this Mac while it runs and is put back when it ends, and every app on the device goes through it: issue 707)
                                [switch-version before|after|off]   (a trusted site may ask to switch apksim's version, confirmed on this Mac each time: before the next session, after the ones running have ended, or never)
                                [forward-allow URL_PREFIX|none] [forward-disallow URL_PREFIX]   (where a page's forward rules may send the app's requests: http://127.0.0.1:PORT/api for a backend on this Mac)
                                [allow-loopback PORT[,PORT...]|off]   (every trusted site's app may connect to these ports on this Mac's loopback, e.g. a backend run here; never the agent's or an instance's own)
                                [allow-download URL] [disallow-download URL]   (where it may fetch a build a page names)
                                [allow-host ADDR[:PORT]] [disallow-host ADDR[:PORT]]   (where a start's --network-host may point a host)
                                [env NAME=VALUE|NAME=|none] [unset-env NAME]   (an environment variable every beamed app gets, e.g. BUDDY_SONAR_DISABLED=true)
             apksim beam stop [--force]         ends the running agent (not while sessions run, unless --force); launchd starts it again
             apksim beam sweep                  deletes what is past its time now (the agent does it by itself)
             apksim beam status                 what the agent runs, the sites it lets in, what it keeps
             apksim beam install [--trust ORIGIN]... | uninstall    let pages start the agent through launchd (or not)""";

  private static int usage() {
    System.err.println(USAGE);
    return 2;
  }
}
