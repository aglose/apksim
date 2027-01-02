import dev.apksim.dex.DexFile;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.Comparator;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

/**
 * React Native's createTimer reads Android's uptime when the renamed clock it calls wraps System.nanoTime() (issue
 * 1603), which only the clock's own DEX file tells. So a translation kept in the class cache must go when that other
 * file changes, whether the class is found by its DEX file or by its content, and must not depend on which of the two
 * classes was translated first. Uses translator-fixture/multidex: JavaTimerManager in classes.dex, its clock
 * (MultiClock.b) in classes2.dex. scripts/check-translator.sh runs it.
 */
public class TimerClockCacheCheck {
  private static final String TIMERS = "com/facebook/react/modules/core/JavaTimerManager", CLOCK = "fixture/MultiClock";
  private static Path tmp;

  public static void main(String[] args) throws Exception {
    byte[] timers = Files.readAllBytes(Path.of(args[0], "classes.dex")), nano = Files.readAllBytes(Path.of(args[0], "classes2.dex"));
    byte[] wall = wallClock(nano);
    // Two more files with the same classes: another checksum in the header.
    byte[] rebuilt = timers.clone(), rebuilt2 = timers.clone();
    rebuilt[8] ^= 1;
    rebuilt2[8] ^= 2;
    tmp = Files.createTempDirectory("timer-clock");
    try {
      System.setProperty("apksim.cacheRoot", tmp.toString());
      System.setProperty("apksim.quiet", "true");
      Path a = apk("a", timers, nano), b = apk("b", timers, wall), a2 = apk("a2", rebuilt, nano), b2 = apk("b2", rebuilt2, wall);
      byte[] first = translate("first launch", a, true, 0, false);
      same(first, translate("second launch", a, true, 1, false), "the cached class");
      translate("the clock's file changed to currentTimeMillis", b, false, 0, false);
      translate("and again", b, false, 1, false);
      same(first, translate("changed back, the clock translated first", a, true, 0, true), "the class translated after its clock");
      same(first, translate("the timers' file changed, the clock's did not", a2, true, 1, false), "the class found by its content");
      translate("both files changed", b2, false, 0, false);
      System.out.println("React Native clock and class cache check passed");
    } finally {
      try (var files = Files.walk(tmp)) {
        for (Path p : files.sorted(Comparator.reverseOrder()).toList()) Files.delete(p);
      }
    }
    System.exit(0);
  }

  /** Opens the APK's classes and cache as a launch does, takes one class, saves the cache. */
  private static byte[] translate(String step, Path apk, boolean uptime, int hits, boolean clockFirst) throws Exception {
    Class<?> classes = Class.forName("dev.apksim.AppClasses"), cache = Class.forName("dev.apksim.ClassCache");
    var open = classes.getDeclaredMethod("forHints", Path.class, String.class);
    var translate = classes.getDeclaredMethod("translate", String.class);
    var field = classes.getDeclaredField("cache");
    var count = cache.getDeclaredMethod("hits");
    var flush = cache.getDeclaredMethod("flush");
    for (var m : new java.lang.reflect.AccessibleObject[] {open, translate, field, count, flush}) m.setAccessible(true);
    Object app = open.invoke(null, apk, "test.timers");
    int before = 0;
    if (clockFirst) {
      if (translate.invoke(app, CLOCK) == null) throw new AssertionError(step + ": no clock");
      before = (int) count.invoke(field.get(app));
    }
    byte[] b = (byte[]) translate.invoke(app, TIMERS);
    int got = (int) count.invoke(field.get(app)) - before;
    if (got != hits) throw new AssertionError(step + ": " + got + " classes from the cache, not " + hits);
    boolean reads = new String(b, StandardCharsets.ISO_8859_1).contains("uptimeNanos");
    if (reads != uptime) throw new AssertionError(step + ": createTimer reads " + (reads ? "uptime" : "what its clock does"));
    flush.invoke(null);
    return b;
  }

  private static void same(byte[] want, byte[] got, String what) {
    if (!Arrays.equals(want, got)) throw new AssertionError(what + " differs from the first translation");
  }

  private static Path apk(String name, byte[]... dexes) throws IOException {
    Path p = tmp.resolve(name + ".apk");
    try (ZipOutputStream z = new ZipOutputStream(Files.newOutputStream(p))) {
      for (int i = 0; i < dexes.length; i++) {
        z.putNextEntry(new ZipEntry("classes" + (i == 0 ? "" : i + 1) + ".dex"));
        z.write(dexes[i]);
      }
    }
    return p;
  }

  /** The clocks' DEX file with MultiClock.b() returning System.currentTimeMillis(), as MultiClock.a() does. */
  private static byte[] wallClock(byte[] dex) {
    DexFile d = new DexFile(ByteBuffer.wrap(dex));
    int nano = -1, wall = -1;
    for (int i = 0; i < d.methodIdsSize; i++) {
      if (!d.method(i).owner().equals("Ljava/lang/System;")) continue;
      if (d.method(i).name().equals("nanoTime")) nano = i;
      if (d.method(i).name().equals("currentTimeMillis")) wall = i;
    }
    byte[] out = dex.clone();
    ByteBuffer b = ByteBuffer.wrap(out).order(ByteOrder.LITTLE_ENDIAN);
    int changed = 0;
    for (int at = 0; at + 6 <= out.length; at += 2) {
      if (b.getShort(at) == 0x71 && b.getShort(at + 2) == (short) nano && b.getShort(at + 4) == 0) { // invoke-static {} nanoTime
        b.putShort(at + 2, (short) wall);
        changed++;
      }
    }
    if (nano < 0 || wall < 0 || changed != 1) throw new AssertionError("the fixture's clock: " + nano + ", " + wall + ", " + changed);
    return out;
  }
}
