package dev.apksim.art;

import dev.apksim.ArtFilter;
import dev.apksim.ArtManifest;
import dev.apksim.ArtManifest.Info;
import dev.apksim.ArtManifest.Kind;
import dev.apksim.PermissionTable;
import dev.apksim.PlatformPackage;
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
 * PackageManager's less common calls, as android-17.0.0_r1 answers an ordinary app that adb installed (issues 1794 and
 * 1813). The default engine has its own in ShadowSimPackageManager. PackageManagerCallsTest finds one that is not answered.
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

  private static final String FUNCTION = "Ljava/util/function/Function;)Ljava/lang/Object;", CALLBACK = "Ljava/util/concurrent/Executor;Ljava/util/function/Consumer;)V";

  /** The platform's permissions and groups, read when something first asks. */
  private static final class SystemPermissions {
    static final PermissionTable TABLE;
    static {
      try (var in = new java.io.BufferedReader(new java.io.InputStreamReader(
          PackageCalls.class.getResourceAsStream("permission-table.txt"), java.nio.charset.StandardCharsets.UTF_8))) {
        TABLE = new PermissionTable(in);
      } catch (java.io.IOException e) { throw new java.io.UncheckedIOException(e); }
    }
  }

  private final Vm vm;
  private PermissionTable.Added<Obj> added; // what addPermission made, until the app ends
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

  private Object checksums(String name, boolean includeSplits, int required, Object trusted, Object listener) {
    Objects.requireNonNull(name);
    Objects.requireNonNull(listener);
    if (Objects.requireNonNull(trusted) != TRUST_ALL && trusted != TRUST_NONE && Beans.list(vm, trusted).isEmpty())
      throw illegal("trustedInstallers has to be one of TRUST_ALL/TRUST_NONE or a non-empty list of certificates.");
    application(name); // or not found
    List<Resources.Source> files = name.equals(own()) ? vm.resources.installed() : List.of();
    String[] splits = vm.resources.splitNames();
    ExecutorService worker = Executors.newSingleThreadExecutor(r -> {
      Thread thread = new Thread(r, "apksim-checksums");
      thread.setDaemon(true);
      return thread;
    });
    try {
      vm.threads.track(worker);
      worker.execute(() -> {
        vm.call(listener, "onChecksumsReady", "(" + LIST + ")V", digests(name, files, splits, includeSplits, required));
      });
    } catch (RejectedExecutionException closed) {
      // the app is going away
    }
    worker.shutdown();
    return null;
  }

  List<Object> digests(String name, List<Resources.Source> files, String[] splits, boolean includeSplits, int required) {
    List<Object> found = new ArrayList<>();
    for (int i = 0; i < files.size() && (i == 0 || includeSplits); i++) try {
      String split = i == 0 ? null : splits[i - 1];
      var apk = files.get(i).apk;
      if (apk != null) dev.apksim.ApkDigests.of(apk, required, ArtManifest.DEVICE_SDK).forEach((type, value) ->
          found.add(Beans.make(vm, P + "ApkChecksum;", "splitName", split, "type", type, "value", value)));
    } catch (java.io.IOException | RuntimeException e) {
      System.err.println("[apksim] checksums of " + name + ": " + e); // the system leaves the file out too
    }
    return found;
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

  /** The app's own table, which is empty without a manifest. */
  private PermissionTable declared() { return vm.framework.manifest == null ? new PermissionTable(value -> 0) : vm.framework.manifest.declared; }

  private synchronized PermissionTable.Added<Obj> added() {
    if (added == null) added = new PermissionTable.Added<>(declared(), Packages.UID);
    return added;
  }

  private int targetSdk() { return vm.framework.manifest == null ? ArtManifest.DEVICE_SDK : vm.framework.manifest.targetSdk(); }

  /** A permission of the platform, the app's manifest or addPermission, or null. */
  private Obj permission(String name, int flags) {
    PermissionTable.Item item = SystemPermissions.TABLE.permissions.get(name);
    if (item != null) return Packages.permission(vm, item, "android", PermissionTable.INSTALLED, targetSdk());
    item = declared().permissions.get(name);
    if (item != null) return Packages.permission(Packages.Origin.own(vm), item, flags, targetSdk());
    Obj made = added().get(name);
    if (made != null) return added(made, flags);
    Integer level = Permissions.level(name); // another system package's, such as Health Connect
    return level == null ? null : Packages.permission(vm, new PermissionTable.Item(name, null, level, 0, 0, 0, 0, 0, null), "android", PermissionTable.INSTALLED, targetSdk());
  }

  static List<Obj> platformPermissions(Vm vm) {
    return SystemPermissions.TABLE.permissions.values().stream()
        .map(each -> Packages.permission(vm, each, PlatformPackage.NAME, PermissionTable.INSTALLED, ArtManifest.DEVICE_SDK)).toList();
  }

  private Obj added(Obj made, int flags) {
    Obj copy = Beans.copy(vm, made, made.type);
    if ((flags & Packages.META) == 0) Beans.set(copy, "metaData", null);
    return copy;
  }

  private Obj group(PermissionTable.Item item, String pkg) {
    return Beans.make(vm, P + "PermissionGroupInfo;", "name", item.name(), "packageName", pkg, "labelRes", item.label(), "nonLocalizedLabel", item.text(),
        "icon", item.icon(), "descriptionRes", item.description(), "priority", item.priority(), "flags", item.flags());
  }

  /** Every group, or the one with that name. */
  private List<Object> permissionGroups(String name, int flags) {
    Map<String, Obj> found = new java.util.LinkedHashMap<>();
    SystemPermissions.TABLE.groups.values().forEach(each -> found.put(each.name(), group(each, "android")));
    for (var each : declared().groups.values()) {
      Obj info = group(each, own());
      if ((flags & 128) != 0) Beans.set(info, "metaData", Packages.metadata(vm.resources, vm.framework.manifest.permissionGroup(each.name())));
      found.putIfAbsent(each.name(), info);
    }
    if (name != null) found.keySet().retainAll(Set.of(name));
    return new ArrayList<>(found.values());
  }

  /** The permissions whose declaration names the group, which for the platform's is not the one that a phone shows them in. */
  private List<Object> inGroup(String group, int flags) {
    if (group != null && permissionGroups(group, 0).isEmpty()) throw Packages.missing(vm, group);
    Map<String, Obj> found = new java.util.LinkedHashMap<>();
    for (PermissionTable table : List.of(SystemPermissions.TABLE, declared())) for (PermissionTable.Item each : table.permissions.values())
      if (Objects.equals(each.group(), group)) found.putIfAbsent(each.name(), permission(each.name(), flags));
    for (Obj each : added().all()) if (Objects.equals(Beans.value(each, "group", S), group)) found.put((String) Beans.value(each, "name", S), added(each, flags));
    return new ArrayList<>(found.values());
  }

  private boolean add(Obj info) {
    Obj made = Beans.copy(vm, Objects.requireNonNull(info), info.type);
    int level = PermissionTable.level(number(info, "protectionLevel"));
    Object[] values = {"packageName", own(), "protectionLevel", level, "protection", level & 15, "protectionFlags", level & ~15,
        "flags", number(info, "flags") | PermissionTable.INSTALLED};
    for (int i = 0; i < values.length; i += 2) Beans.set(made, (String) values[i], values[i + 1]);
    return added().add((String) Beans.value(info, "name", S), number(info, "labelRes"), text(info, "nonLocalizedLabel"), text(info, "nonLocalizedDescription"), made);
  }

  private static String text(Obj info, String field) {
    Object text = Beans.value(info, field, S);
    return text == null ? null : Framework.text(text);
  }

  private void allowlist(Object pkg, Object permission, int lists, boolean add) {
    PermissionTable.allowlist((String) pkg, (String) permission, name -> {
      PermissionTable.Item item = SystemPermissions.TABLE.permissions.get(name);
      return item != null || permission(name, 0) == null ? item : new PermissionTable.Item(name, null, 0, 0, 0, 0, 0, 0, null);
    }, lists, add, name -> installed(name) != null);
  }

  /** The instrumentation of the test APK, and of the app itself. */
  private List<Object> instrumentations(Object target, int flags) {
    List<Packages.Origin> from = new ArrayList<>(List.of(Packages.Origin.own(vm)));
    if (vm.instrumentation != null)
      from.add(new Packages.Origin(vm, vm.instrumentation.manifest, vm.instrumentation.test, vm.instrumentation.test.path, false));
    List<Object> found = new ArrayList<>();
    for (Packages.Origin each : from) if (each.manifest() != null) for (Info info : each.manifest().instrumentations())
      if (target == null || target.equals(info.literal("targetPackage"))) found.add(Packages.instrumentation(each, info, flags));
    return found;
  }

  private Object callback(Object executor, Object callback, Object result) {
    Tasks.execute(vm, Objects.requireNonNull(executor), () -> vm.call(Objects.requireNonNull(callback), "accept", "(Ljava/lang/Object;)V", result));
    return null;
  }

  Object call(String method, Object[] a) {
    try {
      return answer(method, a);
    } catch (SecurityException | IllegalArgumentException refused) { // PermissionTable's
      throw new Vm.Thrown(refused);
    }
  }

  private Object answer(String method, Object[] a) {
    switch (method) {
      case "getPermissionInfo(" + S + "I)" + P + "PermissionInfo;" -> {
        Obj info = permission((String) a[0], (int) a[1]);
        if (info == null) throw Packages.missing(vm, a[0]);
        return info;
      }
      case "getAllPermissionGroups(I)" + LIST -> { return permissionGroups(null, (int) a[0]); }
      case "getPermissionGroupInfo(" + S + "I)" + P + "PermissionGroupInfo;" -> {
        List<Object> found = a[0] == null ? List.of() : permissionGroups((String) a[0], (int) a[1]);
        if (found.isEmpty()) throw Packages.missing(vm, a[0]);
        return found.get(0);
      }
      case "queryPermissionsByGroup(" + S + "I)" + LIST -> { return inGroup((String) a[0], (int) a[1]); }
      case "getPlatformPermissionsForGroup(" + S + CALLBACK -> { return callback(a[1], a[2], PermissionTable.inGroup((String) a[0])); }
      case "getGroupOfPlatformPermission(" + S + CALLBACK -> { return callback(a[1], a[2], PermissionTable.groupOf((String) a[0])); }
      case "addPermission(" + P + "PermissionInfo;)Z", "addPermissionAsync(" + P + "PermissionInfo;)Z" -> { return add((Obj) a[0]) ? 1 : 0; }
      case "removePermission(" + S + ")V" -> { added().remove((String) a[0]); return null; }
      case "getWhitelistedRestrictedPermissions(" + S + "I)Ljava/util/Set;" -> {
        PermissionTable.allowlist((String) a[0], (int) a[1], name -> installed(name) != null);
        return new LinkedHashSet<>();
      }
      case "addWhitelistedRestrictedPermission(" + S + S + "I)Z", "removeWhitelistedRestrictedPermission(" + S + S + "I)Z" -> {
        allowlist(a[0], a[1], (int) a[2], method.startsWith("add"));
        return 0;
      }
      case "setAutoRevokeWhitelisted(" + S + "Z)Z", "isAutoRevokeWhitelisted(" + S + ")Z" -> { throw new Vm.Thrown(PermissionTable.autoRevoke((String) a[0])); }
      case "queryInstrumentation(" + S + "I)" + LIST -> { return instrumentations(a[0], (int) a[1]); }
      case "getInstrumentationInfo(" + Component.TYPE + "I)" + P + "InstrumentationInfo;" -> {
        Component wanted = Component.of(Objects.requireNonNull(a[0]));
        for (Object each : instrumentations(null, (int) a[1]))
          if (wanted.equals(new Component((String) Beans.value((Obj) each, "packageName", S), (String) Beans.value((Obj) each, "name", S)))) return each;
        throw Packages.missing(vm, wanted);
      }
      case "getPackageArchiveInfo(" + S + "I)" + P + "PackageInfo;", "getPackageArchiveInfo(" + S + P + "PackageManager$PackageInfoFlags;)" + P + "PackageInfo;" -> {
        return ApkFile.info(vm, (String) a[0], Packages.flags(a[1]));
      }
      case "parseAndroidManifest(Ljava/io/File;" + FUNCTION -> { return ApkFile.parse(vm, (Obj) a[0], false, a[1]); }
      case "parseAndroidManifest(" + Descriptors.PFD + FUNCTION -> { return ApkFile.parse(vm, (Obj) a[0], true, a[1]); }
      case "setInstallerPackageName(" + S + S + ")V" -> {
        if (installed(a[0]) == null) throw illegal("Unknown target package: " + a[0]);
        if (a[1] != null && installed(a[1]) == null) throw illegal("Unknown installer package: " + a[1]);
        if (a[1] != null && (int) vm.call(vm.allocate(PM), "checkSignatures", "(" + S + S + ")I", own(), a[1]) != 0)
          throw new Vm.Thrown(new SecurityException("Caller does not have same cert as new installer package " + a[1]));
        if (targetSdk() < 30) return null; // refused without a word
        throw new Vm.Thrown(new SecurityException("Neither user " + Packages.UID + " nor current process has android.permission.INSTALL_PACKAGES"));
      }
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
      case "requestChecksums(" + S + "ZI" + LIST + LISTENER + ")V" -> { return checksums((String) a[0], (int) a[1] != 0, (int) a[2], a[3], a[4]); }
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
