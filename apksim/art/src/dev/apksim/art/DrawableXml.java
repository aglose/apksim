package dev.apksim.art;

import dev.apksim.art.Layouts.Tag;
import dev.apksim.art.Resources.Value;
import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.io.InputStream;
import java.io.UncheckedIOException;
import java.lang.ref.SoftReference;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/** One element of a drawable's XML with its attributes resolved through a theme, and loading by resource ID. */
final class DrawableXml {
  final Vm vm;
  final Obj theme;
  final Tag tag;
  final int source, depth;

  DrawableXml(Vm vm, Obj theme, Tag tag, int source, int depth) {
    if (depth > 24) throw new Vm.Thrown(new IllegalStateException("drawable nested too deeply"));
    this.vm = vm;
    this.theme = theme;
    this.tag = tag;
    this.source = source;
    this.depth = depth;
  }

  /** From the arguments of Drawable.inflate: resources, parser, attributes and possibly a theme. */
  static DrawableXml of(Vm vm, Object[] a) {
    if (!(a[1] instanceof Obj p && p.data instanceof Layouts.Pull pull)) throw new UnsupportedOperationException("drawable from a text XML parser");
    return new DrawableXml(vm, a.length > 3 ? (Obj) a[3] : null, pull.take(), 0, 0);
  }

  DrawableXml child(Tag tag) { return new DrawableXml(vm, theme, tag, source, depth + 1); }
  List<DrawableXml> children() { return tag.children().stream().map(this::child).toList(); }
  String name() { return tag.name(); }

  // ---- attributes ----

  private record Found(Value value, int id, String text) {}

  private Found find(String key) {
    var attr = tag.attrs().byName(key);
    if (attr == null) return null;
    Value v = attr.value();
    int id = 0;
    for (int i = 0; i < 16 && v != null; i++) {
      if (v.type() == 2) {
        Obj out = theme == null ? null : vm.construct(Themes.VALUE);
        if (out == null || (int) vm.call(theme, "resolveAttribute", "(I" + Themes.VALUE + "Z)Z", v.data(), out, 1) == 0) return null;
        int from = (int) out.fields.getOrDefault("resourceId", 0);
        if (from != 0) id = from;
        v = new Value((int) out.fields.get("type"), (int) out.fields.get("data"));
        return v.type() == 0 ? null : new Found(v, id, (String) out.fields.get("string"));
      }
      if (v.type() == 1) {
        if (v.data() == 0) return null; // @null
        id = v.data();
        v = vm.resources.resolve(id, 0);
        if (v != null && v.type() == 3) return new Found(v, id, vm.resources.string(v.data()));
        continue;
      }
      return v.type() == 0 ? null : new Found(v, id, v.type() == 3 ? attr.literal() : null);
    }
    return null;
  }

  boolean has(String key) { return find(key) != null; }
  int id(String key) { Found f = find(key); return f == null ? 0 : f.id; }
  /** The literal resource ID of android:id, which names nothing in the table. */
  int identity() { return tag.attrs().ref("id", -1); }

  float number(String key, float missing) {
    Found f = find(key);
    if (f == null) return missing;
    return switch (f.value.type()) {
      case 4 -> Float.intBitsToFloat(f.value.data());
      case 5 -> Resources.pixels(f.value.data());
      case 3 -> missing;
      default -> f.value.data();
    };
  }
  int whole(String key, int missing) { return Math.round(number(key, missing)); }
  /** getDimensionPixelSize: at least one pixel for any positive size. */
  int size(String key, int missing) {
    Found f = find(key);
    if (f == null) return missing;
    float v = number(key, missing);
    int out = Math.round(v);
    return out == 0 && v > 0 ? 1 : out;
  }
  int offset(String key, int missing) { return find(key) == null ? missing : (int) number(key, missing); }
  boolean flag(String key, boolean missing) { Found f = find(key); return f == null ? missing : f.value.data() != 0; }
  /** A fraction, or null when the attribute is absent or another type. {fraction, 1 for a percentage of the parent}. */
  float[] fraction(String key) {
    Found f = find(key);
    return f == null || f.value.type() != 6 ? null
        : new float[]{Resources.pixels(f.value.data() & ~15), f.value.data() & 15};
  }
  String text(String key) { Found f = find(key); return f == null ? null : f.text; }

  int color(String key, int missing) {
    Obj list = colors(key);
    return list == null ? missing : Colors.defaultColor(list);
  }
  Obj colors(String key) {
    Found f = find(key);
    if (f == null) return null;
    int type = f.value.type();
    if (type >= 28 && type <= 31) return Colors.single(f.value.data());
    return type == 3 && f.id != 0 ? Colors.load(vm, f.id, theme) : null;
  }
  /** A color, a drawable resource, or null. */
  Obj drawable(String key) {
    Found f = find(key);
    if (f == null) return null;
    int type = f.value.type();
    if (type >= 28 && type <= 31) return Drawables.vmColor(vm, f.value.data());
    return f.id == 0 ? null : load(vm, f.id, theme, depth + 1);
  }
  /** The drawable attribute, or else the first element inside. */
  Obj content() {
    Obj d = drawable("drawable");
    if (d != null || tag.children().isEmpty()) return d;
    return child(tag.children().get(0)).make();
  }
  Tag open(int id) { return Layouts.read(vm, id); }

  /** state_... attributes as Android's positive and negative state IDs. */
  int[] states() {
    return tag.attrs().items.stream().filter(a -> a.name().startsWith("state_"))
        .mapToInt(a -> a.value().data() == 0 ? -a.id() : a.id()).toArray();
  }

  /** Attributes several kinds share. */
  void common(Drawables d) {
    if (has("tint")) d.setTint(colors("tint"));
    if (has("tintMode")) d.setTintMode(Blend.attribute(whole("tintMode", 5)));
    if (has("alpha")) d.setAlpha(Math.max(0, Math.min(255, Math.round(number("alpha", 1) * 255))));
    d.visible = flag("visible", true);
  }

  // ---- loading ----

  Obj make() {
    Drawables d;
    String type;
    switch (element()) {
      case SCALED -> { type = "AnimationDrawable"; d = new ContainerDrawables.Scaled(); } // Animatable too
      case "selector" -> { type = "StateListDrawable"; d = new ContainerDrawables.States(); }
      case "animated-selector" -> { type = "AnimatedStateListDrawable"; d = new ContainerDrawables.Animated(); }
      case "level-list" -> { type = "LevelListDrawable"; d = new ContainerDrawables.Levels(); }
      case "layer-list" -> { type = "LayerDrawable"; d = new LayerDrawables(); }
      case "transition" -> { type = "TransitionDrawable"; d = new LayerDrawables.Transition(); }
      case "ripple" -> { type = "RippleDrawable"; d = new LayerDrawables.Ripple(); }
      case "adaptive-icon" -> { type = "AdaptiveIconDrawable"; d = new LayerDrawables.Adaptive(); }
      case "color" -> { type = "ColorDrawable"; d = new ImageDrawables.Plain(0); }
      case "shape" -> { type = "GradientDrawable"; d = new GradientDrawables(); }
      case "vector" -> { type = "VectorDrawable"; d = new VectorDrawables(); }
      case "animated-vector" -> { type = "AnimatedVectorDrawable"; d = new VectorDrawables.Animated(); }
      case "scale" -> { type = "ScaleDrawable"; d = new WrapperDrawables.Scale(); }
      case "clip" -> { type = "ClipDrawable"; d = new WrapperDrawables.Clip(); }
      case "rotate" -> { type = "RotateDrawable"; d = new WrapperDrawables.Rotate(); }
      case "animated-rotate" -> { type = "RotateDrawable"; d = new WrapperDrawables.Spin(); }
      case "inset" -> { type = "InsetDrawable"; d = new WrapperDrawables.Inset(); }
      case "animation-list" -> { type = "AnimationDrawable"; d = new ContainerDrawables.Frames(); }
      case "bitmap" -> { type = "BitmapDrawable"; d = new ImageDrawables.Bitmap(null); }
      case "nine-patch" -> { type = "NinePatchDrawable"; d = new ImageDrawables.Nine(); }
      case "animated-image" -> { type = "AnimatedImageDrawable"; d = new ImageDrawables.Movie(null, 0, 0); }
      default -> { return custom(); }
    }
    Obj peer = Drawables.wrap(vm, type, d);
    d.inflate(this);
    return peer;
  }

  /** The platform's spinners use a class that apps cannot name. */
  private static final String SCALED = "com.android.internal.graphics.drawable.AnimationScaleListDrawable";

  /** The element's name, or the class in &lt;drawable class="..."&gt;. */
  private String element() {
    var attr = tag.attrs().byName("class");
    return name().equals("drawable") && attr != null ? attr.string() : name();
  }

  /** A class of the app. */
  private Obj custom() {
    String name = element();
    if (name.indexOf('.') < 0) throw new UnsupportedOperationException("drawable <" + name() + ">");
    Obj made = vm.construct("L" + name.replace('.', '/') + ";");
    Obj parser = Layouts.Pull.over(vm, tag);
    vm.call(made, "inflate", "(Landroid/content/res/Resources;Lorg/xmlpull/v1/XmlPullParser;Landroid/util/AttributeSet;"
        + Themes.THEME + ")V", vm.framework.context.instance("Landroid/content/res/Resources;"), parser, parser, theme);
    return made;
  }

  /** Decoded bitmaps by resource. Drawables from one resource share pixels, which are immutable. */
  private static final class Decoded {
    final Map<String, SoftReference<Obj>> bitmaps = new ConcurrentHashMap<>();
  }

  static Obj load(Vm vm, int id, Obj theme, int depth) {
    if (depth > 24) throw vm.resources.missing(id);
    Value v = vm.resources.resolve(id, 0);
    if (v == null) throw vm.resources.missing(id);
    if (v.type() >= 28 && v.type() <= 31) return Drawables.vmColor(vm, v.data());
    if (v.type() != 3) throw vm.resources.missing(id);
    String path = vm.resources.string(v.data());
    if (path.endsWith(".xml")) {
      Tag tag = Layouts.read(vm, id);
      // A color state list is not a drawable, but res/color files are legal wherever a drawable is.
      if (path.startsWith("res/color")) {
        Obj list = Colors.load(vm, id, theme);
        return Drawables.wrap(vm, "ColorStateListDrawable", new ImageDrawables.States(list));
      }
      return new DrawableXml(vm, theme, tag, id, depth).make();
    }
    Map<String, SoftReference<Obj>> cache = vm.state(Decoded.class, k -> new Decoded()).bitmaps;
    String key = Resources.units().dpi() + ":" + v.data(); // the string names the APK, and another configuration may choose another file
    SoftReference<Obj> held = cache.get(key);
    Obj bitmap = held == null ? null : held.get();
    if (bitmap == null || bitmap.data instanceof Bitmaps.Gone) {
      byte[] bytes = bytes(vm, id);
      Images.Movie movie = movie(bytes);
      if (movie != null) {
        int from = density(vm, id);
        double k = from <= 0 ? 1 : (double) Resources.units().dpi() / from;
        var first = movie.frames().get(0).pixels();
        return Drawables.movie(vm, movie, (int) (first.getWidth() * k + .5), (int) (first.getHeight() * k + .5));
      }
      bitmap = Bitmaps.resource(vm, bytes, density(vm, id));
      if (bitmap == null) throw vm.resources.missing(id);
      cache.put(key, new SoftReference<>(bitmap));
    }
    return Bitmaps.image(bitmap) instanceof Bitmaps.Pixels p && p.patch != null
        ? Drawables.wrap(vm, "NinePatchDrawable", new ImageDrawables.Nine(bitmap, p.patch, Resources.units().dpi())) : Drawables.bitmap(vm, bitmap);
  }

  private static int density(Vm vm, int id) { return vm.resources.density(id); }

  private static Images.Movie movie(byte[] bytes) {
    String mime = Images.mime(bytes);
    if (!"image/gif".equals(mime) && !"image/webp".equals(mime)) return null;
    try {
      Images.Movie movie = Images.movie(bytes);
      return movie == null || movie.frames().size() < 2 ? null : movie;
    } catch (IOException e) { return null; }
  }

  static byte[] bytes(Vm vm, int id) {
    try (InputStream in = vm.resources.file(id)) {
      if (in == null) throw vm.resources.missing(id);
      return in.readAllBytes();
    } catch (IOException e) { throw new UncheckedIOException(e); }
  }

  // ---- static methods of the platform types ----

  static Object statics(Vm vm, String owner, String name, String method, Object[] a) {
    switch (name) {
      case "createFromXml", "createFromXmlInner" -> {
        if (!(((Obj) a[1]).data instanceof Layouts.Pull pull)) throw new UnsupportedOperationException("drawable from a text XML parser");
        int last = name.endsWith("Inner") ? 3 : 2;
        return new DrawableXml(vm, a.length > last ? (Obj) a[last] : null, pull.take(), 0, 0).make();
      }
      case "createFromStream", "createFromResourceStream" -> {
        Object in = a[name.equals("createFromStream") ? 0 : 2];
        if (in == null) return null;
        try { return bitmap(vm, Bitmaps.stream(vm, in).readAllBytes()); }
        catch (IOException e) { return null; }
      }
      case "createFromPath" -> {
        if (a[0] == null) return null;
        Object bitmap = vm.callStatic("Landroid/graphics/BitmapFactory;", "decodeFile", "(Ljava/lang/String;)Landroid/graphics/Bitmap;", a[0]);
        return bitmap == null ? null : Drawables.bitmap(vm, (Obj) bitmap);
      }
      case "resolveOpacity" -> { return opacity((int) a[0], (int) a[1]); }
      case "getExtraInsetFraction" -> { return Gfx.bits(.25); }
      default -> throw new UnsupportedOperationException(owner + "." + method);
    }
  }

  /** The least that both can promise: unknown, then translucent, transparent, opaque. */
  static int opacity(int p, int q) {
    return p == q ? p : p == 0 || q == 0 ? 0 : p == -3 || q == -3 ? -3 : p == -2 || q == -2 ? -2 : -1;
  }

  private static Obj bitmap(Vm vm, byte[] bytes) {
    Obj bitmap = Bitmaps.resource(vm, bytes, 0);
    return bitmap == null ? null : Drawables.bitmap(vm, bitmap);
  }
}
