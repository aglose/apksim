package dev.apksim.art;

import static dev.apksim.art.Gfx.f;
import dev.apksim.art.GuestCanvas.Ink;
import dev.apksim.art.Vm.Obj;
import java.awt.Rectangle;
import java.awt.Shape;
import java.awt.geom.Arc2D;
import java.awt.geom.Ellipse2D;
import java.awt.geom.Path2D;
import java.awt.geom.Rectangle2D;
import java.awt.image.BufferedImage;
import java.util.Map;

/** Drawables of one color, picture or shape. */
final class ImageDrawables {
  private ImageDrawables() {}

  private static final String RESOURCES = "Landroid/content/res/Resources;";

  // ---- ColorDrawable, ColorStateListDrawable ----

  static class Plain extends Drawables {
    int color, base; // with and without the alpha set on the drawable
    Plain(int color) { this.color = base = color; }

    int color() { return color; }
    @Override void draw(GuestCanvas c) {
      Ink ink = ink(color());
      ink.aa = false;
      if (ink.color >>> 24 != 0 || ink.colorFilter != null) c.draw(rect(), ink);
    }
    @Override int opacity() { return color() >>> 24 == 255 && alpha == 255 && tone() == null ? -1 : color() >>> 24 == 0 || alpha == 0 ? -2 : -3; }
    @Override void outline(Obj out) {
      super.outline(out);
      Beans.set(out, "alpha", Gfx.bits((color() >>> 24) * alpha / 65025.));
    }
    @Override Drawables copy() { Plain p = new Plain(base); p.color = color; return p.like(this); }
    @Override void inflate(DrawableXml xml) {
      color = base = xml.color("color", 0);
      xml.common(this);
    }
    @Override Object call(String name, String method, Object[] a) {
      switch (name) {
        case "<init>" -> color = base = (int) a[0];
        case "getColor" -> { return color; }
        // The alpha of the color and the alpha set on the drawable are one value here, as in Android.
        case "getAlpha" -> { return color >>> 24; }
        case "setAlpha" -> {
          int v = (int) a[0];
          v += v >> 7;
          int next = (base >>> 24) * v >> 8 << 24 | base & 0xffffff;
          if (next == color) return null; // a view may set it in every draw
          color = next;
          invalidate();
        }
        case "setColor" -> {
          int next = (int) a[0];
          if (next == color && next == base) return null;
          color = base = next;
          invalidate();
        }
        default -> { return Platform.MISSING; }
      }
      return null;
    }
  }

  static final class States extends Plain {
    private Obj list;
    States() { this(null); }
    States(Obj list) { super(0); this.list = list; }
    @Override int color() { return list == null ? 0 : Colors.at(list, states); }
    @Override boolean stateful() { return list != null && Colors.stateful(list) || super.stateful(); }
    @Override boolean onState(int[] now) { if (!stateful()) return false; invalidate(); return true; }
    @Override Drawables copy() { return new States(list).like(this); }
    @Override Object call(String name, String method, Object[] a) {
      switch (name) {
        case "<init>", "setColorStateList" -> { list = (Obj) a[0]; if (!name.equals("<init>")) invalidate(); }
        case "getColorStateList" -> { return list; }
        case "getAlpha" -> { return alpha; }
        default -> { return Platform.MISSING; }
      }
      return null;
    }
  }

  // ---- BitmapDrawable ----

  static final class Bitmap extends Drawables {
    private Obj bitmap, shader;
    private final Obj paint = new Obj(Gfx.PAINT);
    private String tileX, tileY;
    private int gravity = 0x77, density = Resources.units().dpi();
    private boolean mirror;

    Bitmap(Obj bitmap) {
      this.bitmap = bitmap;
      paint.data = new Ink();
    }

    private Ink own() { return (Ink) paint.data; }
    private int scaled(int size) {
      int from = Bitmaps.density(Bitmaps.image(bitmap));
      return from == 0 || density == 0 || from == density ? size : (size * density + (from >> 1)) / from;
    }
    @Override int width() { return bitmap == null || bitmap.data instanceof Bitmaps.Gone ? -1 : scaled(Bitmaps.image(bitmap).getWidth()); }
    @Override int height() { return bitmap == null || bitmap.data instanceof Bitmaps.Gone ? -1 : scaled(Bitmaps.image(bitmap).getHeight()); }

    @Override void draw(GuestCanvas c) {
      if (bitmap == null) return;
      BufferedImage image = Bitmaps.image(bitmap);
      Ink ink = new Ink(own());
      ink.color = faded(ink.color);
      if (tone() != null) ink.colorFilter = tone();
      boolean flip = mirror && direction == 1;
      c.save();
      if (flip) {
        Mat m = new Mat();
        m.translate(left + right, 0);
        m.scale(-1, 1);
        c.concat(m);
      }
      if (tileX == null && tileY == null) {
        Rectangle into = place(gravity, width(), height(), rect(), direction);
        c.image(image, new Rectangle(0, 0, image.getWidth(), image.getHeight()), into, ink);
      } else {
        if (shader == null) {
          shader = new Obj("Landroid/graphics/BitmapShader;");
          shader.data = new Shading.Image(image, tileX == null ? "CLAMP" : tileX, tileY == null ? "CLAMP" : tileY);
        }
        double k = Bitmaps.density(image) == 0 || density == 0 ? 1 : (double) density / Bitmaps.density(image);
        Mat m = new Mat();
        m.scale(k, k);
        ((Shading) shader.data).local(m);
        ink.shader = shader;
        c.draw(rect(), ink);
      }
      c.restore();
    }
    @Override int opacity() {
      return gravity != 0x77 || bitmap == null || alpha != 255 || Bitmaps.image(bitmap) instanceof Bitmaps.Pixels p && p.alpha ? -3 : -1;
    }
    @Override void outline(Obj out) {
      super.outline(out);
      if (opacity() == -1) Beans.set(out, "alpha", Gfx.bits(1));
    }
    @Override boolean mirrored() { return mirror; }
    @Override Drawables copy() {
      Bitmap b = new Bitmap(bitmap);
      b.paint.data = new Ink(own());
      b.tileX = tileX;
      b.tileY = tileY;
      b.gravity = gravity;
      b.density = density;
      b.mirror = mirror;
      return b.like(this);
    }
    @Override void inflate(DrawableXml xml) {
      int id = xml.id("src");
      if (id == 0) throw new Vm.Thrown(new RuntimeException("<bitmap> requires a valid 'src' attribute"));
      Obj source = DrawableXml.load(vm, id, xml.theme, xml.depth + 1);
      bitmap = source.data instanceof Bitmap b ? b.bitmap : source.data instanceof Nine n ? n.bitmap : null; // a nine-patch file stretches whole here
      if (bitmap == null) throw new Vm.Thrown(new RuntimeException("<bitmap> requires a valid 'src' attribute"));
      gravity = xml.whole("gravity", gravity);
      if (xml.has("tileMode")) tileX = tileY = tile(xml.whole("tileMode", -1));
      if (xml.has("tileModeX")) tileX = tile(xml.whole("tileModeX", -1));
      if (xml.has("tileModeY")) tileY = tile(xml.whole("tileModeY", -1));
      own().aa = xml.flag("antialias", false);
      own().flag(Ink.FILTER, xml.flag("filter", true) ? 1 : 0);
      mirror = xml.flag("autoMirrored", false);
      xml.common(this);
    }
    private static String tile(int mode) {
      return switch (mode) { case 0 -> "CLAMP"; case 1 -> "REPEAT"; case 2 -> "MIRROR"; default -> null; };
    }
    @Override Object call(String name, String method, Object[] a) {
      switch (name) {
        case "<init>" -> {
          Object last = a[a.length - 1];
          if (last instanceof Obj o && o.type.equals(Bitmaps.TYPE)) {
            bitmap = o;
            if (!(a[0] instanceof Obj from) || from == last) density = 160; // without resources to ask, a phone draws for this density
          } else if (last instanceof String path)
            bitmap = (Obj) vm.callStatic("Landroid/graphics/BitmapFactory;", "decodeFile", "(Ljava/lang/String;)" + Bitmaps.TYPE, path);
          else if (method.contains("InputStream"))
            bitmap = (Obj) vm.callStatic("Landroid/graphics/BitmapFactory;", "decodeStream", "(Ljava/io/InputStream;)" + Bitmaps.TYPE, last);
        }
        case "getBitmap" -> { return bitmap; }
        case "setBitmap" -> { if (bitmap == a[0]) return null; bitmap = (Obj) a[0]; shader = null; invalidate(); }
        case "getPaint" -> { return paint; }
        case "getGravity" -> { return gravity; }
        case "setGravity" -> { if (gravity == (int) a[0]) return null; gravity = (int) a[0]; invalidate(); }
        case "setTargetDensity" -> {
          Object from = a[0];
          int before = density;
          density = from instanceof Integer i ? i : from instanceof Obj o && o.data instanceof GuestCanvas c ? c.density() : Bitmaps.DENSITY;
          if (density == 0) density = 160;
          if (density != before) invalidate();
        }
        case "setAntiAlias" -> own().aa = (int) a[0] != 0;
        case "hasAntiAlias" -> { return own().aa ? 1 : 0; }
        case "setFilterBitmap" -> { own().flag(Ink.FILTER, a[0]); invalidate(); }
        case "isFilterBitmap" -> { return own().flag(Ink.FILTER); }
        case "setMipMap" -> {} // minification already averages the source pixels
        case "hasMipMap" -> { return 0; }
        case "setTileModeXY", "setTileModeX", "setTileModeY" -> {
          if (!name.endsWith("Y") || name.endsWith("XY")) tileX = (String) Gfx.data(a[0]);
          if (name.endsWith("Y")) tileY = (String) Gfx.data(a[a.length - 1]);
          shader = null;
          invalidate();
        }
        case "getTileModeX", "getTileModeY" -> {
          String mode = name.endsWith("X") ? tileX : tileY;
          return mode == null ? null : vm.framework.graphics.constant("Landroid/graphics/Shader$TileMode;", mode);
        }
        case "setAutoMirrored" -> { if (mirror == ((int) a[0] != 0)) return null; mirror = (int) a[0] != 0; invalidate(); }
        default -> { return Platform.MISSING; }
      }
      return null;
    }
  }

  // ---- NinePatchDrawable ----

  static final class Nine extends Drawables {
    private Obj bitmap;
    private Bitmaps.Patch patch;
    private int[] pad;
    private boolean mirror;
    Nine() {}
    private int target; // the density it is drawn at, or 0: that of its bitmap
    Nine(Obj bitmap, Bitmaps.Patch patch, int target) { this.bitmap = bitmap; this.patch = patch; this.target = target; }

    private float scale() {
      int from = bitmap == null || target == 0 ? 0 : Bitmaps.density(Bitmaps.image(bitmap));
      return from == 0 ? 1 : (float) target / from;
    }
    private int scaled(int size) { return (int) (size * scale() + .5f); }

    @Override int width() { return bitmap == null ? -1 : scaled(Bitmaps.image(bitmap).getWidth()); }
    @Override int height() { return bitmap == null ? -1 : scaled(Bitmaps.image(bitmap).getHeight()); }
    @Override int[] padding() { return pad != null ? pad : patch == null ? null : java.util.Arrays.stream(patch.pad()).map(this::scaled).toArray(); }
    @Override void draw(GuestCanvas c) {
      Ink ink = ink(0xff000000);
      c.save();
      if (mirror && direction == 1) {
        Mat m = new Mat();
        m.translate(left + right, 0);
        m.scale(-1, 1);
        c.concat(m);
      }
      if (target == 0 || c.density() != 0) Bitmaps.patch(c, Bitmaps.image(bitmap), patch, rect(), ink);
      else Bitmaps.patch(c, Bitmaps.image(bitmap), patch, rect(), ink, scale());
      c.restore();
    }
    @Override boolean mirrored() { return mirror; }
    @Override int opacity() { return alpha == 255 && Bitmaps.image(bitmap) instanceof Bitmaps.Pixels p && !p.alpha ? -1 : -3; }
    @Override Drawables copy() {
      Nine n = new Nine(bitmap, patch, target);
      n.pad = pad;
      n.mirror = mirror;
      return n.like(this);
    }
    @Override void inflate(DrawableXml xml) {
      Obj source = DrawableXml.load(vm, xml.id("src"), xml.theme, xml.depth + 1);
      if (!(source.data instanceof Nine n)) throw new Vm.Thrown(new RuntimeException("<nine-patch> requires a valid 9-patch source image"));
      bitmap = n.bitmap;
      patch = n.patch;
      target = n.target;
      mirror = xml.flag("autoMirrored", false);
      xml.common(this);
    }
    @Override Object call(String name, String method, Object[] a) {
      switch (name) {
        case "<init>" -> {
          int i = a[0] instanceof Obj o && !o.type.startsWith("Landroid/graphics/") || a[0] == null ? 1 : 0;
          Obj source = (Obj) a[i];
          if (source.type.equals("Landroid/graphics/NinePatch;")) {
            bitmap = (Obj) vm.call(source, "getBitmap", "()" + Bitmaps.TYPE);
            patch = Bitmaps.patch(source);
          } else {
            bitmap = source;
            patch = Bitmaps.Patch.of((byte[]) a[i + 1]);
            if (patch == null) throw new Vm.Thrown(new RuntimeException("Error: ninepatch"));
            if (a[i + 2] instanceof Obj r) pad = new int[]{Geometry.get(r, "left"), Geometry.get(r, "top"), Geometry.get(r, "right"), Geometry.get(r, "bottom")};
          }
        }
        case "getPaint" -> {
          Obj paint = new Obj(Gfx.PAINT);
          paint.data = ink(0xff000000);
          return paint;
        }
        case "setTargetDensity" -> {} // the pixels were scaled to the display when decoded
        case "setAutoMirrored" -> mirror = (int) a[0] != 0;
        default -> { return Platform.MISSING; }
      }
      return null;
    }
  }

  // ---- PictureDrawable ----

  static final class Pictured extends Drawables {
    private Obj picture;
    private int size(String name) { return picture == null ? -1 : (int) vm.call(picture, name, "()I"); }
    @Override int width() { return size("getWidth"); }
    @Override int height() { return size("getHeight"); }
    @Override void draw(GuestCanvas c) {
      if (picture == null) return;
      c.save();
      c.clip(rect(), "INTERSECT");
      c.concat(java.awt.geom.AffineTransform.getTranslateInstance(left, top));
      RenderNodes.picture(c, picture, null);
      c.restore();
    }
    @Override void setAlpha(int a) {} // PictureDrawable documents neither alpha nor filters: its setters do nothing
    @Override void setFilter(Obj f) {}
    @Override Object call(String name, String method, Object[] a) {
      switch (name) {
        case "<init>", "setPicture" -> picture = (Obj) a[0];
        case "getPicture" -> { return picture; }
        default -> { return Platform.MISSING; }
      }
      return null;
    }
  }

  // ---- AnimatedImageDrawable ----

  static final class Movie extends Drawables {
    private Images.Movie movie;
    private int w, h, repeat = Integer.MIN_VALUE, turn;
    private long started = -1;
    private final Listeners listeners = new Listeners();

    Movie(Images.Movie movie, int w, int h) { this.movie = movie; this.w = w; this.h = h; }
    @Override int width() { return movie == null ? -1 : w; }
    @Override int height() { return movie == null ? -1 : h; }

    private int cycle() {
      int all = 0;
      for (Images.Shown s : movie.frames()) all += Math.max(1, s.duration());
      return all;
    }
    /** Extra plays after the first, -1 for endless. */
    private int repeats() { return repeat != Integer.MIN_VALUE ? repeat : movie.loops() == 0 ? -1 : movie.loops() - 1; }
    private boolean running(long now) { return started >= 0 && (repeats() < 0 || now - started < (long) cycle() * (repeats() + 1)); }

    @Override void nextFrame() { if (movie != null) frame(); }

    private int frame() {
      long now = vm.framework.now();
      var frames = movie.frames();
      int index = 0;
      if (running(now)) {
        long at = (now - started) % cycle();
        while ((at -= Math.max(1, frames.get(index).duration())) >= 0) index++;
        animate(-at);
      } else if (started >= 0) index = frames.size() - 1;
      return index;
    }

    @Override void draw(GuestCanvas c) {
      if (movie == null) return;
      BufferedImage image = movie.frames().get(frame()).pixels();
      c.image(image, new Rectangle(0, 0, image.getWidth(), image.getHeight()), rect(), ink(0xff000000));
    }
    @Override void inflate(DrawableXml xml) {
      Obj source = DrawableXml.load(vm, xml.id("src"), xml.theme, xml.depth + 1);
      if (!(source.data instanceof Movie m)) throw new Vm.Thrown(new RuntimeException("<animated-image> requires an animated 'src'"));
      movie = m.movie;
      w = m.w;
      h = m.h;
      if (xml.has("repeatCount")) repeat = xml.whole("repeatCount", 0);
      xml.common(this);
      if (xml.flag("autoStart", false)) call("start", "start()V", new Object[0]);
    }
    @Override Object call(String name, String method, Object[] a) {
      switch (name) {
        case "start" -> {
          if (running(vm.framework.now())) return null;
          started = vm.framework.now();
          int mine = ++turn;
          listeners.tell(vm, "onAnimationStart", peer);
          if (repeats() >= 0) vm.framework.graphics.later((long) cycle() * (repeats() + 1), () -> {
            if (mine == turn) listeners.tell(vm, "onAnimationEnd", peer);
          });
          invalidate();
        }
        case "stop" -> {
          if (started < 0) return null;
          boolean ran = running(vm.framework.now());
          turn++;
          started = -1;
          if (ran) listeners.tell(vm, "onAnimationEnd", peer);
          invalidate();
        }
        case "isRunning" -> { return movie != null && running(vm.framework.now()) ? 1 : 0; }
        case "setRepeatCount" -> repeat = (int) a[0];
        case "getRepeatCount" -> { return repeats(); }
        default -> { return listeners.call(name, a); }
      }
      return null;
    }
  }

  /** Animatable2 callbacks. */
  static final class Listeners {
    private final java.util.List<Object> all = new java.util.ArrayList<>();
    void tell(Vm vm, String event, Obj who) {
      for (Object l : all.toArray()) vm.call(l, event, "(" + Drawables.BASE + ")V", who);
    }
    Object call(String name, Object[] a) {
      switch (name) {
        case "registerAnimationCallback" -> { if (!all.contains(a[0])) all.add(a[0]); }
        case "unregisterAnimationCallback" -> { return all.remove(a[0]) ? 1 : 0; }
        case "clearAnimationCallbacks" -> all.clear();
        default -> { return Platform.MISSING; }
      }
      return null;
    }
  }

  // ---- ShapeDrawable, PaintDrawable and android.graphics.drawable.shapes ----

  static final class Shaped extends Drawables {
    private Obj shape, factory;
    private Obj paint = new Obj(Gfx.PAINT);
    private int w, h;
    private int[] pad;

    Shaped() {
      Ink ink = new Ink();
      ink.aa = true;
      paint.data = ink;
    }
    @Override int width() { return w; }
    @Override int height() { return h; }
    @Override int[] padding() { return pad; }
    @Override void onBounds() { fit(); }
    private void fit() {
      if (shape != null) vm.call(shape, "resize", "(FF)V", Gfx.bits(right - left), Gfx.bits(bottom - top));
      if (factory != null) ((Ink) paint.data).shader = (Obj) vm.call(factory, "resize", "(II)Landroid/graphics/Shader;", right - left, bottom - top);
    }
    @Override void draw(GuestCanvas c) {
      Ink own = (Ink) paint.data, ink = new Ink(own);
      ink.color = faded(ink.color);
      if (tone() != null) ink.colorFilter = tone();
      Obj used = new Obj(paint.type);
      used.data = ink;
      if (shape == null) { c.draw(rect(), ink); return; }
      c.save();
      c.concat(java.awt.geom.AffineTransform.getTranslateInstance(left, top));
      vm.call(peer, "onDraw", "(" + SHAPES + "Shape;Landroid/graphics/Canvas;Landroid/graphics/Paint;)V", shape, c.peer, used);
      c.restore();
    }
    @Override void outline(Obj out) {
      if (shape == null) return;
      vm.call(shape, "getOutline", "(" + Paths.OUTLINE + ")V", out);
      Beans.set(out, "alpha", Gfx.bits(alpha / 255.));
    }
    @Override Drawables copy() {
      Shaped s = new Shaped();
      s.shape = shape == null ? null : (Obj) vm.call(shape, "clone", "()" + SHAPES + "Shape;");
      s.paint.data = new Ink((Ink) paint.data);
      s.factory = factory;
      s.w = w;
      s.h = h;
      s.pad = pad;
      return s.like(this);
    }
    private void round(float[] radii) {
      shape = radii == null ? null : Gfx.make(vm, SHAPES + "RoundRectShape;", "([F" + Geometry.RECTF + "[F)V", radii, null, null);
      fit();
      invalidate();
    }
    @Override Object call(String name, String method, Object[] a) {
      switch (name) {
        case "<init>" -> {
          if (a[0] instanceof Integer color) ((Ink) paint.data).color = color;
          else shape = (Obj) a[0];
        }
        case "getPaint" -> { return paint; }
        case "getShape" -> { return shape; }
        case "setShape" -> { shape = (Obj) a[0]; fit(); invalidate(); }
        case "setShaderFactory" -> { factory = (Obj) a[0]; fit(); }
        case "getShaderFactory" -> { return factory; }
        case "setIntrinsicWidth" -> { w = (int) a[0]; invalidate(); }
        case "setIntrinsicHeight" -> { h = (int) a[0]; invalidate(); }
        case "setPadding" -> {
          if (a.length == 4) pad = new int[]{(int) a[0], (int) a[1], (int) a[2], (int) a[3]};
          else pad = a[0] instanceof Obj r ? new int[]{Geometry.get(r, "left"), Geometry.get(r, "top"), Geometry.get(r, "right"), Geometry.get(r, "bottom")} : null;
          invalidate();
        }
        case "onDraw" -> vm.call(a[0], "draw", "(Landroid/graphics/Canvas;Landroid/graphics/Paint;)V", a[1], a[2]);
        case "setCornerRadius" -> {
          float r = f(a[0]);
          round(r <= 0 ? null : new float[]{r, r, r, r, r, r, r, r});
        }
        case "setCornerRadii" -> round((float[]) a[0]);
        default -> { return Platform.MISSING; }
      }
      return null;
    }
  }

  static final String SHAPES = "Landroid/graphics/drawable/shapes/";

  /** What a Shape object knows: its size and one of the platform's outlines. */
  private static final class Form implements Cloneable {
    float w, h, start, sweep, sx, sy;
    float[] outer, inner;
    Rectangle2D inset;
    Obj path;
    Form copy() {
      try { return (Form) super.clone(); }
      catch (CloneNotSupportedException e) { throw new AssertionError(e); }
    }
    Shape shape(String owner) {
      Rectangle2D r = new Rectangle2D.Double(0, 0, w, h);
      switch (owner.substring(SHAPES.length())) {
        case "RectShape;" -> { return r; }
        case "OvalShape;" -> { return new Ellipse2D.Double(0, 0, w, h); }
        case "ArcShape;" -> { return new Arc2D.Double(r, -start, -sweep, Arc2D.PIE); }
        case "PathShape;" -> {
          java.awt.geom.AffineTransform fit = java.awt.geom.AffineTransform.getScaleInstance(w / sx, h / sy);
          return fit.createTransformedShape((Shape) path.data);
        }
        case "RoundRectShape;" -> {
          Path2D all = new Path2D.Double(Path2D.WIND_EVEN_ODD);
          all.append(outer == null ? r : Paths.rounded(r, outer, true), false);
          if (inset != null) {
            Rectangle2D in = new Rectangle2D.Double(inset.getX(), inset.getY(), w - inset.getX() - inset.getMaxX(), h - inset.getY() - inset.getMaxY());
            if (in.getWidth() < w && in.getHeight() < h) all.append(inner == null ? in : Paths.rounded(in, inner, false), false);
          }
          return all;
        }
        default -> { return null; }
      }
    }
  }

  static Object shape(Vm vm, String owner, Obj self, String name, String method, Object[] a) {
    if (name.equals("<init>")) {
      Form f = self.data instanceof Form old ? old : new Form();
      self.data = f;
      switch (owner.substring(SHAPES.length())) {
        case "ArcShape;" -> { f.start = f(a[0]); f.sweep = f(a[1]); }
        case "PathShape;" -> { f.path = (Obj) a[0]; f.sx = f(a[1]); f.sy = f(a[2]); }
        case "RoundRectShape;" -> {
          f.outer = (float[]) a[0];
          f.inset = a[1] == null ? null : Geometry.bounds((Obj) a[1]);
          f.inner = (float[]) a[2];
          if (f.outer != null && f.outer.length < 8 || f.inner != null && f.inner.length < 8)
            throw new Vm.Thrown(new ArrayIndexOutOfBoundsException("radii must have >= 8 values"));
        }
        default -> {}
      }
      return null;
    }
    Form f = (Form) self.data;
    switch (name) {
      case "resize" -> {
        float w = Math.max(0, f(a[0])), h = Math.max(0, f(a[1]));
        if (w == f.w && h == f.h) return null;
        f.w = w;
        f.h = h;
        vm.call(self, "onResize", "(FF)V", Gfx.bits(w), Gfx.bits(h));
      }
      case "onResize" -> {}
      case "getWidth" -> { return Gfx.bits(f.w); }
      case "getHeight" -> { return Gfx.bits(f.h); }
      case "hasAlpha" -> { return 1; }
      case "rect" -> {
        Obj r = vm.construct(Geometry.RECTF);
        Geometry.set(r, new Rectangle2D.Double(0, 0, f.w, f.h));
        return r;
      }
      case "getStartAngle" -> { return Gfx.bits(f.start); }
      case "getSweepAngle" -> { return Gfx.bits(f.sweep); }
      case "draw" -> {
        Shape s = f.shape(owner);
        if (s == null) throw new Vm.Thrown(new AbstractMethodError("draw on " + self.type));
        ((GuestCanvas) Gfx.data(a[0])).draw(s, GuestCanvas.ink(a[1]));
      }
      case "getOutline" -> {
        Obj out = (Obj) a[0];
        Rectangle2D r = new Rectangle2D.Double(0, 0, f.w, f.h);
        if (r.isEmpty() || owner.endsWith("/Shape;") || owner.endsWith("ArcShape;") || owner.endsWith("PathShape;")) return null;
        if (owner.endsWith("OvalShape;")) vm.call(out, "setOval", "(IIII)V", 0, 0, (int) Math.ceil(f.w), (int) Math.ceil(f.h));
        else if (f.outer == null) vm.call(out, "setRect", "(IIII)V", 0, 0, (int) Math.ceil(f.w), (int) Math.ceil(f.h));
        else {
          for (float v : f.outer) if (v != f.outer[0]) {
            out.data = new Paths.Trace(Paths.rounded(r, f.outer, true));
            return null;
          }
          vm.call(out, "setRoundRect", "(IIIIF)V", 0, 0, (int) Math.ceil(f.w), (int) Math.ceil(f.h), Gfx.bits(f.outer[0]));
        }
      }
      case "clone" -> {
        Obj copy = vm.allocate(self.type);
        copy.data = f.copy();
        if (self.fields != null) copy.fields = new java.util.HashMap<>(self.fields);
        return copy;
      }
      case "equals" -> { return self == a[0] ? 1 : 0; }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  static final String[] SHAPE_TYPES = {SHAPES + "Shape;", SHAPES + "RectShape;", SHAPES + "OvalShape;",
      SHAPES + "ArcShape;", SHAPES + "PathShape;", SHAPES + "RoundRectShape;"};
}
