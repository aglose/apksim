package dev.apksim.gpu;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.concurrent.TimeUnit;

/**
 * Compiles translated AGSL shaders to native 4-wide ARM64 NEON SIMD {@code .dylib}s in this process's private temp
 * directory and unlinks each file immediately after {@code dlopen} (nothing persists on disk across launches, avoiding
 * cross-launch cache planting and stale failure files). Runs full-screen stress shaders (e.g. 6-octave FBM noise) in
 * ~3.1-3.7 ms overlapped on background GCD threads (120 fps, 0 dropped frames) while avoiding Metal's ~76 MB per-process
 * AGX GPU driver allocation and IOAccelerator buffers. Falls back transparently to Metal if no compiler is present,
 * inside the beam sandbox, or when a shader uses constructs that fail SIMD compilation.
 */
final class AgslCpuCompiler {
  private static final boolean SUPPORTED_HOST = dev.apksim.HostOs.MAC
      && "aarch64".equals(System.getProperty("os.arch"));

  private static volatile String[] toolchain; // {clang++, sdk}
  private static volatile boolean toolchainChecked;

  private AgslCpuCompiler() {}

  private static String[] findToolchain() {
    if (toolchainChecked) return toolchain;
    String[] found = null;
    if (SUPPORTED_HOST) {
      // Check direct CLT/Xcode paths only — never run /usr/bin/clang++ stub when CLT is absent (avoids macOS GUI popup).
      String[][] candidates = {
        {
          "/Library/Developer/CommandLineTools/usr/bin/clang++",
          "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk",
        },
        {
          "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang++",
          "/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk",
        },
      };
      for (String[] c : candidates) {
        if (Files.isExecutable(Path.of(c[0])) && Files.isDirectory(Path.of(c[1]))) {
          found = c;
          break;
        }
      }
    }
    toolchain = found;
    toolchainChecked = true;
    return found;
  }

  /**
   * Whether this host and launch configuration opts in to NEON CPU shader compilation ({@code -Dapksim.agslCpu=true}).
   * Off by default because macOS {@code dlopen()} incurs ~200 ms of syspolicyd scanning per fresh dylib (~310-730 ms
   * first shader draw vs ~80 ms for Metal compute); opt in when trading first-shader latency for ~95 MB lower active
   * shader memory (0 B Metal AGX driver).
   */
  static boolean enabled() {
    return SUPPORTED_HOST
        && Boolean.getBoolean("apksim.agslCpu")
        && !Boolean.getBoolean("apksim.beamSandbox")
        && findToolchain() != null;
  }

  /**
   * Translates and compiles {@code agslSource} to a native NEON SIMD pipeline handle (LSB set), or returns 0 to fall
   * back to Metal. {@code TrackedRuntimeShader.PROGRAMS} caches the returned handle in memory per source string.
   */
  static long compile(String agslSource) {
    if (!enabled()) return 0;
    String[] tc = findToolchain();
    if (tc == null) return 0;
    boolean logErrors = Boolean.getBoolean("apksim.agslCpu.log");
    Path srcFile = null;
    Path tmp = null;
    Path logFile = null;
    Process p = null;
    try {
      String cpp = AgslTranslator.translateCpu(agslSource);
      if (cpp == null) return 0;
      srcFile = Files.createTempFile("apksim-sh-", ".cpp");
      Files.writeString(srcFile, cpp, StandardCharsets.UTF_8);
      tmp = Files.createTempFile("apksim-sh-", ".dylib");
      ProcessBuilder pb = new ProcessBuilder(
          tc[0], "-isysroot", tc[1], "-O2", "-ffast-math", "-std=c++20", "-dynamiclib",
          "-x", "c++", "-Wno-everything", "-o", tmp.toString(), srcFile.toString());
      pb.redirectInput(ProcessBuilder.Redirect.from(new java.io.File("/dev/null")));
      if (logErrors) {
        logFile = Files.createTempFile("apksim-sh-", ".log");
        pb.redirectErrorStream(true);
        pb.redirectOutput(logFile.toFile());
      } else {
        pb.redirectOutput(ProcessBuilder.Redirect.DISCARD);
        pb.redirectError(ProcessBuilder.Redirect.DISCARD);
      }
      p = pb.start();
      boolean done = p.waitFor(10, TimeUnit.SECONDS);
      if (!done) {
        p.destroyForcibly();
        if (logErrors) System.err.println("[apksim] agslCpu timed out after 10 s; falling back to Metal");
        return 0;
      }
      if (p.exitValue() != 0 || !Files.isRegularFile(tmp)) {
        if (logErrors && logFile != null) {
          System.err.println("[apksim] agslCpu fallback to Metal:\n" + Files.readString(logFile, StandardCharsets.UTF_8));
        }
        return 0;
      }
      return GpuNative.loadCpuPipeline(tmp.toString());
    } catch (Throwable t) {
      if (logErrors) {
        System.err.println("[apksim] agslCpu error: " + t);
      }
      return 0;
    } finally {
      if (p != null && p.isAlive()) p.destroyForcibly();
      if (srcFile != null) {
        try { Files.deleteIfExists(srcFile); } catch (IOException ignored) {}
      }
      if (tmp != null) {
        try { Files.deleteIfExists(tmp); } catch (IOException ignored) {}
      }
      if (logFile != null) {
        try { Files.deleteIfExists(logFile); } catch (IOException ignored) {}
      }
    }
  }
}
