package dev.apksim;

import android.os.Environment;
import apksim.relocated.com.google.common.collect.Table;
import java.io.IOException;
import java.io.Reader;
import java.io.Writer;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;
import java.util.Properties;
import java.util.Set;
import java.util.TreeMap;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.shadows.ShadowEnvironment;
import org.robolectric.shadows.ShadowSettings;
import org.robolectric.util.ReflectionHelpers;

/**
 * What a data slot keeps of the device beside the app's own data, in {@code <slot>.device/} next to it (so
 * {@code --fresh}, {@code ctl.py erase} and apksim serve's cleanup clear it with the slot): external storage
 * ({@code sdcard/}, what the app sees as /sdcard and adb pushes to) and the Settings providers' values
 * ({@code settings.properties}: Global, Secure and System as the app and {@code adb shell settings put} left them). On a
 * device both outlive the app's process, and apps keep things there on purpose (a device id in /sdcard, a setup-done flag
 * in Settings.Global that survives clearing the app's data); Robolectric keeps both per process, so every launch began
 * without them. Running instances only: a test run starts each test from a clean device, as before.
 *
 * <p>Settings live in Robolectric's shadows' static maps, which have no write hook, so the values that differ from the
 * defaults the slot was taken with are written when they change (checked from Host's loop every 250 ms, as a device's
 * settings provider writes its file a moment after a change) and on the way out. animator_duration_scale and font_scale
 * are not kept: they are apksim's device controls (animscale, fontscale, --font-scale), which set more than the value;
 * a --setting of one goes through that control's code instead. bluetooth_on is not kept either: the adapter's state
 * follows --bluetooth (default on) at every launch, and a --setting of it is refused with a pointer there. Nor are the
 * keys that follow the radios, the appearance and the like ({@link DeviceSettings#LIVE}).
 *
 * <p>The app-level locales an app sets with LocaleManager are in {@code app-locales.properties} beside them, keyed by
 * package, as a device keeps them across the app's process restarts ({@link #setAppLocales}).
 */
final class SlotDevice {
  private static final String SETTINGS = "settings.properties";
  private static final String INSTALL_TIME = "install-time";
  private static final String APP_LOCALES = "app-locales.properties";
  /** Keys that the device controls own. */
  private static final Set<String> NOT_KEPT =
      Set.of("global/animator_duration_scale", "system/font_scale", "global/bluetooth_on");
  /** A key the defaults had and the app deleted is kept as this prefix plus the key. */
  private static final String DELETED = "!";
  private static final long CHECK_NANOS = 250_000_000L;

  private static volatile Path dir;
  /** The settings when the slot was taken (DeviceSettings.seed's), before anything stored was applied: what "differs" is measured against. */
  private static Map<String, String> defaults;
  /** What the settings file holds. */
  private static Map<String, String> saved;
  /** The shadow values that produced saved, including settings excluded from the file. */
  private static SettingsSnapshot lastSettings;
  private static long nextCheck;

  private SlotDevice() {}

  /** The device folder of the slot this instance holds, or null (a test run, a standby's warm-up). */
  static Path currentDir() {
    return dir;
  }

  /** The device folder of a data slot. */
  static Path dirFor(Path slot) {
    return slot.resolveSibling(slot.getFileName() + ".device");
  }

  /** Before Application.attachBaseContext / onCreate (Host.usePersistentDataDir): external storage and settings from the slot. */
  static synchronized void take(Path slot, boolean fresh, android.content.Context app) throws IOException {
    processInstallDir = null;
    processInstallTimes = null;
    Path d = dirFor(slot);
    if (fresh && Files.isDirectory(d)) Storage.clearDataDir(d);
    Path from = SavedData.from();
    if (from != null) SavedData.copyInto(from, slot, d);
    Path sd = d.resolve("sdcard");
    Files.createDirectories(sd);
    // What the app is told: /storage/emulated/0, as on a device, while native/devicepaths.c sends file calls on it to sd
    // (DevicePaths); else sd itself, as before. Everything below the app reads uses it; seeds are written to sd.
    Path shown = DevicePaths.map(sd) ? Path.of(DevicePaths.ROOT) : sd;
    // /sdcard and its public folders (Download, Pictures...) are one tree, mounted, as on a device's emulated storage.
    // Robolectric's are two temp folders that start "removed".
    ShadowEnvironment.setExternalStorageDirectory(shown);
    ShadowEnvironment.setExternalStoragePublicDirectory(shown);
    mount(shown, app);

    // The launch's seeds set the device up once: an app that restarted its process (Restarts) finds /sdcard and the
    // settings as it left them.
    boolean restarted = Restarts.restarted() || AppProcesses.other();  // (another process of the app: they are there)
    if (!restarted) seedFiles(sd);
    // --data-file is written at every launch, a restarted app's too (issue 752): it says how this app starts.
    // (a task restore, an update adb installed and `am force-stop` keep the app’s latest writes)
    if (!AppProcesses.other() && Restarts.restoreId() == null && !Updates.justInstalled() && !Restarts.stopped()) seedDataFiles(slot);
    lastSettings = null;
    defaults = new SettingsSnapshot().asStrings();
    restoreAppLocales(d, System.getProperty("apksim.package"));
    Map<String, String> stored = read(d.resolve(SETTINGS));
    stored.forEach((k, v) -> {
      if (!DeviceSettings.LIVE.contains(k.startsWith(DELETED) ? k.substring(DELETED.length()) : k)) apply(k, v);
    });
    // A restarted app has its --setting values in the slot, but for the LIVE ones, which no slot keeps.
    applySeeds(app, restarted);
    dir = d;
    saved = stored;
    flush();
    // Ctrl-C or SIGTERM on a cold launch, or the app's System.exit, end the JVM past every other flush: a value set
    // within the last 250 ms would be lost. A no-op once close() has run, so never the reset's defaults.
    Runtime.getRuntime().addShutdownHook(new Thread(SlotDevice::close, "apksim-slot-settings"));
  }

  /**
   * The app's own locale as its slot keeps it, read before the slot is taken: SimRunner's configuration makes the
   * Application's resources and JVM default that locale, as {@link DeviceControls#applyLaunchOptions} does later.
   * Null when the slot keeps none, or when --fresh or --avd-wipe clears it (as {@link #take} does).
   */
  static String launchAppLocale() {
    String pkg = System.getProperty("apksim.package");
    if (pkg == null || TestActivities.testRun()) return null;
    try {
      Path from = SavedData.from();  // --data-from: what the slot is about to be a copy of
      if (from != null) return firstLocale(from.resolve("device"), pkg);
      if (Boolean.getBoolean("apksim.fresh") && !Restarts.restarted() && !AppProcesses.other()) return null;
      Path slot = Storage.peekDataDir(Path.of(System.getProperty("apksim.cacheRoot")), pkg);
      if (slot == null) return null;
      if (!AppProcesses.other() && Host.avdWipeDue(Host.avdWipeMarker(pkg, slot))) return null;  // --avd-wipe clears the slot, as usePersistentDataDir does
      return firstLocale(dirFor(slot), pkg);
    } catch (IOException | RuntimeException e) {
      return null;  // the slot is taken later and reports its own problem
    }
  }

  /** The app's first locale in a device folder: LocaleManager's first entry is the one that applies. Null without one. */
  private static String firstLocale(Path d, String pkg) {
    String tags = appLocales(d).get(pkg);
    return tags == null || tags.isEmpty() ? null : tags.split(",")[0];
  }

  /**
   * The app's stored locales become what LocaleManager reports from the start (ShadowSimLocaleManager). A damaged file
   * counts as none. Applied to the configuration later, at launch (DeviceControls.applyLaunchOptions).
   */
  private static void restoreAppLocales(Path d, String pkg) {
    if (pkg == null) return;
    ShadowSimLocaleManager.restore(pkg, appLocales(d).get(pkg));
  }

  /**
   * External storage at [shown] is a device's: mounted, emulated, not removable. Robolectric's starts "removed". Also at
   * each test's setup (MediaStoreProvider.install), where what the test sets afterwards replaces it. The File overloads
   * and the volumes: {@link ShadowSimEnvironment}, {@link ShadowSimStorageManager}.
   */
  static void mount(Path shown, android.content.Context app) {
    // The framework's own list of external storage folders (Environment.UserEnvironment.getExternalDirs, Robolectric's
    // a list only tests add to): /sdcard first, as on a device. Empty, Environment.isExternalStorageManager() threw
    // ArrayIndexOutOfBoundsException reading its first entry (an app checking all-files access ended at its first
    // screen), and getExternalMediaDirs/getObbDirs were empty.
    java.util.List<java.io.File> dirs = ReflectionHelpers.getStaticField(ShadowEnvironment.class, "externalDirs");
    dirs.remove(shown.toFile());
    dirs.add(0, shown.toFile());
    // All-files access is an app op that starts at its default, which isExternalStorageManager() then decides by the
    // MANAGE_EXTERNAL_STORAGE permission (not granted at install): false, as on a device. Robolectric answers
    // MODE_ALLOWED for an op nobody set, which made every app a storage manager. AppOpsManager.<clinit> calls
    // ActivityThread.currentApplication().getPackageManager(), so defer until Application.mBase is attached.
    if (app instanceof android.app.Application a && a.getBaseContext() != null) configureAppOps(a);
    ShadowEnvironment.setExternalStorageState(Environment.MEDIA_MOUNTED);
    ShadowEnvironment.setIsExternalStorageEmulated(true);
    // Emulated and removable cover only the folder named, so the app's own external folder is named too.
    String pkg = System.getProperty("apksim.package");
    for (Path p : pkg == null ? java.util.List.of(shown) : java.util.List.of(shown, shown.resolve("Android/data/" + pkg),
        shown.resolve("Android/data/" + pkg + "/files"), shown.resolve("Android/data/" + pkg + "/cache"))) {
      ShadowEnvironment.setExternalStorageEmulated(p.toFile(), true);
      ShadowEnvironment.setExternalStorageRemovable(p.toFile(), false);
    }
  }

  private static java.lang.ref.WeakReference<android.app.Application> appOpsFor;

  static void configureAppOps(android.app.Application app) {
    if (app == null || app.getBaseContext() == null) return;
    if (appOpsFor != null && appOpsFor.get() == app) return;
    appOpsFor = new java.lang.ref.WeakReference<>(app);
    org.robolectric.Shadows.shadowOf(app.getSystemService(android.app.AppOpsManager.class)).setMode(
        android.app.AppOpsManager.OPSTR_MANAGE_EXTERNAL_STORAGE, app.getApplicationInfo().uid, app.getPackageName(),
        android.app.AppOpsManager.MODE_DEFAULT);
  }

  private static Path processInstallDir;
  private static long[] processInstallTimes;

  /**
   * The slot's {@code firstInstallTime} and {@code lastUpdateTime}, computed once per process and kept atomically in
   * {@code <slot>.device/install-time} together with the APK's content key so restarts of the same build see one pair
   * of times across Mac and Linux (even when {@code stampInstallTimeAndStorage} runs twice during startup after
   * {@code adb install}), changing the APK's content advances {@code lastUpdateTime} without moving
   * {@code firstInstallTime}, and {@code --fresh} starts anew.
   */
  static synchronized long[] installTimes(long now, String apkIdentity, boolean forceUpdate) {
    Path d = dir;
    if (d == null) return new long[] {now, now};
    if (processInstallTimes != null && d.equals(processInstallDir)) return processInstallTimes;
    Path f = d.resolve(INSTALL_TIME);
    long first = 0, update = 0;
    String savedApk = null;
    if (Files.isRegularFile(f)) {
      Properties p = new Properties();
      try (Reader r = Files.newBufferedReader(f, StandardCharsets.UTF_8)) {
        p.load(r);
        first = Long.parseLong(p.getProperty("first", "0").trim());
        update = Long.parseLong(p.getProperty("update", "0").trim());
        savedApk = p.getProperty("apk");
      } catch (Exception ignored) {
      }
    }
    boolean changed = false;
    if (first <= 0) {
      first = now;
      update = now;
      changed = true;
    } else if (update <= 0 || forceUpdate || (apkIdentity != null && !apkIdentity.equals(savedApk))) {
      update = Math.max(now, first);
      changed = true;
    }
    if (changed) {
      try {
        Path tmp = d.resolve(INSTALL_TIME + Storage.tmpTag());
        String body = "first=" + first + "\nupdate=" + update
            + (apkIdentity == null ? "" : "\napk=" + apkIdentity) + "\n";
        Files.writeString(tmp, body, StandardCharsets.UTF_8);
        Files.move(tmp, f, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
      } catch (Exception e) {
        System.err.println("[apksim] install-time: " + e);
      }
    }
    processInstallDir = d;
    return processInstallTimes = new long[] {first, update};
  }

  /**
   * Writes the launch's {@code --sdcard-file} seeds into the slot's /sdcard, over what the slot had (the option always
   * wins), before Application.onCreate (after the Application is constructed and attached, as the slot's settings). Never through a link the app left in the slot: a seed whose path
   * runs through one is refused.
   */
  static void seedFiles(Path sd) throws IOException {
    // The root included: the app may have made its /sdcard a link.
    if (System.getProperty("apksim.sdcard.0") != null && Files.isSymbolicLink(sd)) {
      throw new IllegalArgumentException("--sdcard-file: the slot's sdcard is a link");
    }
    long total = 0;
    for (int i = 0; ; i++) {
      String s = System.getProperty("apksim.sdcard." + i);
      if (s == null) return;
      SdcardSeeds.File f = SdcardSeeds.parse(s);
      total += f.bytes().length;
      if (total > SdcardSeeds.TOTAL_MAX) {
        throw new IllegalArgumentException("--sdcard-file: over " + SdcardSeeds.TOTAL_MAX / 1024 + " KB in all");
      }
      write("--sdcard-file", "/sdcard", sd, f);
    }
  }

  /**
   * Writes the launch's {@code --data-file} seeds into the app's data folder, the slot itself, before
   * Application.onCreate, over what the app had there. The 72 KB in all is shared with {@code --sdcard-file}.
   */
  static void seedDataFiles(Path slot) throws IOException {
    java.util.List<SdcardSeeds.File> seeds = new java.util.ArrayList<>();
    long total = 0;
    for (int i = 0; ; i++) {
      String s = System.getProperty("apksim.sdcard." + i);
      if (s == null) break;
      total += SdcardSeeds.parse(s).bytes().length;
    }
    for (int i = 0; ; i++) {
      String s = System.getProperty("apksim.dataFile." + i);
      if (s == null) break;
      SdcardSeeds.File f = DataSeeds.parse(s);
      total += f.bytes().length;
      seeds.add(f);
    }
    if (seeds.isEmpty()) return;
    if (total > SdcardSeeds.TOTAL_MAX) {
      throw new IllegalArgumentException("--data-file: over " + SdcardSeeds.TOTAL_MAX / 1024 + " KB in all");
    }
    // What would undo a seed goes first, unless the launch writes that file too.
    Set<String> written = new HashSet<>();
    for (SdcardSeeds.File f : seeds) written.add(f.path());
    for (SdcardSeeds.File f : seeds) {
      for (String stale : DataSeeds.stale(f.path())) {
        if (written.contains(stale)) continue;
        // Only through real folders (deleting a link itself is fine: it never touches what it points at).
        Path parent = slot;
        String[] parts = stale.split("/");
        for (int k = 0; k < parts.length - 1 && parent != null; k++) {
          parent = parent.resolve(parts[k]);
          if (!Files.isDirectory(parent, java.nio.file.LinkOption.NOFOLLOW_LINKS)) parent = null;
        }
        if (parent == null) continue;
        Path target = parent.resolve(parts[parts.length - 1]);
        if (!Files.isDirectory(target, java.nio.file.LinkOption.NOFOLLOW_LINKS)) Files.deleteIfExists(target);
      }
    }
    for (SdcardSeeds.File f : seeds) write("--data-file", "the data folder", slot, f);
  }

  /** One seed under `root`: component by component, no link at any level before anything is created or written. */
  private static void write(String option, String where, Path root, SdcardSeeds.File f) throws IOException {
    Path target = root;
    String[] parts = f.path().split("/");
    for (int k = 0; k < parts.length; k++) {
      target = target.resolve(parts[k]);
      boolean last = k == parts.length - 1;
      if (Files.isSymbolicLink(target) || (last ? Files.isDirectory(target) : Files.exists(target) && !Files.isDirectory(target))) {
        throw new IllegalArgumentException(option + " " + f.path() + ": leads out of " + where + " or is a folder");
      }
      if (!last && !Files.exists(target)) Files.createDirectory(target);
    }
    Path tmp = target.resolveSibling(".seed" + Storage.tmpTag());
    Files.write(tmp, f.bytes());
    if (option.equals("--sdcard-file")) MediaStoreProvider.markPushed(tmp);
    Files.move(tmp, target, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
  }

  /**
   * {@code --setting NS:KEY=VALUE} (repeatable, -Dapksim.setting.N): set before the app starts, as {@code adb shell
   * settings put} before its first launch would. In a running instance they are kept with the slot's other settings;
   * in a test run each test's setup applies them again (InstallState). {@code liveOnly}: those of DeviceSettings.LIVE keys.
   */
  static void applySeeds(android.content.Context app, boolean liveOnly) {
    for (int i = 0; ; i++) {
      String s = System.getProperty("apksim.setting." + i);
      if (s == null) return;
      int colon = s.indexOf(':');
      int eq = s.indexOf('=', colon + 1);
      String ns = colon > 0 ? s.substring(0, colon) : "";
      if (!ns.matches("global|secure|system") || eq <= colon + 1) {
        System.err.println("[apksim] --setting " + s + ": expected global|secure|system:KEY=VALUE");
        continue;
      }
      String key = ns + "/" + s.substring(colon + 1, eq);
      String value = s.substring(eq + 1);
      if (liveOnly && !DeviceSettings.LIVE.contains(key)) continue;
      if (key.equals("global/bluetooth_on")) {
        // The adapter owns it (Bluetooth: --bluetooth, the bluetooth command, svc, settings put), and Bluetooth's
        // setup writes it from the launch state before onCreate, so a seed alone would disagree with the adapter.
        throw new IllegalArgumentException("--setting " + s + ": Bluetooth is set with --bluetooth on|off");
      }
      if (NOT_KEPT.contains(key)) deviceControl(app, s, key, value);
      else apply(key, value);
    }
  }

  /**
   * A seed for a key a device control owns goes through that control's code, as `settings put` of it does (AdbShell):
   * setting the value alone would leave ValueAnimator's scale or the configuration's font scale as they were. Not kept
   * in the file; given again at the next launch, it applies again.
   */
  private static void deviceControl(android.content.Context app, String seed, String key, String value) {
    float f = number(seed, key, value);
    if (key.equals("global/animator_duration_scale")) {
      // = `animscale F`; the last seed wins, and --anim-scale (applied after it in a launch, before it in a test's
      // setup) wins over any seed, as --font-scale does.
      if (System.getProperty("apksim.animScale", "").isEmpty()) DeviceControls.setAnimatorScale(app, f);
    } else {
      applyFontScale();  // = `fontscale F`, for the value the launch ends up with
    }
  }

  private static float number(String seed, String key, String value) {
    try {
      return Float.parseFloat(value);
    } catch (NumberFormatException e) {
      throw new IllegalArgumentException("--setting " + seed + ": not a number (or use "
          + (key.endsWith("font_scale") ? "--font-scale" : "the animscale command") + ")");
    }
  }

  private static final String FONT_SEED = "system:font_scale=";

  /**
   * The font scale this launch asks for: {@code --font-scale} if given (it wins over a seed), else the last
   * {@code --setting system:font_scale=F}; null for neither. Read from the properties each time, so a test run's
   * setup after a reset gets the same answer as onCreate did.
   */
  static Float launchFontScale() {
    String explicit = System.getProperty("apksim.fontScale");
    if (explicit != null) return Float.parseFloat(explicit);
    Float seeded = null;
    for (int i = 0; ; i++) {
      String s = System.getProperty("apksim.setting." + i);
      if (s == null) return seeded;
      if (s.startsWith(FONT_SEED)) seeded = number(s, "system/font_scale", s.substring(FONT_SEED.length()));
    }
  }

  /**
   * Sets the launch's font scale (launchFontScale) as `fontscale` does, if it has one. Again after anything that resets
   * it: Host.run's and a test's setQualifiers (a full qualifier string resets the font scale).
   */
  static void applyFontScale() {
    Float f = launchFontScale();
    if (f == null) return;
    android.app.Application app = RuntimeEnvironment.getApplication();
    if (app != null && app.getBaseContext() != null) RuntimeEnvironment.setFontScale(f);
    putFontScaleSetting(f);
  }

  /**
   * Settings.System.FONT_SCALE as a device's font-size setting writes it beside the configuration (the seed, --font-scale
   * and `fontscale`), straight into the shadow's table: no ContentResolver may exist yet. Not kept in the slot's file.
   */
  static void putFontScaleSetting(float f) {
    system().put(0, android.provider.Settings.System.FONT_SCALE, Optional.of((Object) f));
  }

  /**
   * A test's setup, after SimRunner's setQualifiers: a seeded font scale again, for the test and its activities (only
   * with a seed: --font-scale alone has never applied in test runs).
   */
  static void afterTestQualifiers() {
    for (int i = 0; ; i++) {
      String s = System.getProperty("apksim.setting." + i);
      if (s == null) return;
      if (s.startsWith(FONT_SEED)) {
        applyFontScale();
        return;
      }
    }
  }

  /**
   * Persistence ends before Robolectric's reset after Host.run (returned or thrown), which puts the default settings
   * back: the live values are written once more, and no later flush (the launch's client hanging up) writes again.
   * Under the same lock as flush, so the hangup thread cannot write in between.
   */
  static synchronized void close() {
    flush();
    dir = null;
    lastSettings = null;
  }

  /** From Host's loop: writes the settings when they changed since the last check (at most every 250 ms). */
  static void tick() {
    if (dir == null) return;
    long now = System.nanoTime();
    if (now - nextCheck < 0) return;
    nextCheck = now + CHECK_NANOS;
    flushSettings();
  }

  /** Writes CookieManager's cookies, once the app has any use for them (ShadowSimCookieManager). */
  static volatile Runnable cookies;

  /** Every way a running instance ends, and a checkpoint. Cookies only here, not every 250 ms: they are asked of WebKit. */
  static synchronized void flush() {
    if (AppProcesses.other()) return;  // the app's default process keeps the slot, and this one's copy of it is older
    Runnable write = cookies;
    if (write != null) write.run();
    flushSettings();
  }

  /**
   * An app-level locale list the app set through LocaleManager (ShadowSimLocaleManager), as BCP 47 tags; null or empty
   * removes it. Kept beside the settings: the next launch of the slot starts with it (restoreAppLocales). Last writer
   * wins. Nothing once close() has run, as for the settings.
   */
  static synchronized void setAppLocales(String pkg, String tags) {
    if (dir == null) return;
    Map<String, String> m = new TreeMap<>(appLocales(dir));
    if (tags == null || tags.isEmpty()) m.remove(pkg);
    else m.put(pkg, tags);
    Path file = dir.resolve(APP_LOCALES);
    try {
      if (m.isEmpty()) Files.deleteIfExists(file);
      else write(file, m, "Each app's LocaleManager locales, as BCP 47 tags, by package");
    } catch (IOException e) {
      System.err.println("[apksim] could not save app locales: " + e);
    }
  }

  /** The app locales of a slot's device folder by package; none when the file is missing or damaged. */
  private static Map<String, String> appLocales(Path d) {
    try {
      return read(d.resolve(APP_LOCALES));
    } catch (IOException | IllegalArgumentException e) {
      return new TreeMap<>();  // damaged: the next setAppLocales rewrites it
    }
  }

  /**
   * Writes the settings if they changed. On the way out too (Host.exit, the launch's client hanging up); nothing once
   * close() has run (before Robolectric's reset after Host.run, which puts the defaults back).
   */
  private static synchronized void flushSettings() {
    if (AppProcesses.other()) return;
    if (LazyBinderServices.healthInitialized()) dev.apksim.health.Health.flush();  // Health Connect's records, kept beside these (health.store)
    if (dir == null) return;
    SettingsSnapshot snapshot;
    Map<String, String> now;
    try {
      if (lastSettings != null && lastSettings.matches()) return;
      snapshot = new SettingsSnapshot();
      now = changed(snapshot.asStrings());
    } catch (RuntimeException e) {
      return;  // a write on another thread meanwhile: the next check reads it again
    }
    try {
      if (!now.equals(saved)) {
        write(dir.resolve(SETTINGS), now, "Settings.Global/Secure/System that differ from apksim's defaults (\"!\" + key: deleted)");
        saved = now;
      }
      lastSettings = snapshot;  // after a failed write the next tick must retry
    } catch (IOException e) {
      System.err.println("[apksim] could not save settings: " + e);
    }
  }

  // ---------------------------------------------------------------- the shadows' maps

  @SuppressWarnings("unchecked")
  static Map<String, Optional<Object>> global() {
    return (Map<String, Optional<Object>>) ReflectionHelpers.getStaticField(ShadowSettings.ShadowGlobal.class, "settings");
  }

  @SuppressWarnings("unchecked")
  static Map<String, Optional<String>> secure() {
    return (Map<String, Optional<String>>) ReflectionHelpers.getStaticField(ShadowSettings.ShadowSecure.class, "dataMap");
  }

  @SuppressWarnings("unchecked")
  static Table<Integer, String, Optional<Object>> system() {
    return (Table<Integer, String, Optional<Object>>) ReflectionHelpers.getStaticField(ShadowSettings.ShadowSystem.class, "settingsByUser");
  }

  /**
   * Compare the shadows directly on an idle tick. Rebuilding all the prefixed keys, sorted maps and
   * default diff four times a second steadily dirtied idle heap pages. Values are immutable strings
   * and boxed numbers. Serialize the same copies we compare against, so a racing write is seen next time.
   */
  private static final class SettingsSnapshot {
    // All three shadow fields are static final. Resolve them once instead of reflecting each tick.
    private static final Map<String, Optional<Object>> GLOBAL = global();
    private static final Map<String, Optional<String>> SECURE = secure();
    private static final Table<Integer, String, Optional<Object>> SYSTEM = system();
    private final Map<String, Optional<Object>> globals = new HashMap<>(GLOBAL);
    private final Map<String, Optional<String>> secureValues = new HashMap<>(SECURE);
    private final Map<Integer, Map<String, Optional<Object>>> users = new HashMap<>();

    SettingsSnapshot() {
      synchronized (SYSTEM) {  // Tables.synchronizedTable: iteration holds its lock
        SYSTEM.rowMap().forEach((user, row) -> users.put(user, new HashMap<>(row)));
      }
    }

    boolean matches() {
      if (!globals.equals(GLOBAL) || !secureValues.equals(SECURE)) return false;
      synchronized (SYSTEM) {
        return users.equals(SYSTEM.rowMap());
      }
    }

    /** The file's keys and values, with null for a deleted setting. */
    Map<String, String> asStrings() {
      Map<String, String> m = new TreeMap<>();
      globals.forEach((k, v) -> m.put("global/" + k, v.map(String::valueOf).orElse(null)));
      secureValues.forEach((k, v) -> m.put("secure/" + k, v.orElse(null)));
      users.forEach((user, row) -> {
        String prefix = user == 0 ? "system/" : "system@" + user + "/";
        row.forEach((k, v) -> m.put(prefix + k, v.map(String::valueOf).orElse(null)));
      });
      return m;
    }
  }

  /** The settings that differ from the defaults, as the file keeps them. */
  private static Map<String, String> changed(Map<String, String> now) {
    Map<String, String> out = new TreeMap<>();
    Set<String> keys = new HashSet<>(now.keySet());
    keys.addAll(defaults.keySet());
    for (String k : keys) {
      if (NOT_KEPT.contains(k) || DeviceSettings.LIVE.contains(k)) continue;
      String v = now.get(k);
      if (Objects.equals(v, defaults.get(k))) continue;
      if (v != null) out.put(k, v);
      else out.put(DELETED + k, "");
    }
    return out;
  }

  private static void apply(String key, String value) {
    boolean deleted = key.startsWith(DELETED);
    String k = deleted ? key.substring(DELETED.length()) : key;
    if (NOT_KEPT.contains(k)) return;
    int slash = k.indexOf('/');
    if (slash <= 0) return;
    String ns = k.substring(0, slash);
    String name = k.substring(slash + 1);
    Optional<String> v = deleted ? Optional.empty() : Optional.of(value);
    if (ns.equals("global")) {
      global().put(name, v.map(s -> (Object) s));
    } else if (ns.equals("secure")) {
      secure().put(name, v);
    } else if (ns.equals("system") || ns.startsWith("system@")) {
      int user;
      try {
        user = ns.equals("system") ? 0 : Integer.parseInt(ns.substring("system@".length()));
      } catch (NumberFormatException e) {
        return;
      }
      system().put(user, name, v.map(s -> (Object) s));
    }
  }

  // ---------------------------------------------------------------- the file

  private static Map<String, String> read(Path file) throws IOException {
    Map<String, String> m = new TreeMap<>();
    if (!Files.exists(file)) return m;
    Properties p = new Properties();
    try (Reader r = Files.newBufferedReader(file, StandardCharsets.UTF_8)) {
      p.load(r);
    }
    for (String k : p.stringPropertyNames()) m.put(k, p.getProperty(k));
    return m;
  }

  private static void write(Path file, Map<String, String> m, String comment) throws IOException {
    Properties p = new Properties();
    p.putAll(m);
    Path tmp = file.resolveSibling(file.getFileName() + Storage.tmpTag());
    try (Writer w = Files.newBufferedWriter(tmp, StandardCharsets.UTF_8)) {
      p.store(w, comment);
    }
    Files.move(tmp, file, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
  }
}
