package dev.apksim.art;

import dev.apksim.ArtFilter;
import dev.apksim.PlatformPackage;
import dev.apksim.art.Vm.Obj;
import java.util.Collection;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * The system's documents app and the provider of its storage: apps ask whether they are there before they open a picker
 * (Flutter's file_picker picks nothing otherwise). The app's own activities for the same request come before them. What
 * opens is {@link Pickers}. They run in the app's process, but have a uid of their own, as the app's is the app's alone.
 */
final class SystemApps {
  private static final String P = "Landroid/content/pm/", MANAGE = "android.permission.MANAGE_DOCUMENTS";
  static final Component PICKER = new Component("com.google.android.documentsui", "com.android.documentsui.picker.PickActivity");
  static final String STORAGE = "com.android.externalstorage.documents", PICKED = "dev.apksim.files";
  private static final String STORAGE_APP = "com.android.externalstorage";
  /** Package names, labels and uids. */
  private record App(String label, int uid) {}
  private static final Map<String, App> APPS = Map.of(PICKER.pkg(), new App("Files", 10_002), STORAGE_APP, new App("External Storage", 10_003));
  private static final Map<String, String> PROVIDERS = Map.of(STORAGE, "Lcom/android/externalstorage/ExternalStorageProvider;",
      PICKED, "Lcom/android/documentsui/PickedFiles;");

  private static final List<ArtFilter> FILTERS = List.of(
      filter(List.of("OPEN_DOCUMENT", "GET_CONTENT", "CREATE_DOCUMENT"), true, "*/*"),
      filter(List.of("OPEN_DOCUMENT_TREE"), false),
      filter(List.of("PICK"), false, "image/*", "video/*", "vnd.android.cursor.dir/image", "vnd.android.cursor.dir/video"),
      photos(false), photos(true));

  private static ArtFilter filter(List<String> actions, boolean openable, String... types) {
    ArtFilter f = new ArtFilter();
    for (String action : actions) f.actions.add("android.intent.action." + action);
    f.categories.add("android.intent.category.DEFAULT");
    if (openable) f.categories.add("android.intent.category.OPENABLE");
    f.types.addAll(List.of(types));
    f.priority = -1;
    return f;
  }
  private static ArtFilter photos(boolean typed) {
    ArtFilter f = typed ? filter(List.of(), false, "image/*", "video/*") : filter(List.of(), false);
    f.actions.add("android.provider.action.PICK_IMAGES");
    return f;
  }

  private SystemApps() {}

  /** Whether the documents app takes the intent. */
  static boolean picks(Vm vm, Intents intent) {
    if (intent.component != null) return intent.component.equals(PICKER);
    if (intent.action == null || intent.packageName != null && !intent.packageName.equals(PICKER.pkg())) return false;
    String type = intent.resolveType(vm);
    for (ArtFilter f : FILTERS)
      if (f.match(intent.action, type, intent.data == null ? null : intent.data.scheme(), Packages.address(intent.data), intent.categories) >= 0) return true;
    return false;
  }

  /** The system's activity for an intent that none of the app's takes, or null. */
  static Component activity(Vm vm, Intents intent) { return picks(vm, intent) ? PICKER : Camera.capture(vm, intent) ? Camera.APP : null; }

  static Obj activityInfo(Vm vm, Component name) {
    if (name.equals(Camera.APP)) return Camera.activityInfo(vm);
    return !name.equals(PICKER) ? null : Beans.make(vm, P + "ActivityInfo;", "packageName", PICKER.pkg(), "name", PICKER.name(), "processName", PICKER.pkg(),
        "exported", 1, "enabled", 1, "applicationInfo", application(vm, PICKER.pkg()));
  }

  /** The system itself, whose values are those of the framework's manifest. Its components are not known here. */
  static Obj platform(Vm vm, boolean app, int flags) {
    Obj info = Beans.make(vm, P + "ApplicationInfo;", "packageName", PlatformPackage.NAME, "processName", "system", "taskAffinity", PlatformPackage.NAME,
        "labelRes", 0x01040160, "icon", 0x0108047b, "theme", 0x0103013f, "flags", 0x3048be08 | PlatformPackage.FLAGS, "uid", PlatformPackage.UID,
        "targetSdkVersion", 37, "minSdkVersion", 37, "sourceDir", PlatformPackage.APK, "publicSourceDir", PlatformPackage.APK, "dataDir", PlatformPackage.DATA,
        "backupAgentName", "com.android.server.backup.SystemBackupAgent", "storageUuid", Packages.INTERNAL);
    if (app) return info;
    Obj out = Beans.make(vm, P + "PackageInfo;", "packageName", PlatformPackage.NAME, "applicationInfo", info, "versionName", "17", "versionCode", 37,
        "longVersionCode", 37L, "sharedUserId", PlatformPackage.USER, "sharedUserLabel", 0x01040160, "splitNames", new String[0], "splitRevisionCodes", new int[0]);
    Packages.sign(vm, out, flags, () -> new Signing.Details(PlatformPackage.SCHEME, List.of(PlatformPackage.certificate()), null));
    if ((flags & 0x1000) != 0) Packages.list(vm, out, "permissions", "PermissionInfo", PackageCalls.platformPermissions(vm));
    return out;
  }

  static Obj application(Vm vm, String pkg) {
    App app = APPS.get(pkg);
    return app == null ? null : Beans.make(vm, P + "ApplicationInfo;", "packageName", pkg, "processName", pkg, "nonLocalizedLabel", app.label,
        "enabled", 1, "uid", app.uid, "targetSdkVersion", 37, "flags", 1 | 0x800000, // FLAG_SYSTEM, FLAG_INSTALLED
        "storageUuid", Packages.INTERNAL);
  }
  static Obj pkg(Vm vm, String pkg) {
    return !APPS.containsKey(pkg) ? null : Beans.make(vm, P + "PackageInfo;", "packageName", pkg, "versionName", "17", "versionCode", 37, "longVersionCode", 37L,
        "applicationInfo", application(vm, pkg));
  }
  static void installed(Vm vm, Collection<Object> into, boolean app) {
    for (String pkg : APPS.keySet().stream().sorted().toList()) into.add(app ? application(vm, pkg) : pkg(vm, pkg));
  }
  static String owner(int uid) {
    for (var e : APPS.entrySet()) if (e.getValue().uid == uid) return e.getKey();
    return null;
  }
  static Integer uid(String pkg) { return APPS.containsKey(pkg) ? APPS.get(pkg).uid : null; }

  static Obj providerInfo(Vm vm, String authority) {
    if (!STORAGE.equals(authority)) return null;
    return Beans.make(vm, P + "ProviderInfo;", "packageName", STORAGE_APP, "name", "com.android.externalstorage.ExternalStorageProvider", "processName", STORAGE_APP,
        "authority", STORAGE, "exported", 1, "enabled", 1, "grantUriPermissions", 1, "readPermission", MANAGE, "writePermission", MANAGE,
        "applicationInfo", application(vm, STORAGE_APP));
  }

  private final Map<String, Obj> running = new HashMap<>();

  /** The provider of one of these authorities, made by whoever asks first, on whichever thread. Null for another authority. */
  static Obj provider(Vm vm, String authority) {
    if (authority == null || !PROVIDERS.containsKey(authority)) return null;
    SystemApps all = vm.state(SystemApps.class, v -> new SystemApps());
    synchronized (all) {
      Obj known = all.running.get(authority);
      if (known != null) return known;
      Obj made = vm.construct(PROVIDERS.get(authority), "()V");
      Obj info = STORAGE.equals(authority) ? providerInfo(vm, authority)
          : Beans.make(vm, P + "ProviderInfo;", "packageName", vm.framework.context.pkg, "authority", authority, "grantUriPermissions", 1);
      vm.call(made, "attachInfo", "(Landroid/content/Context;" + P + "ProviderInfo;)V", vm.framework.app, info);
      all.running.put(authority, made);
      return made;
    }
  }
}
