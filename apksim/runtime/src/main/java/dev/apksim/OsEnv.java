package dev.apksim;

import android.system.ErrnoException;
import android.system.OsConstants;
import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/**
 * android.system.Os's environment calls (LocalSockets.ShadowSimLinux): getenv, setenv, unsetenv and environ, over an
 * app-scoped environment. All four had no shadow and answered null or did nothing.
 *
 * <p>The initial snapshot is taken lazily from {@link System#getenv()} (HotSpot's startup snapshot, never walking the
 * live C {@code char **environ} that host threads such as GTK in native/linux/webview_linux.c may reallocate) with
 * Android's standard {@code PATH}, {@code ANDROID_ROOT}, {@code ANDROID_DATA} and {@code ANDROID_STORAGE} applied. The
 * app's {@code System.getenv} reads it too ({@link AppPrograms}). Mutations
 * stay away from the host process's environment and so from simulator settings, but for {@code TZ}, which the host's
 * {@code localtime} reads there (native/bionic_common.c). Once {@link ElfLoader}
 * loads {@code libelfloader}, {@link #attachNative()} transfers the table into {@code native/bionic_common.c}'s
 * mutex-protected store so Java ({@code Os.*}) and loaded ELF code ({@code getenv}/{@code setenv}/{@code unsetenv}/
 * {@code putenv}/{@code clearenv}/{@code environ}) share one app-scoped environment.
 */
final class OsEnv {
  private OsEnv() {}

  /** bionic's _PATH_DEFPATH, which init gives every process. */
  static final String PATH = "/product/bin:/apex/com.android.runtime/bin:/apex/com.android.art/bin:/apex/com.android.virt/bin:"
      + "/system_ext/bin:/system/bin:/system/xbin:/odm/bin:/vendor/bin:/vendor/xbin";

  private static final Object LOCK = new Object();
  private static LinkedHashMap<String, String> env;
  private static boolean nativeAttached;

  private static LinkedHashMap<String, String> initialSnapshot() {
    LinkedHashMap<String, String> map = new LinkedHashMap<>(System.getenv());
    // Match what Android's init gives every app process and what native/bionic_common.c supplies.
    map.put("PATH", PATH);
    map.put("ANDROID_ROOT", "/system");
    map.put("ANDROID_DATA", "/data");
    map.put("ANDROID_STORAGE", "/storage");
    return map;
  }

  private static LinkedHashMap<String, String> table() {
    if (env == null) env = initialSnapshot();
    return env;
  }

  /** Hands the app-scoped environment to native/bionic_common.c once libelfloader is loaded. */
  static void attachNative() {
    synchronized (LOCK) {
      if (nativeAttached) return;
      ElfLoader.nativeEnvInit(pack(table()));
      env = null;
      nativeAttached = true;
    }
  }

  /** Restores the initial app-scoped snapshot between tests (SimRunner.SimTestEnvironment.resetState). */
  static void reset() {
    synchronized (LOCK) {
      if (nativeAttached) {
        ElfLoader.nativeEnvInit(pack(initialSnapshot()));
      } else {
        env = null;
      }
    }
  }

  static String getenv(String name) {
    Objects.requireNonNull(name, "name == null");
    if (invalidName(name)) return null;
    synchronized (LOCK) {
      if (nativeAttached) {
        byte[] value = ElfLoader.nativeGetenv(name.getBytes(StandardCharsets.UTF_8));
        return value == null ? null : new String(value, StandardCharsets.UTF_8);
      }
      return table().get(name);
    }
  }

  static void setenv(String name, String value, boolean overwrite) throws ErrnoException {
    Objects.requireNonNull(name, "name == null");
    Objects.requireNonNull(value, "value == null");
    if (invalidName(name)) throw new ErrnoException("setenv", OsConstants.EINVAL);
    int nul = value.indexOf('\0');
    String clean = nul >= 0 ? value.substring(0, nul) : value;
    synchronized (LOCK) {
      if (nativeAttached) {
        int err = ElfLoader.nativeSetenv(
            name.getBytes(StandardCharsets.UTF_8), clean.getBytes(StandardCharsets.UTF_8), overwrite);
        if (err != 0) throw new ErrnoException("setenv", err);
        return;
      }
      LinkedHashMap<String, String> map = table();
      if (overwrite || !map.containsKey(name)) map.put(name, clean);
    }
  }

  static void unsetenv(String name) throws ErrnoException {
    Objects.requireNonNull(name, "name == null");
    if (invalidName(name)) throw new ErrnoException("unsetenv", OsConstants.EINVAL);
    synchronized (LOCK) {
      if (nativeAttached) {
        int err = ElfLoader.nativeUnsetenv(name.getBytes(StandardCharsets.UTF_8));
        if (err != 0) throw new ErrnoException("unsetenv", err);
        return;
      }
      table().remove(name);
    }
  }

  static String[] environ() {
    synchronized (LOCK) {
      if (nativeAttached) {
        return unpack(ElfLoader.nativeEnviron());
      }
      LinkedHashMap<String, String> map = table();
      String[] out = new String[map.size()];
      int i = 0;
      for (Map.Entry<String, String> e : map.entrySet()) {
        out[i++] = e.getKey() + "=" + e.getValue();
      }
      return out;
    }
  }

  private static boolean invalidName(String name) {
    return name.isEmpty() || name.indexOf('=') >= 0 || name.indexOf('\0') >= 0;
  }

  private static byte[] pack(Map<String, String> map) {
    ByteArrayOutputStream out = new ByteArrayOutputStream(map.size() * 32);
    for (Map.Entry<String, String> e : map.entrySet()) {
      String k = e.getKey(), v = e.getValue();
      if (k == null || v == null || invalidName(k)) continue;
      int nul = v.indexOf('\0');
      if (nul >= 0) v = v.substring(0, nul);
      byte[] kb = k.getBytes(StandardCharsets.UTF_8);
      byte[] vb = v.getBytes(StandardCharsets.UTF_8);
      out.write(kb, 0, kb.length);
      out.write('=');
      out.write(vb, 0, vb.length);
      out.write(0);
    }
    return out.toByteArray();
  }

  private static String[] unpack(byte[] packed) {
    if (packed == null || packed.length == 0) return new String[0];
    List<String> out = new ArrayList<>();
    int start = 0;
    for (int i = 0; i < packed.length; i++) {
      if (packed[i] == 0) {
        out.add(new String(packed, start, i - start, StandardCharsets.UTF_8));
        start = i + 1;
      }
    }
    return out.toArray(new String[0]);
  }
}
