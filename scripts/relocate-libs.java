import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.nio.file.attribute.FileTime;
import java.security.MessageDigest;
import java.util.*;
import java.util.zip.*;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.commons.ClassRemapper;
import org.objectweb.asm.commons.Remapper;

/**
 * Builds the runtime's class path, work/runtime/lib, from the jars Gradle fetched into work/lib, with the runtime's own
 * third-party libraries moved into packages of their own ("relocated", as a shading plugin does): com.google.common.X
 * becomes apksim.relocated.com.google.common.X in Guava and in every jar that calls it (Robolectric's). On a device an
 * app sees only the framework, so the Guava (or its annotations) an app brings must be the one its code gets; on one
 * flat class path the runtime's copy answered first, and an app whose R8-shrunk Guava differs failed with
 * NoSuchMethodError (testapks/library-fixture, scripts/library-fixture-check.sh). docs/internals/translator-and-caches.md
 * "The runtime's libraries" says what is relocated and what is not, and why.
 *
 * <pre>
 * java -cp "$(ls work/lib/asm*.jar | tr '\n' :)" scripts/relocate-libs.java work/lib work/runtime/lib scripts/relocate-libs.java
 * </pre>
 *
 * Every top-level jar of IN appears in OUT under its own name: rewritten when it defines or names a relocated package,
 * otherwise a hard link to the original (a copy across file systems). Class references, generic signatures, string
 * constants that name a relocated class or package (dotted or slashed: Guava loads its Finalizer by name), resource and
 * META-INF/services entries are rewritten; a relocated jar's module-info is dropped (on a class path it means nothing,
 * and it names the old packages). Up to date when OUT/.stamp matches the inputs and this file (the third argument): then nothing
 * is done.
 * Each jar is written beside its final name and renamed over it, so running instances keep the files they opened.
 */
public class RelocateLibs {
  static final String TO = "apksim/relocated/";

  /**
   * Packages (slashed, with a trailing slash) moved under {@link #TO}. Guava and failureaccess, the annotation jars
   * Guava and Robolectric bring, and the test-parameter injector with its YAML parser (Robolectric's, built on Guava).
   */
  static final String[] FROM = {
    "com/google/common/", "com/google/thirdparty/",
    "com/google/errorprone/annotations/", "com/google/j2objc/annotations/", "org/jspecify/annotations/",
    "com/google/auto/value/",
    "com/google/testing/junit/testparameterinjector/", "org/yaml/snakeyaml/",
  };

  /** Never rewritten: the framework names Guava only in a resource path of its own copy (android.media.internal.guava_common), and the rest of its references are annotations. */
  static boolean keep(String jar) {
    return jar.startsWith("android-all") || jar.startsWith("nativeruntime-dist");
  }

  static String mapName(String n) {
    if (n == null) return null;
    for (String f : FROM) if (n.startsWith(f)) return TO + n;
    return n;
  }

  static String mapString(String s) {
    for (String f : FROM) {
      if (s.startsWith(f)) return TO + s;
      String dotted = f.replace('/', '.');
      if (s.startsWith(dotted)) return TO.replace('/', '.') + s;
    }
    return s;
  }

  static final Remapper REMAPPER = new Remapper(org.objectweb.asm.Opcodes.ASM9) {
    @Override public String map(String internalName) { return mapName(internalName); }
    @Override public Object mapValue(Object value) {
      if (value instanceof String s) return mapString(s);
      return super.mapValue(value);
    }
  };

  static byte[] bytesOf(String s) { return s.getBytes(StandardCharsets.ISO_8859_1); }

  /** Whether the jar defines or names a relocated package, or has a bloated per-entry MANIFEST.MF (e.g. bcprov's 7,214 leftover signature digests). */
  static boolean touches(Path jar) throws IOException {
    byte[][] needles = new byte[FROM.length * 2][];
    for (int i = 0; i < FROM.length; i++) {
      needles[2 * i] = bytesOf(FROM[i]);
      needles[2 * i + 1] = bytesOf(FROM[i].replace('/', '.'));
    }
    try (ZipFile z = new ZipFile(jar.toFile())) {
      ZipEntry mf = z.getEntry("META-INF/MANIFEST.MF");
      if (mf != null && mf.getSize() > 8192) {
        byte[] b;
        try (InputStream in = z.getInputStream(mf)) { b = in.readAllBytes(); }
        if (stripManifestEntries(b).length < b.length) return true;
      }
      for (var e : Collections.list(z.entries())) {
        String n = e.getName();
        if (!mapName(n).equals(n)) return true;
        if (!n.endsWith(".class") && !n.startsWith("META-INF/services/")) continue;
        byte[] b;
        try (InputStream in = z.getInputStream(e)) { b = in.readAllBytes(); }
        for (byte[] nd : needles) if (indexOf(b, nd) >= 0) return true;
      }
    }
    return false;
  }

  /** Drops per-entry sections from META-INF/MANIFEST.MF (signature digests left over after stripping .SF/.RSA), keeping only the main attributes. */
  static byte[] stripManifestEntries(byte[] b) {
    String s = new String(b, StandardCharsets.UTF_8);
    int split = s.indexOf("\r\n\r\n");
    int sepLen = 4;
    int lf = s.indexOf("\n\n");
    if (lf >= 0 && (split < 0 || lf < split)) { split = lf; sepLen = 2; }
    if (split < 0) return b;
    String rest = s.substring(split + sepLen);
    if (!rest.contains("Name:")) return b;
    return (s.substring(0, split) + "\r\n\r\n").getBytes(StandardCharsets.UTF_8);
  }

  static int indexOf(byte[] h, byte[] n) {
    outer:
    for (int i = 0; i + n.length <= h.length; i++) {
      for (int j = 0; j < n.length; j++) if (h[i + j] != n[j]) continue outer;
      return i;
    }
    return -1;
  }

  static String entryName(String n) {
    if (n.startsWith("META-INF/versions/")) {
      int i = n.indexOf('/', "META-INF/versions/".length());
      if (i > 0) return n.substring(0, i + 1) + entryName(n.substring(i + 1));
      return n;
    }
    if (n.startsWith("META-INF/services/")) {
      return "META-INF/services/" + mapString(n.substring("META-INF/services/".length()));
    }
    return mapName(n);
  }

  static void relocate(Path in, Path out) throws IOException {
    try (ZipFile z = new ZipFile(in.toFile());
         ZipOutputStream zo = new ZipOutputStream(new BufferedOutputStream(Files.newOutputStream(out)))) {
      Set<String> written = new HashSet<>();
      for (var e : Collections.list(z.entries())) {
        String n = e.getName();
        if (n.endsWith("module-info.class")) continue;
        byte[] b;
        try (InputStream is = z.getInputStream(e)) { b = is.readAllBytes(); }
        String on = entryName(n);
        if (n.endsWith(".class")) {
          ClassReader r = new ClassReader(b);
          ClassWriter w = new ClassWriter(0);
          r.accept(new ClassRemapper(w, REMAPPER), 0);
          b = w.toByteArray();
        } else if (n.equals("META-INF/MANIFEST.MF") && !e.isDirectory()) {
          b = stripManifestEntries(b);
        } else if (n.startsWith("META-INF/services/") && !e.isDirectory()) {
          StringBuilder sb = new StringBuilder();
          for (String line : new String(b, StandardCharsets.UTF_8).split("\n", -1)) {
            if (sb.length() > 0) sb.append('\n');
            String t = line.strip();
            sb.append(t.isEmpty() || t.startsWith("#") ? line : mapString(t));
          }
          b = sb.toString().getBytes(StandardCharsets.UTF_8);
        }
        if (!written.add(on)) continue;
        ZipEntry ne = new ZipEntry(on);
        ne.setTime(e.getTime());
        zo.putNextEntry(ne);
        zo.write(b);
        zo.closeEntry();
      }
    }
  }

  static String stamp(List<Path> jars, Path self) throws Exception {
    MessageDigest md = MessageDigest.getInstance("SHA-256");
    md.update(Files.readAllBytes(self));
    for (Path j : jars) {
      md.update((j.getFileName() + " " + Files.size(j) + " " + Files.getLastModifiedTime(j).toMillis() + "\n").getBytes(StandardCharsets.UTF_8));
    }
    return HexFormat.of().formatHex(md.digest());
  }

  public static void main(String[] a) throws Exception {
    Path in = Path.of(a[0]), out = Path.of(a[1]);
    Path self = Path.of(a[2]);
    List<Path> jars;
    try (var s = Files.list(in)) {
      jars = s.filter(p -> p.getFileName().toString().endsWith(".jar") && Files.isRegularFile(p)).sorted().toList();
    }
    String want = stamp(jars, self);
    Path stampFile = out.resolve(".stamp");
    if (Files.exists(stampFile) && Files.readString(stampFile).strip().equals(want)) return;
    Files.createDirectories(out);
    Files.deleteIfExists(stampFile);
    Set<String> names = new HashSet<>();
    int relocated = 0;
    long t0 = System.nanoTime();
    for (Path j : jars) {
      String name = j.getFileName().toString();
      names.add(name);
      Path dst = out.resolve(name), tmp = out.resolve(name + ".new");
      Files.deleteIfExists(tmp);
      if (!keep(name) && touches(j)) {
        relocate(j, tmp);
        Files.setLastModifiedTime(tmp, Files.getLastModifiedTime(j));
        relocated++;
      } else {
        if (Files.exists(dst) && Files.isSameFile(dst, j)) continue;  // linked already: a rename onto it would keep tmp
        try {
          Files.createLink(tmp, j.toRealPath());
        } catch (IOException | UnsupportedOperationException e) {
          Files.copy(j, tmp, StandardCopyOption.COPY_ATTRIBUTES);
        }
      }
      Files.move(tmp, dst, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
    }
    try (var s = Files.list(out)) {
      for (Path p : s.toList()) {
        String n = p.getFileName().toString();
        if ((n.endsWith(".jar") && !names.contains(n)) || n.endsWith(".jar.new")) Files.delete(p);
      }
    }
    Files.writeString(stampFile, want + "\n");
    System.out.printf("relocate-libs: %d of %d jars relocated into %s in %d ms%n", relocated, jars.size(), out,
        (System.nanoTime() - t0) / 1_000_000);
  }
}
