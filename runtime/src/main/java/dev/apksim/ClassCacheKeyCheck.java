package dev.apksim;

import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.TreeSet;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * Checks the class cache's key ({@link ClassCache#keyPart}, {@link ClassCache#runtimeHash}) for what a scan of the
 * translator's references cannot see; scripts/class-cache-key-check.py runs it on the built jar, with the class path
 * apksim runs with. A translation writes whether a class the app does not define is an interface into the bytes
 * (Methodref or InterfaceMethodref) and records nothing about it to check later (NOT_APP), so what answers that must be
 * in the key: a key narrowed past it would keep translations whose calls then fail (IncompatibleClassChangeError).
 * <ul>
 *   <li>Every entry of apksim.jar outside {@code dev/apksim/} that the key leaves out is a copy of a class of another jar
 *       on the class path (Robolectric's, JUnit's: their names, with their versions, are keyed) and of the same kind
 *       (interface or class), or one of apksim's own classes listed in {@link #OWN} with the reason no translation
 *       depends on it.
 *   <li>Every file under {@code dev/apksim/dex/} is keyed, and so is every class {@link ClassCache#KEYED_CLASSES} names
 *       (which must be in the jar).
 *   <li>The key changes when the Android jar the framework was made from has another name (another version) and with
 *       the JDK's release, and not between two reads of the same inputs.
 * </ul>
 * On success it prints the classes of {@code dev/apksim/} the key covers, one per line, for the script's scan of their
 * references.
 */
public final class ClassCacheKeyCheck {
  /** apksim's own classes in other projects' packages, left out of the key, and why no translation depends on them. */
  private static final Map<String, String> OWN = Map.of(
      "org/robolectric/shadows/ApksimResults.class",
      "package-private fragment target lookup for Host at run time: no app or test APK names it",
      "org/robolectric/shadows/ApksimClock.class",
      "apksim's clock, in Robolectric's package for its package-private members: no app or test APK names it",
      "org/robolectric/shadows/ShadowSimDisplayManagerGlobal.class",
      "the display's shadow, in Robolectric's package for addDisplay and changeDisplay: no app or test APK names it",
      "org/robolectric/internal/bytecode/LazyShadows.class",
      "package-private ShadowMap.Builder bridge for lazy shadow registration: no app or test APK names it",
      "org/junit/internal/runners/statements/FailOnTimeout$Watchdog.class",
      "the timer thread of apksim's copy of FailOnTimeout: no app or test APK names it",
      "org/robolectric/shadows/ShadowBinder$SavedIdentity.class",
      "private record of apksim's copy of ShadowBinder (clearCallingIdentity): no app or test APK names it",
      "org/robolectric/util/reflector/Reflector$RuntimeGen.class",
      "lazy ASM fallback helper inside apksim's copy of Reflector: no app or test APK names it");

  private ClassCacheKeyCheck() {}

  public static void main(String[] args) throws Exception {
    List<String> bad = new ArrayList<>();
    Path jar = Path.of(ClassCache.class.getProtectionDomain().getCodeSource().getLocation().toURI());
    if (!Files.isRegularFile(jar)) fail(List.of("ClassCache was not loaded from a jar: " + jar));

    TreeSet<String> keyedOwn = new TreeSet<>();
    Map<String, Boolean> leftOut = new HashMap<>();  // outside dev/apksim/, not keyed: whether each is an interface
    try (ZipFile z = new ZipFile(jar.toFile())) {
      for (String n : OWN.keySet()) {
        if (z.getEntry(n) == null) bad.add("OWN lists " + n + ", which the jar no longer has");
      }
      for (String k : ClassCache.KEYED_CLASSES) {
        if (z.getEntry(k + ".class") == null) bad.add("ClassCache.KEYED_CLASSES names " + k + ", which is no class of the jar");
      }
      for (var e = z.entries(); e.hasMoreElements(); ) {
        ZipEntry entry = e.nextElement();
        String n = entry.getName();
        if (entry.isDirectory() || n.startsWith("META-INF/")) continue;
        boolean in = ClassCache.keyPart(n);
        if (n.startsWith("dev/apksim/")) {
          if (in && n.endsWith(".class")) keyedOwn.add(n.substring(0, n.length() - 6));
          if (!in && (n.startsWith("dev/apksim/dex/") || keyedClass(n))) bad.add(n + " is left out of the key");
        } else if (!in && !OWN.containsKey(n)) {
          if (n.endsWith(".class")) leftOut.put(n, isInterface(z.getInputStream(entry).readAllBytes()));
          else bad.add(n + " is left out of the key, and is no class");
        }
      }
    }
    // Each must be a copy: the same class in another jar on the class path (the first one naming it, as the JVM
    // would load it), of the same kind.
    Map<String, Boolean> originals = new HashMap<>();
    for (String p : System.getProperty("java.class.path").split(java.io.File.pathSeparator)) {
      Path other = Path.of(p);
      if (!p.endsWith(".jar") || !Files.isRegularFile(other) || Files.isSameFile(other, jar)) continue;
      try (ZipFile z = new ZipFile(other.toFile())) {
        for (String n : leftOut.keySet()) {
          ZipEntry entry = originals.containsKey(n) ? null : z.getEntry(n);
          if (entry != null) originals.put(n, isInterface(z.getInputStream(entry).readAllBytes()));
        }
      }
    }
    int copies = 0;
    for (var e : new java.util.TreeMap<>(leftOut).entrySet()) {
      String n = e.getKey();
      Boolean original = originals.get(n);
      if (original == null) {
        bad.add(n + " is left out of the key but copies no class of another jar on the class path: key it"
            + " (ClassCache.keyPart), or list it in OWN with the reason no translation depends on it");
      } else if (!original.equals(e.getValue())) {
        bad.add(n + " is left out of the key as a copy, but is " + (original ? "a class where the original is an interface"
            : "an interface where the original is a class") + ": key it (ClassCache.keyPart)");
      } else {
        copies++;
      }
    }
    if (copies == 0) bad.add("the key leaves out no copied class: is the jar apksim's?");

    // The key's inputs beyond the jar's entries.
    Path tmp = Files.createTempDirectory("apksim-key-check");
    try {
      Path a = Files.createDirectories(tmp.resolve("a")), b = Files.createDirectories(tmp.resolve("b"));
      Files.createFile(a.resolve("android-all-instrumented-16-robolectric-1-i7.jar"));
      Files.createFile(b.resolve("android-all-instrumented-16-robolectric-2-i7.jar"));
      String hashA = keyWith(a, 24), hashA2 = keyWith(a, 24), hashB = keyWith(b, 24), jdk = keyWith(a, 25);
      if (hashA == null) bad.add("no key: ClassCache.computeRuntimeHash failed");
      else {
        if (!hashA.equals(hashA2)) bad.add("the key differs between two reads of the same inputs");
        if (hashA.equals(hashB)) bad.add("the key does not change with the Android jar's name (robolectric.dependency.dir)");
        if (hashA.equals(jdk)) bad.add("the key does not change with the JDK's release");
      }
    } finally {
      try (var w = Files.walk(tmp)) {
        w.sorted(java.util.Comparator.reverseOrder()).forEach(p -> p.toFile().delete());
      }
    }
    if (!bad.isEmpty()) fail(bad);
    System.out.println("ok " + copies + " copied classes left out, " + OWN.size() + " of apksim's own");
    for (String n : keyedOwn) System.out.println(n);
  }

  private static boolean keyedClass(String entry) {
    for (String c : ClassCache.KEYED_CLASSES) {
      if (entry.equals(c + ".class") || entry.startsWith(c + "$")) return true;
    }
    return false;
  }

  private static String keyWith(Path deps, int jdk) {
    String old = System.getProperty("robolectric.dependency.dir");
    System.setProperty("robolectric.dependency.dir", deps.toString());
    try {
      return ClassCache.computeRuntimeHash(ClassCache::keyPart, true, jdk);
    } finally {
      if (old == null) System.clearProperty("robolectric.dependency.dir");
      else System.setProperty("robolectric.dependency.dir", old);
    }
  }

  /** Whether a class file declares an interface: its access flags, after the constant pool. */
  static boolean isInterface(byte[] b) {
    ByteBuffer bb = ByteBuffer.wrap(b);
    if (bb.getInt() != 0xCAFEBABE) throw new IllegalArgumentException("not a class file");
    bb.position(8);
    int count = bb.getShort() & 0xffff;
    for (int i = 1; i < count; i++) {
      int tag = bb.get() & 0xff;
      switch (tag) {
        case 1 -> bb.position(bb.position() + 2 + (bb.getShort(bb.position()) & 0xffff));
        case 3, 4, 9, 10, 11, 12, 17, 18 -> bb.position(bb.position() + 4);
        case 5, 6 -> {
          bb.position(bb.position() + 8);
          i++;  // takes two slots
        }
        case 7, 8, 16, 19, 20 -> bb.position(bb.position() + 2);
        case 15 -> bb.position(bb.position() + 3);
        default -> throw new IllegalArgumentException("constant pool tag " + tag);
      }
    }
    return (bb.getShort() & 0x0200) != 0;
  }

  private static void fail(List<String> bad) {
    System.out.println("FAIL the class cache's key misses what translations depend on:");
    for (String s : bad) System.out.println("FAIL   " + s);
    System.exit(1);
  }
}
