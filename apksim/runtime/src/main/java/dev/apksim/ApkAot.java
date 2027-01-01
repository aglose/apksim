package dev.apksim;

import dev.apksim.dex.DexFile;
import java.io.BufferedOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.Deque;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import java.util.zip.CRC32;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import java.util.zip.ZipOutputStream;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.Opcodes;

/**
 * Builds a per-APK framed JAR and JDK 24 Leyden AOT cache ({@code STATE/cache/cds/<key>.{jar,aot,stamp}}) so cold
 * launches map the APK's startup classes and Compose/Kotlin lambdas directly from clean shared file pages instead of
 * defining them in private Metaspace.
 *
 * <p>How it works:
 * <ol>
 *   <li>Reads the APK's startup hints ({@code <pkg>.classes}) and translated bytecode from {@link ClassCache} packs
 *       (running one sandboxed {@code --no-network --fresh --exit-after-first-frame} prewarm launch if no hints exist
 *       yet), then pulls in 1-hop referenced APK classes and their superclass/interface chains so strict CDS
 *       verification does not trip {@code NoClassDefFoundError}.</li>
 *   <li>Recomputes JVM {@code StackMapTable} frames offline with ASM {@code COMPUTE_FRAMES} against the full APK +
 *       framework + JDK hierarchy, and writes an uncompressed {@code <key>.jar} (atomically).</li>
 *   <li>Runs {@code -XX:AOTMode=record} inside the normal macOS sandbox ({@code --no-network --fresh --no-autofill},
 *       isolated temp data slot) followed by {@code -XX:AOTMode=create} (which executes no app code) to produce
 *       {@code <key>.aot}, then atomically writes {@code <key>.stamp} and sweeps old caches.</li>
 * </ol>
 *
 * <p>With a test APK after the app's, the cache is the pair's, for test processes ({@code --instrument}): its classes
 * are those the pair's first test processes loaded ({@link TestAot}: {@code STATE/cache/test-classes/<key>/}) with the
 * same one-hop closure, from both APKs, and it is recorded while one of those processes' tests runs again, offline, after
 * which every one of them is loaded (not initialized).
 */
public final class ApkAot {
  private static final int MAX_CACHED = 5;
  /** Pairs' caches, counted apart: a project's modules are a pair each, and must not push out the launch caches. */
  private static final int MAX_PAIRS = 8;
  /** How long a launch may take before it is killed. Nothing waits for a build, and the cores may be a suite's. */
  private static final int LAUNCH_SEC = 90;
  private static final int TEST_SEC = 180;  // (--timeout's, which ends the run itself; killed 30 s after it)
  private static final int CREATE_SEC = 300;
  private static final long ORPHAN_TMP_AGE_MS = 10 * 60_000L;

  private static final int TIMED_OUT = 124;  // (the launcher's status for --timeout too)

  /** Options of the launch this cache is for, which its app may crash without (Gl and ElfLoader read the same properties). */
  private static final String GLES = System.getProperty("apksim.gles", "");  // true, false, or "": not given
  private static final String SKIP = System.getProperty("apksim.skipLibraries", "");
  private static final boolean MOVE = Boolean.getBoolean("apksim.moveSharedData");

  private ApkAot() {}

  public static void main(String[] args) throws Exception {
    if (args.length < 7) {
      System.err.println("usage: ApkAot APK CDS_DIR KEY ROOT STATE RT_STAT BASE_CP [TEST_APK]");
      System.exit(2);
    }
    Path apk = Path.of(args[0]);
    Path cdsDir = Path.of(args[1]);
    String key = args[2];
    String root = args[3];
    Path state = Path.of(args[4]);
    String rtStat = args[5];
    String baseCp = args[6];
    Path test = args.length > 7 ? Path.of(args[7]) : null;
    Path lists = state.resolve("cache").resolve("test-classes").resolve(key);

    long t0 = System.nanoTime();
    if (!Files.isRegularFile(apk)) {
      System.err.println("[apksim] apk-aot: missing APK " + apk);
      System.exit(1);
    }
    if (Files.isSymbolicLink(cdsDir)) Files.delete(cdsDir);
    Files.createDirectories(cdsDir);

    Path jarPath = cdsDir.resolve(key + ".jar");
    Path aotPath = cdsDir.resolve(key + ".aot");
    Path stampPath = cdsDir.resolve(key + ".stamp");
    Path failedPath = cdsDir.resolve(key + ".failed");

    if (stampMatches(stampPath, jarPath, aotPath, root, rtStat, baseCp)) {
      return;
    }
    List<TestAot.Run> runs = test == null ? List.of() : TestAot.runs(lists);
    if (test != null && runs.isEmpty()) {
      // Not a failure when there is nothing yet to say which of the pair's classes its tests use. But files there that
      // are no lists (too large, damaged, put there by hand) would have the launcher start a build for every process:
      // marked failed, for this runtime.
      if (hasFiles(lists)) {
        System.err.println("[apksim] apk-aot: the pair's class lists in " + lists + " cannot be read; not built");
        markFailed(failedPath, rtStat, 1);
      } else {
        System.err.println("[apksim] apk-aot: no test process has run this pair of APKs yet; run some of its tests first");
      }
      System.exit(1);
    }

    String pkg = readPackageName(apk);
    if (pkg == null || pkg.isEmpty()) {
      System.err.println("[apksim] apk-aot: could not read package from " + apk);
      markFailed(failedPath, rtStat, 1);
      return;
    }

    long pid = ProcessHandle.current().pid();
    Path tmpDir;
    try {
      Path tmp = Files.createDirectories(state.resolve("tmp"));
      if (Files.isSymbolicLink(tmp)) throw new IOException("linked tmp directory");
      tmpDir = Files.createTempDirectory(tmp, "apkaot-");
    } catch (IOException e) {
      System.err.println("[apksim] apk-aot: cannot create training scratch: " + e);
      markFailed(failedPath, rtStat, 1);
      return;
    }
    Path jarTmp = cdsDir.resolve(key + ".jar.tmp." + pid);
    Path aotTmp = cdsDir.resolve(key + ".aot.tmp." + pid);
    Path stampTmp = cdsDir.resolve(key + ".stamp.tmp." + pid);
    Path confFile = tmpDir.resolve("app.aotconf");

    boolean ok = false;
    try {
      // Step 1: open APK DEX files & ClassCache hints. If no startup hints exist yet, run one sandboxed prewarm.
      AppClasses classes = test == null ? AppClasses.forHints(apk, pkg) : AppClasses.forTestHints(apk, pkg);
      AppClasses tests = test == null ? null : AppClasses.forHints(test, classes, pkg + ".test");
      List<String> hints = test == null ? classes.startupHints() : usedBy(runs);
      if (hints.isEmpty()) {
        int rc = runLauncher(root, state, null, false, List.of(
            "--no-network", "--headless", "--fresh", "--no-autofill",
            "--data-slots", "apkaot", "--timeout", "45", "--anr-timeout", "30",
            "--jvm", "-Dapksim.exitAfterSettleMs=700",
            apk.toString()), tmpDir.resolve("prewarm.log"), LAUNCH_SEC);
        if (rc != 0) {
          System.err.println("[apksim] apk-aot: prewarm launch failed (rc=" + rc + ")");
          markFailed(failedPath, rtStat, rc);
          return;
        }
        classes = test == null ? AppClasses.forHints(apk, pkg) : AppClasses.forTestHints(apk, pkg);
        hints = classes.startupHints();
        if (hints.isEmpty()) {
          System.err.println("[apksim] apk-aot: no startup hints recorded for " + pkg);
          markFailed(failedPath, rtStat, 1);
          return;
        }
      }

      // Step 2: collect startup hints + 1-hop referenced APK classes + superclass/interface closures.
      List<DexFile> dexes = new ArrayList<>(classes.dexFiles());
      if (tests != null) dexes.addAll(tests.dexFiles());
      OfflineHierarchy hierarchy = new OfflineHierarchy(dexes);
      ApkClasses apks = new ApkClasses(classes, tests);
      Map<String, byte[]> rawClasses = new LinkedHashMap<>(hints.size() * 2);
      Set<String> onBaseCp = new HashSet<>();

      for (String name : hints) {
        if (rawClasses.containsKey(name) || isOnBaseCp(name, onBaseCp)) continue;
        byte[] bytes = apks.translate(name);
        if (bytes != null) rawClasses.put(name, bytes);
      }

      // Scan CONSTANT_Class references from startup classes to pull in missing APK types that the strict CDS
      // verifier inspects (eliminates NoClassDefFoundError verification failures).
      Deque<String> refQueue = new ArrayDeque<>();
      Set<String> seenRefs = new HashSet<>(rawClasses.keySet());
      for (byte[] bytes : rawClasses.values()) {
        for (String ref : constantPoolClassRefs(bytes)) {
          if (seenRefs.add(ref) && apks.has(ref) && !isOnBaseCp(ref, onBaseCp)) {
            refQueue.add(ref);
          }
        }
      }
      while (!refQueue.isEmpty()) {
        String name = refQueue.poll();
        if (rawClasses.containsKey(name)) continue;
        byte[] bytes = apks.translate(name);
        if (bytes == null) continue;
        rawClasses.put(name, bytes);
        // Pull the APK superclass + interface chain of every referenced APK class so verification succeeds.
        TypeInfo ti = hierarchy.info(name);
        if (ti != null) {
          if (ti.superName != null && seenRefs.add(ti.superName) && apks.has(ti.superName) && !isOnBaseCp(ti.superName, onBaseCp)) {
            refQueue.add(ti.superName);
          }
          for (String iface : ti.interfaces) {
            if (seenRefs.add(iface) && apks.has(iface) && !isOnBaseCp(iface, onBaseCp)) {
              refQueue.add(iface);
            }
          }
        }
      }

      // Step 3: recompute StackMapTable frames in parallel and write <key>.jar atomically.
      ClassCache.flush();
      long tFrame0 = System.nanoTime();
      Map<String, byte[]> framed = computeFramesParallel(rawClasses, hierarchy);
      if (framed.isEmpty()) {
        System.err.println("[apksim] apk-aot: no framed classes produced");
        markFailed(failedPath, rtStat, 1);
        return;
      }
      writeStoredJar(jarTmp, framed);
      if (Files.isSymbolicLink(jarPath)) Files.delete(jarPath);
      Files.move(jarTmp, jarPath, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
      long frameMs = (System.nanoTime() - tFrame0) / 1_000_000;

      // Step 4: sandboxed AOT record (runs inside normal sandbox with --no-network and isolated temp data slot).
      // Wait 700 ms after first frame so classes loaded during post-frame startup settle are also archived into clean
      // shared CDS pages instead of landing in private Metaspace on every launch.
      long tRec0 = System.nanoTime();
      int recRc = test != null ? recordTests(root, state, jarPath, confFile, tmpDir, framed.keySet(), runs, apk, test)
          : runLauncher(root, state, jarPath, false, List.of(
          "--no-network", "--headless", "--fresh", "--no-autofill",
          "--data-slots", "apkaot", "--timeout", "45", "--anr-timeout", "30",
          "--jvm", "-Dapksim.exitAfterSettleMs=700",
          "--jvm", "-XX:AOTMode=record",
          "--jvm", "-XX:AOTConfiguration=" + confFile,
          "--jvm", "-Dapksim.mappedClassPath=false",
          "--jvm", "-Dapksim.apkAot=true",
          apk.toString()), tmpDir.resolve("record.log"), LAUNCH_SEC);
      long recMs = (System.nanoTime() - tRec0) / 1_000_000;
      if (recRc != 0 || !Files.isRegularFile(confFile, LinkOption.NOFOLLOW_LINKS) || Files.size(confFile) == 0) {
        System.err.println("[apksim] apk-aot: record failed (rc=" + recRc + ")");
        dumpLogTail(tmpDir.resolve("record.log"));
        markFailed(failedPath, rtStat, recRc);
        return;
      }

      // Step 5: AOT create (executes zero app code; writes directly to <key>.aot.tmp).
      long tCreate0 = System.nanoTime();
      List<String> createArgs = new ArrayList<>(List.of(
          "--no-network", "--headless", "--exit-after-first-frame",
          "--jvm", "-XX:AOTMode=create",
          "--jvm", "-XX:AOTConfiguration=" + confFile,
          "--jvm", "-XX:AOTCache=" + aotTmp,
          "--jvm", "-Dapksim.mappedClassPath=false"));
      String aotBase = System.getenv("APKSIM_AOT_BASE");
      if ((aotBase == null || aotBase.isEmpty()) && HostOs.MAC) aotBase = "0x100000000000";
      if (aotBase != null && !aotBase.isEmpty()) {
        createArgs.add("--jvm");
        createArgs.add("-XX:SharedBaseAddress=" + aotBase);
      }
      createArgs.add(apk.toString());
      int createRc = runLauncher(root, state, jarPath, true, createArgs, tmpDir.resolve("create.log"), CREATE_SEC);
      long createMs = (System.nanoTime() - tCreate0) / 1_000_000;
      if (createRc != 0 || !Files.isRegularFile(aotTmp, LinkOption.NOFOLLOW_LINKS) || Files.size(aotTmp) == 0) {
        System.err.println("[apksim] apk-aot: create failed (rc=" + createRc + ")");
        dumpLogTail(tmpDir.resolve("create.log"));
        markFailed(failedPath, rtStat, createRc);
        return;
      }

      if (Files.isSymbolicLink(aotPath)) Files.delete(aotPath);
      Files.move(aotTmp, aotPath, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);

      String stampBody = root + "\n" + rtStat + "\n" + baseCp + "\n" + (test != null ? "pair\n" : "");
      Files.writeString(stampTmp, stampBody, StandardCharsets.UTF_8);
      if (Files.isSymbolicLink(stampPath)) Files.delete(stampPath);
      Files.move(stampTmp, stampPath, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
      Files.deleteIfExists(failedPath);
      ok = true;

      long totalMs = (System.nanoTime() - t0) / 1_000_000;
      System.err.printf("[apksim] apk-aot: built %s (%d classes, frame %d ms, record %d ms, create %d ms, total %d ms)%n",
          key, framed.size(), frameMs, recMs, createMs, totalMs);
      sweepOldCaches(cdsDir);
    } finally {
      Files.deleteIfExists(jarTmp);
      Files.deleteIfExists(aotTmp);
      Files.deleteIfExists(stampTmp);
      if (!ok) {
        Files.deleteIfExists(jarPath);
        Files.deleteIfExists(aotPath);
        Files.deleteIfExists(stampPath);
      }
      deleteTree(tmpDir);
    }
  }

  /** The app's classes, then the test APK's, as the class path has them in a test run. */
  private record ApkClasses(AppClasses app, AppClasses tests) {
    boolean has(String name) {
      return app.hasClass(name) || tests != null && tests.hasClass(name);
    }

    byte[] translate(String name) {
      return tests == null || app.hasClass(name) ? app.translate(name) : tests.translate(name);
    }
  }

  /** Every class one of the processes loaded, those most of them loaded first. */
  private static List<String> usedBy(List<TestAot.Run> runs) {
    Map<String, Integer> count = new HashMap<>();
    for (TestAot.Run r : runs) for (String c : r.classes()) count.merge(c, 1, Integer::sum);
    List<String> names = new ArrayList<>(count.keySet());
    names.sort(Comparator.comparingInt((String n) -> -count.get(n)).thenComparing(Comparator.naturalOrder()));
    return names;
  }

  /**
   * A pair's recording run: a test process that runs one of the tests that ran already, then loads every class of the
   * jar. The test matters: what the framework links and resolves while an activity starts is then in the cache too
   * (8% less CPU for a Compose test than recording the boot alone). Of the processes that ended within 15 s, the one
   * that loaded the most classes names it. It gets no network (the sandbox's on a Mac, the app's own calls everywhere),
   * so it reaches no server a second time, and whether it passes does not matter. If it does not end well, the boot is
   * recorded without a test: no app code then.
   */
  private static int recordTests(String root, Path state, Path jar, Path conf, Path tmpDir, Set<String> names,
      List<TestAot.Run> runs, Path apk, Path test) throws IOException, InterruptedException {
    Path list = tmpDir.resolve("classes.txt");
    Files.write(list, names, StandardCharsets.UTF_8);
    String best = runs.stream().filter(r -> r.millis() < 15_000 && !r.test().isEmpty())
        .max(Comparator.comparingInt(r -> r.classes().size())).map(TestAot.Run::test).orElse(null);
    List<String> common = List.of(
        "--no-network", "--network-profile", "offline", "--headless", "--no-autofill",
        "--data-slots", "apkaot", "--timeout", String.valueOf(TEST_SEC),
        "--jvm", "-XX:AOTMode=record",
        "--jvm", "-XX:AOTConfiguration=" + conf,
        "--jvm", "-Dapksim.mappedClassPath=false",
        "--jvm", "-Dapksim.apkAot=true",
        "--jvm", "-Dapksim.aotLoad=" + list,
        "--instrument", test.toString());
    if (best != null) {
      List<String> cmd = new ArrayList<>(common);
      cmd.addAll(List.of("-e", "class", best, apk.toString()));
      int rc = runLauncher(root, state, jar, false, cmd, tmpDir.resolve("record.log"), TEST_SEC + 30);
      if (rc == 0 || rc == 1) return 0;  // (1: the test failed, without a network say; the cache does not depend on it)
      System.err.println("[apksim] apk-aot: the recording test ended with status " + rc + "; recording without one");
      Files.deleteIfExists(conf);
    }
    List<String> cmd = new ArrayList<>(common);
    cmd.addAll(List.of("--jvm", "-Dapksim.aotBoot=true", apk.toString()));
    return runLauncher(root, state, jar, false, cmd, tmpDir.resolve("record.log"), TEST_SEC + 30);
  }

  private static boolean stampMatches(Path stampPath, Path jarPath, Path aotPath,
      String root, String rtStat, String baseCp) {
    if (!Files.isRegularFile(stampPath, LinkOption.NOFOLLOW_LINKS)
        || !Files.isRegularFile(jarPath, LinkOption.NOFOLLOW_LINKS)
        || !Files.isRegularFile(aotPath, LinkOption.NOFOLLOW_LINKS)) {
      return false;
    }
    try {
      List<String> lines = Files.readAllLines(stampPath, StandardCharsets.UTF_8);
      return lines.size() >= 3 && root.equals(lines.get(0)) && rtStat.equals(lines.get(1)) && baseCp.equals(lines.get(2));
    } catch (IOException e) {
      return false;
    }
  }

  private static String readPackageName(Path apk) throws IOException {
    String[] pkgRef = {""};
    try (ZipFile zip = new ZipFile(apk.toFile())) {
      ZipEntry ze = zip.getEntry("AndroidManifest.xml");
      if (ze == null) return null;
      try (InputStream in = zip.getInputStream(ze)) {
        Axml.parse(in.readAllBytes(), 1, false, new Axml.Visitor() {
          @Override
          public void startTag(String tag, Map<String, String> attrs) {
            if ("manifest".equals(tag) && pkgRef[0].isEmpty()) {
              pkgRef[0] = attrs.getOrDefault("package", "");
            }
          }
        });
      }
    }
    return pkgRef[0];
  }

  private static boolean isOnBaseCp(String internalName, Set<String> cache) {
    if (cache.contains(internalName)) return true;
    boolean present = ClassLoader.getSystemResource(internalName + ".class") != null;
    if (present) cache.add(internalName);
    return present;
  }

  private static int runLauncher(String root, Path state, Path aotJar, boolean nocache,
      List<String> launcherArgs, Path logFile, int seconds) throws IOException, InterruptedException {
    List<String> cmd = new ArrayList<>(launcherArgs.size() + 1);
    cmd.add(root + "/apksim");
    if (!GLES.isEmpty()) cmd.addAll(List.of("--gles", GLES.equals("true") ? "on" : "off"));
    if (!SKIP.isEmpty()) cmd.addAll(List.of("--skip-library", SKIP));
    if (MOVE) cmd.add("--move-shared-data");
    cmd.addAll(launcherArgs);
    ProcessBuilder pb = new ProcessBuilder(cmd);
    Map<String, String> env = pb.environment();
    env.put("APKSIM_HOME", state.toString());
    env.put("APKSIM_STANDBY", "0");
    env.put("APKSIM_NO_PIN", "1");
    env.put("APKSIM_NO_DEFAULTS", "1");
    if (aotJar != null) {
      env.put("APKSIM_APK_AOT", "build");
      env.put("APKSIM_APK_AOT_JAR", aotJar.toString());
    } else {
      env.put("APKSIM_APK_AOT", "0");
      env.remove("APKSIM_APK_AOT_JAR");
    }
    if (nocache) {
      env.put("APKSIM_NOCACHE", "1");
      env.remove(Storage.TRAINING_SLOTS);
    } else {
      env.remove("APKSIM_NOCACHE");
      // Each prewarm, recording and retry owns its slots. Keep the real cache for framework
      // resources, translated classes, load hints and hot fixes. _JAVA_OPTIONS can override -D
      // arguments, so hand the slot directory to Storage in the cold child's environment.
      Path build = logFile.getParent();
      try {
        Path slots = Files.createTempDirectory(build, "slots-");
        env.put(Storage.TRAINING_SLOTS, build.getFileName() + "/" + slots.getFileName());
      } catch (IOException e) {
        System.err.println("[apksim] apk-aot: cannot create training slots: " + e);
        return 2;
      }
    }
    pb.redirectInput(ProcessBuilder.Redirect.from(new java.io.File("/dev/null")));
    pb.redirectErrorStream(true);
    pb.redirectOutput(logFile.toFile());
    Process p = pb.start();
    if (!p.waitFor(seconds, TimeUnit.SECONDS)) {
      p.destroyForcibly();
      return TIMED_OUT;
    }
    return p.exitValue();
  }

  private static Map<String, byte[]> computeFramesParallel(Map<String, byte[]> rawClasses, OfflineHierarchy hierarchy)
      throws Exception {
    List<Map.Entry<String, byte[]>> entries = new ArrayList<>(rawClasses.entrySet());
    byte[][] results = new byte[entries.size()][];
    int threads = Math.min(4, Math.max(1, Runtime.getRuntime().availableProcessors()));
    if (threads == 1 || entries.size() < 64) {
      for (int i = 0; i < entries.size(); i++) {
        results[i] = frameOne(entries.get(i).getValue(), hierarchy);
      }
    } else {
      ExecutorService pool = Executors.newFixedThreadPool(threads, r -> {
        Thread t = new Thread(r, "apksim-aot-frame");
        t.setDaemon(true);
        return t;
      });
      try {
        int chunk = (entries.size() + threads - 1) / threads;
        List<Future<?>> fs = new ArrayList<>(threads);
        for (int s = 0; s < entries.size(); s += chunk) {
          int from = s;
          int to = Math.min(entries.size(), s + chunk);
          fs.add(pool.submit(() -> {
            for (int i = from; i < to; i++) {
              results[i] = frameOne(entries.get(i).getValue(), hierarchy);
            }
          }));
        }
        for (Future<?> f : fs) f.get();
      } finally {
        pool.shutdownNow();
      }
    }
    Map<String, byte[]> out = new LinkedHashMap<>(entries.size());
    for (int i = 0; i < entries.size(); i++) {
      if (results[i] != null) out.put(entries.get(i).getKey(), results[i]);
    }
    return out;
  }

  private static byte[] frameOne(byte[] raw, OfflineHierarchy hierarchy) {
    try {
      ClassReader cr = new ClassReader(raw);
      // Do NOT pass `cr` to ClassWriter: ASM's copy-optimization skips method visitors and emits no StackMapTables.
      ClassWriter cw = new ClassWriter(ClassWriter.COMPUTE_FRAMES) {
        @Override
        protected String getCommonSuperClass(String type1, String type2) {
          return hierarchy.commonSuper(type1, type2);
        }
      };
      cr.accept(cw, ClassReader.SKIP_FRAMES);
      return cw.toByteArray();
    } catch (Throwable t) {
      // Omit any malformed class so AppClasses translates it on demand at runtime.
      return null;
    }
  }

  private static void writeStoredJar(Path jarTmp, Map<String, byte[]> classes) throws IOException {
    CRC32 crc = new CRC32();
    try (ZipOutputStream zos = new ZipOutputStream(new BufferedOutputStream(Files.newOutputStream(jarTmp), 1 << 16))) {
      zos.setMethod(ZipOutputStream.STORED);
      for (Map.Entry<String, byte[]> e : classes.entrySet()) {
        byte[] data = e.getValue();
        ZipEntry ze = new ZipEntry(e.getKey() + ".class");
        ze.setMethod(ZipEntry.STORED);
        ze.setSize(data.length);
        ze.setCompressedSize(data.length);
        crc.reset();
        crc.update(data);
        ze.setCrc(crc.getValue());
        ze.setTime(0);
        zos.putNextEntry(ze);
        zos.write(data);
        zos.closeEntry();
      }
    }
  }

  /** Extracts CONSTANT_Class internal names referenced by {@code classBytes}. */
  private static List<String> constantPoolClassRefs(byte[] classBytes) {
    ClassReader cr = new ClassReader(classBytes);
    int itemCount = cr.getItemCount();
    char[] buf = new char[cr.getMaxStringLength()];
    List<String> refs = new ArrayList<>();
    for (int i = 1; i < itemCount; i++) {
      int off = cr.getItem(i);
      if (off <= 0 || cr.readByte(off - 1) != 7 /* CONSTANT_Class */) continue;
      String name = cr.readUTF8(off, buf);
      if (name == null || name.isEmpty()) continue;
      if (name.charAt(0) == '[') {
        int p = 0;
        while (p < name.length() && name.charAt(p) == '[') p++;
        if (p < name.length() && name.charAt(p) == 'L' && name.endsWith(";")) {
          name = name.substring(p + 1, name.length() - 1);
        } else {
          continue;
        }
      }
      refs.add(name);
    }
    return refs;
  }

  private static void dumpLogTail(Path log) {
    try {
      List<String> lines = Files.readAllLines(log, StandardCharsets.UTF_8);
      int from = Math.max(0, lines.size() - 25);
      for (int i = from; i < lines.size(); i++) System.err.println("  " + lines.get(i));
    } catch (IOException ignored) {
    }
  }

  /**
   * Leaves the marker that stops the launcher from building this key again: with this runtime (a retrained one tries
   * again), and after a timeout only the second time, since the first may be the machine's load and not the app.
   */
  private static void markFailed(Path failedPath, String rtStat, int rc) {
    // As the launcher's apk_cds_failed has it.
    rtStat += (GLES.isEmpty() ? "" : " gles " + GLES) + (SKIP.isEmpty() ? "" : " skip " + SKIP) + (MOVE ? " move" : "");
    try {
      if (Files.isSymbolicLink(failedPath)) Files.delete(failedPath);
      String once = rtStat + "\ntimeout\n";
      boolean again = Files.isRegularFile(failedPath, LinkOption.NOFOLLOW_LINKS) && once.equals(Files.readString(failedPath));
      Files.writeString(failedPath, rc == TIMED_OUT && !again ? once : rtStat + "\nfailed\n", StandardCharsets.UTF_8);
    } catch (IOException ignored) {
    }
  }

  /** Whether [dir] holds a file not named with a leading "." (a list being written). */
  private static boolean hasFiles(Path dir) {
    try (DirectoryStream<Path> ds = Files.newDirectoryStream(dir, p -> !p.getFileName().toString().startsWith("."))) {
      return ds.iterator().hasNext();
    } catch (IOException e) {
      return false;
    }
  }

  /** Whether a stamp is a pair's (4 lines, the test APK's stat last); one that cannot be read counts as an APK's. */
  private static boolean pairStamp(Path p) {
    try {
      return Files.readAllLines(p, StandardCharsets.UTF_8).size() > 3;
    } catch (IOException e) {
      return false;
    }
  }

  private static void sweepOldCaches(Path cdsDir) {
    long now = System.currentTimeMillis();
    List<Path> stamps = new ArrayList<>(), pairs = new ArrayList<>();
    try (DirectoryStream<Path> ds = Files.newDirectoryStream(cdsDir)) {
      for (Path p : ds) {
        String name = p.getFileName().toString();
        if (name.endsWith(".stamp") && Files.isRegularFile(p, LinkOption.NOFOLLOW_LINKS)) {
          (pairStamp(p) ? pairs : stamps).add(p);
        } else if (name.contains(".tmp.") && Files.isRegularFile(p, LinkOption.NOFOLLOW_LINKS)) {
          long age = now - Files.getLastModifiedTime(p, LinkOption.NOFOLLOW_LINKS).toMillis();
          if (age > ORPHAN_TMP_AGE_MS) Files.deleteIfExists(p);
        }
      }
    } catch (IOException ignored) {
      return;
    }
    sweep(cdsDir, stamps, MAX_CACHED);
    sweep(cdsDir, pairs, MAX_PAIRS);
  }

  /** Deletes the caches of all but the {@code max} newest of {@code stamps}. */
  private static void sweep(Path cdsDir, List<Path> stamps, int max) {
    if (stamps.size() <= max) return;
    stamps.sort(Comparator.comparingLong((Path p) -> {
      try {
        return Files.getLastModifiedTime(p, LinkOption.NOFOLLOW_LINKS).toMillis();
      } catch (IOException e) {
        return 0L;
      }
    }).reversed());
    for (int i = max; i < stamps.size(); i++) {
      String n = stamps.get(i).getFileName().toString();
      String oldKey = n.substring(0, n.length() - ".stamp".length());
      for (String ext : new String[] {".stamp", ".aot", ".jar", ".failed"}) {
        try {
          Files.deleteIfExists(cdsDir.resolve(oldKey + ext));
        } catch (IOException ignored) {
        }
      }
    }
  }

  private static void deleteTree(Path path) {
    if (!Files.exists(path, LinkOption.NOFOLLOW_LINKS)) return;
    try {
      if (Files.isDirectory(path, LinkOption.NOFOLLOW_LINKS)) {
        try (DirectoryStream<Path> ds = Files.newDirectoryStream(path)) {
          for (Path child : ds) deleteTree(child);
        }
      }
      Files.deleteIfExists(path);
    } catch (IOException ignored) {
    }
  }

  private record TypeInfo(String superName, String[] interfaces, boolean isInterface) {}

  /** Offline type hierarchy over the APK's DEX files plus lazy header reads from the JVM's base class path and jrt:. */
  private static final class OfflineHierarchy {
    private static final TypeInfo MISSING = new TypeInfo("java/lang/Object", new String[0], false);
    private final Map<String, TypeInfo> cache = new ConcurrentHashMap<>(16384);

    OfflineHierarchy(List<DexFile> dexes) {
      cache.put("java/lang/Object", new TypeInfo(null, new String[0], false));
      // Index APK DEX headers upfront (reverse order so earlier DEX wins, matching AppClasses).
      for (int d = dexes.size() - 1; d >= 0; d--) {
        DexFile dex = dexes.get(d);
        for (int i = 0; i < dex.classDefsSize; i++) {
          String desc = dex.className(i);
          String name = desc.substring(1, desc.length() - 1);
          String sup = dex.superclassOf(i);
          String[] ifaces = dex.interfacesOf(i);
          boolean isIface = (dex.classAccess(i) & Opcodes.ACC_INTERFACE) != 0;
          cache.put(name, new TypeInfo(sup, ifaces, isIface));
        }
      }
    }

    TypeInfo info(String internalName) {
      if (internalName == null) return null;
      TypeInfo ti = cache.get(internalName);
      if (ti != null) return ti == MISSING ? null : ti;
      ti = readFromClassPath(internalName);
      cache.put(internalName, ti != null ? ti : MISSING);
      return ti;
    }

    private static TypeInfo readFromClassPath(String internalName) {
      try (InputStream in = ClassLoader.getSystemResourceAsStream(internalName + ".class")) {
        if (in == null) return null;
        ClassReader cr = new ClassReader(in.readAllBytes());
        return new TypeInfo(cr.getSuperName(), cr.getInterfaces(), (cr.getAccess() & Opcodes.ACC_INTERFACE) != 0);
      } catch (Throwable t) {
        return null;
      }
    }

    String commonSuper(String type1, String type2) {
      if (type1.equals(type2)) return type1;
      if ("java/lang/Object".equals(type1) || "java/lang/Object".equals(type2)) return "java/lang/Object";
      if (isAssignableFrom(type1, type2)) return type1;
      if (isAssignableFrom(type2, type1)) return type2;
      TypeInfo t1 = info(type1);
      TypeInfo t2 = info(type2);
      if ((t1 != null && t1.isInterface) || (t2 != null && t2.isInterface)) return "java/lang/Object";
      Set<String> supers = new HashSet<>();
      String cur = type1;
      for (int depth = 0; cur != null && depth < 64; depth++) {
        supers.add(cur);
        TypeInfo ti = info(cur);
        cur = ti == null ? null : ti.superName;
      }
      cur = type2;
      for (int depth = 0; cur != null && depth < 64; depth++) {
        if (supers.contains(cur)) return cur;
        TypeInfo ti = info(cur);
        cur = ti == null ? null : ti.superName;
      }
      return "java/lang/Object";
    }

    private boolean isAssignableFrom(String target, String candidate) {
      if (target.equals(candidate)) return true;
      if ("java/lang/Object".equals(target)) return true;
      TypeInfo targetInfo = info(target);
      if (targetInfo != null && targetInfo.isInterface) {
        Set<String> seen = new HashSet<>();
        Deque<String> q = new ArrayDeque<>();
        q.add(candidate);
        seen.add(candidate);
        while (!q.isEmpty()) {
          String cur = q.poll();
          TypeInfo ti = info(cur);
          if (ti == null) continue;
          if (ti.superName != null) {
            if (target.equals(ti.superName)) return true;
            if (seen.add(ti.superName)) q.add(ti.superName);
          }
          for (String iface : ti.interfaces) {
            if (target.equals(iface)) return true;
            if (seen.add(iface)) q.add(iface);
          }
        }
        return false;
      }
      String cur = candidate;
      for (int depth = 0; cur != null && depth < 64; depth++) {
        if (target.equals(cur)) return true;
        TypeInfo ti = info(cur);
        cur = ti == null ? null : ti.superName;
      }
      return false;
    }
  }
}
