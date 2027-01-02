package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.Set;

/** android.content.Context: where each of its calls is answered. */
final class Contexts {
  static final String TYPE = "Landroid/content/Context;", WRAPPER = "Landroid/content/ContextWrapper;", THEMED = "Landroid/view/ContextThemeWrapper;";
  private static final String S = "Ljava/lang/String;", INTENT = Intents.TYPE;

  // What a wrapper answers from its own state. Everything else goes to a base the app made itself.
  private static final Set<String> OWN = Set.of("getTheme", "setTheme", "getThemeResId", "getBaseContext", "attachBaseContext", "getApplicationContext");

  private static final String KEY = "@resources", RES = "Landroid/content/res/Resources;";

  /** The class loader of a context for a plugin's package. */
  static final String LOADER = "@loader";

  private Contexts() {}

  // A display context knows its display but, unlike a window or activity, is not a UI context.
  private enum Visual { NONE, DISPLAY, UI }
  private static final String VISUAL = "@visual";

  private static Visual visual(Obj context) {
    for (Obj at = context; at != null; at = at.data instanceof Obj base ? base : null) {
      if (at.data instanceof Screen || at.data instanceof Dialogs) return Visual.UI;
      if (at.fields != null && at.fields.get(VISUAL) instanceof Visual kind) return kind;
    }
    return Visual.NONE;
  }

  static boolean ui(Obj context) { return visual(context) == Visual.UI; }
  static boolean configured(Obj context) { return ui(context) || own(context) != null; }

  private static Obj make(Vm vm, Visual kind) {
    Obj made = vm.allocate(TYPE);
    if (kind != Visual.NONE) Beans.set(made, VISUAL, kind);
    return made;
  }

  static Obj activityBase(Vm vm) { return make(vm, Visual.UI); }
  private static void inherit(Obj self, Obj made) {
    Obj loader = loader(self);
    if (loader != null) Beans.set(made, LOADER, loader);
  }

  /** The plugin's class loader of a context, or of what it wraps. Null for the app's. */
  static Obj loader(Obj context) {
    for (Obj at = context; at != null; at = at.data instanceof Obj base ? base : null)
      if (at.fields != null && at.fields.get(LOADER) instanceof Obj loader) return loader;
    return null;
  }

  static Obj derived(Vm vm, Obj base) { return make(vm, visual(base)); }

  /** The resources of a context: its own for another configuration, or those of what it wraps. Null is the app's. */
  private static Obj own(Obj context) {
    for (Obj at = context; at != null; at = at.data instanceof Obj base ? base : null)
      if (at.fields != null && at.fields.get(KEY) instanceof Obj resources) return resources;
    return null;
  }

  static Obj resources(Vm vm, Obj context) {
    Obj own = own(context);
    return own != null ? own : vm.framework.context.instance(RES);
  }

  // The calls that Android answers with what getResources returns. Asking an app's context during any other would
  // make its resources too early: AppCompat refuses another configuration once they have been asked for.
  private static final Set<String> READS = Set.of("getDrawable", "getColor", "getColorStateList", "getString", "getText", "getTheme", "obtainStyledAttributes", "getAssets");

  /** Runs with a context's resources in force: for the calls of a view or a dialog that take a resource's ID. */
  static <T> T within(Vm vm, Obj context, java.util.function.Supplier<T> body) {
    if (!vm.resources.scoped || context == null) return body.get();
    Resources.Scope scope = scope(vm, context, "getText");
    if (scope == null && !vm.resources.entered()) return body.get();
    Resources.Entered before = scope == null ? vm.resources.enterOwn() : vm.resources.enter(scope);
    try { return body.get(); } finally { vm.resources.leave(before); }
  }

  /** The other configuration a call of this name on this object is about, or null. */
  static Resources.Scope scope(Vm vm, Obj self, String name) {
    if (self.data instanceof Resources.Scope scope) return scope;
    if (self.data instanceof Resources.Assets set) return vm.resources.scope(set);
    if (self.data instanceof Themes theme) return theme.scope;
    if (self.data instanceof Layouts inflater) return inflater.context == null ? null : scope(vm, inflater.context, name.startsWith("<") ? name : "getTheme");
    Resources.Scope given = READS.contains(name) ? overridden(vm, self, name) : null;
    if (given != null) return given;
    Obj own = own(self);
    return own != null && own.data instanceof Resources.Scope scope ? scope : null;
  }

  private static final String GET = "()Landroid/content/res/Resources;";
  private static final ThreadLocal<Obj> ASKED = new ThreadLocal<>();

  /** The resources that an app's own context class answers with, whose getDrawable and the like are about them too. */
  private static Resources.Scope overridden(Vm vm, Obj self, String name) {
    try { return ask(vm, self); } catch (Vm.Thrown e) {
      if (!name.equals("getTheme")) throw e;
      return null; // still being constructed
    }
  }

  private static Resources.Scope ask(Vm vm, Obj self) {
    for (Obj at = self; at != null && at != ASKED.get(); at = at.data instanceof Obj base ? base : null) {
      if (Vm.platform(at.type) || !vm.hasMethod(at, "getResources", GET) || !vm.isInstance(at, TYPE)) continue;
      Obj before = ASKED.get();
      ASKED.set(at);
      try {
        return vm.call(at, "getResources", GET) instanceof Obj r && r.data instanceof Resources.Scope scope ? scope : null;
      } finally { if (before == null) ASKED.remove(); else ASKED.set(before); }
    }
    return null;
  }

  /** Of an object without a scope: whether this call reads the app's own resources, also while others are in force. */
  static boolean host(Vm vm, Obj self, String name) {
    return self.data instanceof Themes || self.data instanceof Layouts || self.type.equals(Themes.ARRAY) || self.type.equals(Resources.ASSETS)
        || vm.isInstance(self, RES) || READS.contains(name) && vm.isInstance(self, TYPE);
  }

  /** A plain wrapper answers with its base's theme, which stays the base's. */
  static boolean owns(Obj self, String name, Obj theme) {
    return name.equals("newTheme") || self.fields != null && self.fields.get(Themes.KEY) == theme;
  }

  /** A theme or an array read from it keeps the configuration it came from. */
  static void keep(Obj made, Resources.Scope scope) {
    Obj resources = new Obj(RES);
    resources.data = scope;
    if (made.data instanceof Themes theme) theme.scope = scope;
    synchronized (made) {
      if (made.fields == null) made.fields = java.util.Collections.synchronizedMap(new java.util.HashMap<>());
      made.fields.put(KEY, resources);
    }
  }

  private static void configure(Vm vm, Obj context, Obj base, Obj delta) {
    Obj from = own(base);
    keep(context, (Resources.Scope) vm.resources.scoped(Configs.of(vm).overlay(from == null ? null : ((Resources.Scope) from.data).config(), delta),
        from == null ? null : ((Resources.Scope) from.data).set()).data);
  }

  /** A wrapper around a context the app wrote passes each call on, so that the app's overrides are seen. */
  static Object wrapped(Vm vm, String method, Obj self, Object[] a) {
    Obj base = self.data instanceof Obj o ? o : self.data instanceof Screen screen ? screen.base : null;
    if (base == null || Vm.platform(base.type)) return Platform.MISSING;
    int open = method.indexOf('(');
    String name = method.substring(0, open);
    if (method.equals("getSystemService(" + S + ")Ljava/lang/Object;") && "layout_inflater".equals(a[0]) && vm.isInstance(self, THEMED)) return Platform.MISSING; // of its own theme
    if (OWN.contains(name) || !vm.isInstance(base, TYPE) || !vm.hasMethod(base, name, method.substring(open))) return Platform.MISSING;
    return vm.call(base, name, method.substring(open), a);
  }

  private static Object wrapper(Vm vm, String method, Obj self, Object[] a) {
    if (!(self.data instanceof Screen)) switch (method) {
      case "<init>(" + TYPE + ")V" -> { self.data = a[0]; return null; }
      case "<init>(" + TYPE + "I)V", "<init>(" + TYPE + Themes.THEME + ")V" -> {
        self.data = a[0];
        Obj theme = (Obj) vm.call(self, "getTheme", "()" + Themes.THEME);
        Object from = a[1] instanceof Obj given ? given : a[0] == null ? null : vm.call(a[0], "getTheme", "()" + Themes.THEME);
        if (from != null) vm.call(theme, "setTo", "(" + Themes.THEME + ")V", from);
        if (a[1] instanceof Integer style) Themes.set(self, style);
        return null;
      }
      case "attachBaseContext(" + TYPE + ")V" -> {
        if (self.data != null) throw new Vm.Thrown(new IllegalStateException("Base context already set"));
        self.data = a[0];
        return null;
      }
      case "getBaseContext()" + TYPE -> { return self.data; }
      case "setTheme(I)V" -> { Themes.set(self, (int) a[0]); return null; }
      case "getThemeResId()I" -> { return Themes.style(vm, self); }
      case "getResources()Landroid/content/res/Resources;" -> { if (self.data instanceof Obj base) return vm.call(base, "getResources", "()Landroid/content/res/Resources;"); }
    }
    return method.startsWith("<init>") ? Platform.MISSING : wrapped(vm, method, self, a);
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (self == null) return Platform.MISSING;
    if (owner.equals(THEMED) || owner.equals(WRAPPER)) return wrapper(vm, method, self, a);
    String name = method.substring(0, method.indexOf('('));
    AndroidContext context = vm.framework.context;
    switch (name) {
      case "startActivity", "startActivities", "startIntentSender" -> { return Launches.context(vm, method, self, a); }
      case "startService", "startForegroundService", "stopService", "bindService", "bindServiceAsUser", "unbindService" -> { return Services.context(vm, method, a); }
      case "registerReceiver", "unregisterReceiver", "sendBroadcast", "sendOrderedBroadcast", "sendStickyBroadcast", "removeStickyBroadcast",
           "sendBroadcastWithMultiplePermissions" -> { return Broadcasts.context(vm, method, self, a); }
      case "bindIsolatedService" -> { return Platform.MISSING; }
      // The app holds every grant over its own content, and there is nobody else to give one to.
      case "grantUriPermission", "revokeUriPermission" -> { return null; }
      case "checkUriPermission", "checkCallingUriPermission", "checkCallingOrSelfUriPermission" -> {
        String authority = GuestUri.of(a[0]).authority();
        if (SystemApps.PICKED.equals(authority)) return ((int) a[a.length - 1] & 2) == 0 ? 0 : -1; // the Mac's files are only read
        return Packages.provider(vm, authority) != null || SystemApps.providerInfo(vm, authority) != null ? 0 : -1;
      }
    }
    switch (method) {
      case "getWallpaper()Landroid/graphics/drawable/Drawable;", "peekWallpaper()Landroid/graphics/drawable/Drawable;",
           "getWallpaperDesiredMinimumHeight()I", "getWallpaperDesiredMinimumWidth()I",
           "setWallpaper(Landroid/graphics/Bitmap;)V", "setWallpaper(Ljava/io/InputStream;)V", "clearWallpaper()V" -> {
        return Wallpaper.context(vm, method, a);
      }
      case "getSystemService(" + S + ")Ljava/lang/Object;", "getSystemService(Ljava/lang/Class;)Ljava/lang/Object;" -> {
        if (a[0] == null) return null;
        String type = a[0] instanceof Vm.Type wanted ? wanted.descriptor() : Answers.service((String) a[0]);
        if (Configs.WINDOW.equals(type)) StrictModes.context(vm, self, true, "WindowManager");
        if ("layout_inflater".equals(a[0]) || "Landroid/view/LayoutInflater;".equals(type)) return Platform.MISSING; // one per context: Layouts
        if (Configs.WINDOW.equals(type) && self.data instanceof Screen screen) return screen.window.localWindowManager();
        if ("Lcom/google/wear/services/tiles/TilesManager;".equals(type) && vm.framework.profile.watch() && vm.framework.plugins != null)
          return vm.framework.plugins.tilesManager();
        if (type == null || Answers.service(Answers.serviceName(type)) == null) return null;
        // The service name is known even on a device that lacks the optional hardware.
        String feature = switch (type) {
          case Connectivity.AWARE -> "android.hardware.wifi.aware";
          case Connectivity.RTT -> "android.hardware.wifi.rtt";
          case Telephony.EUICC -> "android.hardware.telephony.euicc";
          case Telephony.IMS -> "android.hardware.telephony.ims";
          default -> null;
        };
        return feature == null || Packages.hasFeature(vm, feature) ? context.instance(type) : null;
      }
      case "getSystemServiceName(Ljava/lang/Class;)" + S -> { return Answers.serviceName(((Vm.Type) a[0]).descriptor()); }
      case "getPackageManager()" + Packages.PM -> { return context.instance(Packages.PM); }
      case "getApplicationInfo()Landroid/content/pm/ApplicationInfo;" -> { return Packages.application(vm, 0x80); }
      case "getPackageName()" + S, "getOpPackageName()" + S, "getBasePackageName()" + S -> { return context.pkg; }
      case "enforceCallingOrSelfPermission(" + S + S + ")V", "enforceCallingPermission(" + S + S + ")V" -> {
        if (context.permission((String) a[0]) != 0) throw new Vm.Thrown(new SecurityException(a[1] + ": " + vm.framework.context.pkg + " requires " + a[0]));
        return null;
      }
      case "checkCallingPermission(" + S + ")I" -> { return context.permission((String) a[0]); }
      case "getDisplay()" + Configs.DISPLAY -> {
        if (visual(self) == Visual.NONE) throw new Vm.Thrown(new UnsupportedOperationException("Tried to obtain display from a Context not associated with one. Only visual Contexts (such as "
            + "Activity or one created with Context#createWindowContext) or ones created with Context#createDisplayContext are associated with displays. Other types of Contexts are typically related "
            + "to background entities and may return an arbitrary display."));
        return context.instance(Configs.DISPLAY);
      }
      case "getDisplayNoVerify()" + Configs.DISPLAY -> { return context.instance(Configs.DISPLAY); }
      case "getDeviceId()I" -> { return 0; } // the default device, there are no virtual ones
      case "registerDeviceIdChangeListener(Ljava/util/concurrent/Executor;Ljava/util/function/IntConsumer;)V",
           "unregisterDeviceIdChangeListener(Ljava/util/function/IntConsumer;)V" -> { return null; } // so it never changes
      case "isUiContext()Z" -> { return ui(self) ? 1 : 0; }
      case "isConfigurationContext()Z" -> { return configured(self) ? 1 : 0; }
      case "getResources()" + RES -> { return resources(vm, self); }
      case "createConfigurationContext(" + Configs.CONFIG + ")" + TYPE -> {
        Obj made = derived(vm, self);
        inherit(self, made);
        configure(vm, made, self, (Obj) java.util.Objects.requireNonNull(a[0]));
        Themes.set(made, vm.framework.manifest == null || vm.framework.manifest.appInfo() == null ? 0 : vm.framework.manifest.appInfo().theme());
        return made;
      }
      case "applyOverrideConfiguration(" + Configs.CONFIG + ")V" -> {
        if (self.fields != null && self.fields.get(KEY) != null) throw new Vm.Thrown(new IllegalStateException("Override configuration has already been set"));
        configure(vm, self, self, (Obj) a[0]);
        return null;
      }
      case "createDeviceProtectedStorageContext()" + TYPE, "createAttributionContext(" + S + ")" + TYPE, "createDeviceContext(I)" + TYPE,
           "createWindowContext(Landroid/view/Display;ILandroid/os/Bundle;)" + TYPE,
           "createDisplayContext(Landroid/view/Display;)" + TYPE, "createWindowContext(ILandroid/os/Bundle;)" + TYPE -> {
        // One user, one display and one storage area: the same files and resources behind another object.
        Obj made = switch (name) {
          case "createWindowContext" -> make(vm, Visual.UI);
          case "createDisplayContext" -> {
            if (a[0] == null) throw new Vm.Thrown(new IllegalArgumentException("display must not be null"));
            yield make(vm, Visual.DISPLAY);
          }
          default -> derived(vm, self);
        };
        inherit(self, made);
        if (name.equals("createWindowContext")) Beans.set(made, "@windowType", a[a.length - 2]);
        Themes.set(made, vm.framework.manifest == null || vm.framework.manifest.appInfo() == null ? 0 : vm.framework.manifest.appInfo().theme());
        return made;
      }
    }
    return Platform.MISSING;
  }
}
