package dev.apksim;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.UncheckedIOException;
import java.lang.management.ManagementFactory;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.stream.IntStream;
import java.util.zip.DataFormatException;
import java.util.zip.Deflater;
import java.util.zip.DeflaterOutputStream;
import java.util.zip.Inflater;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * Checks the baseline-profile reader ({@link BaselineProfile}; scripts/check-baseline-profile.sh, CI). A first launch
 * with no load hints translates ahead the classes an APK's profile names ({@code AppClasses.queueProfile}), so a
 * misread sends that work to the wrong classes, and a file the reader cannot read must cost the launch nothing but the
 * profile. Profiles encoded here as androidx.profileinstaller's ProfileTranscoder writes ART's V010_P come back field
 * for field: keys ({@code base.apk!classes2.dex} as {@code classes2.dex}), checksums (some negative), class indices
 * summed from unsigned u16 deltas that start from 0 again in each DEX file, the hot-method regions skipped, and only
 * the startup half of method bitmaps of every length mod 8 (each rounded up to a byte as a whole, not by halves); in
 * 255 DEX files, the most a u8 count holds, and in a DEX file of 65,536 methods and 65,535 classes, the most it has and
 * a u16 count holds. Malformed files (another magic or version; every cut of the file, of its zlib stream and of its
 * body; sizes and counts past the file or the body; a body over 16 MB; a corrupt zlib stream, one that asks for a
 * preset dictionary and one that ends early with bytes after it) throw what queueProfile catches (IOException or
 * RuntimeException) within seconds: never an Error, a list, a parse that spins, or an allocation of the size a file
 * claims. Each APK given has a profile naming its classes*.dex entries by their zip CRC-32 (what ART keeps for a DEX
 * file in an APK, and what queueProfile matches), with indices inside each DEX file's tables; an APK that is not there
 * fails.
 */
public final class BaselineProfileCheck {
  private static final byte[] V010 = {'0', '1', '0', 0};
  /** BaselineProfile's limit on a body (its own constant is private). */
  private static final int MAX_BODY = 16 << 20;
  /** A parse here takes a few milliseconds at most: one still running after this never ends. */
  private static final int PARSE_TIMEOUT_S = 5;
  /** HotSpot's, which counts what a thread allocates (null on a JVM without it: main says so). */
  private static final com.sun.management.ThreadMXBean THREADS =
      ManagementFactory.getThreadMXBean() instanceof com.sun.management.ThreadMXBean t ? t : null;
  private static final ExecutorService WORKER = Executors.newSingleThreadExecutor(r -> {
    Thread t = new Thread(r, "apksim-profile-check");
    t.setDaemon(true);
    return t;
  });

  /** A DEX file's part of a profile as this check writes it, method and class indices ascending. */
  private record Part(String key, String name, int checksum, int methods, int[] hot, int[] classes, int[] startup,
      int[] postStartup) {}

  // 13 and 70 methods, not multiples of 4: each bitmap ends inside a byte, and its post-startup half starts inside one.
  // Methods 5 and 9 (33 in the second) are startup and post-startup, 2 and 7 (1, 64 and 68) post-startup only; the hot
  // ones are neither. The class deltas 39,699 and 25,535 are over 32,767, so a signed read changes them.
  private static final Part ONE = new Part("classes.dex", "classes.dex", 0xcafebabe, 13, new int[] {1, 4, 10},
      new int[] {5, 6, 300, 301, 40000, 65535}, new int[] {0, 5, 9, 12}, new int[] {2, 5, 7, 9});
  private static final Part TWO = new Part("base.apk!classes2.dex", "classes2.dex", 0x1234abcd, 70, new int[] {3},
      new int[] {}, new int[] {0, 33, 69}, new int[] {1, 33, 64, 68});
  private static final List<Part> PARTS = List.of(ONE, TWO);
  /** 255 DEX files ({@link #many}), the most a profile's u8 count holds. */
  private static final List<Part> MANY = IntStream.range(0, 255).mapToObj(BaselineProfileCheck::many).toList();
  /**
   * 65,536 methods, the most a DEX file has, and 65,535 classes, the most a u16 count holds (all but one of its type
   * indices, 0 and 65,535 among them): still read, and its bitmap's halves meet at a byte boundary.
   */
  private static final Part LARGEST = new Part("classes3.dex", "classes3.dex", 0x80000000, 65536, new int[] {65535},
      IntStream.rangeClosed(0, 65535).filter(t -> t != 40000).toArray(), new int[] {65535}, new int[] {0, 65535});

  private static int refused;
  private static final Map<String, Integer> THROWN = new TreeMap<>();

  private BaselineProfileCheck() {}

  /**
   * Part i of {@link #MANY}: i + 1 methods (bitmaps of every length mod 8, so one rounded up wrongly misplaces the next
   * part's data), a hot method, startup and post-startup ones, and classes (the second's from 0 to 65,535, the most a
   * delta spans) in all but every seventh, so that deltas carried over from the part before would show.
   */
  private static Part many(int i) {
    int n = i + 1;
    String name = i == 0 ? "classes.dex" : "classes" + n + ".dex";
    int[] classes = i == 1 ? new int[] {0, 65535} : i % 7 == 6 ? new int[0] : new int[] {i, 2 * i + 1, 300 + 7 * i};
    int[] startup = n == 1 ? new int[] {0} : new int[] {0, n - 1};
    int[] postStartup = n < 3 ? new int[] {n - 1} : new int[] {n / 2, n - 1};
    String key = i % 2 == 1 ? "base.apk!" + name : name;
    return new Part(key, name, 0x9e3779b9 * n, n, new int[] {n / 3}, classes, startup, postStartup);
  }

  public static void main(String[] args) {
    if (THREADS == null || !THREADS.isThreadAllocatedMemorySupported()) {
      fail("this JVM cannot count what a thread allocates");
    }
    THREADS.setThreadAllocatedMemoryEnabled(true);
    roundTrip();
    malformed();
    if (args.length == 0) System.out.println("real profiles: skipped (no APK given)");
    for (String apk : args) real(apk);
  }

  /** {@link #PARTS}, {@link #MANY}, and a DEX file of {@link #LARGEST} on its own, encoded and read back. */
  private static void roundTrip() {
    Map<String, List<Part>> trips = new LinkedHashMap<>();
    trips.put("the round trip", PARTS);
    trips.put("the round trip of 255 DEX files (the most a u8 count holds)", MANY);
    trips.put("the round trip of a DEX file with 65,536 methods and 65,535 classes (the most)", List.of(LARGEST));
    trips.forEach((what, parts) -> {
      Outcome o = parse(file(parts, body(parts)), what);
      if (o.thrown() != null) fail(what + ": a profile as profileinstaller writes one was refused: " + o.thrown());
      matches(o.dexes(), parts, what);
    });
    System.out.println("round trips: every field as written, in " + PARTS.size() + " DEX files, in " + MANY.size()
        + " and in one of 65,536 methods and 65,535 classes");
  }

  /** The reader's list for some parts: names, checksums, classes and startup methods, in the file's order. */
  private static void matches(List<BaselineProfile.Dex> got, List<Part> parts, String what) {
    if (got.size() != parts.size()) fail(what + ": " + count(got.size(), "DEX file") + ", not " + parts.size());
    for (int i = 0; i < parts.size(); i++) {
      Part p = parts.get(i);
      BaselineProfile.Dex d = got.get(i);
      String n = what + ": " + p.name();
      // The reader reaches a part's data past the parts before it: hot methods, classes, and 2 bits a method.
      String after = i == 0 ? "" : "; it follows " + parts.get(i - 1).name() + "'s, whose bitmap takes "
          + count(bitmapBytes(parts.get(i - 1).methods()), "byte") + " for "
          + count(parts.get(i - 1).methods(), "method");
      if (!d.name().equals(p.name())) {
        fail(what + ": the key " + p.key() + " came back as " + d.name() + ", not " + p.name()
            + " (what follows its '!')");
      }
      if (d.checksum() != p.checksum()) {
        fail(String.format("%s's checksum came back as %08x, not %08x", n, d.checksum(), p.checksum()));
      }
      if (!Arrays.equals(d.classTypes(), p.classes())) {
        // Deltas that went on from the parts before: each part's are summed from 0 again.
        int carried = parts.subList(0, i).stream()
            .mapToInt(q -> q.classes().length == 0 ? 0 : q.classes()[q.classes().length - 1]).sum();
        String why = Arrays.equals(d.classTypes(), deltas(p.classes()))
            ? "the u16 deltas were taken as indices, not summed"
            : carried != 0 && Arrays.equals(d.classTypes(), Arrays.stream(p.classes()).map(c -> c + carried).toArray())
            ? "the deltas were summed on from the DEX files before, not from 0 in each"
            : "written as unsigned u16 deltas after a " + 4 * p.hot().length
            + "-byte hot-method region, which is skipped" + after;
        fail(n + "'s class type indices came back as " + shown(d.classTypes()) + ", not " + shown(p.classes()) + " ("
            + why + ")");
      }
      if (!Arrays.equals(d.startupMethods(), p.startup())) {
        int[] either = IntStream.concat(Arrays.stream(p.startup()), Arrays.stream(p.postStartup())).distinct().sorted()
            .toArray();
        String why = Arrays.equals(d.startupMethods(), either)
            ? "post-startup methods were read as startup ones: the bitmap's second half, from bit " + p.methods()
            : Arrays.equals(d.startupMethods(), p.postStartup()) ? "the bitmap's post-startup half was read instead"
            : "bits 0 to " + (p.methods() - 1) + " of a " + bitmapBytes(p.methods()) + "-byte bitmap, least significant"
            + " bit first; post-startup ones from bit " + p.methods() + after;
        fail(n + "'s startup methods came back as " + shown(d.startupMethods()) + ", not " + shown(p.startup()) + " ("
            + why + ")");
      }
    }
  }

  /** Files the reader must refuse: each must throw what queueProfile catches, and in time. */
  private static void malformed() {
    byte[] body = body(PARTS), good = file(body), z = zlib(body);
    for (String magic : new String[] {"prof", "dex\n", "PRO\0"}) {
      refuse(with(good, 0, magic.getBytes(StandardCharsets.ISO_8859_1)),
          "a file whose magic is " + magic.replace("\0", "\\0").replace("\n", "\\n") + ", not pro\\0");
    }
    for (String version : new String[] {"001", "005", "009", "015"}) {
      refuse(with(good, 4, (version + "\0").getBytes(StandardCharsets.ISO_8859_1)),
          "a profile of version " + version + " (V010_P's layout under another version)");
    }
    for (int k = 0; k < good.length; k++) {
      refuse(Arrays.copyOf(good, k), "the file cut to " + k + " of " + good.length + " bytes");
    }
    for (long v : new long[] {z.length + 1L, 0x80000000L, 0xffffffffL}) {
      refuse(with(good, 13, 4, v), "a zlib stream size of " + v + " in a file holding " + z.length);
    }
    for (long v : new long[] {MAX_BODY + 1L, 0x7fffffffL, 0x80000000L, 0xffffffffL}) {
      String what = "a body size of " + v + " (over 16 MB)";
      Outcome o = refuse(with(good, 9, 4, v), what);
      if (!(o.thrown() instanceof IOException)) fail(what + ": threw " + o.thrown() + ", not an IOException");
      if (o.allocated() > 1 << 20) fail(what + ": " + o.allocated() + " bytes allocated before it was refused");
    }
    for (long v : new long[] {body.length + 1L, body.length - 1L}) {
      refuse(with(good, 9, 4, v), "a body size of " + v + " for a zlib stream holding " + body.length);
    }
    for (int k = 0; k < z.length; k++) {
      String what = "the zlib stream cut to " + k + " of " + z.length + " bytes (its size field " + k + ")";
      byte[] cut = file(V010, PARTS.size(), body.length, Arrays.copyOf(z, k));
      if (inflated(z, k, body.length) < body.length) {
        refuse(cut, what);
      } else {
        // The body is whole and only the stream's end (its Adler-32) is gone: read or refused, either is right.
        Outcome o = parse(cut, what);
        if (o.thrown() == null) matches(o.dexes(), PARTS, what);
        else caught(o, what);
      }
    }
    for (int k = 0; k < body.length; k++) {
      refuse(file(Arrays.copyOf(body, k)), "the body cut to " + k + " of " + body.length + " bytes (sizes to match)");
    }
    // Streams inflate cannot finish: a corrupt one (DataFormatException), and two on which it stops with input left
    // (asking for a dictionary; past the stream's end), which a loop that waits only for more input spins on.
    byte[] corrupt = z.clone();
    corrupt[1] ^= 1;  // (CMF * 256 + FLG) % 31 is no longer 0
    refuse(file(V010, PARTS.size(), body.length, corrupt), "a corrupt zlib stream (its header check fails)");
    refuse(file(V010, PARTS.size(), body.length, zlib(body, "classes.dex".getBytes(StandardCharsets.UTF_8))),
        "a zlib stream that asks for a preset dictionary");
    refuse(file(V010, PARTS.size(), body.length + 1L, Arrays.copyOf(z, z.length + 4)),
        "a body size of " + (body.length + 1) + " for a zlib stream that ends after " + body.length
        + " bytes and is followed by 4 more inside its size");
    refuse(with(good, 8, 1, 255), "a DEX count of 255 for a body with " + PARTS.size());
    for (int i = 0; i < PARTS.size(); i++) {
      Part p = PARTS.get(i);
      int h = headerAt(i);
      String n = p.name() + "'s header: ";
      refuse(file(with(body, h, 2, 0xffff)), n + "a key size of 65535, past the body");
      for (long v : new long[] {p.classes().length + 1L, 0xffff}) {
        refuse(file(with(body, h + 2, 2, v)), n + "a class count of " + v + ", not " + p.classes().length
            + ", past the body");
      }
      for (long v : new long[] {4L * p.hot().length + 2, body.length + 1L, 0x80000000L, 0xfffffff0L}) {
        refuse(file(with(body, h + 4, 4, v)), n + "a hot-method region of " + v + " bytes, not " + 4 * p.hot().length
            + ", past the body");
      }
      for (long v : new long[] {p.methods() + 4L, 65537, 0x80000000L, 0xffffffffL}) {
        refuse(file(with(body, h + 12, 4, v)), n + "a method count of " + v + ", not " + p.methods()
            + ", past the body");
      }
    }
    System.out.println("malformed files: " + refused + " refused " + THROWN + ", bodies over 16 MB before allocating");
  }

  /** An APK's own profile: its parts name the APK's DEX files by zip CRC-32, with indices inside their tables. */
  private static void real(String path) {
    Path apk = Path.of(path);
    if (!Files.isRegularFile(apk)) fail(path + ": no such APK (an APK named here is checked, never skipped)");
    String name = apk.getFileName().toString();
    try (ZipFile zip = new ZipFile(apk.toFile())) {
      ZipEntry e = zip.getEntry(BaselineProfile.ENTRY);
      if (e == null) fail(name + " has no " + BaselineProfile.ENTRY);
      byte[] bytes;
      try (InputStream in = zip.getInputStream(e)) {
        bytes = in.readAllBytes();
      }
      Outcome o = parse(bytes, name + "'s profile");
      if (o.thrown() != null) fail(name + "'s profile was refused: " + o.thrown());
      Set<String> seen = new HashSet<>();
      int withClasses = 0;
      for (BaselineProfile.Dex d : o.dexes()) {
        String n = name + ": " + d.name();
        ZipEntry de = d.name().matches("classes\\d*\\.dex") ? zip.getEntry(d.name()) : null;
        if (de == null || !seen.add(d.name())) {
          fail(n + " is not one of the APK's classes*.dex entries, or is named twice");
        }
        if (d.checksum() != (int) de.getCrc()) {
          fail(String.format("%s: the profile's checksum %08x is not the entry's CRC-32 %08x", n, d.checksum(),
              de.getCrc()));
        }
        byte[] h;
        try (InputStream in = zip.getInputStream(de)) {
          h = in.readNBytes(0x70);
        }
        if (h.length < 0x70 || h[0] != 'd' || h[1] != 'e' || h[2] != 'x' || h[3] != '\n') {
          fail(n + " is not a DEX file");
        }
        long types = le32(h, 0x40), methods = le32(h, 0x58);
        for (int t : d.classTypes()) {
          if (t < 0 || t >= types) fail(n + ": class type index " + t + ", past its " + types + " type_ids");
        }
        for (int m : d.startupMethods()) {
          if (m < 0 || m >= methods) fail(n + ": startup method " + m + ", past its " + methods + " method_ids");
        }
        if (d.classTypes().length > 0) withClasses++;
        System.out.printf("%s (CRC %08x): %d classes, %d startup methods; %d type_ids, %d method_ids%n", n,
            d.checksum(), d.classTypes().length, d.startupMethods().length, types, methods);
      }
      if (withClasses == 0) fail(name + "'s profile names no class in any DEX file");
    } catch (IOException e) {
      fail(name + ": " + e);
    }
  }

  /** What a parse gave (its DEX files, or what it threw) and what its thread allocated meanwhile. */
  private record Outcome(List<BaselineProfile.Dex> dexes, Throwable thrown, long allocated) {}

  /** Parses on a worker thread, so that a parse that never ends fails the check rather than hanging it. */
  private static Outcome parse(byte[] file, String what) {
    Future<Outcome> f = WORKER.submit(() -> {
      long before = THREADS.getCurrentThreadAllocatedBytes();
      try {
        List<BaselineProfile.Dex> dexes = BaselineProfile.parse(file);
        return new Outcome(dexes, null, THREADS.getCurrentThreadAllocatedBytes() - before);
      } catch (Throwable t) {
        return new Outcome(null, t, THREADS.getCurrentThreadAllocatedBytes() - before);
      }
    });
    try {
      return f.get(PARSE_TIMEOUT_S, TimeUnit.SECONDS);
    } catch (TimeoutException e) {
      fail(what + ": the parse had not returned after " + PARSE_TIMEOUT_S + " s");
    } catch (InterruptedException | ExecutionException e) {
      fail(what + ": " + e);
    }
    return null;  // not reached: fail exits
  }

  /** A malformed file: an exception queueProfile catches, never a list. */
  private static Outcome refuse(byte[] file, String what) {
    Outcome o = parse(file, what);
    if (o.thrown() == null) {
      fail(what + ": read as a profile of " + count(o.dexes().size(), "DEX file") + ", not refused");
    }
    caught(o, what);
    refused++;
    THROWN.merge(o.thrown().getClass().getSimpleName(), 1, Integer::sum);
    return o;
  }

  private static void caught(Outcome o, String what) {
    if (!(o.thrown() instanceof IOException) && !(o.thrown() instanceof RuntimeException)) {
      fail(what + ": threw " + o.thrown() + ", which queueProfile does not catch");
    }
  }

  /** The uncompressed body: each part's header and key, then each part's hot methods, classes and method bitmap. */
  private static byte[] body(List<Part> parts) {
    ByteArrayOutputStream o = new ByteArrayOutputStream();
    for (Part p : parts) {
      byte[] key = p.key().getBytes(StandardCharsets.UTF_8);
      u16(o, key.length);
      u16(o, p.classes().length);
      u32(o, 4L * p.hot().length);  // a method: u16 index delta, u16 inline cache count (none, as the plugin writes)
      u32(o, p.checksum());
      u32(o, p.methods());
      o.writeBytes(key);
    }
    for (Part p : parts) {
      int last = 0;
      for (int m : p.hot()) {
        u16(o, m - last);
        u16(o, 0);
        last = m;
      }
      last = 0;
      for (int c : p.classes()) {
        u16(o, c - last);
        last = c;
      }
      byte[] bitmap = new byte[bitmapBytes(p.methods())];
      for (int m : p.startup()) bitmap[m / 8] |= (byte) (1 << (m % 8));
      for (int m : p.postStartup()) bitmap[(p.methods() + m) / 8] |= (byte) (1 << ((p.methods() + m) % 8));
      o.writeBytes(bitmap);
    }
    return o.toByteArray();
  }

  /** profileinstaller's getMethodBitmapStorageSize: 2 bits a method, rounded up to a byte. */
  private static int bitmapBytes(int methods) {
    return ((methods * 2 + 7) & -8) / 8;
  }

  /** Where part i's header starts in the body: past the headers and keys of the parts before it. */
  private static int headerAt(int i) {
    int at = 0;
    for (Part p : PARTS.subList(0, i)) at += 16 + p.key().getBytes(StandardCharsets.UTF_8).length;
    return at;
  }

  /** A V010_P file of {@link #PARTS} around a body, its sizes as they are. */
  private static byte[] file(byte[] body) {
    return file(PARTS, body);
  }

  private static byte[] file(List<Part> parts, byte[] body) {
    return file(V010, parts.size(), body.length, zlib(body));
  }

  /** Magic, version, u8 DEX count, u32 body size, u32 zlib stream size, then the stream. */
  private static byte[] file(byte[] version, int dexCount, long bodySize, byte[] zlib) {
    ByteArrayOutputStream o = new ByteArrayOutputStream();
    o.writeBytes(new byte[] {'p', 'r', 'o', 0});
    o.writeBytes(version);
    o.write(dexCount);
    u32(o, bodySize);
    u32(o, zlib.length);
    o.writeBytes(zlib);
    return o.toByteArray();
  }

  /** As profileinstaller compresses a body: zlib (header and Adler-32), fastest level. */
  private static byte[] zlib(byte[] data) {
    return zlib(data, null);
  }

  /** With a preset dictionary, the stream's header asks for it (FDICT): nothing inflates without it. */
  private static byte[] zlib(byte[] data, byte[] dictionary) {
    Deflater d = new Deflater(Deflater.BEST_SPEED);
    if (dictionary != null) d.setDictionary(dictionary);
    ByteArrayOutputStream o = new ByteArrayOutputStream();
    try (DeflaterOutputStream z = new DeflaterOutputStream(o, d)) {
      z.write(data);
    } catch (IOException e) {
      throw new UncheckedIOException(e);
    } finally {
      d.end();
    }
    return o.toByteArray();
  }

  /** How many body bytes, up to {@code max}, the first {@code length} bytes of a zlib stream give. */
  private static int inflated(byte[] zlib, int length, int max) {
    Inflater inf = new Inflater();
    try {
      inf.setInput(zlib, 0, length);
      byte[] out = new byte[max];
      int n = 0;
      while (n < max) {
        int r = inf.inflate(out, n, max - n);
        if (r == 0) break;
        n += r;
      }
      return n;
    } catch (DataFormatException e) {
      return -1;
    } finally {
      inf.end();
    }
  }

  private static int[] deltas(int[] ascending) {
    int[] d = new int[ascending.length];
    for (int i = 0; i < d.length; i++) d[i] = ascending[i] - (i == 0 ? 0 : ascending[i - 1]);
    return d;
  }

  /** An index list for a FAIL line: whole if short, else its ends (a DEX file's 65,535 classes would fill a screen). */
  private static String shown(int[] a) {
    if (a.length <= 12) return Arrays.toString(a);
    return Arrays.toString(Arrays.copyOf(a, 6)).replace("]", ", ..., ")
        + Arrays.toString(Arrays.copyOfRange(a, a.length - 3, a.length)).substring(1) + " (" + a.length + ")";
  }

  private static String count(int n, String unit) {
    return n + " " + unit + (n == 1 ? "" : "s");
  }

  /** A copy with {@code width} bytes at {@code at} set to {@code value}, little-endian. */
  private static byte[] with(byte[] b, int at, int width, long value) {
    byte[] c = b.clone();
    for (int i = 0; i < width; i++) c[at + i] = (byte) (value >>> (8 * i));
    return c;
  }

  private static byte[] with(byte[] b, int at, byte[] bytes) {
    byte[] c = b.clone();
    System.arraycopy(bytes, 0, c, at, bytes.length);
    return c;
  }

  private static void u16(ByteArrayOutputStream o, int v) {
    o.write(v);
    o.write(v >>> 8);
  }

  private static void u32(ByteArrayOutputStream o, long v) {
    for (int i = 0; i < 4; i++) o.write((int) (v >>> (8 * i)));
  }

  private static long le32(byte[] b, int at) {
    return (b[at] & 0xffL) | (b[at + 1] & 0xffL) << 8 | (b[at + 2] & 0xffL) << 16 | (b[at + 3] & 0xffL) << 24;
  }

  private static void fail(String why) {
    System.err.println("FAIL: " + why);
    System.exit(1);
  }
}
