package dev.apksim.serve;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.TreeMap;

/**
 * Issue 743: environment variables the beam agent gives every app it starts (`apksim beam config env NAME=VALUE`, kept in
 * `STATE/beam/env.json`). Some SDKs read their switches from the environment (Flipper's Android client stays off with
 * `BUDDY_SONAR_DISABLED=true`); a `serve` host sets those in serve's own environment, which its instances inherit, but
 * the agent is started by launchd, so neither a page nor the Mac's owner could set one for a beamed app.
 *
 * Only the Mac's owner sets them (the command line, never a page), and only names that change what the app reads, not
 * how apksim, the JVM, the dynamic loader or the sandbox start: no `APKSIM_*`, `DYLD_*`, `LD_*`, `JAVA*`, `JDK_*`,
 * `_JAVA*`, `Malloc*`, `LC_*`, nor PATH, HOME, TMPDIR, LANG and the like. They reach the JVM only, never the launcher's
 * shell ({@link #encode}). Every beamed app, of every trusted site, reads them: switches, not secrets.
 *
 * A warm launch's JVM is a standby booted earlier, whose environment is fixed at its start: the variables' {@link #tag}
 * goes into the standby's name (`~DIGITS`, as allowed loopback ports do with `+PORT`), so a launch is handed only to a
 * standby booted with the same variables, and a change takes effect from the next session on.
 */
final class BeamEnv {
  /** At most this many variables, each value at most {@link #MAX_VALUE} characters. */
  static final int MAX_VARS = 32;
  static final int MAX_VALUE = 1024;

  private static final List<String> REFUSED_PREFIXES = List.of("APKSIM_", "DYLD_", "LD_", "JAVA", "JDK_", "_JAVA", "MALLOC", "LC_", "__CF");
  private static final java.util.Set<String> REFUSED = java.util.Set.of("PATH", "HOME", "TMPDIR", "TMP", "TEMP", "LANG", "LANGUAGE",
      "TZ", "CLASSPATH", "USER", "LOGNAME", "SHELL", "PWD", "OLDPWD", "TERM", "IFS", "ENV", "BASH_ENV", "CDPATH", "NO_SANDBOX",
      "CFFIXED_USER_HOME");

  private BeamEnv() {}

  /** Why a name may not be set, or null when it may. */
  static String refuse(String name) {
    if (name == null || !name.matches("[A-Za-z_][A-Za-z0-9_]{0,63}")) return "a name is letters, digits and _ (not starting with a digit), at most 64";
    String up = name.toUpperCase(Locale.ROOT);
    for (String p : REFUSED_PREFIXES) if (up.startsWith(p)) return name + " changes how apksim, the JVM or the sandbox start (" + p + "*)";
    if (REFUSED.contains(up)) return name + " changes how apksim, the JVM or the sandbox start";
    return null;
  }

  /** Why a value may not be set, or null when it may: printable characters (no control characters), at most {@link #MAX_VALUE}. */
  static String refuseValue(String value) {
    if (value == null) return "no value";
    if (value.length() > MAX_VALUE) return "a value is at most " + MAX_VALUE + " characters";
    for (int i = 0; i < value.length(); i++) if (Character.isISOControl(value.charAt(i))) return "a value has no control characters";
    return null;
  }

  /** The variables as kept, sorted by name; an entry that would be refused now is left out (with a line on stderr). */
  static Map<String, String> read(Path state) {
    Map<String, String> out = new TreeMap<>();
    Path f = file(state);
    try {
      if (Files.isRegularFile(f) && Json.parse(Files.readString(f)) instanceof Map<?, ?> m) {
        for (Map.Entry<?, ?> e : m.entrySet()) {
          String k = String.valueOf(e.getKey());
          String why = refuse(k);
          if (why == null && e.getValue() instanceof String v) why = refuseValue(v);
          else if (why == null) why = "not a string";
          if (why != null || out.size() >= MAX_VARS) {
            System.err.println("[beam] " + f + ": ignoring " + k + (why != null ? ": " + why : ": more than " + MAX_VARS));
            continue;
          }
          out.put(k, (String) e.getValue());
        }
      }
    } catch (IOException | RuntimeException e) {
      System.err.println("[beam] cannot read " + f + ": " + e.getMessage());
    }
    return out;
  }

  /** Sets (value non-null) or removes (null) one variable; {@code clear} removes them all first. Checked by the caller. */
  static void set(Path state, String name, String value, boolean clear) throws IOException {
    Map<String, String> m = clear ? new TreeMap<>() : read(state);
    if (name != null) {
      if (value == null) m.remove(name);
      else m.put(name, value);
    }
    if (m.size() > MAX_VARS) throw new IOException("at most " + MAX_VARS + " variables");
    StringBuilder b = new StringBuilder("{");
    for (Map.Entry<String, String> e : m.entrySet()) {
      b.append(b.length() > 1 ? "," : "").append("\n  ").append(Http.q(e.getKey())).append(": ").append(Http.q(e.getValue()));
    }
    b.append(m.isEmpty() ? "}\n" : "\n}\n");
    Path f = file(state);
    Files.createDirectories(f.getParent());
    Path tmp = f.resolveSibling("env.json." + ProcessHandle.current().pid() + ".tmp");
    Files.writeString(tmp, b, StandardCharsets.UTF_8);
    Files.move(tmp, f, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
  }

  /**
   * The standby-name tag for these variables: "" for none, else up to 10 decimal digits (a hash of the names and values).
   * Digits only, so no flag letter the launcher looks for in a standby's name (n, s, k, b, m, w) can appear in it.
   */
  static String tag(Map<String, String> env) {
    if (env.isEmpty()) return "";
    long h = 1469598103934665603L;
    for (Map.Entry<String, String> e : new TreeMap<>(env).entrySet()) {
      for (byte c : (e.getKey() + "=" + e.getValue()).getBytes(StandardCharsets.UTF_8)) h = (h ^ (c & 0xff)) * 1099511628211L;
      h = (h ^ 0) * 1099511628211L;
    }
    return Long.toString(Long.remainderUnsigned(h, 10_000_000_000L));
  }

  /**
   * The variables as the agent hands them to the launcher (`APKSIM_BEAM_ENV`): NAME=VALUE pairs separated by U+001F,
   * which no value holds ({@link #refuseValue} refuses control characters). The launcher adds them to the JVM's command
   * only, so they never become variables of its own shell.
   */
  static String encode(Map<String, String> env) {
    StringBuilder b = new StringBuilder();
    for (Map.Entry<String, String> e : new TreeMap<>(env).entrySet()) b.append(b.isEmpty() ? "" : "\u001f").append(e.getKey()).append('=').append(e.getValue());
    return b.toString();
  }

  /** The variables on one line, `NAME=VALUE NAME=VALUE` (the config command's output), or `none`. */
  static String describe(Map<String, String> env) {
    if (env.isEmpty()) return "none";
    StringBuilder b = new StringBuilder();
    for (Map.Entry<String, String> e : env.entrySet()) b.append(b.isEmpty() ? "" : " ").append(e.getKey()).append('=').append(e.getValue());
    return b.toString();
  }

  private static Path file(Path state) {
    return state.resolve("beam/env.json");
  }
}
