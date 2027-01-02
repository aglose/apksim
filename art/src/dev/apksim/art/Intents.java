package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.net.URISyntaxException;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Objects;
import java.util.Set;

/** android.content.Intent and ComponentName. */
final class Intents {
  static final String TYPE = "Landroid/content/Intent;";
  static final String COMPONENT = "Landroid/content/ComponentName;";
  private static final String S = "Ljava/lang/String;", I = TYPE, URI = GuestUri.TYPE;
  String action, mimeType, packageName, identifier;
  GuestUri data;
  Component component;
  int flags;
  Set<String> categories;
  Extras extras;
  Obj clip, selector, bounds;

  record Filter(Component component, String pkg, String action, String type, GuestUri data, Set<String> categories, String identifier) {}

  /** What makes two PendingIntents the same. Extras and flags do not count. */
  Filter filter() {
    return new Filter(component, packageName, action, mimeType, data, categories == null ? Set.of() : Set.copyOf(categories), identifier);
  }

  static Intents of(Object intent) { return (Intents) ((Obj) Objects.requireNonNull(Vm.ref(intent))).data; }

  static Obj peer(Intents intent) {
    Obj obj = new Obj(TYPE);
    obj.data = intent;
    return obj;
  }

  /** A guest class descriptor of this package as an explicit intent. */
  static Obj explicit(String pkg, String name) {
    Intents intent = new Intents();
    intent.component = new Component(pkg, name);
    return peer(intent);
  }

  static Obj launcher(String name, String pkg) { return launcher(name, pkg, "android.intent.category.LAUNCHER"); }

  static Obj launcher(String name, String pkg, String category) {
    Obj obj = explicit(pkg, name);
    Intents intent = of(obj);
    intent.action = "android.intent.action.MAIN";
    intent.categories = new LinkedHashSet<>(Set.of(category));
    intent.packageName = pkg;
    intent.flags = 0x10000000; // FLAG_ACTIVITY_NEW_TASK
    return obj;
  }

  static Obj link(GuestUri address) {
    Intents intent = new Intents();
    intent.action = "android.intent.action.VIEW";
    intent.data = address;
    return peer(intent);
  }

  static Obj copy(Obj item) {
    if (item == null) return null;
    Intents from = of(item), to = from.filtered();
    to.flags = from.flags;
    to.bounds = from.bounds;
    to.clip = from.clip;
    to.selector = copy(from.selector);
    if (from.extras != null) to.extras = from.extras.copy();
    Obj result = new Obj(item.type);
    result.data = to;
    return result;
  }

  /** INTENT as it reaches a component whose classes are LOADER's, which may have its own copies of those of the sender. */
  static Obj arrived(Vm vm, Obj intent, Obj loader) {
    if (intent != null && vm.framework.guestPlugins != null && of(intent).extras != null) of(intent).extras.loader = loader;
    return intent;
  }

  private Intents filtered() {
    Intents to = new Intents();
    to.action = action;
    to.data = data;
    to.mimeType = mimeType;
    to.identifier = identifier;
    to.packageName = packageName;
    to.component = component;
    if (categories != null) to.categories = new LinkedHashSet<>(categories);
    return to;
  }

  Extras extras() {
    if (extras == null) extras = new Extras();
    return extras;
  }

  /** The declared type, else what the provider of a content URI says. */
  String resolveType(Vm vm) {
    if (mimeType != null || data == null || !"content".equals(data.scheme())) return mimeType;
    return Providers.type(vm, data);
  }

  @Override public String toString() {
    StringBuilder out = new StringBuilder("Intent {");
    if (action != null) out.append(" act=").append(action);
    if (categories != null && !categories.isEmpty()) out.append(" cat=").append(String.join(",", categories).isEmpty() ? "" : categories.toString().replace(", ", ","));
    if (data != null) out.append(" dat=").append(data.scheme()).append(data.opaque() ? ":" : "://").append(data.opaque() ? "..." : Objects.toString(data.authority(), "") + "/...");
    if (mimeType != null) out.append(" typ=").append(mimeType);
    if (flags != 0) out.append(" flg=0x").append(Integer.toHexString(flags));
    if (packageName != null) out.append(" pkg=").append(packageName);
    if (component != null) out.append(" cmp=").append(component.shortString());
    if (extras != null) out.append(" (has extras)");
    return out.append(" }").toString();
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    return self == null ? create(vm, method, a) : invoke(vm, method, self, a);
  }

  private static Object create(Vm vm, String method, Object[] a) {
    switch (method) {
      case "createChooser(" + I + "Ljava/lang/CharSequence;)" + I,
           "createChooser(" + I + "Ljava/lang/CharSequence;Landroid/content/IntentSender;)" + I -> {
        Intents chooser = new Intents();
        chooser.action = "android.intent.action.CHOOSER";
        chooser.extras().values.put("android.intent.extra.INTENT", a[0]);
        if (a[1] != null) chooser.extras().values.put("android.intent.extra.TITLE", a[1]);
        if (a.length > 2 && a[2] != null) chooser.extras().values.put("android.intent.extra.CHOSEN_COMPONENT_INTENT_SENDER", a[2]);
        return peer(chooser);
      }
      case "makeMainActivity(" + COMPONENT + ")" + I, "makeRestartActivityTask(" + COMPONENT + ")" + I -> {
        Intents main = new Intents();
        main.action = "android.intent.action.MAIN";
        main.component = (Component) ((Obj) a[0]).data;
        main.categories = new LinkedHashSet<>(Set.of("android.intent.category.LAUNCHER"));
        if (method.startsWith("makeRestart")) main.flags = 0x10008000; // NEW_TASK | CLEAR_TASK
        return peer(main);
      }
      case "makeMainSelectorActivity(" + S + S + ")" + I -> {
        Intents main = new Intents(), selector = new Intents();
        main.action = selector.action = "android.intent.action.MAIN";
        main.categories = new LinkedHashSet<>(Set.of("android.intent.category.LAUNCHER"));
        selector.categories = new LinkedHashSet<>(Set.of((String) a[1]));
        main.selector = peer(selector);
        return peer(main);
      }
      case "normalizeMimeType(" + S + ")" + S -> { return normalize((String) a[0]); }
      case "parseIntent(Landroid/content/res/Resources;Lorg/xmlpull/v1/XmlPullParser;Landroid/util/AttributeSet;)" + I -> {
        return vm.callStatic("Landroid/content/res/Tags;", "intent", "(Landroid/content/res/Resources;Lorg/xmlpull/v1/XmlPullParser;Landroid/util/AttributeSet;)" + I, a);
      }
      case "parseUri(" + S + "I)" + I, "getIntent(" + S + ")" + I -> { return parse((String) a[0]); }
    }
    return Platform.MISSING;
  }

  private static String normalize(String type) {
    if (type == null) return null;
    type = type.trim().toLowerCase(Locale.ROOT);
    int parameters = type.indexOf(';');
    return parameters < 0 ? type : type.substring(0, parameters);
  }

  private static Obj parse(String text) {
    Intents intent = new Intents();
    int at = text.lastIndexOf('#');
    if (at < 0 || !text.startsWith("#Intent;", at)) {
      intent.action = "android.intent.action.VIEW";
      intent.data = new GuestUri(text);
      return peer(intent);
    }
    String data = text.substring(0, at), scheme = null;
    Intents main = intent;
    intent.action = "android.intent.action.VIEW";
    for (String part : text.substring(at + 8).split(";")) {
      if (part.equals("end")) break;
      if (part.equals("SEL")) { intent = new Intents(); continue; }
      int equals = part.indexOf('=');
      if (equals < 0) throw new Vm.Thrown(new URISyntaxException(text, "missing '='"));
      String key = part.substring(0, equals), value = GuestUri.decode(part.substring(equals + 1));
      switch (key) {
        case "action" -> intent.action = value;
        case "category" -> { if (intent.categories == null) intent.categories = new LinkedHashSet<>(); intent.categories.add(value); }
        case "type" -> intent.mimeType = value;
        case "identifier" -> intent.identifier = value;
        case "launchFlags" -> intent.flags = Integer.decode(value);
        case "package" -> intent.packageName = value;
        case "component" -> intent.component = Component.parse(value);
        case "scheme" -> { if (intent == main) scheme = value; else intent.data = new GuestUri(value + ":"); }
        default -> {
          int dot = key.indexOf('.');
          if (dot != 1) throw new Vm.Thrown(new URISyntaxException(text, "unknown EXTRA type"));
          String name = GuestUri.decode(key.substring(2));
          intent.extras().values.put(name, switch (key.charAt(0)) {
            case 'S' -> value;
            case 'B' -> Boolean.valueOf(value);
            case 'b' -> Byte.valueOf(value);
            case 'c' -> value.charAt(0);
            case 'd' -> Double.valueOf(value);
            case 'f' -> Float.valueOf(value);
            case 'i' -> Integer.valueOf(value);
            case 'l' -> Long.valueOf(value);
            case 's' -> Short.valueOf(value);
            default -> throw new Vm.Thrown(new URISyntaxException(text, "unknown EXTRA type"));
          });
        }
      }
    }
    if (intent != main) main.selector = peer(intent);
    if (data.startsWith("intent:")) data = (scheme == null ? "" : scheme + ":") + data.substring(7);
    else if (data.startsWith("android-app:")) throw new UnsupportedOperationException("Intent.parseUri: android-app");
    if (!data.isEmpty() && !data.equals("scheme:")) main.data = new GuestUri(data);
    return peer(main);
  }

  private String uri(int mode) {
    StringBuilder out = new StringBuilder();
    String scheme = null;
    if (data != null) {
      out.append(data);
      if ((mode & 1) != 0) {
        scheme = data.scheme();
        out.setLength(0);
        out.append("intent:").append(scheme == null ? data.text() : data.text().substring(scheme.length() + 1));
      }
    } else if ((mode & 1) != 0) out.append("intent:");
    out.append("#Intent;");
    if (scheme != null) out.append("scheme=").append(scheme).append(';');
    if (action != null) out.append("action=").append(GuestUri.encode(action, null)).append(';');
    if (categories != null) for (String c : categories) out.append("category=").append(GuestUri.encode(c, null)).append(';');
    if (mimeType != null) out.append("type=").append(GuestUri.encode(mimeType, "/")).append(';');
    if (identifier != null) out.append("identifier=").append(GuestUri.encode(identifier, "/")).append(';');
    if (flags != 0) out.append("launchFlags=0x").append(Integer.toHexString(flags)).append(';');
    if (packageName != null) out.append("package=").append(GuestUri.encode(packageName, null)).append(';');
    if (component != null) out.append("component=").append(GuestUri.encode(component.shortString(), "/")).append(';');
    if (extras != null) extras.values.forEach((key, value) -> {
      char kind = value instanceof String ? 'S' : value instanceof Boolean ? 'B' : value instanceof Byte ? 'b' : value instanceof Character ? 'c'
          : value instanceof Double ? 'd' : value instanceof Float ? 'f' : value instanceof Integer ? 'i' : value instanceof Long ? 'l'
          : value instanceof Short ? 's' : 0;
      if (kind != 0) out.append(kind).append('.').append(GuestUri.encode(key, null)).append('=').append(GuestUri.encode(value.toString(), null)).append(';');
    });
    return out.append("end").toString();
  }

  private int fillIn(Intents other, int flags) {
    int changed = 0;
    if (other.action != null && (action == null || (flags & 1) != 0)) { action = other.action; changed |= 1; }
    if ((other.data != null || other.mimeType != null) && (data == null && mimeType == null || (flags & 2) != 0)) {
      data = other.data;
      mimeType = other.mimeType;
      changed |= 2;
    }
    if (other.identifier != null && (identifier == null || (flags & 256) != 0)) { identifier = other.identifier; changed |= 256; }
    if (other.categories != null && (categories == null || (flags & 4) != 0)) { categories = new LinkedHashSet<>(other.categories); changed |= 4; }
    if (other.packageName != null && (packageName == null || (flags & 16) != 0) && selector == null) { packageName = other.packageName; changed |= 16; }
    if (other.selector != null && (flags & 64) != 0 && packageName == null) { selector = copy(other.selector); changed |= 64; }
    if (other.clip != null && (clip == null || (flags & 128) != 0)) { clip = other.clip; changed |= 128; }
    if (other.component != null && (flags & 8) != 0) { component = other.component; changed |= 8; }
    this.flags |= other.flags;
    if (other.bounds != null && (bounds == null || (flags & 32) != 0)) { bounds = other.bounds; changed |= 32; }
    if (other.extras != null) {
      Extras merged = other.extras.copy();
      if (extras != null) extras.values.forEach(merged.values::putIfAbsent);
      extras = merged;
    }
    return changed;
  }

  private static Object invoke(Vm vm, String method, Obj self, Object[] a) {
    if (method.startsWith("<init>")) {
      Intents made = new Intents();
      switch (method) {
        case "<init>()V" -> {}
        case "<init>(" + S + ")V", "<init>(" + S + URI + ")V" -> {
          made.action = (String) a[0];
          if (a.length > 1) made.data = GuestUri.of(a[1]);
        }
        case "<init>(Landroid/content/Context;Ljava/lang/Class;)V" -> made.component = Component.of(vm, a[0], a[1]);
        case "<init>(" + S + URI + "Landroid/content/Context;Ljava/lang/Class;)V" -> {
          made.action = (String) a[0];
          made.data = GuestUri.of(a[1]);
          made.component = Component.of(vm, a[2], a[3]);
        }
        case "<init>(" + I + ")V" -> made = of(copy((Obj) a[0]));
        default -> { return Platform.MISSING; }
      }
      self.data = made;
      return null;
    }
    if (!(self.data instanceof Intents intent)) return Platform.MISSING;
    int open = method.indexOf('(');
    String name = method.substring(0, open), signature = method.substring(open);
    if (signature.startsWith("(" + S)) {
      if (name.startsWith("put") && name.endsWith("Extra") && a.length == 2) {
        intent.extras().write((String) a[0], a[1], signature);
        return self;
      }
      if (name.startsWith("get") && name.endsWith("Extra") && a.length <= 2) {
        if (intent.extras == null) return new Extras().read(vm, signature, a);
        return intent.extras.read(vm, signature, a);
      }
    }
    switch (method) {
      case "getAction()" + S -> { return intent.action; }
      case "setAction(" + S + ")" + I -> intent.action = (String) a[0];
      case "getData()" + URI -> { return GuestUri.peer(intent.data); }
      case "getDataString()" + S -> { return intent.data == null ? null : intent.data.text(); }
      case "getScheme()" + S -> { return intent.data == null ? null : intent.data.scheme(); }
      case "getType()" + S -> { return intent.mimeType; }
      case "resolveType(Landroid/content/Context;)" + S, "resolveType(Landroid/content/ContentResolver;)" + S,
           "resolveTypeIfNeeded(Landroid/content/ContentResolver;)" + S -> {
        return method.contains("IfNeeded") && intent.component != null ? intent.mimeType : intent.resolveType(vm);
      }
      case "setData(" + URI + ")" + I, "setDataAndNormalize(" + URI + ")" + I -> {
        intent.data = GuestUri.of(name.endsWith("Normalize") && a[0] != null ? vm.call(a[0], "normalizeScheme", "()" + URI) : a[0]);
        intent.mimeType = null;
      }
      case "setType(" + S + ")" + I, "setTypeAndNormalize(" + S + ")" + I -> {
        intent.data = null;
        intent.mimeType = name.endsWith("Normalize") ? normalize((String) a[0]) : (String) a[0];
      }
      case "setDataAndType(" + URI + S + ")" + I, "setDataAndTypeAndNormalize(" + URI + S + ")" + I -> {
        intent.data = GuestUri.of(a[0]);
        intent.mimeType = name.endsWith("Normalize") ? normalize((String) a[1]) : (String) a[1];
      }
      case "getIdentifier()" + S -> { return intent.identifier; }
      case "setIdentifier(" + S + ")" + I -> intent.identifier = (String) a[0];
      case "getPackage()" + S -> { return intent.packageName; }
      case "setPackage(" + S + ")" + I -> {
        if (a[0] != null && intent.selector != null) throw new Vm.Thrown(new IllegalArgumentException("Can't set package name when selector is already set"));
        intent.packageName = (String) a[0];
      }
      case "getFlags()I" -> { return intent.flags; }
      case "setFlags(I)" + I -> intent.flags = (int) a[0];
      case "addFlags(I)" + I -> intent.flags |= (int) a[0];
      case "removeFlags(I)V" -> { intent.flags &= ~(int) a[0]; return null; }
      case "getComponent()" + COMPONENT -> { return Component.peer(intent.component); }
      case "setComponent(" + COMPONENT + ")" + I -> intent.component = a[0] == null ? null : (Component) ((Obj) a[0]).data;
      case "setClass(Landroid/content/Context;Ljava/lang/Class;)" + I, "setClassName(Landroid/content/Context;" + S + ")" + I,
           "setClassName(" + S + S + ")" + I -> intent.component = Component.of(vm, a[0], a[1]);
      case "addCategory(" + S + ")" + I -> {
        if (intent.categories == null) intent.categories = new LinkedHashSet<>();
        intent.categories.add((String) a[0]);
      }
      case "removeCategory(" + S + ")V" -> {
        if (intent.categories != null && intent.categories.remove(a[0]) && intent.categories.isEmpty()) intent.categories = null;
        return null;
      }
      case "hasCategory(" + S + ")Z" -> { return intent.categories != null && intent.categories.contains(a[0]) ? 1 : 0; }
      case "getCategories()Ljava/util/Set;" -> { return intent.categories; }
      case "getSelector()" + I -> { return intent.selector; }
      case "setSelector(" + I + ")V" -> {
        if (a[0] != null && intent.packageName != null) throw new Vm.Thrown(new IllegalArgumentException("Can't set selector when package name is already set"));
        intent.selector = copy((Obj) a[0]);
        return null;
      }
      case "getClipData()Landroid/content/ClipData;" -> { return intent.clip; }
      case "setClipData(Landroid/content/ClipData;)V" -> { intent.clip = (Obj) a[0]; return null; }
      case "getSourceBounds()Landroid/graphics/Rect;" -> { return intent.bounds; }
      case "setSourceBounds(Landroid/graphics/Rect;)V" -> { intent.bounds = (Obj) a[0]; return null; }
      case "getExtras()Landroid/os/Bundle;" -> { return intent.extras == null ? null : Extras.peer(intent.extras.copy()); }
      case "putExtras(Landroid/os/Bundle;)" + I -> intent.extras().values.putAll(Extras.of(a[0]).all(vm));
      case "putExtras(" + I + ")" + I -> { if (of(a[0]).extras != null) intent.extras().values.putAll(of(a[0]).extras.all(vm)); }
      case "replaceExtras(Landroid/os/Bundle;)" + I -> intent.extras = a[0] == null ? null : Extras.of(a[0]).copy();
      case "replaceExtras(" + I + ")" + I -> intent.extras = of(a[0]).extras == null ? null : of(a[0]).extras.copy();
      case "hasExtra(" + S + ")Z" -> { return intent.extras != null && intent.extras.values.containsKey(a[0]) ? 1 : 0; }
      case "removeExtra(" + S + ")V" -> {
        if (intent.extras != null) {
          intent.extras.values.remove(a[0]);
          if (intent.extras.values.isEmpty()) intent.extras = null;
        }
        return null;
      }
      case "setExtrasClassLoader(Ljava/lang/ClassLoader;)V" -> { if (intent.extras != null) intent.extras.loader = a[0]; return null; }
      case "hasFileDescriptors()Z" -> { return intent.extras == null ? 0 : vm.call(Extras.peer(intent.extras), "hasFileDescriptors", "()Z"); }
      case "filterEquals(" + I + ")Z" -> { return a[0] != null && intent.filter().equals(of(a[0]).filter()) ? 1 : 0; }
      case "filterHashCode()I" -> { return intent.filter().hashCode(); }
      case "cloneFilter()" + I -> { return peer(intent.filtered()); }
      case "clone()Ljava/lang/Object;" -> { return copy(self); }
      case "fillIn(" + I + "I)I" -> { return intent.fillIn(of(a[0]), (int) a[1]); }
      case "resolveActivity(Landroid/content/pm/PackageManager;)" + COMPONENT -> {
        if (intent.component != null) return Component.peer(intent.component);
        var found = Packages.resolve(vm, self, dev.apksim.ArtManifest.Kind.ACTIVITY, 0x10000); // MATCH_DEFAULT_ONLY
        if (found.isEmpty()) return Component.peer(SystemApps.activity(vm, intent));
        return Component.peer(new Component(vm.framework.context.pkg, found.get(0).info().name()));
      }
      case "resolveActivityInfo(Landroid/content/pm/PackageManager;I)Landroid/content/pm/ActivityInfo;" -> {
        var found = Packages.resolve(vm, self, dev.apksim.ArtManifest.Kind.ACTIVITY, 0x10000);
        if (found.isEmpty()) {
          Component system = SystemApps.activity(vm, intent);
          return system == null ? null : SystemApps.activityInfo(vm, system);
        }
        return Packages.info(vm, found.get(0).info(), (int) a[1]);
      }
      case "toUri(I)" + S -> { return intent.uri((int) a[0]); }
      case "toURI()" + S -> { return intent.uri(0); }
      case "toString()" + S -> { return intent.toString(); }
      case "describeContents()I" -> { return 0; }
      default -> { return Platform.MISSING; }
    }
    return self;
  }
}
