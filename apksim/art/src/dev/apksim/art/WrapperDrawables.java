package dev.apksim.art;

import static dev.apksim.art.Gfx.f;
import dev.apksim.art.Vm.Obj;
import java.awt.Rectangle;

/** DrawableWrapper and its kinds: one inner drawable, placed, clipped or turned by the outer one. */
class WrapperDrawables extends Drawables {
  Obj inner;

  final void inner(Obj d) {
    if (inner != null) vm.call(inner, "setCallback", "(" + CALLBACK + ")V", (Object) null);
    inner = d;
    if (d == null) return;
    vm.call(d, "setCallback", "(" + CALLBACK + ")V", peer);
    if (states.length > 0) state(vm, d, states);
    if (level != 0) level(vm, d, level);
    if (right > left || bottom > top) onBounds();
  }

  @Override void nextFrame() {
    if (level != 0 || !(this instanceof Clip || this instanceof Scale)) nextFrame(inner);
  }
  @Override void draw(GuestCanvas c) { if (inner != null) draw(vm, inner, c); }
  @Override int width() { return inner == null ? -1 : width(vm, inner); }
  @Override int height() { return inner == null ? -1 : height(vm, inner); }
  @Override int[] padding() { return inner == null ? null : padding(vm, inner); }
  @Override boolean stateful() { return inner != null && stateful(vm, inner); }
  @Override boolean onState(int[] now) {
    if (inner == null || !state(vm, inner, now)) return false;
    onBounds();
    return true;
  }
  @Override boolean onLevel(int now) { return inner != null && level(vm, inner, now); }
  @Override void onBounds() { if (inner != null) bounds(vm, inner, rect()); }
  @Override void onVisible(boolean restart) { if (inner != null) vm.call(inner, "setVisible", "(ZZ)Z", visible ? 1 : 0, restart ? 1 : 0); }
  @Override boolean onDirection(int now) { return inner != null && (int) vm.call(inner, "setLayoutDirection", "(I)Z", now) != 0; }
  @Override int opacity() { return inner == null ? -2 : (int) vm.call(inner, "getOpacity", "()I"); }
  @Override void outline(Obj out) { if (inner != null) vm.call(inner, "getOutline", "(" + Paths.OUTLINE + ")V", out); }
  @Override void setAlpha(int a) { alpha = a; if (inner != null) vm.call(inner, "setAlpha", "(I)V", a); }
  @Override void setFilter(Obj filter) { this.filter = filter; if (inner != null) vm.call(inner, "setColorFilter", "(Landroid/graphics/ColorFilter;)V", filter); }
  @Override void setTint(Obj list) { tint = list; if (inner != null) vm.call(inner, "setTintList", "(" + Colors.LIST + ")V", list); }
  @Override void setTintMode(Blend mode) {
    tintMode = mode;
    if (inner != null) vm.call(inner, "setTintBlendMode", "(Landroid/graphics/BlendMode;)V", vm.framework.graphics.constant("Landroid/graphics/BlendMode;", mode.name()));
  }
  @Override void hotspot(float x, float y) { if (inner != null) vm.call(inner, "setHotspot", "(FF)V", Gfx.bits(x), Gfx.bits(y)); }
  @Override void jump() { if (inner != null) vm.call(inner, "jumpToCurrentState", "()V"); }

  @Override boolean shares() { return shares(vm, inner); }
  WrapperDrawables fresh() { return new WrapperDrawables(); }
  @Override Drawables copy() {
    WrapperDrawables w = fresh();
    w.like(this);
    w.peer = new Obj(peer.type);
    w.peer.data = w;
    if (inner != null) w.inner(another(vm, inner));
    return w;
  }

  @Override void inflate(DrawableXml xml) {
    Obj d = xml.content();
    if (d != null) inner(d);
    if (inner == null && getClass() != WrapperDrawables.class) throw new Vm.Thrown(new RuntimeException("<" + xml.name() + "> tag requires a 'drawable' attribute or child tag defining a drawable"));
    xml.common(this);
  }

  @Override Object call(String name, String method, Object[] a) {
    switch (name) {
      case "<init>" -> inner((Obj) a[0]);
      case "getDrawable" -> { return inner; }
      case "setDrawable" -> { inner((Obj) a[0]); invalidate(); }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  // ---- InsetDrawable ----

  static final class Inset extends WrapperDrawables {
    private final int[] pixels = new int[4];
    private final float[] shares = new float[4];

    /** Edge insets for the bounds, or for the size around an inner drawable when size is negative. */
    private int inset(int side, int size) { return shares[side] == 0 ? pixels[side] : (int) (shares[side] * Math.max(0, size)); }
    @Override void onBounds() {
      int w = right - left, h = bottom - top;
      if (inner != null) bounds(vm, inner, left + inset(0, w), top + inset(1, h), right - inset(2, w), bottom - inset(3, h));
    }
    private int outer(int size, int a, int b) {
      float share = shares[a] + shares[b];
      return size < 0 || share >= 1 ? -1 : (int) (size / (1 - share)) + pixels[a] + pixels[b];
    }
    @Override int width() { return outer(super.width(), 0, 2); }
    @Override int height() { return outer(super.height(), 1, 3); }
    @Override int[] padding() {
      int[] p = super.padding();
      int[] out = p == null ? new int[4] : p.clone();
      for (int i = 0; i < 4; i++) out[i] += inset(i, i % 2 == 0 ? right - left : bottom - top);
      return out;
    }
    @Override void outline(Obj out) {
      if (inner != null) vm.call(inner, "getOutline", "(" + Paths.OUTLINE + ")V", out);
    }
    @Override WrapperDrawables fresh() {
      Inset i = new Inset();
      System.arraycopy(pixels, 0, i.pixels, 0, 4);
      System.arraycopy(shares, 0, i.shares, 0, 4);
      return i;
    }
    @Override void inflate(DrawableXml xml) {
      String[] keys = {"insetLeft", "insetTop", "insetRight", "insetBottom"};
      for (int i = 0; i < 4; i++) {
        String key = xml.has(keys[i]) ? keys[i] : "inset";
        float[] share = xml.fraction(key);
        if (share != null) shares[i] = share[0];
        else pixels[i] = xml.offset(key, 0);
      }
      super.inflate(xml);
    }
    @Override Object call(String name, String method, Object[] a) {
      if (!name.equals("<init>")) return super.call(name, method, a);
      for (int i = 0; i < 4; i++) {
        Object v = a[a.length == 2 ? 1 : i + 1];
        if (method.contains("F")) shares[i] = f(v);
        else pixels[i] = (int) v;
      }
      inner((Obj) a[0]);
      return null;
    }
  }

  // ---- ClipDrawable ----

  static final class Clip extends WrapperDrawables {
    private int gravity = 3, orientation = 1;
    @Override boolean onLevel(int now) {
      super.onLevel(now);
      invalidate();
      return true;
    }
    @Override void draw(GuestCanvas c) {
      if (inner == null || level == 0) return;
      int w = right - left, h = bottom - top;
      if ((orientation & 1) != 0) w -= w * (10000 - level) / 10000;
      if ((orientation & 2) != 0) h -= h * (10000 - level) / 10000;
      if (w <= 0 || h <= 0) return;
      c.save();
      c.clip(place(gravity, w, h, rect(), direction), "INTERSECT");
      draw(vm, inner, c);
      c.restore();
    }
    @Override int opacity() { return level >= 10000 ? super.opacity() : level == 0 ? -2 : -3; }
    @Override WrapperDrawables fresh() {
      Clip w = new Clip();
      w.gravity = gravity;
      w.orientation = orientation;
      return w;
    }
    @Override void inflate(DrawableXml xml) {
      gravity = xml.whole("gravity", gravity);
      orientation = xml.whole("clipOrientation", orientation);
      super.inflate(xml);
    }
    @Override Object call(String name, String method, Object[] a) {
      if (!name.equals("<init>")) return super.call(name, method, a);
      gravity = (int) a[1];
      orientation = (int) a[2];
      inner((Obj) a[0]);
      return null;
    }
  }

  // ---- ScaleDrawable ----

  static final class Scale extends WrapperDrawables {
    private int gravity = 3;
    private float w = -1, h = -1; // the share taken away at level 0, negative to keep that side
    private boolean intrinsic;
    @Override boolean onLevel(int now) {
      super.onLevel(now);
      onBounds();
      invalidate();
      return true;
    }
    @Override void draw(GuestCanvas c) { if (inner != null && level != 0) draw(vm, inner, c); }
    @Override void onBounds() {
      if (inner == null) return;
      int width = right - left, height = bottom - top;
      if (w > 0) width -= (int) ((width - (intrinsic ? width(vm, inner) : 0)) * (10000 - level) * w / 10000);
      if (h > 0) height -= (int) ((height - (intrinsic ? height(vm, inner) : 0)) * (10000 - level) * h / 10000);
      if (width > 0 && height > 0) bounds(vm, inner, place(gravity, width, height, rect(), direction));
    }
    @Override WrapperDrawables fresh() {
      Scale s = new Scale();
      s.gravity = gravity;
      s.w = w;
      s.h = h;
      s.intrinsic = intrinsic;
      return s;
    }
    private static float share(DrawableXml xml, String key) {
      float[] f = xml.fraction(key);
      if (f != null) return f[0];
      String text = xml.text(key); // written as a string with a percent sign
      return text == null || !text.endsWith("%") ? -1 : Float.parseFloat(text.substring(0, text.length() - 1)) / 100;
    }
    @Override void inflate(DrawableXml xml) {
      gravity = xml.whole("scaleGravity", gravity);
      w = share(xml, "scaleWidth");
      h = share(xml, "scaleHeight");
      intrinsic = xml.flag("useIntrinsicSizeAsMinimum", false);
      super.inflate(xml);
      int level = xml.whole("level", 0);
      if (level != 0) level(vm, peer, level);
    }
    @Override Object call(String name, String method, Object[] a) {
      if (!name.equals("<init>")) return super.call(name, method, a);
      gravity = (int) a[1];
      w = f(a[2]);
      h = f(a[3]);
      inner((Obj) a[0]);
      return null;
    }
  }

  // ---- RotateDrawable ----

  static class Rotate extends WrapperDrawables {
    float from, to = 360, x = .5f, y = .5f;
    boolean relativeX = true, relativeY = true;
    private float degrees;
    @Override boolean onLevel(int now) {
      super.onLevel(now);
      degrees = from + (to - from) * now / 10000;
      invalidate();
      return true;
    }
    float angle() { return degrees; }
    @Override void draw(GuestCanvas c) {
      if (inner == null) return;
      double px = left + (relativeX ? (right - left) * x : x), py = top + (relativeY ? (bottom - top) * y : y);
      Mat m = new Mat();
      m.translate(px, py);
      m.concatenate(Mat.rotation(angle()));
      m.translate(-px, -py);
      c.save();
      c.concat(m);
      draw(vm, inner, c);
      c.restore();
    }
    @Override WrapperDrawables fresh() { return like(new Rotate()); }
    final Rotate like(Rotate r) {
      r.from = from;
      r.to = to;
      r.x = x;
      r.y = y;
      r.relativeX = relativeX;
      r.relativeY = relativeY;
      r.degrees = degrees;
      return r;
    }
    void pivots(DrawableXml xml) {
      for (String key : new String[]{"pivotX", "pivotY"}) if (xml.has(key)) {
        float[] share = xml.fraction(key);
        float v = share != null ? share[0] : xml.number(key, .5f);
        if (key.equals("pivotX")) { x = v; relativeX = share != null; }
        else { y = v; relativeY = share != null; }
      }
    }
    @Override void inflate(DrawableXml xml) {
      pivots(xml);
      from = xml.number("fromDegrees", from);
      to = xml.number("toDegrees", to);
      degrees = from;
      super.inflate(xml);
    }
    @Override Object call(String name, String method, Object[] a) {
      float from = this.from, to = this.to, x = this.x, y = this.y;
      boolean relativeX = this.relativeX, relativeY = this.relativeY;
      switch (name) {
        case "getFromDegrees" -> { return Gfx.bits(from); }
        case "getToDegrees" -> { return Gfx.bits(to); }
        case "getPivotX" -> { return Gfx.bits(x); }
        case "getPivotY" -> { return Gfx.bits(y); }
        case "isPivotXRelative" -> { return relativeX ? 1 : 0; }
        case "isPivotYRelative" -> { return relativeY ? 1 : 0; }
        case "setFromDegrees" -> this.from = f(a[0]);
        case "setToDegrees" -> this.to = f(a[0]);
        case "setPivotX" -> this.x = f(a[0]);
        case "setPivotY" -> this.y = f(a[0]);
        case "setPivotXRelative" -> this.relativeX = (int) a[0] != 0;
        case "setPivotYRelative" -> this.relativeY = (int) a[0] != 0;
        default -> { return super.call(name, method, a); }
      }
      if (from == this.from && to == this.to && x == this.x && y == this.y && relativeX == this.relativeX && relativeY == this.relativeY) return null;
      degrees = this.from + (this.to - this.from) * level / 10000;
      invalidate();
      return null;
    }
  }

  /** &lt;animated-rotate&gt;, which old spinners use: a full turn in steps, forever. */
  static final class Spin extends Rotate {
    private int steps = 12, wait = 150;
    @Override void nextFrame() {
      if (inner != null) angle();
      super.nextFrame();
    }
    @Override float angle() {
      long now = vm.framework.now();
      animate(wait - now % wait);
      return 360f / steps * (now / wait % steps);
    }
    @Override boolean onLevel(int now) { return false; }
    @Override WrapperDrawables fresh() {
      Spin s = new Spin();
      s.steps = steps;
      s.wait = wait;
      return like((Rotate) s);
    }
    @Override void inflate(DrawableXml xml) {
      steps = Math.max(1, xml.whole("framesCount", steps));
      wait = Math.max(1, xml.whole("frameDuration", wait));
      super.inflate(xml);
    }
    @Override Object call(String name, String method, Object[] a) {
      return switch (name) {
        case "start", "stop" -> null; // it turns whenever it is drawn
        case "isRunning" -> 1;
        default -> super.call(name, method, a);
      };
    }
  }
}
