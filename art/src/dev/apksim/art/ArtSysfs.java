package dev.apksim.art;

import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Virtual hardware state files under {@code /sys} per VM ({@code --sysfs PATH=VALUE} and the {@code sysfs} command).
 */
final class ArtSysfs {
  static final int ENTRY_MAX = 32;
  private final Map<String, String> entries = new ConcurrentHashMap<>();

  private ArtSysfs() {}

  static ArtSysfs of(Vm vm) { return vm.state(ArtSysfs.class, v -> new ArtSysfs()); }

  static String normalize(String path) {
    if (path == null || !path.startsWith("/sys/") || path.indexOf('\0') >= 0 || path.endsWith("/")) {
      throw new IllegalArgumentException("the path must be a file under /sys/");
    }
    String key = Path.of(path).normalize().toString().replace('\\', '/');
    if (!key.startsWith("/sys/") || key.equals("/sys/")) {
      throw new IllegalArgumentException("the path must be a file under /sys/");
    }
    return key;
  }

  static void validateSpec(String spec) {
    int eq = spec.indexOf('=');
    if (eq <= 0) throw new IllegalArgumentException("--sysfs takes /sys/PATH=VALUE");
    normalize(spec.substring(0, eq));
  }

  void seed(List<String> specs) {
    for (String spec : specs) {
      int eq = spec.indexOf('=');
      if (eq <= 0) throw new IllegalArgumentException("--sysfs takes /sys/PATH=VALUE");
      set(spec.substring(0, eq), spec.substring(eq + 1));
    }
  }

  synchronized void set(String path, String value) {
    String key = normalize(path);
    if (!entries.containsKey(key) && entries.size() >= ENTRY_MAX) {
      throw new IllegalArgumentException("at most " + ENTRY_MAX + " entries");
    }
    entries.put(key, value + "\n");
  }

  String text(String canonicalPath) {
    return entries.get(canonicalPath);
  }

  byte[] bytes(String canonicalPath) {
    String v = entries.get(canonicalPath);
    return v == null ? null : v.getBytes(StandardCharsets.UTF_8);
  }

  boolean isDir(String canonicalPath) {
    if (entries.isEmpty() || !canonicalPath.startsWith("/sys")) return false;
    String prefix = canonicalPath.endsWith("/") ? canonicalPath : canonicalPath + "/";
    for (String key : entries.keySet()) if (key.startsWith(prefix)) return true;
    return false;
  }

  Set<String> children(String canonicalPath) {
    if (entries.isEmpty() || !canonicalPath.startsWith("/sys")) return Set.of();
    String prefix = canonicalPath.endsWith("/") ? canonicalPath : canonicalPath + "/";
    Set<String> out = new TreeSet<>();
    for (String key : entries.keySet()) {
      if (!key.startsWith(prefix)) continue;
      int slash = key.indexOf('/', prefix.length());
      out.add(slash < 0 ? key.substring(prefix.length()) : key.substring(prefix.length(), slash));
    }
    return out;
  }

  String command(String arg) {
    String trimmed = arg.trim();
    if (trimmed.isEmpty()) {
      if (entries.isEmpty()) return "sysfs: none";
      StringBuilder sb = new StringBuilder();
      for (String k : new TreeSet<>(entries.keySet())) {
        if (sb.length() > 0) sb.append(", ");
        sb.append(k).append('=').append(entries.get(k).stripTrailing());
      }
      return sb.toString();
    }
    String[] a = trimmed.split("\\s+");
    try {
      if (a[0].equals("clear")) {
        if (a.length != 2) return "error: usage: sysfs clear PATH|all";
        if (a[1].equals("all")) {
          entries.clear();
          return "ok";
        }
        String key = normalize(a[1]);
        if (entries.remove(key) == null) return "error: sysfs: " + a[1] + " is not set";
        return "ok";
      }
      if (a.length == 1) {
        String key = normalize(a[0]);
        String val = entries.get(key);
        return val == null ? "error: sysfs: " + a[0] + " is not set" : val.stripTrailing();
      }
      int sp = trimmed.indexOf(' ');
      String path = trimmed.substring(0, sp);
      String value = trimmed.substring(sp + 1);
      set(path, value);
      return "ok";
    } catch (IllegalArgumentException e) {
      return "error: sysfs: " + e.getMessage();
    }
  }
}
