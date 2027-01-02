package dev.apksim.art;

import dev.apksim.art.Resources.Value;
import dev.apksim.art.Themes.Resolved;
import dev.apksim.art.Vm.Obj;

/** Styled attributes for host widgets: XML first, then style, the theme's default style and the theme itself. */
final class Attrs {
  private final Vm vm;
  private final Themes theme;
  private final Themes.Attributes values;
  final Layouts.Attributes xml;

  Attrs(Vm vm, Obj context, Object set, int attr, int style) { this(vm, Themes.of(vm, context), set, attr, style); }

  Attrs(Vm vm, Themes theme, Object set, int attr, int style) {
    this.vm = vm;
    this.theme = theme;
    values = Themes.attributes(vm, theme, set, null, attr, style);
    xml = values.xml();
  }

  /** The attributes of one style, without any XML. */
  static Attrs style(Vm vm, Obj context, int style) { return new Attrs(vm, context, null, 0, style); }

  /** The attributes of one element of an XML resource. */
  static Attrs tag(Vm vm, Obj context, Layouts.Tag tag) {
    Obj set = new Obj("Landroid/util/AttributeSet;");
    set.data = tag.attrs();
    return context == null ? new Attrs(vm, new Themes(), set, 0, 0) : new Attrs(vm, context, set, 0, 0);
  }

  Resolved get(int key) { return values.key(vm.resources, key); }
  /** The attributes the element's XML, its style and its default style name, each once. */
  void named(java.util.function.IntConsumer each) { values.named(vm.resources, each); }
  boolean has(int key) { return get(key) != null; }

  static int round(float px) {
    int size = (int) (px + Math.copySign(.5f, px));
    return size == 0 && px != 0 ? (int) Math.signum(px) : size;
  }

  int px(int key, int fallback) {
    Resolved r = get(key);
    if (r == null) return fallback;
    return r.value().type() == 5 ? round(Resources.pixels(r.value().data())) : fallback;
  }

  /** A layout size: a dimension, or MATCH_PARENT or WRAP_CONTENT as a plain number. */
  int size(int key, int fallback) {
    Resolved r = get(key);
    return r != null && r.value().type() >= 16 && r.value().type() <= 31 ? r.value().data() : px(key, fallback);
  }

  float f(int key, float fallback) {
    Resolved r = get(key);
    if (r == null) return fallback;
    int type = r.value().type(), data = r.value().data();
    return type == 4 ? Float.intBitsToFloat(data) : type == 5 ? Resources.pixels(data) : type >= 16 && type <= 31 ? data : fallback;
  }

  /** A fraction such as 50%, or a plain float. */
  float fraction(int key, float fallback) {
    Resolved r = get(key);
    return r != null && r.value().type() == 6 ? Resources.pixels(r.value().data() & ~15) : f(key, fallback);
  }

  int i(int key, int fallback) {
    Resolved r = get(key);
    return r == null || r.value().type() < 16 || r.value().type() > 31 ? fallback : r.value().data();
  }

  boolean b(int key, boolean fallback) { return i(key, fallback ? 1 : 0) != 0; }

  int res(int key, int fallback) {
    Resolved r = get(key);
    return r == null || r.id() == 0 ? fallback : r.id();
  }

  String string(int key) {
    Resolved r = get(key);
    return r == null ? null : r.text() != null ? r.text() : Resources.coerce(r.value());
  }

  Object text(int key) {
    Resolved r = get(key);
    if (r == null) return null;
    return r.id() != 0 && r.value().type() == 3 ? vm.resources.styled(r.value().data()) : string(key);
  }

  int color(int key, int fallback) {
    Obj list = colors(key);
    return list == null ? fallback : Colors.defaultColor(list);
  }

  Obj colors(int key) {
    Resolved r = get(key);
    if (r == null) return null;
    int type = r.value().type();
    if (type >= 28 && type <= 31) return Colors.single(r.value().data());
    return r.id() == 0 || type != 3 ? null : Colors.load(vm, r.id(), theme.peer());
  }

  Obj drawable(int key) {
    Resolved r = get(key);
    if (r == null) return null;
    int type = r.value().type();
    if (type >= 28 && type <= 31) return Drawables.vmColor(vm, r.value().data());
    return r.id() == 0 || type != 3 ? null : drawable(vm, theme, r.id());
  }

  /** A drawable by a theme, from the resources that the theme is for. */
  static Obj drawable(Vm vm, Themes theme, int id) {
    if (id == 0) return null;
    if (theme.scope == null) return Drawables.load(vm, id, theme.peer());
    Resources.Entered before = vm.resources.enter(theme.scope);
    try { return Drawables.load(vm, id, theme.peer()); } finally { vm.resources.leave(before); }
  }

  /** A tint mode's number in XML as a PorterDuff.Mode; null for none. */
  static Obj mode(Vm vm, int mode) {
    String name = switch (mode) { case 3 -> "SRC_OVER"; case 5 -> "SRC_IN"; case 9 -> "SRC_ATOP"; case 14 -> "MULTIPLY"; case 15 -> "SCREEN"; case 16 -> "ADD"; default -> null; };
    return name == null ? null : Traits.enumOf(vm, "Landroid/graphics/PorterDuff$Mode;", name);
  }
}
