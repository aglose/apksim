import java.lang.foreign.Arena;
import java.lang.foreign.FunctionDescriptor;
import java.lang.foreign.Linker;
import java.lang.foreign.MemorySegment;
import java.lang.foreign.SymbolLookup;
import java.lang.foreign.ValueLayout;
import java.lang.invoke.MethodHandle;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.PosixFilePermissions;
import java.util.List;

/**
 * What a beamed app can start on the Mac (issue 1640), tried from a JVM in exactly the profile an app gets:
 * {@code APKSIM_BEAM_SANDBOX=1 APKSIM_SANDBOX_TEST=java:/path/to/beam-exec-probe.java apksim APP.apk}, which scripts/beam-check.py
 * runs. One line a probe, {@code NAME allowed|denied DETAIL}. Every target is harmless should the profile let it through:
 * programs that do nothing, open with just its help flag, and service lookups without any requests.
 */
class BeamExecProbe {
  static final Linker LINKER = Linker.nativeLinker();
  static final SymbolLookup LIBC = LINKER.defaultLookup();

  static MethodHandle fn(SymbolLookup in, String name, FunctionDescriptor d) {
    return LINKER.downcallHandle(in.find(name).orElseThrow(() -> new IllegalStateException("no " + name)), d);
  }

  static void say(String name, boolean allowed, Object detail) {
    System.out.println(name + (allowed ? " allowed " : " denied ") + String.valueOf(detail).replace('\n', ' '));
  }

  /** Through the JDK, so jspawnhelper: denied is "Operation not permitted", from it or (126) from env. */
  static void run(String name, String... cmd) throws Exception {
    try {
      Process p = new ProcessBuilder(cmd).redirectErrorStream(true).redirectInput(new java.io.File("/dev/null")).start();
      String out = new String(p.getInputStream().readAllBytes()).strip();
      int status = p.waitFor();
      if (status == 0) say(name, true, "status 0");
      else if (status == 126 && out.contains("Operation not permitted")) say(name, false, "status 126");
      else System.out.println(name + " unexpected status " + status);
    } catch (java.io.IOException e) {
      if (!e.getMessage().contains("error=1,")) throw e;
      say(name, false, "EPERM");
    }
  }

  /** posix_spawn itself, as native code calls it: 0, or an errno (EPERM is the sandbox's). */
  static void spawn(String name, String... cmd) throws Throwable {
    try (Arena a = Arena.ofConfined()) {
      MemorySegment argv = a.allocate(ValueLayout.ADDRESS, cmd.length + 1);
      for (int i = 0; i < cmd.length; i++) argv.setAtIndex(ValueLayout.ADDRESS, i, a.allocateFrom(cmd[i]));
      MemorySegment none = a.allocate(ValueLayout.ADDRESS), pid = a.allocate(ValueLayout.JAVA_INT);
      int errno = (int) fn(LIBC, "posix_spawn", FunctionDescriptor.of(ValueLayout.JAVA_INT, ValueLayout.ADDRESS, ValueLayout.ADDRESS,
          ValueLayout.ADDRESS, ValueLayout.ADDRESS, ValueLayout.ADDRESS, ValueLayout.ADDRESS))
          .invokeExact(pid, a.allocateFrom(cmd[0]), MemorySegment.NULL, MemorySegment.NULL, argv, none);
      say(name, errno != 1, "errno " + errno);
    }
  }

  /** Finds a system service by name, without sending it anything. */
  static void service(String name) throws Throwable {
    try (Arena a = Arena.ofConfined()) {
      int bootstrap = LIBC.find("bootstrap_port").orElseThrow().reinterpret(4).get(ValueLayout.JAVA_INT, 0);
      int r = (int) fn(LIBC, "bootstrap_look_up", FunctionDescriptor.of(ValueLayout.JAVA_INT, ValueLayout.JAVA_INT, ValueLayout.ADDRESS,
          ValueLayout.ADDRESS)).invokeExact(bootstrap, a.allocateFrom(name), a.allocate(ValueLayout.JAVA_INT));
      if (r == 0 || r == 1100) say("service:" + name, r == 0, "status " + r); // BOOTSTRAP_NOT_PRIVILEGED
      else System.out.println("service:" + name + " unexpected status " + r);
    }
  }

  /** Whether the kernel would let this process do [operation], without doing it. */
  static void operation(String operation) throws Throwable {
    try (Arena a = Arena.ofConfined()) {
      int r = (int) fn(LIBC, "sandbox_check", FunctionDescriptor.of(ValueLayout.JAVA_INT, ValueLayout.JAVA_INT, ValueLayout.ADDRESS,
          ValueLayout.JAVA_INT)).invokeExact((int) ProcessHandle.current().pid(), a.allocateFrom(operation), 0);
      if (r < 0) throw new IllegalStateException("sandbox_check failed for " + operation);
      say("operation:" + operation, r == 0, "sandbox_check " + r);
    }
  }

  public static void main(String[] args) throws Throwable {
    Path scratch = Path.of(System.getenv("APKSIM_TMPFILE_DIR")), open = Path.of("/usr/bin/open");
    String java = Path.of(System.getProperty("java.home"), "bin", "java").toString();

    run("open", "/usr/bin/open", "--help");
    run("open-through-env", "/usr/bin/env", "/usr/bin/open", "--help");
    Path link = Files.createSymbolicLink(scratch.resolve("java"), open);
    run("open-through-a-link", link.toString(), "--help");
    Path copy = Files.copy(open, scratch.resolve("open-copy"));
    Files.setPosixFilePermissions(copy, PosixFilePermissions.fromString("rwxr-xr-x"));
    run("copy-of-open", copy.toString(), "--help");
    Path cp = scratch.resolve("true-copy");
    run("cp", "/bin/cp", "/usr/bin/true", cp.toString());
    run("copy-made-by-cp", cp.toString());
    Path script = Files.writeString(scratch.resolve("script"), "#!/usr/bin/env -S " + java + " -version\n");
    Files.setPosixFilePermissions(script, PosixFilePermissions.fromString("rwxr-xr-x"));
    run("own-script", script.toString());
    spawn("open-by-posix_spawn", "/usr/bin/open", "--help");
    spawn("copy-by-posix_spawn", cp.toString());
    for (String shell : List.of("sh", "bash", "zsh")) run(shell, "/bin/" + shell, "-c", "exit 0");
    run("osascript", "/usr/bin/osascript", "-e", "return 1");
    run("perl", "/usr/bin/perl", "-e", "1");
    run("launchctl", "/bin/launchctl", "version");
    run("true", "/usr/bin/true");
    run("java", java, "-version");
    run("jsengine", args[0] + "/apksim-jsengine", "64");  // ends with its input
    run("java-through-env", "/usr/bin/env", "A=B", java, "-version");

    for (String s : List.of("com.apple.lsd.open", "com.apple.lsd.openurl", "com.apple.lsd.mapdb", "com.apple.lsd.modifydb",
        "com.apple.coreservices.quarantine-resolver", "com.apple.SafariLaunchAgent",
        "com.apple.AuthenticationServicesCore.AuthenticationServicesAgent", "com.apple.coreservices.launchservicesd")) service(s);
    for (String o : List.of("lsopen", "appleevent-send", "job-creation")) operation(o);
  }
}
