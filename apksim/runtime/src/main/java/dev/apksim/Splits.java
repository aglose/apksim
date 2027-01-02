package dev.apksim;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Enumeration;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * An app delivered as splits: a base APK and its configuration (language, density, ABI) and feature splits, as Play
 * installs an app bundle. Launched from an archive (bundletool's `.apks`, APKPure's `.xapk`, APKMirror's `.apkm`) or a
 * folder of APKs, and seen as one app, as Android sees a package installed with several APKs: the base's manifest, its
 * resource tables and each split's (ApplicationInfo.splitSourceDirs: {@link ShadowSimPackageParser}, so the framework's
 * ResourcesManager adds them to the app's AssetManager through apksim's copy of CppApkAssets), DEX files from every
 * split after the base's ({@link AppClasses}), native libraries from the ABI split ({@link ElfLoader}).
 *
 * <p>Which APK is the base and what each split is comes from each APK's manifest (its `split` attribute), not from file
 * names, which every format spells its own way. Configuration splits for another ABI (`config.x86_64` on a Mac) are left
 * out, as Play leaves them out; every language and density split is kept, so changing the locale or the density at
 * run time finds its resources (Play installs the device's own, and fetches others on a change). An archive is unpacked
 * into its {@link ApkCache} entry's `splits-1/` folder once: the entry is keyed by the archive's central directory, which
 * holds every inner APK's CRC and size, and a folder's by every APK's own key, so the entry is the set's.
 * docs/internals/translator-and-caches.md "Split APKs".
 */
public final class Splits {
  /**
   * The base and the splits a launch runs. Names are the manifests' split names ("config.de", "feature"). {@code others}
   * are the ABI splits left out, for other CPUs: only to say why a library is missing (ElfLoader).
   */
  public record Apks(Path base, List<Path> splits, List<String> names, List<Path> others) {}

  /** At most this many APKs in an archive or folder (bundletool's largest sets have a few dozen). */
  private static final int MAX_APKS = 256;
  /** And a manifest of at most 1 MB, as ApkCache.manifestPackage reads one. */
  private static final int MAX_MANIFEST = 1 << 20;
  private static final java.util.Set<String> ABIS = java.util.Set.of("armeabi", "armeabi_v7a", "arm64_v8a", "x86", "x86_64",
      "mips", "mips64", "riscv64");

  private static final String OTHERS = "apksim.splits.otherAbi";

  private static volatile Apks current;
  /**
   * The entry's folder an archive is unpacked into, named for how this apksim chooses what to unpack (a newer one that
   * chooses otherwise uses a folder of its own rather than another's choice).
   */
  static final String UNPACKED = "splits-1";
  /** The device's API level (Robolectric's SDK, SimRunner.buildGlobalConfig), for bundletool's variants. */
  private static final int SDK = 37;

  private Splits() {}

  /** Whether a launch's target is a set of APKs rather than one: an `.apks`, `.xapk` or `.apkm` archive, or a folder. */
  public static boolean isSet(Path p) {
    String n = p.getFileName() == null ? "" : p.getFileName().toString().toLowerCase(Locale.ROOT);
    return n.endsWith(".apks") || n.endsWith(".xapk") || n.endsWith(".apkm") || Files.isDirectory(p);
  }

  /** This launch's set, or null when it runs a single APK. */
  static Apks current() {
    Apks s = current;
    if (s != null) return s;
    String prop = System.getProperty("apksim.splits");
    String apk = System.getProperty("apksim.apk");
    if (prop == null || apk == null) return null;
    List<Path> paths = new ArrayList<>();
    List<String> names = new ArrayList<>();
    for (String part : prop.split("\n")) {
      int eq = part.indexOf('=');
      if (eq <= 0) continue;
      names.add(part.substring(0, eq));
      paths.add(Path.of(part.substring(eq + 1)));
    }
    return current = new Apks(Path.of(apk), List.copyOf(paths), List.copyOf(names),
        System.getProperty(OTHERS, "").lines().map(Path::of).toList());
  }

  /** Publishes the set for the rest of the launch (the sandbox's code reads it as a system property). */
  static void publish(Apks s) {
    current = s;
    StringBuilder b = new StringBuilder();
    for (int i = 0; i < s.splits.size(); i++) {
      if (b.length() > 0) b.append('\n');  // a path may hold ':', never a line break the launcher passes
      b.append(s.names.get(i)).append('=').append(s.splits.get(i));
    }
    System.setProperty("apksim.splits", b.toString());
    System.setProperty(OTHERS, String.join("\n", s.others.stream().map(Path::toString).toList()));
  }

  /** The split APKs after the base, in the set's order (empty for a single APK). */
  static List<Path> splitPaths() {
    Apks s = current();
    return s == null ? List.of() : s.splits;
  }

  public static List<Path> apksIn(Path dir) throws IOException {
    List<Path> out = new ArrayList<>();
    try (var s = Files.list(dir)) {
      for (Path p : (Iterable<Path>) s::iterator) {
        if (p.getFileName().toString().toLowerCase(Locale.ROOT).endsWith(".apk") && Files.isRegularFile(p)) out.add(p);
      }
    }
    if (out.size() > MAX_APKS) throw new IOException("more than " + MAX_APKS + " APKs in " + dir);
    Collections.sort(out);
    return out;
  }

  /**
   * The set a launch target names: a folder's APKs where they are, an archive's unpacked into `entry/splits-1` (once; a
   * launch that finds them there takes them as they are).
   */
  static Apks open(Path target, Path entry) throws IOException {
    return open(target, entry, ownAbiSplit());
  }

  /** ART runs Android ARM64 libraries even on a different host CPU. */
  public static Apks open(Path target, Path entry, String abiSplit) throws IOException {
    List<Path> apks;
    if (Files.isDirectory(target)) {
      apks = apksIn(target);
    } else {
      apks = unpack(target, entry.resolve(UNPACKED));
    }
    return choose(apks, target, abiSplit);
  }

  /**
   * The APKs of an archive, written into `dir` under names of apksim's own (never the archive's, which could point
   * anywhere: `../x`). bundletool's `standalones/`, `instant/` and `system/` folders hold whole-app APKs for other
   * devices and are left out; a `universal.apk` alone (bundletool --mode=universal) is a single APK.
   */
  private static List<Path> unpack(Path archive, Path dir) throws IOException {
    Path done = dir.resolve(".done");
    if (Files.isRegularFile(done)) {
      List<Path> out = new ArrayList<>();
      for (String line : Files.readAllLines(done)) if (!line.isBlank()) out.add(dir.resolve(line.trim()));
      return out;
    }
    Files.createDirectories(dir.getParent());
    Path tmp = Files.createTempDirectory(dir.getParent(), UNPACKED + ".");
    List<String> written = new ArrayList<>();
    try (ZipFile zip = new ZipFile(archive.toFile())) {
      // bundletool's table of contents: which of its APKs are the splits for this device's SDK (a set can hold several
      // variants: base-master.apk for one range of SDKs, base-master_2.apk for another).
      java.util.Set<String> variant = null;
      ZipEntry toc = zip.getEntry("toc.pb");
      if (toc != null && toc.getSize() >= 0 && toc.getSize() <= MAX_MANIFEST) {
        try (InputStream in = zip.getInputStream(toc)) {
          variant = Toc.splitsFor(in.readNBytes(MAX_MANIFEST + 1), SDK);
        } catch (RuntimeException e) {
          variant = null;  // not one this reader knows: every split APK, as for another format
        }
      }
      List<ZipEntry> apks = new ArrayList<>();
      for (Enumeration<? extends ZipEntry> en = zip.entries(); en.hasMoreElements(); ) {
        ZipEntry e = en.nextElement();
        String n = e.getName().replace('\\', '/');
        if (e.isDirectory() || !n.toLowerCase(Locale.ROOT).endsWith(".apk")) continue;
        if (variant != null ? !variant.contains(n)
            : n.startsWith("standalones/") || n.startsWith("instant/") || n.startsWith("system/")) continue;
        apks.add(e);
      }
      if (apks.size() > MAX_APKS) throw new IOException("more than " + MAX_APKS + " APKs in " + archive.getFileName());
      for (int i = 0; i < apks.size(); i++) {
        Path file = tmp.resolve(String.format("%03d.apk", i));
        try (InputStream in = zip.getInputStream(apks.get(i)); OutputStream out = Files.newOutputStream(file)) {
          in.transferTo(out);
        }
        // Named as a device names an installed package's APKs (base.apk, split_config.de.apk), from the manifest.
        String split = info(file).split;
        String name = split.isEmpty() ? "base.apk" : "split_" + split.replaceAll("[^A-Za-z0-9._-]", "_") + ".apk";
        if (written.contains(name)) name = file.getFileName().toString();  // a second base or split of that name: choose refuses it
        else Files.move(file, tmp.resolve(name));
        written.add(name);
      }
    } catch (java.util.zip.ZipException e) {
      discard(tmp);
      throw new IOException(archive.getFileName() + " could not be read as a ZIP archive (" + e.getMessage() + ")"
          + (archive.getFileName().toString().toLowerCase(Locale.ROOT).endsWith(".apkm")
              ? "; an encrypted .apkm needs APKMirror's installer to unpack it" : ""));
    } catch (IOException | RuntimeException e) {
      discard(tmp);
      throw e;
    }
    Files.writeString(tmp.resolve(".done"), String.join("\n", written) + "\n");
    try {
      // Another launch of the same archive may have unpacked it meanwhile: its copy is the same, so either is kept.
      Files.move(tmp, dir, StandardCopyOption.ATOMIC_MOVE);
    } catch (IOException e) {
      discard(tmp);
      if (!Files.isRegularFile(done)) throw e;
    }
    List<Path> out = new ArrayList<>();
    for (String n : written) out.add(dir.resolve(n));
    return out;
  }

  /** Only files named by the unpacker live directly under this temporary directory. */
  private static void discard(Path tmp) {
    try (var files = Files.newDirectoryStream(tmp)) {
      for (Path file : files) Files.deleteIfExists(file);
    } catch (IOException ignored) {}
    try { Files.deleteIfExists(tmp); } catch (IOException ignored) {}
  }

  /** What an APK's manifest says of it: its package and split name ("" for a base). */
  private record Info(String pkg, String split) {}

  private static Info info(Path apk) throws IOException {
    byte[] raw;
    try (ZipFile zip = new ZipFile(apk.toFile())) {
      ZipEntry e = zip.getEntry("AndroidManifest.xml");
      if (e == null) throw new IOException(apk.getFileName() + " has no AndroidManifest.xml");
      try (InputStream in = zip.getInputStream(e)) {
        raw = in.readNBytes(MAX_MANIFEST + 1);
      }
    }
    if (raw.length > MAX_MANIFEST) throw new IOException(apk.getFileName() + "'s manifest is over 1 MB");
    Map<String, String> attrs = new LinkedHashMap<>();
    try {
      Axml.parse(raw, 1, false, (name, a) -> {
        if (name.equals("manifest")) attrs.putAll(a);
      });
    } catch (RuntimeException e) {
      throw new IOException(apk.getFileName() + "'s manifest could not be read: " + e.getMessage());
    }
    String pkg = attrs.getOrDefault("package", "");
    if (pkg.isEmpty()) throw new IOException(apk.getFileName() + "'s manifest names no package");
    return new Info(pkg, attrs.getOrDefault("split", ""));
  }

  /** The base (the one APK with no split name) and the splits that go with it on this machine. */
  static Apks choose(List<Path> apks, Path target) throws IOException {
    return choose(apks, target, ownAbiSplit());
  }

  private static Apks choose(List<Path> apks, Path target, String abi) throws IOException {
    if (apks.isEmpty()) throw new IOException("no APKs in " + target.getFileName());
    Path base = null;
    String pkg = null;
    Map<Path, Info> infos = new LinkedHashMap<>();
    for (Path p : apks) {
      Info i = info(p);
      infos.put(p, i);
      if (i.split.isEmpty()) {
        if (base != null) {
          throw new IOException(target.getFileName() + " holds more than one base APK (" + pkg + ", " + i.pkg
              + "): one app's splits only");
        }
        base = p;
        pkg = i.pkg;
      }
    }
    if (base == null) throw new IOException("no base APK in " + target.getFileName() + " (every APK is a split)");
    List<Path> splits = new ArrayList<>();
    List<String> names = new ArrayList<>();
    List<String> dropped = new ArrayList<>();
    List<Path> others = new ArrayList<>();
    java.util.Set<String> seen = new java.util.HashSet<>();
    for (Map.Entry<Path, Info> e : infos.entrySet()) {
      Info i = e.getValue();
      if (e.getKey().equals(base)) continue;
      if (!i.pkg.equals(pkg)) throw new IOException("a split of " + i.pkg + " beside the base of " + pkg + " in " + target.getFileName());
      if (!seen.add(i.split)) throw new IOException("two splits named " + i.split + " in " + target.getFileName());
      if (isOtherAbi(i.split, abi)) {
        dropped.add(i.split);
        others.add(e.getKey());
        continue;
      }
      splits.add(e.getKey());
      names.add(i.split);
    }
    if (!Boolean.getBoolean("apksim.quiet")) {
      System.err.println("[apksim] " + target.getFileName() + ": " + pkg + ", base and " + splits.size() + " split"
          + (splits.size() == 1 ? "" : "s")
          + (names.isEmpty() ? "" : " (" + String.join(", ", names.subList(0, Math.min(8, names.size())))
              + (names.size() > 8 ? " and " + (names.size() - 8) + " more" : "") + ")")
          + (dropped.isEmpty() ? "" : "; left out for another ABI: " + String.join(", ", dropped)));
    }
    return new Apks(base, List.copyOf(splits), List.copyOf(names), List.copyOf(others));
  }

  /** A configuration split for an ABI other than this machine's ("config.x86_64" on a Mac). */
  static boolean isOtherAbi(String split, String ownAbiSplit) {
    return split.startsWith("config.") && ABIS.contains(split.substring(7)) && !split.equals(ownAbiSplit);
  }

  /** {package, split name} of an APK, for adb's install-multiple. */
  static String[] packageAndSplit(Path apk) throws IOException {
    Info i = info(apk);
    return new String[] {i.pkg, i.split};
  }

  /** The own ABI's split name on this machine ("config.arm64_v8a"). */
  static String ownAbiSplit() {
    return "config." + HostOs.apkAbi().replace('-', '_');
  }

  static List<Path> all(Apks s) {
    List<Path> out = new ArrayList<>(s.splits.size() + 1);
    out.add(s.base);
    out.addAll(s.splits);
    return out;
  }

  /**
   * bundletool's `toc.pb` (a BuildApksResult message), read with a bare protobuf wire-format reader: no protobuf
   * library on the class path. Only what choosing a variant needs: each Variant's (field 1) SDK targeting
   * (targeting 1, sdk_version_targeting 1, value 1, min 1, Int32Value 1) and its ApkSets' (2) ApkDescriptions' (2)
   * paths (2), those with split metadata (3) only.
   */
  static final class Toc {
    private final byte[] b;
    private int p;
    private final int end;

    private Toc(byte[] b, int from, int to) {
      this.b = b;
      this.p = from;
      this.end = to;
    }

    /**
     * The paths of the split APKs of the variant for this SDK: the one with the highest minimum SDK not above it, among
     * those made of splits. Null when there is no such variant (the caller then takes every split APK).
     */
    static java.util.Set<String> splitsFor(byte[] toc, int sdk) {
      java.util.Set<String> best = null;
      int bestMin = -1;
      Toc r = new Toc(toc, 0, toc.length);
      while (r.more()) {
        int tag = r.tag();
        if (tag >>> 3 == 1 && (tag & 7) == 2) {
          Toc v = r.sub();
          int min = 0;
          java.util.Set<String> paths = new java.util.LinkedHashSet<>();
          while (v.more()) {
            int vt = v.tag();
            if (vt >>> 3 == 1 && (vt & 7) == 2) min = Math.max(min, minSdk(v.sub()));
            else if (vt >>> 3 == 2 && (vt & 7) == 2) splitPaths(v.sub(), paths);
            else v.skip(vt);
          }
          if (!paths.isEmpty() && min <= sdk && min > bestMin) {
            best = paths;
            bestMin = min;
          }
        } else {
          r.skip(tag);
        }
      }
      return best;
    }

    /** VariantTargeting: the lowest of its sdk_version_targeting values' minimums (0 when it names none). */
    private static int minSdk(Toc targeting) {
      int min = Integer.MAX_VALUE;
      while (targeting.more()) {
        int t = targeting.tag();
        if (t >>> 3 != 1 || (t & 7) != 2) {
          targeting.skip(t);
          continue;
        }
        Toc sdkTargeting = targeting.sub();
        while (sdkTargeting.more()) {
          int st = sdkTargeting.tag();
          if (st >>> 3 != 1 || (st & 7) != 2) {
            sdkTargeting.skip(st);
            continue;
          }
          Toc version = sdkTargeting.sub();
          while (version.more()) {
            int vt = version.tag();
            if (vt >>> 3 != 1 || (vt & 7) != 2) {
              version.skip(vt);
              continue;
            }
            Toc int32 = version.sub();
            int value = 0;
            while (int32.more()) {
              int it = int32.tag();
              if (it == (1 << 3)) value = (int) int32.varint();
              else int32.skip(it);
            }
            min = Math.min(min, value);
          }
        }
      }
      return min == Integer.MAX_VALUE ? 0 : min;
    }

    /** ApkSet: the paths of its split APKs. */
    private static void splitPaths(Toc apkSet, java.util.Set<String> out) {
      while (apkSet.more()) {
        int t = apkSet.tag();
        if (t >>> 3 != 2 || (t & 7) != 2) {
          apkSet.skip(t);
          continue;
        }
        Toc d = apkSet.sub();
        String path = null;
        boolean split = false;
        while (d.more()) {
          int dt = d.tag();
          if (dt >>> 3 == 2 && (dt & 7) == 2) {
            Toc s = d.sub();
            path = new String(s.b, s.p, s.end - s.p, java.nio.charset.StandardCharsets.UTF_8);
          } else if (dt >>> 3 == 3 && (dt & 7) == 2) {
            d.sub();
            split = true;
          } else {
            d.skip(dt);
          }
        }
        if (split && path != null) out.add(path);
      }
    }

    private boolean more() {
      return p < end;
    }

    private int tag() {
      long t = varint();
      if (t <= 0 || t > Integer.MAX_VALUE) throw new IllegalArgumentException("bad tag");
      return (int) t;
    }

    private long varint() {
      long v = 0;
      for (int shift = 0; shift < 64; shift += 7) {
        if (p >= end) throw new IllegalArgumentException("truncated");
        int x = b[p++] & 0xff;
        v |= (long) (x & 0x7f) << shift;
        if (x < 0x80) return v;
      }
      throw new IllegalArgumentException("bad varint");
    }

    /** A length-delimited field's bytes, as a reader of their own. */
    private Toc sub() {
      long len = varint();
      if (len < 0 || len > end - p) throw new IllegalArgumentException("bad length");
      Toc s = new Toc(b, p, p + (int) len);
      p += (int) len;
      return s;
    }

    private void skip(int tag) {
      switch (tag & 7) {
        case 0 -> varint();
        case 1 -> advance(8);
        case 2 -> sub();
        case 5 -> advance(4);
        default -> throw new IllegalArgumentException("wire type " + (tag & 7));
      }
    }

    private void advance(int n) {
      if (n > end - p) throw new IllegalArgumentException("truncated");
      p += n;
    }
  }
}
