package dev.apksim.art;

import dev.apksim.ArtFilter;
import dev.apksim.ArtManifest;
import dev.apksim.ArtManifest.Info;
import dev.apksim.ArtManifest.Kind;
import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.RejectedExecutionException;

/**
 * PackageManager's less common calls, as android-17.0.0_r1 answers an ordinary app that adb installed (issue 1794). The
 * default engine has those of the issue in ShadowSimPackageManager. PackageManagerCallsTest lists what is still not answered.
 */
final class PackageCalls {
  private static final String P = "Landroid/content/pm/", S = "Ljava/lang/String;", LIST = "Ljava/util/List;", PM = Packages.PM;
  private static final String DRAWABLE = "Landroid/graphics/drawable/Drawable;", USER = "Landroid/os/UserHandle;";
  private static final String BITMAP = "Landroid/graphics/Bitmap;", RESOURCES = "Landroid/content/res/Resources;";
  private static final String LISTENER = P + "PackageManager$OnChecksumsReadyListener;";
  private static final int SYSTEM = 0x81, STOPPED = 0x200000, DEFAULT_ONLY = 0x10000, NEW_TASK = 0x10000000, IMMUTABLE = 0x04000000;
  private static final int COOKIE = 16384; // as answers.txt has it
  /** requestChecksums knows these lists by identity. */
  static final List<Object> TRUST_ALL = java.util.Collections.singletonList(null), TRUST_NONE = java.util.Collections.singletonList(null);

  private final Vm vm;
  private byte[] cookie = {};
  private final Map<String, Set<String>> groups = new HashMap<>(); // the types of each MIME group that were set
  private final Map<ArtFilter, ArtFilter> filled = new java.util.concurrent.ConcurrentHashMap<>(); // the manifest's filters with those types

  private PackageCalls(Vm vm) { this.vm = vm; }

  static PackageCalls of(Vm vm) { return vm.state(PackageCalls.class, PackageCalls::new); }

  private static Vm.Thrown illegal(String message) { return new Vm.Thrown(new IllegalArgumentException(message)); }

  private static Vm.Thrown denied(String message, String permission) {
    return new Vm.Thrown(new SecurityException(message + "Neither user " + Packages.UID + " nor current process has android.permission." + permission + "."));
  }

  private String own() { return vm.framework.context.pkg; }

  private Obj application(Object name) {
    return (Obj) vm.call(vm.allocate(PM), "getApplicationInfo", "(" + S + "I)" + P + "ApplicationInfo;", name, 0);
  }

  private Obj activity(Object component) {
    return (Obj) vm.call(vm.allocate(PM), "getActivityInfo", "(" + Component.TYPE + "I)" + P + "ActivityInfo;", component, 0);
  }

  /** An installed package that this app sees, or null. */
  private Obj installed(Object name) {
    try {
      return application(Objects.requireNonNull(name));
    } catch (Vm.Thrown unknown) {
      return null;
    }
  }

  private static int number(Obj info, String field) { return (int) Beans.value(info, field, "I"); }

  /** This app sees what it is shown, and another sees all below target 30. Null from there: its queries are not read. */
  private boolean[] canQuery(String source, Object... targets) {
    Obj from = installed(source);
    boolean[] seen = new boolean[targets.length];
    boolean known = from != null;
    for (Object target : targets) known &= installed(target) != null;
    if (!known) throw Packages.missing(vm, "Package(s) " + source + " and/or " + java.util.Arrays.toString(targets) + " not found.");
    for (int i = 0; i < seen.length; i++) {
      seen[i] = source.equals(own()) || source.equals(targets[i]) || number(from, "targetSdkVersion") < 30;
      if (!seen[i]) return null;
    }
    return seen;
  }

  private synchronized Set<String> group(String group) {
    ArtManifest manifest = vm.framework.manifest;
    if (manifest != null) for (Kind kind : Kind.values()) if (kind != Kind.APPLICATION) for (Info info : manifest.components(kind))
      for (ArtFilter filter : info.filters()) if (filter.groups.contains(group)) return groups.getOrDefault(group, Set.of());
    throw illegal("Unknown MIME group " + group + " for package " + own());
  }

  private synchronized void group(String group, Set<String> types) {
    for (String type : types) if (type.length() > 255) throw illegal("MIME type length exceeds 255 characters");
    if (group(group).equals(types)) return;
    if (types.size() > 500)
      throw new Vm.Thrown(new IllegalStateException("Max limit on MIME types for MIME group " + group + " exceeded for package " + own()));
    groups.put(group, types);
    for (Kind kind : Kind.values()) if (kind != Kind.APPLICATION) for (Info info : vm.framework.manifest.components(kind))
      for (ArtFilter filter : info.filters()) if (filter.groups.contains(group)) {
        ArtFilter all = IntentFilters.copy(filter);
        for (String each : filter.groups) for (String type : groups.getOrDefault(each, Set.of())) {
          int slash = type.indexOf('/');
          if (slash > 0 && slash + 1 < type.length()) ArtFilter.add(all.types, type); // the system leaves out what is no type
        }
        filled.put(filter, all);
      }
  }

  /** A filter of the manifest with its groups' types. The manifest itself stays as it was read: the next guest of a test run has it too. */
  ArtFilter filter(ArtFilter declared) { return declared.groups.isEmpty() ? declared : filled.getOrDefault(declared, declared); }

  private Object checksums(String name, int required, Object trusted, Object listener) {
    Objects.requireNonNull(name);
    Objects.requireNonNull(listener);
    if (Objects.requireNonNull(trusted) != TRUST_ALL && trusted != TRUST_NONE && Beans.list(vm, trusted).isEmpty())
      throw illegal("trustedInstallers has to be one of TRUST_ALL/TRUST_NONE or a non-empty list of certificates.");
    application(name); // or not found
    java.nio.file.Path apk = name.equals(own()) ? vm.resources.apk() : null; // no other package has a file here
    ExecutorService worker = Executors.newSingleThreadExecutor(r -> {
      Thread thread = new Thread(r, "apksim-checksums");
      thread.setDaemon(true);
      return thread;
    });
    try {
      vm.threads.track(worker);
      worker.execute(() -> {
        List<Object> found = new ArrayList<>();
        try {
          if (apk != null) dev.apksim.ApkDigests.of(apk, required, ArtManifest.DEVICE_SDK).forEach((type, value) ->
              found.add(Beans.make(vm, P + "ApkChecksum;", "type", type, "value", value)));
        } catch (java.io.IOException | RuntimeException e) {
          System.err.println("[apksim] checksums of " + name + ": " + e); // the system leaves the file out too
        }
        vm.call(listener, "onChecksumsReady", "(" + LIST + ")V", found);
      });
    } catch (RejectedExecutionException closed) {
      // the app is going away
    }
    worker.shutdown();
    return null;
  }

  private List<Packages.Found> launchers(Object name, String category) {
    Intents wanted = new Intents();
    wanted.action = "android.intent.action.MAIN";
    wanted.categories = new LinkedHashSet<>(Set.of("android.intent.category." + category));
    return own().equals(name) ? Packages.resolve(vm, Intents.peer(wanted), Kind.ACTIVITY, 0) : List.of();
  }

  /** Sending it fails for a package without an activity to start, or one that is not there. */
  private Object launchSender(Object name) {
    Objects.requireNonNull(name);
    List<Packages.Found> found = launchers(name, "INFO");
    String category = found.isEmpty() ? "LAUNCHER" : "INFO";
    if (found.isEmpty()) found = launchers(name, category);
    Obj intent = Intents.launcher(found.isEmpty() ? "" : found.get(0).info().name(), (String) name);
    Intents.of(intent).categories = new LinkedHashSet<>(Set.of("android.intent.category." + category));
    Intents.of(intent).packageName = null;
    Obj made = (Obj) vm.callStatic(PendingIntents.TYPE, "getActivity", "(Landroid/content/Context;I" + Intents.TYPE + "I)" + PendingIntents.TYPE,
        null, 1, intent, IMMUTABLE);
    Object sender = vm.call(made, "getIntentSender", "()" + PendingIntents.SENDER);
    if (found.isEmpty()) PendingIntents.of(vm).cancel(made);
    return sender;
  }

  /** What an archive of the package would keep, of one that is installed too. */
  private Object archived(Object name) {
    if (installed(name) == null) return null;
    List<Object> activities = new ArrayList<>();
    for (Packages.Found each : launchers(name, "LAUNCHER")) {
      Obj info = Packages.info(vm, each.info(), 0);
      Object icon = (int) vm.call(info, "getIconResource", "()I") == 0 ? null
          : scaled((Obj) vm.call(info, "loadIcon", "(" + PM + ")" + DRAWABLE, vm.allocate(PM)));
      activities.add(Beans.make(vm, P + "ArchivedActivityInfo;", "label", String.valueOf(vm.call(info, "loadLabel", "(" + PM + ")Ljava/lang/CharSequence;", vm.allocate(PM))),
          "componentName", Component.peer(new Component(own(), each.info().name())), "icon", icon));
    }
    if (activities.isEmpty()) throw illegal("Package does not have a main activity");
    ArtManifest manifest = vm.framework.manifest;
    Info app = manifest.appInfo();
    long version = manifest.longVersionCode();
    return Beans.make(vm, P + "ArchivedPackageInfo;", "packageName", name, "signingInfo", vm.allocate(P + "SigningInfo;"),
        "launcherActivities", activities, "versionCode", (int) version, "versionCodeMajor", (int) (version >> 32),
        "targetSdkVersion", manifest.targetSdk(), "defaultToDeviceProtectedStorage", String.valueOf(app.flag("defaultToDeviceProtectedStorage", false)),
        "requestLegacyExternalStorage", String.valueOf(app.flag("requestLegacyExternalStorage", manifest.targetSdk() < 29)),
        "userDataFragile", String.valueOf(app.flag("hasFragileUserData", false)));
  }

  /** As ArchivedActivityInfo.drawableToBitmap. */
  private Obj scaled(Obj icon) {
    int size = 96, width = Drawables.width(vm, icon), height = Drawables.height(vm, icon);
    if (width <= 0 || height <= 0) width = height = 1;
    Object config = vm.framework.graphics.constant("Landroid/graphics/Bitmap$Config;", "ARGB_8888");
    Object bitmap = vm.callStatic(BITMAP, "createBitmap", "(IILandroid/graphics/Bitmap$Config;)" + BITMAP, width, height, config);
    Obj canvas = vm.allocate("Landroid/graphics/Canvas;");
    vm.call(canvas, "<init>", "(" + BITMAP + ")V", bitmap);
    Drawables.bounds(vm, icon, 0, 0, width, height);
    vm.call(icon, "draw", "(Landroid/graphics/Canvas;)V", canvas);
    if (width < size || height < size || width > size * 2 || height > size * 2)
      bitmap = vm.callStatic(BITMAP, "createScaledBitmap", "(" + BITMAP + "IIZ)" + BITMAP, bitmap, size, size, 1);
    return Drawables.bitmap(vm, (Obj) bitmap);
  }

  /** The banner, icon or logo of the activity an intent names or finds. */
  private Object picture(Object of, String load) {
    Obj info;
    if (((Obj) of).type.equals(Component.TYPE)) info = activity(of);
    else if (Intents.of(of).component != null) info = activity(Component.peer(Intents.of(of).component));
    else {
      Object found = vm.call(vm.allocate(PM), "resolveActivity", "(" + Intents.TYPE + "I)" + P + "ResolveInfo;", of, DEFAULT_ONLY);
      if (found == null) throw Packages.missing(vm, vm.call(of, "toUri", "(I)" + S, 0));
      info = (Obj) Beans.value((Obj) found, "activityInfo", P);
    }
    return vm.call(info, load, "(" + PM + ")" + DRAWABLE, vm.allocate(PM));
  }

  private static void state(int state) {
    if (state < 0 || state > 4) throw illegal("Invalid new component state: " + state);
  }

  private void enable(Object name, int state) {
    state(state);
    if (!own().equals(name)) throw new Vm.Thrown(new SecurityException("Attempt to change component state; pid="
        + vm.callStatic("Landroid/os/Process;", "myPid", "()I") + ", uid=" + Packages.UID + ", package=" + name));
    if (state == 0) Packages.of(vm).enabled.remove(own());
    else Packages.of(vm).enabled.put(own(), state);
  }

  /** All or none of them. */
  private void enable(List<?> settings) {
    if (settings.isEmpty()) throw illegal("The list of enabled settings is empty");
    for (Object each : settings) state(number((Obj) each, "enabledState"));
    Set<Component> seen = new HashSet<>();
    int kill = number((Obj) settings.get(0), "enabledFlags") & 1;
    for (Object each : settings) {
      Component component = Component.of(Beans.value((Obj) each, "componentName", Component.TYPE));
      if (!seen.add(component)) throw illegal("The component " + component + " is duplicated");
      if ((number((Obj) each, "enabledFlags") & 1) != kill)
        throw illegal("A conflict of the DONT_KILL_APP flag between components in the package " + component.pkg());
    }
    for (Component each : seen) Packages.of(vm).known(Component.peer(each));
    for (Object each : settings) vm.call(vm.allocate(PM), "setComponentEnabledSetting", "(" + Component.TYPE + "II)V",
        Beans.value((Obj) each, "componentName", Component.TYPE), number((Obj) each, "enabledState"), number((Obj) each, "enabledFlags"));
  }

  Object call(String method, Object[] a) {
    switch (method) {
      case "canPackageQuery(" + S + S + ")Z" -> {
        return canQuery((String) Objects.requireNonNull(a[0]), Objects.requireNonNull(a[1])) == null ? Platform.MISSING : 1;
      }
      case "canPackageQuery(" + S + "[" + S + ")[Z" -> {
        boolean[] seen = canQuery((String) Objects.requireNonNull(a[0]), (Object[]) a[1]);
        return seen == null ? Platform.MISSING : seen;
      }
      case "getTargetSdkVersion(" + S + ")I" -> { return number(application(a[0]), "targetSdkVersion"); }
      case "isPackageStopped(" + S + ")Z" -> { return (number(application(a[0]), "flags") & STOPPED) != 0 ? 1 : 0; }
      case "isPackageSuspended(" + S + ")Z" -> { application(a[0]); return 0; }
      case "getAppUidForPrivateComputeCoreUid(I)I" -> { return -1; } // no app has one
      case "getMimeGroup(" + S + ")Ljava/util/Set;" -> { return new LinkedHashSet<>(group((String) a[0])); }
      case "setMimeGroup(" + S + "Ljava/util/Set;)V" -> {
        Set<String> types = new LinkedHashSet<>();
        for (Object type : Beans.list(vm, a[1])) types.add((String) type);
        group((String) a[0], types);
        return null;
      }
      case "requestChecksums(" + S + "ZI" + LIST + LISTENER + ")V" -> { return checksums((String) a[0], (int) a[2], a[3], a[4]); }
      case "setApplicationCategoryHint(" + S + "I)V" -> {
        if (installed(a[0]) == null) throw illegal("Unknown target package " + a[0]);
        throw illegal("Calling package " + own() + " is not installer for " + a[0]);
      }
      case "relinquishUpdateOwnership(" + S + ")V" -> {
        if (installed(a[0]) == null) throw illegal("Unknown target package: " + a[0]);
        return null; // nothing has an update owner
      }
      case "isAppArchivable(" + S + ")Z" -> {
        if (installed(a[0]) == null) throw Packages.missing(vm, "Package " + a[0] + " not found.");
        return 0; // no store installed it
      }
      case "getArchivedPackage(" + S + ")" + P + "ArchivedPackageInfo;" -> { return archived(a[0]); }
      case "getLaunchIntentSenderForPackage(" + S + ")" + PendingIntents.SENDER -> { return launchSender(a[0]); }
      case "getInstantAppCookie()[B" -> { return cookie.clone(); }
      case "updateInstantAppCookie([B)V" -> {
        if (a[0] != null && ((byte[]) a[0]).length > COOKIE) throw illegal("instant cookie longer than " + COOKIE);
        cookie = a[0] == null ? new byte[0] : ((byte[]) a[0]).clone();
        return null;
      }
      case "clearInstantAppCookie()V" -> { cookie = new byte[0]; return null; }

      case "getActivityIcon(" + Intents.TYPE + ")" + DRAWABLE -> { return picture(a[0], "loadIcon"); }
      case "getActivityBanner(" + Component.TYPE + ")" + DRAWABLE, "getActivityBanner(" + Intents.TYPE + ")" + DRAWABLE -> { return picture(a[0], "loadBanner"); }
      case "getActivityLogo(" + Component.TYPE + ")" + DRAWABLE, "getActivityLogo(" + Intents.TYPE + ")" + DRAWABLE -> { return picture(a[0], "loadLogo"); }
      case "getApplicationBanner(" + S + ")" + DRAWABLE, "getApplicationBanner(" + P + "ApplicationInfo;)" + DRAWABLE,
           "getApplicationLogo(" + S + ")" + DRAWABLE, "getApplicationLogo(" + P + "ApplicationInfo;)" + DRAWABLE -> {
        Object info = a[0] instanceof Obj app ? app : application(a[0]);
        return vm.call(info, method.contains("Banner") ? "loadBanner" : "loadLogo", "(" + PM + ")" + DRAWABLE, vm.allocate(PM));
      }
      // The one user is no profile, which alone has a badge.
      case "getUserBadgedIcon(" + DRAWABLE + USER + ")" + DRAWABLE, "getUserBadgedLabel(Ljava/lang/CharSequence;" + USER + ")Ljava/lang/CharSequence;",
           "getUserBadgedDrawableForDensity(" + DRAWABLE + USER + "Landroid/graphics/Rect;I)" + DRAWABLE -> { return a[0]; }
      case "getResourcesForActivity(" + Component.TYPE + ")" + RESOURCES -> {
        return vm.call(vm.allocate(PM), "getResourcesForApplication", "(" + P + "ApplicationInfo;)" + RESOURCES, Beans.value(activity(a[0]), "applicationInfo", P));
      }

      case "getResourcesForApplication(" + P + "ApplicationInfo;" + Configs.CONFIG + ")" + RESOURCES -> {
        Object resources = vm.call(vm.allocate(PM), "getResourcesForApplication", "(" + P + "ApplicationInfo;)" + RESOURCES, a[0]);
        if (a[1] == null) return resources;
        String context = "Landroid/content/Context;";
        return vm.call(vm.call(vm.framework.context.instance(context), "createConfigurationContext", "(" + Configs.CONFIG + ")" + context, a[1]), "getResources", "()" + RESOURCES);
      }
      case "canonicalToCurrentPackageNames([" + S + ")[" + S, "currentToCanonicalPackageNames([" + S + ")[" + S -> { return ((Object[]) a[0]).clone(); }
      case "getModuleInfo(" + S + "I)" + P + "ModuleInfo;" -> { throw Packages.missing(vm, "No module info for package: " + a[0]); }
      case "getChangedPackages(I)" + P + "ChangedPackages;" -> { return null; }
      case "isPermissionRevokedByPolicy(" + S + S + ")Z" -> { return 0; }
      case "getSyntheticAppDetailsActivityEnabled(" + S + ")Z" -> {
        if (installed(a[0]) == null) throw illegal("Unknown component: " + new Component((String) a[0], "android.app.AppDetailsActivity"));
        return 1;
      }
      case "addPackageToPreferred(" + S + ")V", "removePackageFromPreferred(" + S + ")V" -> { return null; } // as the system has it
      case "getPreferredPackages(I)" + LIST -> { return new ArrayList<>(); }
      case "addPreferredActivity(" + IntentFilters.TYPE + "I[" + Component.TYPE + Component.TYPE + ")V" -> { throw denied("", "SET_PREFERRED_APPLICATIONS"); }
      case "clearPackagePreferredActivities(" + S + ")V" -> {
        if (!own().equals(a[0])) throw denied("", "SET_PREFERRED_APPLICATIONS");
        return null;
      }
      case "verifyPendingInstall(II)V", "extendVerificationTimeout(IIJ)V" -> {
        if ((int) a[0] < 0) return null;
        throw denied("Only package verification agents can " + (method.startsWith("v") ? "verify applications" : "extend verification timeouts") + ": ",
            "PACKAGE_VERIFICATION_AGENT");
      }
      case "setApplicationEnabledSetting(" + S + "II)V" -> { enable(a[0], (int) a[1]); return null; }
      case "setComponentEnabledSettings(" + LIST + ")V" -> { enable(a[0] == null ? List.of() : Beans.list(vm, a[0])); return null; }
      default -> { return Platform.MISSING; }
    }
  }
}
