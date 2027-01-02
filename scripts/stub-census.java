import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Enumeration;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import org.objectweb.asm.AnnotationVisitor;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.Type;

/**
 * The stub census: every native method of the framework jar apksim runs, and whether anything shadows it.
 *
 * <pre>
 * java -cp "work/lib/asm-9.10.1.jar" scripts/stub-census.java ROOT [--out FILE | --check FILE] [--quiet]
 * </pre>
 *
 * Wrote FILE (or, with --check, compares it with what the jars give and exits 1 when it differs) and prints the
 * summary per package. scripts/stub-census.sh runs it with the right class path. docs/stub-census.tsv is the table.
 *
 * Natives: Robolectric's instrumentation turns each native method X of a framework class into a plain method X that
 * calls `$$robo$$X$nativeBinding`, which keeps the native flag (X's access and descriptor stay). A class it does not
 * instrument keeps its native methods as they are; those count too.
 *
 * Status, from the @Implements shadows on the class path (shadows-framework, Robolectric's other jars, work/apksim.jar):
 *   shadowed-by CLASS  a shadow of the declaring class (value or className, SDK range holding 37, not a ShadowLegacy*)
 *                      has an @Implementation of that name and parameter types (a shadow's Object stands for any
 *                      reference type: looseSignatures), declared in it or in a shadow superclass. apksim's own
 *                      shadows are preferred to Robolectric's, those to the native runtime's.
 *   native-runtime     that shadow is a ShadowNative* (it calls Robolectric's org.robolectric.nativeruntime.*Natives), or
 *                      libandroid_runtime registers the name on the framework class (docs/stub-census-registered.txt)
 *                      AND the class's exact shadow has callNativeMethodsByDefault: only then does ShadowWrangler call
 *                      the $nativeBinding method
 *   registered-unbound registered, but no such shadow: the instrumented X returns the default (0, false, null), so
 *                      the registration is dead (observed: android.graphics.Camera, YuvImage.compressToJpeg)
 *   apksim-native      a class Robolectric does not instrument, and native/*.c exports the method under its JNI name
 *                      (native/expatparser.c, which NativeExpat loads at the class's first use)
 *   unshadowed         nothing: a call returns the default
 * Last column: public when the member is public or protected in a public class, else internal.
 *
 * Every run but --registered-from also checks the shadow maps (checkReplacements), and exits 1 when a framework class
 * below one apksim replaces keeps a shadow that does not extend the replacement, or a framework method calls a method of
 * java.io.FileDescriptor that only ART's has (checkDescriptorCalls), or a shadow gives the display new qualifiers without
 * its rotation (checkQualifierCalls).
 */
public class StubCensus {
  static final int SDK = 37;
  static final String HEADER = "class\tmethod\tdescriptor\tstatus\taccess";

  record Native(String cls, String name, String desc, boolean visible, boolean instrumented) {}

  /** A row of one of SimRunner's shadow maps: BASE_SHADOWS ([always]) or one addLazyShadows adds under a condition. */
  record Registration(String target, String shadow, boolean always) {}

  static class Shadow {
    String name, superName;
    String shadowed;   // internal name of the class (value), or null
    String className;  // internal name from className=
    int minSdk = -1, maxSdk = -1;
    boolean callNative, loose;
    boolean implementsSeen;
    boolean instance;  // has an @Implementation that is not static
    List<String[]> impls = new ArrayList<>();  // name, params descriptor
    List<int[]> implSdk = new ArrayList<>();
  }

  public static void main(String[] args) throws Exception {
    Path root = Path.of(args[0]);
    Path out = null, check = null, registered = root.resolve("docs/stub-census-registered.txt"), fromLog = null;
    boolean quiet = false;
    for (int i = 1; i < args.length; i++) {
      switch (args[i]) {
        case "--out" -> out = Path.of(args[++i]);
        case "--check" -> check = Path.of(args[++i]);
        case "--quiet" -> quiet = true;
        case "--registered" -> registered = Path.of(args[++i]);
        case "--registered-from" -> fromLog = Path.of(args[++i]);
        default -> throw new IllegalArgumentException(args[i]);
      }
    }
    if (fromLog != null) {  // -Xlog:jni+resolve=debug of a launch -> the registered list
      writeRegistered(fromLog, registered);
      return;
    }
    Set<String> inRuntime = new HashSet<>();  // class/method the native runtime registers on framework classes
    for (String l : Files.readAllLines(registered, StandardCharsets.UTF_8)) {
      if (!l.isEmpty() && !l.startsWith("#")) inRuntime.add(l.replace('.', '/').replace('\t', '.'));
    }
    Path lib = root.resolve("work/runtime/lib");
    Path framework = find(lib, "android-all-instrumented-");
    List<Path> shadowJars = new ArrayList<>();
    for (String pre : new String[] {"shadows-framework-", "robolectric-4", "shadowapi-", "resources-4", "sandbox-", "utils-4"}) {
      Path p = findOpt(lib, pre);
      if (p != null) shadowJars.add(p);
    }
    Path sim = root.resolve("work/apksim.jar");
    if (!Files.exists(sim)) throw new IllegalStateException(sim + " missing: run scripts/build.sh");
    shadowJars.add(sim);

    List<Native> natives = readNatives(framework);
    Set<String> exported = readExports(root.resolve("native"));
    Map<String, Shadow> shadowClasses = new HashMap<>();
    for (Path jar : shadowJars) readShadows(jar, shadowClasses, jar.equals(sim));
    List<Registration> registrations = readRegistrations(sim, shadowClasses);
    if (!checkReplacements(readSupers(framework), shadowClasses, registrations)) System.exit(1);
    if (!checkDescriptorCalls(framework, shadowClasses, registrations)) System.exit(1);
    if (!checkQualifierCalls(shadowJars, shadowClasses, registrations)) System.exit(1);
    Map<String, List<String>> byShadowed = new HashMap<>();
    for (Shadow s : shadowClasses.values()) {
      if (!s.implementsSeen) continue;
      String target = s.shadowed != null ? s.shadowed : s.className;
      if (target == null || target.equals("java/lang/Object") && s.className == null) continue;
      if (s.name.substring(s.name.lastIndexOf('/') + 1).startsWith("ShadowLegacy")) continue;
      if (s.minSdk > SDK || (s.maxSdk != -1 && s.maxSdk < SDK)) continue;
      byShadowed.computeIfAbsent(target, k -> new ArrayList<>()).add(s.name);
    }

    // ShadowWrangler calls a native's $nativeBinding only when the class's exact shadow has callNativeMethodsByDefault and
    // has no method for it. The exact shadow is apksim's where it shadows the class (it replaces the base one), else any.
    Map<String, Boolean> callNative = new HashMap<>();
    for (Map.Entry<String, List<String>> e : byShadowed.entrySet()) {
      boolean hasSim = false, simFlag = false, anyFlag = false;
      for (String sh : e.getValue()) {
        boolean f = shadowClasses.get(sh).callNative;
        if (sh.startsWith("dev/apksim/")) { hasSim = true; simFlag |= f; }
        anyFlag |= f;
      }
      callNative.put(e.getKey(), hasSim ? simFlag : anyFlag);
    }

    List<String> rows = new ArrayList<>();
    Map<String, int[]> perPackage = new TreeMap<>();  // natives, unshadowed, native-runtime, registered-unbound
    int nearMiss = 0;
    for (Native n : natives) {
      String status = "unshadowed";
      String best = null;
      int bestRank = 9;
      boolean sameName = false;
      for (String sh : byShadowed.getOrDefault(n.cls, List.of())) {
        int rank = sh.startsWith("dev/apksim/") ? 0 : sh.substring(sh.lastIndexOf('/') + 1).startsWith("ShadowNative") ? 2 : 1;
        int m = implemented(shadowClasses, sh, n.name, n.desc);
        if (m == 2) sameName = true;
        if (m == 1 && (rank < bestRank || rank == bestRank && sh.compareTo(best) < 0)) { best = sh; bestRank = rank; }
      }
      boolean registeredNative = inRuntime.contains(n.cls + "." + n.name);
      if (best != null && bestRank < 2) status = "shadowed-by " + best.replace('/', '.');
      else if (best != null) status = "native-runtime";
      else if (registeredNative) status = callNative.getOrDefault(n.cls, false) ? "native-runtime" : "registered-unbound";
      else if (!n.instrumented && exported.contains(jniName(n.cls, n.name))) status = "apksim-native";
      else if (sameName) nearMiss++;
      rows.add(String.join("\t", n.cls.replace('/', '.'), n.name, n.desc, status, n.visible ? "public" : "internal"));
      int[] c = perPackage.computeIfAbsent(topPackage(n.cls), k -> new int[4]);
      c[0]++;
      if (status.equals("unshadowed")) c[1]++;
      if (status.equals("native-runtime")) c[2]++;
      if (status.equals("registered-unbound")) c[3]++;
    }
    Collections.sort(rows);
    String table = HEADER + "\n" + String.join("\n", rows) + "\n";

    if (!quiet) summary(perPackage, rows.size(), nearMiss);
    if (out != null) Files.writeString(out, table, StandardCharsets.UTF_8);
    if (check != null) {
      String have = Files.exists(check) ? Files.readString(check, StandardCharsets.UTF_8) : "";
      if (!have.equals(table)) {
        System.err.println("stub-census: " + check + " is stale against the jars (" + framework.getFileName()
            + ", shadows, work/apksim.jar). Regenerate: scripts/stub-census.sh --update");
        List<String> old = List.of(have.split("\n"));
        Set<String> oldSet = new HashSet<>(old), newSet = new HashSet<>(rows);
        List<String> added = new ArrayList<>(), removed = new ArrayList<>();
        for (String r : rows) if (!oldSet.contains(r)) added.add(r);
        for (String r : old) if (!newSet.contains(r) && !r.equals(HEADER)) removed.add(r);
        System.err.println("  " + added.size() + " rows new or changed, " + removed.size() + " gone or changed");
        for (int i = 0; i < Math.min(10, added.size()); i++) System.err.println("  + " + added.get(i));
        for (int i = 0; i < Math.min(10, removed.size()); i++) System.err.println("  - " + removed.get(i));
        System.exit(1);
      }
      System.out.println("stub-census: table is current (" + rows.size() + " natives)");
    }
  }

  /** The framework natives the native runtime registered in one launch: lines "Registering JNI native method CLASS.$$robo$$NAME$nativeBinding". */
  static void writeRegistered(Path log, Path out) throws IOException {
    java.util.TreeSet<String> names = new java.util.TreeSet<>();
    for (String l : Files.readAllLines(log, StandardCharsets.UTF_8)) {
      int at = l.indexOf("Registering JNI native method ");
      if (at < 0) continue;
      String m = l.substring(at + 30).replaceAll("\\]$", "").trim();
      int dot = m.lastIndexOf('.', m.indexOf("$$robo$$") < 0 ? m.length() : m.indexOf("$$robo$$") - 1);
      if (!m.contains("$$robo$$") || !m.endsWith("$nativeBinding")) continue;
      String cls = m.substring(0, dot), meth = m.substring(dot + 1 + 8, m.length() - 14);
      names.add(cls + "\t" + meth);
    }
    Files.writeString(out, "# Framework natives the native runtime registers (class TAB method), from one launch's -Xlog:jni+resolve=debug.\n"
        + "# Regenerate on a Mac: scripts/stub-census.sh --update-registered APK. By name: every overload counts.\n"
        + String.join("\n", names) + "\n", StandardCharsets.UTF_8);
    System.out.println("stub-census: " + names.size() + " registered natives written to " + out);
  }

  static void summary(Map<String, int[]> per, int total, int nearMiss) {
    int un = 0, nr = 0, ru = 0;
    for (int[] c : per.values()) { un += c[1]; nr += c[2]; ru += c[3]; }
    System.out.printf("%-34s %8s %10s %15s %18s%n", "package", "natives", "unshadowed", "native-runtime", "registered-unbound");
    for (Map.Entry<String, int[]> e : per.entrySet()) {
      int[] c = e.getValue();
      System.out.printf("%-34s %8d %10d %15d %18d%n", e.getKey(), c[0], c[1], c[2], c[3]);
    }
    System.out.printf("%-34s %8d %10d %15d %18d%n", "TOTAL", total, un, nr, ru);
    System.out.println("unshadowed with a same-named shadow method of other parameter types: " + nearMiss);
  }

  /** android.media, android.os, com.android.internal, java.lang ...: the first two segments of the package (three under com.android). */
  static String topPackage(String cls) {
    int slash = cls.lastIndexOf('/');
    if (slash < 0) return "(default)";
    String[] seg = cls.substring(0, slash).split("/");
    int n = seg.length >= 2 && seg[0].equals("com") && seg[1].equals("android") ? 3 : 2;
    return String.join(".", java.util.Arrays.copyOf(seg, Math.min(n, seg.length)));
  }

  /** 1: a shadow in the chain implements it; 2: only a same-named implementation of other parameter types; 0: none. */
  static int implemented(Map<String, Shadow> all, String shadow, String name, String desc) {
    String params = desc.substring(0, desc.indexOf(')') + 1);
    int result = 0;
    for (String c = shadow; c != null; ) {
      Shadow s = all.get(c);
      if (s == null) break;
      for (int i = 0; i < s.impls.size(); i++) {
        String[] im = s.impls.get(i);
        int[] sdk = s.implSdk.get(i);
        if (!im[0].equals(name)) continue;
        if (sdk[0] > SDK || (sdk[1] != -1 && sdk[1] < SDK)) continue;
        if (paramsMatch(im[1], params, s.loose)) return 1;
        result = 2;
      }
      c = s.superName;
    }
    return result;
  }

  static boolean paramsMatch(String shadow, String target, boolean loose) {
    Type[] a = Type.getArgumentTypes(shadow + "V"), b = Type.getArgumentTypes(target + "V");
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i].equals(b[i])) continue;
      boolean ref = b[i].getSort() == Type.OBJECT || b[i].getSort() == Type.ARRAY;
      if (loose && ref && a[i].getDescriptor().equals("Ljava/lang/Object;")) continue;  // looseSignatures
      return false;
    }
    return true;
  }

  static Path find(Path dir, String prefix) throws IOException {
    List<Path> hits = findAll(dir, prefix);
    if (hits.isEmpty()) throw new IllegalStateException("no " + prefix + "*.jar in " + dir);
    if (hits.size() > 1) {
      throw new IllegalStateException("multiple " + prefix + "*.jar in " + dir + ": " + hits
          + " (run scripts/setup.sh or gradle deps to remove stale jars)");
    }
    return hits.get(0);
  }

  static Path findOpt(Path dir, String prefix) throws IOException {
    List<Path> hits = findAll(dir, prefix);
    return hits.isEmpty() ? null : hits.get(hits.size() - 1);
  }

  private static List<Path> findAll(Path dir, String prefix) throws IOException {
    try (var s = Files.list(dir)) {
      return s.filter(f -> f.getFileName().toString().startsWith(prefix) && f.toString().endsWith(".jar"))
          .sorted(StubCensus::compareVersions)
          .toList();
    }
  }

  private static int compareVersions(Path a, Path b) {
    String sa = a.getFileName().toString(), sb = b.getFileName().toString();
    int i = 0, j = 0;
    while (i < sa.length() && j < sb.length()) {
      char ca = sa.charAt(i), cb = sb.charAt(j);
      if (Character.isDigit(ca) && Character.isDigit(cb)) {
        int i0 = i, j0 = j;
        while (i < sa.length() && Character.isDigit(sa.charAt(i))) i++;
        while (j < sb.length() && Character.isDigit(sb.charAt(j))) j++;
        int c = Long.compare(Long.parseLong(sa.substring(i0, i)), Long.parseLong(sb.substring(j0, j)));
        if (c != 0) return c;
      } else {
        if (ca != cb) return Character.compare(ca, cb);
        i++;
        j++;
      }
    }
    return Integer.compare(sa.length(), sb.length());
  }

  static List<Native> readNatives(Path jar) throws IOException {
    List<Native> out = new ArrayList<>();
    try (ZipFile z = new ZipFile(jar.toFile())) {
      for (Enumeration<? extends ZipEntry> en = z.entries(); en.hasMoreElements(); ) {
        ZipEntry e = en.nextElement();
        if (!e.getName().endsWith(".class")) continue;
        try (InputStream in = z.getInputStream(e)) {
          ClassReader cr = new ClassReader(in);
          int[] classAccess = new int[1];
          Map<String, Integer> access = new HashMap<>();
          List<String[]> found = new ArrayList<>();  // original name, desc, wrapper key or null
          cr.accept(new ClassVisitor(Opcodes.ASM9) {
            @Override public void visit(int v, int acc, String name, String sig, String sup, String[] itf) { classAccess[0] = acc; }
            @Override public MethodVisitor visitMethod(int acc, String name, String desc, String sig, String[] ex) {
              if ((acc & Opcodes.ACC_NATIVE) != 0) {
                if (name.startsWith("$$robo$$") && name.endsWith("$nativeBinding")) {
                  found.add(new String[] {name.substring(8, name.length() - 14), desc, "instrumented"});
                } else {
                  found.add(new String[] {name, desc});
                  access.put(name + desc, acc);
                }
              } else {
                access.put(name + desc, acc);
              }
              return null;
            }
          }, ClassReader.SKIP_CODE | ClassReader.SKIP_DEBUG | ClassReader.SKIP_FRAMES);
          boolean publicClass = (classAccess[0] & Opcodes.ACC_PUBLIC) != 0;
          for (String[] f : found) {
            Integer acc = access.get(f[0] + f[1]);
            boolean vis = acc != null && publicClass && (acc & (Opcodes.ACC_PUBLIC | Opcodes.ACC_PROTECTED)) != 0;
            out.add(new Native(cr.getClassName(), f[0], f[1], vis, f.length > 2));
          }
        }
      }
    }
    return out;
  }

  /** The JNI functions apksim's own C exports, by their names in its sources. */
  static Set<String> readExports(Path dir) throws IOException {
    Set<String> out = new HashSet<>();
    try (var s = Files.list(dir)) {
      for (Path p : s.filter(f -> f.toString().endsWith(".c")).toList()) {
        var m = java.util.regex.Pattern.compile("JNICALL (Java_\\w+)\\(").matcher(Files.readString(p, StandardCharsets.UTF_8));
        while (m.find()) out.add(m.group(1));
      }
    }
    return out;
  }

  static String jniName(String cls, String method) {
    return "Java_" + (cls + "/" + method).replace("_", "_1").replace("$", "_00024").replace('/', '_');
  }

  static boolean extendsShadow(Map<String, Shadow> shadows, String shadow, String above) {
    for (String c = shadow; c != null; c = shadows.containsKey(c) ? shadows.get(c).superName : null) {
      if (c.equals(above)) return true;
    }
    return false;
  }

  static boolean answersObjects(Map<String, Shadow> shadows, String shadow) {
    for (Shadow s = shadows.get(shadow); s != null; s = shadows.get(s.superName)) {
      if (s.instance) return true;
    }
    return false;
  }

  /** The framework's classes and their superclasses. */
  static Map<String, String> readSupers(Path jar) throws IOException {
    Map<String, String> out = new HashMap<>();
    try (ZipFile z = new ZipFile(jar.toFile())) {
      for (Enumeration<? extends ZipEntry> en = z.entries(); en.hasMoreElements(); ) {
        ZipEntry e = en.nextElement();
        if (!e.getName().endsWith(".class")) continue;
        try (InputStream in = z.getInputStream(e)) {
          ClassReader cr = new ClassReader(in);
          if (cr.getSuperName() != null) out.put(cr.getClassName(), cr.getSuperName());
        }
      }
    }
    return out;
  }

  /**
   * What SimRunner registers, read from its bytecode: a framework class name and a shadow class name, one string constant
   * after the other, in its static initializer (BASE_SHADOWS) or in addLazyShadows (every conditional one, whatever the
   * condition). Read from the code and not from the @Implements annotations, so that a shadow written but never
   * registered does not count.
   */
  static List<Registration> readRegistrations(Path sim, Map<String, Shadow> shadows) throws IOException {
    List<Registration> out = new ArrayList<>();
    try (ZipFile z = new ZipFile(sim.toFile()); InputStream in = z.getInputStream(z.getEntry("dev/apksim/SimRunner.class"))) {
      new ClassReader(in).accept(new ClassVisitor(Opcodes.ASM9) {
        @Override public MethodVisitor visitMethod(int acc, String name, String desc, String sig, String[] ex) {
          if (!name.equals("<clinit>") && !name.equals("addLazyShadows")) return null;
          return new MethodVisitor(Opcodes.ASM9) {
            String last;
            @Override public void visitLdcInsn(Object value) {
              String s = value instanceof String t ? t.replace('.', '/') : null;
              if (s != null && last != null && s.startsWith("dev/apksim/") && shadows.containsKey(s)) {
                out.add(new Registration(last, s, name.equals("<clinit>")));
              }
              last = s;
            }
          };
        }
      }, ClassReader.SKIP_DEBUG | ClassReader.SKIP_FRAMES);
    }
    if (out.size() < 40) throw new IllegalStateException("only " + out.size() + " shadows found in SimRunner: has its table moved?");
    return out;
  }

  /**
   * An object gets one shadow, of its own class or of the nearest superclass that has one, and a method is looked up on
   * the shadow of the class that declares it and called on that one object. So where apksim replaces the shadow of a
   * class, the shadow of every class below it must extend the replacement, or each call the replacement answers throws
   * ClassCastException (issue 898: Robolectric's ShadowGLSurfaceView on a SurfaceView apksim replaces). The same holds
   * for an apksim shadow below a class Robolectric shadows. Every registered shadow counts, conditional ones under any
   * condition; a class whose only registration is conditional may keep Robolectric's shadow as well.
   */
  static boolean checkReplacements(Map<String, String> supers, Map<String, Shadow> shadows, List<Registration> registered) {
    Map<String, List<String>> candidates = new TreeMap<>();  // class -> the shadows its objects may get
    Set<String> always = new HashSet<>();
    for (Registration r : registered) {
      candidates.computeIfAbsent(r.target, k -> new ArrayList<>()).add(r.shadow);
      if (r.always) always.add(r.target);
    }
    Map<String, List<String>> base = new HashMap<>();
    for (Shadow s : shadows.values()) {
      String target = s.shadowed != null ? s.shadowed : s.className;
      if (!s.implementsSeen || target == null || s.name.startsWith("dev/apksim/") || always.contains(target)) continue;
      if (s.name.substring(s.name.lastIndexOf('/') + 1).startsWith("ShadowLegacy")) continue;  // the pickers take the native one
      if (s.minSdk > SDK || (s.maxSdk != -1 && s.maxSdk < SDK)) continue;
      base.computeIfAbsent(target, k -> new ArrayList<>()).add(s.name);
    }
    base.forEach((k, v) -> candidates.computeIfAbsent(k, x -> new ArrayList<>()).addAll(v));
    int checked = 0;
    List<String> bad = new ArrayList<>();
    for (Map.Entry<String, List<String>> e : candidates.entrySet()) {
      for (String up = supers.get(e.getKey()); up != null; up = supers.get(up)) {
        for (String above : candidates.getOrDefault(up, List.of())) {
          for (String shadow : e.getValue()) {
            boolean replacement = above.startsWith("dev/apksim/");
            // Two of Robolectric's are its own affair, and one of its that answers static methods only is never cast to.
            if (!replacement && (!shadow.startsWith("dev/apksim/") || !answersObjects(shadows, above))) continue;
            checked++;
            if (!extendsShadow(shadows, shadow, above)) bad.add((e.getKey() + ": " + shadow + " does not extend " + above + ", the shadow of " + up).replace('/', '.'));
          }
        }
      }
    }
    if (bad.isEmpty()) {
      System.out.println("stub-census: every shadow below a class apksim replaces extends the replacement (" + checked + " pairs, "
          + registered.size() + " replacements)");
      return true;
    }
    System.err.println("stub-census: " + bad.size() + " shadows do not extend the shadow of a class above theirs: an object of the class throws"
        + " ClassCastException at its first method that one answers. Register one that does in SimRunner.BASE_SHADOWS:");
    Collections.sort(bad);
    for (String b : bad) System.err.println("  " + b);
    return false;
  }

  /** Callers of ART's own FileDescriptor methods that never run here: the system server's code, and zygote's. */
  private static final List<String> NOT_RUN = List.of(
      "com/android/server/", "com/android/internal/os/ZygoteServer.", "dalvik/system/ZygoteHooks.");

  /**
   * ART's java.io.FileDescriptor has methods the JDK's lacks (getInt$, getOwnerId$, isSocket$...), and framework code that
   * calls one throws NoSuchMethodError (issue 1053: ParcelFileDescriptor.detachFd). Robolectric answers three of them at the
   * call site, where its instrumented jar has an invokedynamic instead, so what is left as a plain call or a method
   * reference must sit in a method a registered shadow replaces, or in code that never runs here.
   */
  static boolean checkDescriptorCalls(Path framework, Map<String, Shadow> shadows, List<Registration> registered) throws IOException {
    String owner = "java/io/FileDescriptor";
    Set<String> jdk = new HashSet<>();
    for (java.lang.reflect.Method m : java.io.FileDescriptor.class.getMethods()) jdk.add(m.getName() + Type.getMethodDescriptor(m));
    for (java.lang.reflect.Constructor<?> c : java.io.FileDescriptor.class.getConstructors()) jdk.add("<init>" + Type.getConstructorDescriptor(c));
    Map<String, List<String>> by = new HashMap<>();  // class -> the shadows it has: apksim's registered one, else Robolectric's
    for (Registration r : registered) if (r.always) by.computeIfAbsent(r.target, k -> new ArrayList<>()).add(r.shadow);
    Set<String> replaced = new HashSet<>(by.keySet());
    for (Shadow s : shadows.values()) {
      String target = s.shadowed != null ? s.shadowed : s.className;
      if (!s.implementsSeen || target == null || s.name.startsWith("dev/apksim/") || replaced.contains(target)) continue;
      if (s.minSdk > SDK || (s.maxSdk != -1 && s.maxSdk < SDK)) continue;
      by.computeIfAbsent(target, k -> new ArrayList<>()).add(s.name);
    }
    int[] seen = new int[1];
    java.util.TreeSet<String> bad = new java.util.TreeSet<>();
    try (ZipFile z = new ZipFile(framework.toFile())) {
      for (Enumeration<? extends ZipEntry> en = z.entries(); en.hasMoreElements(); ) {
        ZipEntry e = en.nextElement();
        if (!e.getName().endsWith(".class")) continue;
        try (InputStream in = z.getInputStream(e)) {
          ClassReader cr = new ClassReader(in);
          String cls = cr.getClassName(), robo = "$$robo$$" + cls.replaceAll("[/$]", "_") + "$";
          cr.accept(new ClassVisitor(Opcodes.ASM9) {
            @Override public MethodVisitor visitMethod(int acc, String method, String desc, String sig, String[] ex) {
              String name = method.startsWith(robo) ? method.substring(robo.length()) : method;
              return new MethodVisitor(Opcodes.ASM9) {
                void call(String called, String calledDesc) {
                  if (jdk.contains(called + calledDesc)) return;
                  seen[0]++;
                  if (NOT_RUN.stream().anyMatch((cls + ".")::startsWith)) return;
                  for (String sh : by.getOrDefault(cls, List.of())) if (implemented(shadows, sh, name, desc) == 1) return;
                  bad.add((cls + "." + name).replace('/', '.') + desc + " calls " + called + calledDesc);
                }

                @Override public void visitMethodInsn(int op, String o, String n, String d, boolean itf) {
                  if (o.equals(owner)) call(n, d);
                }

                @Override public void visitInvokeDynamicInsn(String n, String d, org.objectweb.asm.Handle boot, Object... args) {
                  for (Object a : args) if (a instanceof org.objectweb.asm.Handle h && h.getOwner().equals(owner)) call(h.getName(), h.getDesc());
                }
              };
            }
          }, ClassReader.SKIP_DEBUG | ClassReader.SKIP_FRAMES);
        }
      }
    }
    if (seen[0] < 5) throw new IllegalStateException("only " + seen[0] + " calls of ART's FileDescriptor methods found: has the jar changed?");
    if (bad.isEmpty()) {
      System.out.println("stub-census: no framework method that runs here calls a FileDescriptor method only ART has (" + seen[0] + " calls)");
      return true;
    }
    System.err.println("stub-census: " + bad.size() + " framework methods call a method of java.io.FileDescriptor that the JDK's lacks, and throw"
        + " NoSuchMethodError. Shadow each caller (Descriptors.ShadowSimIoUtils is one), or list it in NOT_RUN if it cannot run here:");
    for (String b : bad) System.err.println("  " + b);
    return false;
  }

  /**
   * RuntimeEnvironment.setQualifiers makes the default display again, with a rotation worked out from its shape: a tablet's
   * came out portrait (issue 1847). So only ShadowSimDisplayManagerGlobal calls it, which says what the rotation is to be,
   * and a shadow of Robolectric's that calls it has the method replaced by a registered one of apksim's.
   */
  static boolean checkQualifierCalls(List<Path> jars, Map<String, Shadow> shadows, List<Registration> registered) throws IOException {
    Set<String> callers = new java.util.TreeSet<>(), read = new HashSet<>();
    List<Path> simFirst = new ArrayList<>(jars);
    Collections.reverse(simFirst);  // apksim's copy of a class is the one that runs
    for (Path jar : simFirst) {
      try (ZipFile z = new ZipFile(jar.toFile())) {
        for (Enumeration<? extends ZipEntry> en = z.entries(); en.hasMoreElements(); ) {
          ZipEntry e = en.nextElement();
          if (!e.getName().endsWith(".class") || !read.add(e.getName())) continue;
          try (InputStream in = z.getInputStream(e)) {
            ClassReader cr = new ClassReader(in);
            cr.accept(new ClassVisitor(Opcodes.ASM9) {
              @Override public MethodVisitor visitMethod(int acc, String method, String desc, String sig, String[] ex) {
                return new MethodVisitor(Opcodes.ASM9) {
                  void call(String owner, String called) {
                    if (!owner.equals("org/robolectric/RuntimeEnvironment") || !called.equals("setQualifiers")) return;
                    callers.add(cr.getClassName() + "." + method.replaceAll("^lambda\\$(.*)\\$\\d+$", "$1"));
                  }

                  @Override public void visitMethodInsn(int op, String o, String n, String d, boolean itf) { call(o, n); }

                  @Override public void visitInvokeDynamicInsn(String n, String d, org.objectweb.asm.Handle boot, Object... args) {
                    for (Object a : args) if (a instanceof org.objectweb.asm.Handle h) call(h.getOwner(), h.getName());
                  }
                };
              }
            }, ClassReader.SKIP_DEBUG | ClassReader.SKIP_FRAMES);
          }
        }
      }
    }
    if (!callers.removeIf(c -> c.startsWith("org/robolectric/shadows/ShadowSimDisplayManagerGlobal."))) {
      throw new IllegalStateException("ShadowSimDisplayManagerGlobal no longer calls RuntimeEnvironment.setQualifiers: has it moved?");
    }
    int found = callers.size();
    callers.removeIf(c -> {
      String cls = c.substring(0, c.indexOf('.')), method = c.substring(c.indexOf('.') + 1);
      Shadow s = shadows.get(cls);
      String target = s == null ? null : s.shadowed != null ? s.shadowed : s.className;
      for (Registration r : registered) {
        if (!r.always || !r.target.equals(target) || r.shadow.equals(cls)) continue;
        for (String[] m : shadows.get(r.shadow).impls) if (m[0].equals(method)) return true;
      }
      return false;
    });
    if (callers.isEmpty()) {
      System.out.println("stub-census: no shadow gives the display qualifiers without its rotation (" + found + " of Robolectric's replaced)");
      return true;
    }
    System.err.println("stub-census: " + callers.size() + " methods call RuntimeEnvironment.setQualifiers, which turns a wide display. Call"
        + " ShadowSimDisplayManagerGlobal.setQualifiers or overlay, or replace Robolectric's shadow (ShadowSimGrammaticalInflectionManager is one):");
    for (String c : callers) System.err.println("  " + c.replace('/', '.'));
    return false;
  }

  static void readShadows(Path jar, Map<String, Shadow> into, boolean sim) throws IOException {
    try (ZipFile z = new ZipFile(jar.toFile())) {
      for (Enumeration<? extends ZipEntry> en = z.entries(); en.hasMoreElements(); ) {
        ZipEntry e = en.nextElement();
        String n = e.getName();
        if (!n.endsWith(".class") || n.startsWith("android/") || n.startsWith("META-INF/")) continue;
        try (InputStream in = z.getInputStream(e)) {
          ClassReader cr = new ClassReader(in);
          Shadow s = new Shadow();
          cr.accept(new ClassVisitor(Opcodes.ASM9) {
            @Override public void visit(int v, int acc, String name, String sig, String sup, String[] itf) { s.name = name; s.superName = sup; }
            @Override public AnnotationVisitor visitAnnotation(String desc, boolean visible) {
              if (!desc.equals("Lorg/robolectric/annotation/Implements;")) return null;
              s.implementsSeen = true;
              return new AnnotationVisitor(Opcodes.ASM9) {
                @Override public void visit(String name, Object value) {
                  switch (name) {
                    case "value" -> { if (value instanceof Type t) s.shadowed = t.getInternalName(); }
                    case "className" -> { if (!((String) value).isEmpty()) s.className = ((String) value).replace('.', '/'); }
                    case "minSdk" -> s.minSdk = (Integer) value;
                    case "maxSdk" -> s.maxSdk = (Integer) value;
                    case "callNativeMethodsByDefault" -> s.callNative = (Boolean) value;
                    case "looseSignatures" -> s.loose = (Boolean) value;
                    default -> { }
                  }
                }
              };
            }
            @Override public MethodVisitor visitMethod(int acc, String name, String desc, String sig, String[] ex) {
              return new MethodVisitor(Opcodes.ASM9) {
                @Override public AnnotationVisitor visitAnnotation(String ad, boolean visible) {
                  if (!ad.equals("Lorg/robolectric/annotation/Implementation;")) return null;
                  int[] sdk = {-1, -1};
                  if ((acc & Opcodes.ACC_STATIC) == 0) s.instance = true;
                  s.impls.add(new String[] {name, desc.substring(0, desc.indexOf(')') + 1)});
                  s.implSdk.add(sdk);
                  return new AnnotationVisitor(Opcodes.ASM9) {
                    @Override public void visit(String an, Object value) {
                      if (an.equals("minSdk")) sdk[0] = (Integer) value;
                      if (an.equals("maxSdk")) sdk[1] = (Integer) value;
                    }
                  };
                }
              };
            }
          }, ClassReader.SKIP_CODE | ClassReader.SKIP_DEBUG | ClassReader.SKIP_FRAMES);
          if (s.name != null && (s.implementsSeen || !s.impls.isEmpty())) {
            Shadow old = into.putIfAbsent(s.name, s);
            if (old != null && sim) into.put(s.name, s);
          }
        }
      }
    }
  }
}
