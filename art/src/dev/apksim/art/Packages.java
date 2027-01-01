package dev.apksim.art;

import dev.apksim.ArtFilter;
import dev.apksim.ArtManifest;
import dev.apksim.ArtManifest.Info;
import dev.apksim.ArtManifest.Kind;
import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.Supplier;

/**
 * PackageManager uses the app's manifest and resource table. Under apksim os, PeerApps also
 * supplies basic package and application information for visible peers.
 */
final class Packages {
  static final String PM = "Landroid/content/pm/PackageManager;";
  private static final String P = "Landroid/content/pm/", S = "Ljava/lang/String;", LIST = "Ljava/util/List;";
  private static final String NOT_FOUND = P + "PackageManager$NameNotFoundException;";
  private static final int META = 0x80, DISABLED = 0x200, DEFAULT_ONLY = 0x10000;
  private static final int UID = 10000;
  private static final String WEBVIEW = "com.android.webview";
  private static final int WEBVIEW_UID = 10001;
  static final java.util.UUID INTERNAL = java.util.UUID.fromString("41217664-9172-527a-b3d5-edabb50a7d69"); // StorageManager.UUID_DEFAULT

  /** The browser feature and proxy support need the native adapter. WebText still has a provider identity. */
  static boolean hasWebView(Vm vm) { return vm.nativeWebView || dev.apksim.webview.Mac.installed(); }

  /** AndroidX uses the version code to decide whether to bind the JavaScript sandbox. */
  static Obj webView(Vm vm, boolean appOnly) {
    Obj app = Beans.make(vm, P + "ApplicationInfo;", "packageName", WEBVIEW, "enabled", 1,
        "uid", WEBVIEW_UID, "name", hasWebView(vm) ? "apksim WebView" : "apksim WebText", "flags", 1, "storageUuid", INTERNAL);
    if (appOnly) return app;
    int code = JsSandbox.engine() == null ? 1 : 672310233; // same compatibility level as InstallState.standInWebView
    return Beans.make(vm, P + "PackageInfo;", "packageName", WEBVIEW,
        "versionName", "1.0-apksim", "versionCode", code, "longVersionCode", (long) code, "applicationInfo", app);
  }

  /** What this device has: a touch screen on a phone, a remote on a TV, and WebView's absence is not hidden. */
  static Set<String> features(Vm vm) {
    Set<String> features = new java.util.HashSet<>(baseFeatures(vm));
    if (hasWebView(vm)) features.add("android.software.webview");
    features.addAll(SensorControls.features(vm));
    if (Camera.enabled(vm)) features.addAll(Camera.FEATURES);
    features.addAll(Bluetooth.FEATURES);
    features.addAll(Telephony.features(vm));
    if (Locations.configured(vm)) features.addAll(LOCATION);
    of(vm).overrides.forEach((name, on) -> {
      if (on) features.add(name);
      else features.remove(name);
    });
    return features;
  }

  // --feature changes the package manager's declarations. The fingerprint reader follows its declaration.
  // Apply it after device defaults, including after a profile switch.
  private final Map<String, Boolean> overrides = new ConcurrentHashMap<>();

  static void validateFeature(String setting) {
    if (setting == null || !setting.matches("[A-Za-z0-9_][A-Za-z0-9_.-]*(=(?i:true|false))?"))
      throw new IllegalArgumentException("--feature takes NAME, NAME=true or NAME=false");
  }

  static void overrideFeature(Vm vm, String setting) {
    validateFeature(setting);
    int eq = setting.indexOf('=');
    of(vm).overrides.put(eq < 0 ? setting : setting.substring(0, eq),
        eq < 0 || Boolean.parseBoolean(setting.substring(eq + 1)));
  }

  static boolean hasFeature(Vm vm, String feature) {
    if (feature == null) return false;
    Boolean present = of(vm).overrides.get(feature);
    if (present != null) return present;
    if (feature.equals("android.software.webview")) return hasWebView(vm);
    if (feature.startsWith("android.hardware.sensor.")) return SensorControls.features(vm).contains(feature);
    if (Camera.FEATURES.contains(feature)) return Camera.enabled(vm);
    if (Bluetooth.FEATURES.contains(feature)) return true;
    if (feature.startsWith("android.hardware.telephony")) return Telephony.features(vm).contains(feature);
    if (LOCATION.contains(feature)) return Locations.configured(vm);
    return baseFeatures(vm).contains(feature);
  }

  private static Set<String> baseFeatures(Vm vm) {
    return vm.framework.tv ? TV : vm.framework.profile.watch() ? WATCH : PHONE;
  }

  private static final Set<String> WATCH = Set.of("android.hardware.type.watch", "android.hardware.touchscreen",
      "android.hardware.screen.portrait", "android.hardware.screen.landscape", "android.hardware.audio.output",
      "android.hardware.microphone", "android.hardware.ram.normal", "android.hardware.wifi", "android.software.input_methods",
      "android.software.secure_lock_screen", "android.software.credentials");
  private static final Set<String> LOCATION = Set.of("android.hardware.location", "android.hardware.location.gps", "android.hardware.location.network");
  private static final Set<String> PHONE = Set.of("android.software.midi", "android.hardware.touchscreen", "android.hardware.touchscreen.multitouch",
      "android.hardware.touchscreen.multitouch.distinct", "android.hardware.faketouch", "android.hardware.screen.portrait",
      "android.hardware.microphone", "android.hardware.ram.normal", "android.hardware.wifi", "android.software.input_methods", "android.software.activities_on_secondary_displays",
      "android.software.credentials", Biometrics.FEATURE, "android.software.secure_lock_screen",
      "android.software.device_admin", "android.software.picture_in_picture", "android.software.print");
  private static final Set<String> TV = Set.of("android.software.leanback", "android.software.leanback_only",
      "android.hardware.type.television", "android.hardware.screen.landscape", "android.hardware.ram.normal",
      "android.software.input_methods");

  private final Vm vm;
  final Map<String, Integer> enabled = new ConcurrentHashMap<>();
  private final long installed = System.currentTimeMillis();
  private List<byte[]> certificates;

  Packages(Vm vm) { this.vm = vm; }

  static Packages of(Vm vm) { return vm.state(Packages.class, Packages::new); }

  record Found(Info info, ArtFilter filter, int match) {}

  private static String pkg(Vm vm) { return vm.framework.context.pkg; }

  boolean enabled(Info info) {
    if (info == null) return false;
    return switch (enabled.getOrDefault(info.name(), 0)) {
      case 0 -> info.enabled();
      case 1 -> true;
      default -> false;
    };
  }

  private static Vm.Thrown missing(Vm vm, Object what) { return Platform.error(vm, NOT_FOUND, String.valueOf(what)); }

  // Every component of an app runs in the one guest process here, so only another process's provider is out of reach.
  static ArtFilter.Address address(GuestUri uri) {
    return uri == null ? null : new ArtFilter.Address(uri.scheme(), uri.encodedPart() == null ? null : GuestUri.decode(uri.encodedPart()),
        uri.host(), uri.port(), uri.path());
  }

  /** The app's components that take this intent, best first. */
  static List<Found> resolve(Vm vm, Obj peer, Kind kind, int flags) {
    Intents intent = Intents.of(peer);
    ArtManifest manifest = vm.framework.manifest;
    if (manifest == null) return List.of();
    if (intent.component == null && intent.selector != null) intent = Intents.of(intent.selector);
    Packages packages = of(vm);
    return resolve(vm, manifest, intent, kind, flags, packages);
  }

  /** A peer has its own enabled state. Only its manifest defaults are known until it receives the intent. */
  static List<Found> resolve(Vm vm, ArtManifest manifest, Intents intent, Kind kind, int flags, Packages packages) {
    List<Found> found = new ArrayList<>();
    if (intent.component != null) {
      Info info = intent.component.pkg().equals(manifest.packageName()) ? manifest.component(kind, intent.component.name()) : null;
      // ActivityScenario's helpers and other explicitly named test activities live in the instrumentation APK.
      if (packages != null && info == null && kind == Kind.ACTIVITY && vm.instrumentation != null &&
          intent.component.pkg().equals(vm.instrumentation.manifest.packageName()))
        info = vm.instrumentation.manifest.component(kind, intent.component.name());
      if (info != null && ((packages == null ? info.enabled() : packages.enabled(info)) || (flags & DISABLED) != 0)) found.add(new Found(info, null, 0));
      return found;
    }
    if (intent.packageName != null && !intent.packageName.equals(manifest.packageName())) return found;
    String type = intent.resolveType(vm);
    ArtFilter.Address address = address(intent.data);
    for (Info info : manifest.components(kind)) {
      if (!(packages == null ? info.enabled() : packages.enabled(info)) && (flags & DISABLED) == 0) continue;
      Found best = null;
      for (ArtFilter filter : info.filters()) {
        if ((flags & DEFAULT_ONLY) != 0 && !filter.categories.contains("android.intent.category.DEFAULT")) continue;
        if (intent.action == null && filter.actions.isEmpty()) continue;
        int match = filter.match(intent.action, type, intent.data == null ? null : intent.data.scheme(), address, intent.categories);
        if (match >= 0 && (best == null || filter.priority > best.filter.priority)) best = new Found(info, filter, match);
      }
      if (best != null) found.add(best);
    }
    found.sort(Comparator.comparingInt(f -> -f.filter.priority));
    return found;
  }

  /** An attribute's text, whether the manifest wrote it or names a string resource. */
  private static Object text(Vm vm, Info info, String attribute) {
    int id = info.reference(attribute);
    if (id == 0) return info.attribute(attribute);
    try { return vm.resources.text(id); } catch (Vm.Thrown e) { return null; }
  }

  private static Object value(Vm vm, Object raw) {
    if (!(raw instanceof ArtManifest.Reference reference)) return raw;
    Resources.Value value = vm.resources.resolve(reference.id(), 0);
    if (value == null) return reference.id();
    return switch (value.type()) {
      case 3 -> vm.resources.string(value.data());
      case 4 -> Float.intBitsToFloat(value.data());
      case 18 -> value.data() != 0;
      default -> value.data();
    };
  }

  private static Obj metadata(Vm vm, Info info) {
    if (info.metadata().isEmpty()) return null;
    Map<String, Object> values = new LinkedHashMap<>();
    info.metadata().forEach((key, raw) -> values.put(key, value(vm, raw)));
    return Extras.metadata(values);
  }

  private static void item(Vm vm, Obj out, Info info, int flags) {
    Beans.set(out, "name", info.kind() == Kind.APPLICATION ? className(vm) : info.name());
    Beans.set(out, "packageName", pkg(vm));
    Beans.set(out, "labelRes", info.reference("label"));
    Beans.set(out, "nonLocalizedLabel", info.literal("label"));
    Beans.set(out, "icon", info.reference("icon"));
    Beans.set(out, "logo", info.reference("logo"));
    Beans.set(out, "banner", info.reference("banner"));
    if ((flags & META) != 0) Beans.set(out, "metaData", metadata(vm, info));
  }

  private static String className(Vm vm) {
    String type = vm.framework.manifest.application();
    return type == null ? null : type.substring(1, type.length() - 1).replace('/', '.');
  }

  static Obj application(Vm vm, int flags) {
    ArtManifest manifest = vm.framework.manifest;
    AndroidContext context = vm.framework.context;
    String pkg = context.pkg, data = "/data/user/0/" + pkg;
    Obj out = Beans.make(vm, P + "ApplicationInfo;", "packageName", pkg, "processName", pkg, "uid", UID, "targetSdkVersion", 37,
        "minSdkVersion", 1, "dataDir", data, "deviceProtectedDataDir", "/data/user_de/0/" + pkg, "sourceDir", context.sourceDir(),
        "publicSourceDir", context.sourceDir(), "nativeLibraryDir", "/data/app/" + pkg + "/lib/"
            + (vm.natives.abi().equals("arm64-v8a") ? "arm64" : vm.natives.abi()));
    // APK libraries are mapped in place. Advertise only the guest install path, never a host path.
    if (manifest == null || manifest.appInfo() == null) return out;
    Info info = manifest.appInfo();
    item(vm, out, info, flags);
    Object[] values = {"processName", info.process(), "className", className(vm), "permission", info.attribute("permission"),
        "taskAffinity", affinity(info, pkg), "theme", info.theme(), "flags", manifest.appFlags(), "targetSdkVersion", manifest.targetSdk(),
        "minSdkVersion", manifest.minSdk(), "descriptionRes", info.reference("description"), "category", info.number("appCategory", -1),
        "backupAgentName", info.attribute("backupAgent"), "appComponentFactory", info.attribute("appComponentFactory"),
        "enabled", of(vm).enabled.getOrDefault(pkg, 0) >= 2 ? 0 : 1, "onBackInvokedCallbackEnabled", manifest.platformBack() ? 1 : 0, "compileSdkVersion", manifest.compileSdk(),
        "compileSdkVersionCodename", manifest.compileSdkName(), "storageUuid", INTERNAL};
    for (int i = 0; i < values.length; i += 2) Beans.set(out, (String) values[i], values[i + 1]);
    return out;
  }

  private static String affinity(Info info, String otherwise) {
    String own = info.attribute("taskAffinity");
    return own == null ? otherwise : own.isEmpty() ? null : own.startsWith(":") ? otherwise + own : own;
  }

  static Obj info(Vm vm, Info info, int flags) {
    ArtManifest manifest = vm.framework.manifest;
    Info target = info.target() == null ? info : manifest.component(Kind.ACTIVITY, info.target());
    if (target == null) target = info;
    String type = switch (info.kind()) {
      case APPLICATION -> "ApplicationInfo";
      case ACTIVITY, RECEIVER -> "ActivityInfo";
      case SERVICE -> "ServiceInfo";
      case PROVIDER -> "ProviderInfo";
    };
    if (info.kind() == Kind.APPLICATION) return application(vm, flags);
    Obj out = Beans.make(vm, P + type + ";", "applicationInfo", application(vm, flags), "enabled", of(vm).enabled(info) ? 1 : 0,
        "exported", info.exported() ? 1 : 0, "attributionTags", new String[0], "processName", target.process(), "descriptionRes", info.reference("description"),
        "directBootAware", target.flag("directBootAware", false) ? 1 : 0);
    item(vm, out, info, flags);
    String permission = info.attribute("permission");
    if (permission == null) permission = manifest.appInfo().attribute("permission");
    if (info.kind() != Kind.PROVIDER) Beans.set(out, "permission", permission);
    Object[] values = switch (info.kind()) {
      case ACTIVITY, RECEIVER -> new Object[]{"theme", target.theme(), "launchMode", target.launchMode(),
          "documentLaunchMode", target.number("documentLaunchMode", 0), "taskAffinity", affinity(target, affinity(manifest.appInfo(), pkg(vm))),
          "targetActivity", info.target(), "flags", activityFlags(target), "screenOrientation", target.number("screenOrientation", -1),
          "configChanges", target.configChanges() | ~target.number("recreateOnConfigChanges", 0) & 3, "softInputMode", target.number("windowSoftInputMode", 0),
          "uiOptions", target.number("uiOptions", 0), "parentActivityName", info.parentActivityName() == null
              ? target.parentActivityName() : info.parentActivityName(), "maxRecents", target.number("maxRecents", 16),
          "colorMode", target.number("colorMode", 0), "onBackInvokedCallbackEnabled", target.flag("enableOnBackInvokedCallback", false) ? 1 : 0, "persistableMode", target.number("persistableMode", 0)};
      case SERVICE -> new Object[]{"flags", (info.flag("stopWithTask", false) ? 1 : 0) | (info.flag("isolatedProcess", false) ? 2 : 0),
          "foregroundServiceType", info.number("foregroundServiceType", 0)};
      default -> new Object[]{"authority", info.attribute("authorities"),
          "readPermission", info.attribute("readPermission") == null ? permission : info.attribute("readPermission"),
          "writePermission", info.attribute("writePermission") == null ? permission : info.attribute("writePermission"),
          "grantUriPermissions", info.flag("grantUriPermissions", false) ? 1 : 0, "multiprocess", info.flag("multiprocess", false) ? 1 : 0,
          "initOrder", info.number("initOrder", 0), "isSyncable", info.flag("syncable", false) ? 1 : 0};
    };
    for (int i = 0; i < values.length; i += 2) Beans.set(out, (String) values[i], values[i + 1]);
    return out;
  }

  private static int activityFlags(Info info) {
    String[] names = {"multiprocess", "finishOnTaskLaunch", "clearTaskOnLaunch", "alwaysRetainTaskState", "stateNotNeeded",
        "excludeFromRecents", "allowTaskReparenting", "noHistory", "finishOnCloseSystemDialogs"};
    int flags = info.flag("hardwareAccelerated", true) ? 0x200 : 0;
    for (int i = 0; i < names.length; i++) if (info.flag(names[i], false)) flags |= 1 << i;
    return flags;
  }

  private static Obj resolved(Vm vm, Found found, int flags) {
    Info info = found.info;
    Obj out = Beans.make(vm, P + "ResolveInfo;", info.kind() == Kind.SERVICE ? "serviceInfo" : info.kind() == Kind.PROVIDER
            ? "providerInfo" : "activityInfo", info(vm, info, flags), "match", found.match, "resolvePackageName", null,
        "labelRes", info.reference("label"), "icon", info.reference("icon"), "nonLocalizedLabel", info.literal("label"));
    if (found.filter != null) {
      Beans.set(out, "priority", found.filter.priority);
      Beans.set(out, "isDefault", found.filter.categories.contains("android.intent.category.DEFAULT") ? 1 : 0);
      if ((flags & 0x40) != 0) { // GET_RESOLVED_FILTER
        Obj filter = vm.allocate(IntentFilters.TYPE);
        filter.data = found.filter;
        Beans.set(out, "filter", filter);
      }
    }
    return out;
  }

  private static ArrayList<Object> resolved(Vm vm, Object intent, Kind kind, int flags) {
    ArrayList<Object> out = new ArrayList<>();
    if (kind == Kind.SERVICE && vm.framework.plugins != null) vm.framework.plugins.query((Obj) intent, out);
    for (Found found : resolve(vm, (Obj) intent, kind, flags)) out.add(resolved(vm, found, flags));
    if (kind == Kind.SERVICE && out.isEmpty() && ArtWearTiles.isSystemUpdaterIntent((Obj) intent)) {
      Obj svc = Beans.make(vm, P + "ServiceInfo;", "packageName", "com.google.android.wearable.app",
          "name", "dev.apksim.TileUpdates", "exported", 1, "enabled", 1,
          "applicationInfo", Beans.make(vm, P + "ApplicationInfo;", "packageName", "com.google.android.wearable.app", "enabled", 1));
      out.add(Beans.make(vm, P + "ResolveInfo;", "serviceInfo", svc, "priority", 0, "isDefault", 1));
    }
    Component system = kind == Kind.ACTIVITY ? SystemApps.activity(vm, Intents.of(intent)) : null;
    if (system != null) out.add(Beans.make(vm, P + "ResolveInfo;", "activityInfo", SystemApps.activityInfo(vm, system), "priority", -1, "isDefault", 1));
    return out;
  }

  /** Flags as an int or as the typed objects of API 33. */
  private static int flags(Object word) {
    return word instanceof Integer i ? i : word == null ? 0 : ((Long) ((Obj) word).data).intValue();
  }

  private static Info component(Vm vm, Object name, Kind kind, int flags) {
    Component wanted = Component.of(name);
    ArtManifest manifest = vm.framework.manifest;
    Info info = manifest == null || wanted == null || !wanted.pkg().equals(pkg(vm)) ? null : manifest.component(kind, wanted.name());
    if (info == null || !of(vm).enabled(info) && (flags & DISABLED) == 0) throw missing(vm, wanted);
    return info;
  }

  private synchronized List<byte[]> certificates() {
    if (certificates == null) certificates = vm.resources.apk() == null ? List.of() : Signing.certificates(vm.resources.apk());
    return certificates;
  }

  /** Of a verified file, of a plugin's package (its certificates alone), or by default of the app itself. */
  @SuppressWarnings("unchecked")
  static Signing.Details details(Vm vm, Obj info) {
    if (info.data instanceof Signing.Details known) return known;
    if (info.data instanceof List<?> list) return new Signing.Details(2, (List<byte[]>) list, null);
    java.nio.file.Path apk = vm.resources.apk();
    return new Signing.Details(apk == null ? 0 : Signing.scheme(apk), of(vm).certificates(), null);
  }

  /** PackageManager.getVerifiedSigningInfo: checks the whole file, the app's own APK too. */
  private static Obj verified(Vm vm, String path, int atLeast) {
    java.nio.file.Path apk = vm.resources.archive(path), copy = null;
    try {
      try {
        if (apk == null) {
          copy = java.nio.file.Files.createTempFile("apksim-art-", ".apk"); // so that nothing changes it meanwhile
          try (java.io.InputStream in = vm.storage.contents(path)) {
            java.nio.file.Files.copy(in, copy, java.nio.file.StandardCopyOption.REPLACE_EXISTING);
          }
        }
        Obj info = vm.allocate(P + "SigningInfo;");
        info.data = VerifiedApk.verify(apk == null ? copy : apk, path, atLeast, ArtManifest.DEVICE_SDK);
        return info;
      } catch (java.io.IOException e) {
        throw new VerifiedApk.Refused(VerifiedApk.NO_CERTIFICATES, "Failed to collect certificates from " + path, e);
      } finally {
        if (copy != null) copy.toFile().delete();
      }
    } catch (VerifiedApk.Refused e) {
      String type = P + "SigningInfoException;";
      Obj error = vm.allocate(type);
      Errors.call(vm, type, "<init>(" + S + "Ljava/lang/Throwable;)V", error, new Object[]{e.getMessage(), e.getCause()});
      Beans.set(error, "code", e.code);
      throw new Vm.Thrown(error);
    }
  }

  static Object signatures(Vm vm, List<byte[]> all) {
    if (all == null || all.isEmpty()) return null;
    Object array = Interpreter.newArray(vm, "[" + P + "Signature;", all.size());
    for (int i = 0; i < all.size(); i++) {
      Obj signature = vm.allocate(P + "Signature;");
      signature.data = all.get(i).clone();
      Interpreter.arrayPut(vm, array, i, signature);
    }
    return array;
  }

  private List<byte[]> signers(Object name) {
    if (pkg(vm).equals(name) || Integer.valueOf(UID).equals(name)) return certificates();
    ServicePlugins plugins = vm.framework.plugins;
    if (plugins == null) return null;
    return name instanceof String pkg ? plugins.packageCertificates(pkg) : plugins.uidCertificates((int) name);
  }

  private Object signatures() {
    return signatures(vm, certificates());
  }

  private Obj describe(int flags) {
    ArtManifest manifest = vm.framework.manifest;
    Obj out = Beans.make(vm, P + "PackageInfo;", "packageName", pkg(vm), "firstInstallTime", installed, "lastUpdateTime", installed,
        "applicationInfo", application(vm, flags), "splitNames", new String[0], "splitRevisionCodes", new int[0]);
    if (manifest == null) return out;
    Beans.set(out, "versionName", manifest.versionName());
    Beans.set(out, "versionCode", manifest.versionCode());
    Beans.set(out, "longVersionCode", manifest.longVersionCode());
    list(out, "activities", Kind.ACTIVITY, "ActivityInfo", flags, 1);
    list(out, "receivers", Kind.RECEIVER, "ActivityInfo", flags, 2);
    list(out, "services", Kind.SERVICE, "ServiceInfo", flags, 4);
    list(out, "providers", Kind.PROVIDER, "ProviderInfo", flags, 8);
    if ((flags & 0x1000) != 0 && !manifest.definedPermissions().isEmpty()) {
      Object array = Interpreter.newArray(vm, "[" + P + "PermissionInfo;", manifest.definedPermissions().size());
      int index = 0;
      for (var permission : manifest.definedPermissions().entrySet()) {
        int level = permission.getValue();
        Interpreter.arrayPut(vm, array, index++, Beans.make(vm, P + "PermissionInfo;", "name", permission.getKey(),
            "packageName", pkg(vm), "protectionLevel", level, "protection", level & 15, "protectionFlags", level & ~15));
      }
      Beans.set(out, "permissions", array);
    }
    if ((flags & 0x1000) != 0 && !manifest.permissions().isEmpty()) {
      String[] names = manifest.permissions().toArray(String[]::new);
      int[] states = new int[names.length];
      for (int i = 0; i < names.length; i++) states[i] = 1 | (manifest.permissionFlags(names[i]) & 0x10000)
          | (vm.framework.context.permission(names[i]) == 0 ? 2 : 0);
      Beans.set(out, "requestedPermissions", names);
      Beans.set(out, "requestedPermissionsFlags", states);
    }
    if ((flags & 0x40) != 0) Beans.set(out, "signatures", signatures());
    if ((flags & 0x100) != 0) Beans.set(out, "gids", manifest.permissions().contains("android.permission.INTERNET") ? new int[]{3003} : new int[0]); // inet
    if ((flags & 0x08000000) != 0 && !certificates().isEmpty()) Beans.set(out, "signingInfo", vm.allocate(P + "SigningInfo;"));
    return out;
  }

  private void list(Obj out, String name, Kind kind, String type, int flags, int wanted) {
    if ((flags & wanted) == 0) return;
    List<Obj> infos = new ArrayList<>();
    for (Info info : vm.framework.manifest.components(kind))
      if (enabled(info) || (flags & DISABLED) != 0) infos.add(info(vm, info, flags));
    if (infos.isEmpty()) return;
    Object array = Interpreter.newArray(vm, "[" + P + type + ";", infos.size());
    for (int i = 0; i < infos.size(); i++) Interpreter.arrayPut(vm, array, i, infos.get(i));
    Beans.set(out, name, array);
  }

  /** The provider that answers for an authority, in this app. */
  static Info provider(Vm vm, String authority) {
    ArtManifest manifest = vm.framework.manifest;
    if (manifest == null || authority == null) return null;
    for (Info info : manifest.components(Kind.PROVIDER))
      for (String name : info.authorities()) if (name.equals(authority)) return info;
    return null;
  }

  private static Obj property(Vm vm, String name, Info info, Object raw) {
    Obj out = Beans.make(vm, P + "PackageManager$Property;", "name", name, "packageName", pkg(vm),
        "className", info.kind() == Kind.APPLICATION ? null : info.name());
    out.data = value(vm, raw);
    return out;
  }

  private static Obj property(Vm vm, String name, Object where) {
    ArtManifest manifest = vm.framework.manifest;
    Info info = null;
    if (where instanceof String pkg) info = pkg.equals(pkg(vm)) && manifest != null ? manifest.appInfo() : null;
    else {
      Component wanted = Component.of(where);
      if (manifest != null && wanted.pkg().equals(pkg(vm))) for (Kind kind : Kind.values())
        if (info == null && kind != Kind.APPLICATION) info = manifest.component(kind, wanted.name());
    }
    if (info == null || !info.properties().containsKey(name)) throw missing(vm, where instanceof String ? where : Component.of(where));
    return property(vm, name, info, info.properties().get(name));
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (owner.equals(PM)) return manager(vm, method, a);
    String type = owner.substring(P.length(), owner.length() - 1);
    switch (type) {
      case "PackageManager$PackageInfoFlags", "PackageManager$ApplicationInfoFlags", "PackageManager$ComponentInfoFlags",
           "PackageManager$ResolveInfoFlags", "PackageManager$ComponentEnabledSetting" -> {
        if (method.equals("of(J)" + owner)) {
          Obj flags = vm.allocate(owner);
          flags.data = a[0];
          return flags;
        }
        if (method.equals("getValue()J")) return self.data;
      }
      case "PackageManager$Property" -> {
        if (self == null || a.length != 0) return Platform.MISSING;
        Object value = self.data;
        return switch (method) {
          case "isBoolean()Z" -> value instanceof Boolean ? 1 : 0;
          case "getBoolean()Z" -> value instanceof Boolean b && b ? 1 : 0;
          case "isFloat()Z" -> value instanceof Float ? 1 : 0;
          case "getFloat()F" -> value instanceof Float f ? Float.floatToRawIntBits(f) : 0;
          case "isInteger()Z" -> value instanceof Integer ? 1 : 0;
          case "getInteger()I" -> value instanceof Integer i ? i : 0;
          case "isResourceId()Z" -> value instanceof ArtManifest.ResourceId ? 1 : 0;
          case "getResourceId()I" -> value instanceof ArtManifest.ResourceId r ? r.id() : 0;
          case "isString()Z" -> value instanceof String ? 1 : 0;
          case "getString()" + S -> value instanceof String ? value : null;
          default -> Platform.MISSING;
        };
      }
      case "Signature" -> { return signature(method, self, a); }
      case "VersionedPackage" -> { return versioned(method, self, a); }
      case "SharedLibraryInfo" -> {
        if (self != null && method.equals("toString()" + S)) // all are built in, without a version
          return "SharedLibraryInfo{name:" + Beans.value(self, "name", S) + ", type:builtin, version:-1"
              + (Beans.list(vm, Beans.value(self, "dependentPackages", "Ljava/util/List;")).isEmpty() ? "" : " has dependents") + "}";
      }
      case "SigningInfo" -> {
        if (self == null) return Platform.MISSING;
        Signing.Details info = details(vm, self);
        List<byte[]> certs = info.signers();
        return switch (method) {
          case "getApkContentsSigners()[" + P + "Signature;" -> signatures(vm, certs);
          case "getSigningCertificateHistory()[" + P + "Signature;" -> certs.size() > 1 ? null : signatures(vm, info.past() == null ? certs : info.past());
          case "hasMultipleSigners()Z" -> certs.size() > 1 ? 1 : 0;
          case "hasPastSigningCertificates()Z" -> info.past() == null ? 0 : 1;
          case "getSchemeVersion()I" -> info.scheme();
          case "signersMatchExactly(" + P + "SigningInfo;)Z" -> info.matches(details(vm, (Obj) java.util.Objects.requireNonNull(a[0]))) ? 1 : 0;
          case "describeContents()I" -> 0;
          case "getPublicKeys()Ljava/util/Collection;" -> {
            Object signers = signatures(vm, certs);
            List<Object> keys = new ArrayList<>();
            for (byte[] each : certs) keys.add(Signing.key(each));
            yield signers == null ? null : keys;
          }
          default -> Platform.MISSING;
        };
      }
      case "SigningInfoException" -> { return self != null && method.equals("getCode()I") ? Beans.value(self, "code", "I") : Platform.MISSING; }
      case "PackageItemInfo", "ComponentInfo", "ResolveInfo", "ApplicationInfo" -> { return loaded(vm, type, method, self, a); }
    }
    return Platform.MISSING;
  }

  private record Versioned(String name, long version) {}

  private static Object versioned(String method, Obj self, Object[] a) {
    if (method.equals("<init>(" + S + "I)V") || method.equals("<init>(" + S + "J)V")) {
      self.data = new Versioned((String) a[0], ((Number) a[1]).longValue());
      return null;
    }
    if (self == null || !(self.data instanceof Versioned own)) return Platform.MISSING;
    return switch (method) {
      case "getPackageName()" + S -> own.name;
      case "getLongVersionCode()J" -> own.version;
      case "getVersionCode()I" -> (int) own.version;
      case "hashCode()I" -> 31 * own.name.hashCode() + Long.hashCode(own.version);
      case "equals(Ljava/lang/Object;)Z" -> a[0] instanceof Obj o && own.equals(o.data) ? 1 : 0;
      case "toString()" + S -> "VersionedPackage[" + own.name + "/" + own.version + "]";
      case "describeContents()I" -> 0;
      default -> Platform.MISSING;
    };
  }

  private static final String SYSTEM = "android"; // the package that declares what is built into the system

  private static Obj versioned(Vm vm, String name, long version) {
    Obj made = vm.allocate(P + "VersionedPackage;");
    made.data = new Versioned(name, version);
    return made;
  }

  /** The system's shared libraries, each with this app if it uses it. Other packages are not looked at. */
  private static List<Object> libraries(Vm vm) {
    ArtManifest manifest = vm.framework.manifest;
    Set<String> used = manifest == null ? Set.of() : dev.apksim.SystemLibraries.used(manifest.libraries(), manifest.targetSdk());
    List<Object> out = new ArrayList<>();
    for (var library : dev.apksim.SystemLibraries.ALL) {
      List<Object> dependents = new ArrayList<>();
      if (used.contains(library.name())) dependents.add(versioned(vm, pkg(vm), manifest.longVersionCode()));
      out.add(Beans.make(vm, P + "SharedLibraryInfo;", "name", library.name(), "declaringPackage", versioned(vm, SYSTEM, 0),
          "dependentPackages", dependents));
    }
    return out;
  }

  private static Object signature(String method, Obj self, Object[] a) {
    switch (method) {
      case "<init>([B)V" -> { self.data = ((byte[]) a[0]).clone(); return null; }
      case "<init>(" + S + ")V" -> { self.data = java.util.HexFormat.of().parseHex((String) a[0]); return null; }
    }
    if (self == null || !(self.data instanceof byte[] bytes)) return Platform.MISSING;
    return switch (method) {
      case "toByteArray()[B" -> bytes.clone();
      case "toCharsString()" + S -> java.util.HexFormat.of().formatHex(bytes);
      case "toChars()[C" -> java.util.HexFormat.of().formatHex(bytes).toCharArray();
      case "hashCode()I" -> java.util.Arrays.hashCode(bytes);
      case "equals(Ljava/lang/Object;)Z" -> a[0] instanceof Obj o && o.data instanceof byte[] other && java.util.Arrays.equals(bytes, other) ? 1 : 0;
      default -> Platform.MISSING;
    };
  }

  private static final String LABEL = "loadLabel(" + PM + ")Ljava/lang/CharSequence;";
  private static final String DRAWABLE = "Landroid/graphics/drawable/Drawable;";

  private static int number(Obj item, String name) { return (int) Beans.value(item, name, "I"); }

  private static Obj part(Vm vm, Obj item) {
    for (String name : new String[]{"activityInfo", "serviceInfo", "providerInfo", "applicationInfo"})
      if (Beans.value(item, name, P) instanceof Obj part) return part;
    return item;
  }

  private static Object label(Vm vm, Obj item) {
    Object fixed = Beans.value(item, "nonLocalizedLabel", S);
    if (fixed != null) return fixed;
    if (number(item, "labelRes") != 0) return vm.resources.text(number(item, "labelRes"));
    Obj next = part(vm, item);
    if (next != item) return label(vm, next);
    Object name = Beans.value(item, "name", S);
    return name != null ? name : Beans.value(item, "packageName", S);
  }

  private static Object loaded(Vm vm, String type, String method, Obj self, Object[] a) {
    if (self == null) return Platform.MISSING;
    switch (method) {
      case LABEL -> { return label(vm, self); }
      case "loadIcon(" + PM + ")" + DRAWABLE, "loadUnbadgedIcon(" + PM + ")" + DRAWABLE, "loadLogo(" + PM + ")" + DRAWABLE,
           "loadBanner(" + PM + ")" + DRAWABLE -> {
        String field = method.startsWith("loadLogo") ? "logo" : method.startsWith("loadBanner") ? "banner" : "icon";
        for (Obj item = self; ; ) {
          if (number(item, field) != 0) return Drawables.load(vm, number(item, field));
          Obj next = part(vm, item);
          if (next == item) return field.equals("icon") ? vm.call(a[0], "getDefaultActivityIcon", "()" + DRAWABLE) : null;
          item = next;
        }
      }
      case "loadXmlMetaData(" + PM + S + ")Landroid/content/res/XmlResourceParser;" -> {
        if (!(Beans.value(self, "metaData", "L") instanceof Obj bundle)) return null;
        return Extras.of(bundle).values.get(a[1]) instanceof Integer id && id != 0 ? Layouts.Pull.open(vm, id) : null;
      }
      case "getIconResource()I" -> {
        int icon = number(self, "icon");
        return icon != 0 || type.equals("ApplicationInfo") || type.equals("PackageItemInfo") ? icon : number(part(vm, self), "icon");
      }
      case "getThemeResource()I" -> {
        int theme = number(self, "theme");
        return theme != 0 ? theme : number(part(vm, self), "theme");
      }
      case "loadDescription(" + PM + ")Ljava/lang/CharSequence;" -> {
        int id = number(self, "descriptionRes");
        return id == 0 ? null : vm.resources.text(id);
      }
      case "getBannerResource()I", "getLogoResource()I" -> {
        String field = method.startsWith("getB") ? "banner" : "logo";
        return number(self, field) != 0 ? number(self, field) : number(part(vm, self), field);
      }
      case "isVirtualPreload()Z", "isResourceOverlay()Z" -> { return 0; }
    }
    return Platform.MISSING;
  }

  private static Object manager(Vm vm, String method, Object[] a) {
    ArtManifest manifest = vm.framework.manifest;
    Packages packages = of(vm);
    int open = method.indexOf('(');
    String name = method.substring(0, open);
    int flags = a.length > 0 && method.matches(".*(I|Flags;)\\).*") ? flags(a[a.length - 1]) : 0;
    Supplier<Kind> kind = () -> switch (name) {
      case "getActivityInfo", "queryIntentActivities", "resolveActivity" -> Kind.ACTIVITY;
      case "getReceiverInfo", "queryBroadcastReceivers" -> Kind.RECEIVER;
      case "getServiceInfo", "queryIntentServices", "resolveService" -> Kind.SERVICE;
      default -> Kind.PROVIDER;
    };
    switch (name) {
      case "getActivityInfo", "getReceiverInfo", "getServiceInfo", "getProviderInfo" -> {
        if (name.equals("getServiceInfo") && vm.framework.plugins != null) {
          Obj service = vm.framework.plugins.serviceInfo(Component.of(a[0]));
          if (service != null) return service;
        }
        Component wanted = name.equals("getActivityInfo") ? Component.of(a[0]) : null;
        if (wanted != null && wanted.equals(SystemApps.PICKER)) return SystemApps.activityInfo(vm, wanted);
        return info(vm, component(vm, a[0], kind.get(), flags), flags);
      }
      case "queryIntentActivities", "queryIntentServices", "queryBroadcastReceivers", "queryIntentContentProviders" -> {
        return resolved(vm, a[0], kind.get(), flags);
      }
      case "resolveActivity", "resolveService" -> {
        List<Object> found = resolved(vm, a[0], kind.get(), flags);
        return found.isEmpty() ? null : found.get(0);
      }
      case "queryIntentActivityOptions" -> {
        List<Object> found = resolved(vm, a[2], Kind.ACTIVITY, flags);
        List<?> specifics = a[1] == null ? List.of() : a[1] instanceof Object[] array ? java.util.Arrays.asList(array) : Beans.list(vm, a[1]);
        int first = 0;
        for (int i = 0; i < specifics.size(); i++) { // what answers each of these comes first, and once
          List<Object> one = specifics.get(i) == null ? List.of() : resolved(vm, specifics.get(i), Kind.ACTIVITY, flags);
          if (one.isEmpty()) continue;
          Object activity = Beans.value(part(vm, (Obj) one.get(0)), "name", S);
          found.subList(first, found.size()).removeIf(item -> activity.equals(Beans.value(part(vm, (Obj) item), "name", S)));
          Beans.set((Obj) one.get(0), "specificIndex", i);
          found.add(first++, one.get(0));
        }
        found.removeIf(item -> a[0] != null && Beans.value(part(vm, (Obj) item), "name", S).equals(Component.of(a[0]).name()));
        return found;
      }
      case "resolveContentProvider" -> {
        Info info = provider(vm, (String) a[0]);
        if (info == null) return SystemApps.providerInfo(vm, (String) a[0]);
        return !packages.enabled(info) && (flags & DISABLED) == 0 ? null : info(vm, info, flags);
      }
      case "queryContentProviders" -> {
        List<Object> found = new ArrayList<>();
        if (manifest != null) for (Info info : manifest.components(Kind.PROVIDER))
          if (packages.enabled(info) && (a[0] == null || a[0].equals(info.process()))) found.add(info(vm, info, flags));
        return found;
      }
      case "getApplicationInfo" -> {
        if (pkg(vm).equals(a[0])) return application(vm, flags);
        if (WEBVIEW.equals(a[0])) return webView(vm, true);
        Obj app = SystemApps.application(vm, (String) a[0]);
        if (app == null && vm.framework.peers != null) app = vm.framework.peers.describe((String) a[0], true);
        if (app == null && vm.framework.plugins != null) app = vm.framework.plugins.packageInfo((String) a[0], true, flags);
        if (app == null) throw missing(vm, a[0]);
        return app;
      }
      case "getPackageInfo" -> {
        String wanted = a[0] instanceof Obj versioned ? (String) vm.call(versioned, "getPackageName", "()" + S) : (String) a[0];
        if (pkg(vm).equals(wanted)) return packages.describe(flags);
        if (WEBVIEW.equals(wanted)) return webView(vm, false);
        Obj info = SystemApps.pkg(vm, wanted);
        if (info == null && vm.framework.peers != null) info = vm.framework.peers.describe(wanted, false);
        if (info == null && vm.framework.plugins != null) info = vm.framework.plugins.packageInfo(wanted, false, flags);
        if (info == null) throw missing(vm, wanted);
        return info;
      }
      case "getInstalledPackages", "getInstalledApplications" -> {
        boolean app = name.equals("getInstalledApplications");
        ArrayList<Object> result = new ArrayList<>();
        result.add(app ? application(vm, flags) : packages.describe(flags));
        if (!WEBVIEW.equals(pkg(vm))) result.add(webView(vm, app));
        SystemApps.installed(vm, result, app);
        if (vm.framework.peers != null) vm.framework.peers.installed(result, app);
        if (vm.framework.plugins != null) vm.framework.plugins.installed(result, app, flags);
        return result;
      }
      case "getPackageGids" -> {
        Object info = vm.call(vm.allocate(PM), "getPackageInfo", "(" + S + "I)" + P + "PackageInfo;", a[0], 0x100); // GET_GIDS
        Object gids = Beans.value((Obj) info, "gids", "[I");
        return gids == null ? new int[0] : gids;
      }
      case "getSharedLibraries" -> { return libraries(vm); }
      case "getDeclaredSharedLibraries" -> {
        if (vm.framework.context.permission(dev.apksim.SystemLibraries.PERMISSION) != 0)
          throw new Vm.Thrown(new SecurityException(dev.apksim.SystemLibraries.refusal(UID)));
        return SYSTEM.equals(java.util.Objects.requireNonNull(a[0], "packageName cannot be null")) ? libraries(vm) : new ArrayList<>();
      }
      case "getPackagesHoldingPermissions" -> { return new ArrayList<>(List.of(packages.describe(flags))); }
      case "getInstalledModules" -> { return new ArrayList<>(); }
      case "getPackageUid" -> {
        if (pkg(vm).equals(a[0])) return UID;
        if (WEBVIEW.equals(a[0])) return WEBVIEW_UID;
        if (SystemApps.uid((String) a[0]) != null) return SystemApps.uid((String) a[0]);
        Integer pluginUid = vm.framework.plugins == null ? null : vm.framework.plugins.packageUid((String) a[0]);
        if (pluginUid != null) return pluginUid;
        throw missing(vm, a[0]);
      }
      case "getProperty" -> { return property(vm, (String) a[0], a[1]); }
      case "queryApplicationProperty", "queryActivityProperty", "queryServiceProperty", "queryReceiverProperty", "queryProviderProperty" -> {
        List<Object> found = new ArrayList<>();
        Collection<Info> infos = manifest == null ? List.of() : switch (name) {
          case "queryApplicationProperty" -> List.of(manifest.appInfo());
          case "queryActivityProperty" -> manifest.components(Kind.ACTIVITY);
          case "queryServiceProperty" -> manifest.components(Kind.SERVICE);
          case "queryReceiverProperty" -> manifest.components(Kind.RECEIVER);
          default -> manifest.components(Kind.PROVIDER);
        };
        for (Info info : infos)
          if (info.properties().containsKey(a[0])) found.add(property(vm, (String) a[0], info, info.properties().get(a[0])));
        return found;
      }
    }
    switch (method) {
      case "hasSystemFeature(" + S + ")Z", "hasSystemFeature(" + S + "I)Z" -> {
        // Every declared FeatureInfo has version zero.
        return (a.length == 1 || (int) a[1] <= 0) && hasFeature(vm, (String) a[0]) ? 1 : 0;
      }
      case "getSystemAvailableFeatures()[" + P + "FeatureInfo;" -> {
        List<String> names = features(vm).stream().sorted().toList();
        Object array = Interpreter.newArray(vm, "[" + P + "FeatureInfo;", names.size());
        for (int i = 0; i < names.size(); i++)
          Interpreter.arrayPut(vm, array, i, Beans.make(vm, P + "FeatureInfo;", "name", names.get(i)));
        return array;
      }
      case "getSystemSharedLibraryNames()[" + S -> { return dev.apksim.SystemLibraries.names(); }
      case "getLaunchIntentForPackage(" + S + ")" + Intents.TYPE, "getLeanbackLaunchIntentForPackage(" + S + ")" + Intents.TYPE -> {
        String category = "android.intent.category." + (name.contains("Leanback") ? "LEANBACK_LAUNCHER" : "LAUNCHER");
        if (manifest == null || !pkg(vm).equals(a[0])) return null;
        Intents wanted = new Intents();
        wanted.action = "android.intent.action.MAIN";
        wanted.categories = new java.util.LinkedHashSet<>(Set.of(category));
        List<Found> found = resolve(vm, Intents.peer(wanted), Kind.ACTIVITY, 0);
        if (found.isEmpty()) return null;
        Obj launch = Intents.launcher(found.get(0).info.name(), pkg(vm));
        Intents.of(launch).categories = wanted.categories;
        return launch;
      }
      case "getLaunchIntentSenderForPackage(" + S + ")Landroid/content/IntentSender;" -> { return Platform.MISSING; }
      case "getComponentEnabledSetting(" + Component.TYPE + ")I" -> { return packages.enabled.getOrDefault(packages.own(a[0]).name(), 0); } // 0 too for a class the manifest lacks
      case "setComponentEnabledSetting(" + Component.TYPE + "II)V" -> {
        String target = packages.known(a[0]);
        int state = (int) a[1];
        if (state < 0 || state > 4) throw new Vm.Thrown(new IllegalArgumentException("Invalid new component state: " + state));
        if (state == 0) packages.enabled.remove(target);
        else packages.enabled.put(target, state);
        return null;
      }
      case "getApplicationEnabledSetting(" + S + ")I" -> {
        if (!pkg(vm).equals(a[0])) throw new Vm.Thrown(new IllegalArgumentException("Unknown package: " + a[0]));
        return packages.enabled.getOrDefault(pkg(vm), 0);
      }
      case "getApplicationLabel(" + P + "ApplicationInfo;)Ljava/lang/CharSequence;" -> { return label(vm, (Obj) a[0]); }
      case "getApplicationIcon(" + P + "ApplicationInfo;)" + DRAWABLE -> { return vm.call(a[0], "loadIcon", "(" + PM + ")" + DRAWABLE, vm.allocate(PM)); }
      case "getApplicationIcon(" + S + ")" + DRAWABLE -> {
        Object app = pkg(vm).equals(a[0]) ? application(vm, 0) : vm.call(vm.allocate(PM), "getApplicationInfo", "(" + S + "I)" + P + "ApplicationInfo;", a[0], 0);
        return vm.call(app, "loadIcon", "(" + PM + ")" + DRAWABLE, vm.allocate(PM));
      }
      case "getDefaultActivityIcon()" + DRAWABLE -> { return Drawables.load(vm, 0x01080093); } // sym_def_app_icon
      case "getActivityIcon(" + Component.TYPE + ")" + DRAWABLE -> {
        return vm.call(info(vm, component(vm, a[0], Kind.ACTIVITY, 0), 0), "loadIcon", "(" + PM + ")" + DRAWABLE, vm.allocate(PM));
      }
      case "getText(" + S + "I" + P + "ApplicationInfo;)Ljava/lang/CharSequence;" -> { return pkg(vm).equals(a[0]) ? vm.resources.text((int) a[1]) : null; }
      case "getDrawable(" + S + "I" + P + "ApplicationInfo;)" + DRAWABLE -> { return pkg(vm).equals(a[0]) ? Drawables.load(vm, (int) a[1]) : null; }
      case "getXml(" + S + "I" + P + "ApplicationInfo;)Landroid/content/res/XmlResourceParser;" -> { return pkg(vm).equals(a[0]) ? Layouts.Pull.open(vm, (int) a[1]) : null; }
      case "getResourcesForApplication(" + S + ")Landroid/content/res/Resources;" -> {
        if (!pkg(vm).equals(a[0])) throw missing(vm, a[0]);
        return vm.framework.context.instance("Landroid/content/res/Resources;");
      }
      case "getResourcesForApplication(" + P + "ApplicationInfo;)Landroid/content/res/Resources;" -> {
        Object wanted = Beans.value((Obj) a[0], "packageName", S);
        if (!pkg(vm).equals(wanted)) throw missing(vm, wanted);
        return vm.framework.context.instance("Landroid/content/res/Resources;");
      }
      case "getPackagesForUid(I)[" + S -> {
        if ((int) a[0] == UID) return new String[]{pkg(vm)};
        if ((int) a[0] == WEBVIEW_UID) return new String[]{WEBVIEW};
        if (SystemApps.owner((int) a[0]) != null) return new String[]{SystemApps.owner((int) a[0])};
        return vm.framework.plugins == null ? null : vm.framework.plugins.packagesForUid((int) a[0]);
      }
      case "getNameForUid(I)" + S -> {
        if ((int) a[0] == UID) return pkg(vm);
        if ((int) a[0] == WEBVIEW_UID) return WEBVIEW;
        if (SystemApps.owner((int) a[0]) != null) return SystemApps.owner((int) a[0]);
        String[] names = vm.framework.plugins == null ? null : vm.framework.plugins.packagesForUid((int) a[0]);
        return names != null && names.length > 0 ? names[0] : null;
      }
      case "checkPermission(" + S + S + ")I" -> { return pkg(vm).equals(a[1]) ? vm.framework.context.permission((String) a[0]) : -1; }
      case "checkSignatures(" + S + S + ")I", "checkSignatures(II)I" -> {
        List<byte[]> c1 = packages.signers(a[0]), c2 = packages.signers(a[1]);
        if (c1 == null || c2 == null) return -4;
        if (c1.isEmpty() && c2.isEmpty()) return 1;
        if (c1.isEmpty()) return -1;
        if (c2.isEmpty()) return -2;
        if (c1.size() != c2.size()) return -3;
        for (byte[] signer : c1) if (c2.stream().noneMatch(other -> java.util.Arrays.equals(signer, other))) return -3;
        return 0;
      }
      case "getVerifiedSigningInfo(" + S + "I)" + P + "SigningInfo;" -> {
        return VerifiedApk.available() ? verified(vm, java.util.Objects.requireNonNull((String) a[0]), (int) a[1]) : Platform.MISSING;
      }
      case "hasSigningCertificate(" + S + "[BI)Z", "hasSigningCertificate(I[BI)Z" -> {
        int input = (int) a[2];
        if (input != 0 && input != 1) throw new Vm.Thrown(new IllegalArgumentException("Unknown certificate type " + input));
        List<byte[]> certs = packages.signers(a[0]);
        if (certs == null) return 0;
        for (byte[] certificate : certs) {
          byte[] held = certificate;
          if (input == 1) {
            try { held = java.security.MessageDigest.getInstance("SHA-256").digest(certificate); }
            catch (java.security.NoSuchAlgorithmException e) { throw new IllegalStateException(e); }
          }
          if (java.util.Arrays.equals(held, (byte[]) a[1])) return 1;
        }
        return 0;
      }
      case "getInstallerPackageName(" + S + ")" + S -> {
        if (!pkg(vm).equals(a[0])) throw new Vm.Thrown(new IllegalArgumentException("Unknown package: " + a[0]));
        return null; // opened from a local file, by no store
      }
      case "getInstallSourceInfo(" + S + ")" + P + "InstallSourceInfo;" -> {
        if (!pkg(vm).equals(a[0])) throw missing(vm, a[0]);
        return Beans.make(vm, P + "InstallSourceInfo;", "initiatingPackageName", "com.android.shell", "packageSource", 1); // as adb install leaves it
      }
      case "getPreferredActivities(" + LIST + LIST + S + ")I" -> { return 0; }
      case "isInstantApp()Z", "isInstantApp(" + S + ")Z", "isSafeMode()Z", "canRequestPackageInstalls()Z", "isDeviceUpgrading()Z",
           "isPackageSuspended()Z", "isDefaultApplicationIcon(" + DRAWABLE + ")Z" -> { return 0; }
      case "isAutoRevokeWhitelisted()Z", "isAutoRevokeWhitelisted(" + S + ")Z" -> { return 0; }
      case "getPermissionInfo(" + S + "I)" + P + "PermissionInfo;" -> {
        Integer level = Permissions.level((String) a[0]);
        boolean own = level == null;
        if (own && manifest != null) level = manifest.definedPermissions().get(a[0]);
        if (level == null) throw missing(vm, a[0]);
        return Beans.make(vm, P + "PermissionInfo;", "name", a[0], "packageName", own ? pkg(vm) : "android",
            "protectionLevel", level, "protection", level & 15, "protectionFlags", level & ~15,
            "group", !own && (level & 15) == Permissions.DANGEROUS ? "android.permission-group.UNDEFINED" : null);
      }
      case "getBackgroundPermissionOptionLabel()Ljava/lang/CharSequence;" -> { return "Allow all the time"; }
    }
    return Platform.MISSING;
  }

  private Component own(Object peer) {
    Component target = Component.of(peer);
    if (!target.pkg().equals(pkg(vm))) throw new Vm.Thrown(new SecurityException("Attempt to change component state of another package"));
    return target;
  }

  private String known(Object peer) {
    Component target = own(peer);
    if (vm.framework.manifest != null) for (Kind kind : Kind.values())
      if (kind != Kind.APPLICATION && vm.framework.manifest.component(kind, target.name()) != null) return target.name();
    throw new Vm.Thrown(new IllegalArgumentException("Component class " + target.name() + " does not exist in " + target.pkg()));
  }
}
