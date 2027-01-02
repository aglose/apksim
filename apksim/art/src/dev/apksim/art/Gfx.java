package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;

/** Sends android.graphics calls to the file that implements each type, and converts argument words. */
final class Gfx {
  static final String PAINT = "Landroid/graphics/Paint;", TEXT_PAINT = "Landroid/text/TextPaint;";

  private interface Subject {
    Object call(Vm vm, String owner, Obj self, String name, String method, Object[] a);
  }

  private static final Map<String, Subject> SUBJECTS = new HashMap<>();

  /** Names of the methods called so far, which keep their hash codes. */
  private static final Map<String, String> NAMES = new java.util.concurrent.ConcurrentHashMap<>();

  private static void on(Subject subject, String... types) {
    for (String type : types) SUBJECTS.put(type.startsWith("Landroid/") ? type : "Landroid/graphics/" + type + ";", subject);
  }

  static {
    on((vm, owner, self, name, method, a) -> Geometry.invoke(vm, owner, self, method, a), "Rect", "RectF", "Point", "PointF", "Insets");
    on((vm, owner, self, name, method, a) -> Mat.invoke(vm, self, method, a), "Matrix");
    on((vm, owner, self, name, method, a) -> Mat.Camera.invoke(vm, self, method, a), "Camera");
    on((vm, owner, self, name, method, a) -> Tones.invoke(vm, self, method, a), "Color");
    on((vm, owner, self, name, method, a) -> Tones.space(vm, owner, self, method, a), "ColorSpace", "ColorSpace$Rgb");
    on((vm, owner, self, name, method, a) -> Blend.filter(vm, owner, self, method, a), "ColorFilter", "PorterDuffColorFilter",
        "BlendModeColorFilter", "ColorMatrixColorFilter", "LightingColorFilter", "Xfermode", "PorterDuffXfermode");
    on((vm, owner, self, name, method, a) -> Blend.colorMatrix(self, method, a), "ColorMatrix");
    on((vm, owner, self, name, method, a) -> Shading.invoke(vm, owner, self, method, a), "Shader", "LinearGradient", "RadialGradient",
        "SweepGradient", "BitmapShader", "ComposeShader");
    on((vm, owner, self, name, method, a) -> {
      Object out = Shader.invoke(self, method, a);
      return out == Platform.MISSING ? Shading.invoke(vm, owner, self, method, a) : out;
    }, "RuntimeShader");
    on((vm, owner, self, name, method, a) -> Paths.invoke(vm, self, name, method, a), "Path");
    on((vm, owner, self, name, method, a) -> Paths.iterator(vm, self, name, method, a), "PathIterator", "PathIterator$Segment");
    on((vm, owner, self, name, method, a) -> Paths.measure(self, name, method, a), "PathMeasure");
    on((vm, owner, self, name, method, a) -> Paths.effect(vm, owner, self, method, a), "PathEffect", "DashPathEffect", "CornerPathEffect",
        "DiscretePathEffect", "PathDashPathEffect", "ComposePathEffect", "SumPathEffect");
    on((vm, owner, self, name, method, a) -> Paths.region(vm, self, name, method, a), "Region");
    on((vm, owner, self, name, method, a) -> Paths.regions(self, name, method, a), "RegionIterator");
    on((vm, owner, self, name, method, a) -> Paths.outline(self, name, method, a), "Outline");
    on((vm, owner, self, name, method, a) -> Effects.maskFilter(owner, self, method, a), "MaskFilter", "BlurMaskFilter");
    on((vm, owner, self, name, method, a) -> Effects.invoke(vm, self, name, method, a), "RenderEffect");
    on((vm, owner, self, name, method, a) -> RenderNodes.invoke(vm, self, name, method, a), "RenderNode");
    on((vm, owner, self, name, method, a) -> RenderNodes.picture(self, name, method, a), "Picture");
    on(GuestCanvas::invoke, "Canvas", "RecordingCanvas");
    on(GuestPaint::invoke, "Paint", TEXT_PAINT);
    on(Bitmaps::invoke, "Bitmap", "BitmapFactory", "BitmapFactory$Options", "BitmapRegionDecoder", "NinePatch");
    on(Drawables::invoke, "drawable/Drawable", "drawable/Drawable$ConstantState", "drawable/ColorDrawable", "drawable/ColorStateListDrawable",
        "drawable/BitmapDrawable", "drawable/NinePatchDrawable", "drawable/ShapeDrawable", "drawable/PaintDrawable", "drawable/PictureDrawable",
        "drawable/AnimatedImageDrawable", "drawable/GradientDrawable", "drawable/LayerDrawable", "drawable/TransitionDrawable",
        "drawable/RippleDrawable", "drawable/AdaptiveIconDrawable", "drawable/DrawableWrapper", "drawable/InsetDrawable", "drawable/ClipDrawable",
        "drawable/ScaleDrawable", "drawable/RotateDrawable", "drawable/DrawableContainer", "drawable/StateListDrawable", "drawable/LevelListDrawable",
        "drawable/AnimationDrawable", "drawable/AnimatedStateListDrawable", "drawable/VectorDrawable", "drawable/AnimatedVectorDrawable");
    on(Precomputed::invoke, Precomputed.TYPE, Precomputed.PARAMS, Precomputed.BUILDER);
    on(ImageDrawables::shape, ImageDrawables.SHAPE_TYPES);
    on(ImageDecoders::invoke, "ImageDecoder", "ImageDecoder$Source", "ImageDecoder$ImageInfo");
  }

  /** The platform type this engine draws for a type of the app that extends it. */
  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    Subject subject = SUBJECTS.get(owner);
    if (subject == null) return Platform.MISSING;
    String name = NAMES.get(method);
    if (name == null) NAMES.put(method, name = method.substring(0, method.indexOf('(')));
    return subject.call(vm, owner, self, name, method, a);
  }

  static boolean handles(String owner) { return SUBJECTS.containsKey(owner); }

  static float f(Object word) { return Float.intBitsToFloat((int) word); }
  static int bits(double value) { return Float.floatToIntBits((float) value); }
  static Object data(Object peer) { return peer == null ? null : ((Obj) peer).data; }

  static int ordinal(Object constant) {
    Obj o = (Obj) constant;
    return Arrays.asList(Hierarchy.type(o.type).constants()).indexOf(o.data);
  }

  /** A new object of a type with a constructor the machine runs. */
  static Obj make(Vm vm, String type, String constructor, Object... args) {
    Obj made = vm.allocate(type);
    vm.call(made, "<init>", constructor, args);
    return made;
  }

  static Vm.Thrown illegal(String message) { return new Vm.Thrown(new IllegalArgumentException(message)); }
}
