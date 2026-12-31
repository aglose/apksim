package dev.apksim;

import java.io.File;
import java.io.IOException;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.StringTokenizer;

/**
 * The app's own {@code System.getenv}, {@code Runtime.exec} and {@code ProcessBuilder.environment} and {@code start}: the
 * translator sends those calls here (MethodTranslator). An app sees its app-scoped environment ({@link OsEnv}), whose PATH is a device's, and
 * so does a program it starts: with the host's, an app that looks for {@code su} in PATH's folders, or runs
 * {@code which su}, found the Mac's /usr/bin/su and took the device for a rooted one.
 *
 * <p>Only the app's calls: the process keeps the host's PATH, by which apksim finds its own helpers (cp, ip) and the
 * launcher starts the next standby. The JVM looks a program up in that one too, whatever environment the program is
 * given, so an app's {@code ls} or {@code mount} starts as before.
 */
public final class AppPrograms {
  private AppPrograms() {}

  /** Programs that find others in PATH: with a device's alone, {@code sh -c ls} would find no ls on the host. */
  private static final List<String> FINDERS = List.of("sh", "bash", "zsh", "dash", "env", "xargs", "nohup", "nice", "setsid",
      "timeout", "find");

  public static String getenv(String name) {
    return OsEnv.getenv(name);
  }

  public static Map<String, String> getenv() {
    Map<String, String> map = new LinkedHashMap<>();
    for (String entry : OsEnv.environ()) {
      int eq = entry.indexOf('=');
      if (eq > 0) map.put(entry.substring(0, eq), entry.substring(eq + 1));
    }
    return java.util.Collections.unmodifiableMap(map);
  }

  public static Process exec(Runtime runtime, String command) throws IOException {
    return exec(runtime, command, null, null);
  }

  public static Process exec(Runtime runtime, String command, String[] env) throws IOException {
    return exec(runtime, command, env, null);
  }

  public static Process exec(Runtime runtime, String command, String[] env, File dir) throws IOException {
    StringTokenizer words = new StringTokenizer(command);
    return runtime.exec(command, words.hasMoreTokens() ? environment(words.nextToken(), env) : env, dir);
  }

  public static Process exec(Runtime runtime, String[] command) throws IOException {
    return exec(runtime, command, null, null);
  }

  public static Process exec(Runtime runtime, String[] command, String[] env) throws IOException {
    return exec(runtime, command, env, null);
  }

  public static Process exec(Runtime runtime, String[] command, String[] env, File dir) throws IOException {
    return runtime.exec(command, command.length == 0 ? env : environment(command[0], env), dir);
  }

  /** The builder's own map, which began as the host's: what the app has not changed there becomes its own. */
  public static Map<String, String> environment(ProcessBuilder builder) {
    Map<String, String> env = builder.environment();
    if (Objects.equals(env.get("PATH"), System.getenv("PATH"))) put(env, "PATH", OsEnv.getenv("PATH"));
    if (Objects.equals(env.get("TZ"), System.getenv("TZ"))) put(env, "TZ", OsEnv.getenv("TZ"));
    return env;
  }

  public static Process start(ProcessBuilder builder) throws IOException {
    List<String> command = builder.command();
    if (command.isEmpty()) return builder.start();
    // For this start only: a builder whose environment the app has not asked for gets the app's anew at each one.
    Map<String, String> env = builder.environment();
    String path = env.get("PATH"), zone = env.get("TZ");
    try {
      put(env, "PATH", path(command.get(0), environment(builder).get("PATH")));
      return builder.start();
    } finally {
      put(env, "PATH", path);
      put(env, "TZ", zone);
    }
  }

  private static void put(Map<String, String> env, String name, String value) {
    if (value == null) env.remove(name);
    else env.put(name, value);
  }

  /** What a program is started with: the environment the app gives it, or else the app's own, as on a device. */
  private static String[] environment(String program, String[] given) {
    String[] env = given != null ? given.clone() : OsEnv.environ();
    for (int i = 0; i < env.length; i++) {
      if (env[i] != null && env[i].startsWith("PATH=")) env[i] = "PATH=" + path(program, env[i].substring(5));
    }
    return env;
  }

  /** The PATH for a program: one that finds others gets the host's folders where the device's were. */
  private static String path(String program, String path) {
    String host = System.getenv("PATH");
    if (program == null || path == null || host == null) return path;
    return FINDERS.contains(program.substring(program.lastIndexOf('/') + 1)) ? path.replace(OsEnv.PATH, host) : path;
  }
}
