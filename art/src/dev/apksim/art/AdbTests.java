package dev.apksim.art;

import dev.apksim.ArtManifest;
import java.io.*;
import java.net.*;
import java.nio.file.*;
import java.security.cert.X509Certificate;
import java.util.*;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import static java.nio.charset.StandardCharsets.UTF_8;

/** A single verified instrumentation package beside a running app. Only adb transport streams
 * can install or run one. All files and the child runtime belong to this device instance. */
final class AdbTests {
  private static final long MAX = 128L << 20;
  private record Launch(Path apk, String locale, String device, String permissions, List<String> settings) {}
  private record Installed(Path file, String pkg, String runner) {}
  private final Vm vm;
  private Launch launch;
  private volatile Installed installed;
  private final AtomicBoolean busy = new AtomicBoolean();
  private boolean closed;
  private Process active;

  private AdbTests(Vm vm) { this.vm = vm; }
  static AdbTests of(Vm vm) { return vm.state(AdbTests.class, AdbTests::new); }
  // Called after applying the launch flags and before guest code. An isolated instrumentation must
  // not inherit the slot, later Settings writes or changes the app makes to its own configuration.
  static void configure(Vm vm, Path apk, String locale, String device, String permissions, List<String> seeds) {
    Map<String, String> settings = new LinkedHashMap<>();
    if (AdbListeners.enabled(vm)) settings.put("global:adb_enabled", "1");
    for (String seed : seeds) {
      int eq = seed.indexOf('=');
      settings.put(seed.substring(0, eq), seed.substring(eq + 1));
    }
    // The explicit scale flags win over --setting, including when set to their default values.
    settings.put("system:font_scale", Float.toString(vm.framework.fontScale));
    settings.put("global:animator_duration_scale", Float.toString(vm.framework.animScale));
    List<String> snapshot = settings.entrySet().stream().map(e -> e.getKey() + "=" + e.getValue()).toList();
    of(vm).launch = new Launch(apk.toAbsolutePath(), locale, device, permissions, snapshot);
  }

  // Keep settings off the command line and out of the environment. Each value may contain
  // whitespace, equals signs or line breaks. Reject truncated frames before applying any seed.
  static final String SETTINGS_PROPERTY = "apksim.art.adbSettings";
  // Room for live settings and the '=' separators in addition to a full set of slot-sized seeds.
  private static final int MAX_SETTINGS = DataSlot.MAX_SETTINGS + 16, MAX_BYTES = 2 * DataSlot.MAX_SETTING_BYTES;

  void writeSettings(OutputStream stream) throws IOException {
    if (launch.settings.size() > MAX_SETTINGS) throw new IOException("too many adb settings");
    DataOutputStream out = new DataOutputStream(new BufferedOutputStream(stream));
    int remaining = MAX_BYTES;
    out.writeInt(launch.settings.size());
    for (String seed : launch.settings) {
      byte[] bytes = seed.getBytes(UTF_8);
      if (bytes.length > remaining) throw new IOException("adb settings too large");
      remaining -= bytes.length;
      out.writeInt(bytes.length);
      out.write(bytes);
    }
    out.flush();
  }

  static List<String> readSettings(InputStream stream) throws IOException {
    DataInputStream in = new DataInputStream(new BufferedInputStream(stream));
    int count = in.readInt(), remaining = MAX_BYTES;
    if (count < 0 || count > MAX_SETTINGS) throw new IOException("invalid adb settings count");
    List<String> settings = new ArrayList<>(count);
    for (int i = 0; i < count; ++i) {
      int length = in.readInt();
      if (length < 0 || length > remaining) throw new IOException("invalid adb settings length");
      remaining -= length;
      byte[] bytes = new byte[length];
      in.readFully(bytes);
      String seed = UTF_8.newDecoder().decode(java.nio.ByteBuffer.wrap(bytes)).toString();
      DeviceSettings.validateSetting(seed);
      settings.add(seed);
    }
    if (in.read() != -1) throw new IOException("unexpected data after adb settings");
    return settings;
  }

  /** Resolve only the host's trusted SDK. Never search the working directory or an APK. */
  private static Path verifier() throws IOException {
    for (String variable : List.of("ANDROID_HOME", "ANDROID_SDK_ROOT")) {
      String root = System.getenv(variable);
      if (root == null || !Path.of(root).isAbsolute()) continue;
      Path tools = Path.of(root, "build-tools");
      if (!Files.isDirectory(tools)) continue;
      try (var versions = Files.list(tools)) {
        var jar = versions.sorted(Comparator.reverseOrder()).map(p -> p.resolve("lib/apksigner.jar"))
            .filter(Files::isRegularFile).findFirst();
        if (jar.isPresent()) return jar.get();
      }
    }
    throw new IOException("install requires ANDROID_HOME with Android SDK Build Tools");
  }

  // Signing.certificates reads what a file claims. For an install require Android's verifier
  // to accept the complete package and return the same signing set for the app and the tests.
  private static Set<X509Certificate> verified(Class<?> builder, Path path) throws ReflectiveOperationException, IOException {
    Object b = builder.getConstructor(File.class).newInstance(path.toFile());
    Object verifier = builder.getMethod("build").invoke(b);
    Object result = verifier.getClass().getMethod("verify").invoke(verifier);
    if (!Boolean.TRUE.equals(result.getClass().getMethod("isVerified").invoke(result)))
      throw new IOException("APK signature verification failed");
    Set<X509Certificate> certs = new HashSet<>();
    for (Object signer : (List<?>) result.getClass().getMethod("getSignerCertificates").invoke(result))
      certs.add((X509Certificate) signer);
    if (certs.isEmpty()) throw new IOException("unsigned APK");
    return certs;
  }

  private void check(Path file) throws IOException {
    Path jar = verifier();
    try (var loader = new URLClassLoader(new URL[]{jar.toUri().toURL()}, ClassLoader.getPlatformClassLoader())) {
      Class<?> builder = loader.loadClass("com.android.apksig.ApkVerifier$Builder");
      if (!verified(builder, file).equals(verified(builder, launch.apk)))
        throw new IOException("instrumentation signature differs from target");
    } catch (ReflectiveOperationException | LinkageError | RuntimeException failure) {
      throw new IOException("could not verify APK signatures");
    }
  }

  private String install(List<String> args, InputStream stream, AdbShell shell) throws IOException {
    boolean replace = false;
    AdbSync.Location source = null;
    long size = -1;
    for (int i = 0; i < args.size(); i++) {
      String arg = args.get(i);
      if (arg.equals("-r")) replace = true;
      else if (arg.equals("--user") && i + 1 < args.size() && args.get(i + 1).matches("0|current")) i++;
      else if (arg.equals("-t")) { /* test packages are the only installable kind */ }
      else if (arg.equals("-S") && size == -1 && i + 1 < args.size() && args.get(i + 1).matches("[0-9]{1,9}"))
        size = Long.parseLong(args.get(++i));
      else if (!arg.startsWith("-") && source == null && size == -1) source = shell.location(arg);
      else throw new IOException("unsupported install arguments");
    }
    if (source != null) {
      GuestFiles.Info info = source.info();
      if (size != -1 || info == null || info.folder()) throw new IOException("expected one APK file");
      size = info.size();
    }
    if (size <= 0 || size > MAX || source == null && stream == null)
      throw new IOException("expected an APK path or install -S SIZE up to 128 MiB");
    if (!replace && installed != null) throw new IOException("instrumentation installed already, use -r");
    Path file = Files.createTempFile("apksim-art-tests-", ".apk");
    file.toFile().deleteOnExit();
    try {
      try (InputStream in = source == null ? stream : source.open();
           OutputStream out = Files.newOutputStream(file)) {
        byte[] buffer = new byte[65536];
        while (size > 0) {
          int n = in.read(buffer, 0, (int) Math.min(size, buffer.length));
          if (n < 0) throw new IOException("incomplete APK");
          out.write(buffer, 0, n);
          size -= n;
        }
      }
      check(file);
      ArtManifest test;
      try { test = Apk.read(file).manifest(); }
      catch (IOException | RuntimeException invalid) { throw new IOException("invalid instrumentation APK"); }
      if (test.instrumentation() == null || test.packageName().equals(vm.framework.context.pkg)
          || !vm.framework.context.pkg.equals(test.instrumentationTarget()))
        throw new IOException("expected instrumentation targeting the running app");
      synchronized (this) {
        if (closed) throw new IOException("device closed");
        if (installed != null && !installed.pkg.equals(test.packageName())) throw new IOException("uninstall existing tests first");
        if (installed != null) Files.deleteIfExists(installed.file);
        installed = new Installed(file, test.packageName(), test.instrumentation());
        return "Success\n";
      }
    } finally {
      synchronized (this) {
        if (installed == null || !file.equals(installed.file)) Files.deleteIfExists(file);
      }
    }
  }

  static final String RADIO_PROPERTY = "apksim.art.adbRadios";

  // Read the radios for each am instrument, even when the same test APK runs repeatedly.
  List<String> runnerCommand(Path jar, Path tests) {
    String exe = File.separatorChar == '\\' ? "java.exe" : "java";
    Path java = Path.of(System.getProperty("java.home"), "bin", exe);
    var radios = Connectivity.radios(vm);
    String profile = radios.online() ? Connectivity.profile(vm).spec() : "offline";
    List<String> cmd = new ArrayList<>(List.of(java.toString(), "-Xmx512m", "-XX:TieredStopAtLevel=1",
        "-Djava.io.tmpdir=" + System.getProperty("java.io.tmpdir"), "-Djava.awt.headless=true", "-Dfile.encoding=UTF-8", "-Dstdout.encoding=UTF-8",
        "-D" + RADIO_PROPERTY + "=" + radios.snapshot(), "-D" + SETTINGS_PROPERTY + "=true",
        "-jar", jar.toString(), "--headless", "--timeout", "90", "--no-network", "--no-native", "--network-profile", profile,
        "--bluetooth", Bluetooth.enabled(vm) ? "on" : "off", "--permissions", launch.permissions,
        "--device", launch.device, "--locale", launch.locale, "--instrument", tests.toString()));
    vm.framework.context.identity.appendTo(cmd);
    Biometrics.of(vm).appendTo(cmd);
    return cmd;
  }

  private String instrument(List<String> args, OutputStream out, AdbShell shell) throws IOException {
    Installed test = installed;
    String component = args.isEmpty() ? "" : args.get(args.size() - 1);
    if (test == null || !component.equals(test.pkg) && !component.equals(test.pkg + "/" + test.runner))
      throw new IOException("unknown instrumentation component");
    Path jar;
    try { jar = Path.of(Main.class.getProtectionDomain().getCodeSource().getLocation().toURI()); }
    catch (URISyntaxException invalid) { throw new IOException("invalid engine location"); }
    if (!Files.isRegularFile(jar)) throw new IOException("run the packaged ART engine for adb instrumentation");
    List<String> cmd = runnerCommand(jar, test.file);
    boolean wait = false;
    for (int i = 0; i < args.size() - 1; i++) {
      String arg = args.get(i);
      if (arg.equals("-w")) wait = true;
      else if (arg.equals("-r")) { /* ART emits raw status records */ }
      else if (arg.equals("--user") && i + 2 < args.size() && args.get(i + 1).matches("0|current")) i++;
      else if (arg.equals("-e") && i + 2 < args.size() - 1) {
        cmd.add("-e");
        cmd.add(args.get(++i));
        cmd.add(args.get(++i));
      } else throw new IOException("expected am instrument -w [-r] [-e KEY VALUE] PKG/RUNNER");
    }
    if (!wait) throw new IOException("ART adb instrumentation requires -w");
    cmd.add(launch.apk.toString());
    // No shell, host classpath, JNI, plugins, data slots, inherited working directory or network.
    Path dir = Files.createTempDirectory("apksim-art-run-");
    Process child = null;
    try {
      ProcessBuilder pb = new ProcessBuilder(cmd).directory(dir.toFile()).redirectError(ProcessBuilder.Redirect.DISCARD);
      pb.environment().keySet().removeIf(k -> !Set.of("SYSTEMROOT", "WINDIR", "TMPDIR", "TEMP", "TMP").contains(k.toUpperCase(Locale.ROOT)));
      synchronized (this) {
        if (closed || shell.closed) throw new IOException("device disconnected");
        active = child = pb.start();
        shell.instrumentation = child;
        if (shell.closed) throw new IOException("device disconnected");
      }
      try (OutputStream input = child.getOutputStream()) { writeSettings(input); }
      // The test runner exits 1 for a failed assertion. A VM crash can exit 1 too. Require the
      // runner's final record while forwarding status and stack traces without buffering the run.
      byte[] buffer = new byte[16384];
      String tail = "";
      try (InputStream results = child.getInputStream()) {
        for (int n; (n = results.read(buffer)) >= 0;) {
          out.write(buffer, 0, n);
          tail += new String(buffer, Math.max(0, n - 64), Math.min(n, 64), UTF_8);
          if (tail.length() > 64) tail = tail.substring(tail.length() - 64);
        }
      }
      int status = child.waitFor();
      if (status == 1 && tail.stripTrailing().endsWith("INSTRUMENTATION_CODE: 0"))
        throw new IOException("instrumentation failed: runner or listener failure");
      if ((status != 0 && status != 1) || !tail.stripTrailing().endsWith("INSTRUMENTATION_CODE: -1"))
        throw new IOException("instrumentation incomplete, exit " + status);
      return "";
    } catch (InterruptedException stopped) {
      Thread.currentThread().interrupt();
      throw new IOException("instrumentation interrupted");
    } finally {
      if (child != null && child.isAlive()) terminate(child);
      synchronized (this) { active = null; shell.instrumentation = null; }
      Files.deleteIfExists(dir);
    }
  }

  String list(List<String> args) throws IOException {
    Installed test = installed;
    boolean file = !args.isEmpty() && args.get(0).equals("-f");
    int index = file ? 1 : 0;
    if (args.size() > index + 1 || args.size() > index && args.get(index).startsWith("-"))
      throw new IOException("expected pm list instrumentation [-f] [TARGET]");
    String target = vm.framework.context.pkg;
    if (test == null || args.size() > index && !args.get(index).equals(target)) return "";
    return "instrumentation:" + (file ? "/data/app/" + test.pkg + "/base.apk=" : "")
        + test.pkg + "/" + test.runner + " (target=" + target + ")\n";
  }
  String packageName() { Installed test = installed; return test == null ? null : test.pkg; }

  String execute(String command, List<String> args, InputStream in, OutputStream out, AdbShell shell) throws IOException {
    if (launch == null) throw new IOException("no application configured for adb tests");
    if (!busy.compareAndSet(false, true)) throw new IOException("device test package busy");
    try {
      if (command.equals("install")) return install(args, in, shell);
      if (command.equals("instrument")) return instrument(args, out, shell);
      if (command.equals("uninstall") && (args.size() == 1
          || args.size() == 3 && args.get(0).equals("--user") && args.get(1).matches("0|current"))
          && args.get(args.size() - 1).equals(packageName())) {
        clear();
        return "Success\n";
      }
      throw new IOException("unknown test package");
    } finally { busy.set(false); }
  }

  private synchronized void clear() throws IOException {
    if (installed != null) Files.deleteIfExists(installed.file);
    installed = null;
  }

  private static void terminate(Process child) {
    child.destroyForcibly();
    try { child.waitFor(2, TimeUnit.SECONDS); }
    catch (InterruptedException e) { Thread.currentThread().interrupt(); }
  }

  synchronized void transferTo(Vm next) {
    if (active != null) terminate(active);
    AdbTests target = of(next);
    synchronized (target) {
      if (target.launch == null) target.launch = launch;
      target.installed = installed;
    }
    installed = null;
  }

  synchronized void close() throws IOException {
    closed = true;
    if (active != null) terminate(active);
    clear();
  }
}
