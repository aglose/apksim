package dev.apksim.art;

import dev.apksim.art.Resources.Value;
import dev.apksim.art.Vm.Obj;
import java.util.*;

/** A theme holds ordered style IDs. Resolve only the attributes actually requested by the guest. */
final class Themes {
  static final String THEME = "Landroid/content/res/Resources$Theme;";
  static final String ARRAY = "Landroid/content/res/TypedArray;";
  static final String VALUE = "Landroid/util/TypedValue;";
  private static final String KEY = "@theme";
  /** A style, or the values that it left in a theme copied to resources without it. */
  private record Applied(int style, boolean force, Map<Integer, Value> fixed) {
    Map<Integer, Value> values(Resources resources) { return fixed != null ? fixed : resources.style(style); }
  }
  /** The resources the theme is for, when not the app's own. */
  Resources.Scope scope;
  private final List<Applied> applied = new ArrayList<>();
  // Android copies a style's attributes into the theme when it is applied, so a lookup is one step.
  private Map<Integer, Value> values = new HashMap<>();
  private Object configuration;

  private static Obj create() {
    Obj result = new Obj(THEME);
    result.data = new Themes();
    return result;
  }

  private static Obj current(Obj context) {
    synchronized (context) {
      if (context.fields == null) context.fields = Collections.synchronizedMap(new HashMap<>());
      return (Obj) context.fields.computeIfAbsent(KEY, key -> create());
    }
  }

  static void set(Obj context, int style) {
    if (style != 0) ((Themes) current(context).data).apply(style, true);
  }

  /** The theme behind a context, through its guest override of getTheme. */
  static Themes of(Vm vm, Obj context) {
    return (Themes) ((Obj) vm.call(context, "getTheme", "()" + THEME)).data;
  }

  /** The style a context was last given, or the platform's for the app's target. */
  static int style(Vm vm, Obj context) {
    List<Applied> all = of(vm, context).applied;
    return all.isEmpty() ? 0 : all.get(all.size() - 1).style;
  }

  Obj peer() {
    Obj result = new Obj(THEME);
    result.data = this;
    return result;
  }

  /** A context that names no theme gets the platform's for the app's target. */
  private synchronized void unset(int target) {
    if (applied.isEmpty()) apply(target < 11 ? A.Theme : target < 14 ? A.Theme_Holo : target < 24 ? A.Theme_DeviceDefault : A.Theme_DeviceDefault_Light_DarkActionBar, true);
  }

  private synchronized void apply(int style, boolean force) {
    if (style == 0) return;
    applied.add(new Applied(style, force, null));
    configuration = null;
  }

  private synchronized void copy(Themes other) {
    applied.clear();
    applied.addAll(other.applied);
    values = new HashMap<>(other.values);
    configuration = other.configuration;
  }

  /** A copy for resources with other APKs: IDs and strings of those it is from mean nothing there, all else does. */
  private void copy(Resources resources, Themes other, boolean same) {
    if (same) { copy(other); return; }
    List<Applied> kept = new ArrayList<>();
    Resources.Entered before = other.scope == null ? resources.enterOwn() : resources.enter(other.scope);
    try {
      synchronized (other) {
        for (Applied a : other.applied) {
          if (a.fixed != null || a.style >>> 24 == 1) { kept.add(a); continue; }
          Map<Integer, Value> values = new HashMap<>();
          a.values(resources).forEach((attr, v) -> {
            boolean platform = v.type() == 1 || v.type() == 2 ? v.data() >>> 24 <= 1 : v.type() != 3 || v.data() >>> 24 == Table.PLATFORM >>> 24;
            if (attr >>> 24 == 1 && platform) values.put(attr, v);
          });
          kept.add(new Applied(a.style, a.force, values));
        }
      }
    } finally { resources.leave(before); }
    synchronized (this) {
      applied.clear();
      applied.addAll(kept);
      values = new HashMap<>();
      configuration = null;
    }
  }

  /** The configuration changes that can give the theme other values. */
  private synchronized int changes(Resources resources) {
    int mask = 0;
    for (Applied a : applied) if (a.fixed == null) mask |= resources.styleChanges(a.style);
    return mask;
  }

  /** Those of the style that set an attribute. */
  private synchronized int changes(Resources resources, int attr) {
    Applied from = null;
    for (int i = applied.size() - 1; i >= 0; i--) {
      Applied a = applied.get(i);
      if (!a.values(resources).containsKey(attr)) continue;
      from = a;
      if (a.force) break; // it replaced what the ones before set
    }
    return from == null || from.fixed != null ? 0 : resources.styleChanges(from.style);
  }

  synchronized Value attribute(Resources resources, int attr) {
    Object now = resources.configuration();
    if (!now.equals(configuration)) {
      Map<Integer, Value> next = new HashMap<>();
      for (Applied a : applied) {
        if (a.force) next.putAll(a.values(resources));
        else a.values(resources).forEach(next::putIfAbsent);
      }
      values = next;
      configuration = now;
    }
    Value v = values.get(attr);
    return v != null && v.type() == 0 && v.data() == 0 ? null : v;
  }

  /** Changes are those of the references on the way to the last ID. */
  record Resolved(Value value, int id, String text, int changes) {
    Resolved(Value value, int id, String text) { this(value, id, text, 0); }
    int changing(Resources resources) { return id == 0 ? changes : changes | resources.changing(id); }
    void put(Resources resources, Obj target) {
      if (target.fields == null) target.fields = new HashMap<>();
      target.fields.put("type", value.type());
      target.fields.put("data", value.data());
      target.fields.put("assetCookie", id >>> 24 == 1 ? 1 : 2);
      target.fields.put("resourceId", id);
      target.fields.put("string", text);
      target.fields.put("density", id == 0 || value.type() != 3 ? 0 : resources.folder(id));
      target.fields.put("changingConfigurations", changing(resources));
    }
  }

  Resolved resolve(Resources resources, Value value, boolean references) {
    int id = 0, changes = 0;
    for (int n = 0; n < 32 && value != null; n++) {
      if (value.type() == 2) {
        value = value.data() == 0 ? null : attribute(resources, value.data());
        continue;
      }
      if ((value.type() == 1 || value.type() == 7) && references) {
        if (value.data() == 0) return null;
        if (id != 0) changes |= resources.changing(id);
        id = value.data();
        Value result = resources.rawValue(id);
        if (result != null) {
          value = result;
          continue;
        }
      }
      return new Resolved(value, id, value.type() == 3 ? resources.string(value.data()) : null, changes);
    }
    return null;
  }

  // XML has its own string pool. Only values loaded through resource references
  // belong to resources.arsc, so keep the literal when reading the XML directly.
  record Attributes(Themes theme, int[] keys, Layouts.Attributes xml, int defaultStyle, Map<Integer, Resolved> seen, int explicit) {
    Attributes(Themes theme, int[] keys, Layouts.Attributes xml, int defaultStyle, Resources resources) {
      this(theme, keys, xml, defaultStyle, new HashMap<>(), explicit(theme, xml, resources));
    }

    private static int explicit(Themes theme, Layouts.Attributes xml, Resources resources) {
      Layouts.Attr a = xml == null ? null : xml.byName("style");
      if (a == null || a.namespace() != null) return 0;
      if (a.value().type() == 1) return a.value().data();
      if (a.value().type() != 2) return 0;
      Value v = theme.attribute(resources, a.value().data());
      for (int n = 0; n < 16 && v != null && v.type() == 2; n++) v = theme.attribute(resources, v.data());
      return v != null && v.type() == 1 ? v.data() : 0;
    }

    Resolved get(Resources resources, int index) { return key(resources, keys[index]); }

    Resolved key(Resources resources, int key) {
      if (key == 0) return null;
      if (seen.containsKey(key)) return seen.get(key);
      Resolved result = find(resources, key);
      seen.put(key, result);
      return result;
    }

    /** The style that set a value. 0 for one of the tag itself or the theme. */
    int origin(Resources resources, int index) {
      int key = keys[index];
      if (xml != null && xml.get(key) != null) return 0;
      int from = explicit == 0 ? 0 : resources.origin(explicit, key);
      return from != 0 || defaultStyle == 0 ? from : resources.origin(defaultStyle, key);
    }

    void named(Resources resources, java.util.function.IntConsumer each) {
      java.util.Map<Integer, Value> own = xml == null || explicit == 0 ? Map.of() : resources.style(explicit), basis = defaultStyle == 0 ? Map.of() : resources.style(defaultStyle);
      if (xml != null) for (Layouts.Attr a : List.copyOf(xml.items)) if (a.id() != 0) each.accept(a.id());
      for (int key : own.keySet()) if (xml.get(key) == null) each.accept(key);
      for (int key : basis.keySet()) if (!own.containsKey(key) && (xml == null || xml.get(key) == null)) each.accept(key);
    }

    private Resolved find(Resources resources, int key) {
      Value value = null;
      if (xml != null) {
        value = xml.get(key);
        if (value != null && value.type() == 3) return new Resolved(value, 0, xml.text(key));
        if (value == null && explicit != 0) value = resources.style(explicit).get(key);
      }
      if (value == null && defaultStyle != 0) value = resources.style(defaultStyle).get(key);
      if (value == null) value = theme.attribute(resources, key);
      return theme.resolve(resources, value, true);
    }
  }

  static Attributes attributes(Vm vm, Themes theme, Object set, int[] keys, int attr, int style) {
    if (attr != 0) {
      Value v = theme.attribute(vm.resources, attr);
      for (int n = 0; n < 16 && v != null && v.type() == 2; n++) v = theme.attribute(vm.resources, v.data());
      if (v != null && v.type() == 1 && v.data() != 0) style = v.data();
    }
    Layouts.Attributes xml = set instanceof Obj o && o.data instanceof Layouts.Attributes attrs ? attrs
        : set instanceof Obj o && o.data instanceof Layouts.Pull parser ? parser.attributes() : null;
    return new Attributes(theme, keys, xml, style, vm.resources);
  }

  static boolean handles(String owner, String method) {
    return owner.equals(THEME) || owner.equals(VALUE) || owner.equals(ARRAY)
        || owner.equals("Landroid/content/res/Resources;") && method.equals("getValue(ILandroid/util/TypedValue;Z)V")
        || method.equals("obtainAttributes(Landroid/util/AttributeSet;[I)" + ARRAY)
        || method.equals("obtainTypedArray(I)" + ARRAY) || method.equals("newTheme()" + THEME) || method.startsWith("obtainStyledAttributes(")
        || method.equals("getTheme()" + THEME);
  }

  static Object invoke(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (method.equals("getResources()Landroid/content/res/Resources;"))
      return vm.framework.context.instance("Landroid/content/res/Resources;");
    if (method.equals("newTheme()" + THEME)) return create();
    if (method.equals("obtainTypedArray(I)" + ARRAY)) {
      Value[] items = vm.resources.array((int) a[0]);
      Themes none = new Themes();
      Map<Integer, Resolved> values = new HashMap<>();
      for (int i = 0; i < items.length; i++) values.put(i + 1, items[i].type() == 2 ? new Resolved(items[i], 0, null) : none.resolve(vm.resources, items[i], true));
      Obj array = new Obj(ARRAY);
      array.data = new Attributes(none, java.util.stream.IntStream.rangeClosed(1, items.length).toArray(), null, 0, values, 0);
      return array;
    }
    if (method.equals("getValue(ILandroid/util/TypedValue;Z)V")) {
      int id = (int) a[0];
      Value value = (int) a[2] == 0 ? vm.resources.rawValue(id) : vm.resources.resolve(id, 0);
      if (value == null) throw vm.resources.missing(id);
      new Resolved(value, id, value.type() == 3 ? vm.resources.string(value.data()) : null).put(vm.resources, (Obj) a[1]);
      return null;
    }
    if (method.equals("getTheme()" + THEME)) {
      if (owner.equals("Landroid/content/ContextWrapper;") && self.data instanceof Obj base)
        return vm.call(base, "getTheme", "()" + THEME);
      Obj theme = current(self);
      ((Themes) theme.data).unset(vm.framework.targetSdk());
      return theme;
    }
    if (owner.equals(VALUE)) {
      if (method.equals("<init>()V")) {
        self.fields = new HashMap<>();
        return null;
      }
    } else if (owner.equals(ARRAY)) {
      Attributes attrs = (Attributes) self.data;
      if (attrs == null) throw new Vm.Thrown(new RuntimeException("TypedArray recycled"));
      if (method.equals("recycle()V") || method.equals("close()V")) {
        self.data = null;
        return null;
      }
      if (method.equals("length()I")) return attrs.keys.length;
      if (method.equals("getIndexCount()I") || method.equals("getIndex(I)I")) {
        int count = 0;
        for (int i = 0; i < attrs.keys.length; i++) {
          if (attrs.get(vm.resources, i) == null) continue;
          if (a.length == 1 && (int) a[0] == count) return i;
          count++;
        }
        if (a.length != 0) throw new Vm.Thrown(new IndexOutOfBoundsException((int) a[0]));
        return count;
      }
      Resolved item = a.length == 0 ? null : attrs.get(vm.resources, (int) a[0]);
      int type = item == null ? 0 : item.value.type();
      int data = item == null ? 0 : item.value.data();
      switch (method) {
        case "hasValue(I)Z" -> { return type == 0 ? 0 : 1; }
        case "getColorStateList(I)" + Colors.LIST -> {
          if (item == null) return null;
          if (type >= 28 && type <= 31) return Colors.single(data);
          if (item.id == 0) return null;
          return Colors.load(vm, item.id, attrs.theme.peer());
        }
        case "getDrawable(I)Landroid/graphics/drawable/Drawable;" -> {
          if (item == null) return null;
          if (type >= 28 && type <= 31) return Drawables.vmColor(vm, data);
          return item.id == 0 ? null : Attrs.drawable(vm, attrs.theme, item.id);
        }
        case "getType(I)I" -> { return type; }
        case "peekValue(I)Landroid/util/TypedValue;" -> {
          if (item == null) return null;
          Obj out = new Obj(VALUE);
          item.put(vm.resources, out);
          return out;
        }
        case "getFloat(IF)F" -> { return type == 4 ? data : type >= 16 ? (Object) Float.floatToIntBits(data) : a[1]; }
        case "getFraction(IIIF)F" -> {
          return type != 6 ? a[3] : (Object) Float.floatToIntBits(Resources.pixels(data & ~15) * (int) a[(data & 15) == 0 ? 1 : 2]);
        }
        case "hasValueOrEmpty(I)Z" -> { return item == null ? 0 : 1; }
        case "getNonResourceString(I)Ljava/lang/String;" -> { return item == null || item.id != 0 ? null : item.text; }
        case "getSourceResourceId(II)I" -> {
          int from = item == null ? 0 : attrs.origin(vm.resources, (int) a[0]);
          return from == 0 ? a[1] : from;
        }
        case "getTextArray(I)[Ljava/lang/CharSequence;" -> {
          return item == null || item.id == 0 ? null : vm.resources.lookup(null, "getTextArray(I)[Ljava/lang/CharSequence;", new Object[]{item.id});
        }
        case "getFont(I)Landroid/graphics/Typeface;" -> {
          return item == null ? null : vm.call(vm.framework.context.instance("Landroid/content/res/Resources;"),
              "getFont", "(I)Landroid/graphics/Typeface;", item.id);
        }
        case "getChangingConfigurations()I" -> {
          int mask = 0;
          for (int i = 0; i < attrs.keys.length; i++) {
            Resolved r = attrs.get(vm.resources, i);
            if (r != null) mask |= r.changing(vm.resources);
          }
          return mask;
        }
        case "getPositionDescription()Ljava/lang/String;" -> { return "Binary XML"; }
        case "getLayoutDimension(II)I", "getDimensionPixelSize(II)I", "getDimensionPixelOffset(II)I", "getDimension(IF)F" -> {
          if (type >= 16 && method.startsWith("getLayoutDimension")) return data;
          if (type != 5) return a[1];
          float px = Resources.pixels(data);
          if (method.equals("getDimension(IF)F")) return Float.floatToIntBits(px);
          if (method.equals("getDimensionPixelOffset(II)I")) return (int) px;
          int size = (int) (px + Math.copySign(.5f, px));
          return size == 0 && px != 0 ? (int) Math.signum(px) : size;
        }
        case "getBoolean(IZ)Z" -> { return type < 16 ? a[1] : data == 0 ? 0 : 1; }
        case "getInt(II)I", "getInteger(II)I" -> { return type < 16 ? a[1] : data; }
        case "getColor(II)I" -> {
          if (type == 0) return a[1];
          if (type >= 16 && type <= 31) return data;
          // A list of colours by state answers with the one for no state at all.
          if (type == 3 && item.id != 0) return Colors.defaultColor(Colors.load(vm, item.id, attrs.theme.peer()));
          throw new Vm.Thrown(new UnsupportedOperationException("Can't convert value at index " + a[0] + " to color: type=0x" + Integer.toHexString(type)));
        }
        case "getResourceId(II)I" -> { return item == null || item.id == 0 ? a[1] : item.id; }
        case "getString(I)Ljava/lang/String;" -> { return item == null ? null : item.text != null ? item.text : Resources.coerce(item.value); }
        case "getText(I)Ljava/lang/CharSequence;" -> {
          return item == null ? null : item.text == null ? Resources.coerce(item.value)
              : item.id != 0 && type == 3 ? vm.resources.styled(data) : item.text;
        }
        case "getValue(ILandroid/util/TypedValue;)Z" -> {
          if (item == null) return 0;
          item.put(vm.resources, (Obj) a[1]);
          return 1;
        }
      }
    } else {
      boolean plain = method.startsWith("obtainAttributes(");
      Obj peer = plain ? create() : owner.equals(THEME) ? self : (Obj) vm.call(self, "getTheme", "()" + THEME);
      Themes theme = (Themes) peer.data;
      if (plain || method.startsWith("obtainStyledAttributes(")) {
        int style = a.length == 2 && a[0] instanceof Integer i ? i : 0;
        int[] keys = (int[]) a[a.length == 1 ? 0 : 1];
        Obj array = new Obj(ARRAY);
        Attributes attrs = attributes(vm, theme, a[0], keys, a.length == 4 ? (int) a[2] : 0, a.length == 4 ? (int) a[3] : style);
        // The array holds the values of this moment: a style applied to the theme later does not reach it.
        for (int key : keys) attrs.key(vm.resources, key);
        array.data = attrs;
        return array;
      }
      switch (method) {
        case "applyStyle(IZ)V" -> { theme.apply((int) a[0], (int) a[1] != 0); return null; }
        case "setTo(" + THEME + ")V" -> {
          Themes other = (Themes) ((Obj) a[0]).data;
          if (theme != other) theme.copy(vm.resources, other, Resources.same(theme.scope, other.scope));
          return null;
        }
        // The next lookup already rebuilds the values when the configuration changed.
        case "rebase()V" -> { return null; }
        case "resolveAttribute(ILandroid/util/TypedValue;Z)Z" -> {
          Resolved value = theme.resolve(vm.resources, theme.attribute(vm.resources, (int) a[0]), (int) a[2] != 0);
          if (value == null) return 0;
          value.put(vm.resources, (Obj) a[1]);
          ((Obj) a[1]).fields.merge("changingConfigurations", theme.changes(vm.resources, (int) a[0]), (had, more) -> (int) had | (int) more);
          return 1;
        }
        case "getChangingConfigurations()I" -> { return theme.changes(vm.resources); }
        case "getExplicitStyle(Landroid/util/AttributeSet;)I" -> {
          return a[0] == null ? 0 : attributes(vm, theme, a[0], new int[0], 0, 0).explicit;
        }
      }
    }
    throw new UnsupportedOperationException(owner + "." + method);
  }
}
