package dev.apksim.serve;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;

/**
 * Checks {@link Crash#hsErrLines} and {@link Crash#takeHsErr} on synthetic JDK 24-shaped crash reports
 * (scripts/check-crash.sh, CI; issue 523). Exits 1 if any check fails.
 */
public final class CrashCheck {
  private static int failures;

  private CrashCheck() {}

  public static void main(String[] args) throws Exception {
    List<String> l = Crash.hsErrLines(report(3, 2));
    check("header first", l.get(0).equals("[hs_err] # A fatal error has been detected by the Java Runtime Environment:"));
    check("thread", has(l, "[hs_err] Current thread (0x1):  JavaThread \"main\""));
    check("stack", has(l, "[hs_err] Stack: [0x1,0x2],  sp=0x3"));
    check("siginfo", has(l, "[hs_err] siginfo: si_signo: 11 (SIGSEGV), si_addr: 0x0"));
    check("native frames", has(l, "[hs_err] C  [libn.dylib+0x2]  n2+0x1") && !has(l, "[hs_err] C  [libn.dylib+0x3]  n3+0x1"));
    check("java frames", has(l, "[hs_err] j  A.m1()V+1") && !has(l, "[hs_err] j  A.m2()V+1"));
    check("no cut mark", l.stream().noneMatch(x -> x.contains("cut)")));
    check("siginfo before frames", l.indexOf("[hs_err] siginfo: si_signo: 11 (SIGSEGV), si_addr: 0x0") < l.indexOf("[hs_err] Native frames: (J=compiled Java code)"));
    check("nothing else", l.stream().noneMatch(x -> x.contains("secret") || x.contains("HOME=") || x.contains("x0=")));
    check("reason", "native crash: SIGSEGV in libsystem_platform.dylib (_platform_memmove+0xbc)".equals(Crash.hsErrReason(l)));

    List<String> deep = Crash.hsErrLines(report(500, 500));
    check("deep: siginfo kept", has(deep, "[hs_err] siginfo: si_signo: 11 (SIGSEGV), si_addr: 0x0"));
    check("deep: native limit", has(deep, "[hs_err] C  [libn.dylib+0x" + Integer.toHexString(Crash.MAX_NATIVE_FRAMES - 1) + "]  n" + (Crash.MAX_NATIVE_FRAMES - 1) + "+0x1")
        && !has(deep, "[hs_err] C  [libn.dylib+0x" + Integer.toHexString(Crash.MAX_NATIVE_FRAMES) + "]  n" + Crash.MAX_NATIVE_FRAMES + "+0x1"));
    check("deep: java limit", has(deep, "[hs_err] j  A.m" + (Crash.MAX_JAVA_FRAMES - 1) + "()V+1") && !has(deep, "[hs_err] j  A.m" + Crash.MAX_JAVA_FRAMES + "()V+1"));
    check("deep: cut marks", has(deep, "[hs_err] ... (more native frames cut)") && has(deep, "[hs_err] ... (more Java frames cut)"));
    check("deep: under the log's tail, " + deep.size(), deep.size() + 2 < Crash.TAIL_LINES);
    check("deep: reason", "native crash: SIGSEGV in libsystem_platform.dylib (_platform_memmove+0xbc)".equals(Crash.hsErrReason(deep)));

    check("no header", Crash.hsErrLines("not a report\n# a comment later\nHOME=/x\n").isEmpty());

    // KnownGaps' lines say what the app met, not why it ended: never a session's reason.
    Crash.Reason reason = new Crash.Reason();
    reason.line("[apksim] --activity .X: no activity .X in the manifest");
    reason.line("[apksim] known gaps: the manifest declares what apksim ignores: sharedUserId is ignored. https://x");
    check("known gaps are no end reason (" + reason.text() + ")", reason.text().startsWith("--activity .X"));
    reason.line("[apksim] exit 134: native crash: SIGSYS in lib/arm64-v8a/liba.so+0x10: the library");
    reason.line("[apksim] known gaps in this run: manifest: sharedUserId is ignored");
    check("nor after the exit line (" + reason.text() + ")", reason.text().startsWith("exit 134: native crash: SIGSYS"));

    Path dir = Files.createTempDirectory("apksim-crash-check");
    Files.writeString(dir.resolve("hs_err_pid7.log"), report(1, 1));
    Files.writeString(dir.resolve("hs_err_pid8.log"), report(1, 1));
    List<String> two = Crash.takeHsErr(dir, 7, -1, 8, 9);
    check("two files, each with its header", two.stream().filter(x -> x.startsWith("[hs_err] # Problematic frame")).count() == 2);
    check("files deleted", !Files.exists(dir.resolve("hs_err_pid7.log")) && !Files.exists(dir.resolve("hs_err_pid8.log")));
    Files.delete(dir);

    String launcher = System.getProperty("apksim.launcher");
    if (launcher != null) launcherChecks(launcher);

    if (failures > 0) {
      System.out.println(failures + " crash check(s) failed");
      System.exit(1);
    }
    System.out.println("crash checks passed");
  }

  /**
   * `apksim --crash-summary FILE 134` (the launcher's awk, run by the JVM's -XX:OnError) on synthetic reports: its first
   * line must be what {@link Crash#hsErrReason} says of the same report, so a launch and a serve session word a crash alike.
   */
  private static void launcherChecks(String launcher) throws Exception {
    Path dir = Files.createTempDirectory("apksim-crash-launcher");
    String base = report(1, 1);
    String sys = "# C  [libsystem_platform.dylib+0x341c]  _platform_memmove+0xbc";
    String cxx = base.replace(sys, "# C  [libc++_shared.so+0x1234]  std::__ndk1::foo(int)+0x10");
    String bare = base.replace(sys, "# C  0x0000007000004608");
    String vm = base.replace(sys, "# V  [libjvm.dylib+0x85a700]  Unsafe_GetInt(JNIEnv_*, _jobject*, _jobject*, long)+0xc4");
    String java = base.replace(sys, "# J 123 c1 a.b.C.m()V (10 bytes) @ 0x0000000112345678 [0x0000000112345600+0x78]");
    String oom = "#\n# There is insufficient memory for the Java Runtime Environment to continue.\n"
        + "# Native memory allocation (mmap) failed to map 1048576 bytes.\n#\n#  Internal Error (os_linux.cpp:1), pid=7, tid=9\n#\n\n"
        + "---------------  S U M M A R Y ------------\n\nCommand Line: Main\n\n";
    String[][] cases = {{"libsystem frame", base}, {"libc++_shared.so frame", cxx}, {"bare address", bare}, {"VM frame", vm},
        {"Java frame", java}, {"out of memory, no signal", oom}};
    for (String[] c : cases) {
      Path f = dir.resolve("hs_err_pid7.log");
      Files.writeString(f, c[1]);
      String reason = Crash.hsErrReason(Crash.hsErrLines(c[1]));
      String want = "[apksim] exit 134: " + (reason != null ? reason : "native crash: fatal error");
      List<String> out = run(launcher, f);
      check("launcher: " + c[0] + " (" + (out.isEmpty() ? "no output" : out.get(0)) + ")", !out.isEmpty() && out.get(0).equals(want));
    }
    // An address inside a library the ELF loader mapped is named from the loader's list (awk only: serve has none).
    Files.writeString(dir.resolve("elf-modules"), "0x7000000000 0x20000 lib/arm64-v8a/libfoo.so\n0x7000100000 0x1000 lib/arm64-v8a/libbar.so\n");
    Files.writeString(dir.resolve("hs_err_pid7.log"), bare.replace("0x0000007000004608", "0x00000070000046f8"));
    List<String> m = run(launcher, dir.resolve("hs_err_pid7.log"));
    check("launcher: a mapped library's address (" + (m.isEmpty() ? "no output" : m.get(0)) + ")",
        !m.isEmpty() && m.get(0).equals("[apksim] exit 134: native crash: SIGSEGV in lib/arm64-v8a/libfoo.so+0x46f8"));
    check("launcher: null fault address", has(m, "[apksim]   siginfo: si_signo: 11 (SIGSEGV), si_addr: 0x0"));
    Files.writeString(dir.resolve("hs_err_pid7.log"), bare.replace("SIGSEGV (0xb)", "SIGBUS (0xa)")
        .replace("11 (SIGSEGV), si_addr: 0x0", "10 (SIGBUS), si_code: 2 (BUS_ADRERR), si_addr: 0x0000007000100018"));
    List<String> bus = run(launcher, dir.resolve("hs_err_pid7.log"));
    check("launcher: faulting instruction and data address in different libraries",
        bus.get(0).endsWith("SIGBUS in lib/arm64-v8a/libfoo.so+0x4608")
            && has(bus, "[apksim]   siginfo: si_signo: 10 (SIGBUS), si_code: 2 (BUS_ADRERR), si_addr: 0x0000007000100018 (lib/arm64-v8a/libbar.so+0x18)"));
    // A stack overflow (issue 876): the fault next to sp, in the guard pages at the bottom of the thread's stack. Worded
    // the same by both; a fault elsewhere on a real stack, or far from sp, is not one.
    String overflow = bare.replace("SIGSEGV (0xb)", "SIGBUS (0xa)")
        .replace("Stack: [0x1,0x2],  sp=0x3", "Stack: [0x0000000171fc8000,0x00000001721cb000],  sp=0x0000000171fcb950,  free space=14k")
        .replace("11 (SIGSEGV), si_addr: 0x0", "10 (SIGBUS), si_code: 1 (BUS_ADRALN), si_addr: 0x0000000171fcb958");
    String deepFault = overflow.replace("sp=0x0000000171fcb950,  free space=14k", "sp=0x00000001721ca000,  free space=2048k");
    String[][] stacks = {{"stack overflow", overflow, "native crash: stack overflow (SIGBUS) in lib/arm64-v8a/libfoo.so+0x46f8"},
        {"fault far from sp", deepFault, "native crash: SIGBUS in lib/arm64-v8a/libfoo.so+0x46f8"}};
    for (String[] c : stacks) {
      Files.writeString(dir.resolve("hs_err_pid7.log"), c[1].replace("0x0000007000004608", "0x00000070000046f8"));
      List<String> o = run(launcher, dir.resolve("hs_err_pid7.log"));
      String reason = Crash.hsErrReason(Crash.hsErrLines(c[1]));
      check("launcher: " + c[0] + " (" + (o.isEmpty() ? "no output" : o.get(0)) + ")", !o.isEmpty() && o.get(0).equals("[apksim] exit 134: " + c[2]));
      check("reason: " + c[0] + " (" + reason + ")", reason != null && reason.startsWith(c[2].replaceFirst(" in .*", "")));
    }
    check("launcher: no register dump or environment", bus.stream().noneMatch(line -> line.contains("secret")));
    check("launcher: the marker for the abort handler", Files.exists(dir.resolve("crash-reported")));
    // What the loader and KnownGaps leave beside elf-modules: the last missing functions called, the unimplemented
    // imports of the crashing library and of the one that imports the last called, and this run's known gaps.
    String own = bare.replace("0x0000007000004608", "0x00000070000046f8");
    Files.writeString(dir.resolve("hs_err_pid7.log"), own);
    check("launcher: no word of missing functions without any", run(launcher, dir.resolve("hs_err_pid7.log")).stream()
        .noneMatch(l -> l.contains("missing functions") || l.contains("nothing here implements") || l.contains("known gaps") || l.contains("--engine")));
    Files.writeString(dir.resolve("elf-missing"), "lib/arm64-v8a/libfoo.so f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13\n"
        + "lib/arm64-v8a/libbar.so b1\nlib/arm64-v8a/libother.so o1\n");
    Files.writeString(dir.resolve("elf-called"), "b1 f2\n");
    Files.writeString(dir.resolve("known-gaps"), "[apksim] known gaps in this run: manifest: sharedUserId is ignored\n");
    List<String> lacks = run(launcher, dir.resolve("hs_err_pid7.log"));
    check("launcher: the missing functions called", has(lacks, "[apksim]   missing functions native code called before this, the last one first: b1, f2"));
    check("launcher: the crashing library's missing imports, twelve at most",
        has(lacks, "[apksim]   lib/arm64-v8a/libfoo.so imports 13 functions nothing here implements: f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12, ..."));
    check("launcher: those of the last called one's library", has(lacks, "[apksim]   lib/arm64-v8a/libbar.so imports 1 function nothing here implements: b1"));
    check("launcher: no other library's", lacks.stream().noneMatch(l -> l.contains("libother")));
    check("launcher: the known gaps", has(lacks, "[apksim] known gaps in this run: manifest: sharedUserId is ignored"));
    // An app that had not drawn and had called a missing function: the other engine is named (EngineHint), else not.
    boolean hasOne = System.getProperty("os.name").startsWith("Mac") || "amd64".equals(System.getProperty("os.arch"));
    check("launcher: the other engine before the first frame", hasOne == lacks.stream().anyMatch(l -> l.contains("--engine droidsim")));
    Files.writeString(dir.resolve("first-frame"), "");
    check("launcher: not after it", run(launcher, dir.resolve("hs_err_pid7.log")).stream().noneMatch(l -> l.contains("--engine droidsim")));
    // Native code that wanted OpenGL ES on a Mac without a library for it: what to run instead, drawn or not.
    String gles = "[apksim] the app's native code draws with OpenGL ES, and this Mac has no library for it (ANGLE). To get it, run: apksim gles install";
    Files.writeString(dir.resolve("elf-gles"), gles + "\n");
    check("launcher: no OpenGL ES library, after the first frame", has(run(launcher, dir.resolve("hs_err_pid7.log")), gles));
    Files.delete(dir.resolve("first-frame"));
    List<String> noGles = run(launcher, dir.resolve("hs_err_pid7.log"));
    check("launcher: and before it, with no other engine", has(noGles, gles) && noGles.stream().noneMatch(l -> l.contains("--engine droidsim")));
    Files.writeString(dir.resolve("hs_err_pid7.log"), vm);
    List<String> jvm = run(launcher, dir.resolve("hs_err_pid7.log"));
    check("launcher: a crash with no APK library in it has the known gaps alone", has(jvm, "[apksim] known gaps in this run: manifest: sharedUserId is ignored")
        && jvm.stream().noneMatch(l -> l.contains("OpenGL ES") || l.contains("missing functions") || l.contains("--engine") || l.contains("nothing here implements")));
    // W^X / mprotect code-page diagnostics (issue 1289): linked to the crashing APK library, omitted for JVM/other libs.
    Files.delete(dir.resolve("elf-gles"));
    Files.writeString(dir.resolve("elf-wx"),
        "rwx mmap lib/arm64-v8a/libfoo.so+0x1200\n"
            + "self lib/arm64-v8a/libfoo.so 0x7000004000 0x700000c000 0x4000 0xc000 lib/arm64-v8a/libfoo.so+0x46f8\n"
            + "strip lib/arm64-v8a/libfoo.so 0x7000004000 0x700000c000 0x4000 0xc000 0x3 lib/arm64-v8a/libfoo.so+0x1400\n"
            + "strip lib/arm64-v8a/libnear.so 0x7000004000 0x7000008000 0x4000 0x8000 0x3 lib/arm64-v8a/libnear.so+0x1400\n"
            + "strip lib/arm64-v8a/libother.so 0x7000010000 0x7000014000 0x4000 0x8000 0x3 lib/arm64-v8a/libother.so+0x1400\n"
            + "rwx mmap lib/arm64-v8a/libother.so+0x200\n");
    String wxBus = bare.replace("0x0000007000004608", "0x00000070000046f8")
        .replace("SIGSEGV (0xb)", "SIGBUS (0xa)")
        .replace("11 (SIGSEGV), si_addr: 0x0", "10 (SIGBUS), si_code: 1 (BUS_ADRALN), si_addr: 0x00000070000046f8");
    Files.writeString(dir.resolve("hs_err_pid7.log"), wxBus);
    List<String> wxOut = run(launcher, dir.resolve("hs_err_pid7.log"));
    check("launcher: wx rwx note for crashing library",
        has(wxOut, "[apksim]   mmap(PROT_WRITE|PROT_EXEC) was refused earlier in lib/arm64-v8a/libfoo.so+0x1200 (macOS Apple Silicon enforces W^X)"));
    check("launcher: wx self-mprotect note for crashing library",
        has(wxOut, "[apksim]   mprotect refused to remove execute permission from active code page of lib/arm64-v8a/libfoo.so (0x4000-0xc000, caller lib/arm64-v8a/libfoo.so+0x46f8); macOS Apple Silicon enforces W^X and 16 KB pages"));
    check("launcher: wx strip note of another library whose range the fault is in",
        has(wxOut, "[apksim]   mprotect changed code pages of lib/arm64-v8a/libnear.so (0x4000-0x8000) to non-executable (prot=0x3, caller lib/arm64-v8a/libnear.so+0x1400) before this fault; macOS Apple Silicon enforces W^X and 16 KB pages"));
    check("launcher: wx strip note of the crashing library",
        has(wxOut, "[apksim]   mprotect changed code pages of lib/arm64-v8a/libfoo.so (0x4000-0xc000) to non-executable (prot=0x3, caller lib/arm64-v8a/libfoo.so+0x1400) before this fault; macOS Apple Silicon enforces W^X and 16 KB pages"));
    check("launcher: no wx note for unrelated library", wxOut.stream().noneMatch(l -> l.contains("libother")));
    Files.writeString(dir.resolve("hs_err_pid7.log"), vm);
    List<String> jvmWx = run(launcher, dir.resolve("hs_err_pid7.log"));
    check("launcher: no wx note for JVM crash", jvmWx.stream().noneMatch(l -> l.contains("W^X")));
    // A missing report: a line saying so, never a failure.
    List<String> none = run(launcher, dir.resolve("nothing-here.log"));
    check("launcher: a missing report (" + none + ")", none.size() == 1 && none.get(0).startsWith("[apksim] exit 134: native crash (no report"));
    try (var d = Files.newDirectoryStream(dir)) {
      for (Path p : d) Files.delete(p);
    }
    Files.delete(dir);
  }

  private static List<String> run(String launcher, Path file) throws Exception {
    Process p = new ProcessBuilder(launcher, "--crash-summary", file.toString(), "134").redirectErrorStream(true).start();
    String out = new String(p.getInputStream().readAllBytes(), java.nio.charset.StandardCharsets.UTF_8);
    check("launcher exits 0", p.waitFor() == 0);
    return out.isBlank() ? List.of() : List.of(out.split("\n"));
  }

  /** A report shaped as JDK 24 writes it, with `natives` native and `javas` Java frames. */
  private static String report(int natives, int javas) {
    StringBuilder b = new StringBuilder();
    b.append("#\n# A fatal error has been detected by the Java Runtime Environment:\n#\n");
    b.append("#  SIGSEGV (0xb) at pc=0x00000001887b341c, pid=7, tid=9\n#\n# Problematic frame:\n");
    b.append("# C  [libsystem_platform.dylib+0x341c]  _platform_memmove+0xbc\n#\n\n");
    b.append("---------------  S U M M A R Y ------------\n\nCommand Line: -Dsecret=1 Main\n\n");
    b.append("---------------  T H R E A D  ---------------\n\n");
    b.append("Current thread (0x1):  JavaThread \"main\"\n\n");
    b.append("Stack: [0x1,0x2],  sp=0x3\n");
    b.append("Native frames: (J=compiled Java code)\n");
    for (int i = 0; i < natives; i++) b.append("C  [libn.dylib+0x").append(Integer.toHexString(i)).append("]  n").append(i).append("+0x1\n");
    b.append("\nJava frames: (J=compiled Java code)\n");
    for (int i = 0; i < javas; i++) b.append("j  A.m").append(i).append("()V+1\n");
    b.append("\nsiginfo: si_signo: 11 (SIGSEGV), si_addr: 0x0\n\n");
    b.append("Registers:\n x0=0x0000000000000001 secret\n\nTop of Stack: (sp=0x3)\n0x3: secret\n\nInstructions: (pc=0x1)\n0x1: secret\n\n");
    b.append("---------------  P R O C E S S  ---------------\n\nEnvironment Variables:\nHOME=/Users/secret\n\n");
    return b.toString();
  }

  private static boolean has(List<String> lines, String line) {
    return lines.contains(line);
  }

  private static void check(String what, boolean ok) {
    if (ok) return;
    failures++;
    System.out.println("FAILED: " + what);
  }
}
