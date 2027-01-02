package dev.apksim;

import dev.apksim.serve.ApkSigners;
import dev.apksim.serve.Json;
import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.nio.channels.FileChannel;
import java.nio.channels.FileLock;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.security.MessageDigest;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.HexFormat;
import java.util.List;
import java.util.Map;
import java.util.Properties;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * `apksim replay [OPTIONS] BUNDLE.apkrec` before the app starts (docs/replay.md), on a plain JVM with only apksim.jar:
 * reads the bundle, finds the APK it was recorded with (or takes `--apk` for another build of it from the same
 * signer), unpacks the checkpoint's data folder and `.device` folder into a data slot of its own (`rp<12 hex>-0`, as
 * apksim beam unpacks a handed-off slot), puts the rest of the bundle in `STATE/replay/rp<12 hex>/`, and prints the
 * passwords to type (one line, mostly empty) and the launch, one argument a line, which the launcher then runs: the device, appearance, locale, font scale, time zone and
 * animator scale of the checkpoint, `--network replay` of the bundle's HAR, and `--replay-dir`, which {@link Replay}
 * reads inside the app's process. Options it does not know are passed on to that launch as they are (`--headless`,
 * `--control auto`, `--network-trust CERT`...), after its own, so they win.
 *
 * <p>Exit 2 with one line when the bundle cannot be replayed (no checkpoint, the APK not found or another build or
 * signer).
 */
public final class ReplayPlan {
  private ReplayPlan() {}

  /** Why a bundle cannot be replayed: one line, exit 2. */
  static final class Refused extends Exception {
    Refused(String why) {
      super(why);
    }
  }

  public static void main(String[] args) throws Exception {
    try {
      List<String> launch = plan(args, Path.of(System.getProperty("apksim.state")));
      // The launcher reads one argument a line: a line break inside one (from a bundle's values, which someone else
      // made) would add options of its own (--jvm, --no-sandbox). Nothing is printed unless every argument is clean.
      for (String a : launch) {
        if (a.indexOf('\n') >= 0 || a.indexOf('\r') >= 0 || a.indexOf('\0') >= 0) {
          throw new Refused("an argument holds a line break: " + a.replace("\n", "\\n").replace("\r", "\\r"));
        }
      }
      // First line: the passwords (base64 JSON, or nothing), which the launcher puts on a pipe the instance reads once.
      System.out.println(typed.isEmpty() ? "" : java.util.Base64.getEncoder().encodeToString(Secrets.json(typed)));
      for (String a : launch) System.out.println(a);
    } catch (Refused e) {
      System.err.println("apksim replay: " + e.getMessage());
      System.exit(2);
    } catch (IOException | RuntimeException e) {
      // A damaged bundle (not a zip, bad JSON): it cannot be replayed, said in one line.
      System.err.println("apksim replay: cannot read the bundle: " + e.getMessage());
      System.exit(2);
    }
  }

  static final String USAGE = "usage: apksim replay [--apk APK] [--live-network] [--loose] [--out DIR] [--compare all|end|none]"
      + " [--threshold N] [--until-ms N] [--journey] [--input all|none] [--secrets store|FILE|off] [APKSIM OPTIONS...] BUNDLE.apkrec";

  static List<String> plan(String[] args, Path state) throws Exception {
    String apkArg = null;
    String outArg = null;
    String compare = "all";
    String threshold = null;
    Long until = null;
    boolean live = false;
    boolean journey = false;
    boolean loose = false;
    String input = "all";
    String secrets = null;
    List<String> pass = new ArrayList<>();
    for (int i = 0; i < args.length; i++) {
      switch (args[i]) {
        case "--apk" -> apkArg = need(args, ++i);
        case "--live-network" -> live = true;
        case "--journey" -> journey = true;
        case "--until-ms" -> {
          String ms = need(args, ++i);
          try {
            until = Long.parseLong(ms);
            if (until < 0) throw new NumberFormatException();
          } catch (NumberFormatException e) {
            throw new Refused("--until-ms takes a non-negative number of milliseconds from the checkpoint");
          }
        }
        case "--loose" -> loose = true;
        case "--input" -> {
          input = need(args, ++i);
          if (!input.matches("all|none")) throw new Refused("--input takes all or none");
        }
        case "--out" -> outArg = need(args, ++i);
        case "--secrets" -> secrets = need(args, ++i);
        case "--compare" -> {
          compare = need(args, ++i);
          if (!compare.matches("all|end|none")) throw new Refused("--compare takes all, end or none");
        }
        case "--threshold" -> {
          threshold = need(args, ++i);
          if (!threshold.matches("\\d+(\\.\\d+)?")) throw new Refused("--threshold takes a number of pixels (or a fraction under 1)");
        }
        case "-h", "--help" -> throw new Refused(USAGE);
        default -> pass.add(args[i]);
      }
    }
    if (pass.isEmpty()) throw new Refused(USAGE);
    Path bundle = Path.of(pass.remove(pass.size() - 1)).toAbsolutePath().normalize();
    if (!Files.isRegularFile(bundle)) throw new Refused("no bundle at " + bundle);
    sweep(state);

    try (ZipFile z = new ZipFile(bundle.toFile())) {
      Map<String, Object> m = map(Json.parse(text(z, "manifest.json")));
      if (!String.valueOf(m.get("format")).startsWith("apksim-flight-recording/")) throw new Refused(bundle + " is not a flight recording");
      Map<String, Object> cp = map(m.get("checkpoint"));
      if (cp == null || z.getEntry("checkpoint/state.bin") == null) {
        throw new Refused("the recording has no checkpoint, so it cannot be replayed, only read (docs/flight-recorder.md)");
      }
      String pkg = String.valueOf(m.get("package"));
      if (!pkg.matches("[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)+")) throw new Refused("bad package in the manifest: " + pkg);

      if (until != null && input.equals("none")) throw new Refused("--until-ms needs the input journal enabled");
      long cutoff = until == null ? -1 : cutoffUptime(z, cp, map(m.get("window")), until, null);
      Path apk = apk(m, bundle, apkArg);

      // The bundle's parts, where the instance reads them; the data into a slot of its own.
      String id = "rp" + HexFormat.of().formatHex(random(6));
      Path dir = state.resolve("replay").resolve(id);
      Files.createDirectories(dir);
      // Of what the replay goes by, from the bundle itself: once unpacked (into STATE), another running app may write it.
      Map<String, String> digests = new java.util.LinkedHashMap<>();
      for (String f : Secrets.CHECKED) digests.put(f, "");
      for (ZipEntry e : java.util.Collections.list(z.entries())) {
        String name = e.getName();
        if (e.isDirectory() || name.equals("checkpoint/data.zip")) continue;
        // Only inside the folder: an entry whose normalized path leaves it (../, absolute, backslashes) is refused.
        Path to = dir.resolve(name.replace('\\', '/')).normalize();
        if (!to.startsWith(dir) || to.equals(dir)) throw new Refused("the bundle has an entry outside its folder: " + name);
        Files.createDirectories(to.getParent());
        MessageDigest md = MessageDigest.getInstance("SHA-256");
        try (InputStream in = new java.security.DigestInputStream(z.getInputStream(e), md)) {
          Files.copy(in, to, StandardCopyOption.REPLACE_EXISTING);
        }
        // By where it lands, so two names for one file cannot differ (the last one unpacked is the one there).
        String at = dir.relativize(to).toString();
        if (digests.containsKey(at)) digests.put(at, HexFormat.of().formatHex(md.digest()));
      }
      Path slot = state.resolve("cache").resolve("data").resolve(pkg).resolve(id + "-0");
      ZipEntry data = z.getEntry("checkpoint/data.zip");
      if (data != null) {
        Path tmp = dir.resolve("data.zip");
        try (InputStream in = z.getInputStream(data)) {
          Files.copy(in, tmp, StandardCopyOption.REPLACE_EXISTING);
        }
        Files.createDirectories(slot.getParent());
        try {
          dev.apksim.serve.SlotPack.unpack(tmp, slot);
        } catch (IOException e) {
          throw new Refused("the checkpoint's data cannot be unpacked: " + e.getMessage());
        } finally {
          Files.deleteIfExists(tmp);
        }
      }

      Path out = outArg != null ? Path.of(outArg).toAbsolutePath().normalize()
          : state.resolve("replays").resolve(stem(bundle) + "-" + new SimpleDateFormat("yyyyMMdd-HHmmss").format(new Date()));
      Files.createDirectories(out);
      boolean har = !live && Files.isRegularFile(dir.resolve("network.har"));

      Properties p = properties(bundle, apk, out, until, cutoff, data != null, har ? "har" : live ? "live" : "live (the recording has no net channel)");
      p.setProperty("compare", compare);
      if (threshold != null) p.setProperty("threshold", threshold);
      if (journey) p.setProperty("journey", "true");
      p.setProperty("input", input);
      List<String> launch = launchPlan(dir, cp, p, pass.contains("--device"), digests);
      if (har) {
        launch.addAll(recordedNetwork(dir));
        if (loose) launch.add("--network-loose");
      }
      launch.addAll(List.of("--data-slots", id, "--no-autofill"));
      passwords(secrets, m, pkg, apk, state, live || !har, input, pass);
      if (!typed.isEmpty()) {
        typed.putAll(digests);
        // The recording answers: nothing needs the network, through which a client apksim does not read could send one.
        if (har && System.getProperty("os.name", "").startsWith("Mac")) launch.add("--no-network");
      }
      launch.addAll(pass);
      launch.add(apk.toString());
      return launch;
    }
  }

  /**
   * A serve session has already chosen its APK and reserved capacity. Only a recording saved on this server, only
   * that exact build, and no password lookup or argument supplied by the tab. Serve imports data.zip into a fresh
   * session slot with its usual package check and owns the lifetime of both the slot and dir.
   */
  public static List<String> hosted(Path bundle, Path apk, Path dir, long until, String network,
      java.util.function.Predicate<String> allowed) throws Exception {
    boolean live = network.equals("live");
    try (ZipFile z = new ZipFile(bundle.toFile())) {
      Files.createDirectory(dir.resolve("checkpoint"));
      extract(z, "manifest.json", dir, 4 << 20);
      Map<String, Object> m = map(Json.parse(Files.readString(dir.resolve("manifest.json"))));
      if (m == null || !String.valueOf(m.get("format")).startsWith("apksim-flight-recording/")) throw new Refused("bad recording");
      Map<String, Object> cp = map(m.get("checkpoint"));
      if (cp == null) throw new Refused("the recording has no checkpoint");
      if (!sha256(apk).equals(m.get("apkSha256")) || !ApkCache.manifestPackage(apk).equals(m.get("package"))) {
        throw new Refused("the recording needs its original APK");
      }
      // Check the actual launch size before unpacking the checkpoint. A resize can leave the old preset name.
      Map<String, Object> device = map(cp.get("device"));
      if (device != null && !allowed.test("device " + deviceSpec(device))) {
        throw new Refused("this server does not allow the checkpoint device");
      }
      extract(z, "checkpoint/state.bin", dir, 64 << 20);
      extract(z, "input.jsonl", dir, 64 << 20);
      long cutoff = cutoffUptime(z, cp, map(m.get("window")), until, allowed);
      if (!live) extract(z, "network.har", dir, 512 << 20);
      boolean data = z.getEntry("checkpoint/data.zip") != null;
      if (data) extract(z, "checkpoint/data.zip", dir, 1100 << 20);
      Properties p = properties(bundle, apk, dir, until, cutoff, data, live ? "live" : "har");
      if (network.equals("handoff")) p.setProperty("liveAtCutoff", "true");
      p.setProperty("compare", "none");
      p.setProperty("input", "all");
      return launchPlan(dir, cp, p, false, null);
    }
  }

  private static void extract(ZipFile z, String name, Path dir, int limit) throws IOException, Refused {
    ZipEntry e = z.getEntry(name);
    if (e == null) throw new Refused("the recording has no " + name);
    if (e.getSize() > limit) throw new Refused("recording too large: " + name);
    try (InputStream in = z.getInputStream(e); OutputStream out = Files.newOutputStream(dir.resolve(name), StandardOpenOption.CREATE_NEW)) {
      byte[] buf = new byte[65536];
      for (int n; (n = in.read(buf)) != -1; ) {
        if ((limit -= n) < 0) throw new Refused("recording too large: " + name);
        out.write(buf, 0, n);
      }
    }
  }

  /** The recorded answers, as slow as they came, without replay's marker header. */
  public static List<String> recordedNetwork(Path dir) {
    return List.of("--network", "replay", dir.resolve("network.har").toString(), "--network-replay-timing", "recorded",
        "--network-replay-mark", "off");
  }

  private static Properties properties(Path bundle, Path apk, Path out, Long until, long cutoff, boolean data, String network) {
    Properties p = new Properties();
    p.setProperty("bundle", bundle.toString());
    p.setProperty("apk", apk.toString());
    p.setProperty("out", out.toString());
    if (until != null) {
      p.setProperty("untilMs", until.toString());
      p.setProperty("cutoffUptime", Long.toString(cutoff));
    }
    p.setProperty("network", network);
    p.setProperty("data", data ? "restored" : "none in the bundle");
    return p;
  }

  /** The CLI and the hosted viewer start with the same clock and device. */
  private static List<String> launchPlan(Path dir, Map<String, Object> cp, Properties p, boolean overrideDevice,
      Map<String, String> digests) throws Exception {
    Map<String, Object> device = map(cp.get("device"));
    // The app's wall clock at the checkpoint: the simulated one when recorded (SimClock), else the real one. At launch,
    // so the Application and its providers see that date; Replay sets it again once the stack is rebuilt. A --clock
    // given to the replay comes after and wins.
    long clock = device != null && device.get("clock") instanceof Number n ? n.longValue() : Math.round(dnum(cp.get("wall")));

    if (clock > 0) p.setProperty("clock", String.valueOf(clock));
    java.io.ByteArrayOutputStream planned = new java.io.ByteArrayOutputStream();
    p.store(planned, "apksim replay");
    Files.write(dir.resolve("plan.properties"), planned.toByteArray());
    if (digests != null) digests.put("plan.properties", HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(planned.toByteArray())));
    Files.writeString(dir.resolve("started"), String.valueOf(System.currentTimeMillis()));

    List<String> launch = new ArrayList<>();
    launch.add("--replay-dir");
    launch.add(dir.toString());
    launch.add("--replay-out");
    launch.add(p.getProperty("out"));
    launch.addAll(deviceOptions(device));
    // The device's kind as recorded, where its size alone would give another (a custom-size watch or TV skin); not
    // when the replay names its own --device, which wins with its own kind.
    if (device != null && device.get("kind") instanceof String kind && kind.matches("[a-z]+") && !overrideDevice) {
      launch.add("--jvm");
      launch.add("-Dapksim.deviceKind=" + kind);
    }
    // A skin's shape (cutout, corners), before the app starts: Skinning.launch reads it, with or without that skin
    // stored here.
    if (device != null && device.get("skin") instanceof Map<?, ?> shape) {
      @SuppressWarnings("unchecked") Map<String, Object> skinShape = (Map<String, Object>) shape;
      launch.add("--jvm");
      launch.add("-Dapksim.skinShape=" + Skinning.encodeShape(skinShape));
    }
    if (clock > 0) {
      launch.add("--clock");
      launch.add(String.valueOf(clock));
    }
    return launch;
  }

  /** The viewer scrubs by wall time (w), the Host dispatches by uptime (t). Interpolate between
   * the two surrounding samples, including the checkpoint and save at the ends of the journal. */
  private static long cutoffUptime(ZipFile z, Map<String, Object> cp, Map<String, Object> window, long until,
      java.util.function.Predicate<String> allowed) throws IOException, Refused {
    long start = (long) dnum(cp.get("wall"));
    long end = window == null ? 0 : (long) dnum(window.get("to"));
    if (start <= 0 || end < start) throw new Refused("--until-ms needs a dated checkpoint and window");
    if (until > end - start) throw new Refused("--until-ms is past the recording's end (+" + (end - start) + " ms)");
    long selected = start + until;
    long before = start, after = end;
    long base = (long) dnum(cp.get("uptime"));
    long lo = base, hi = window.get("uptimeAtSave") instanceof Number n ? n.longValue() : -1;
    ZipEntry journal = z.getEntry("input.jsonl");
    if (journal != null) {
      try (BufferedReader lines = new BufferedReader(new InputStreamReader(z.getInputStream(journal), StandardCharsets.UTF_8))) {
        for (String line; (line = lines.readLine()) != null; ) {
          if (line.isBlank()) continue;
          Map<String, Object> event = map(Json.parse(line));
          if (event == null || !(event.get("t") instanceof Number time)
              || !(event.getOrDefault("w", event.get("wall")) instanceof Number wall)  // ART's say `wall`
              || wall.longValue() <= 0) throw new Refused("--until-ms needs dated input events");
          long w = wall.longValue(), t = time.longValue();
          if (t < base) continue;
          // A hosted journal must not give the tab a control command it could not send itself.
          if (allowed != null && w <= selected && event.get("cmd") instanceof List<?> cmd) {
            String lineText = String.join(" ", cmd.stream().map(String::valueOf).toList());
            if (!allowed.test(lineText)) throw new Refused("the journal contains a command this server does not allow");
          }
          if (w <= selected && w >= before) {
            before = w;
            lo = t;
          } else if (w > selected && (w < after || w == after && hi < 0)) {
            after = w;
            hi = t;
          }
        }
      }
    }
    if (selected == before) return lo;
    if (hi < 0) return lo + (selected - before);  // older recording with no uptimeAtSave
    return lo + Math.round((double) (selected - before) / (after - before) * Math.max(0, hi - lo));
  }

  /** The passwords to type, which main() hands to the launcher on a pipe, never in the launch's arguments. */
  private static Map<String, String> typed = new java.util.LinkedHashMap<>();

  /** Options with which what the app sends is kept or shown somewhere: no real password is typed then. */
  private static final java.util.Set<String> KEEPS = java.util.Set.of("--network", "--network-unmatched", "--network-inspect", "--rec", "--jvm", "--debug");

  /**
   * `--secrets store` (the default when the recording's answers are replayed): what `apksim rec secrets` kept for this
   * recording; FILE: its `s1=VALUE` lines; off: x for each. A live replay sends them to the real server, so it types
   * them only when asked by name.
   */
  private static void passwords(String how, Map<String, Object> m, String pkg, Path apk, Path state, boolean live, String input, List<String> pass)
      throws Refused, IOException {
    Map<String, Object> s = map(m.get("secrets"));
    if (s == null && how != null && !how.equals("off")) System.err.println("apksim replay: the recording types no password: --secrets is not used");
    if (s == null || input.equals("none") || "off".equals(how) || how == null && live) {
      if (s != null && how == null && live && !input.equals("none")) System.err.println("apksim replay: x is typed for passwords (a live replay types them only with --secrets store or --secrets FILE)");
      return;
    }
    String keeps = null;
    for (String p : pass) if (KEEPS.contains(p)) keeps = p;
    if (keeps != null) {
      if (how != null) throw new Refused("--secrets cannot be used with " + keeps + ", which can keep or show what the app sends");
      System.err.println("apksim replay: x is typed for passwords (" + keeps + " can keep or show what the app sends)");
      return;
    }
    if (how != null && !how.equals("store")) {
      try {
        typed = Secrets.file(Path.of(how).toAbsolutePath());
      } catch (java.nio.charset.CharacterCodingException e) {
        throw new Refused("--secrets " + how + " is not UTF-8 text");
      } catch (java.nio.file.NoSuchFileException e) {
        throw new Refused("no file at " + how);
      } catch (IOException e) {
        throw new Refused("--secrets: " + e.getMessage());
      }
      return;
    }
    String id = s.get("id") instanceof String i ? i : null;
    boolean here = id != null && id.matches(Secrets.ID) && Files.exists(Secrets.sealed(state, id));
    String signers = here ? signers(apk) : null;  // the build about to run, not what the bundle says of it
    String why = id == null ? "none were kept for it" : !here ? "they are not on this machine" : !pkg.equals(packageOf(apk)) ? "the APK is another app"
        : signers == null ? "the APK's signer cannot be read" : null;
    if (why == null) {
      try {
        typed = Secrets.kept(state, id, pkg, certs(signers));
        if (typed.isEmpty()) why = "they are not on this machine";
      } catch (IOException e) {
        why = e.getMessage();
      }
    }
    if (why == null) return;
    if (how != null) throw new Refused("no passwords for this recording: " + why);
    System.err.println("apksim replay: x is typed for the recording's passwords: " + why + " (docs/replay.md \"Passwords in a recording\")");
  }

  /**
   * The APK to replay against: `--apk` (another build must come from the same signer), else the one the manifest names
   * (`apkPath`), else one of its name beside the bundle or in the working folder, which must be the recorded build.
   */
  private static Path apk(Map<String, Object> m, Path bundle, String apkArg) throws Exception {
    String sha = (String) m.get("apkSha256");
    String name = m.get("apk") != null ? String.valueOf(m.get("apk")) : null;
    String recordedSigners = (String) m.get("apkSigners");
    if (apkArg != null) {
      Path apk = Path.of(apkArg).toAbsolutePath().normalize();
      if (!Files.isRegularFile(apk)) throw new Refused("no APK at " + apk);
      if (sha != null && sha.equals(sha256(apk))) return apk;
      // Another build: the checkpoint's data is the app's, so it goes only to a build Android would update in place.
      String signers = signers(apk);
      if (recordedSigners == null) {
        Path original = find(m, bundle, name, sha);
        recordedSigners = original != null ? signers(original) : null;
      }
      if (recordedSigners == null) {
        // The checkpoint's data is the app's own: it goes to another build only when its signer is known to match.
        throw new Refused("the recording does not say who signed its build (an older bundle) and that build is not here,"
            + " so " + apk.getFileName() + "'s signer cannot be checked; put the recorded build beside the bundle");
      } else if (signers == null || !certs(recordedSigners).equals(certs(signers))) {
        throw new Refused(apk.getFileName() + " is signed by another key than the recorded build: its data would not"
            + " carry over on a device either (" + (signers == null ? "unsigned" : signers) + " against " + recordedSigners + ")");
      }
      System.err.println("apksim replay: " + apk.getFileName() + " is another build than the recorded one (same signer)");
      return apk;
    }
    Path found = find(m, bundle, name, sha);
    if (found != null) return found;
    throw new Refused("the recorded build (" + (name != null ? name : "its APK") + (sha != null ? ", sha256 " + sha.substring(0, 12) : "")
        + ") is not at the path it was recorded from, beside the bundle or here; pass --apk APK");
  }

  /** The recorded build itself, by the manifest's path and file name, checked against its hash. */
  private static Path find(Map<String, Object> m, Path bundle, String name, String sha) throws IOException {
    List<Path> tries = new ArrayList<>();
    if (m.get("apkPath") != null) tries.add(Path.of(String.valueOf(m.get("apkPath"))));
    if (name != null && !name.contains("/")) {
      tries.add(bundle.resolveSibling(name));
      tries.add(Path.of(name).toAbsolutePath());
    }
    String other = null;
    for (Path p : tries) {
      if (!Files.isRegularFile(p)) continue;
      if (sha == null || sha.equals(sha256(p))) return p.toAbsolutePath().normalize();
      other = p.toString();
    }
    if (other != null) {
      System.err.println("apksim replay: " + other + " is another build than the recorded one (pass it as --apk to replay against it)");
    }
    return null;
  }

  /** The certificate digests of a "scheme:certs" signer string: a v2 and a v3 signature by one key are one signer. */
  private static String certs(String signers) {
    return signers.substring(signers.indexOf(':') + 1);
  }

  private static String packageOf(Path apk) {
    try {
      return ApkCache.manifestPackage(apk);
    } catch (IOException | RuntimeException e) {
      return null;
    }
  }

  private static String signers(Path apk) {
    try {
      ApkSigners.Signers s = ApkSigners.of(apk);
      return s.scheme() + ":" + String.join(",", s.certs());
    } catch (IOException | RuntimeException e) {
      return null;
    }
  }

  private static String deviceSpec(Map<String, Object> d) {
    // Older ART checkpoints stored only dpi. Prefer the original scale when both are present.
    float density = num(d.get("density"), 0f);
    if (!(density > 0 && Float.isFinite(density))) density = num(d.get("dpi"), 0f) / 160f;
    if (!(density > 0 && Float.isFinite(density))) density = 2f;
    int rotation = (int) num(d.get("rotation"), 0);
    int wDp = d.get("widthDp") != null ? (int) num(d.get("widthDp"), 0) : Math.round(num(d.get("width"), 822) / density);
    int hDp = d.get("heightDp") != null ? (int) num(d.get("heightDp"), 0) : Math.round(num(d.get("height"), 1782) / density);
    // The unrotated size: a rotated phone is still the phone preset.
    if (rotation % 2 == 1) {
      int t = wDp;
      wDp = hDp;
      hDp = t;
    }
    String spec = wDp + "x" + hDp + "@" + trim(density);
    String name = d.get("name") != null ? String.valueOf(d.get("name")) : null;
    try {
      Device preset = Device.named(name != null ? name : "phone");
      // Only when the name still gives that size (a `size` or a window resize keeps the name, not its size).
      if (preset.widthDp() == wDp && preset.heightDp() == hDp && preset.density() == density) spec = preset.name();
    } catch (IllegalArgumentException e) {
      // a size
    }
    if (name == null) {
      for (String n : new String[] {"phone", "foldable", "tablet", "desktop", "tv"}) {
        Device p = Device.named(n);
        if (p.widthDp() == wDp && p.heightDp() == hDp && p.density() == density) spec = n;
      }
    }
    return spec;
  }

  /**
   * The launch options that give the app the checkpoint's device: the preset (or a size), appearance, locale, font
   * scale, time zone and animator scale. The rotation is applied inside the process ({@link Replay}), before the stack
   * is rebuilt. Older bundles have only the size, density and qualifiers.
   */
  static List<String> deviceOptions(Map<String, Object> d) {
    List<String> o = new ArrayList<>();
    if (d == null) return o;
    o.add("--device");
    o.add(deviceSpec(d));
    String q = d.get("qualifiers") != null ? String.valueOf(d.get("qualifiers")) : "";
    if (q.contains("-night-") || q.endsWith("-night")) {
      o.add("--appearance");
      o.add("dark");
    } else if (q.contains("notnight")) {
      o.add("--appearance");
      o.add("light");
    }
    String[] parts = q.split("-");
    if (parts.length > 0 && parts[0].matches("[a-z]{2,3}")) {
      String locale = parts[0] + (parts.length > 1 && parts[1].matches("r[A-Z]{2}") ? "-" + parts[1].substring(1) : "");
      o.add("--locale");
      o.add(locale);
    }
    if (d.get("fontScale") != null) {
      o.add("--font-scale");
      o.add(trim(num(d.get("fontScale"), 1f)));
    }
    if (d.get("timezone") != null) {
      o.add("--timezone");
      o.add(String.valueOf(d.get("timezone")));
    }
    if (d.get("features") instanceof List<?> fs) {
      for (Object f : fs) {
        if (!String.valueOf(f).matches("[A-Za-z0-9._-]+(=false)?")) continue;  // a feature name, nothing else
        o.add("--feature");
        o.add(String.valueOf(f));
      }
    }
    if (Boolean.TRUE.equals(d.get("launcher"))) o.add("--launcher");
    if (Boolean.TRUE.equals(d.get("glasses"))) o.add("--glasses");
    if (d.get("animScale") != null && num(d.get("animScale"), 1f) != 1f) {
      o.add("--anim-scale");
      o.add(trim(num(d.get("animScale"), 1f)));
    }
    return o;
  }

  /**
   * Replays that have ended: their unpacked bundle (`STATE/replay/rpX`, at least 10 minutes old) and their data slot,
   * unless an instance still holds the slot's lock (a replay a person took over with --control).
   */
  private static void sweep(Path state) {
    Path root = state.resolve("replay");
    if (!Files.isDirectory(root)) return;
    try (var dirs = Files.list(root)) {
      for (Path dir : (Iterable<Path>) dirs::iterator) {
        String id = dir.getFileName().toString();
        if (!id.matches("rp[0-9a-f]{12}")) continue;
        try {
          if (System.currentTimeMillis() - Files.getLastModifiedTime(dir).toMillis() < 10 * 60_000L) continue;
        } catch (IOException e) {
          continue;
        }
        boolean inUse = false;
        List<Path> slots = new ArrayList<>();
        Path data = state.resolve("cache").resolve("data");
        if (Files.isDirectory(data)) {
          try (var pkgs = Files.list(data)) {
            for (Path pkg : (Iterable<Path>) pkgs::iterator) {
              Path slot = pkg.resolve(id + "-0");
              if (!Files.isDirectory(slot)) continue;
              slots.add(slot);
              Path lock = slot.resolve(".lock");
              if (Files.exists(lock)) {
                try (FileChannel ch = FileChannel.open(lock, StandardOpenOption.WRITE); FileLock l = ch.tryLock()) {
                  if (l == null) inUse = true;
                } catch (IOException | java.nio.channels.OverlappingFileLockException e) {
                  inUse = true;
                }
              }
            }
          }
        }
        if (inUse) continue;
        for (Path s : slots) {
          Storage.deleteTree(s);
          Storage.deleteTree(s.resolveSibling(s.getFileName() + ".device"));
        }
        Storage.deleteTree(dir);
      }
    } catch (IOException e) {
      // next time
    }
  }

  private static String stem(Path bundle) {
    String n = bundle.getFileName().toString();
    return n.endsWith(".apkrec") ? n.substring(0, n.length() - 7) : n;
  }

  private static byte[] random(int n) throws java.security.NoSuchAlgorithmException {
    byte[] b = new byte[n];
    new java.security.SecureRandom().nextBytes(b);
    return b;
  }

  private static String need(String[] a, int i) throws Refused {
    if (i >= a.length) throw new Refused("option " + a[i - 1] + " needs a value; " + USAGE);
    return a[i];
  }

  private static String text(ZipFile z, String name) throws IOException, Refused {
    ZipEntry e = z.getEntry(name);
    if (e == null) throw new Refused("no " + name + " in the bundle");
    try (InputStream in = z.getInputStream(e)) {
      return new String(in.readAllBytes(), StandardCharsets.UTF_8);
    }
  }

  @SuppressWarnings("unchecked")
  static Map<String, Object> map(Object o) {
    return o instanceof Map<?, ?> m ? (Map<String, Object>) m : null;
  }

  static double dnum(Object o) {
    return o instanceof Number n ? n.doubleValue() : 0;
  }

  static float num(Object o, float dflt) {
    return o instanceof Number n ? n.floatValue() : dflt;
  }

  private static String trim(float f) {
    return f == Math.rint(f) ? String.valueOf((int) f) : String.valueOf(f);
  }

  static String sha256(Path p) throws IOException {
    try (InputStream in = Files.newInputStream(p)) {
      MessageDigest md = MessageDigest.getInstance("SHA-256");
      byte[] buf = new byte[1 << 16];
      int n;
      while ((n = in.read(buf)) > 0) md.update(buf, 0, n);
      return HexFormat.of().formatHex(md.digest());
    } catch (java.security.NoSuchAlgorithmException e) {
      throw new IllegalStateException(e);
    }
  }
}
