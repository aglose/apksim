package dev.apksim.art;

import dev.apksim.ArtManifest;
import dev.apksim.PlatformPackage;
import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile.FieldRef;
import java.io.FileNotFoundException;
import java.util.*;

/**
 * Device facts for one offline guest. No host identity, package catalogue, persistent preferences,
 * network or hardware is exposed. Each launch starts with one freshly installed package.
 */
final class AndroidContext {
  private static final String MIME = "Landroid/webkit/MimeTypeMap;";
  private static final String ATTRIBUTION = "Landroid/content/AttributionSource;";
  private static final String DM = "Landroid/hardware/display/DisplayManager;";
  private static final String WM = "Landroid/view/WindowManager;";
  private static final String METRICS = "Landroid/view/WindowMetrics;";
  private static final String DISPLAY = "Landroid/view/Display;";
  private static final String CONFIG = "Landroid/content/res/Configuration;";
  private static final String VM_POLICY = "Landroid/os/StrictMode$VmPolicy;";
  volatile Obj vmPolicy;
  private static final String POLICY = "Landroid/os/StrictMode$ThreadPolicy;";
  private static final String AUTOFILL = "Landroid/view/autofill/AutofillManager;";
  private static final String UI = "Landroid/app/UiModeManager;";
  private static final String PREFERENCES = "Landroid/content/SharedPreferences;";
  private static final String EDITOR = "Landroid/content/SharedPreferences$Editor;";
  private static final String ACCESSIBILITY = "Landroid/view/accessibility/AccessibilityManager;";
  private static final int UID = Processes.UID;
  private final Vm vm;
  DeviceIdentity identity = DeviceIdentity.DEFAULT;
  Map<String, Object> buildFields = Map.of();
  Map<String, String> buildProperties = Map.of();
  final GuestContent content = new GuestContent();
  final String pkg;
  final Permissions permissions;
  private final Map<String, Obj> objects = new HashMap<>();
  final Set<Object> accessibilityListeners = Collections.synchronizedSet(Collections.newSetFromMap(new IdentityHashMap<>()));
  private final Set<Object> explorationListeners = Collections.synchronizedSet(Collections.newSetFromMap(new IdentityHashMap<>()));
  private final Map<String, Obj> preferences = Collections.synchronizedMap(new HashMap<>());
  private final Set<Object> displayListeners = Collections.synchronizedSet(Collections.newSetFromMap(new IdentityHashMap<>()));
  // Guest I/O has no disk penalties. Preserve policy identity across nested allow/restore calls.
  private final ThreadLocal<Obj> threadPolicy = ThreadLocal.withInitial(() -> new Obj(POLICY));
  volatile int nightMode = 1;
  int nextSpanId; // ClickableSpan.sIdCounter belongs to the guest process

  Obj descriptor(int number) {
    Descriptors.Fd fd = Descriptors.of(vm).get(number);
    return fd == null ? null : fd.file;
  }

  AndroidContext(Vm vm, String pkg) {
    this.vm = vm;
    this.pkg = pkg;
    permissions = new Permissions(vm);
  }



  private static final String CONTEXT_ONLY = "(Landroid/content/Context;)V";

  synchronized Obj instance(String descriptor) {
    Obj known = objects.get(descriptor);
    if (known != null) return known;
    if (descriptor.equals(SensorControls.MANAGER)) {
      known = vm.construct("Landroid/hardware/SystemSensorManager;");
      objects.put(descriptor, known);
      return known;
    }
    if (descriptor.equals("Landroid/hardware/lights/LightsManager;")) {
      // Use a framework context for the privileged device-light service, independent of
      // the app's ContextWrapper overrides and the unprivileged input-device manager.
      known = vm.construct("Landroid/hardware/lights/SystemLightsManager;", CONTEXT_ONLY, vm.allocate(Contexts.TYPE));
      objects.put(descriptor, known);
      return known;
    }
    objects.put(descriptor, known = vm.allocate(SystemManagers.implementation(descriptor)));
    if (Kit.has(descriptor) && known.type.equals(descriptor)) { // DEX code, made with the application or with nothing
      if (vm.definition(descriptor).methods.containsKey(vm.key("<init>", CONTEXT_ONLY)))
        vm.call(known, "<init>", CONTEXT_ONLY, vm.framework.app != null ? vm.framework.app : vm.allocate("Landroid/content/Context;"));
      else vm.call(known, "<init>", "()V");
    }
    return known;
  }

  static void put(Vm vm, FieldRef f, Object receiver, Object value) {
    if (receiver instanceof Obj hosted && Hosts.put(hosted, f.name(), value)) return;
    if (SpanTypes.field(f, receiver)) {
      if (receiver == null) vm.framework.context.nextSpanId = (int) value;
      else Beans.set((Obj) receiver, f.name(), value);
      return;
    }
    if (Platform.put(f, receiver, value)) return;
    if (receiver instanceof Obj o && DataFields.handles(f.owner())) { DataFields.put(f, o, value); return; }
    if (receiver instanceof Obj o && (Geometry.handles(f.owner()) || f.owner().equals(Themes.VALUE) || f.owner().equals(Loopers.MESSAGE) || f.owner().equals(Processes.MEMORY)
        )) {
      if (o.fields == null) o.fields = new HashMap<>();
      o.fields.put(f.name(), value);
      return;
    }
    if (receiver instanceof Obj o && vm.framework.gaps.covers(f)) { vm.framework.gaps.put(f, o, value); return; }
    throw new UnsupportedOperationException("Android field write " + f);
  }

  static Object field(Vm vm, FieldRef f, Object receiver) {
    if (receiver == null && (f.owner().equals("Landroid/os/Build;") || f.owner().equals("Landroid/os/Build$VERSION;"))) {
      AndroidContext context = vm.framework.context;
      String name = f.owner().equals("Landroid/os/Build;") ? f.name() : "VERSION." + f.name();
      if (name.equals("SERIAL") && context.identity.serial() != null) return context.identity.serial();
      Object override = context.buildFields.get(name);
      if (override != null) return override;
    }
    Object own = Hosts.get(f.owner(), receiver instanceof Obj o ? o : null, f.name());
    if (own != Hosts.NONE) return own;
    if (receiver == null && f.type().equals("Landroid/util/Property;") && f.owner().equals("Landroid/view/View;"))
      return vm.framework.animators.property(f.name());
    if (receiver == null && f.owner().equals("Landroid/widget/GridLayout;") && f.type().equals(GridBox.ALIGN))
      return vm.framework.graphics.constant(GridBox.ALIGN, f.name());
    if (receiver == null && f.owner().equals("Landroid/text/util/Linkify;") && f.type().startsWith("Landroid/text/util/Linkify$"))
      return vm.callStatic("Lcom/android/internal/LinkFilters;", f.name(), "()" + f.type());
    if (SpanTypes.field(f, receiver))
      return receiver == null ? vm.framework.context.nextSpanId : Beans.value((Obj) receiver, f.name(), f.type());
    Object known = Platform.field(vm, f, receiver);
    if (known != Platform.MISSING) return known;
    if ((f.owner().equals(Framework.BASE_STATE) || f.owner().equals(Framework.ABS_STATE)) && f.name().equals("EMPTY_STATE"))
      return vm.framework.context.instance(Framework.ABS_STATE);
    if (f.owner().equals(WindowEdges.WINDOW) && f.name().equals("CONSUMED")) {
      Obj empty = vm.framework.context.instance(WindowEdges.WINDOW);
      empty.data = 7;
      return empty;
    }
    if (f.owner().equals(WindowEdges.EDGES)) {
      if (f.name().equals("NONE")) return WindowEdges.edges(0, 0, 0, 0);
      if (receiver instanceof Obj o && o.fields != null && o.fields.containsKey(f.name())) return o.fields.get(f.name());
    }
    if (receiver instanceof Obj o && (Geometry.handles(f.owner()) || f.owner().equals(Themes.VALUE) || f.owner().equals(Loopers.MESSAGE) || f.owner().equals(Processes.MEMORY)))
      return o.fields == null ? Vm.zero(f.type()) : o.fields.getOrDefault(f.name(), Vm.zero(f.type()));
    if (receiver instanceof Obj o && DataFields.handles(f.owner())) return DataFields.get(f, o);
    if (receiver == null && (f.owner().equals(TextLayouts.DIRECTIONS) || f.owner().equals("Landroid/text/TextUtils$TruncateAt;") || f.owner().equals("Landroid/text/Layout$Alignment;") || f.owner().equals("Landroid/widget/ImageView$ScaleType;") || f.owner().startsWith("Landroid/graphics/") && f.type().equals(f.owner())
        || f.owner().equals("Landroid/view/ViewOutlineProvider;") && f.type().equals(f.owner())
        ))
      return vm.framework.graphics.constant(f.type(), f.name());
    AndroidContext context = vm.framework.context;
    if (f.type().equals(Extras.URI_TYPE) && f.owner().startsWith(GuestContent.MEDIA))
      return context.content.uri(f.owner(), f.name());
    boolean tv = vm.framework.tv;
    if (receiver == null && f.owner().equals(GuestUri.TYPE) && f.name().equals("EMPTY")) return GuestUri.peer(GuestUri.EMPTY);
    return switch (f.owner() + "." + f.name()) {
      case Packages.PM + ".TRUST_ALL" -> PackageCalls.TRUST_ALL;
      case Packages.PM + ".TRUST_NONE" -> PackageCalls.TRUST_NONE;
      case "Landroid/os/Environment;.DIRECTORY_DCIM" -> "DCIM";
      case "Landroid/os/Environment;.DIRECTORY_DOWNLOADS" -> "Download";
      case "Landroid/os/Environment;.DIRECTORY_PICTURES" -> "Pictures";
      case "Landroid/os/Environment;.DIRECTORY_MOVIES" -> "Movies";
      case "Landroid/os/Environment;.DIRECTORY_MUSIC" -> "Music";
      case "Landroid/os/Environment;.DIRECTORY_DOCUMENTS" -> "Documents";
      case "Landroid/os/Environment;.DIRECTORY_ALARMS" -> "Alarms";
      case "Landroid/os/Environment;.DIRECTORY_AUDIOBOOKS" -> "Audiobooks";
      case "Landroid/os/Environment;.DIRECTORY_NOTIFICATIONS" -> "Notifications";
      case "Landroid/os/Environment;.DIRECTORY_PODCASTS" -> "Podcasts";
      case "Landroid/os/Environment;.DIRECTORY_RECORDINGS" -> "Recordings";
      case "Landroid/os/Environment;.DIRECTORY_RINGTONES" -> "Ringtones";
      case "Landroid/os/Environment;.DIRECTORY_SCREENSHOTS" -> "Screenshots";
      case VM_POLICY + ".LAX", POLICY + ".LAX" -> vm.allocate(f.type());
      case "Landroid/util/StateSet;.WILD_CARD" -> new int[0];
      case "Landroid/util/StateSet;.NOTHING" -> new int[]{0};
      case "Landroid/os/Build;.SUPPORTED_ABIS", "Landroid/os/Build;.SUPPORTED_64_BIT_ABIS" -> new String[]{vm.natives.abi()};
      case "Landroid/os/Build;.SUPPORTED_32_BIT_ABIS" -> new String[0];
      case "Landroid/os/Build;.CPU_ABI" -> vm.natives.abi();
      case "Landroid/os/Build;.CPU_ABI2" -> "";
      case "Landroid/os/Build;.MODEL" -> tv ? "apksim TV" : "apksim Phone";
      case "Landroid/os/Build;.FINGERPRINT" -> "apksim/standalone/generic:17/ART/1:user/test-keys";
      case "Landroid/os/Build;.HARDWARE", "Landroid/os/Build;.BOARD", "Landroid/os/Build;.DEVICE", "Landroid/os/Build;.PRODUCT" -> "generic";
      case "Landroid/os/Build;.ID", "Landroid/os/Build;.DISPLAY" -> "ART";
      case "Landroid/os/Build;.BOOTLOADER", "Landroid/os/Build;.RADIO", "Landroid/os/Build;.SOC_MANUFACTURER",
          "Landroid/os/Build;.SOC_MODEL", "Landroid/os/Build;.SKU", "Landroid/os/Build;.ODM_SKU" -> "unknown";
      case "Landroid/os/Build;.HOST" -> "localhost";
      case "Landroid/os/Build;.USER" -> "android-build";
      case "Landroid/os/Build;.TIME" -> 1_700_000_000_000L;
      case "Landroid/os/Build;.TAGS" -> "test-keys";
      case "Landroid/os/Build;.TYPE" -> "user";
      case "Landroid/provider/Settings$System;.DEFAULT_NOTIFICATION_URI" -> GuestUri.parse("content://settings/system/notification_sound");
      case "Landroid/provider/Settings$System;.DEFAULT_RINGTONE_URI" -> GuestUri.parse("content://settings/system/ringtone");
      case "Landroid/provider/Settings$System;.DEFAULT_ALARM_ALERT_URI" -> GuestUri.parse("content://settings/system/alarm_alert");
      case "Landroid/provider/Settings$System;.CONTENT_URI" -> GuestUri.parse("content://settings/system");
      case "Landroid/provider/Settings$Secure;.CONTENT_URI" -> GuestUri.parse("content://settings/secure");
      case "Landroid/provider/Settings$Global;.CONTENT_URI" -> GuestUri.parse("content://settings/global");
      case "Landroid/os/Build;.SERIAL" -> "unknown";
      case "Landroid/os/Build;.MANUFACTURER", "Landroid/os/Build;.BRAND" -> "apksim";
      case "Landroid/os/Build$VERSION;.RELEASE" -> "17";
      case "Landroid/os/Build$VERSION;.SDK_INT" -> dev.apksim.ArtManifest.DEVICE_SDK;
      case "Landroid/os/Build$VERSION;.SDK" -> "37";
      case "Landroid/os/Build$VERSION;.PREVIEW_SDK_INT", "Landroid/os/Build$VERSION;.MEDIA_PERFORMANCE_CLASS" -> 0;
      case "Landroid/os/Build$VERSION;.CODENAME" -> "REL";
      case "Landroid/os/Build$VERSION;.RELEASE_OR_CODENAME", "Landroid/os/Build$VERSION;.RELEASE_OR_PREVIEW_DISPLAY" -> "17";
      case "Landroid/os/Build$VERSION;.BASE_OS" -> "";
      case "Landroid/os/Build$VERSION;.INCREMENTAL" -> "1";
      case "Landroid/os/Build$VERSION;.SECURITY_PATCH" -> "2026-06-01";
      case "Landroid/os/Build$VERSION;.SDK_INT_FULL" -> dev.apksim.ArtManifest.DEVICE_SDK * 100_000;
      case "Landroid/content/pm/ConfigurationInfo;.reqTouchScreen" -> tv ? 1 : 3;
      case "Landroid/content/pm/ConfigurationInfo;.reqNavigation" -> tv ? 2 : 1;
      default -> {
        if (receiver instanceof Obj o && vm.framework.gaps.covers(f)) yield vm.framework.gaps.field(f, o);
        throw new UnsupportedOperationException("Android field " + f);
      }
    };
  }

  /** 0 for a permission the app holds, or -1. */
  int permission(String name) { return permissions.check(name); }

  static final String NOTIFY = "android.permission.POST_NOTIFICATIONS";
  static final String MANAGE_MEDIA = "android.permission.MANAGE_MEDIA";
  static final String MANAGE_FILES = "android.permission.MANAGE_EXTERNAL_STORAGE";

  /** The app's name, as a phone's questions give it. */
  String label() {
    Obj manager = instance("Landroid/content/pm/PackageManager;");
    return Framework.text(vm.call(manager, "getApplicationLabel", "(Landroid/content/pm/ApplicationInfo;)Ljava/lang/CharSequence;", vm.call(instance("Landroid/content/Context;"), "getApplicationInfo", "()Landroid/content/pm/ApplicationInfo;")));
  }

  void specialAccess(String permission, boolean allow) {
    if (!MANAGE_FILES.equals(permission) && !MANAGE_MEDIA.equals(permission)) throw new IllegalArgumentException(permission);
    permissions.special(permission, allow);
  }

  boolean declared(String name) { return permissions.declared(name); }

  boolean preferenceFiles;

  private static final class PreferenceFile {
    String path;
    final List<java.lang.ref.WeakReference<Object>> listeners = new ArrayList<>();
    final Map<String, Object> values = new HashMap<>();
  }

  private static final class Edit {
    final Obj preferences;
    final Map<String, Object> changes = new HashMap<>();
    boolean clear;
    Edit(Obj preferences) { this.preferences = preferences; }
  }

  String packageName() { return pkg; }
  String sourceDir() { return "/data/app/" + pkg + "/base.apk"; }

  private Obj preferences(String name) {
    return preferences.computeIfAbsent(name, key -> {
      Obj prefs = vm.allocate(PREFERENCES);
      PreferenceFile file = new PreferenceFile();
      if (preferenceFiles) {
        file.path = PreferenceFiles.path(pkg, key);
        PreferenceFiles.load(vm.storage, file.path, file.values);
      }
      prefs.data = file;
      return prefs;
    });
  }

  /** Materialize in-memory preferences only when the guest actually restarts. */
  synchronized void savePreferences() throws java.io.IOException {
    synchronized (preferences) {
      for (var entry : preferences.entrySet()) {
        PreferenceFile file = (PreferenceFile) entry.getValue().data;
        if (file.path == null && !PreferenceFiles.save(vm.storage, PreferenceFiles.path(pkg, entry.getKey()), file.values))
          throw new java.io.IOException("could not save guest preferences for restart");
      }
    }
  }

  private int commit(Edit edit) {
    PreferenceFile file = (PreferenceFile) edit.preferences.data;
    int saved = 1;
    List<String> changed = new ArrayList<>();
    List<Object> listeners = new ArrayList<>();
    synchronized (this) {
      if (edit.clear && !file.values.isEmpty()) {
        file.values.clear();
        changed.add(null);
      }
      edit.changes.forEach((key, value) -> {
        Object old = value == null ? file.values.remove(key) : file.values.put(key, value);
        if (!Objects.equals(old, value)) changed.add(key);
      });
      edit.clear = false;
      edit.changes.clear();
      if (changed.isEmpty()) return 1;
      if (file.path != null && !PreferenceFiles.save(vm.storage, file.path, file.values)) saved = 0;
      for (var ref : file.listeners) {
        Object listener = ref.get();
        if (listener != null) listeners.add(listener);
      }
    }
    if (listeners.isEmpty()) return saved;
    Runnable notify = () -> {
      for (String key : changed) for (Object listener : listeners)
        vm.call(listener, "onSharedPreferenceChanged", "(" + PREFERENCES + "Ljava/lang/String;)V", edit.preferences, key);
    };
    if (vm.threads.current() == vm.threads.main()) notify.run();
    else vm.framework.loopers.postMain(notify);
    return saved;
  }

  private synchronized Object preference(Obj self, String method, Object[] a) {
    if (self.data instanceof PreferenceFile file) {
      switch (method) {
        case "registerOnSharedPreferenceChangeListener(Landroid/content/SharedPreferences$OnSharedPreferenceChangeListener;)V",
             "unregisterOnSharedPreferenceChangeListener(Landroid/content/SharedPreferences$OnSharedPreferenceChangeListener;)V" -> {
          file.listeners.removeIf(ref -> ref.get() == null || ref.get() == a[0]);
          if (method.startsWith("register")) file.listeners.add(new java.lang.ref.WeakReference<>(a[0]));
          return null;
        }
        case "getAll()Ljava/util/Map;" -> {
          Map<String, Object> copy = new HashMap<>();
          file.values.forEach((key, value) -> copy.put(key, value instanceof Set<?> set ? new HashSet<>(set) : value));
          return copy;
        }
        case "getStringSet(Ljava/lang/String;Ljava/util/Set;)Ljava/util/Set;" -> {
          Object value = file.values.get(a[0]);
          if (value == null) return a[1];
          if (!(value instanceof Set<?> set)) throw new Vm.Thrown(new ClassCastException("expected string set"));
          return new HashSet<>(set);
        }
        case "contains(Ljava/lang/String;)Z" -> { return file.values.containsKey(a[0]) ? 1 : 0; }
        case "getFloat(Ljava/lang/String;F)F" -> {
          Object value = file.values.get(a[0]);
          if (value == null) return a[1];
          if (!(value instanceof Float number)) throw new Vm.Thrown(new ClassCastException("expected float"));
          return Float.floatToRawIntBits(number);
        }
        case "getString(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;", "getBoolean(Ljava/lang/String;Z)Z",
             "getInt(Ljava/lang/String;I)I", "getLong(Ljava/lang/String;J)J" -> {
          Object value = file.values.get(a[0]);
          if (value == null) return a[1];
          if (!(switch (method.substring(3, method.indexOf('('))) {
            case "Boolean" -> value instanceof Boolean;
            case "String" -> value instanceof String;
            case "Int" -> value instanceof Integer;
            default -> value instanceof Long;
          })) throw new Vm.Thrown(new ClassCastException(method));

          if (value instanceof Boolean bit) return bit ? 1 : 0;
          return value;
        }
        case "edit()Landroid/content/SharedPreferences$Editor;" -> {
          Obj editor = vm.allocate(EDITOR);
          editor.data = new Edit(self);
          return editor;
        }
      }
    } else if (self.data instanceof Edit edit) {
      switch (method) {
        case "putFloat(Ljava/lang/String;F)" + EDITOR -> edit.changes.put((String) a[0], Float.intBitsToFloat((int) a[1]));
        case "putStringSet(Ljava/lang/String;Ljava/util/Set;)" + EDITOR -> {
          Set<String> values = null;
          if (a[1] != null) {
            values = new HashSet<>();
            Object iter = vm.call(a[1], "iterator", "()Ljava/util/Iterator;");
            while ((int) vm.call(iter, "hasNext", "()Z") != 0)
              values.add((String) vm.call(iter, "next", "()Ljava/lang/Object;"));
          }
          edit.changes.put((String) a[0], values);
        }
        case "remove(Ljava/lang/String;)" + EDITOR -> edit.changes.put((String) a[0], null);
        case "clear()" + EDITOR -> edit.clear = true;
        case "putString(Ljava/lang/String;Ljava/lang/String;)" + EDITOR, "putInt(Ljava/lang/String;I)" + EDITOR,
             "putLong(Ljava/lang/String;J)" + EDITOR, "putBoolean(Ljava/lang/String;Z)" + EDITOR ->
            edit.changes.put((String) a[0], method.startsWith("putBoolean") ? (int) a[1] != 0 : a[1]);
        default -> throw new UnsupportedOperationException(EDITOR + "." + method);
      }
      return self;
    }
    throw new UnsupportedOperationException(PREFERENCES + "." + method);
  }

  Object invoke(String owner, String method, Obj self, Object[] a) {
    if (owner.equals(GuestContent.OBSERVER) || owner.equals(GuestContent.RESOLVER) || owner.startsWith(GuestContent.MEDIA))
      return content.invoke(vm, owner, method, self, a);
    if (owner.equals("Landroid/os/CountDownTimer;")) return Countdown.invoke(vm, self, method, a);
    if (owner.equals(EDITOR) && (method.equals("commit()Z") || method.equals("apply()V"))) return commit((Edit) self.data);
    if (owner.equals(PREFERENCES) || owner.equals(EDITOR)) return preference(self, method, a);
    if (self != null && vm.isInstance(self, "Landroid/content/Context;")) {
      if (Database.contextMethod(method)) return Database.context(vm, method, a);
      if (GuestFiles.contextMethod(method)) return vm.storage.context(method, a);
      switch (method) {
        case "getClassLoader()Ljava/lang/ClassLoader;" -> {
          Obj loader = vm.framework.guestPlugins == null ? null : Contexts.loader(self);
          return loader != null ? loader : vm.loaders.app();
        }
        case "getMainExecutor()Ljava/util/concurrent/Executor;" -> { return vm.framework.loopers.mainExecutor(); }
        case "getMainLooper()Landroid/os/Looper;" -> { return vm.framework.loopers.mainLooper(); }
        case "getAttributionSource()" + ATTRIBUTION -> { return instance(ATTRIBUTION); }
        case "getAttributionTag()Ljava/lang/String;" -> { return null; }
        case "isRestricted()Z", "isDeviceProtectedStorage()Z" -> { return 0; }
        case "getWindowManager()" + Configs.WINDOW -> { return instance(Configs.WINDOW); }
        case "createPackageContext(Ljava/lang/String;I)Landroid/content/Context;" -> {
          // For the system itself ContextImpl gives a copy of the caller's own, name and all.
          if (List.of(pkg, PlatformPackage.NAME, "system").contains(a[0])) return Contexts.derived(vm, self);
          // Of a plugin's package only its classes are to be had: the context has the app's name, files and resources.
          Obj loader = vm.framework.guestPlugins == null ? null : vm.framework.guestPlugins.loader((String) a[0]);
          if (loader == null) throw new Vm.Thrown(vm.allocate("Landroid/content/pm/PackageManager$NameNotFoundException;"));
          Obj other = Contexts.derived(vm, self);
          Beans.set(other, Contexts.LOADER, loader);
          return other;
        }
        case "getContentResolver()Landroid/content/ContentResolver;" -> { return instance("Landroid/content/ContentResolver;"); }
        case "shouldShowRequestPermissionRationale(Ljava/lang/String;)Z" -> {
          return permissions.rationale((String) a[0]) ? 1 : 0;
        }
        case "checkPermission(Ljava/lang/String;II)I" -> {
          return (int) a[2] == UID ? permission((String) a[0]) : -1;
        }
        case "checkCallingOrSelfPermission(Ljava/lang/String;)I", "checkSelfPermission(Ljava/lang/String;)I" -> { return permission((String) a[0]); }
        case "getSharedPreferences(Ljava/lang/String;I)Landroid/content/SharedPreferences;" -> {
          return preferences((String) a[0]);
        }
        case "deleteSharedPreferences(Ljava/lang/String;)Z" -> {
          String key = (String) a[0];
          preferences.remove(key);
          if (!preferenceFiles) return 1;
          String path = PreferenceFiles.path(pkg, key);
          vm.storage.remove(path + ".bak");
          return !vm.storage.present(path) || vm.storage.remove(path) ? 1 : 0;
        }
        case "getPackageCodePath()Ljava/lang/String;", "getPackageResourcePath()Ljava/lang/String;" -> { return sourceDir(); }
      }
    }
    switch (owner + "." + method) {
      case "Landroid/os/StrictMode;.noteSlowCall(Ljava/lang/String;)V" -> { return null; } // only a policy's own log line
      case "Landroid/os/StrictMode;.allowThreadDiskWrites()" + POLICY,
           "Landroid/os/StrictMode;.allowThreadDiskReads()" + POLICY,
           "Landroid/os/StrictMode;.getThreadPolicy()" + POLICY -> { return threadPolicy.get(); }
      case "Landroid/os/StrictMode;.setThreadPolicy(" + POLICY + ")V" -> {
        if (a[0] == null) throw new Vm.Thrown(new NullPointerException("policy"));
        threadPolicy.set((Obj) a[0]);
        return null;
      }
      case "Landroid/os/StrictMode;.getVmPolicy()" + VM_POLICY -> { return vmPolicy != null ? vmPolicy : instance(VM_POLICY); }
      case "Landroid/content/Intent$ShortcutIconResource;.fromContext(Landroid/content/Context;I)Landroid/content/Intent$ShortcutIconResource;" ->
          { return Beans.make(vm, "Landroid/content/Intent$ShortcutIconResource;", "packageName", vm.call(a[0], "getPackageName", "()Ljava/lang/String;"), "resourceName", vm.resources.name((int) a[1], "getResourceName")); }
      case "Landroid/os/StrictMode;.setVmPolicy(" + VM_POLICY + ")V" -> { vmPolicy = (Obj) Objects.requireNonNull(a[0]); return null; }
      case ATTRIBUTION + ".getPackageName()Ljava/lang/String;" -> { return pkg; }
      case ATTRIBUTION + ".getUid()I" -> { return UID; }
      case ATTRIBUTION + ".getPid()I" -> { return (int) ProcessHandle.current().pid(); }
      case ATTRIBUTION + ".getAttributionTag()Ljava/lang/String;", ATTRIBUTION + ".getNext()" + ATTRIBUTION -> { return null; }
      // The framework manager exists even with no autofill provider. Never retain
      // guest values or invoke callbacks for a session that cannot start.
      case AUTOFILL + ".isEnabled()Z", AUTOFILL + ".isAutofillSupported()Z",
           AUTOFILL + ".hasEnabledAutofillServices()Z" -> { return 0; }
      case AUTOFILL + ".getAutofillServiceComponentName()Landroid/content/ComponentName;",
           AUTOFILL + ".setUserData(Landroid/service/autofill/UserData;)V", // only the selected autofill service can supply data
           AUTOFILL + ".commit()V", AUTOFILL + ".cancel()V",
           AUTOFILL + ".registerCallback(Landroid/view/autofill/AutofillManager$AutofillCallback;)V",
           AUTOFILL + ".unregisterCallback(Landroid/view/autofill/AutofillManager$AutofillCallback;)V",
           AUTOFILL + ".requestAutofill(Landroid/view/View;)V",
           AUTOFILL + ".requestAutofill(Landroid/view/View;ILandroid/graphics/Rect;)V",
           AUTOFILL + ".notifyViewEntered(Landroid/view/View;)V",
           AUTOFILL + ".notifyViewEntered(Landroid/view/View;ILandroid/graphics/Rect;)V",
           AUTOFILL + ".notifyViewExited(Landroid/view/View;)V",
           AUTOFILL + ".notifyViewExited(Landroid/view/View;I)V",
           AUTOFILL + ".notifyValueChanged(Landroid/view/View;)V",
           AUTOFILL + ".notifyValueChanged(Landroid/view/View;ILandroid/view/autofill/AutofillValue;)V",
           AUTOFILL + ".notifyViewVisibilityChanged(Landroid/view/View;Z)V",
           AUTOFILL + ".notifyViewVisibilityChanged(Landroid/view/View;IZ)V" -> { return null; }
      case MIME + ".getFileExtensionFromUrl(Ljava/lang/String;)Ljava/lang/String;" -> { return GuestUri.extension((String) a[0]); }
      case MIME + ".getSingleton()" + MIME -> { return instance(MIME); }
      case MIME + ".getMimeTypeFromExtension(Ljava/lang/String;)Ljava/lang/String;",
           MIME + ".hasExtension(Ljava/lang/String;)Z" -> {
        String type = a[0] == null ? null : Mimes.type((String) a[0]);
        if (method.startsWith("has")) return type == null ? 0 : 1;
        return type;
      }
      case MIME + ".getExtensionFromMimeType(Ljava/lang/String;)Ljava/lang/String;",
           MIME + ".hasMimeType(Ljava/lang/String;)Z" -> {
        String type = (String) a[0];
        String extension = type == null ? null : Mimes.extension(type);
        if (method.startsWith("has")) return extension == null ? 0 : 1;
        return extension;
      }
      case "Landroid/os/Build;.getRadioVersion()Ljava/lang/String;" -> { return buildFields.get("RADIO"); }
      case "Landroid/os/Build;.getFingerprintedPartitions()Ljava/util/List;" -> {
        String fp = String.valueOf(buildFields.getOrDefault("FINGERPRINT", "apksim/standalone/generic:17/ART/1:user/test-keys"));
        long time = (long) buildFields.getOrDefault("TIME", 1_700_000_000_000L);
        java.util.List<Obj> list = new java.util.ArrayList<>(3);
        for (String part : new String[]{"system", "vendor", "product"}) {
          list.add(Beans.make(vm, "Landroid/os/Build$Partition;", "name", part, "fingerprint", fp, "timeMillis", time));
        }
        return list;
      }
      case "Landroid/os/Build;.getSerial()Ljava/lang/String;" -> {
        if (identity.serial() != null) return identity.serial();
        throw new Vm.Thrown(new SecurityException("no privileged phone state permission"));
      }
      case "Landroid/view/inspector/WindowInspector;.getGlobalWindowViews()Ljava/util/List;" -> {
        var views = new java.util.ArrayList<Obj>();
        for (Win window : vm.framework.windows.all) if (!window.removed) views.add(window.root.peer);
        return views;
      }
      case "Landroid/app/Application;.getProcessName()Ljava/lang/String;" -> { return Processes.name(vm); }
      // No platform tracing service is active on the standalone device.
      case "Landroid/os/ext/SdkExtensions;.getExtensionVersion(I)I" -> {
        if ((int) a[0] < 30) throw new Vm.Thrown(new IllegalArgumentException("Invalid extension ID"));
        return 0; // No Mainline extension modules installed.
      }
      case ACCESSIBILITY + ".interrupt()V", ACCESSIBILITY + ".sendAccessibilityEvent(Landroid/view/accessibility/AccessibilityEvent;)V" -> {
        if (!LateTrees.of(vm).on()) throw new Vm.Thrown(new IllegalStateException("Accessibility off. Did you forget to check that?"));
        return null; // no service listens: commands read the tree instead
      }
      case ACCESSIBILITY + ".isEnabled()Z" -> { return LateTrees.of(vm).on() ? 1 : 0; }
      // No accessibility service asks for longer timeouts.
      case ACCESSIBILITY + ".getRecommendedTimeoutMillis(II)I" -> { return a[0]; }
      case ACCESSIBILITY + ".addAccessibilityStateChangeListener(Landroid/view/accessibility/AccessibilityManager$AccessibilityStateChangeListener;)Z" -> {
        return accessibilityListeners.add(a[0]) ? 1 : 0;
      }
      case ACCESSIBILITY + ".removeAccessibilityStateChangeListener(Landroid/view/accessibility/AccessibilityManager$AccessibilityStateChangeListener;)Z" -> {
        return accessibilityListeners.remove(a[0]) ? 1 : 0;
      }
      case ACCESSIBILITY + ".addTouchExplorationStateChangeListener(Landroid/view/accessibility/AccessibilityManager$TouchExplorationStateChangeListener;)Z" -> {
        return explorationListeners.add(a[0]) ? 1 : 0;
      }
      case ACCESSIBILITY + ".removeTouchExplorationStateChangeListener(Landroid/view/accessibility/AccessibilityManager$TouchExplorationStateChangeListener;)Z" -> {
        return explorationListeners.remove(a[0]) ? 1 : 0;
      }
      case "Landroid/media/RingtoneManager;.getDefaultUri(I)Landroid/net/Uri;" -> {
        int type = (int) a[0];
        String setting = (type & 1) != 0 ? "ringtone" : (type & 2) != 0 ? "notification_sound"
            : (type & 4) != 0 ? "alarm_alert" : null;
        return setting == null ? null : GuestUri.parse("content://settings/system/" + setting);
      }
      case "Landroid/media/RingtoneManager;.getRingtone(Landroid/content/Context;Landroid/net/Uri;)Landroid/media/Ringtone;" -> {
        if (a[1] == null) return null;
        Obj result = vm.allocate("Landroid/media/Ringtone;");
        result.data = ((Obj) a[1]).data;
        return result;
      }
      case "Landroid/media/Ringtone;.getTitle(Landroid/content/Context;)Ljava/lang/String;" -> {
        var uri = (GuestUri) self.data;
        return switch (uri.toString()) {
          case "content://settings/system/alarm_alert" -> "Default alarm sound";
          case "content://settings/system/notification_sound" -> "Default notification sound";
          case "content://settings/system/ringtone" -> "Default ringtone";
          default -> uri.path() == null ? "" : uri.path().substring(uri.path().lastIndexOf('/') + 1);
        };
      }
      case "Landroid/text/format/DateFormat;.getDateFormat(Landroid/content/Context;)Ljava/text/DateFormat;" -> {
        return java.text.DateFormat.getDateInstance(java.text.DateFormat.SHORT, vm.resources.locale());
      }
      case "Landroid/text/format/DateFormat;.getMediumDateFormat(Landroid/content/Context;)Ljava/text/DateFormat;" -> {
        return java.text.DateFormat.getDateInstance(java.text.DateFormat.MEDIUM, vm.resources.locale());
      }
      case "Landroid/text/format/DateFormat;.getLongDateFormat(Landroid/content/Context;)Ljava/text/DateFormat;" -> {
        return java.text.DateFormat.getDateInstance(java.text.DateFormat.LONG, vm.resources.locale());
      }
      case "Landroid/text/format/DateFormat;.getTimeFormat(Landroid/content/Context;)Ljava/text/DateFormat;" -> {
        return java.text.DateFormat.getTimeInstance(java.text.DateFormat.SHORT, vm.resources.locale());
      }
      case "Landroid/text/format/DateFormat;.is24HourFormat(Landroid/content/Context;)Z" -> {
        var format = java.text.DateFormat.getTimeInstance(java.text.DateFormat.SHORT, vm.resources.locale());
        return format instanceof java.text.SimpleDateFormat f && f.toPattern().matches(".*[Hk].*") ? 1 : 0;
      }
      case "Landroid/os/Environment;.isExternalStorageManager()Z" -> { return permission(MANAGE_FILES) == 0 ? 1 : 0; }
      case "Landroid/os/Environment;.isExternalStorageLegacy()Z",
           "Landroid/os/Environment;.isExternalStorageRemovable()Z" -> { return 0; }
      case "Landroid/os/Environment;.isExternalStorageEmulated()Z" -> { return 1; }
      case "Landroid/os/Environment;.getExternalStorageState()Ljava/lang/String;" -> { return "mounted"; }
      case "Landroid/os/Environment;.getExternalStoragePublicDirectory(Ljava/lang/String;)Ljava/io/File;" -> {
        return vm.storage.file("/storage/emulated/0/" + Objects.requireNonNull(a[0]));
      }
      case "Landroid/os/Environment;.getExternalStorageDirectory()Ljava/io/File;" -> {
        return vm.storage.file("/storage/emulated/0");
      }
      case "Landroid/app/usage/NetworkStatsManager;.querySummaryForDevice(ILjava/lang/String;JJ)Landroid/app/usage/NetworkStats$Bucket;",
           "Landroid/app/usage/NetworkStatsManager;.querySummaryForUser(ILjava/lang/String;JJ)Landroid/app/usage/NetworkStats$Bucket;" -> {
        return vm.allocate("Landroid/app/usage/NetworkStats$Bucket;");
      }
      case "Landroid/app/usage/NetworkStatsManager;.querySummary(ILjava/lang/String;JJ)Landroid/app/usage/NetworkStats;",
           "Landroid/app/usage/NetworkStatsManager;.queryDetails(ILjava/lang/String;JJ)Landroid/app/usage/NetworkStats;",
           "Landroid/app/usage/NetworkStatsManager;.queryDetailsForUid(ILjava/lang/String;JJI)Landroid/app/usage/NetworkStats;",
           "Landroid/app/usage/NetworkStatsManager;.queryDetailsForUidTag(ILjava/lang/String;JJII)Landroid/app/usage/NetworkStats;",
           "Landroid/app/usage/NetworkStatsManager;.queryDetailsForUidTagState(ILjava/lang/String;JJIII)Landroid/app/usage/NetworkStats;" -> {
        return vm.allocate("Landroid/app/usage/NetworkStats;");
      }
      case "Landroid/app/usage/NetworkStats;.hasNextBucket()Z",
           "Landroid/app/usage/NetworkStats;.getNextBucket(Landroid/app/usage/NetworkStats$Bucket;)Z" -> { return 0; }
      case "Landroid/app/usage/NetworkStats;.close()V" -> { return null; }
      case "Landroid/app/usage/NetworkStats$Bucket;.getRxBytes()J",
           "Landroid/app/usage/NetworkStats$Bucket;.getTxBytes()J",
           "Landroid/app/usage/NetworkStats$Bucket;.getRxPackets()J",
           "Landroid/app/usage/NetworkStats$Bucket;.getTxPackets()J",
           "Landroid/app/usage/NetworkStats$Bucket;.getStartTimeStamp()J",
           "Landroid/app/usage/NetworkStats$Bucket;.getEndTimeStamp()J" -> { return 0L; }
      case "Landroid/app/usage/NetworkStats$Bucket;.getUid()I",
           "Landroid/app/usage/NetworkStats$Bucket;.getTag()I",
           "Landroid/app/usage/NetworkStats$Bucket;.getState()I",
           "Landroid/app/usage/NetworkStats$Bucket;.getMetered()I",
           "Landroid/app/usage/NetworkStats$Bucket;.getRoaming()I",
           "Landroid/app/usage/NetworkStats$Bucket;.getDefaultNetworkStatus()I" -> { return 0; }
    }
    throw new UnsupportedOperationException(owner + "." + method);
  }
}
