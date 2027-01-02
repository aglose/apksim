import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.Comparator;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

/**
 * A class that reads a protected field of a sibling is translated as a launch translates it, through AppClasses, and
 * comes from the class cache the next time: what the translator asked about the field is kept with it and asked again.
 * TranslatorCheck and the other offline tools answer those questions themselves, so they do not show this. Uses
 * translator-fixture/fixture-d8-debug.dex. scripts/check-translator.sh runs it.
 */
public class ProtectedFieldCacheCheck {
  public static void main(String[] args) throws Exception {
    Path tmp = Files.createTempDirectory("protected-field");
    try {
      System.setProperty("apksim.cacheRoot", tmp.toString());
      System.setProperty("apksim.quiet", "true");
      Path apk = tmp.resolve("a.apk");
      try (ZipOutputStream z = new ZipOutputStream(Files.newOutputStream(apk))) {
        z.putNextEntry(new ZipEntry("classes.dex"));
        z.write(Files.readAllBytes(Path.of(args[0])));
      }
      byte[][] first = launch("first launch", apk, 0), second = launch("second launch", apk, 2);
      if (!Arrays.deepEquals(first, second)) throw new AssertionError("a cached class differs from its translation");
      System.out.println("protected field and class cache check passed");
    } finally {
      try (var files = Files.walk(tmp)) {
        for (Path p : files.sorted(Comparator.reverseOrder()).toList()) Files.delete(p);
      }
    }
    System.exit(0);
  }

  /** Opens the APK's classes and cache as a launch does, takes the two classes, saves the cache. */
  private static byte[][] launch(String step, Path apk, int hits) throws Exception {
    Class<?> classes = Class.forName("dev.apksim.AppClasses"), cache = Class.forName("dev.apksim.ClassCache");
    var open = classes.getDeclaredMethod("forHints", Path.class, String.class);
    var translate = classes.getDeclaredMethod("translate", String.class);
    var field = classes.getDeclaredField("cache");
    var count = cache.getDeclaredMethod("hits");
    var flush = cache.getDeclaredMethod("flush");
    for (var m : new java.lang.reflect.AccessibleObject[] {open, translate, field, count, flush}) m.setAccessible(true);
    Object app = open.invoke(null, apk, "test.protectedfield");
    byte[][] out = new byte[2][];
    String[] names = {"fixture/ProtectedSibling$Item", "fixture/ProtectedSibling$Distant"};
    for (int i = 0; i < 2; i++) {
      out[i] = (byte[]) translate.invoke(app, names[i]);
      if (out[i] == null) throw new AssertionError(step + ": " + names[i] + " was not translated");
    }
    int got = (int) count.invoke(field.get(app));
    if (got != hits) throw new AssertionError(step + ": " + got + " classes from the cache, not " + hits);
    flush.invoke(null);
    return out;
  }
}
