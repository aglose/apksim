package dev.apksim;

import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.zip.ZipFile;

/** What the runtime needs from AndroidManifest.xml. Published as system properties for the sandbox. */
final class AppInfo {
  private static final String NS = "android:";
  private static volatile List<String> startup = List.of();
  private static volatile String startActivity;
  private static volatile ParsedManifest parsed;

  private record ReceiverSpec(String name, String exportedAttr, String process, List<String> actions) {
    boolean isExported() {
      return exportedAttr != null && !exportedAttr.isEmpty() ? Boolean.parseBoolean(exportedAttr) : !actions.isEmpty();
    }
  }

  private record ParsedManifest(Path apk, Path manifestFile, String pkg, String applicationName, String process,
      String appComponentFactory, int minSdk, int targetSdk, List<ReceiverSpec> receivers, boolean hasQueriesOrAll, boolean specialAccess, boolean guide,
      ManifestProperties.BackInvoked backInvoked) {}

  /** The manifest {@link #load} parsed when {@code sourceDir} is its APK, else null. */
  private static ParsedManifest parsedFor(String sourceDir) {
    ParsedManifest pm = parsed;
    if (pm == null || sourceDir == null) return null;
    if (!pm.apk.toString().equals(sourceDir) && !pm.apk.equals(Path.of(sourceDir).toAbsolutePath().normalize())) {
      return null;
    }
    return pm;
  }

  /**
   * Whether the launch APK's manifest declared {@code <queries>} or {@code QUERY_ALL_PACKAGES}, or null when
   * {@code sourceDir} is not the APK {@link #load} parsed. Lets {@link InstallState#standInBrowser} skip a second
   * XML parse of the manifest when neither is present.
   */
  static Boolean manifestHasQueriesOrAll(String sourceDir) {
    ParsedManifest pm = parsedFor(sourceDir);
    return pm == null ? null : pm.hasQueriesOrAll;
  }

  /**
   * The launch APK's {@code enableOnBackInvokedCallback} attributes, read by {@link #load} in its own pass, or null when
   * {@code sourceDir} is not that APK: the package parser then reads the APK's manifest itself
   * ({@link ManifestProperties#backInvoked}).
   */
  static ManifestProperties.BackInvoked backInvoked(String sourceDir) {
    ParsedManifest pm = parsedFor(sourceDir);
    return pm == null ? null : pm.backInvoked;
  }

  private AppInfo() {}

  /** Startup entry-point classes (internal names) read from AndroidManifest.xml, for speculative translation. */
  static List<String> startupClasses() {
    return startup;
  }

  /** The class of the activity the launch starts (an internal name; an alias's target), or null when it starts none. */
  static String startActivityClass() {
    return startActivity;
  }

  /**
   * Returns a pre-populated {@link org.robolectric.manifest.AndroidManifest} built from {@link #load}'s single-pass
   * binary AXML parse, skipping Robolectric's JDK DOM re-parse of the text XML file.
   */
  static org.robolectric.manifest.AndroidManifest fastManifest(org.robolectric.manifest.AndroidManifest fallback) {
    if ("false".equals(System.getProperty("apksim.fastManifest"))) return fallback;
    ParsedManifest pm = parsed;
    if (pm == null || fallback == null || fallback.getApkFile() == null || !pm.apk.equals(fallback.getApkFile())) {
      return fallback;
    }
    return new FastAndroidManifest(pm);
  }

  private static final class FastAndroidManifest extends org.robolectric.manifest.AndroidManifest {
    private final ParsedManifest pm;
    private List<org.robolectric.manifest.BroadcastReceiverData> receivers;

    FastAndroidManifest(ParsedManifest pm) {
      super(pm.manifestFile, null, null, List.of(), pm.pkg, pm.apk);
      this.pm = pm;
    }

    @Override
    public String getPackageName() {
      return pm.pkg;
    }

    @Override
    public String getApplicationName() {
      return pm.applicationName;
    }

    /** The application's android:process as written (":name" too), or the package. */
    @Override
    public String getProcessName() {
      return pm.process != null ? pm.process : pm.pkg;
    }

    private String fullProcess() {
      String p = getProcessName();
      return p.startsWith(":") ? pm.pkg + p : p;
    }

    @Override
    public String getAppComponentFactory() {
      return pm.appComponentFactory;
    }

    @Override
    public int getMinSdkVersion() {
      return pm.minSdk > 0 ? pm.minSdk : 1;
    }

    @Override
    public int getTargetSdkVersion() {
      return pm.targetSdk > 0 ? pm.targetSdk : getMinSdkVersion();
    }

    @Override
    public Path getApkFile() {
      return pm.apk;
    }

    @Override
    public List<org.robolectric.manifest.BroadcastReceiverData> getBroadcastReceivers() {
      if (receivers == null) {
        List<org.robolectric.manifest.BroadcastReceiverData> list = new ArrayList<>(pm.receivers.size());
        for (ReceiverSpec r : pm.receivers) {
          if (AppProcesses.on && !AppProcesses.receivesHere(r.process, pm.pkg, fullProcess())) continue;
          Map<String, String> attrs = new LinkedHashMap<>();
          attrs.put("android:name", r.name);
          attrs.put("android:exported", Boolean.toString(r.isExported()));
          org.robolectric.manifest.BroadcastReceiverData data =
              new org.robolectric.manifest.BroadcastReceiverData(attrs, new org.robolectric.manifest.MetaData(List.of()), List.of());
          for (String action : r.actions) data.addAction(action);
          list.add(data);
        }
        receivers = list;
      }
      return receivers;
    }
  }

  /** Skip Settings registration and service discovery for apps with neither kind of special access. */
  static boolean mayRequestSpecialAccess(String sourceDir) {
    ParsedManifest pm = parsedFor(sourceDir);
    return pm == null || pm.specialAccess;
  }

  static boolean hasSettingsGuide(String sourceDir) {
    ParsedManifest pm = parsedFor(sourceDir);
    return pm != null && pm.specialAccess && pm.guide;
  }

  private static final class ActivityEntry {
    final String name;
    final String enabled;
    final String targetActivity;
    final List<FilterEntry> filters = new ArrayList<>();

    ActivityEntry(String name, String enabled, String targetActivity) {
      this.name = name;
      this.enabled = enabled;
      this.targetActivity = targetActivity;
    }
  }

  private static final class FilterEntry {
    final String priority;
    boolean main;
    boolean launcher;
    boolean leanback;
    boolean home;
    boolean dflt;

    FilterEntry(String priority) {
      this.priority = priority;
    }

    /** Whether it has {@code android.intent.category.} and this name, one of the three an activity is started by. */
    boolean has(String category) {
      return switch (category) {
        case "LAUNCHER" -> launcher;
        case "LEANBACK_LAUNCHER" -> leanback;
        default -> home;
      };
    }
  }

  static void load(Path apk, Path cache) throws Exception {
    Files.createDirectories(cache);
    Path manifest = cache.resolve("AndroidManifest.xml");
    boolean needWrite = !Files.isRegularFile(manifest) || Files.size(manifest) == 0;
    Resources arsc = new Resources(apk);  // resources.arsc, read only if a launch filter's attribute names a resource
    byte[] raw;
    try (ZipFile zip = new ZipFile(apk.toFile()); InputStream in = zip.getInputStream(zip.getEntry("AndroidManifest.xml"))) {
      raw = in.readAllBytes();
    }

    String[] pkgRef = {""};
    String[] appNameRef = {null};
    String[] appFactoryRef = {null};
    String[] processRef = {null};
    int[] targetSdk = {0};
    int[] minSdk = {0};
    boolean[] seenUsesSdk = {false};
    boolean[] hasQueriesOrAll = {false};
    boolean[] specialAccess = {false}, pip = {false};
    Boolean[] appBackInvoked = {null};
    boolean[] backInvokedRef = {false};  // a flag that is a resource: the package parser resolves it (see below)
    Map<String, Boolean> activityBackInvoked = new LinkedHashMap<>();
    Map<String, String> aliasBackInvoked = new LinkedHashMap<>();  // alias to its target, for the flag
    Map<String, ActivityEntry> activities = new LinkedHashMap<>();
    List<ActivityEntry> activityOrder = new ArrayList<>();
    List<ReceiverSpec> receivers = new ArrayList<>();
    Set<String> seeds = new LinkedHashSet<>();
    KnownGaps.Declared ignored = new KnownGaps.Declared();

    String xml = Axml.parse(raw, Integer.MAX_VALUE, needWrite, new Axml.Visitor() {
      ActivityEntry curAct;
      FilterEntry curFilter;
      ReceiverSpec curRec;
      boolean inRecFilter;
      boolean inProvider;

      @Override
      public void startTag(String tag, Map<String, String> attrs) {
        ignored.tag(tag, attrs);
        switch (tag) {
          case "manifest" -> {
            if (pkgRef[0].isEmpty()) pkgRef[0] = attrs.getOrDefault("package", "");
          }
          case "uses-sdk" -> {
            if (!seenUsesSdk[0]) {
              seenUsesSdk[0] = true;
              targetSdk[0] = parseSdk(attrs.getOrDefault(NS + "targetSdkVersion", ""));
              minSdk[0] = parseSdk(attrs.getOrDefault(NS + "minSdkVersion", ""));
            }
          }
          case "queries" -> hasQueriesOrAll[0] = true;
          case "uses-permission", "uses-permission-sdk-23", "uses-permission-sdk-m" -> {
            if ("android.permission.SYSTEM_ALERT_WINDOW".equals(attrs.get(NS + "name"))) specialAccess[0] = true;
            if ("android.permission.QUERY_ALL_PACKAGES".equals(attrs.get(NS + "name"))) {
              hasQueriesOrAll[0] = true;
            }
          }
          case "application" -> {
            String f = attrs.get(NS + "appComponentFactory");
            String n = attrs.get(NS + "name");
            String p = attrs.get(NS + "process");
            if (p != null && !p.isEmpty()) processRef[0] = p;
            if (f != null && !f.isEmpty()) appFactoryRef[0] = fullName(pkgRef[0], f);
            if (n != null && !n.isEmpty()) appNameRef[0] = fullName(pkgRef[0], n);
            appBackInvoked[0] = boolAttr(attrs.get(NS + "enableOnBackInvokedCallback"));
            backInvokedRef[0] |= isRef(attrs.get(NS + "enableOnBackInvokedCallback"));
            addSeed(seeds, pkgRef[0], f);
            addSeed(seeds, pkgRef[0], n);
          }
          case "provider" -> {
            inProvider = !"false".equals(attrs.get(NS + "enabled"));
            if (inProvider) addSeed(seeds, pkgRef[0], attrs.get(NS + "name"));
          }
          case "meta-data" -> {
            if (inProvider && "androidx.startup".equals(attrs.get(NS + "value"))) {
              addSeed(seeds, pkgRef[0], attrs.get(NS + "name"));
            }
          }
          case "receiver" -> {
            if (!"false".equals(attrs.get(NS + "enabled"))) {
              String n = attrs.getOrDefault(NS + "name", "");
              if (!n.isEmpty()) {
                curRec = new ReceiverSpec(fullName(pkgRef[0], n), attrs.get(NS + "exported"),
                    attrs.get(NS + "process"), new ArrayList<>());
                receivers.add(curRec);
              }
            }
          }
          case "activity", "activity-alias" -> {
            if ("true".equals(attrs.get(NS + "supportsPictureInPicture"))) pip[0] = true;
            String n = attrs.getOrDefault(NS + "name", "");
            String full = fullName(pkgRef[0], n);
            ActivityEntry entry = new ActivityEntry(full, attrs.getOrDefault(NS + "enabled", ""), attrs.getOrDefault(NS + "targetActivity", ""));
            // The framework reads the attribute for activities only: an alias takes its target's flag (below).
            Boolean backInvoked = tag.equals("activity") ? boolAttr(attrs.get(NS + "enableOnBackInvokedCallback")) : null;
            if (tag.equals("activity")) backInvokedRef[0] |= isRef(attrs.get(NS + "enableOnBackInvokedCallback"));
            if (backInvoked != null) activityBackInvoked.put(full, backInvoked);
            if (tag.equals("activity-alias") && !entry.targetActivity.isEmpty()) {
              aliasBackInvoked.put(full, fullName(pkgRef[0], entry.targetActivity));
            }
            activities.putIfAbsent(full, entry);
            activityOrder.add(entry);
            curAct = entry;
          }
          case "intent-filter" -> {
            if (curAct != null) {
              curFilter = new FilterEntry(attrs.getOrDefault(NS + "priority", ""));
              curAct.filters.add(curFilter);
            } else if (curRec != null) {
              inRecFilter = true;
            }
          }
          case "action" -> {
            String an = attrs.get(NS + "name");
            if ("android.accessibilityservice.AccessibilityService".equals(an)) specialAccess[0] = true;
            if (curFilter != null && "android.intent.action.MAIN".equals(an)) {
              curFilter.main = true;
            } else if (inRecFilter && curRec != null && an != null && !an.isEmpty()) {
              curRec.actions.add(an);
            }
          }
          case "category" -> {
            if (curFilter != null) {
              String c = attrs.get(NS + "name");
              if ("android.intent.category.LAUNCHER".equals(c)) curFilter.launcher = true;
              else if ("android.intent.category.LEANBACK_LAUNCHER".equals(c)) curFilter.leanback = true;
              else if ("android.intent.category.HOME".equals(c)) curFilter.home = true;
              else if ("android.intent.category.DEFAULT".equals(c)) curFilter.dflt = true;
            }
          }
          default -> {}
        }
      }

      @Override
      public void endTag(String tag) {
        switch (tag) {
          case "activity", "activity-alias" -> { curAct = null; curFilter = null; }
          case "receiver" -> { curRec = null; inRecFilter = false; }
          case "intent-filter" -> { curFilter = null; inRecFilter = false; }
          case "provider" -> inProvider = false;
          default -> {}
        }
      }
    });

    for (Map.Entry<String, String> alias : aliasBackInvoked.entrySet()) {
      Boolean target = activityBackInvoked.get(alias.getValue());
      if (target != null) activityBackInvoked.put(alias.getKey(), target);
    }
    // A resource-valued flag is left to the package parser (ManifestProperties.backInvoked): the resource's value depends on
    // the configuration the device resolves it with, which this file's resources.arsc reader (Arsc) does not choose.
    ManifestProperties.BackInvoked backInvoked = backInvokedRef[0] ? null
        : new ManifestProperties.BackInvoked(appBackInvoked[0], Map.copyOf(activityBackInvoked));
    parsed = new ParsedManifest(apk, manifest, pkgRef[0], appNameRef[0], processRef[0], appFactoryRef[0], minSdk[0],
        targetSdk[0], List.copyOf(receivers), hasQueriesOrAll[0], specialAccess[0], pip[0], backInvoked);

    if (needWrite && xml != null) {
      // Written beside it and renamed: processes started together (instrument.py --isolate) read it while others write.
      Path tmp = cache.resolve("AndroidManifest.xml" + Storage.tmpTag());
      Files.writeString(tmp, xml);
      Files.move(tmp, manifest, java.nio.file.StandardCopyOption.REPLACE_EXISTING, java.nio.file.StandardCopyOption.ATOMIC_MOVE);
    }

    String pkg = pkgRef[0];
    // The MAIN/LAUNCHER activity or alias a device's launcher starts, the MAIN/HOME one its home app: the way
    // PackageManager orders matches, highest intent-filter priority first, then CATEGORY_DEFAULT, then manifest order.
    ActivityEntry launcher = null;
    long launcherRank = Long.MIN_VALUE;
    ActivityEntry home = null;
    long homeRank = Long.MIN_VALUE;
    // A television's launcher starts the LEANBACK_LAUNCHER one, and lists an app without one by its LAUNCHER one. An app
    // for televisions alone may have no other, and then it is what starts on any device.
    ActivityEntry leanback = null;
    long leanbackRank = Long.MIN_VALUE;
    for (ActivityEntry a : activityOrder) {
      long l = mainRank(a, "LAUNCHER", arsc);
      if (l > launcherRank) { launcher = a; launcherRank = l; }
      long h = mainRank(a, "HOME", arsc);
      if (h > homeRank) { home = a; homeRank = h; }
      long t = mainRank(a, "LEANBACK_LAUNCHER", arsc);
      if (t > leanbackRank) { leanback = a; leanbackRank = t; }
    }
    boolean byLeanback = leanback != null && (launcher == null && home == null || Device.peek().tv());
    if (byLeanback) launcher = leanback;
    // A test run needs none: a library's test APK (KMP androidDeviceTest, a library's androidTest) is its own app.
    boolean testRun = System.getProperty("apksim.instrument") != null;
    // An app that restarted its process comes back at its launcher activity, as its restart helper starts it (issue 658).
    String asked = Restarts.restarted() ? "" : System.getProperty("apksim.activity", "");
    // --no-activity: the process alone, as a device starts one for a bind, a provider or a broadcast (Host.run keeps it).
    boolean none = noActivity();
    if (none && !asked.isEmpty()) throw new LaunchError("--no-activity starts no activity: leave --activity out");
    ActivityEntry start = launcher;
    if (!asked.isEmpty()) {
      if (testRun) throw new LaunchError("--activity is for running the app: a test run starts what its tests start");
      start = find(pkg, asked, activities);
    } else if (start == null) {
      start = home;  // a home app with no launcher entry
    }
    // Started as a device would: MAIN with its filter's category (launcher, a television's, home), else by component only
    // (am start -n).
    String category = start == null ? "" : byLeanback && start == launcher ? "LEANBACK_LAUNCHER"
        : hasMain(start, "LAUNCHER") ? "LAUNCHER" : hasMain(start, "HOME") ? "HOME"
        : hasMain(start, "LEANBACK_LAUNCHER") ? "LEANBACK_LAUNCHER" : "";
    // An icon tap can arrive after this process has already started for a service.
    if (none) {
      if (start != null) {
        System.setProperty("apksim.deferredActivity", start.name);
        System.setProperty("apksim.startCategory", category);
      }
      else System.clearProperty("apksim.deferredActivity");
      start = null;
    }
    if (start == null && !testRun && !none && Restarts.updateId() == null && !Restarts.stopped()) {
      throw new LaunchError("no launcher activity in " + apk + " (choose one with --activity, or start it with none: --no-activity)");
    }
    System.setProperty("apksim.cache", cache.toString());
    System.setProperty("apksim.package", pkg);
    // Last: SimRunner's manifest factory, which may run on the runner built ahead, takes it to mean all three are set.
    System.setProperty("apksim.apk", apk.toString());
    // The target SDK compat changes follow (CompatTable): the manifest's, as a device reads it; a launch sets it anew.
    int target = targetSdk[0] > 0 ? targetSdk[0] : minSdk[0];
    CompatTable.configure(pkg, target > 0 ? target : 1);
    Gaps.reset();
    KnownGaps.launched(ignored);
    dev.apksim.net.NetFailures.reset();  // a standby's own failures before the launch are not the app's
    if (launcher != null) System.setProperty("apksim.launcher", launcher.name);
    StringBuilder aliases = new StringBuilder(",");
    for (Map.Entry<String, ActivityEntry> e : activities.entrySet()) {
      if (!e.getValue().targetActivity.isEmpty()) {
        aliases.append(e.getKey()).append('=').append(target(pkg, e.getValue())).append(',');
      }
    }
    System.setProperty("apksim.aliases", aliases.toString());
    if (start != null) {
      // The component the intent names: an alias stays the alias, as on a device (the app can tell which one started
      // it); activityClass gives the class to make.
      System.setProperty("apksim.startActivity", start.name);
      System.setProperty("apksim.startCategory", category);
      addSeed(seeds, pkg, target(pkg, start));
    }
    else System.clearProperty("apksim.startActivity");  // --no-activity: Host starts none
    startActivity = start == null ? null : fullName(pkg, target(pkg, start)).replace('.', '/');
    startup = List.copyOf(seeds);
  }

  private static void addSeed(Set<String> seeds, String pkg, String name) {
    if (name == null || name.isEmpty()) return;
    seeds.add(fullName(pkg, name).replace('.', '/'));
  }

  /**
   * The class an activity component of the app makes: an activity-alias's targetActivity, else the name itself. Every
   * start of a component goes through it (Host.start), so an alias started by the app, `am start -n` or --activity
   * makes its target while its intent keeps the alias. A system property: AppInfo.load runs before the sandbox.
   */
  static String activityClass(String name) {
    String aliases = System.getProperty("apksim.aliases", ",");
    int at = aliases.indexOf("," + name + "=");
    if (at < 0) return name;
    int from = at + name.length() + 2;
    return aliases.substring(from, aliases.indexOf(',', from));
  }

  /**
   * Whether the launch starts no activity ({@code --no-activity}): an app of services, providers and receivers alone
   * has none to start, and a device starts any app's process without one for a bind. Not in a test run, which starts
   * what its tests start.
   */
  static boolean noActivity() {
    return Boolean.getBoolean("apksim.noActivity") && System.getProperty("apksim.instrument") == null;
  }

  /** A launch the options or the APK rule out: the message says it all, no stack needed. */
  static final class LaunchError extends IOException {
    LaunchError(String message) {
      super(message);
    }
  }

  /**
   * --activity NAME: PKG/.Act or PKG/full.Name (am start -n's form), .Act, a full class name, or a simple name such as
   * SecondActivity when one activity has it. Any activity or alias in the manifest, exported or not.
   */
  private static ActivityEntry find(String pkg, String asked, Map<String, ActivityEntry> activities) throws LaunchError {
    String name = asked;
    int slash = asked.indexOf('/');
    if (slash >= 0) {
      String p = asked.substring(0, slash);
      if (!p.equals(pkg)) throw new LaunchError("--activity " + asked + ": the app's package is " + pkg + ", not " + p);
      name = asked.substring(slash + 1);
    }
    if (name.startsWith(".")) name = pkg + name;  // as ComponentName.unflattenFromString
    ActivityEntry a = activities.get(name);
    if (a != null) return a;
    if (slash < 0 && name.indexOf('.') < 0) {
      List<String> same = new ArrayList<>();
      for (String n : activities.keySet()) if (n.endsWith("." + name)) same.add(n);
      if (same.size() == 1) return activities.get(same.get(0));
      if (same.size() > 1) throw new LaunchError("--activity " + asked + " could be any of " + String.join(", ", same));
    }
    StringBuilder b = new StringBuilder("--activity " + asked + ": no activity " + name + " in " + pkg + "'s manifest. It has:");
    for (String n : activities.keySet()) b.append("\n  ").append(n.startsWith(pkg + ".") ? n.substring(pkg.length()) : n);
    throw new LaunchError(b.toString());
  }

  /** The class an activity or alias starts. */
  private static String target(String pkg, ActivityEntry a) {
    return a.targetActivity.isEmpty() ? a.name : fullName(pkg, a.targetActivity);
  }

  /** A uses-sdk attribute as a number (decimal or 0x hex), 0 when absent, the platform's SDK for a codename (a preview). */
  private static int parseSdk(String v) {
    if (v.isEmpty()) return 0;
    try {
      return Integer.decode(v.trim());
    } catch (NumberFormatException e) {
      return CompatTable.PLATFORM_SDK;
    }
  }

  /** A manifest class name made whole as the package parser does: ".X" and "X" are in the app's package. */
  private static String fullName(String pkg, String name) {
    if (name.startsWith(".")) return pkg + name;
    return name.indexOf('.') < 0 ? pkg + "." + name : name;
  }

  /** Whether one of the activity's intent filters has action MAIN and this category. */
  private static boolean hasMain(ActivityEntry activity, String category) {
    for (FilterEntry f : activity.filters) {
      if (f.main && f.has(category)) return true;
    }
    return false;
  }

  /**
   * The best rank of the activity's MAIN filters with this category (priority, then CATEGORY_DEFAULT), else Long.MIN_VALUE.
   * A disabled activity or alias is never a candidate: PackageManager leaves it out, and Host would start it anyway.
   */
  private static long mainRank(ActivityEntry activity, String category, Resources arsc) {
    Long enabled = "false".equals(activity.enabled) ? Long.valueOf(0) : intAttr(activity.enabled, arsc);
    if (enabled != null && enabled == 0) return Long.MIN_VALUE;  // an unresolvable value counts as the default, enabled
    long best = Long.MIN_VALUE;
    for (FilterEntry f : activity.filters) {
      if (!f.main || !f.has(category)) continue;
      Long v = intAttr(f.priority, arsc);
      int priority = v == null ? 0 : v.intValue();  // unreadable or unresolvable (a framework resource): 0
      long rank = priority * 2L + (f.dflt ? 1 : 0);
      best = Math.max(best, rank);
    }
    return best;
  }

  /** A boolean attribute's literal value; null when it is unset or a resource reference (see isRef). */
  private static Boolean boolAttr(String s) {
    if ("true".equals(s) || "false".equals(s)) return Boolean.parseBoolean(s);
    Long v = s == null || isRef(s) ? null : intAttr(s, null);
    return v == null ? null : v != 0;
  }

  /** Whether an attribute is a resource reference (Axml prints it as `@0x7f...`), not a literal. */
  private static boolean isRef(String s) {
    return s != null && s.startsWith("@");
  }

  /** An integer attribute's value: a literal, or a resource of the APK (Axml prints its id as `@0x7f...`); else null. */
  private static Long intAttr(String s, Resources arsc) {
    if (s.isEmpty()) return null;
    try {
      if (s.startsWith("@0x")) return arsc.intValue((int) Long.decode(s.substring(1)).longValue());
      return Long.decode(s);
    } catch (RuntimeException e) {
      return null;
    }
  }

  /** The APK's resources.arsc, read on first use: most launches name no resource. A missing or bad one is absent. */
  private static final class Resources {
    private final Path apk;
    private byte[] data;
    private boolean tried;

    Resources(Path apk) {
      this.apk = apk;
    }

    Long intValue(int resId) {
      if (!tried) {
        tried = true;
        try (ZipFile zip = new ZipFile(apk.toFile())) {
          java.util.zip.ZipEntry e = zip.getEntry("resources.arsc");
          if (e != null) {
            try (InputStream r = zip.getInputStream(e)) {
              data = r.readAllBytes();
            }
          }
        } catch (java.io.IOException | RuntimeException | OutOfMemoryError e) {
          data = null;
        }
      }
      return data == null ? null : Arsc.intValue(data, resId);
    }
  }
}
