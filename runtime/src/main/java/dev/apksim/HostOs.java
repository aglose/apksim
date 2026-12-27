package dev.apksim;

import java.nio.file.Path;

/**
 * Host libraries and process conventions for the Mac, Linux and Windows runtimes.
 */
public final class HostOs {
  public static final boolean MAC = System.getProperty("os.name", "").startsWith("Mac");
  public static final boolean WINDOWS = System.getProperty("os.name", "").startsWith("Windows");
  private static final boolean X86_64 = System.getProperty("os.arch", "").matches("amd64|x86_64");

  private HostOs() {}

  /** One of apksim's own native libraries, by base name ("libelfloader"). */
  public static Path runtimeLib(String baseName) {
    return Path.of(System.getProperty("apksim.runtime"), runtimeLibName(baseName));
  }

  public static String runtimeLibName(String baseName) {
    return baseName + (MAC ? ".dylib" : WINDOWS ? ".dll" : ".so");
  }

  /** Resolve transitive DLLs from the distribution without adding the working directory to PATH. */
  public static void loadCodec(String name) {
    if (WINDOWS) {
      System.load(runtimeLib("libwinpthread-1").toString());
      if (!name.equals("libaudioenc")) {
        System.load(runtimeLib("avutil-59").toString());
        System.load(runtimeLib("avcodec-61").toString());
        if (name.equals("libvtdecoder")) System.load(runtimeLib("swscale-8").toString());
      }
    }
    System.load(runtimeLib(name).toString());
  }

  /** Windows CreateProcess does not understand a script's shebang. Keep every argument
   * separate, including the APK path and options a browser session supplies. */
  public static java.util.List<String> launcher(Path path) {
    if (!WINDOWS) return java.util.List.of(path.toString());
    return java.util.List.of(System.getenv("APKSIM_GIT_BASH"), "--noprofile", "--norc", path.toString().replace('\\', '/'));
  }

  public static ProcessBuilder.Redirect nullInput() {
    return ProcessBuilder.Redirect.from(new java.io.File(WINDOWS ? "NUL" : "/dev/null"));
  }

  /** The APK's native code directory that matches this CPU. */
  static String apkAbi() {
    return X86_64 ? "x86_64" : "arm64-v8a";
  }
}
