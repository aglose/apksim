package dev.apksim.serve;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.attribute.FileTime;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.function.BooleanSupplier;
import java.util.function.Consumer;
import java.util.function.LongConsumer;

/**
 * The APKs a session can run: the configured ones (`--apps`: folders of APKs, or files listing a path or https URL per
 * line, optionally followed by a name and ` -- ` launch options), uploads, and apps added by URL at run time
 * (`POST /api/apps`). An upload or added app is stored once by content hash (identical ones share apksim's per-APK
 * caches) and reached through an id of its own, random and listed nowhere.
 */
final class Catalog {
  /** `launch`: launch options of this app's own (checked by {@link #launchOptions}), put before the APK. */
  record App(String id, String name, Path path, String url, boolean uploaded, List<String> launch) {}

  /**
   * The launch options an app may carry (catalog lines, URL adds): what an app needs to start (an activity, Build
   * fields, Settings seeds, features...). Never options that read or write files, open ports or change the JVM
   * (`--jvm`, `--network record`, `--adb`, `--no-sandbox`, ...). Each takes one value, except the flags below.
   * Other surfaces' lists differ (the MCP server's, the beam agent's own additions): scripts/launch-options.tsv, checked
   * by scripts/check-launch-options.py, records each option for each surface.
   */
  static final Set<String> LAUNCH_OPTIONS = Set.of("--activity", "--build", "--setting", "--prop", "--feature", "--timezone",
      "--clock", "--cutout", "--anim-scale", "--serial", "--bluetooth", "--status-bar", "--nav-bar", "--max-fps", "--video",
      "--audio", "--biometrics", "--camera", "--network-profile", "--wifi", "--cellular", "--wifi-signal", "--device", "--rec", "--sdcard-file", "--data-file", "--broadcast", "--skin",
      "--device-kind", "--fold", "--sysfs", "--network-host", "--network-trust", "--engine");
  /**
   * Those of {@link #LAUNCH_OPTIONS} that a server's own list and the people it serves may use, and a page may not ask of
   * the agent. A system property is a device owner's word: debug builds take the address of their backend from one
   * (issue 1627), which a page may only change with a target the Mac's owner allowed (`--network-host`), and a page has
   * no setprop either, without the whole `adb shell`, which that owner allows too ({@code TabShell}).
   */
  static final Set<String> SERVE_ONLY = Set.of("--prop", "--engine");
  /**
   * The addresses a `--network-host` may point at (issue 429): the server's `--network-host-allow` list, or on the agent
   * the Mac's owner's (`apksim beam config allow-host`, read at every check). None by default.
   */
  static volatile java.util.function.Supplier<HostAllow> hostAllowance = HostAllow::new;
  /** On the agent: the loopback ports its owner opened (`apksim beam config allow-loopback`, read at every check). */
  static volatile java.util.function.Supplier<List<Integer>> loopbackAllowance = List::of;
  static final int NETWORK_HOST_MAX = 8;
  /** The most characters of a `--network-trust inline:` value (a certificate chain's DER, base64: a few KB). */
  static final int NETWORK_TRUST_MAX = 12000;
  /**
   * This process is `apksim beam`'s agent: a --skin it does not have is dropped, not refused, since a site's start may
   * name its server's skin (which the page draws) and the error would list the visitor's own skins to any page.
   */
  static volatile boolean agent;
  /** Whether a host-allow address is this Mac's own loopback (localhost, 127/8, ::1), in the spellings a list normalises to. */
  static boolean isLoopback(String addr) {
    return addr.equals("localhost") || addr.matches("127\\.[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}") || addr.equals("::1");
  }

  /** On the agent, for starts that run in the beam sandbox (not `to-device`, which moves a session to an adb device): check loopback targets. */
  static volatile boolean checkLoopback;
  /** `--move-shared-data` only changes how the app's own native libraries are mapped (macOS; a no-op on Linux). */
  /** The launch options and flags as a JSON array, sorted: `/beam/hello`'s `options` (what a start may carry). */
  static String optionsJson() {
    return optionsJson(Set.of());
  }

  static String optionsJson(Set<String> unsupported) {
    java.util.TreeSet<String> all = new java.util.TreeSet<>(LAUNCH_OPTIONS);
    all.addAll(LAUNCH_FLAGS);
    if (agent) all.removeAll(SERVE_ONLY);
    all.removeAll(unsupported);
    StringBuilder b = new StringBuilder("[");
    for (String o : all) b.append(b.length() > 1 ? "," : "").append(Http.q(o));
    return b.append(']').toString();
  }

  static final Set<String> LAUNCH_FLAGS = Set.of("--soft-keyboard", "--move-shared-data", "--no-relaunch-on-exit");

  /** An app being downloaded from a URL added at run time: its id is answered at once, the APK comes later. */
  static final class Download {
    final App app;
    volatile long received;
    volatile long total = -1;
    final CompletableFuture<App> done = new CompletableFuture<>();
    final long started = System.currentTimeMillis();
    /** The download this one shares (same URL and headers), whose progress it shows; null for the one doing the fetch. */
    volatile Download lead;
    /** When the fetch finished, 0 until then (for {@link #REUSE_MILLIS}). */
    volatile long finished;
    /** Sessions waiting on this download in {@link #file}: they launch the app themselves, so no warm-up is queued. */
    final java.util.concurrent.atomic.AtomicInteger waiters = new java.util.concurrent.atomic.AtomicInteger();

    long received() {
      return lead != null ? lead.received() : received;
    }

    long total() {
      return lead != null ? lead.total() : total;
    }

    Download(App app) {
      this.app = app;
    }
  }

  private static final SecureRandom RANDOM = new SecureRandom();
  /** Told of each upload or added app once its APK is stored (the cache warm-up's queue), or null. */
  volatile java.util.function.Consumer<App> onReady;
  /** Publishing an upload (its APK and its id), renewing an id, and sweeping take this, so a sweep never sees half. */
  private final Object uploadsLock = new Object();
  private final Map<String, App> configured = new LinkedHashMap<>();
  private final Path uploads;
  private final Path downloads;
  private final long maxBytes;
  private final Map<String, Download> downloading = new ConcurrentHashMap<>();
  /**
   * The real fetches by source: a hash of the URL and its headers (never the header values themselves), so adds of
   * one APK with different launch options share a fetch in progress, and reuse one that finished in the last
   * {@link #REUSE_MILLIS}. Guarded by itself.
   */
  private final Map<String, Download> sources = new HashMap<>();
  /** How long a finished download of a URL is reused by later adds of it, instead of fetching again. */
  static final long REUSE_MILLIS = 5 * 60_000L;
  /** Downloads running at once (`POST /api/apps`): each holds a connection out and a temporary file. */
  static final int MAX_DOWNLOADS = 4;
  private final java.util.concurrent.Semaphore downloadSlots = new java.util.concurrent.Semaphore(MAX_DOWNLOADS);

  /** Too many downloads are running: try again later (503). */
  static final class Busy extends IOException {
    Busy(String message) {
      super(message);
    }
  }

  /** `home`: the state folder's part for this server, `serve` (apksim serve) or `beam` (the agent, docs/beam.md). */
  Catalog(List<String> sources, Path state, String home, long maxBytes) throws IOException {
    this.uploads = state.resolve(home + "/uploads");
    this.downloads = state.resolve(home + "/downloads");
    this.maxBytes = maxBytes;
    Files.createDirectories(uploads);
    Files.createDirectories(downloads);
    for (String s : sources) {
      Path p = Path.of(s).toAbsolutePath().normalize();
      if (Files.isDirectory(p)) {
        try (DirectoryStream<Path> d = Files.newDirectoryStream(p, "*.apk")) {
          List<Path> apks = new ArrayList<>();
          d.forEach(apks::add);
          apks.sort(null);
          for (Path apk : apks) add(apk.getFileName().toString(), apk, null, List.of());
        }
      } else if (s.endsWith(".apk")) {
        add(p.getFileName().toString(), p, null, List.of());
      } else {
        for (String line : Files.readAllLines(p)) {
          line = line.strip();
          if (line.isEmpty() || line.startsWith("#")) continue;
          // `WHERE [NAME] [-- OPTION VALUE...]`
          List<String> launch = List.of();
          int dashes = (" " + line + " ").indexOf(" -- ");
          if (dashes >= 0) {
            String opts = line.substring(Math.min(line.length(), dashes + 3)).strip();
            line = line.substring(0, Math.max(0, dashes - 1)).strip();
            try {
              launch = launchOptions(opts.isEmpty() ? List.of() : List.of(opts.split("\\s+")));
            } catch (IOException e) {
              throw new IOException(p + ": " + e.getMessage());
            }
          }
          String[] parts = line.split("\\s+", 2);
          String where = parts[0];
          boolean url = where.startsWith("https://") || where.startsWith("http://");
          String name = parts.length > 1 ? parts[1] : where.substring(where.lastIndexOf('/') + 1);
          if (url) add(name, null, where, launch);
          else add(name, p.getParent().resolve(where).normalize(), null, launch);
        }
      }
    }
  }

  private void add(String name, Path path, String url, List<String> launch) {
    String key = (path != null ? path.toString() : url) + (launch.isEmpty() ? "" : " " + String.join(" ", launch));
    String id = "c" + hash(key.getBytes(StandardCharsets.UTF_8)).substring(0, 10);
    configured.put(id, new App(id, name, path, url, false, launch));
  }

  /** The options as given, if every one is allowed ({@link #LAUNCH_OPTIONS}) with a plain value; else the reason. */
  static List<String> launchOptions(List<String> given) throws IOException {
    List<String> out = new ArrayList<>();
    int networkHosts = 0, networkTrusts = 0, seedTotal = 0, seedArgChars = 0, seeds = 0, broadcasts = 0, sysfsSeeds = 0;
    for (int i = 0; i < given.size(); i++) {
      String o = given.get(i);
      if (LAUNCH_FLAGS.contains(o)) {
        out.add(o);
        continue;
      }
      if (!LAUNCH_OPTIONS.contains(o)) {
        throw new IOException("launch option " + o + " is not allowed (allowed: "
            + String.join(" ", new java.util.TreeSet<>(LAUNCH_OPTIONS)) + " " + String.join(" ", LAUNCH_FLAGS) + ")");
      }
      if (agent && SERVE_ONLY.contains(o)) {
        throw new IOException("launch option " + o + " is not allowed from a page: only this Mac's owner sets it (apksim beam run ID " + o + " ...)");
      }
      String v = i + 1 < given.size() ? given.get(++i) : null;
      if (o.equals("--sdcard-file") || o.equals("--data-file")) {
        // Inline contents (text: or base64) for a path under /sdcard or in the app's data: never a host file. Longer than
        // a plain value may be. The two options share the budgets: both travel in the launch's arguments.
        if (v == null || v.length() > dev.apksim.SdcardSeeds.FILE_MAX * 2) throw new IOException(o + " needs PATH=VALUE of at most 64 KB");
        // A line break in an argument would become a second one in the .ref files that persist launch options: base64.
        if (v.chars().anyMatch(c -> c < 0x20 || c == 0x7f)) throw new IOException(o + ": use base64 for contents with line breaks or control characters");
        try {
          seedTotal += (o.equals("--sdcard-file") ? dev.apksim.SdcardSeeds.parse(v) : dev.apksim.DataSeeds.parse(v)).bytes().length;
        } catch (IllegalArgumentException e) {
          throw new IOException(e.getMessage());
        }
        if (seedTotal > dev.apksim.SdcardSeeds.TOTAL_MAX) throw new IOException(o + ": over 72 KB in all");
        // The launcher's own budget counts each seed's arguments (value plus the option and property names) and its count.
        seedArgChars += v.getBytes(StandardCharsets.UTF_8).length + 32;  // bytes: the exec limit counts them
        if (seedArgChars > dev.apksim.SdcardSeeds.ARG_CHARS_MAX || ++seeds > dev.apksim.SdcardSeeds.COUNT_MAX) {
          throw new IOException(o + ": at most " + dev.apksim.SdcardSeeds.COUNT_MAX + " files and 96 KB of arguments in all");
        }
        out.add(o);
        out.add(v);
        continue;
      }
      if (o.equals("--network-trust")) {
        // The certificate itself, never a host file: inline:BASE64 of PEM or DER, one to four certificates.
        if (v == null || !v.startsWith("inline:") || v.length() > NETWORK_TRUST_MAX || !v.matches("inline:[A-Za-z0-9+/]+={0,2}")) {
          throw new IOException("--network-trust takes inline:BASE64 (the certificate's PEM or DER, at most " + NETWORK_TRUST_MAX + " characters), not a file");
        }
        try {
          var certs = java.security.cert.CertificateFactory.getInstance("X.509")
              .generateCertificates(new java.io.ByteArrayInputStream(java.util.Base64.getDecoder().decode(v.substring(7))));
          if (certs.isEmpty() || certs.size() > 4) throw new IOException("--network-trust: one to four certificates");
        } catch (java.security.GeneralSecurityException | IllegalArgumentException e) {
          throw new IOException("--network-trust: not an X.509 certificate (PEM or DER)");
        }
        if (++networkTrusts > 1) throw new IOException("--network-trust: one value");
        out.add(o);
        out.add(v);
        continue;
      }
      // One argument each (no shell is involved), but never something the launcher would read as an option.
      if (v == null || v.isEmpty() || v.startsWith("-") && !v.matches("-?\\d+(\\.\\d+)?") || v.length() > 300
          || v.chars().anyMatch(c -> c < 0x20 || c == 0x7f)) {
        throw new IOException("launch option " + o + " needs a plain value");
      }
      // Beyond --device-size's grammar: on the agent, any device a skin may name (a server skin's, sent with a Mac start);
      // on a server, only its own skins' devices (an app's own --device is otherwise held to that grammar).
      boolean skinDev = agent ? skinDevice(v) : Serve.skins().stream().anyMatch(k -> k.device.equals(v)) && skinDevice(v);
      if (o.equals("--device") && !Session.DEVICES.contains(v) && deviceSize(v) == null && !skinDev) {
        throw new IOException("--device takes " + String.join(", ", Session.DEVICES) + " or WxH[@density] such as 1280x720@1.5"
            + " (160-4096 dp a side, density 0.75-4, at most 4096 pixels a side)");
      }
      if (o.equals("--skin") && Serve.skin(v) == null && agent) continue;  // dropped: see `agent`
      if (o.equals("--skin") && Serve.skin(v) == null) {
        // A stored skin's name only (issue 246), never a path: the launch reads it from this server's skin folders.
        List<String> known = Serve.skins().stream().map(k -> k.name).toList();
        throw new IOException("--skin " + v.replaceAll("[^a-z0-9-]", "?") + ": no such skin here (known: "
            + (known.isEmpty() ? "none" : String.join(", ", known)) + ")");
      }
      if (o.equals("--device-kind") && !v.matches("phone|foldable|tablet|desktop|tv|watch")) {
        throw new IOException("--device-kind takes phone, foldable, tablet, desktop, tv or watch");
      }
      if (o.equals("--engine") && !v.matches("apksim|art")) throw new IOException("--engine takes apksim or art");
      if (o.equals("--camera") && !v.matches("off|fake")) {
        throw new IOException("--camera takes off or fake (no image file here)");
      }
      if (o.equals("--broadcast")) {
        try {
          dev.apksim.BroadcastSpec.parse(v);
        } catch (IllegalArgumentException e) {
          throw new IOException(e.getMessage());
        }
        if (++broadcasts > dev.apksim.BroadcastSpec.COUNT_MAX) {
          throw new IOException("--broadcast: at most " + dev.apksim.BroadcastSpec.COUNT_MAX);
        }
      }
      if (o.equals("--prop")) {
        try {
          dev.apksim.PropSpec.parse(v);
        } catch (IllegalArgumentException e) {
          throw new IOException(e.getMessage());
        }
      }
      if (o.equals("--sysfs")) {
        // A file under /sys in the instance's own scratch folder (SysFiles): the path as the sysfs command takes it, a short value.
        int eq = v.indexOf('=');
        if (eq < 0 || !dev.apksim.SysFiles.validPath(v.substring(0, eq)) || v.length() - eq - 1 > 128) {
          throw new IOException("--sysfs takes /sys/PATH=VALUE (a plain path, a value of at most 128 characters)");
        }
        if (++sysfsSeeds > dev.apksim.SysFiles.SEED_MAX) throw new IOException("--sysfs: at most " + dev.apksim.SysFiles.SEED_MAX);
      }
      if (o.equals("--network-host")) {
        // HOST=ADDR[:PORT]: a plain host name, and a target the server's (or this Mac's owner's) allow list names.
        int eq = v.indexOf('=');
        if (eq < 1 || !v.substring(0, eq).matches("[A-Za-z0-9]([A-Za-z0-9.-]{0,250}[A-Za-z0-9])?")) {
          throw new IOException("--network-host takes HOST=ADDR[:PORT] with a plain host name");
        }
        String to = v.substring(eq + 1);
        HostAllow allow = hostAllowance.get();
        if (!allow.allows(to)) {
          throw new IOException("--network-host " + v.replaceAll("[^A-Za-z0-9.:=\\[\\]-]", "?") + ": "
              + (HostAllow.parse(to) == null ? "the target is not ADDR[:PORT]" : allow.isEmpty()
                  ? "no target is allowed here (" + (agent ? "apksim beam config allow-host ADDR[:PORT]" : "serve --network-host-allow ADDR[:PORT]") + ")"
                  // The list itself is the operator's or the owner's to see (status, config), not an untrusted page's (a trusted site reads it from /beam/hello).
                  : "not an allowed target (" + (agent ? "apksim beam config allow-host ADDR[:PORT]" : "serve --network-host-allow ADDR[:PORT]") + ")"));
        }
        // Issue 439: the beam sandbox denies loopback but for the ports `allow-loopback` names, so a loopback target
        // allowed only by `allow-host` failed at connect with an opaque SocketException. Say what is missing instead.
        HostAllow.Target tt = HostAllow.parse(to);
        if (checkLoopback && tt != null && tt.port() != 0 && isLoopback(tt.addr())) {
          String shown = v.replaceAll("[^A-Za-z0-9.:=\\[\\]-]", "?");
          if (!tt.addr().equals("localhost") && !tt.addr().equals("127.0.0.1")) {
            throw new IOException("--network-host " + shown + ": the beam sandbox can open only 127.0.0.1 (or localhost) ports, not this address");
          }
          if (!loopbackAllowance.get().contains(tt.port())) {
            throw new IOException("--network-host " + shown
                + ": the target is on this Mac's loopback, which the beam sandbox denies unless its port is opened: apksim beam config allow-loopback " + tt.port());
          }
        }
        if (++networkHosts > NETWORK_HOST_MAX) throw new IOException("--network-host: at most " + NETWORK_HOST_MAX);
      }
      if (o.equals("--rec") && BeamStore.recSetting(v) == null) {
        throw new IOException("--rec takes off, all or flight recorder channels such as input,logcat");
      }
      out.add(o);
      out.add(v);
    }
    // Name and value are two entries each: 32 options, broadcasts (capped above) not counted (issue 422).
    if (out.size() - 2 * broadcasts > 64) throw new IOException("too many launch options");
    return List.copyOf(out);
  }

  /**
   * A custom device size `WxH[@density]` (dp; density a scale factor such as 1, 1.5, 2, 3, default 2) in a form
   * `--device` takes, or null when it is not one or is out of bounds (the limits of apksim's own parser, and at most
   * 4096 pixels a side, as a session's frames are held in memory).
   */
  /**
   * A device a skin may name (`411x914@2.625`, `1080x1920px@420dpi`), as the launcher resolves it, within --device-size's
   * bounds: a server's app reaches a Mac start with its skin's --device (issue 246).
   */
  static boolean skinDevice(String s) {
    try {
      dev.apksim.DeviceSpec d = dev.apksim.DeviceSpec.resolve(s);
      return d.widthDp() <= 4096 && d.heightDp() <= 4096 && d.widthPx() <= 4096 && d.heightPx() <= 4096;
    } catch (IllegalArgumentException e) {
      return false;
    }
  }

  static String deviceSize(String s) {
    java.util.regex.Matcher m = java.util.regex.Pattern.compile("([1-9]\\d{2,3})x([1-9]\\d{2,3})(?:@(\\d(?:\\.\\d{1,2})?))?").matcher(s);
    if (!m.matches()) return null;
    int w = Integer.parseInt(m.group(1)), h = Integer.parseInt(m.group(2));
    double d = m.group(3) == null ? 2 : Double.parseDouble(m.group(3));
    if (w < 160 || h < 160 || w > 4096 || h > 4096 || d < 0.75 || d > 4 || w * d > 4096 || h * d > 4096) return null;
    return s;
  }

  List<App> listed() {
    return new ArrayList<>(configured.values());
  }

  /** The app with this id (configured, or an upload), or null. */
  App find(String id) throws IOException {
    if (id == null) return null;
    App a = configured.get(id);
    if (a != null) return a;
    if (!id.matches("u[0-9a-f]{32}")) return null;
    Download d = downloading.get(id);
    // Past its time to live (expireAt): unknown to new sessions even while it downloads, or after a failure. The deadline
    // file stays while a download may still publish its ref (the sweep keeps it), and the ref is deleted below once it has.
    if (d != null && expired(id)) return null;
    if (d != null) {
      if (!d.done.isDone()) return d.app;
      if (d.done.isCompletedExceptionally()) return d.app;  // file() answers why
    }
    Path ref = uploads.resolve(id + ".ref");
    if (!Files.isRegularFile(ref)) return null;
    synchronized (uploadsLock) {
      if (!Files.isRegularFile(ref)) return null;
      if (expired(id)) {  // a preview build past its time to live (expireAt): gone for new sessions
        Files.deleteIfExists(ref);
        Files.deleteIfExists(uploads.resolve(id + ".expires"));
        return null;
      }
      List<String> lines = Files.readAllLines(ref);
      if (lines.size() < 2 || !lines.get(0).matches("[0-9a-f]{64}\\.apk")) return null;
      Files.setLastModifiedTime(ref, FileTime.fromMillis(System.currentTimeMillis()));  // in use: keep it
      // And its APK: a session that has just resolved this id is not yet in the session list the sweep asks (APK_GRACE_MILLIS).
      try {
        Files.setLastModifiedTime(uploads.resolve(lines.get(0)), FileTime.fromMillis(System.currentTimeMillis()));
      } catch (IOException | RuntimeException e) {
        // gone already: the launch says so
      }
      return new App(id, lines.get(1), uploads.resolve(lines.get(0)), null, true, List.copyOf(lines.subList(2, lines.size())));
    }
  }

  /**
   * An APK no id names is deleted only once it has been untouched this long: an id is resolved (which touches its APK) a moment
   * before its session is listed, and a download publishes its ids a moment after its APK is stored.
   */
  static final long APK_GRACE_MILLIS = 10 * 60_000L;

  /** Shortest and longest time to live an added app may be given (`ttl`): a preview build is for hours or days. */
  static final long TTL_MIN_S = 60, TTL_MAX_S = 7 * 86_400L;

  /**
   * Gives an added app (an upload's or a URL add's id) a time to live: after `seconds` from now `find` no longer knows
   * it and the sweep deletes it and, once nothing else names it, its APK, whether it was used meanwhile or not (an
   * ordinary id lives a day past its last use). Sessions already running on it go on. The deadline is a file beside
   * the id's, so it survives a restart.
   */
  void expireAt(String id, long seconds) throws IOException {
    if (!id.matches("u[0-9a-f]{32}")) throw new IOException("not an added app");
    if (seconds < TTL_MIN_S || seconds > TTL_MAX_S) {
      throw new IOException("\"ttl\" is " + TTL_MIN_S + " to " + TTL_MAX_S + " seconds");
    }
    Path tmp = uploads.resolve(id + ".expires.tmp" + Long.toHexString(RANDOM.nextLong()));
    Files.writeString(tmp, Long.toString(System.currentTimeMillis() + seconds * 1000));
    Files.move(tmp, uploads.resolve(id + ".expires"), java.nio.file.StandardCopyOption.REPLACE_EXISTING, java.nio.file.StandardCopyOption.ATOMIC_MOVE);
  }

  /** The id's deadline from {@link #expireAt} in epoch milliseconds, or 0 for none. */
  long expiresAt(String id) {
    try {
      return Long.parseLong(Files.readString(uploads.resolve(id + ".expires")).strip());
    } catch (IOException | NumberFormatException | java.nio.file.InvalidPathException e) {
      return 0;
    }
  }

  private boolean expired(String id) {
    long at = expiresAt(id);
    return at > 0 && at < System.currentTimeMillis();
  }

  /**
   * The APK file to launch: downloading a configured URL the first time, or waiting for an added URL still downloading.
   * `progress` hears what is happening ("downloading 40%"), at most once a second.
   */
  Path file(App a, Consumer<String> progress, BooleanSupplier stopped) throws IOException {
    Download d = a.path() == null ? downloading.get(a.id()) : null;
    if (d == null && a.path() == null && a.uploaded()) {
      // An added app whose download finished (and left the map) after find() answered: its published ref.
      App published = find(a.id());
      if (published == null || published.path() == null) throw new IOException("no such app: " + a.name());
      return file(published, progress, stopped);
    }
    if (d != null) {
      Download root = d.lead != null ? d.lead : d;  // adds of one fetch share one APK, so one warm-up
      root.waiters.incrementAndGet();
      boolean ok = false;
      try {
        Path p = waitFor(d, progress, stopped);
        ok = true;
        return p;
      } finally {
        if (root.waiters.decrementAndGet() == 0 && !ok && d.done.isDone() && !d.done.isCompletedExceptionally()) {
          ready(d.done.join());  // the waiter left (tab closed) as the download finished: the warm-up it suppressed
        }
      }
    }
    if (a.path() != null) {
      if (!Files.isRegularFile(a.path())) throw new IOException("no such APK: " + a.name());
      return a.path();
    }
    return fetchConfigured(a, progress);
  }

  private Path waitFor(Download d, Consumer<String> progress, BooleanSupplier stopped) throws IOException {
    String last = "";
    while (true) {
      if (stopped.getAsBoolean()) throw new IOException("the session ended while the app downloaded");
      try {
        return d.done.get(1, TimeUnit.SECONDS).path();
      } catch (TimeoutException e) {
        long total = d.total();
        String now = "downloading " + (total > 0 ? d.received() * 100 / total + "%" : (d.received() >> 20) + " MB");
        if (!now.equals(last)) progress.accept(now);
        last = now;
      } catch (ExecutionException e) {
        throw new IOException("download failed: " + e.getCause().getMessage());
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
        throw new IOException("interrupted");
      }
    }
  }

  private Path fetchConfigured(App a, Consumer<String> progress) throws IOException {
    Path to = downloads.resolve(hash(a.url().getBytes(StandardCharsets.UTF_8)).substring(0, 24) + ".apk");
    synchronized (this) {
      if (Files.isRegularFile(to)) return to;
      progress.accept("downloading " + a.name());
      dev.apksim.ApkDownloader.download(a.url(), to, Map.of(), maxBytes, false, null, null);
      return to;
    }
  }

  /**
   * Adds an app by URL (`POST /api/apps`): answers its id at once and downloads it in the background, once, storing it
   * by content hash as uploads are (same expiry: a day after its last use). A session opened on the id meanwhile waits
   * for the download and shows its progress. `headers` go with the download only (an artifact store's
   * Authorization) and are not kept.
   *
   * <p>With `sha256` (hex) naming a build serve stores already, the add is answered ready without fetching
   * anything (the URL is not even contacted): a front end that knows the build's hash from an earlier add of it. A hash
   * serve does not have is ignored and the URL is fetched as usual.
   */
  App addUrl(String url, String name, Map<String, String> headers, List<String> launch, String sha256) throws IOException {
    URI u;
    try {
      u = URI.create(url);
    } catch (IllegalArgumentException e) {
      throw new IOException("not a URL");
    }
    if (!"https".equals(u.getScheme()) && !"http".equals(u.getScheme()) || u.getHost() == null) {
      throw new IOException("only http(s) URLs");
    }
    pruneFailures();
    String path = u.getPath() == null ? "" : u.getPath();
    String clean = clean(name == null || name.isBlank() ? path.substring(path.lastIndexOf('/') + 1) : name);
    if (sha256 != null) {
      App stored = byHash(sha256, clean, launch);
      if (stored != null) {
        ready(stored);
        System.err.printf("[serve] added %s from the stored build %s%n", clean, sha256.substring(0, 12));
        return stored;
      }
    }
    App pending = new App(newId(), clean, null, url, true, launch);
    Download d = new Download(pending);
    String key = sourceKey(url, headers);
    Download lead;
    synchronized (sources) {
      lead = sources.get(key);
      if (lead != null && lead.finished > 0
          && (System.currentTimeMillis() - lead.finished > REUSE_MILLIS || lead.done.isCompletedExceptionally()
              || !Files.isRegularFile(lead.done.join().path()))) {
        sources.remove(key);
        lead = null;
      }
      if (lead == null) {
        if (!downloadSlots.tryAcquire()) {
          throw new Busy(MAX_DOWNLOADS + " downloads are running: try again when one has finished");
        }
        sources.put(key, d);
      } else {
        d.lead = lead;
      }
    }
    downloading.put(pending.id(), d);
    if (lead != null) {
      Download from = lead;
      Thread.ofVirtual().name("serve-download").start(() -> {
        try {
          Path apk = from.done.get().path();
          App done = publishRef(apk, pending.id(), clean, launch);
          readyUnlessAwaited(d, done);
          d.done.complete(done);
          System.err.printf("[serve] added %s from %s (shared download)%n", clean, u.getHost());
        } catch (Exception e) {
          Throwable why = e instanceof ExecutionException && e.getCause() != null ? e.getCause() : e;
          d.done.completeExceptionally(why);
        }
        if (!d.done.isCompletedExceptionally()) downloading.remove(pending.id());
      });
      return pending;
    }
    Thread.ofVirtual().name("serve-download").start(() -> {
      try {
        App done = null;
        String logDetail = null;
        dev.apksim.ZipRangeFetch.Result rf = dev.apksim.ZipRangeFetch.fetch(url,
            dev.apksim.ZipRangeFetch.Options.forServe(headers, sha256, uploads, maxBytes, t -> d.total = t, n -> d.received = n));
        if (rf != null && rf.reusedWholeFile()) {
          try {
            done = publishRef(rf.path(), pending.id(), clean, launch);
            d.received = rf.bytes();
            d.total = rf.bytes();
            logDetail = String.format("(%d MB, already stored as %s)", rf.bytes() >> 20, rf.sha256().substring(0, 12));
          } catch (IOException vanished) {
            // Swept concurrently between HEAD and publishRef: fall through to a normal download.
          }
        } else if (rf != null) {
          d.received = rf.bytes();
          if (d.total < 0) d.total = rf.bytes();
          done = publish(new Staged(rf.path(), rf.sha256()), pending.id(), clean, launch);
          logDetail = String.format("(%d MB: %d MB fetched, %d MB reused)", rf.bytes() >> 20,
              rf.fetchedBytes() >> 20, rf.reusedBytes() >> 20);
        }
        if (done == null) {
          dev.apksim.ApkDownloader.Result dl = dev.apksim.ApkDownloader.downloadStaged(
              url, uploads, headers, maxBytes, true, t -> d.total = t, n -> d.received = n);
          d.received = dl.bytes();
          if (d.total < 0) d.total = dl.bytes();
          Staged staged = new Staged(dl.path(), dl.sha256());
          done = publish(staged, pending.id(), clean, launch);
          logDetail = String.format("(%d MB)", d.received >> 20);
        }
        readyUnlessAwaited(d, done);  // the warm-up's job exists before a session not yet waiting looks for it
        d.finished = System.currentTimeMillis();
        d.done.complete(done);
        System.err.printf("[serve] added %s %s from %s%n", clean, logDetail, u.getHost());
      } catch (Exception e) {
        synchronized (sources) {
          sources.remove(key, d);  // a failure is not reused: the next add tries again
        }
        d.finished = System.currentTimeMillis();
        d.done.completeExceptionally(e);
        System.err.printf("[serve] could not add %s from %s: %s%n", clean, u.getHost(), e.getMessage());
      } finally {
        downloadSlots.release();
      }
      // Sessions waiting on it have its file (or its failure) by now; later ones find the stored ref (or nothing).
      if (!d.done.isCompletedExceptionally()) downloading.remove(pending.id());
    });
    return pending;
  }

  /** What identifies a fetch: the URL and the headers, hashed so no header value is kept or can be logged. */
  private static String sourceKey(String url, Map<String, String> headers) {
    StringBuilder b = new StringBuilder(url);
    new java.util.TreeMap<>(headers).forEach((k, v) -> b.append('\n').append(k.toLowerCase()).append(':').append(v));
    return hash(b.toString().getBytes(StandardCharsets.UTF_8));
  }

  /** Publishes `id` for an APK already stored (a shared download's). */
  private App publishRef(Path apk, String id, String clean, List<String> launch) throws IOException {
    StringBuilder ref = new StringBuilder(apk.getFileName().toString()).append('\n').append(clean).append('\n');
    for (String o : launch) ref.append(o).append('\n');
    synchronized (uploadsLock) {
      if (!Files.exists(apk)) throw new IOException("the shared download was removed: add the URL again");
      Files.writeString(uploads.resolve(id + ".ref"), ref);
    }
    return new App(id, clean, apk, null, true, launch);
  }

  /** Failed downloads kept for their ids to answer why (an hour, at most {@link #MAX_FAILURES}): the oldest go first. */
  static final int MAX_FAILURES = 100;

  private void pruneFailures() {
    long hourAgo = System.currentTimeMillis() - 3_600_000L;
    downloading.values().removeIf(d -> d.done.isCompletedExceptionally() && d.started < hourAgo);
    synchronized (sources) {
      long reuse = System.currentTimeMillis() - REUSE_MILLIS;
      sources.values().removeIf(d -> d.finished > 0 && d.finished < reuse);
    }
    List<Download> failed = new ArrayList<>();
    for (Download d : downloading.values()) if (d.done.isCompletedExceptionally()) failed.add(d);
    if (failed.size() <= MAX_FAILURES) return;
    failed.sort(java.util.Comparator.comparingLong(d -> d.started));
    for (Download d : failed.subList(0, failed.size() - MAX_FAILURES)) downloading.remove(d.app.id(), d);
  }

  /** An added app's download: null when it is not one (or finished long ago). */
  Download download(String id) {
    return id == null ? null : downloading.get(id);
  }

  /**
   * A new id for the APK stored with this content hash, or null when none is (`apksim beam`: a page that sent this
   * build before sends nothing again). Kept by the same rules as an upload's.
   */
  App byHash(String sha256, String name, List<String> launch) throws IOException {
    if (sha256 == null || !sha256.matches("[0-9a-f]{64}")) return null;
    Path apk = uploads.resolve(sha256 + ".apk");
    String id = newId(), clean = clean(name);
    StringBuilder ref = new StringBuilder(sha256).append(".apk\n").append(clean).append('\n');
    for (String o : launch) ref.append(o).append('\n');
    synchronized (uploadsLock) {
      // A regular file only, never through a link: the APK the agent then runs and serves is the one stored here.
      if (!Files.isRegularFile(apk, java.nio.file.LinkOption.NOFOLLOW_LINKS)) return null;
      Files.writeString(uploads.resolve(id + ".ref"), ref);
      inUseAgain(sha256);
    }
    return new App(id, clean, apk, null, true, launch);
  }

  private final Map<Path, String[]> sha256s = new ConcurrentHashMap<>();

  /**
   * The SHA-256 of an APK file, as hex (`--allow-beam`: the agent is told it, and checks what it gets against it). A
   * stored upload is named by it; any other file's is worked out once per size and modification time.
   */
  String sha256(Path apk) throws IOException {
    String n = apk.getFileName().toString();
    if (apk.getParent() != null && apk.getParent().equals(uploads) && n.matches("[0-9a-f]{64}\\.apk")) return n.substring(0, 64);
    String stamp = Files.size(apk) + ":" + Files.getLastModifiedTime(apk).toMillis();
    String[] known = sha256s.get(apk);
    if (known != null && known[0].equals(stamp)) return known[1];
    try (InputStream f = Files.newInputStream(apk)) {
      MessageDigest md = MessageDigest.getInstance("SHA-256");
      byte[] buf = new byte[1 << 16];
      for (int k; (k = f.read(buf)) > 0; ) md.update(buf, 0, k);
      String sha = HexFormat.of().formatHex(md.digest());
      sha256s.put(apk, new String[] {stamp, sha});
      return sha;
    } catch (java.security.NoSuchAlgorithmException e) {
      throw new IllegalStateException(e);
    }
  }

  /** Whether this added app's download is still under way (its file is not there yet). */
  boolean downloading(App a) {
    Download d = downloading.get(a.id());
    return d != null && !d.done.isDone();
  }

  /**
   * Stores an upload of `length` bytes (-1: up to the end, e.g. a chunked body; `--max-upload` still holds); its new
   * id, or throws with the reason it was refused.
   */
  App upload(InputStream in, long length, String name, List<String> launch) throws IOException {
    return upload(in, length, name, launch, null);
  }

  /**
   * An upload that must have this SHA-256 (apksim beam's, named by the page's start), checked while the file is still
   * staged: one that does not match is deleted before it is stored or announced to anything (the warmer runs what it
   * is told of).
   */
  App upload(InputStream in, long length, String name, List<String> launch, String expectSha256) throws IOException {
    App a = publish(store(in, length, n -> {}), newId(), clean(name), launch, expectSha256);
    ready(a);
    return a;
  }

  /** Publishes an already-staged and SHA-256-verified APK (e.g. from {@link dev.apksim.ZipRangeFetch}). */
  App publishStaged(Path tmp, String sha, String name, List<String> launch, String expectSha256) throws IOException {
    App a = publish(new Staged(tmp, sha), newId(), clean(name), launch, expectSha256);
    ready(a);
    return a;
  }

  /** Folder where content-addressed APKs (`<sha256>.apk`) are stored. */
  Path uploadsDir() {
    return uploads;
  }

  /**
   * A session already waiting on this download launches the app itself as soon as it is stored: a warm-up queued now
   * would be a whole throwaway launch in front of it (issue 557). Nobody waiting: the background warm-up, as before.
   */
  private void readyUnlessAwaited(Download d, App a) {
    Download root = d.lead != null ? d.lead : d;
    if (root.waiters.get() == 0) ready(a);
  }

  private void ready(App a) {
    java.util.function.Consumer<App> c = onReady;
    if (c != null) c.accept(a);
  }

  private static String newId() {
    byte[] idBytes = new byte[16];
    RANDOM.nextBytes(idBytes);
    return "u" + HexFormat.of().formatHex(idBytes);
  }

  private static String clean(String name) {
    String clean = name == null || name.isBlank() ? "upload.apk" : name.replaceAll("[^A-Za-z0-9._ -]", "_");
    return clean.length() > 80 ? clean.substring(0, 80) : clean;
  }

  /** Moves a stored file into place by its content hash and publishes `id` for it. */
  private App publish(Staged staged, String id, String clean, List<String> launch) throws IOException {
    return publish(staged, id, clean, launch, null);
  }

  private App publish(Staged staged, String id, String clean, List<String> launch, String expectSha256) throws IOException {
    Path tmp = staged.path();
    String sha = staged.sha();
    if (expectSha256 != null && !expectSha256.equals(sha)) {
      Files.deleteIfExists(tmp);
      throw new IOException("the APK's SHA-256 is " + sha + ", not the " + expectSha256 + " the page named");
    }
    Path apk = uploads.resolve(sha + ".apk");
    StringBuilder ref = new StringBuilder(sha).append(".apk\n").append(clean).append('\n');
    for (String o : launch) ref.append(o).append('\n');
    synchronized (uploadsLock) {
      // The same APK stored already (or by an upload a moment ago): share it.
      if (Files.exists(apk)) {
        if (!tmp.equals(apk)) Files.delete(tmp);
      } else {
        Files.move(tmp, apk);
      }
      Files.writeString(uploads.resolve(id + ".ref"), ref);
      inUseAgain(sha);
    }
    return new App(id, clean, apk, null, true, launch);
  }

  /** A file staged by {@link #store}: its path and its SHA-256 (hex), worked out as it was copied. */
  private record Staged(Path path, String sha) {}

  /**
   * Copies at most maxBytes into a temporary file, which must be a ZIP; hashes it on the way, on a thread of its own
   * that reads back what this one has written ({@link TrailingDigest}): SHA-256 runs at about the speed a page sends
   * over loopback, so in this loop it nearly doubled an upload's time.
   */
  private Staged store(InputStream in, long length, LongConsumer progress) throws IOException {
    if (length > maxBytes) throw new IOException("too large: " + (length >> 20) + " MB (limit " + (maxBytes >> 20) + " MB)");
    Path tmp = Files.createTempFile(uploads, "incoming-", ".part");
    TrailingDigest digest = null;
    String sha;
    try {
      digest = new TrailingDigest(tmp);  // in here: a thread that cannot start leaves no part file
      try (OutputStream out = Files.newOutputStream(tmp)) {
        byte[] buf = new byte[1 << 18];
        long total = 0;
        long want = length < 0 ? Long.MAX_VALUE : length;
        while (total < want) {
          int n = in.read(buf, 0, (int) Math.min(buf.length, want - total));
          if (n < 0) break;
          total += n;
          if (total > maxBytes) throw new IOException("too large (limit " + (maxBytes >> 20) + " MB)");
          out.write(buf, 0, n);
          digest.written(total);
          progress.accept(total);
        }
        if (length >= 0 && total < length) throw new IOException("upload ended early");
      }
      sha = digest.finish();
    } catch (IOException | RuntimeException | Error e) {
      if (digest != null) digest.abandon();
      Files.deleteIfExists(tmp);
      throw e;
    }
    byte[] magic = new byte[4];
    try (InputStream f = Files.newInputStream(tmp)) {
      f.readNBytes(magic, 0, 4);
    }
    if (magic[0] != 'P' || magic[1] != 'K' || magic[2] != 3 || magic[3] != 4) {
      Files.delete(tmp);
      throw new IOException("not an APK (not a ZIP file)");
    }
    return new Staged(tmp, sha);
  }

  /**
   * The SHA-256 of a file {@link #store} is writing, worked out by a thread of its own that reads back (from the page
   * cache) what has been written so far, so the hash and the copy overlap. The copier says how far it has written
   * ({@link #written}) and waits for the end ({@link #finish}); {@link #abandon} stops the thread.
   */
  private static final class TrailingDigest {
    private final Object lock = new Object();
    private long written;  // guarded by lock, as are ended and waiting
    private boolean ended, waiting;
    private volatile boolean abandoned;  // set under lock; read between reads too
    private byte[] digest;
    private Throwable failed;
    private final Thread thread;

    TrailingDigest(Path file) {
      thread = new Thread(() -> run(file), "apksim-upload-digest");
      thread.setDaemon(true);
      thread.start();
    }

    void written(long total) {
      synchronized (lock) {
        written = total;
        if (waiting) lock.notifyAll();
      }
    }

    private void run(Path file) {
      byte[] d = null;
      Throwable t = null;
      try (java.nio.channels.FileChannel ch = java.nio.channels.FileChannel.open(file, java.nio.file.StandardOpenOption.READ)) {
        MessageDigest md = MessageDigest.getInstance("SHA-256");
        java.nio.ByteBuffer b = null;  // once bytes arrive: an upload that has sent nothing yet holds none
        long pos = 0;
        while (true) {
          long upTo;
          synchronized (lock) {
            while (written == pos && !ended && !abandoned) {
              waiting = true;
              lock.wait();
              waiting = false;
            }
            if (abandoned) return;
            upTo = written;
            if (upTo == pos) break;  // ended, and all of it hashed
          }
          if (b == null) b = java.nio.ByteBuffer.allocate(1 << 18);
          while (pos < upTo) {
            if (abandoned) return;  // a failed upload's file is deleted: no need to finish reading it
            b.clear().limit((int) Math.min(b.capacity(), upTo - pos));
            int n = ch.read(b, pos);
            if (n < 0) throw new IOException("the upload's file is shorter than what was written");
            b.flip();
            md.update(b);
            pos += n;
          }
        }
        d = md.digest();
      } catch (Throwable e) {
        t = e;
      }
      synchronized (lock) {
        digest = d;
        failed = t;
      }
    }

    /** The hex digest of all that was written, once the thread has read it. */
    String finish() throws IOException {
      synchronized (lock) {
        ended = true;
        lock.notifyAll();
      }
      try {
        thread.join();
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
        throw new IOException("interrupted while hashing the upload");
      }
      synchronized (lock) {
        if (failed != null) throw new IOException("hashing the upload failed: " + failed, failed);
        if (digest == null) throw new IOException("hashing the upload stopped");
        return HexFormat.of().formatHex(digest);
      }
    }

    void abandon() {
      synchronized (lock) {
        abandoned = true;
        lock.notifyAll();
      }
    }
  }

  // ---------------------------------------------------------------- apksim beam's builds (docs/beam.md)
  //
  // A build is `<sha256>.apk`. Its file's mtime is when it was last started or stored, and `<sha256>.released` (the
  // time in ms) when its last session ended; a start or an upload deletes that file again (the clock stops).

  /** Under uploadsLock: a start or an upload of this build. */
  private void inUseAgain(String sha) throws IOException {
    Path apk = uploads.resolve(sha + ".apk");
    if (Files.exists(apk)) Files.setLastModifiedTime(apk, FileTime.fromMillis(System.currentTimeMillis()));
    Files.deleteIfExists(uploads.resolve(sha + ".released"));
  }

  /** Whether this build is stored here. */
  boolean hasBuild(String sha) {
    return sha != null && sha.matches("[0-9a-f]{64}") && Files.isRegularFile(uploads.resolve(sha + ".apk"), java.nio.file.LinkOption.NOFOLLOW_LINKS);
  }

  /** The stored build's file (it may not exist). */
  Path buildFile(String sha) {
    return uploads.resolve(sha + ".apk");
  }

  /** The SHA-256 a stored build's file is named by, or null for any other file. */
  String buildHash(Path apk) {
    if (apk == null || apk.getParent() == null || !apk.getParent().equals(uploads)) return null;
    String n = apk.getFileName().toString();
    return n.matches("[0-9a-f]{64}\\.apk") ? n.substring(0, 64) : null;
  }

  /** A session of this build ended, or a saved session naming it was forgotten: its hold starts now. */
  void released(String sha) {
    if (sha == null || !sha.matches("[0-9a-f]{64}")) return;
    synchronized (uploadsLock) {
      try {
        if (Files.exists(uploads.resolve(sha + ".apk"))) {
          Files.writeString(uploads.resolve(sha + ".released"), Long.toString(System.currentTimeMillis()));
        }
      } catch (IOException e) {
        System.err.println("[beam] cannot note the end of " + sha + ": " + e);
      }
    }
  }

  /**
   * `apksim beam`'s sweep: deletes each stored build `kept` does not name (a running session's, a live grant's, a
   * saved session's) once `keepMillis` have passed since its last session ended (or since it was last started or
   * stored, plus `graceMillis`, if no session of it has ended since: a start's grant may still be used), with its ids;
   * ids whose build is gone, and ids a day old of builds not kept (each start makes one). The deleted builds' file names.
   */
  List<String> sweepBuilds(java.util.function.Predicate<String> kept, long keepMillis, long graceMillis) {
    pruneFailures();
    List<String> gone = new ArrayList<>();
    long now = System.currentTimeMillis();
    synchronized (uploadsLock) {
      try (DirectoryStream<Path> d = Files.newDirectoryStream(uploads)) {
        List<Path> all = new ArrayList<>();
        d.forEach(all::add);
        for (Path p : all) {
          String n = p.getFileName().toString();
          if (!n.matches("[0-9a-f]{64}\\.apk")) continue;
          String sha = n.substring(0, 64);
          if (kept.test(sha)) continue;
          Path rel = uploads.resolve(sha + ".released");
          long since;
          if (Files.isRegularFile(rel)) {
            try {
              since = Long.parseLong(Files.readString(rel).strip());
            } catch (NumberFormatException e) {
              since = Files.getLastModifiedTime(rel).toMillis();
            }
          } else {
            since = Files.getLastModifiedTime(p).toMillis() + graceMillis;
          }
          if (now < since + keepMillis) continue;
          Files.deleteIfExists(p);
          Files.deleteIfExists(rel);
          gone.add(n);
        }
        for (Path p : all) {
          String n = p.getFileName().toString();
          if (n.endsWith(".ref") && Files.exists(p)) {
            List<String> lines = Files.readAllLines(p);
            String apk = lines.isEmpty() ? "" : lines.get(0);
            boolean missing = !Files.exists(uploads.resolve(apk));
            boolean old = Files.getLastModifiedTime(p).toMillis() < now - 24 * 3_600_000L
                && !(apk.length() == 68 && kept.test(apk.substring(0, 64)));
            if (missing || old) Files.delete(p);
          } else if (n.endsWith(".released") && !Files.exists(uploads.resolve(n.replace(".released", ".apk")))) {
            Files.deleteIfExists(p);
          } else if (n.endsWith(".part") && Files.getLastModifiedTime(p).toMillis() < now - 3_600_000L) {
            Files.deleteIfExists(p);
          }
        }
      } catch (IOException | RuntimeException e) {
        System.err.println("[beam] could not sweep builds: " + e);
      }
    }
    return gone;
  }

  /**
   * Deletes uploads not used for this long, and stored APKs no upload refers to any more.
   * `held`: whether a starting or running session (or a warm-up) uses the stored APK with this file name: it is kept even
   * with no id naming it (an expired preview's), as a running app may open its APK again (`System.loadLibrary` reads
   * it by path); the next sweep after the session has ended deletes it.
   */
  void sweep(long maxAgeMillis, java.util.function.Predicate<String> held) {
    pruneFailures();
    synchronized (uploadsLock) {
      sweepLocked(maxAgeMillis, held);
    }
  }

  private void sweepLocked(long maxAgeMillis, java.util.function.Predicate<String> held) {
    long cutoff = System.currentTimeMillis() - maxAgeMillis;
    try (DirectoryStream<Path> d = Files.newDirectoryStream(uploads)) {
      List<Path> all = new ArrayList<>();
      d.forEach(all::add);
      java.util.Set<String> used = new java.util.HashSet<>();
      for (Path p : all) {
        String n = p.getFileName().toString();
        if (n.endsWith(".expires")) {
          // Past its deadline: the id and its deadline go (an add still downloading has neither ref nor a past deadline).
          String id = n.substring(0, n.length() - ".expires".length());
          Download dl = downloading.get(id);
          // Not while its download can still publish a ref: the ref would then have no deadline.
          if (expired(id) && (dl == null || dl.done.isDone())) {
            if (dl != null) downloading.remove(id, dl);  // a failed one is remembered for an hour: not past its deadline
            Files.deleteIfExists(uploads.resolve(n.replace(".expires", ".ref")));
            Files.delete(p);
          }
        } else if (n.contains(".expires.tmp") && Files.getLastModifiedTime(p).toMillis() < System.currentTimeMillis() - 3_600_000L) {
          Files.deleteIfExists(p);
        }
      }
      all.removeIf(p -> !Files.exists(p));
      for (Path p : all) {
        String n = p.getFileName().toString();
        if (n.endsWith(".ref")) {
          // A ttl overrides the day after last use: until its deadline (the loop above) the id stays.
          if (Files.getLastModifiedTime(p).toMillis() < cutoff && expiresAt(n.substring(0, n.length() - 4)) == 0) Files.delete(p);
          else used.add(Files.readAllLines(p).get(0));
        }
      }
      for (Path p : all) {
        String n = p.getFileName().toString();
        if (!n.endsWith(".apk") && !n.endsWith(".part")) continue;  // ids: handled above (and maybe deleted)
        // An APK no id names (ids and APKs are published together, under the lock this holds); an upload's
        // partial file only once it is an hour old (it may still be arriving: uploads are received without the lock).
        boolean staleApk = n.endsWith(".apk") && !used.contains(n) && !held.test(n)
            && Files.getLastModifiedTime(p).toMillis() < System.currentTimeMillis() - APK_GRACE_MILLIS;
        boolean stalePart = n.endsWith(".part")
            && Files.getLastModifiedTime(p).toMillis() < System.currentTimeMillis() - 3_600_000L;
        if (staleApk || stalePart) Files.deleteIfExists(p);
      }
    } catch (IOException | RuntimeException e) {
      System.err.println("[serve] could not sweep uploads: " + e);
    }
  }

  static String hash(byte[] b) {
    try {
      return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(b));
    } catch (java.security.NoSuchAlgorithmException e) {
      throw new IllegalStateException(e);
    }
  }
}
