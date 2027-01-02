package dev.apksim;

import java.util.*;

/** What the binary manifest declares, for the standalone engine. No Android PackageManager on this class path. */
public final class ArtManifest implements Axml.Visitor {
  public enum Kind { APPLICATION, ACTIVITY, SERVICE, RECEIVER, PROVIDER }

  /** A resource that a <meta-data> or <property> value names, read when the app asks. */
  public record Reference(int id) {}
  /** What android:resource of a <property> names: the id itself is the value. */
  public record ResourceId(int id) {}

  private String pkg, application, launcher, leanback, versionName;
  private String instrumentation, instrumentationTarget;
  public String instrumentation() { return instrumentation; }
  public String instrumentationTarget() { return instrumentationTarget; }
  private int versionCode, versionCodeMajor;
  private int minSdk = 1, targetSdk = 1, compileSdk;
  private long best = Long.MIN_VALUE, bestLeanback = Long.MIN_VALUE;
  /** Whether the device is a television, whose launcher starts the LEANBACK_LAUNCHER activity. */
  public boolean tv;
  private int declaredPriority;
  // The platform's Theme.Dialog, Holo, DeviceDefault and Material dialog styles (including Light).
  private static final Set<String> DIALOG_THEMES = Set.of("@0x103000b", "@0x103006f", "@0x1030073",
      "@0x103012e", "@0x1030132", "@0x1030225", "@0x1030239");
  /** The Android version ART is. */
  public static final int DEVICE_SDK = 37;
  private final Set<String> permissions = new LinkedHashSet<>(), libraries = new LinkedHashSet<>();
  private final Map<String, Integer> permissionFlags = new LinkedHashMap<>();
  /** The permissions, groups and permission trees the app declares. */
  public final PermissionTable declared = new PermissionTable(this::integer);
  private final Map<String, Info> permissionInfos = new HashMap<>(), permissionGroups = new HashMap<>();
  public Info permissionGroup(String name) { return permissionGroups.get(name); }
  /** The element that declares a permission. These have no kind. */
  public Info permission(String name) { return permissionInfos.get(name); }
  private final List<Info> instrumentations = new ArrayList<>();
  private final Set<String> queriedPackages = new LinkedHashSet<>();
  public boolean queriesPackage(String name) {
    return targetSdk < 30 || requests("android.permission.QUERY_ALL_PACKAGES") || queriedPackages.contains(name);
  }
  private final List<ArtFilter> queries = new ArrayList<>();
  private Info appInfo, current;
  private ArtFilter filter;
  private boolean inQueries;
  private final Map<Kind, Map<String, Info>> components = new EnumMap<>(Kind.class);
  private int networkConfig;
  private Boolean cleartext;
  /** The resource of android:networkSecurityConfig, or 0. */
  public int networkConfig() { return networkConfig; }
  /** android:usesCleartextTraffic, or its default for the target SDK. */
  public boolean cleartext() { return cleartext != null ? cleartext : targetSdk < 28; }
  private Info screens; // <supports-screens>
  private int appFlags;
  private String split;
  private int revisionCode;
  /** The name of a split APK, or null of a base. */
  public String split() { return split; }
  public int revisionCode() { return revisionCode; }

  /** One component, or the application itself. The attributes stay as the manifest wrote them. */
  public final class Info {
    private final Kind kind;
    private final String name;
    private final Map<String, String> attrs;
    private final Map<String, Object> metadata = new LinkedHashMap<>(), properties = new LinkedHashMap<>();
    private final List<ArtFilter> filters = new ArrayList<>();
    private String split; // it is declared in

    Info(Kind kind, String name, Map<String, String> attrs) {
      this.kind = kind;
      this.name = name;
      this.attrs = attrs;
    }

    public Kind kind() { return kind; }
    public String name() { return name; }
    public String attribute(String key) { return attrs.get("android:" + key); }
    public boolean flag(String key, boolean otherwise) {
      String value = attribute(key);
      return value == null ? otherwise : value.equals("true") || !value.equals("false") && integer(value) != 0;
    }
    public int number(String key, int otherwise) {
      String value = attribute(key);
      return value == null ? otherwise : integer(value);
    }
    public int reference(String key) { return resource(attribute(key)); }
    /** The attribute's text, unless it is a reference. */
    public String literal(String key) {
      String value = attribute(key);
      return value == null || value.startsWith("@0x") ? null : value;
    }
    public boolean enabled() { return flag("enabled", true); }
    public boolean exported() { return flag("exported", kind != Kind.PROVIDER && !filters.isEmpty()); }
    public int theme() { return reference("theme"); }
    public int label() { return reference("label"); }
    /** With those that Android 17 makes no activity again for, unless it names them (ParsedActivityUtils.getActivityConfigChanges). */
    public int configChanges() {
      Info activity = resolved();
      return activity.number("configChanges", 0) | ~activity.number("recreateOnConfigChanges", 0) & 0x407b;
    }
    public Info resolved() {
      Info target = target() == null ? null : component(kind, target());
      return target == null ? this : target;
    }
    /** ActivityInfo.flags, or those of a service or a provider. */
    public int flags() {
      return ManifestFlags.component(this, resolved(), appFlags);
    }
    /** The split that has it, as its manifest says or as it is in that one's. */
    public String splitName() { return literal("splitName") == null ? split : literal("splitName"); }
    public String parentActivityName() {
      String parent = attribute("parentActivityName");
      return parent == null ? null : qualify(parent);
    }
    public String target() {
      String target = attribute("targetActivity");
      return target == null ? null : qualify(target);
    }
    public String process() {
      String own = attribute("process");
      if (own == null || own.isEmpty()) return kind == Kind.APPLICATION || appInfo == null ? pkg : appInfo.process();
      return own.startsWith(":") ? pkg + own : own;
    }
    public int launchMode() { return number("launchMode", 0); }
    public String[] authorities() {
      String value = attribute("authorities");
      return value == null ? new String[0] : value.split(";");
    }
    public Map<String, Object> metadata() { return metadata; }
    public Map<String, Object> properties() { return properties; }
    public List<ArtFilter> filters() { return filters; }
  }

  public ArtManifest(byte[] bytes) { this(bytes, id -> 0); }

  public ArtManifest(byte[] bytes, java.util.function.IntUnaryOperator defaults) {
    resources = defaults;
    for (Kind kind : Kind.values()) components.put(kind, new LinkedHashMap<>());
    Axml.parse(bytes, Integer.MAX_VALUE, false, this);
    if (appInfo != null) appFlags = ManifestFlags.application(appInfo, screens, targetSdk) | 0x800000; // FLAG_INSTALLED
    // Explicit launches can name activities and aliases with no launcher filter. Keep their enabled
    // defaults until the device is configured, without holding the parser's resource table or ZipFile.
    Map<Integer, Integer> enabled = new HashMap<>();
    for (Info activity : components(Kind.ACTIVITY)) {
      int id = activity.reference("enabled");
      if (id != 0) enabled.computeIfAbsent(id, defaults::applyAsInt);
    }
    resources = id -> enabled.getOrDefault(id, 0);
    if (pkg == null || pkg.isBlank()) throw new IllegalArgumentException("missing manifest package");
  }

  /** Reads a boolean or integer resource. A manifest may name one for most attributes. */
  public java.util.function.IntUnaryOperator resources;

  private int integer(String value) {
    if (value == null) return 0;
    if (value.equals("true")) return 1;
    if (value.startsWith("@0x")) return resources.applyAsInt(resource(value));
    try { return Long.decode(value).intValue(); }
    catch (NumberFormatException ignored) { return 0; }
  }

  private static int resource(String value) {
    if (value == null || !value.startsWith("@0x")) return 0;
    try { return Integer.parseUnsignedInt(value.substring(3), 16); }
    catch (NumberFormatException ignored) { return 0; }
  }

  /** The version name, which can be a {@link Reference} too. */
  public Object version() { return resource(versionName) == 0 ? versionName : new Reference(resource(versionName)); }

  private static Object literal(String value) {
    if ("true".equals(value) || "false".equals(value)) return Boolean.valueOf(value);
    if (value.startsWith("@0x")) return new Reference(resource(value));
    try { return value.startsWith("0x") ? Long.decode(value).intValue() : Integer.valueOf(value); }
    catch (NumberFormatException ignored) {
      // The binary manifest says float, and Axml writes one with a point. aapt keeps the text of a string.
      return value.matches("-?\\d+\\.\\d+(E-?\\d+)?") ? Float.valueOf(value) : value;
    }
  }

  private String qualify(String name) {
    if (name == null || name.isBlank()) throw new IllegalArgumentException("missing component name");
    if (name.startsWith(".")) return pkg + name;
    return name.contains(".") ? name : pkg + "." + name;
  }

  /** The class that an attribute names, or null. */
  public String className(String name) { return name == null || name.isBlank() ? null : qualify(name); }

  /** An activity of apksim's own among the app's, from now on. */
  public void addActivity(String name, int theme) {
    components.get(Kind.ACTIVITY).putIfAbsent(name, new Info(Kind.ACTIVITY, name,
        Map.of("android:name", name, "android:theme", "@0x" + Integer.toHexString(theme), "android:exported", "false")));
  }

  /** Takes in what the system reads of a split: the components, and the meta-data and properties of the application. */
  public void add(ArtManifest other) {
    for (Kind kind : Kind.values()) for (Info from : other.components(kind)) {
      if (kind == Kind.APPLICATION) current = appInfo;
      else component(kind, from.name, from.attrs);
      if (current == null) continue;
      current.metadata.putAll(from.metadata);
      current.properties.putAll(from.properties);
      if (kind == Kind.APPLICATION) continue;
      current.filters.addAll(from.filters);
      current.split = other.split;
    }
    current = null;
  }

  private void component(Kind kind, String name, Map<String, String> attrs) {
    if (kind != Kind.APPLICATION) name = qualify(name);
    current = new Info(kind, name, attrs);
    components.get(kind).putIfAbsent(name, current);
  }

  @Override public void startTag(String tag, Map<String, String> attrs) {
    declared.startTag(tag, attrs);
    String name = attrs.get("android:name");
    switch (tag) {
      case "manifest" -> {
        pkg = attrs.get("package");
        split = "".equals(attrs.get("split")) ? null : attrs.get("split");
        revisionCode = integer(attrs.get("android:revisionCode"));
        versionName = attrs.get("android:versionName");
        versionCode = integer(attrs.get("android:versionCode"));
        versionCodeMajor = integer(attrs.get("android:versionCodeMajor"));
        compileSdkName = attrs.get("android:compileSdkVersionCodename");
        compileSdk = integer(attrs.get("android:compileSdkVersion"));
      }
      case "instrumentation" -> {
        if (instrumentation == null) {
          instrumentation = qualify(name);
          instrumentationTarget = attrs.get("android:targetPackage");
        }
        instrumentations.add(current = new Info(null, qualify(name), attrs));
      }
      case "supports-screens" -> screens = new Info(null, null, attrs);
      // For its meta-data. PermissionTable has the rest.
      case "permission", "permission-group" -> {
        if (name != null) (tag.equals("permission") ? permissionInfos : permissionGroups).put(name.trim(), current = new Info(null, name, attrs));
      }
      case "queries" -> inQueries = true;
      case "package" -> { if (inQueries && name != null) queriedPackages.add(name); }
      case "uses-sdk" -> {
        minSdk = Math.max(1, integer(attrs.get("android:minSdkVersion")));
        targetSdk = attrs.containsKey("android:targetSdkVersion") ? integer(attrs.get("android:targetSdkVersion")) : minSdk;
      }
      case "uses-permission", "uses-permission-sdk-23" -> {
        // Without the attribute, for every version. A phone leaves out a permission that is only for older ones.
        int last = integer(attrs.get("android:maxSdkVersion"));
        if (name != null && (last == 0 || last >= DEVICE_SDK) && permissions.add(name)) {
          int flags = integer(attrs.get("android:usesPermissionFlags"));
          if (flags != 0) permissionFlags.put(name, flags);
        }
      }
      case "uses-library" -> { if (name != null) libraries.add(name); }
      case "application" -> {
        component(Kind.APPLICATION, pkg, attrs);
        appInfo = current;
        networkConfig = resource(attrs.get("android:networkSecurityConfig"));
        if (attrs.containsKey("android:usesCleartextTraffic")) cleartext = "true".equals(attrs.get("android:usesCleartextTraffic"));
        if (name != null) application = qualify(name);
      }
      case "activity", "activity-alias" -> component(Kind.ACTIVITY, name, attrs);
      case "receiver" -> component(Kind.RECEIVER, name, attrs);
      case "service" -> component(Kind.SERVICE, name, attrs);
      case "provider" -> { if (!inQueries && name != null) component(Kind.PROVIDER, name, attrs); }
      case "meta-data", "property" -> {
        if (current != null && name != null) {
          Map<String, Object> into = tag.equals("property") ? current.properties : current.metadata;
          int id = resource(attrs.get("android:resource"));
          String value = attrs.get("android:value");
          if (id != 0) into.put(name, tag.equals("property") ? new ResourceId(id) : id);
          else if (value != null) into.put(name, literal(value));
        }
      }
      case "intent-filter", "intent" -> {
        filter = new ArtFilter();
        declaredPriority = integer(attrs.get("android:priority"));
        filter.priority = Math.min(0, declaredPriority); // an app may not raise itself against other packages
        filter.autoVerify = "true".equals(attrs.get("android:autoVerify"));
      }
      case "action" -> { if (filter != null && name != null) ArtFilter.add(filter.actions, name); }
      case "category" -> { if (filter != null && name != null) ArtFilter.add(filter.categories, name); }
      case "data" -> { if (filter != null) data(filter, attrs); }
    }
  }

  private void data(ArtFilter filter, Map<String, String> attrs) {
    String value = attrs.get("android:scheme");
    if (value != null) ArtFilter.add(filter.schemes, value);
    if ((value = attrs.get("android:mimeType")) != null) ArtFilter.add(filter.types, value);
    if ((value = attrs.get("android:mimeGroup")) != null) ArtFilter.add(filter.groups, value);
    if ((value = attrs.get("android:host")) != null) {
      String port = attrs.get("android:port");
      filter.authorities.add(new ArtFilter.Authority(value, port == null ? -1 : integer(port)));
    }
    String[] kinds = {"path", "pathPrefix", "pathPattern", "pathAdvancedPattern", "pathSuffix"};
    String[] parts = {"ssp", "sspPrefix", "sspPattern", "sspAdvancedPattern", "sspSuffix"};
    for (int i = 0; i < kinds.length; i++) {
      if ((value = attrs.get("android:" + kinds[i])) != null) filter.paths.add(new ArtFilter.Path(value, i));
      if ((value = attrs.get("android:" + parts[i])) != null) filter.parts.add(new ArtFilter.Path(value, i));
    }
  }

  @Override public void endTag(String tag) {
    switch (tag) {
      case "queries" -> inQueries = false;
      case "intent" -> { if (filter != null) queries.add(filter); filter = null; }
      case "intent-filter" -> {
        if (current != null && filter != null) {
          current.filters.add(filter);
          boolean main = filter.actions.contains("android.intent.action.MAIN") && current.kind == Kind.ACTIVITY && current.enabled();
          // Within this one APK use AppInfo's order, including priorities from the default resources.
          long rank = declaredPriority * 2L + (filter.categories.contains("android.intent.category.DEFAULT") ? 1 : 0);
          if (main && rank > best && filter.categories.contains("android.intent.category.LAUNCHER")) {
            launcher = current.name;
            best = rank;
          }
          if (main && rank > bestLeanback && filter.categories.contains("android.intent.category.LEANBACK_LAUNCHER")) {
            leanback = current.name;
            bestLeanback = rank;
          }
        }
        filter = null;
      }
      case "activity", "activity-alias", "service", "receiver", "provider" -> { if (!inQueries) current = appInfo; }
      case "application", "instrumentation", "permission", "permission-group" -> current = null;
    }
  }

  public int minSdk() { return minSdk; }
  public int targetSdk() { return targetSdk; }
  public int compileSdk() { return compileSdk; }
  public String versionName() { return versionName; }
  public int versionCode() { return versionCode; }
  public long longVersionCode() { return (long) versionCodeMajor << 32 | Integer.toUnsignedLong(versionCode); }
  public int appFlags() { return appFlags; }
  public Info appInfo() { return appInfo; }
  public Collection<Info> components(Kind kind) { return components.get(kind).values(); }
  public Info component(Kind kind, String name) { return components.get(kind).get(name); }
  public Info component(boolean service, String name) { return component(service ? Kind.SERVICE : Kind.ACTIVITY, name); }
  public Info receiver(String name) { return component(Kind.RECEIVER, name); }
  public boolean hasProvider(String name) {
    Info info = component(Kind.PROVIDER, name);
    return info != null && info.enabled();
  }
  public String aliasTarget(String name) {
    Info info = component(Kind.ACTIVITY, name);
    return info == null ? null : info.target();
  }
  public String activityTarget(String name) {
    String target = aliasTarget(name);
    return descriptor(target == null ? name : target);
  }

  public Set<String> activities() {
    Set<String> names = new LinkedHashSet<>();
    for (Info info : components(Kind.ACTIVITY)) if (info.enabled()) names.add(info.name);
    return names;
  }

  public String packageName() { return pkg; }
  private static String descriptor(String name) { return "L" + name.replace('.', '/') + ";"; }
  public int permissionFlags(String name) { return permissionFlags.getOrDefault(name, 0); }
  public boolean requests(String permission) { return permissions.contains(permission); }
  public Set<String> permissions() { return Collections.unmodifiableSet(permissions); }
  /** The names of its {@code <uses-library>} elements, required or not. */
  public Set<String> libraries() { return Collections.unmodifiableSet(libraries); }
  public String compileSdkName() { return compileSdkName; }
  private String compileSdkName;
  /** Its {@code <instrumentation>} elements. These have no kind. */
  public List<Info> instrumentations() { return Collections.unmodifiableList(instrumentations); }
  public boolean dialog(String type) {
    Info info = component(Kind.ACTIVITY, type.substring(1, type.length() - 1).replace('/', '.'));
    return info != null && DIALOG_THEMES.contains(Objects.toString(info.attribute("theme"), ""));
  }
  /** The platform handles back itself and onBackPressed is not called: the default for targetSdk 36 and up. */
  public boolean platformBack() { return appInfo != null && appInfo.flag("enableOnBackInvokedCallback", targetSdk >= 36); }
  public boolean platformBack(String type) {
    for (Info info : components.get(Kind.ACTIVITY).values())
      if (info.target() == null && descriptor(info.name).equals(type)) return info.flag("enableOnBackInvokedCallback", platformBack());
    return platformBack();
  }
  /** What the device's launcher starts. An app for televisions alone has no other, and then that is it on any device. */
  public String launcherName() { return byLeanback() ? leanback : launcher; }

  private boolean byLeanback() { return leanback != null && (tv || launcher == null); }

  /** Whether a launcher starts NAME, a phone's or a television's. */
  public boolean startedByLauncher(String name) { return name != null && (name.equals(launcher) || name.equals(leanback)); }

  /** The category a launcher starts INFO with, or null for one that only its name starts. The same order as AppInfo's. */
  public String startCategory(Info info) {
    if (info.name().equals(launcherName())) return launcherCategory();
    for (String category : List.of("android.intent.category.LAUNCHER", "android.intent.category.HOME", "android.intent.category.LEANBACK_LAUNCHER"))
      for (ArtFilter f : info.filters())
        if (f.actions.contains("android.intent.action.MAIN") && f.categories.contains(category)) return category;
    return null;
  }

  /** The category it is started with. */
  public String launcherCategory() { return byLeanback() ? "android.intent.category.LEANBACK_LAUNCHER" : "android.intent.category.LAUNCHER"; }
  public String application() { return application == null ? null : descriptor(application); }

  /** Whether any declared component targets a process other than the application's default process. */
  public boolean hasSecondaryProcesses() {
    String def = appInfo == null ? pkg : appInfo.process();
    for (Kind k : new Kind[]{Kind.SERVICE, Kind.PROVIDER, Kind.RECEIVER, Kind.ACTIVITY}) {
      for (Info info : components(k)) {
        if (!info.process().equals(def)) return true;
      }
    }
    return false;
  }

  /** The enabled component a launch option names, by full name, .Name or a suffix that only one of them has. */
  public String activityName(String requested) {
    if (requested == null) {
      if (launcherName() == null) throw new IllegalArgumentException("no launcher activity, use --activity NAME");
      return launcherName();
    }
    String name = requested.startsWith(pkg + "/") ? requested.substring(pkg.length() + 1) : requested;
    if (name.startsWith(".")) name = qualify(name);
    String match = null;
    for (String known : activities()) {
      if (!known.equals(name) && (name.contains(".") || !known.endsWith("." + name))) continue;
      if (match != null) throw new IllegalArgumentException("ambiguous activity " + requested);
      match = known;
    }
    if (match == null) throw new IllegalArgumentException("no enabled activity " + requested);
    return match;
  }

  public String activity(String requested) { return activityTarget(activityName(requested)); }
}
